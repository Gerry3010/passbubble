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

// Resolving a reference, pinning targets and preparing the fill.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/sesame/sesame_api.dart';
import 'package:passbubble/core/sesame/sesame_approve.dart';
import 'package:passbubble/core/sesame/sesame_canon.dart' as canon;
import 'package:passbubble/core/sesame/sesame_hpke.dart' as hpke;
import 'package:passbubble/core/sesame/sesame_pins.dart';
import 'package:passbubble/core/sesame/sesame_resolve.dart';

const _live = VaultEntry(id: '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0', name: 'Stripe live', type: 'api-key', data: {
  'username': 'ops@example.com',
  'password': 'pw',
  'notes': '',
  'custom_fields': [
    {'label': 'Secret Key', 'value': 'sk_live_51Hxyz0123456789', 'type': 'password'},
    {'label': 'Contract', 'value': 'x', 'type': 'file'},
    {'label': 'Twice', 'value': 'a'},
    {'label': 'Twice', 'value': 'b'},
    {'label': 'password', 'value': 'custom-pw'},
  ],
  'passkeys': [
    {'credential_id': 'c'}
  ],
});
const _liveCopy = VaultEntry(id: '11111111-2222-3333-4444-555555555555', name: 'Stripe live', type: 'api-key', data: {
  'host': 'dashboard.stripe.com',
  'custom_fields': [
    {'label': 'Secret Key', 'value': 'sk_live_other'}
  ],
});
const _test = VaultEntry(id: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee', name: 'Stripe test', type: 'api-key', data: {
  'custom_fields': [
    {'label': 'Secret Key', 'value': 'sk_test_x'}
  ],
});

