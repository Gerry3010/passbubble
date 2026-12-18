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

// Unlocking with a FIDO2 key: the wrapping crypto, and enrol → lock →
// unlock in the AuthService against a key simulated in Dart.

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/auth/auth_service.dart';
import 'package:passbubble/core/crypto/vault_crypto.dart';
import 'package:passbubble/core/securitykey/security_key.dart';

import '../../fixtures/fake_vault.dart';

Uint8List _bytes(int n, int seed) => Uint8List.fromList(List.generate(n, (i) => (i * 7 + seed) & 0xff));

/// A key that holds one credential and answers hmac-secret like a real one:
/// the same secret for the same salt, nothing for other credentials.
class _FakeKey implements SecurityKeyBackend {
  final Uint8List credentialId;
  final String name;
  bool wantsPin;
  int confirmations = 0;
  List<Uint8List>? lastAllowList;

  _FakeKey({int seed = 1, this.name = 'PhoneKey', this.wantsPin = false})
      : credentialId = _bytes(16, seed);

  @override
  bool get isAvailable => true;

  Future<Uint8List> _secretFor(Uint8List salt) async => Uint8List.fromList(
      (await Sha256().hash([...credentialId, ...salt])).bytes);

  void _verify(String? pin) {
    if (wantsPin && pin == null) throw const SecurityKeyException(SecurityKeyError.pinRequired);
    if (wantsPin && pin != '4711') throw const SecurityKeyException(SecurityKeyError.pinInvalid);
    confirmations++;
  }

  @override
  Future<SecurityKeyEnrollment> enroll({required Uint8List salt, String? pin}) async {
    _verify(pin);
    confirmations++; // the second confirmation reads the secret
    return SecurityKeyEnrollment(credentialId, await _secretFor(salt), name);
  }

