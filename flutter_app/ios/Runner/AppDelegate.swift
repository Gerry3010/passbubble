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

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(name: channelName,
                                         binaryMessenger: controller.binaryMessenger)
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(nil); return }
        switch call.method {
        // Feeds the credential-provider extension with the already-decrypted
        // credentials (JSON), written to the shared App Group keychain. Called on
        // unlock. The app owns the hybrid-KEM crypto; the extension does none.
        case "iosSyncCredentials":
          if let json = (call.arguments as? [String: Any])?["credentials"] as? String {
            self.keychainSet(account: "autofill_credentials", data: Data(json.utf8))
            self.registerIdentities()
          }
          result(nil)
        // Every passkey of the vault (+ entry_id, entry_name) for the extension.
        case "syncPasskeys":
          if let json = (call.arguments as? [String: Any])?["passkeys"] as? String {
            self.keychainSet(account: "autofill_passkeys", data: Data(json.utf8))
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
        // Vault locked / logged out — wipe the shared data.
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

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // MARK: - Shared App Group writers

  private func iosClearVault() {
    keychainDelete(account: "autofill_credentials")
    keychainDelete(account: "autofill_passkeys")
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
      try? await ASCredentialIdentityStore.shared.replaceCredentialIdentities(self.buildIdentities())
    }
  }

  @available(iOS 17.0, *)
  private func buildIdentities() -> [ASCredentialIdentity] {
    let creds = keychainGet(account: "autofill_credentials")
      .flatMap { try? JSONDecoder().decode([Cred].self, from: $0) } ?? []
    let passkeys = ["autofill_passkeys", "pending_passkeys"].flatMap { account -> [[String: Any]] in
      guard let d = keychainGet(account: account),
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

  private func keychainSet(account: String, data: Data) {
    let base: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: kAppGroup,
      kSecAttrAccount: account,
      kSecAttrAccessGroup: kAppGroup,
    ]
    SecItemDelete(base as CFDictionary)
    var add = base
    add[kSecValueData] = data
    add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
    SecItemAdd(add as CFDictionary, nil)
  }

  private func keychainGet(account: String) -> Data? {
    let query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: kAppGroup,
      kSecAttrAccount: account,
      kSecReturnData: true,
      kSecAttrAccessGroup: kAppGroup,
    ]
    var out: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
    return out as? Data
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
