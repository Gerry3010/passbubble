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

// HPKE (RFC 9180), base mode, the suite sésame uses for secrets:
// DHKEM(X25519, HKDF-SHA256) / HKDF-SHA256 / AES-256-GCM, info
// "sesame/secret/v1", one message per context (sequence number 0).
// The app seals a Passbubble field to a sésame target's public key; only that
// target can open it. [open] exists for the tests (sésame's vectors).

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const _kemId = 0x0020;
const _kdfId = 0x0001;
const _aeadId = 0x0002;

final _info = utf8.encode('sesame/secret/v1');
final _suiteKem = [...utf8.encode('KEM'), ..._i2osp(_kemId, 2)];
final _suite = [...utf8.encode('HPKE'), ..._i2osp(_kemId, 2), ..._i2osp(_kdfId, 2), ..._i2osp(_aeadId, 2)];
final _version = utf8.encode('HPKE-v1');

List<int> _i2osp(int n, int len) => [for (var i = len - 1; i >= 0; i--) (n >> (8 * i)) & 0xff];

final _hmac = Hmac.sha256();

Future<List<int>> _extract(List<int> salt, List<int> ikm) async =>
    (await _hmac.calculateMac(ikm, secretKey: SecretKey(salt))).bytes;

Future<List<int>> _expand(List<int> prk, List<int> info, int length) async {
  final out = <int>[];
  var t = <int>[];
  for (var i = 1; out.length < length; i++) {
    t = (await _hmac.calculateMac([...t, ...info, i], secretKey: SecretKey(prk))).bytes;
    out.addAll(t);
  }
  return out.sublist(0, length);
}

Future<List<int>> _labeledExtract(List<int> salt, String label, List<int> ikm, List<int> suite) =>
    _extract(salt, [..._version, ...suite, ...utf8.encode(label), ...ikm]);

Future<List<int>> _labeledExpand(List<int> prk, String label, List<int> info, int length, List<int> suite) =>
    _expand(prk, [..._i2osp(length, 2), ..._version, ...suite, ...utf8.encode(label), ...info], length);

/// Key and nonce for one message, from the KEM's shared secret.
Future<({List<int> key, List<int> nonce})> _schedule(List<int> dh, List<int> enc, List<int> pkR) async {
  final eaePrk = await _labeledExtract(const [], 'eae_prk', dh, _suiteKem);
  final shared = await _labeledExpand(eaePrk, 'shared_secret', [...enc, ...pkR], 32, _suiteKem);
  final pskIdHash = await _labeledExtract(const [], 'psk_id_hash', const [], _suite);
  final infoHash = await _labeledExtract(const [], 'info_hash', _info, _suite);
  final context = [0x00, ...pskIdHash, ...infoHash];
  final secret = await _labeledExtract(shared, 'secret', const [], _suite);
  return (
    key: await _labeledExpand(secret, 'key', context, 32, _suite),
    nonce: await _labeledExpand(secret, 'base_nonce', context, 12, _suite),
  );
}

final _x25519 = X25519();
final _aes = AesGcm.with256bits();

/// Seals [plaintext] to the 32-byte X25519 [recipientPublicKey], bound to
/// [aad]. Returns the encapsulated key (32 bytes) and ciphertext‖tag.
Future<({Uint8List enc, Uint8List ct})> seal(List<int> recipientPublicKey, List<int> aad, List<int> plaintext) async {
  if (recipientPublicKey.length != 32) throw ArgumentError('X25519 public key must be 32 bytes');
  final eph = await _x25519.newKeyPair();
  final enc = (await eph.extractPublicKey()).bytes;
  final dh = await _x25519.sharedSecretKey(
    keyPair: eph,
    remotePublicKey: SimplePublicKey(recipientPublicKey, type: KeyPairType.x25519),
  );
  final ks = await _schedule(await dh.extractBytes(), enc, recipientPublicKey);
  final box = await _aes.encrypt(plaintext, secretKey: SecretKey(ks.key), nonce: ks.nonce, aad: aad);
  return (enc: Uint8List.fromList(enc), ct: Uint8List.fromList([...box.cipherText, ...box.mac.bytes]));
}

/// Opens a message sealed to the key pair with [privateKey] (32 bytes).
/// Throws if key or [aad] do not match.
Future<Uint8List> open(List<int> privateKey, List<int> enc, List<int> aad, List<int> ct) async {
  final kp = await _x25519.newKeyPairFromSeed(privateKey);
  final pkR = (await kp.extractPublicKey()).bytes;
  final dh = await _x25519.sharedSecretKey(keyPair: kp, remotePublicKey: SimplePublicKey(enc, type: KeyPairType.x25519));
  final ks = await _schedule(await dh.extractBytes(), enc, pkR);
  if (ct.length < 16) throw ArgumentError('ciphertext too short');
  final box = SecretBox(ct.sublist(0, ct.length - 16), nonce: ks.nonce, mac: Mac(ct.sublist(ct.length - 16)));
  return Uint8List.fromList(await _aes.decrypt(box, secretKey: SecretKey(ks.key), aad: aad));
}

/// Hex SHA-256 over enc‖ct, the digest a fill declaration signs per field.
Future<String> digest(List<int> enc, List<int> ct) async =>
    (await Sha256().hash([...enc, ...ct])).bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