  @override
  Future<SecurityKeyAssertion> secret({
    required List<Uint8List> credentialIds,
    required Uint8List salt,
    String? pin,
  }) async {
    lastAllowList = credentialIds;
    _verify(pin);
    if (!credentialIds.any((id) => listEquals(id, credentialId))) {
      throw const SecurityKeyException(SecurityKeyError.notThisKey);
    }
    return SecurityKeyAssertion(credentialId, await _secretFor(salt));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SecurityKeyCrypto', () {
    final master = _bytes(32, 3);
    final secret = _bytes(32, 5);
    final credentialId = _bytes(16, 9);

    test('wrap and unwrap round-trip', () async {
      final wrapped = await SecurityKeyCrypto.wrap(master, secret, credentialId);
      expect(await SecurityKeyCrypto.unwrap(wrapped, secret, credentialId), master);
    });

    test('another secret or another credential does not unwrap', () async {
      final wrapped = await SecurityKeyCrypto.wrap(master, secret, credentialId);
      expect(SecurityKeyCrypto.unwrap(wrapped, _bytes(32, 6), credentialId), throwsA(anything));
      expect(SecurityKeyCrypto.unwrap(wrapped, secret, _bytes(16, 10)), throwsA(anything));
    });
  });

  group('EnrolledSecurityKey', () {
    test('a list survives JSON, broken items are dropped', () {
      final k = EnrolledSecurityKey(
        id: 'k1',
        name: 'YubiKey',
        credentialId: _bytes(16, 1),
        wrapped: _bytes(60, 2),
        createdAt: DateTime.utc(2026, 12, 18, 3),
      );
      final raw = EnrolledSecurityKey.listToJson([k]);
      final back = EnrolledSecurityKey.listFromJson(raw).single;
      expect((back.id, back.name, back.createdAt), ('k1', 'YubiKey', DateTime.utc(2026, 12, 18, 3)));
      expect(back.credentialId, k.credentialId);
      expect(back.wrapped, k.wrapped);

      final mixed = jsonEncode([jsonDecode(raw)[0], 'junk', {'id': 'x'}]);
      expect(EnrolledSecurityKey.listFromJson(mixed).map((e) => e.id), ['k1']);
      expect(EnrolledSecurityKey.listFromJson('not json'), isEmpty);
      expect(EnrolledSecurityKey.listFromJson(null), isEmpty);
    });
  });

  group('AuthService', () {
    late Uint8List privX;
    late Map<String, String> store;

    setUp(() async {
      // Cheap Argon2 settings so the test stays fast; the code reads them from
      // storage like real ones.
      final kdfSalt = _bytes(16, 11);
      final masterKey = await VaultCrypto.deriveMasterKey('master-pw', kdfSalt, memory: 64, iterations: 1);
      privX = _bytes(32, 13);
      store = {
        'kdf_salt': base64.encode(kdfSalt),
        'kdf_time': '1',
        'kdf_memory': '64',
        'enc_priv_x25519': base64.encode(await VaultCrypto.encrypt(masterKey, privX)),
        'enc_priv_mlkem768':
            base64.encode(await VaultCrypto.encrypt(masterKey, _bytes(48, 17))),
      };
      FlutterSecureStorage.setMockInitialValues(store);
    });

    AuthService service(SecurityKeyBackend key) =>
        AuthService(FakeVaultApi(const []), securityKeys: key);

    test('enrol, lock and unlock with the key', () async {
      final key = _FakeKey();
      final svc = service(key);

      final added = await svc.addSecurityKey('master-pw');
      expect(added!.name, 'PhoneKey', reason: 'no name given: the device name');
      expect(key.confirmations, 2);
      expect((await svc.securityKeys()).single.id, added.id);

      svc.lock();
      expect(svc.hasVaultKeys, isFalse);

      await svc.unlockWithSecurityKey();
      expect(svc.hasVaultKeys, isTrue);
      expect(svc.privX25519, privX);
      expect(key.lastAllowList!.single, key.credentialId);
    });

    test('a wrong master password enrols nothing', () async {
      final key = _FakeKey();
      final svc = service(key);
      expect(await svc.addSecurityKey('nope', name: 'x'), isNull);
      expect(key.confirmations, 0, reason: 'the key is not asked at all');
      expect(await svc.securityKeys(), isEmpty);
    });

    test('two keys share the salt, each opens the vault', () async {
      final phone = _FakeKey(seed: 1);
      final yubi = _FakeKey(seed: 2, name: 'YubiKey', wantsPin: true);
      await service(phone).addSecurityKey('master-pw', name: 'iPhone');
      await service(yubi).addSecurityKey('master-pw', pin: '4711');

      final svc = service(yubi);
      expect((await svc.securityKeys()).map((k) => k.name), ['iPhone', 'YubiKey']);
      await expectLater(svc.unlockWithSecurityKey(),
          throwsA(isA<SecurityKeyException>().having((e) => e.error, 'error', SecurityKeyError.pinRequired)));
      await svc.unlockWithSecurityKey(pin: '4711');
      expect(svc.privX25519, privX);
      expect(yubi.lastAllowList, hasLength(2));
    });

    test('a key that is not enrolled is refused', () async {
      await service(_FakeKey(seed: 1)).addSecurityKey('master-pw');
      await expectLater(service(_FakeKey(seed: 3)).unlockWithSecurityKey(),
          throwsA(isA<SecurityKeyException>().having((e) => e.error, 'error', SecurityKeyError.notThisKey)));
    });

    test('without an enrolled key there is nothing to unlock with', () async {
      await expectLater(service(_FakeKey()).unlockWithSecurityKey(),
          throwsA(isA<SecurityKeyException>().having((e) => e.error, 'error', SecurityKeyError.notEnrolled)));
    });

    test('removing the last key removes the salt too', () async {
      final svc = service(_FakeKey());
      final k = await svc.addSecurityKey('master-pw');
      await svc.removeSecurityKey(k!.id);
      expect(await svc.securityKeys(), isEmpty);
      expect(store.containsKey('security_key_salt'), isFalse);
      expect(store.containsKey('security_keys'), isFalse);
    });

    test('signing out forgets the keys', () async {
      final svc = service(_FakeKey());
      await svc.addSecurityKey('master-pw');
      await svc.logout();
      expect(await svc.securityKeys(), isEmpty);
      expect(store.containsKey('security_key_salt'), isFalse);
    });
  });
}