void main() {
  group('resolve', () {
    test('finds the custom field of the one entry with that exact name', () {
      final r = resolve([_live, _test], 'Stripe live', 'Secret Key');
      expect(r, isA<Resolved>());
      expect((r as Resolved).entry.id, _live.id);
      expect(r.value, 'sk_live_51Hxyz0123456789');
    });

    test('names are exact; id: picks by id', () {
      expect(resolve([_live], 'stripe live', 'Secret Key'), isA<EntryNotFound>());
      expect(resolve([_live], 'Stripe', 'Secret Key'), isA<EntryNotFound>());
      final byId = resolve([_live, _liveCopy], 'id:${_live.id.toUpperCase()}', 'Secret Key');
      expect((byId as Resolved).entry.id, _live.id);
    });

    test('two entries with the same name need a choice', () {
      final r = resolve([_live, _liveCopy], 'Stripe live', 'Secret Key');
      expect(r, isA<Ambiguous>());
      expect((r as Ambiguous).candidates.map((e) => e.hint), ['ops@example.com', 'dashboard.stripe.com']);
      final chosen = resolve([_live, _liveCopy], 'Stripe live', 'Secret Key', chosenEntryId: _liveCopy.id);
      expect((chosen as Resolved).value, 'sk_live_other');
      expect(resolve([_live, _liveCopy], 'Stripe live', 'Secret Key', chosenEntryId: _test.id), isA<Ambiguous>());
    });

    test('built-in keys first, feld: forces the custom field', () {
      expect((resolve([_live], 'Stripe live', 'password') as Resolved).value, 'pw');
      expect((resolve([_live], 'Stripe live', 'feld:password') as Resolved).value, 'custom-pw');
    });

    test('missing, empty and undeliverable fields', () {
      expect(resolve([_live], 'Stripe live', 'Publishable Key'), isA<FieldMissing>());
      expect(resolve([_live], 'Stripe live', 'notes'), isA<FieldMissing>());
      expect(resolve([_live], 'Stripe live', 'passkeys'), isA<NotDeliverable>());
      expect(resolve([_live], 'Stripe live', 'Contract'), isA<NotDeliverable>());
      expect(resolve([_live], 'Stripe live', 'Twice'), isA<NotDeliverable>());
      final big = VaultEntry(id: 'b', name: 'Big', type: 'note', data: {'notes': 'x' * 4097});
      expect(resolve([big], 'Big', 'notes'), isA<NotDeliverable>());
    });

    test('refMatches works on plaintext metadata before decrypting', () {
      expect(refMatches(id: _live.id, name: 'Stripe live', entryRef: 'Stripe live'), isTrue);
      expect(refMatches(id: _live.id, name: 'other', entryRef: 'id:${_live.id}'), isTrue);
      expect(refMatches(id: _live.id, name: 'other', entryRef: 'Stripe live'), isFalse);
    });

    test('preview hides short values and shows the tail of long ones', () {
      expect(preview('abc'), '3 characters');
      expect(preview('sk_live_51Hxyz0123456789'), '24 characters, ends in 6789');
    });
  });

  group('pins', () {
    final now = DateTime.utc(2026, 12, 8, 12);
    test('first use, known, changed', () {
      expect(pinState(null, 'aaaa'), PinState.firstUse);
      final pin = TargetPin(fingerprint: 'aaaa', firstSeen: now);
      expect(pinState(pin, 'aaaa'), PinState.known);
      expect(pinState(pin, 'bbbb'), PinState.changed);
      expect(TargetPin.fromJson(pin.toJson())!.fingerprint, 'aaaa');
      expect(TargetPin.fromJson('junk'), isNull);
    });

    test('a target approved less than a day ago is young', () {
      expect(isYoung(now.subtract(const Duration(hours: 23)), now), isTrue);
      expect(isYoung(now.subtract(const Duration(hours: 25)), now), isFalse);
      expect(isYoung(null, now), isTrue);
    });
  });

  group('prepareFill', () {
    final v = (jsonDecode(File('test/fixtures/sesame/hpke.json').readAsStringSync()) as List).first as Map<String, dynamic>;
    final req = SesameAppRequest.fromJson({
      'id': '7d4c1a52-8a8e-4a37-8f0e-2b0f0f6c1c11',
      'title': 'Stripe',
      'description': '',
      'status': 'open',
      'expires_at': '2026-12-08T13:00:00Z',
      'target': {
        'name': 'stripe-sync',
        'host': 'hs-gallery',
        'public_key': v['public_key'],
        'fingerprint': v['fingerprint'],
        'decided_at': '2026-12-01T10:00:00Z',
        'passbubble': true,
      },
      'fields': [
        {'id': 'f-1', 'key': 'stripe_key', 'title': 'Stripe live → Secret Key', 'entry': 'Stripe live', 'field': 'Secret Key'}
      ],
    });

    test('seals to the target with the v2 aad and signs exactly those ciphertexts', () async {
      final p = await prepareFill(req, {'f-1': (entryId: _live.id, value: 'sk_live_51Hxyz0123456789')});
      final f = p.fields.single;
      expect(f.entryId, _live.id);
      // The target opens it with the aad it computes from the fetch response.
      final aad = canon.secretAADv2(req.id, 'stripe-sync', 'f-1', 'stripe_key', _live.id, 'Secret Key');
      final pt = await hpke.open(canon.fromB64url(v['private_key'] as String), canon.fromB64url(f.enc), aad, canon.fromB64url(f.ct));
      expect(utf8.decode(pt), 'sk_live_51Hxyz0123456789');
      // And the challenge is fill/v1 over this very ciphertext.
      final d = await hpke.digest(canon.fromB64url(f.enc), canon.fromB64url(f.ct));
      final want = await canon.challenge(canon.fillValues(req.id, 'stripe-sync', v['fingerprint'] as String, [(fieldId: 'f-1', digest: d)]));
      expect(p.challenge, want);
    });

    test('a fingerprint that does not belong to the key stops it', () async {
      final bad = SesameAppRequest(
        id: req.id,
        title: req.title,
        description: '',
        status: 'open',
        expiresAt: req.expiresAt,
        target: SesameTarget(name: 'stripe-sync', host: 'hs-gallery', publicKey: req.target.publicKey, fingerprint: '0000-0000-0000-0000-0000', decidedAt: null, passbubble: true),
        fields: req.fields,
      );
      expect(() => prepareFill(bad, {'f-1': (entryId: _live.id, value: 'x')}), throwsA(isA<FingerprintMismatch>()));
    });
  });
}
