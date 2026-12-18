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

import Foundation
import LocalAuthentication
import Security

/// Read access to the AutoFill cache in the App Group keychain.
///
/// The app stores `autofill_credentials` and `autofill_passkeys` behind
/// `.userPresence` (Face ID, Touch ID or the device passcode) and keeps them
/// when the vault locks (docs/passkeys.md). Reads here never prompt on their
/// own: a protected item reports `.authRequired` until `unlock` succeeded for
/// the current request; after that every read uses the same authenticated
/// context, so there is exactly one prompt per request (see `reset`). Decrypted data only lives in this
/// process's memory.
enum VaultCache {
    static let appGroup = "group.net.geraldhofbauer.passbubble"
    static let credentialsAccount = "autofill_credentials"
    static let passkeysAccount = "autofill_passkeys"

    /// Keychain access group shared by the app and the extension. iOS uses
    /// the App Group; macOS uses `$(AppIdentifierPrefix)net.geraldhofbauer.passbubble`,
    /// put into the extension's Info.plist at build time.
    #if os(macOS)
    static let accessGroup = Bundle.main.object(forInfoDictionaryKey: "PBKeychainAccessGroup") as? String
        ?? "ND9MT2PP6B.net.geraldhofbauer.passbubble"
    #else
    static let accessGroup = appGroup
    #endif

    /// The query identifying one item. On macOS the data protection keychain
    /// is required, or the access control is not enforced.
    static func baseQuery(account: String) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: appGroup,
            kSecAttrAccount: account,
            kSecAttrAccessGroup: accessGroup,
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain] = true
        #endif
        return query
    }

    enum Read {
        case data(Data)
        case notFound
        case authRequired
        case failed(OSStatus)
    }

    enum State {
        /// Readable now: unlocked in this run, or stored without protection.
        case ready
        /// Behind Face ID / passcode; `unlock` first.
        case locked
        /// Nothing cached: signed out, or the app was never unlocked.
        case empty
    }

    enum UnlockResult { case unlocked, cancelled, unavailable }

    /// The context that passed `.deviceOwnerAuthentication` in this run.
    private(set) static var unlockedContext: LAContext?

    /// True once the user authenticated in this run. A passkey operation
    /// counts that as its user verification.
    static var isUnlocked: Bool { unlockedContext != nil }

    /// Forgets the unlock. Called at the start of every request and when a
    /// request ends: iOS reuses the extension process, and one request's
    /// Face ID must not open the next one (nor count as its user verification).
    static func reset() {
        unlockedContext?.invalidate()
        unlockedContext = nil
    }

    static func read(account: String) -> Read {
        let context: LAContext
        if let unlocked = unlockedContext {
            context = unlocked
        } else {
            context = LAContext()
            context.interactionNotAllowed = true
        }
        var query = baseQuery(account: account)
        query[kSecReturnData] = true
        query[kSecUseAuthenticationContext] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return (result as? Data).map { .data($0) } ?? .notFound
        case errSecItemNotFound:
            return .notFound
        case errSecInteractionNotAllowed, errSecAuthFailed:
            return .authRequired
        default:
            return .failed(status)
        }
    }

    static func data(account: String) -> Data? {
        if case .data(let d) = read(account: account) { return d }
        return nil
    }

    /// What the cache looks like right now, without prompting.
    static func state() -> State {
        if isUnlocked { return .ready }
        var sawItem = false
        for account in [credentialsAccount, passkeysAccount] {
            switch read(account: account) {
            case .data: sawItem = true
            case .notFound: continue
            case .authRequired, .failed: return .locked
            }
        }
        return sawItem ? .ready : .empty
    }

    /// One Face ID / Touch ID / passcode prompt. On success every later read
    /// in this run uses the authenticated context and does not prompt again.
    /// Calls back on the main queue.
    static func unlock(reason: String, completion: @escaping (UnlockResult) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(.unavailable) }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, err in
            DispatchQueue.main.async {
                if ok {
                    unlockedContext = context
                    completion(.unlocked)
                } else if (err as? LAError)?.code == .passcodeNotSet {
                    completion(.unavailable)
                } else {
                    completion(.cancelled)
                }
            }
        }
    }
}

// MARK: - User verification

enum UserVerification {
    enum Outcome { case verified, cancelled, unavailable }

    /// Face ID / Touch ID with passcode fallback. Calls back on the main queue.
    /// `.unavailable` means no device passcode is set, so nothing can be verified.
    static func verify(reason: String, completion: @escaping (Outcome) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(.unavailable) }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, err in
            let passcodeGone = (err as? LAError)?.code == .passcodeNotSet
            DispatchQueue.main.async { completion(ok ? .verified : (passcodeGone ? .unavailable : .cancelled)) }
        }
    }
}
