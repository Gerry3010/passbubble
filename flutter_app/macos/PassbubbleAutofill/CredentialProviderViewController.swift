// Copyright (C) 2026 Gerald Hofbauer <info@geraldhofbauer.net>
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import AppKit
import AuthenticationServices
import LocalAuthentication

// macOS AutoFill credential provider. The data model, the passkey
// authenticator and the cache access are shared with the iOS extension
// (ios/PassbubbleAutofill/{CredentialModel,Passkeys,VaultCache}.swift); this
// file is only the AppKit UI and the request handling.

enum ProviderMode {
    /// Login form: activating an entry fills username + password.
    case password
    /// Verification-code field (macOS 15+): activating fills the live code.
    case oneTimeCode
}

// MARK: - Provider controller

final class CredentialProviderViewController: ASCredentialProviderViewController {

    private var mode: ProviderMode = .password
    private var serviceIdentifiers: [ASCredentialServiceIdentifier] = []
    private var passkeyContext: PasskeyAssertionContext?
    private var current: NSViewController?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 540))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = NSSize(width: 480, height: 540)
    }

    /// The request ended (completed or cancelled) and the sheet went away.
    override func viewDidDisappear() {
        super.viewDidDisappear()
        VaultCache.reset()
    }

    // MARK: Entry points

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        VaultCache.reset()   // a new request starts locked
        self.serviceIdentifiers = serviceIdentifiers
        mode = .password
        whenUnlocked { [weak self] in self?.showList() }
    }

    @available(macOS 14.0, *)
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier],
                                        requestParameters: ASPasskeyCredentialRequestParameters) {
        VaultCache.reset()
        self.serviceIdentifiers = serviceIdentifiers.isEmpty
            ? [ASCredentialServiceIdentifier(identifier: requestParameters.relyingPartyIdentifier, type: .domain)]
            : serviceIdentifiers
        passkeyContext = PasskeyAssertionContext(
            rpId: requestParameters.relyingPartyIdentifier,
            clientDataHash: requestParameters.clientDataHash,
            allowed: requestParameters.allowedCredentials)
        mode = .password
        whenUnlocked(reason: "use your passkey") { [weak self] in self?.showList() }
    }

    @available(macOS 15.0, *)
    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        VaultCache.reset()
        self.serviceIdentifiers = serviceIdentifiers
        mode = .oneTimeCode
        whenUnlocked(reason: "fill your code") { [weak self] in self?.showList() }
    }

    override func prepareInterfaceForExtensionConfiguration() {
        VaultCache.reset()
        mode = .password
        whenUnlocked { [weak self] in self?.showList() }
    }

    @available(macOS 14.0, *)
    override func prepareInterface(forPasskeyRegistration registrationRequest: ASCredentialRequest) {
        VaultCache.reset()
        guard let request = registrationRequest as? ASPasskeyCredentialRequest,
              let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity else {
            cancel(with: .failed)
            return
        }
        guard request.supportedAlgorithms.isEmpty || request.supportedAlgorithms.contains(.ES256) else {
            cancel(with: .failed)
            return
        }
        // Saving needs no cache, but checking excludeCredentials does. One
        // unlock also serves as the user verification for the new passkey.
        whenUnlocked(reason: "save a passkey", allowEmpty: true) { [weak self] in
            self?.showRegistration(request: request, identity: identity)
        }
    }

    /// Legacy password-only direct provide.
    override func provideCredentialWithoutUserInteraction(for credentialIdentity: ASPasswordCredentialIdentity) {
        VaultCache.reset()
        if case .authRequired = VaultCache.read(account: VaultCache.credentialsAccount) {
            cancel(with: .userInteractionRequired)
            return
        }
        guard let entry = Credential.loadAll().first(where: { $0.id == credentialIdentity.recordIdentifier }) else {
            cancel(with: .credentialIdentityNotFound)
            return
        }
        extensionContext.completeRequest(
            withSelectedCredential: ASPasswordCredential(user: entry.username, password: entry.password),
            completionHandler: nil)
    }

    @available(macOS 14.0, *)
    override func provideCredentialWithoutUserInteraction(for credentialRequest: ASCredentialRequest) {
        VaultCache.reset()
        // Passkeys always need user verification; a locked cache needs our UI.
        if credentialRequest.type == .passkeyAssertion {
            cancel(with: .userInteractionRequired)
            return
        }
        if case .authRequired = VaultCache.read(account: VaultCache.credentialsAccount) {
            cancel(with: .userInteractionRequired)
            return
        }
        if !fulfil(credentialRequest) { cancel(with: .credentialIdentityNotFound) }
    }

    @available(macOS 14.0, *)
    override func prepareInterfaceToProvideCredential(for credentialRequest: ASCredentialRequest) {
        VaultCache.reset()
        if credentialRequest.type == .passkeyAssertion,
           let request = credentialRequest as? ASPasskeyCredentialRequest,
           let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity {
            passkeyContext = PasskeyAssertionContext(
                rpId: identity.relyingPartyIdentifier,
                clientDataHash: request.clientDataHash,
                allowed: [])
            serviceIdentifiers = [ASCredentialServiceIdentifier(
                identifier: identity.relyingPartyIdentifier, type: .domain)]
            mode = .password
            whenUnlocked(reason: "use your passkey") { [weak self] in
                guard let self = self else { return }
                self.showList()
                if let rec = PasskeyStore.find(credentialId: identity.credentialID),
                   rec.rpId == identity.relyingPartyIdentifier.lowercased() {
                    self.usePasskey(rec)
                }
            }
            return
        }
        if #available(macOS 15.0, *), credentialRequest.type == .oneTimeCode {
            mode = .oneTimeCode
        } else {
            mode = .password
        }
        serviceIdentifiers = [credentialRequest.credentialIdentity.serviceIdentifier]
        whenUnlocked(reason: mode == .oneTimeCode ? "fill your code" : "fill your login") { [weak self] in
            guard let self = self else { return }
            if !self.fulfil(credentialRequest) { self.showList() }
        }
    }

    /// Completes a password or one-time-code request from the cache.
    @available(macOS 14.0, *)
    private func fulfil(_ credentialRequest: ASCredentialRequest) -> Bool {
        let recordId = credentialRequest.credentialIdentity.recordIdentifier
        guard let entry = Credential.loadAll().first(where: { $0.id == recordId }) else { return false }
        if #available(macOS 15.0, *), credentialRequest.type == .oneTimeCode {
            guard let code = entry.otp?.code() else { return false }
            extensionContext.completeOneTimeCodeRequest(
                using: ASOneTimeCodeCredential(code: code), completionHandler: nil)
        } else {
            extensionContext.completeRequest(
                withSelectedCredential: ASPasswordCredential(user: entry.username, password: entry.password),
                completionHandler: nil)
        }
        return true
    }

    // MARK: Unlock

    /// Runs `then` once the cache is readable; otherwise shows the lock screen
    /// and asks for Touch ID / the login password once.
    private func whenUnlocked(reason: String = "fill your login",
                              allowEmpty: Bool = false,
                              then: @escaping () -> Void) {
        switch VaultCache.state() {
        case .ready:
            then()
        case .empty:
            if allowEmpty {
                then()
            } else {
                show(MessageViewController(
                    symbol: "person.crop.circle.badge.exclamationmark",
                    title: "Not signed in",
                    body: "Open Passbubble and sign in first.",
                    primary: nil, onPrimary: nil,
                    onClose: { [weak self] in self?.cancelRequest() }))
            }
        case .locked:
            let lock = MessageViewController(
                symbol: "lock.fill",
                title: "Passbubble is locked",
                body: "Unlock with Touch ID or your password to see your logins.",
                primary: "Unlock", onPrimary: nil,
                onClose: { [weak self] in self?.cancelRequest() })
            let attempt: () -> Void = { [weak self, weak lock] in
                lock?.setBusy(true)
                VaultCache.unlock(reason: reason) { result in
                    lock?.setBusy(false)
                    switch result {
                    case .unlocked: then()
                    case .cancelled: break   // stay; "Unlock" tries again
                    case .unavailable: self?.failWithoutPasscode()
                    }
                }
            }
            lock.onPrimary = attempt
            show(lock)
            attempt()
        }
    }

    // MARK: Screens

    private func show(_ vc: NSViewController) {
        if let old = current {
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.width, .height]
        view.addSubview(vc.view)
        current = vc
    }

    private func showList() {
        var passkeys: [PasskeyRecord] = []
        if let ctx = passkeyContext {
            passkeys = PasskeyStore.candidates(rpId: ctx.rpId, allowed: ctx.allowed)
        }
        let list = EntryListViewController(
            entries: Credential.loadAll(),
            hosts: serviceIdentifiers.compactMap { Credential.host(from: $0.identifier) },
            passkeys: passkeys,
            passkeyRpId: passkeyContext?.rpId,
            mode: mode)
        list.onFill = { [weak self] entry in self?.fill(entry) }
        list.onFillCode = { [weak self] entry in self?.fillCode(entry) }
        list.onPasskey = { [weak self] rec in self?.usePasskey(rec) }
        list.onClose = { [weak self] in self?.cancelRequest() }
        show(list)
    }

    @available(macOS 14.0, *)
    private func showRegistration(request: ASPasskeyCredentialRequest, identity: ASPasskeyCredentialIdentity) {
        var alreadySaved = false
        if #available(macOS 15.0, *), let excluded = request.excludedCredentials, !excluded.isEmpty {
            let ids = Set(excluded.map(\.credentialID))
            alreadySaved = PasskeyStore.loadAll().contains { rec in
                rec.rpId == identity.relyingPartyIdentifier.lowercased()
                    && (rec.credentialId.map(ids.contains) ?? false)
            }
        }
        let who = identity.userName.isEmpty ? "your account" : identity.userName
        let screen = MessageViewController(
            symbol: alreadySaved ? "checkmark.shield.fill" : "person.badge.key.fill",
            title: alreadySaved ? "Passkey already saved" : "Save a passkey?",
            body: alreadySaved
                ? "Passbubble already holds a passkey for \(who) on \(identity.relyingPartyIdentifier)."
                : "A passkey for \(who) on \(identity.relyingPartyIdentifier) will be saved in Passbubble and synced to your vault the next time you open the app.",
            primary: alreadySaved ? "OK" : "Save in Passbubble",
            onPrimary: nil,
            onClose: { [weak self] in self?.cancel(with: .userCanceled) })
        screen.onPrimary = { [weak self] in
            guard let self = self else { return }
            if alreadySaved {
                // The site may learn about the match only after "OK".
                if #available(macOS 15.0, *) {
                    self.cancel(with: .matchedExcludedCredential)
                } else {
                    self.cancel(with: .userCanceled)
                }
            } else {
                self.registerPasskey(request: request, identity: identity)
            }
        }
        show(screen)
    }

    // MARK: Actions

    private func fill(_ entry: Credential) {
        if #available(macOS 15.0, *), mode == .oneTimeCode {
            guard let code = entry.otp?.code() else { return }
            extensionContext.completeOneTimeCodeRequest(
                using: ASOneTimeCodeCredential(code: code), completionHandler: nil)
            return
        }
        extensionContext.completeRequest(
            withSelectedCredential: ASPasswordCredential(user: entry.username, password: entry.password),
            completionHandler: nil)
    }

    /// Safari asks for a login on many 2FA pages (fields not marked as
    /// one-time-code), and macOS has no "insert text". Sending the code as
    /// the user name puts it into the focused field.
    private func fillCode(_ entry: Credential) {
        // Only reached for login requests: in a code request the list fills
        // codes through `fill`.
        guard let code = entry.otp?.code() else { NSSound.beep(); return }
        extensionContext.completeRequest(
            withSelectedCredential: ASPasswordCredential(user: code, password: ""),
            completionHandler: nil)
    }

    private func cancelRequest() {
        cancel(with: .userCanceled)
    }

    private func usePasskey(_ passkey: PasskeyRecord) {
        guard #available(macOS 14.0, *), let ctx = passkeyContext else { return }
        guard let key = passkey.privateKey, let credId = passkey.credentialId else {
            showAlert("This passkey can't be used", "Its key is missing or damaged.")
            return
        }
        let who = passkey.userName.isEmpty ? ctx.rpId : passkey.userName
        // The unlock prompt of this request is the user verification.
        let verify: (@escaping (UserVerification.Outcome) -> Void) -> Void = VaultCache.isUnlocked
            ? { done in done(.verified) }
            : { done in UserVerification.verify(reason: "sign in to \(ctx.rpId) as \(who)", completion: done) }
        verify { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .verified: break
            case .cancelled: return
            case .unavailable: self.failWithoutPasscode(); return
            }
            do {
                let a = try PasskeyCrypto.assert(rpId: ctx.rpId, clientDataHash: ctx.clientDataHash, key: key)
                let credential = ASPasskeyAssertionCredential(
                    userHandle: passkey.userHandle ?? Data(),
                    relyingParty: ctx.rpId,
                    signature: a.signature,
                    clientDataHash: ctx.clientDataHash,
                    authenticatorData: a.authenticatorData,
                    credentialID: credId)
                self.extensionContext.completeAssertionRequest(using: credential, completionHandler: nil)
            } catch {
                self.cancel(with: .failed)
            }
        }
    }

    @available(macOS 14.0, *)
    private func registerPasskey(request: ASPasskeyCredentialRequest, identity: ASPasskeyCredentialIdentity) {
        let rpId = identity.relyingPartyIdentifier
        let verify: (@escaping (UserVerification.Outcome) -> Void) -> Void = VaultCache.isUnlocked
            ? { done in done(.verified) }
            : { done in UserVerification.verify(reason: "save a passkey for \(rpId) in Passbubble", completion: done) }
        verify { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .verified: break
            case .cancelled: return
            case .unavailable: self.failWithoutPasscode(); return
            }
            let created = PasskeyCrypto.create(
                rpId: rpId, userName: identity.userName, userHandle: identity.userHandle)
            // Save before answering the site: it must never register a
            // credential the vault does not hold.
            guard PasskeyStore.appendPending(created.record) else {
                self.showAlert("Couldn't save the passkey", "Nothing was registered with \(rpId).") {
                    self.cancel(with: .failed)
                }
                return
            }
            let newIdentity = ASPasskeyCredentialIdentity(
                relyingPartyIdentifier: rpId,
                userName: identity.userName,
                credentialID: created.credentialId,
                userHandle: identity.userHandle,
                recordIdentifier: nil)
            ASCredentialIdentityStore.shared.saveCredentialIdentities([newIdentity]) { _, _ in }
            self.extensionContext.completeRegistrationRequest(using: ASPasskeyRegistrationCredential(
                relyingParty: rpId,
                clientDataHash: request.clientDataHash,
                credentialID: created.credentialId,
                attestationObject: created.attestationObject), completionHandler: nil)
        }
    }

    private func failWithoutPasscode() {
        showAlert("Login password needed",
                  "Passkeys in Passbubble need Touch ID or your login password.") {
            self.cancel(with: .failed)
        }
    }

    private func showAlert(_ title: String, _ message: String, then: (() -> Void)? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = view.window {
            alert.beginSheetModal(for: window) { _ in then?() }
        } else {
            alert.runModal()
            then?()
        }
    }

    private func cancel(with code: ASExtensionError.Code) {
        VaultCache.reset()
        extensionContext.cancelRequest(withError:
            NSError(domain: ASExtensionErrorDomain, code: code.rawValue))
    }
}

