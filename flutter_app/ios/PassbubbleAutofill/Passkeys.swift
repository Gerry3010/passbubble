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

// Passkey authenticator for the AutoFill extension. Follows docs/passkeys.md:
// ES256 only, AAGUID 47683042-7680-4bfb-92d5-9410ed00226d, sign count 0,
// attestation "none", flags 0x1D (assertion) / 0x5D (creation).
//
// Pure Foundation + CryptoKit + Security so it can be unit-tested off-device.

import CryptoKit
import Foundation
import Security

enum PasskeyKeychain {
    static let appGroup = "group.net.geraldhofbauer.passbubble"
    /// Every passkey of the vault (+ entry_id, entry_name), written by the app.
    static let synced = "autofill_passkeys"
    /// Passkeys this extension created that the app has not saved yet.
    static let pending = "pending_passkeys"
}

// MARK: - Record

/// One passkey record. The raw dictionary is kept so unknown keys survive a
/// read-modify-write of `pending_passkeys`.
struct PasskeyRecord {
    let raw: [String: Any]

    var credentialIdB64: String { Self.normalizeB64(raw["credential_id"] as? String ?? "") }
    var credentialId: Data? { Base64URL.decode(credentialIdB64) }
    var rpId: String { (raw["rp_id"] as? String ?? "").lowercased() }
    var rpName: String { raw["rp_name"] as? String ?? "" }
    var userName: String { raw["user_name"] as? String ?? "" }
    var userDisplayName: String { raw["user_display_name"] as? String ?? "" }
    var userHandle: Data? { Base64URL.decode(Self.normalizeB64(raw["user_handle"] as? String ?? "")) }
    var entryId: String { raw["entry_id"] as? String ?? "" }
    var entryName: String { raw["entry_name"] as? String ?? "" }
    var keyAlgorithm: Int { raw["key_algorithm"] as? Int ?? -7 }
    var isPending: Bool { entryId.isEmpty }

    var privateKey: P256.Signing.PrivateKey? {
        guard let der = Base64URL.decode(Self.normalizeB64(raw["private_key"] as? String ?? "")) else { return nil }
        return PasskeyCrypto.privateKey(fromPKCS8: der)
    }

    /// Accept standard base64 too and convert to base64url without padding.
    static func normalizeB64(_ s: String) -> String {
        s.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Store (App Group keychain)

enum PasskeyStore {
    static func loadAll() -> [PasskeyRecord] {
        load(account: PasskeyKeychain.synced) + load(account: PasskeyKeychain.pending)
    }

    static func load(account: String) -> [PasskeyRecord] {
        guard let data = keychainGet(account: account),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.map(PasskeyRecord.init(raw:))
    }

    /// Candidates for a sign-in: same rp id, narrowed by allowCredentials.
    static func candidates(rpId: String, allowed: [Data]) -> [PasskeyRecord] {
        let rp = rpId.lowercased()
        let matching = loadAll().filter { $0.rpId == rp && $0.keyAlgorithm == -7 }
        guard !allowed.isEmpty else { return dedupe(matching) }
        return dedupe(matching.filter { rec in rec.credentialId.map(allowed.contains) ?? false })
    }

    static func find(credentialId: Data) -> PasskeyRecord? {
        loadAll().first { $0.credentialId == credentialId }
    }

    /// A pending passkey is also synced once the app saved it; prefer the
    /// synced copy (it knows its entry).
    private static func dedupe(_ recs: [PasskeyRecord]) -> [PasskeyRecord] {
        var seen = Set<String>()
        return recs.sorted { !$0.isPending && $1.isPending }.filter { seen.insert($0.credentialIdB64).inserted }
    }

    static func appendPending(_ record: [String: Any]) -> Bool {
        var arr = load(account: PasskeyKeychain.pending).map(\.raw)
        arr.append(record)
        guard let data = try? JSONSerialization.data(withJSONObject: arr) else { return false }
        return keychainSet(account: PasskeyKeychain.pending, data: data)
    }

    // MARK: Keychain

    static func keychainGet(account: String) -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: PasskeyKeychain.appGroup,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecAttrAccessGroup: PasskeyKeychain.appGroup,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    static func keychainSet(account: String, data: Data) -> Bool {
        let base: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: PasskeyKeychain.appGroup,
            kSecAttrAccount: account,
            kSecAttrAccessGroup: PasskeyKeychain.appGroup,
        ]
        let update: [CFString: Any] = [kSecValueData: data]
        var status = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData] = data
            add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status == errSecSuccess
    }
}

// MARK: - Authenticator

enum PasskeyCrypto {
    static let aaguid = Data([0x47, 0x68, 0x30, 0x42, 0x76, 0x80, 0x4b, 0xfb,
                              0x92, 0xd5, 0x94, 0x10, 0xed, 0x00, 0x22, 0x6d])
    static let flagsAssertion: UInt8 = 0x1D   // UP | UV | BE | BS
    static let flagsCreation: UInt8 = 0x5D    // UP | UV | BE | BS | AT

    struct Created {
        let record: [String: Any]
        let credentialId: Data
        let attestationObject: Data
    }

