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

// The sésame approval screen end to end, with relay, passkey, keychain and
// vault replaced: what it shows, when it lets you approve, what it sends.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/sesame/sesame_api.dart';
import 'package:passbubble/core/sesame/sesame_canon.dart' as canon;
import 'package:passbubble/core/sesame/sesame_hpke.dart' as hpke;
import 'package:passbubble/core/sesame/sesame_passkey.dart';
import 'package:passbubble/core/sesame/sesame_pins.dart';
import 'package:passbubble/core/sesame/sesame_resolve.dart';
import 'package:passbubble/features/sesame/sesame_request_screen.dart';

final _vector = (jsonDecode(File('test/fixtures/sesame/hpke.json').readAsStringSync()) as List).first as Map<String, dynamic>;

SesameAppRequest _request({DateTime? decidedAt, String status = 'open'}) => SesameAppRequest(
      id: '7d4c1a52-8a8e-4a37-8f0e-2b0f0f6c1c11',
      title: 'Stripe-Schlüssel',
      description: 'für den Abgleich',
      status: status,
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      target: SesameTarget(
        name: 'stripe-sync',
        host: 'hs-gallery',
        publicKey: _vector['public_key'] as String,
        fingerprint: _vector['fingerprint'] as String,
        decidedAt: decidedAt ?? DateTime.now().subtract(const Duration(days: 3)),
        passbubble: true,
      ),
      fields: const [SesameFieldRef(id: 'f-1', key: 'stripe_key', title: 'Stripe live → Secret Key', entry: 'Stripe live', field: 'Secret Key')],
    );

const _entry = VaultEntry(id: '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0', name: 'Stripe live', type: 'api-key', data: {
  'username': 'ops@example.com',
  'custom_fields': [
    {'label': 'Secret Key', 'value': 'sk_live_51Hxyz0123456789'}
  ],
});

class _FakeApi extends SesameApi {
  _FakeApi(this.req);
  final SesameAppRequest req;
  List<SealedField>? filled;
  SesameAssertion? assertion;

  @override
  Future<SesameAppRequest> request(String id) async => req;

  @override
  Future<void> fill(String id, List<SealedField> fields, SesameAssertion assertion) async {
    filled = fields;
    this.assertion = assertion;
  }
}

class _FakePasskey extends SesamePasskey {
  String? challenge;
  String? rpId;
  @override
  Future<SesameAssertion> getAssertion({required String rpId, required String challenge, List<String> allowCredentials = const []}) async {
    this.rpId = rpId;
    this.challenge = challenge;
    return const SesameAssertion(credentialId: 'Y3JlZA', clientDataJSON: 'Y2Q', authenticatorData: 'YWQ', signature: 'c2ln');
  }
}

class _MemoryPins extends TargetPinStore {
  _MemoryPins([this.pin]);
  TargetPin? pin;
  String? remembered;
  @override
  Future<TargetPin?> get(String target) async => pin;
  @override
  Future<void> remember(String target, String fingerprint, DateTime now) async => remembered = fingerprint;
}

Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(child: MaterialApp(home: screen)));
  // SHA-256 and X25519 are pure Dart: their futures finish while pumping.
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the field, seals it and approves with the passkey', (tester) async {
    final api = _FakeApi(_request());
    final passkey = _FakePasskey();
    final pins = _MemoryPins();
    await _pump(
      tester,
      SesameRequestScreen(requestId: 'x', api: api, passkey: passkey, pins: pins, loadEntries: (_) async => [_entry]),
    );

    expect(find.text('stripe-sync'), findsOneWidget);
    expect(find.text('Stripe live → Secret Key'), findsOneWidget);
    expect(find.text('from Stripe live · ops@example.com · 0f1e2d3c'), findsOneWidget);
    expect(find.text('24 characters, ends in 6789'), findsOneWidget);
    expect(find.textContaining('First request from stripe-sync'), findsOneWidget);
    expect(find.textContaining('sk_live'), findsNothing, reason: 'the value itself never shows');

    await tester.tap(find.text('APPROVE WITH PASSKEY'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Approved. Only stripe-sync can open it.'), findsOneWidget);
    expect(passkey.rpId, 'sesame.geraldhofbauer.net');
    expect(pins.remembered, _vector['fingerprint']);
    final f = api.filled!.single;
    expect(f.entryId, _entry.id);
    // The target can open exactly this value with the reference in the aad.
    final aad = canon.secretAADv2(api.req.id, 'stripe-sync', 'f-1', 'stripe_key', _entry.id, 'Secret Key');
    final pt = await hpke.open(canon.fromB64url(_vector['private_key'] as String), canon.fromB64url(f.enc), aad, canon.fromB64url(f.ct));
    expect(utf8.decode(pt), 'sk_live_51Hxyz0123456789');
    // And the passkey signed fill/v1 over that ciphertext.
    final digest = await hpke.digest(canon.fromB64url(f.enc), canon.fromB64url(f.ct));
    final want = await canon.challenge(
        canon.fillValues(api.req.id, 'stripe-sync', _vector['fingerprint'] as String, [(fieldId: 'f-1', digest: digest)]));
    expect(passkey.challenge, canon.b64url(want));
  });

  testWidgets('a changed key blocks approval until confirmed', (tester) async {
    final pins = _MemoryPins(TargetPin(fingerprint: '0000-0000-0000-0000-0000', firstSeen: DateTime(2026)));
    await _pump(
      tester,
      SesameRequestScreen(requestId: 'x', api: _FakeApi(_request()), passkey: _FakePasskey(), pins: pins, loadEntries: (_) async => [_entry]),
    );
    expect(find.textContaining('changed since you last approved'), findsOneWidget);
    bool approveEnabled() => tester.widget<ElevatedButton>(find.ancestor(of: find.text('APPROVE WITH PASSKEY'), matching: find.byType(ElevatedButton))).onPressed != null;
    expect(approveEnabled(), isFalse);
    await tester.tap(find.text('I checked the new key'));
    await tester.pumpAndSettle();
    expect(approveEnabled(), isTrue);
  });

  testWidgets('a young target gets the red warning; a missing entry blocks', (tester) async {
    await _pump(
      tester,
      SesameRequestScreen(
        requestId: 'x',
        api: _FakeApi(_request(decidedAt: DateTime.now().subtract(const Duration(hours: 2)))),
        passkey: _FakePasskey(),
        pins: _MemoryPins(),
        loadEntries: (_) async => const [],
      ),
    );
    expect(find.textContaining('approved less than a day ago'), findsOneWidget);
    expect(find.text('No entry with this exact name in your vault.'), findsOneWidget);
    expect(find.text('TYPE IT YOURSELF IN SÉSAME'), findsOneWidget);
    expect(find.text('DECLINE IN SÉSAME'), findsOneWidget);
  });
}