// MARK: - Message screen (lock, signed out, passkey registration)

final class MessageViewController: NSViewController {
    private let symbol: String
    private let titleText: String
    private let body: String
    private let primary: String?
    var onPrimary: (() -> Void)?
    private let onClose: () -> Void
    private var primaryButton: NSButton?
    private let spinner = NSProgressIndicator()

    init(symbol: String, title: String, body: String, primary: String?,
         onPrimary: (() -> Void)?, onClose: @escaping () -> Void) {
        self.symbol = symbol
        self.titleText = title
        self.body = body
        self.primary = primary
        self.onPrimary = onPrimary
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 540))

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 48, weight: .regular))
        icon.contentTintColor = .systemTeal

        let title = NSTextField(labelWithString: titleText)
        title.font = .boldSystemFont(ofSize: 20)
        title.alignment = .center

        let text = NSTextField(wrappingLabelWithString: body)
        text.alignment = .center
        text.textColor = .secondaryLabelColor
        text.preferredMaxLayoutWidth = 360

        let stack = NSStackView(views: [icon, title, text])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 12
        let close = NSButton(title: primary == nil ? "Close" : "Cancel", target: self, action: #selector(closeTapped))
        close.keyEquivalent = "\u{1b}"
        buttons.addArrangedSubview(close)
        if let primary = primary {
            let button = NSButton(title: primary, target: self, action: #selector(primaryTapped))
            button.keyEquivalent = "\r"
            buttons.addArrangedSubview(button)
            primaryButton = button
        }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        buttons.addArrangedSubview(spinner)
        stack.setCustomSpacing(26, after: text)
        stack.addArrangedSubview(buttons)

        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -10),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 40),
        ])
        view = root
    }

    func setBusy(_ busy: Bool) {
        _ = view
        primaryButton?.isEnabled = !busy
        busy ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
    }

    @objc private func primaryTapped() { onPrimary?() }
    @objc private func closeTapped() { onClose() }
}