    /// Creates a new ES256 passkey and its "none" attestation object.
    static func create(rpId: String, userName: String, userHandle: Data,
                       userDisplayName: String = "", rpName: String = "",
                       now: Date = Date()) -> Created {
        let key = P256.Signing.PrivateKey()
        let credId = randomBytes(16)
        let prf = randomBytes(32)

        var authData = Data(SHA256.hash(data: Data(rpId.utf8)))
        authData.append(flagsCreation)
        authData.append(contentsOf: [0, 0, 0, 0])
        authData.append(aaguid)
        authData.append(contentsOf: [UInt8(credId.count >> 8), UInt8(credId.count & 0xff)])
        authData.append(credId)
        authData.append(coseKey(key.publicKey))

        let attestation = CBOR.map([
            (CBOR.text("fmt"), CBOR.text("none")),
            (CBOR.text("attStmt"), CBOR.map([])),
            (CBOR.text("authData"), CBOR.bytes(authData)),
        ])

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = TimeZone(identifier: "UTC")
        var record: [String: Any] = [
            "credential_id": Base64URL.encode(credId),
            "rp_id": rpId.lowercased(),
            "user_handle": Base64URL.encode(userHandle),
            "user_name": userName,
            "key_algorithm": -7,
            "private_key": Base64URL.encode(key.derRepresentation),
            "sign_count": 0,
            "discoverable": true,
            "prf_secret": Base64URL.encode(prf),
            "created_at": iso.string(from: now),
        ]
        if !rpName.isEmpty { record["rp_name"] = rpName }
        if !userDisplayName.isEmpty { record["user_display_name"] = userDisplayName }
        return Created(record: record, credentialId: credId, attestationObject: attestation)
    }

    struct Assertion {
        let authenticatorData: Data
        let signature: Data
    }

    /// Signs `authenticatorData ‖ clientDataHash` (ECDSA P-256 / SHA-256, DER).
    static func assert(rpId: String, clientDataHash: Data, key: P256.Signing.PrivateKey) throws -> Assertion {
        var authData = Data(SHA256.hash(data: Data(rpId.utf8)))
        authData.append(flagsAssertion)
        authData.append(contentsOf: [0, 0, 0, 0])
        let sig = try key.signature(for: authData + clientDataHash)
        return Assertion(authenticatorData: authData, signature: sig.derRepresentation)
    }

    /// COSE EC2 key {1: 2, 3: -7, -1: 1, -2: x, -3: y}, canonical CBOR.
    static func coseKey(_ pub: P256.Signing.PublicKey) -> Data {
        let raw = pub.rawRepresentation   // x ‖ y, 64 bytes
        return CBOR.map([
            (CBOR.int(1), CBOR.int(2)),
            (CBOR.int(3), CBOR.int(-7)),
            (CBOR.int(-1), CBOR.int(1)),
            (CBOR.int(-2), CBOR.bytes(raw.prefix(32))),
            (CBOR.int(-3), CBOR.bytes(raw.suffix(32))),
        ])
    }

    /// PKCS#8 with or without parameters / public key, or SEC1. CryptoKit
    /// handles the common forms; the fallback pulls the 32-byte scalar out of
    /// the embedded ECPrivateKey (`02 01 01 04 20 <d>`).
    static func privateKey(fromPKCS8 der: Data) -> P256.Signing.PrivateKey? {
        if let k = try? P256.Signing.PrivateKey(derRepresentation: der) { return k }
        let bytes = [UInt8](der)
        let marker: [UInt8] = [0x02, 0x01, 0x01, 0x04, 0x20]
        guard bytes.count >= marker.count + 32 else { return nil }
        for i in 0...(bytes.count - marker.count - 32) where Array(bytes[i..<(i + marker.count)]) == marker {
            let d = Data(bytes[(i + marker.count)..<(i + marker.count + 32)])
            return try? P256.Signing.PrivateKey(rawRepresentation: d)
        }
        return nil
    }

    static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }
}

// MARK: - Minimal canonical CBOR encoder

enum CBOR {
    static func int(_ v: Int) -> Data {
        v >= 0 ? head(major: 0, UInt64(v)) : head(major: 1, UInt64(-1 - v))
    }
    static func bytes(_ d: Data) -> Data { head(major: 2, UInt64(d.count)) + d }
    static func text(_ s: String) -> Data { let u = Data(s.utf8); return head(major: 3, UInt64(u.count)) + u }
    /// Pairs are written in the given order; callers pass canonical order.
    static func map(_ pairs: [(Data, Data)]) -> Data {
        pairs.reduce(head(major: 5, UInt64(pairs.count))) { $0 + $1.0 + $1.1 }
    }

    private static func head(major: UInt8, _ v: UInt64) -> Data {
        let m = major << 5
        switch v {
        case 0..<24: return Data([m | UInt8(v)])
        case 24..<0x100: return Data([m | 24, UInt8(v)])
        case 0x100..<0x10000: return Data([m | 25, UInt8(v >> 8), UInt8(v & 0xff)])
        case 0x10000..<0x1_0000_0000:
            return Data([m | 26] + (0..<4).reversed().map { UInt8((v >> (8 * UInt64($0))) & 0xff) })
        default:
            return Data([m | 27] + (0..<8).reversed().map { UInt8((v >> (8 * UInt64($0))) & 0xff) })
        }
    }
}

// MARK: - base64url

enum Base64URL {
    static func encode(_ d: Data) -> String {
        d.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ s: String) -> Data? {
        guard !s.isEmpty else { return nil }
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b.append("=") }
        return Data(base64Encoded: b)
    }
}
