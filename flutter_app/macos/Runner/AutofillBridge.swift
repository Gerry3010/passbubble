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

import AuthenticationServices
import Cocoa
import FlutterMacOS
import LocalAuthentication
import os
import Security

/// macOS side of the `net.geraldhofbauer.passbubble/autofill` channel. Same
/// methods and keychain layout as the iOS AppDelegate (docs/passkeys.md), with
/// two macOS differences: items live in the data protection keychain, and the
/// shared access group is `<team>.net.geraldhofbauer.passbubble` (iOS uses the
/// App Group). Also receives Credential Exchange imports from Passwords.
final class AutofillBridge {
  static let shared = AutofillBridge()

  /// Diagnostics only (counts, status codes, error texts), never entry data.
  private static let log = Logger(subsystem: "net.geraldhofbauer.passbubble", category: "autofill")

  private let channelName = "net.geraldhofbauer.passbubble/autofill"
  /// Kept as the item service so both platforms use one schema.
  private let kService = "group.net.geraldhofbauer.passbubble"
  private let accessGroup = Bundle.main.object(forInfoDictionaryKey: "PBKeychainAccessGroup") as? String
    ?? "ND9MT2PP6B.net.geraldhofbauer.passbubble"
  private let kCacheProtectedFlag = "autofill_cache_protected"
  private let protectedAccounts = ["autofill_credentials", "autofill_passkeys"]

  private var channel: FlutterMethodChannel?
  private var cachedCacheJSON: [String: Data] = [:]
  private var cacheItemProtected: [String: Bool] = [:]
  private var handledImportTokens = Set<UUID>()
  private var identityGeneration = 0
  private var identityTask: Task<Void, Never>?

  /// Whether every cache item is behind `.userPresence`. Only the app reads
  /// it (to decide what locking keeps), so its own defaults suffice.
  private var cacheProtected: Bool {
    get { UserDefaults.standard.bool(forKey: kCacheProtectedFlag) }
    set { UserDefaults.standard.set(newValue, forKey: kCacheProtectedFlag) }
  }

