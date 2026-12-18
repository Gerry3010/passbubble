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
import Flutter
import LocalAuthentication
import UIKit
import Security

@main
@objc class AppDelegate: FlutterAppDelegate {

  /// Shared with the AutoFill Credential Provider extension. Must match
  /// `kAppGroup` in CredentialProviderViewController.swift and the App Groups
  /// capability on both the Runner and the extension target.
  private let kAppGroup = "group.net.geraldhofbauer.passbubble"
  private let channelName = "net.geraldhofbauer.passbubble/autofill"

  /// Serialises identity-store replacements; see registerIdentities().
  private var identityGeneration = 0
  private var identityTask: Task<Void, Never>?

  /// Credential Exchange (import from Apple Passwords and other apps).
  private var autofillChannel: FlutterMethodChannel?

  /// The AutoFill cache items the app stores behind Face ID / Touch ID / the
  /// device passcode (see docs/passkeys.md). The app never reads them back
  /// from the keychain (that would prompt); it keeps the last written JSON in
  /// memory to build the credential identities.
  private let protectedAccounts = ["autofill_credentials", "autofill_passkeys"]
  private let kCacheProtectedFlag = "autofill_cache_protected"
  private var cachedCacheJSON: [String: Data] = [:]
  private var cacheItemProtected: [String: Bool] = [:]
  private var handledImportTokens = Set<UUID>()

