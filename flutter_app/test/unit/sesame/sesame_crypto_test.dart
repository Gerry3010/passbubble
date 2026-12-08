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

// The app must produce exactly what sésame (Go, browser, Python) produces:
// same canonical form, same HPKE suite. The vectors under
// test/fixtures/sesame are copies of sésame's testdata/vectors.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/sesame/sesame_canon.dart' as canon;
import 'package:passbubble/core/sesame/sesame_hpke.dart' as hpke;

dynamic _fixture(String name) => jsonDecode(File('test/fixtures/sesame/$name').readAsStringSync());

List<Object> _values(List<dynamic> raw) => [
      for (final v in raw)
        if (v is List) _values(v) else v as Object
    ];

void main() {
  final canonSet = _fixture('canon.json') as Map<String, dynamic>;
  final valid = (canonSet['valid'] as List).cast<Map<String, dynamic>>();
  String named(String n) => valid.firstWhere((v) => v['name'] == n)['canonical'] as String;

  group('canonical form', () {
    for (final v in valid) {
      test('same as Go: ${v['name']}', () async {
        final got = canon.encode(_values(v['values'] as List));
        expect(got, v['canonical']);
        final sum = await canon.challenge(_values(v['values'] as List));
        expect(sum.map((b) => b.toRadixString(16).padLeft(2, '0')).join(), v['sha256']);
      });
    }

    test('rejects the same characters as Go', () {
      for (final s in (canonSet['invalid_text'] as List).cast<String>()) {
        expect(() => canon.checkText(s), throwsA(isA<canon.CanonException>()), reason: jsonEncode(s));
      }
    });

    test('allows everyday text', () {
      for (final s in ['', 'systemctl', 'Grüße ß', 'a b', '"x"', 'emoji 🔑', '日本', 'Stripe live → Secret Key']) {
        expect(() => canon.checkText(s), returnsNormally, reason: s);
      }
    });

    test('fill/v1 and secret/v2 builders match the vectors', () {
      expect(
        canon.encode(canon.fillValues('7d4c1a52-8a8e-4a37-8f0e-2b0f0f6c1c11', 'trieur', 'a1b2-c3d4-e5f6-0718-293a', [
          (fieldId: 'f-1', digest: '00ff'),
          (fieldId: 'f-2', digest: 'ee11'),
        ])),
        named('fill'),
      );
      const req = '7d4c1a52-8a8e-4a37-8f0e-2b0f0f6c1c11';
      expect(
        utf8.decode(canon.secretAADv2(req, 'stripe-sync', 'f-1', 'stripe_key', '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0', 'Secret Key')),
        named('secret-aad-v2'),
      );
      expect(utf8.decode(canon.secretAADv2(req, 'stripe-sync', 'f-1', 'stripe_key', '', 'Secret Key')), named('secret-aad-v2-typed'));
    });
  });

  group('HPKE', () {
    final vectors = [
      ...(_fixture('hpke.json') as List).cast<Map<String, dynamic>>(),
      ...(_fixture('hpke-web.json') as List).cast<Map<String, dynamic>>(),
    ];

    for (final v in vectors) {
      test('opens sésame vector ${v['name']} and checks the fingerprint', () async {
        final pt = await hpke.open(
          canon.fromB64url(v['private_key'] as String),
          canon.fromB64url(v['enc'] as String),
          canon.fromB64url(v['aad'] as String),
          canon.fromB64url(v['ct'] as String),
        );
        expect(utf8.decode(pt), v['plaintext']);
        expect(await canon.fingerprint(canon.fromB64url(v['public_key'] as String)), v['fingerprint']);
      });
    }

    test('a changed aad does not open', () async {
      final v = vectors.first;
      final aad = canon.fromB64url(v['aad'] as String).toList()..[0] ^= 1;
      expect(
        () => hpke.open(canon.fromB64url(v['private_key'] as String), canon.fromB64url(v['enc'] as String), aad,
            canon.fromB64url(v['ct'] as String)),
        throwsA(anything),
      );
    });

    test('seal → open round trip with the secret/v2 aad', () async {
      final v = vectors.first;
      final pub = canon.fromB64url(v['public_key'] as String);
      final aad = canon.secretAADv2('r', 'stripe-sync', 'f-1', 'stripe_key', 'e', 'Secret Key');
      final sealed = await hpke.seal(pub, aad, utf8.encode('sk_live_51Hxyz'));
      expect(sealed.enc.length, 32);
      expect(sealed.ct.length, 'sk_live_51Hxyz'.length + 16);
      final pt = await hpke.open(canon.fromB64url(v['private_key'] as String), sealed.enc, aad, sealed.ct);
      expect(utf8.decode(pt), 'sk_live_51Hxyz');
      expect(await hpke.digest(sealed.enc, sealed.ct), hasLength(64));
    });
  });
}
