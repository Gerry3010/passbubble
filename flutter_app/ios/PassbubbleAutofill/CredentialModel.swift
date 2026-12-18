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

import CryptoKit
import Foundation

// Shared by the iOS and the macOS AutoFill extension.

// MARK: - Model

/// One entry as cached by the Flutter app (`iosSyncCredentials`). Every field
/// is optional on decode so older and newer payloads both load.
struct Credential: Decodable {
    struct Field: Decodable {
        let label: String
        let type: String
        let value: String

        /// Set for `type: "totp"` with a usable key (own `totp_*` options).
        let otp: TOTP?

        /// Types the app sends: text, password, totp, url, email, phone, note, ssh.
        var isSecret: Bool {
            ["password", "totp", "ssh", "hidden", "secret", "pin"].contains(type.lowercased())
        }

        var isMultiline: Bool { ["note", "ssh"].contains(type.lowercased()) }

        enum CodingKeys: String, CodingKey {
            case label, name, type, value
            case totpAlgorithm = "totp_algorithm", totpDigits = "totp_digits", totpPeriod = "totp_period"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = (try? c.decode(String.self, forKey: .label))
                ?? (try? c.decode(String.self, forKey: .name)) ?? ""
            type = (try? c.decode(String.self, forKey: .type)) ?? "text"
            value = (try? c.decode(String.self, forKey: .value)) ?? ""
            otp = type.lowercased() == "totp"
                ? TOTP(secretOrURI: value,
                       algorithm: try? c.decode(String.self, forKey: .totpAlgorithm),
                       digits: try? c.decode(Int.self, forKey: .totpDigits),
                       period: try? c.decode(Int.self, forKey: .totpPeriod))
                : nil
        }
    }

    let id: String
    let name: String
    let url: String
    let type: String
    let username: String
    let password: String
    let notes: String
    let fields: [Field]
    let favorite: Bool
    let otp: TOTP?

    enum CodingKeys: String, CodingKey {
        case id, name, url, type, username, password, totp, notes, fields, favorite
        case totpAlgorithm = "totp_algorithm", totpDigits = "totp_digits", totpPeriod = "totp_period"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        password = (try? c.decode(String.self, forKey: .password)) ?? ""
        notes = (try? c.decode(String.self, forKey: .notes)) ?? ""
        fields = (try? c.decode([Field].self, forKey: .fields)) ?? []
        favorite = (try? c.decode(Bool.self, forKey: .favorite)) ?? false
        let secret = (try? c.decode(String.self, forKey: .totp)) ?? ""
        otp = TOTP(
            secretOrURI: secret,
            algorithm: try? c.decode(String.self, forKey: .totpAlgorithm),
            digits: try? c.decode(Int.self, forKey: .totpDigits),
            period: try? c.decode(Int.self, forKey: .totpPeriod))
    }

    /// Reads + decodes the cached credentials from the shared keychain.
    /// Empty while the cache is locked; see VaultCache.
    static func loadAll() -> [Credential] {
        guard let data = VaultCache.data(account: VaultCache.credentialsAccount),
              let creds = try? JSONDecoder().decode([Credential].self, from: data) else { return [] }
        return creds
    }

    // MARK: Matching

    var host: String? { Self.host(from: url) }

    var indexLetter: String {
        guard let first = name.trimmingCharacters(in: .whitespaces).uppercased().first,
              first.isLetter, first.isASCII else { return "#" }
        return String(first)
    }

    func matches(query q: String) -> Bool {
        name.lowercased().contains(q)
            || username.lowercased().contains(q)
            || url.lowercased().contains(q)
            || notes.lowercased().contains(q)
            || fields.contains { !$0.isSecret && $0.value.lowercased().contains(q) }
    }

    /// Same site: equal hosts or one a subdomain of the other
    /// ("accounts.hetzner.com" ↔ "hetzner.com"). Entries without a URL match
    /// when their name contains the site's main label ("Hetzner Online").
    func matches(hosts: [String]) -> Bool {
        guard !hosts.isEmpty else { return false }
        if let h = host {
            return hosts.contains { $0 == h || $0.hasSuffix("." + h) || h.hasSuffix("." + $0) }
        }
        let lowerName = name.lowercased()
        return hosts.contains { site in
            guard let label = Self.mainLabel(of: site), label.count >= 4 else { return false }
            return lowerName.contains(label)
        }
    }

