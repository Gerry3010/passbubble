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

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/sesame/sesame_passkey.dart';
import 'package:passbubble/core/sesame/sesame_probe.dart';

String _b64url(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');

void main() {
  group('parseBeginOptions', () {
    test('reads challenge and rpId from go-webauthn options', () {
      final o = parseBeginOptions(jsonDecode(
        '{"publicKey":{"challenge":"abc_-1","timeout":300000,"rpId":"sesame.geraldhofbauer.net","userVerification":"required"}}',
      ));
      expect(o.challenge, 'abc_-1');
      expect(o.rpId, 'sesame.geraldhofbauer.net');
    });

    test('rejects options without a challenge', () {
      expect(() => parseBeginOptions({'publicKey': {'rpId': 'x'}}), throwsFormatException);
      expect(() => parseBeginOptions([]), throwsFormatException);
    });
  });

  group('ceremonyCookie', () {
    test('keeps only name=value of the ceremony cookie', () {
      expect(
        ceremonyCookie([
          'other=1; Path=/',
          'sesame_ceremony=c1a2; Path=/api; Max-Age=300; HttpOnly; Secure; SameSite=Strict',
        ]),
        'sesame_ceremony=c1a2',
      );
    });

    test('a cleared or absent cookie counts as missing', () {
      expect(ceremonyCookie(['sesame_ceremony=; Path=/api; Max-Age=0']), isNull);
      expect(ceremonyCookie(null), isNull);
    });
  });

  test('readClientData decodes type and origin', () {
    final cd = readClientData(_b64url(
      '{"type":"webauthn.get","challenge":"abc","origin":"https://sesame.geraldhofbauer.net","crossOrigin":false}',
    ));
    expect(cd.type, 'webauthn.get');
    expect(cd.origin, 'https://sesame.geraldhofbauer.net');
    expect(cd.crossOrigin, isFalse);
  });

  group('SesameAssertion', () {
    test('maps the channel result to the WebAuthn JSON a server expects', () {
      final a = SesameAssertion.fromChannel({
        'credentialId': 'Y3JlZA',
        'clientDataJSON': 'Y2Q',
        'authenticatorData': 'YWQ',
        'signature': 'c2ln',
        'userHandle': 'dWg',
      });
      expect(a.toWebAuthnJson(), {
        'id': 'Y3JlZA',
        'rawId': 'Y3JlZA',
        'type': 'public-key',
        'response': {
          'clientDataJSON': 'Y2Q',
          'authenticatorData': 'YWQ',
          'signature': 'c2ln',
          'userHandle': 'dWg',
        },
      });
    });

    test("sésame's own actions get its field names, as the relay reads them strictly", () {
      final a = SesameAssertion.fromChannel({
        'credentialId': 'Y3JlZA',
        'clientDataJSON': 'Y2Q',
        'authenticatorData': 'YWQ',
        'signature': 'c2ln',
        'userHandle': 'dWg',
      });
      expect(a.toSesameJson(), {
        'credential_id': 'Y3JlZA',
        'authenticator_data': 'YWQ',
        'client_data_json': 'Y2Q',
        'signature': 'c2ln',
        'user_handle': 'dWg',
      });
      final noHandle = SesameAssertion.fromChannel({
        'credentialId': 'a',
        'clientDataJSON': 'b',
        'authenticatorData': 'c',
        'signature': 'd',
      });
      expect(noHandle.toSesameJson().containsKey('user_handle'), isFalse);
    });

    test('userHandle is optional, the other fields are not', () {
      final a = SesameAssertion.fromChannel({
        'credentialId': 'a',
        'clientDataJSON': 'b',
        'authenticatorData': 'c',
        'signature': 'd',
      });
      expect((a.toWebAuthnJson()['response'] as Map).containsKey('userHandle'), isFalse);
      expect(() => SesameAssertion.fromChannel({'credentialId': 'a'}), throwsFormatException);
    });
  });
}