// MARK: - Entry list

final class EntryListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
                                     NSSearchFieldDelegate, NSMenuDelegate {
    private enum Row {
        case header(String)
        case passkey(PasskeyRecord)
        case entry(Credential)

        var selectable: Bool {
            if case .header = self { return false }
            return true
        }
    }

    var onFill: ((Credential) -> Void)?
    var onFillCode: ((Credential) -> Void)?
    var onPasskey: ((PasskeyRecord) -> Void)?
    var onClose: (() -> Void)?

    private let allEntries: [Credential]
    private let hosts: [String]
    private let passkeys: [PasskeyRecord]
    private let passkeyRpId: String?
    private let mode: ProviderMode
    private var rows: [Row] = []

    private let search = NSSearchField()
    private let table = KeyTableView()

    init(entries: [Credential], hosts: [String], passkeys: [PasskeyRecord],
         passkeyRpId: String?, mode: ProviderMode) {
        // Verification-code requests only make sense for entries with a TOTP.
        let usable = mode == .oneTimeCode ? entries.filter { $0.otp != nil } : entries
        allEntries = usable.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.hosts = hosts
        self.passkeys = passkeys
        self.passkeyRpId = passkeyRpId
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 540))

        search.placeholderString = "Search name, user, website, notes"
        search.delegate = self
        search.sendsSearchStringImmediately = true

        let column = NSTableColumn(identifier: .init("entry"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 44
        table.style = .inset
        table.usesAutomaticRowHeights = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(activateSelected(_:))
        table.onReturn = { [weak self] in self?.activateSelected() }
        table.onOptionReturn = { [weak self] in self?.fillCodeSelected() }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        let hint = NSTextField(labelWithString: mode == .oneTimeCode
            ? "Double-click or press Return to fill the code."
            : "Return fills the login, ⌥ Return the 2FA code. Right-click for more.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        let close = NSButton(title: "Cancel", target: self, action: #selector(closeTapped))
        close.keyEquivalent = "\u{1b}"

        for v in [search, scroll, hint, close] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: close.topAnchor, constant: -10),
            hint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            hint.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            close.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        view = root
        rebuild(query: "")
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(search)
    }

    // MARK: Rows

    private func rebuild(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var out: [Row] = []
        if q.isEmpty {
            if !passkeys.isEmpty {
                out.append(.header("Passkeys for \(passkeyRpId ?? "this site")"))
                out += passkeys.map { .passkey($0) }
            }
            let suggested = allEntries.filter { $0.matches(hosts: hosts) }
            if !suggested.isEmpty {
                let site = hosts.first ?? "this site"
                out.append(.header("Suggestions for \(site)"))
                out += suggested.map { .entry($0) }
            }
            if !allEntries.isEmpty {
                out.append(.header(mode == .oneTimeCode ? "All entries with a code" : "All entries"))
                out += allEntries.map { .entry($0) }
            }
        } else {
            let hits = allEntries.filter { $0.matches(query: q) }
            if !hits.isEmpty {
                out.append(.header("\(hits.count) result\(hits.count == 1 ? "" : "s")"))
                out += hits.map { .entry($0) }
            }
        }
        rows = out
        table.reloadData()
        if let first = rows.firstIndex(where: { $0.selectable }) {
            table.selectRowIndexes([first], byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { max(rows.count, 1) }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        guard row < rows.count else { return false }
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        row < rows.count && rows[row].selectable
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row < rows.count else { return 80 }
        if case .header = rows[row] { return 26 }
        return 44
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count else {
            return label(allEntries.isEmpty ? "No entries yet. Open Passbubble and unlock it." : "No matches.",
                         secondary: true)
        }
        switch rows[row] {
        case .header(let title):
            let l = label(title.uppercased(), secondary: true)
            l.font = .systemFont(ofSize: 11, weight: .semibold)
            return l
        case .passkey(let rec):
            let name = rec.userName.isEmpty ? (rec.userDisplayName.isEmpty ? rec.rpId : rec.userDisplayName) : rec.userName
            let detail = rec.isPending ? "Passkey · not yet in your vault" : "Passkey · \(rec.entryName.isEmpty ? rec.rpId : rec.entryName)"
            return EntryCellView(title: name, subtitle: detail, symbol: "person.badge.key.fill")
        case .entry(let e):
            let sub = [e.username, e.host ?? "", e.otp != nil && mode == .password ? "2FA" : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            return EntryCellView(title: e.name.isEmpty ? (e.host ?? "Untitled") : e.name,
                                 subtitle: sub,
                                 symbol: e.favorite ? "star.fill" : (e.otp != nil && mode == .oneTimeCode ? "clock" : "key.fill"))
        }
    }

    private func label(_ s: String, secondary: Bool) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        if secondary { l.textColor = .secondaryLabelColor }
        return l
    }

    // MARK: Actions

    /// The right-clicked or double-clicked row for menu items and mouse
    /// actions, otherwise the selection (keyboard).
    private func targetRow(_ sender: Any?) -> Int {
        let fromMouse = sender is NSMenuItem || sender is NSTableView
        return fromMouse && table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
    }

    @objc private func activateSelected(_ sender: Any? = nil) {
        let row = targetRow(sender)
        guard row >= 0, row < rows.count else { return }
        switch rows[row] {
        case .entry(let e): onFill?(e)
        case .passkey(let p): onPasskey?(p)
        case .header: break
        }
    }

    @objc private func fillCodeSelected(_ sender: Any? = nil) {
        let row = targetRow(sender)
        guard row >= 0, row < rows.count, case .entry(let e) = rows[row] else { return }
        if mode == .oneTimeCode { onFill?(e) } else { onFillCode?(e) }
    }

    @objc private func closeTapped() { onClose?() }

    // Search field: ↓ moves into the list, Return fills the selected row.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            view.window?.makeFirstResponder(table)
            return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):   // ⌥ Return
            fillCodeSelected()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            activateSelected()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if search.stringValue.isEmpty { onClose?() } else { search.stringValue = ""; rebuild(query: "") }
            return true
        default:
            return false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        rebuild(query: search.stringValue)
    }

    // MARK: Context menu

    /// Built per right-click, so it only offers what the row has: no "Fill
    /// 2FA Code" without a code, and in a code request only code actions.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = targetRow(NSMenuItem())
        guard row >= 0, row < rows.count else { return }
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        switch rows[row] {
        case .header:
            return
        case .passkey:
            add("Use Passkey", #selector(activateSelected(_:)))
        case .entry(let e):
            let hasCode = e.otp != nil
            if mode == .oneTimeCode {
                add("Fill Code", #selector(activateSelected(_:)))
            } else {
                if !e.username.isEmpty || !e.password.isEmpty {
                    add("Fill Login", #selector(activateSelected(_:)))
                }
                if hasCode { add("Fill 2FA Code", #selector(fillCodeSelected(_:))) }
            }
            let copies: [(String, Selector, Bool)] = [
                ("Copy Username", #selector(copyUsername), !e.username.isEmpty),
                ("Copy Password", #selector(copyPassword), !e.password.isEmpty),
                ("Copy Code", #selector(copyCode), hasCode),
            ]
            let available = copies.filter { $0.2 }
            if !available.isEmpty, !menu.items.isEmpty { menu.addItem(.separator()) }
            available.forEach { add($0.0, $0.1) }
        }
    }

    private var clickedEntry: Credential? {
        let row = targetRow(NSMenuItem())
        guard row >= 0, row < rows.count, case .entry(let e) = rows[row] else { return nil }
        return e
    }

    @objc private func copyUsername() { copy(clickedEntry?.username, secret: false) }
    @objc private func copyPassword() { copy(clickedEntry?.password, secret: true) }
    @objc private func copyCode() { copy(clickedEntry?.otp?.code(), secret: true) }

    /// Copies with the nspasteboard.org markers, so clipboard managers skip
    /// secrets and Universal Clipboard does not carry them to other devices.
    private func copy(_ value: String?, secret: Bool) {
        guard let value = value, !value.isEmpty else { NSSound.beep(); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        if secret {
            pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        }
        pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pb.setString("", forType: NSPasteboard.PasteboardType("com.apple.is-remote-clipboard"))
    }
}

/// Return fills the selected row; arrow keys move as usual.
final class KeyTableView: NSTableView {
    var onReturn: (() -> Void)?
    var onOptionReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {   // Return, Enter
            if event.modifierFlags.contains(.option) { onOptionReturn?() } else { onReturn?() }
        } else {
            super.keyDown(with: event)
        }
    }
}

final class EntryCellView: NSTableCellView {
    init(title: String, subtitle: String, symbol: String) {
        super.init(frame: .zero)
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .systemTeal
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 13, weight: .medium)
        t.lineBreakMode = .byTruncatingTail
        let s = NSTextField(labelWithString: subtitle)
        s.font = .systemFont(ofSize: 11)
        s.textColor = .secondaryLabelColor
        s.lineBreakMode = .byTruncatingTail
        let texts = NSStackView(views: [t, s])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        let row = NSStackView(views: [icon, texts])
        row.orientation = .horizontal
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 18),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