  /// Signs sésame approvals with the user's sésame passkey (docs/sesame.md).
  private var sesamePasskey: SesamePasskey?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      sesamePasskey = SesamePasskey(messenger: controller.binaryMessenger, window: window)
      let channel = FlutterMethodChannel(name: channelName,
                                         binaryMessenger: controller.binaryMessenger)
      autofillChannel = channel
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(nil); return }
        switch call.method {
        // Feeds the credential-provider extension with the already-decrypted
        // credentials (JSON), written to the shared App Group keychain. Called on
        // unlock. The app owns the hybrid-KEM crypto; the extension does none.
        case "iosSyncCredentials":
          if let json = (call.arguments as? [String: Any])?["credentials"] as? String {
            self.writeCacheItem(account: "autofill_credentials", data: Data(json.utf8))
            self.registerIdentities()
          }
          result(nil)
        // Every passkey of the vault (+ entry_id, entry_name) for the extension.
        case "syncPasskeys":
          if let json = (call.arguments as? [String: Any])?["passkeys"] as? String {
            self.writeCacheItem(account: "autofill_passkeys", data: Data(json.utf8))
            self.registerIdentities()
          }
          result(nil)
        // Passkeys the extension created that are not in the vault yet.
        case "readPendingPasskeys":
          let data = self.keychainGet(account: "pending_passkeys")
          result(data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]")
        // The app saved these into the vault; drop exactly those ids so a
        // passkey created in the meantime is not lost.
        case "clearPendingPasskeys":
          let ids = Set(((call.arguments as? [String: Any])?["ids"] as? [String]) ?? [])
          self.removePendingPasskeys(ids: ids)
          result(nil)
        // Vault locked: a cache behind Face ID / passcode stays (with its
        // identities), so the AutoFill extension can unlock it on its own.
        // An unprotected cache (no device passcode) is wiped as before.
        case "iosLockVault":
          self.iosLockVault()
          result(nil)
        // Logged out / session expired — wipe the shared data.
        case "iosClearVault", "clearVault":
          self.iosClearVault()
          result(nil)
        // Opens iOS Settings so the user can enable Passbubble as an AutoFill
        // provider (Settings → General → AutoFill & Passwords).
        case "requestEnable":
          self.openAppSettings()
          result(true)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    // Cold start from an export: the activity may come only in the launch
    // options. A second delivery through continueUserActivity is deduplicated.
    if let activityInfo = launchOptions?[.userActivityDictionary] as? [AnyHashable: Any],
       let activity = activityInfo["UIApplicationLaunchOptionsUserActivityKey"] as? NSUserActivity {
      _ = handleCredentialExchange(activity)
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
  ) -> Bool {
    if handleCredentialExchange(userActivity) { return true }
    return super.application(application, continue: userActivity, restorationHandler: restorationHandler)
  }

  // MARK: - Credential Exchange import

  /// Another app (e.g. Apple Passwords) exports to Passbubble: the system opens
  /// us with an `ASCredentialExchangeActivity` carrying a one-time token. We
  /// fetch the data with `ASCredentialImportManager` and hand it to Dart as CXF
  /// JSON via `credentialExchangeReceived`, which shows the import screen
  /// (after unlock, if needed). Returns false for any other activity.
  private func handleCredentialExchange(_ activity: NSUserActivity) -> Bool {
    guard #available(iOS 26.0, *), activity.activityType == ASCredentialExchangeActivity else {
      return false
    }
    let raw = activity.userInfo?[ASCredentialImportToken]
    guard let token = (raw as? UUID) ?? (raw as? String).flatMap(UUID.init(uuidString:)) else {
      NSLog("Passbubble: credential exchange activity without a token")
      showImportFailure("The export did not include an import token.")
      return true
    }
    guard handledImportTokens.insert(token).inserted else { return true }
    Task { @MainActor [weak self] in
      do {
        let exported = try await ASCredentialImportManager().importCredentials(token: token)
        let encoder = JSONEncoder()
        // CXF timestamps are whole seconds since 1970 (Foundation's default
        // would be seconds since 2001).
        encoder.dateEncodingStrategy = .custom { date, encoder in
          var c = encoder.singleValueContainer()
          try c.encode(Int64(date.timeIntervalSince1970.rounded(.down)))
        }
        let json = String(decoding: try encoder.encode(exported), as: UTF8.self)
        self?.deliverCredentialExchange(json)
      } catch {
        NSLog("Passbubble: credential import failed: \(error)")
        self?.showImportFailure(error.localizedDescription)
      }
    }
    return true
  }

  /// Hands the CXF JSON to Dart. On a cold start the Dart handler may not be
  /// registered yet, so retry for up to ~30 s before giving up.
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
    guard let channel = autofillChannel else { retry(); return }
    channel.invokeMethod("credentialExchangeReceived", arguments: json) { result in
      if let error = result as? FlutterError {
        NSLog("Passbubble: credentialExchangeReceived failed: \(error.code) \(error.message ?? "")")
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
    guard let root = window?.rootViewController else { return }
    let top = root.presentedViewController ?? root
    let alert = UIAlertController(title: "Import failed", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: .default))
    top.present(alert, animated: true)
  }

  // MARK: - Shared App Group writers

  /// Stores one AutoFill cache item behind `.userPresence`, or without access
  /// control when that fails (no device passcode), and records which it was.
  private func writeCacheItem(account: String, data: Data) {
    let protected = keychainSet(account: account, data: data, protected: true)
    cachedCacheJSON[account] = data
    cacheItemProtected[account] = protected
    // Protected only if every item currently stored is.
    let allProtected = protectedAccounts.allSatisfy { cacheItemProtected[$0] ?? true }
    UserDefaults(suiteName: kAppGroup)?.set(allProtected, forKey: kCacheProtectedFlag)
  }

  private func iosLockVault() {
    let protected = UserDefaults(suiteName: kAppGroup)?.bool(forKey: kCacheProtectedFlag) ?? false
    guard protected else {
      iosClearVault()
      return
    }
    // Items and identities stay; drop the plaintext copy from app memory.
    cachedCacheJSON.removeAll()
  }

  private func iosClearVault() {
    keychainDelete(account: "autofill_credentials")
    keychainDelete(account: "autofill_passkeys")
    cachedCacheJSON.removeAll()
    cacheItemProtected.removeAll()
    UserDefaults(suiteName: kAppGroup)?.removeObject(forKey: kCacheProtectedFlag)
    // `pending_passkeys` stays: those passkeys exist nowhere else yet.
    // Clean up keys written by older builds, if any.
    keychainDelete(account: "priv_x25519_plain")
    if let defaults = UserDefaults(suiteName: kAppGroup) {
      ["server_url", "access_token", "refresh_token"].forEach { defaults.removeObject(forKey: $0) }
    }
    // Leaves only the identities of pending passkeys (if any).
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

  // MARK: - AutoFill credential identities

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

  /// Registers password, one-time-code and passkey identities so iOS suggests
  /// Passbubble on matching login / verification-code / passkey prompts. All
  /// three kinds are rebuilt from the shared keychain and replaced together, so
  /// syncing one never drops the others.
  private func registerIdentities() {
    guard #available(iOS 17.0, *) else { return } // generic identity API
    // iosSyncCredentials and syncPasskeys arrive back to back. Chain the
    // replacements and let only the newest call write, reading the keychain
    // when it runs, so an older snapshot can never win.
    identityGeneration += 1
    let generation = identityGeneration
    let previous = identityTask
    identityTask = Task { @MainActor [weak self] in
      await previous?.value
      guard let self = self, generation == self.identityGeneration else { return }
      guard await ASCredentialIdentityStore.shared.state().isEnabled else { return }
      // nil: a protected item is not in memory, so we can't see all of it.
      // Keep the identities as they are rather than drop some.
      guard let identities = self.buildIdentities() else { return }
      try? await ASCredentialIdentityStore.shared.replaceCredentialIdentities(identities)
    }
  }

  @available(iOS 17.0, *)
  private func buildIdentities() -> [ASCredentialIdentity]? {
    // Protected items come from memory; reading them from the keychain would
    // ask for Face ID inside the app.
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
      // A passkey-only entry has no password and must not be offered as one.
      if !c.password.isEmpty {
        identities.append(ASPasswordCredentialIdentity(
          serviceIdentifier: svc, user: c.username, recordIdentifier: c.id))
      }
      if #available(iOS 18.0, *), !c.totp.isEmpty {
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

  /// Domain from a possibly scheme-less / http / local URL, stripped of "www.".
  private static func host(from urlString: String) -> String? {
    let t = urlString.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    let raw = URL(string: t)?.host ?? URL(string: "https://\(t)")?.host
    guard var h = raw, !h.isEmpty else { return nil }
    if h.hasPrefix("www.") { h.removeFirst(4) }
    return h.lowercased()
  }

  // MARK: - Shared keychain (App Group access group)

  /// Replaces the item. With `protected`, it is stored behind `.userPresence`
  /// (this device only, needs a passcode); if that fails it is stored without
  /// access control. Returns whether it ended up protected. Delete + add, since
  /// updating a protected item could ask for authentication.
  @discardableResult
  private func keychainSet(account: String, data: Data, protected: Bool = false) -> Bool {
    let base: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: kAppGroup,
      kSecAttrAccount: account,
      kSecAttrAccessGroup: kAppGroup,
    ]
    SecItemDelete(base as CFDictionary)
    if protected,
       let access = SecAccessControlCreateWithFlags(
         nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil) {
      var add = base
      add[kSecValueData] = data
      add[kSecAttrAccessControl] = access
      if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return true }
    }
    var add = base
    add[kSecValueData] = data
    add[kSecAttrAccessible] = protected
      ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      : kSecAttrAccessibleAfterFirstUnlock
    SecItemAdd(add as CFDictionary, nil)
    return false
  }

  private enum KeychainRead { case data(Data), notFound, authRequired }

  /// Reads without ever showing a prompt: a protected item reports
  /// `.authRequired` instead.
  private func keychainRead(account: String) -> KeychainRead {
    let context = LAContext()
    context.interactionNotAllowed = true
    let query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: kAppGroup,
      kSecAttrAccount: account,
      kSecReturnData: true,
      kSecAttrAccessGroup: kAppGroup,
      kSecUseAuthenticationContext: context,
    ]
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
    let query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: kAppGroup,
      kSecAttrAccount: account,
      kSecAttrAccessGroup: kAppGroup,
    ]
    SecItemDelete(query as CFDictionary)
  }

  private func openAppSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
      UIApplication.shared.open(url)
    }
  }
}
