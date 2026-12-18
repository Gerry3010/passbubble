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

// Unlocking the vault with a FIDO2 security key (a YubiKey, or an iPhone
// through PhoneKey). The key's hmac-secret extension gives a 32-byte secret
// that only this key can produce for a given credential and salt; HKDF turns
// it into the key that wraps the vault's master key, like the PIN does. The
// server is not involved. See docs/security-keys.md.

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/vault_crypto.dart';

export 'security_key_backend_stub.dart'
    if (dart.library.ffi) 'security_key_backend_ffi.dart';

/// The relying party id the credentials are made for. libfido2 takes any
/// string; it only has to stay the same.
const securityKeyRpId = 'net.geraldhofbauer.passbubble.unlock';

enum SecurityKeyError {
  /// No FIDO2 key connected.
  noDevice,

  /// The key wants its PIN; ask for it and try again.
  pinRequired,
  pinInvalid,

  /// PIN or fingerprint blocked on the key.
  blocked,

  /// Cancelled or timed out on the key.
  cancelled,

  /// The key has neither a PIN nor built-in verification (fingerprint).
  noUserVerification,

  /// The key does not support hmac-secret.
  noHmacSecret,

  /// None of the enrolled credentials is on the connected key.
  notThisKey,

  /// No key is enrolled on this device.
  notEnrolled,

  failed,
}

class SecurityKeyException implements Exception {
  final SecurityKeyError error;
  final String detail;
  const SecurityKeyException(this.error, [this.detail = '']);

  /// What to tell the user.
  String get message => switch (error) {
        SecurityKeyError.noDevice =>
          'No security key found. Plug it in, or connect the phone running PhoneKey, and try again.',
        SecurityKeyError.pinRequired => 'Enter the PIN of your security key.',
        SecurityKeyError.pinInvalid => 'Wrong security key PIN.',
        SecurityKeyError.blocked =>
          'The security key is blocked. Unblock it first, then try again.',
        SecurityKeyError.cancelled => 'Cancelled or timed out on the security key.',
        SecurityKeyError.noUserVerification =>
          'This key has no PIN and no fingerprint. Set a PIN on it first, '
              'for example with "fido2-token -S".',
        SecurityKeyError.noHmacSecret =>
          'This key cannot unlock Passbubble: it does not support hmac-secret.',
        SecurityKeyError.notThisKey =>
          'This security key is not set up to unlock this vault.',
        SecurityKeyError.notEnrolled => 'No security key is set up on this device.',
        SecurityKeyError.failed =>
          detail.isEmpty ? 'Security key error.' : 'Security key error: $detail',
      };

  @override
  String toString() => 'SecurityKeyException($error${detail.isEmpty ? '' : ', $detail'})';
}

/// A new credential on a key, and its secret for the salt it was made with.
class SecurityKeyEnrollment {
  final Uint8List credentialId;
  final Uint8List secret;
  final String deviceName;
  const SecurityKeyEnrollment(this.credentialId, this.secret, this.deviceName);
}

/// The secret of whichever enrolled credential the connected key holds.
class SecurityKeyAssertion {
  final Uint8List credentialId;
  final Uint8List secret;
  const SecurityKeyAssertion(this.credentialId, this.secret);
}

/// Talks to FIDO2 keys. Every call waits for the user on the key (touch,
/// fingerprint, Touch ID on the phone) and runs off the UI isolate.
abstract class SecurityKeyBackend {
  /// Whether this platform can talk to keys at all (libfido2 found).
  bool get isAvailable;

  /// Creates a credential with hmac-secret on the connected key and reads its
  /// secret for [salt]. The user confirms twice. [pin] is the key's PIN, when
  /// it asked for one.
  Future<SecurityKeyEnrollment> enroll({required Uint8List salt, String? pin});

  /// The secret for [salt] of whichever of [credentialIds] a connected key
  /// holds. The user confirms once.
  Future<SecurityKeyAssertion> secret({
    required List<Uint8List> credentialIds,
    required Uint8List salt,
    String? pin,
  });
}

/// One key enrolled on this device. [wrapped] is the master key, encrypted
/// with the key derived from this credential's secret.
class EnrolledSecurityKey {
  final String id;
  final String name;
  final Uint8List credentialId;
  final Uint8List wrapped;
  final DateTime createdAt;

  const EnrolledSecurityKey({
    required this.id,
    required this.name,
    required this.credentialId,
    required this.wrapped,
    required this.createdAt,
  });

  Map<String, Object> toJson() => {
        'id': id,
        'name': name,
        'credential_id': base64.encode(credentialId),
        'wrapped': base64.encode(wrapped),
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  static EnrolledSecurityKey? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return EnrolledSecurityKey(
        id: json['id'] as String,
        name: (json['name'] as String?) ?? '',
        credentialId: base64.decode(json['credential_id'] as String),
        wrapped: base64.decode(json['wrapped'] as String),
        createdAt: DateTime.tryParse((json['created_at'] as String?) ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    } catch (_) {
      return null;
    }
  }

  static List<EnrolledSecurityKey> listFromJson(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [for (final e in list) ?EnrolledSecurityKey.fromJson(e)];
    } catch (_) {
      return const [];
    }
  }

  static String listToJson(List<EnrolledSecurityKey> keys) =>
      jsonEncode([for (final k in keys) k.toJson()]);
}

/// Wraps and unwraps the master key with a security key's secret.
class SecurityKeyCrypto {
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final _label = utf8.encode('passbubble/security-key-unlock/v1');

  static Future<SecretKey> _wrappingKey(Uint8List secret, Uint8List credentialId) =>
      _hkdf.deriveKey(secretKey: SecretKey(secret), nonce: _label, info: credentialId);

  static Future<Uint8List> wrap(
          Uint8List masterKey, Uint8List secret, Uint8List credentialId) async =>
      VaultCrypto.encrypt(await _wrappingKey(secret, credentialId), masterKey);

  /// Throws when [secret] is not the one the master key was wrapped with.
  static Future<Uint8List> unwrap(
          Uint8List wrapped, Uint8List secret, Uint8List credentialId) async =>
      VaultCrypto.decrypt(await _wrappingKey(secret, credentialId), wrapped);
}