    /// Extracts the host, tolerating scheme-less entries ("example.com") by
    /// retrying with an "https://" prefix; strips a leading "www.".
    static func host(from urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let raw = URL(string: trimmed)?.host ?? URL(string: "https://\(trimmed)")?.host
        guard var h = raw, !h.isEmpty else { return nil }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h.lowercased()
    }

    /// "accounts.hetzner.com" → "hetzner" (second-to-last label).
    private static func mainLabel(of host: String) -> String? {
        let parts = host.split(separator: ".")
        guard parts.count >= 2 else { return parts.first.map(String.init) }
        return String(parts[parts.count - 2])
    }
}

// MARK: - TOTP (RFC 6238)

struct TOTP {
    enum Algorithm { case sha1, sha256, sha512 }

    let key: Data
    let algorithm: Algorithm
    let digits: Int
    let period: Int

    /// Accepts a bare base32 secret or an `otpauth://totp/…?secret=…` URI.
    /// Explicit parameters win over those in the URI; defaults are SHA1, 6, 30.
    init?(secretOrURI: String, algorithm: String?, digits: Int?, period: Int?) {
        let trimmed = secretOrURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var secret = trimmed
        var uriAlgo: String?, uriDigits: Int?, uriPeriod: Int?
        if trimmed.lowercased().hasPrefix("otpauth://"),
           let comps = URLComponents(string: trimmed) {
            let items = comps.queryItems ?? []
            func item(_ n: String) -> String? { items.first { $0.name.lowercased() == n }?.value }
            secret = item("secret") ?? ""
            uriAlgo = item("algorithm")
            uriDigits = item("digits").flatMap(Int.init)
            uriPeriod = item("period").flatMap(Int.init)
        }
        guard let key = Self.base32Decode(secret), !key.isEmpty else { return nil }
        self.key = key
        switch (algorithm ?? uriAlgo ?? "SHA1").uppercased().replacingOccurrences(of: "-", with: "") {
        case "SHA256": self.algorithm = .sha256
        case "SHA512": self.algorithm = .sha512
        default: self.algorithm = .sha1
        }
        let d = digits ?? uriDigits ?? 6
        self.digits = (6...10).contains(d) ? d : 6
        let p = period ?? uriPeriod ?? 30
        self.period = p > 0 ? p : 30
    }

    func code(at date: Date = Date()) -> String? {
        var counter = UInt64(date.timeIntervalSince1970 / Double(period)).bigEndian
        let counterData = Data(bytes: &counter, count: 8)
        let symmetric = SymmetricKey(data: key)
        let hash: Data
        switch algorithm {
        case .sha1: hash = Data(HMAC<Insecure.SHA1>.authenticationCode(for: counterData, using: symmetric))
        case .sha256: hash = Data(HMAC<SHA256>.authenticationCode(for: counterData, using: symmetric))
        case .sha512: hash = Data(HMAC<SHA512>.authenticationCode(for: counterData, using: symmetric))
        }
        let offset = Int(hash[hash.count - 1] & 0x0f)
        let binary = (UInt64(hash[offset] & 0x7f) << 24)
            | (UInt64(hash[offset + 1]) << 16)
            | (UInt64(hash[offset + 2]) << 8)
            | UInt64(hash[offset + 3])
        var modulus: UInt64 = 1
        for _ in 0..<digits { modulus *= 10 }
        let value = String(binary % modulus)
        return String(repeating: "0", count: max(0, digits - value.count)) + value
    }

    func secondsRemaining(at date: Date = Date()) -> Int {
        period - (Int(date.timeIntervalSince1970) % period)
    }

    /// RFC 4648 base32 decode (uppercase, no padding required), tolerant of
    /// lowercase, spaces and "=" padding as stored in entries.
    private static func base32Decode(_ input: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        let clean = input.uppercased().filter { $0 != "=" && $0 != " " && $0 != "-" }
        guard !clean.isEmpty else { return nil }
        var bits = 0, value = 0
        var out = [UInt8]()
        for ch in clean {
            guard let idx = alphabet.firstIndex(of: ch) else { return nil }
            value = ((value << 5) | idx) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((value >> bits) & 0xff))
            }
        }
        return Data(out)
    }
}
