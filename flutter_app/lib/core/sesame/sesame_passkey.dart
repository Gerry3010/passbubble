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

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A WebAuthn assertion produced by the platform authenticator for a sésame
/// passkey. All byte fields are base64url without padding, exactly as the
/// native side returns them.
class SesameAssertion {
  const SesameAssertion({
    required this.credentialId,
    required this.clientDataJSON,
    required this.authenticatorData,
    required this.signature,
    this.userHandle,
  });

  final String credentialId;
  final String clientDataJSON;
  final String authenticatorData;
  final String signature;
  final String? userHandle;

  factory SesameAssertion.fromChannel(Map<Object?, Object?> m) {
    String req(String k) {
      final v = m[k];
      if (v is! String || v.isEmpty) {
        throw const FormatException('sésame passkey: missing field');
      }
      return v;
    }

    final handle = m['userHandle'];
    return SesameAssertion(
      credentialId: req('credentialId'),
      clientDataJSON: req('clientDataJSON'),
      authenticatorData: req('authenticatorData'),
      signature: req('signature'),
      userHandle: handle is String && handle.isNotEmpty ? handle : null,
    );
  }

  /// The JSON shape a WebAuthn server (go-webauthn on the sésame relay)
  /// expects as the body of a `…/finish` call.
  Map<String, Object?> toWebAuthnJson() => {
        'id': credentialId,
        'rawId': credentialId,
        'type': 'public-key',
        'response': {
          'clientDataJSON': clientDataJSON,
          'authenticatorData': authenticatorData,
          'signature': signature,
          if (userHandle != null) 'userHandle': userHandle,
        },
      };

  /// The shape sésame's own signed actions take (`assert.Assertion` on the
  /// relay), e.g. the `assertion` of a fill. The relay reads it strictly:
  /// the WebAuthn shape above is rejected there as an invalid request.
  Map<String, Object?> toSesameJson() => {
        'credential_id': credentialId,
        'authenticator_data': authenticatorData,
        'client_data_json': clientDataJSON,
        'signature': signature,
        if (userHandle != null) 'user_handle': userHandle,
      };
}

/// Why the native side could not produce an assertion.
class SesamePasskeyException implements Exception {
  const SesamePasskeyException(this.code, [this.message]);

  /// `cancelled` (user dismissed the sheet), `unsupported` (no native
  /// implementation on this platform), or `failed` (anything else).
  final String code;
  final String? message;

  @override
  String toString() => 'SesamePasskeyException($code${message == null ? '' : ': $message'})';
}

/// Bridge to the native passkey API (AuthenticationServices on iOS) for the
/// sésame relying party. Passbubble's own vault never uses this: it only
/// signs sésame challenges, so approvals can happen inside the app.
///
/// Channel contract (`net.geraldhofbauer.passbubble/sesame_passkey`):
///
/// `getAssertion` with arguments
///   - `rpId`: String, e.g. `sesame.geraldhofbauer.net`
///   - `challenge`: String, base64url without padding (the raw challenge
///     bytes are what the authenticator signs, unchanged)
///   - `allowCredentials`: `List<String>` of base64url credential IDs; empty
///     means "any discoverable passkey for this RP"
///
/// returns a Map with `credentialId`, `clientDataJSON`, `authenticatorData`,
/// `signature` and `userHandle` (all base64url without padding; `userHandle`
/// may be absent). User verification is required (Face ID / passcode).
///
/// Errors are `PlatformException` with code `cancelled` or `failed`.
class SesamePasskey {
  const SesamePasskey();

  static const MethodChannel _ch =
      MethodChannel('net.geraldhofbauer.passbubble/sesame_passkey');

  /// Only the iOS build has a native implementation so far.
  bool get isSupported => !kIsWeb && Platform.isIOS;

  Future<SesameAssertion> getAssertion({
    required String rpId,
    required String challenge,
    List<String> allowCredentials = const [],
  }) async {
    if (!isSupported) {
      throw const SesamePasskeyException('unsupported');
    }
    try {
      final res = await _ch.invokeMapMethod<Object?, Object?>('getAssertion', {
        'rpId': rpId,
        'challenge': challenge,
        'allowCredentials': allowCredentials,
      });
      if (res == null) throw const SesamePasskeyException('failed', 'empty result');
      return SesameAssertion.fromChannel(res);
    } on PlatformException catch (e) {
      throw SesamePasskeyException(e.code == 'cancelled' ? 'cancelled' : 'failed', e.message);
    } on MissingPluginException {
      throw const SesamePasskeyException('unsupported');
    }
  }
}