  func attach(to controller: FlutterViewController) {
    let ch = FlutterMethodChannel(name: channelName, binaryMessenger: controller.engine.binaryMessenger)
    channel = ch
    // The identity store accepts identities only while Passbubble is enabled
    // as a provider. Enabling it after the vault was unlocked left the store
    // empty until the next sync, so register again whenever the app comes
    // back to the front (a no-op while locked, see buildIdentities).
    NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.registerIdentities() }
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "iosSyncCredentials":
        if let json = args?["credentials"] as? String {
          self.writeCacheItem(account: "autofill_credentials", data: Data(json.utf8))
          self.registerIdentities()
        }
        result(nil)
      case "syncPasskeys":
        if let json = args?["passkeys"] as? String {
          self.writeCacheItem(account: "autofill_passkeys", data: Data(json.utf8))
          self.registerIdentities()
        }
        result(nil)
      case "readPendingPasskeys":
        let data = self.keychainGet(account: "pending_passkeys")
        result(data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]")
      case "clearPendingPasskeys":
        self.removePendingPasskeys(ids: Set((args?["ids"] as? [String]) ?? []))
        result(nil)
      case "iosLockVault":
        self.lockVault()
        result(nil)
      case "iosClearVault", "clearVault":
        self.clearVault()
        result(nil)
      case "requestEnable":
        if #available(macOS 14.0, *) {
          ASSettingsHelper.openCredentialProviderAppSettings { _ in }
          result(true)
        } else {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Credential Exchange import

  /// Passwords (or another app) exports to Passbubble with a one-time token.
  /// Returns false for any other activity.
  func handle(_ activity: NSUserActivity) -> Bool {
    guard #available(macOS 26.0, *), activity.activityType == ASCredentialExchangeActivity else {
      return false
    }
    let raw = activity.userInfo?[ASCredentialImportToken]
    guard let token = (raw as? UUID) ?? (raw as? String).flatMap(UUID.init(uuidString:)) else {
      Self.log.notice("Passbubble: credential exchange activity without a token")
      showImportFailure("The export did not include an import token.")
      return true
    }
    guard handledImportTokens.insert(token).inserted else { return true }
    Task { @MainActor [weak self] in
      do {
        let exported = try await ASCredentialImportManager().importCredentials(token: token)
        let encoder = JSONEncoder()
        // CXF timestamps are whole seconds since 1970.
        encoder.dateEncodingStrategy = .custom { date, encoder in
          var c = encoder.singleValueContainer()
          try c.encode(Int64(date.timeIntervalSince1970.rounded(.down)))
        }
        let json = String(decoding: try encoder.encode(exported), as: UTF8.self)
        self?.deliverCredentialExchange(json)
      } catch {
        Self.log.notice("Passbubble: credential import failed: \(error, privacy: .public)")
        self?.showImportFailure(error.localizedDescription)
      }
    }
    return true
  }

  /// The Dart handler may not be registered yet on a cold start: retry ~30 s.
  private func deliverCredentialExchange(_ json: String, attempt: Int = 0) {
    let retry = { [weak self] in
      guard attempt < 60 else {
        self?.showImportFailure("Passbubble could not open the import. Please try the export again.")
        return
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        self?.deliverCredentialExchange(json, attempt: attempt + 1)
      }
    }
    guard let channel = channel else { retry(); return }
    NSApp.activate(ignoringOtherApps: true)
    channel.invokeMethod("credentialExchangeReceived", arguments: json) { result in
      if let error = result as? FlutterError {
        Self.log.notice("Passbubble: credentialExchangeReceived failed: \(error.code, privacy: .public) \(error.message ?? "", privacy: .public)")
        if error.code == "bad-args" {
          self.showImportFailure("The exported data could not be read.")
        } else {
          retry()
        }
      } else if (result as AnyObject?) === FlutterMethodNotImplemented {
        retry()
      }
    }
  }

  private func showImportFailure(_ message: String) {
    let alert = NSAlert()
    alert.messageText = "Import failed"
    alert.informativeText = message
    alert.addButton(withTitle: "OK")
    if let window = NSApp.mainWindow ?? NSApp.windows.first {
      alert.beginSheetModal(for: window)
    } else {
      alert.runModal()
    }
  }

  // MARK: - Cache items

  private func writeCacheItem(account: String, data: Data) {
    let protected = keychainSet(account: account, data: data, protected: true)
    cachedCacheJSON[account] = data
    cacheItemProtected[account] = protected
    cacheProtected = protectedAccounts.allSatisfy { cacheItemProtected[$0] ?? true }
  }

  private func lockVault() {
    guard cacheProtected else {
      clearVault()
      return
    }
    cachedCacheJSON.removeAll()
  }

  private func clearVault() {
    keychainDelete(account: "autofill_credentials")
    keychainDelete(account: "autofill_passkeys")
    UserDefaults.standard.removeObject(forKey: kCacheProtectedFlag)
    cachedCacheJSON.removeAll()
    cacheItemProtected.removeAll()
    // `pending_passkeys` stays: those passkeys exist nowhere else yet.
    registerIdentities()
  }

  private func removePendingPasskeys(ids: Set<String>) {
    guard !ids.isEmpty,
          let data = keychainGet(account: "pending_passkeys"),
          let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
    let kept = arr.filter { !ids.contains(($0["credential_id"] as? String) ?? "") }
    guard kept.count != arr.count else { return }
    if kept.isEmpty {
      keychainDelete(account: "pending_passkeys")
    } else if let out = try? JSONSerialization.data(withJSONObject: kept) {
      keychainSet(account: "pending_passkeys", data: out)
    }
  }

  // MARK: - Credential identities

  private struct Cred: Decodable {
    let id, name, url, username, password, totp: String
    init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      func s(_ k: CodingKeys) -> String { (try? c.decode(String.self, forKey: k)) ?? "" }
      id = s(.id); name = s(.name); url = s(.url)
      username = s(.username); password = s(.password); totp = s(.totp)
    }
    enum CodingKeys: String, CodingKey { case id, name, url, username, password, totp }
  }

  /// Rebuilds and replaces all identities; only the newest call writes.
  private func registerIdentities() {
    guard #available(macOS 14.0, *) else { return }
    identityGeneration += 1
    let generation = identityGeneration
    let previous = identityTask
    identityTask = Task { @MainActor [weak self] in
      await previous?.value
      guard let self = self, generation == self.identityGeneration else { return }
      guard await ASCredentialIdentityStore.shared.state().isEnabled else {
        Self.log.notice("Passbubble: AutoFill provider not enabled, identities not registered")
        return
      }
      guard let identities = self.buildIdentities() else {
        Self.log.notice("Passbubble: cache locked, identities left as they are")
        return
      }
      do {
        try await ASCredentialIdentityStore.shared.replaceCredentialIdentities(identities)
        let kinds = Dictionary(grouping: identities) { String(describing: type(of: $0)) }
          .map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: " ")
        Self.log.notice("Passbubble: registered \(identities.count, privacy: .public) AutoFill identities (\(kinds, privacy: .public))")
      } catch {
        Self.log.notice("Passbubble: registering AutoFill identities failed: \(error, privacy: .public)")
      }
    }
  }

  @available(macOS 14.0, *)
  private func buildIdentities() -> [ASCredentialIdentity]? {
    func cacheItem(_ account: String) -> Data?? {
      if let data = cachedCacheJSON[account] { return .some(data) }
      switch keychainRead(account: account) {
      case .data(let d): return .some(d)
      case .notFound: return .some(nil)
      case .authRequired: return nil
      }
    }
    guard let credsData = cacheItem("autofill_credentials"),
          let syncedPasskeys = cacheItem("autofill_passkeys") else { return nil }
    let creds = credsData.flatMap { try? JSONDecoder().decode([Cred].self, from: $0) } ?? []
    let passkeys = [syncedPasskeys, keychainGet(account: "pending_passkeys")].flatMap { d -> [[String: Any]] in
      guard let d = d,
            let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
      return arr
    }
    var identities: [ASCredentialIdentity] = []
    for c in creds {
      guard let host = Self.host(from: c.url) else { continue }
      let svc = ASCredentialServiceIdentifier(identifier: host, type: .domain)
      if !c.password.isEmpty {
        identities.append(ASPasswordCredentialIdentity(
          serviceIdentifier: svc, user: c.username, recordIdentifier: c.id))
      }
      if #available(macOS 15.0, *), !c.totp.isEmpty {
        identities.append(ASOneTimeCodeCredentialIdentity(
          serviceIdentifier: svc,
          label: c.name.isEmpty ? (c.username.isEmpty ? host : c.username) : c.name,
          recordIdentifier: c.id))
      }
    }
    var seen = Set<String>()
    for p in passkeys {
      guard let rp = (p["rp_id"] as? String)?.lowercased(), !rp.isEmpty,
            let idStr = p["credential_id"] as? String, seen.insert(Self.b64url(idStr)).inserted,
            let credId = Self.b64urlDecode(idStr),
            let handle = Self.b64urlDecode((p["user_handle"] as? String) ?? "") else { continue }
      let entryId = (p["entry_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      identities.append(ASPasskeyCredentialIdentity(
        relyingPartyIdentifier: rp,
        userName: (p["user_name"] as? String) ?? "",
        credentialID: credId,
        userHandle: handle,
        recordIdentifier: entryId))
    }
    return identities
  }

  private static func b64url(_ s: String) -> String {
    s.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  private static func b64urlDecode(_ s: String) -> Data? {
    guard !s.isEmpty else { return nil }
    var b = b64url(s).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b.count % 4 != 0 { b.append("=") }
    return Data(base64Encoded: b)
  }

  private static func host(from urlString: String) -> String? {
    let t = urlString.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    let raw = URL(string: t)?.host ?? URL(string: "https://\(t)")?.host
    guard var h = raw, !h.isEmpty else { return nil }
    if h.hasPrefix("www.") { h.removeFirst(4) }
    return h.lowercased()
  }

  // MARK: - Shared keychain

  private func baseQuery(account: String) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: kService,
      kSecAttrAccount: account,
      kSecAttrAccessGroup: accessGroup,
      kSecUseDataProtectionKeychain: true,
    ]
  }

  /// Delete + add. With `protected`, behind `.userPresence` (Touch ID or the
  /// login password); falls back to no access control. Returns whether it is
  /// protected.
  @discardableResult
  private func keychainSet(account: String, data: Data, protected: Bool = false) -> Bool {
    let base = baseQuery(account: account)
    SecItemDelete(base as CFDictionary)
    if protected,
       let access = SecAccessControlCreateWithFlags(
         nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil) {
      var add = base
      add[kSecValueData] = data
      add[kSecAttrAccessControl] = access
      let status = SecItemAdd(add as CFDictionary, nil)
      if status == errSecSuccess { return true }
      Self.log.notice("Passbubble: protected keychain write of \(account, privacy: .public) failed: \(status, privacy: .public)")
    }
    var add = base
    add[kSecValueData] = data
    add[kSecAttrAccessible] = protected
      ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      : kSecAttrAccessibleAfterFirstUnlock
    let status = SecItemAdd(add as CFDictionary, nil)
    if status != errSecSuccess {
      Self.log.notice("Passbubble: keychain write of \(account, privacy: .public) failed: \(status, privacy: .public)")
    }
    return false
  }

  private enum KeychainRead { case data(Data), notFound, authRequired }

  private func keychainRead(account: String) -> KeychainRead {
    let context = LAContext()
    context.interactionNotAllowed = true
    var query = baseQuery(account: account)
    query[kSecReturnData] = true
    query[kSecUseAuthenticationContext] = context
    var out: CFTypeRef?
    switch SecItemCopyMatching(query as CFDictionary, &out) {
    case errSecSuccess: return (out as? Data).map { .data($0) } ?? .notFound
    case errSecItemNotFound: return .notFound
    default: return .authRequired
    }
  }

  private func keychainGet(account: String) -> Data? {
    if case .data(let d) = keychainRead(account: account) { return d }
    return nil
  }

  private func keychainDelete(account: String) {
    SecItemDelete(baseQuery(account: account) as CFDictionary)
  }
}
