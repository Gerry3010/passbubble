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

// sésame's canonical form, byte-for-byte as in sésame's internal/canon (Go) and
// web/src/lib/canon.ts. A passkey signs SHA-256 over it; the relay recomputes
// it, so a single differing byte means "signature does not match".
// Pinned by test/fixtures/sesame/canon.json (copied from sésame's
// testdata/vectors; refresh it when sésame's vectors change).

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

const kindFill = 'sesame/fill/v1';
const kindSecretV2 = 'sesame/secret/v2';

const _maxText = 4096;
const _maxTotal = 64 * 1024;

/// Letters, numbers, punctuation, symbols and spacing marks plus the plain
/// space; nothing that could render ambiguously (control, format, private,
/// unassigned, combining, other whitespace). Same rule as sésame.
final _allowed = RegExp(r'^[\p{L}\p{N}\p{P}\p{S}\p{Mc} ]*$', unicode: true);

class CanonException implements Exception {
  const CanonException(this.message);
  final String message;
  @override
  String toString() => 'CanonException: $message';
}

void checkText(String s) {
  if (utf8.encode(s).length > _maxText) throw const CanonException('text too long');
  // Lone surrogates are not valid Unicode scalar values.
  for (final r in s.runes) {
    if (r >= 0xD800 && r <= 0xDFFF) throw const CanonException('lone surrogate');
    // U+FFFD stands for broken input; sésame rejects it although it is a symbol.
    if (r == 0xFFFD) throw const CanonException('replacement character');
  }
  if (!_allowed.hasMatch(s)) throw const CanonException('character not allowed');
}

/// Encodes strings, ints and nested lists as a JSON array without whitespace,
/// escaping only `"` and `\` (everything else was rejected by [checkText]).
String encode(List<Object> values) {
  final b = StringBuffer();
  _array(b, values);
  final out = b.toString();
  if (utf8.encode(out).length > _maxTotal) throw const CanonException('too large');
  return out;
}

void _array(StringBuffer b, List<Object> values) {
  b.write('[');
  for (var i = 0; i < values.length; i++) {
    if (i > 0) b.write(',');
    _value(b, values[i]);
  }
  b.write(']');
}

void _value(StringBuffer b, Object v) {
  if (v is String) {
    checkText(v);
    b
      ..write('"')
      ..write(v.replaceAll(r'\', r'\\').replaceAll('"', r'\"'))
      ..write('"');
  } else if (v is int) {
    b.write(v.toString());
  } else if (v is List<Object>) {
    _array(b, v);
  } else {
    throw CanonException('unsupported value ${v.runtimeType}');
  }
}

/// SHA-256 over the canonical form: the WebAuthn challenge.
Future<List<int>> challenge(List<Object> values) async =>
    (await Sha256().hash(utf8.encode(encode(values)))).bytes;

/// One filled field in a fill declaration: field id and hex SHA-256 over enc‖ct.
typedef FillDigest = ({String fieldId, String digest});

/// "I sent these ciphertexts to this target" (sésame `fill/v1`).
List<Object> fillValues(String requestId, String targetName, String targetFingerprint, List<FillDigest> fields) => [
      kindFill,
      requestId,
      targetName,
      targetFingerprint,
      [
        for (final f in fields) [f.fieldId, f.digest]
      ],
    ];

/// Additional data for a field that references Passbubble: binds the
/// ciphertext to request, target, field, field key, the entry it came from and
/// the field inside it (sésame `secret/v2`).
List<int> secretAADv2(String requestId, String targetName, String fieldId, String fieldKey, String entryId, String field) =>
    utf8.encode(encode([kindSecretV2, requestId, targetName, fieldId, fieldKey, entryId, field]));

/// Short form for comparing a target key by eye: first 10 bytes of SHA-256 as
/// hex in groups of four, same as sésame.
Future<String> fingerprint(List<int> publicKey) async {
  final h = (await Sha256().hash(publicKey)).bytes.take(10).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return [for (var i = 0; i < 20; i += 4) h.substring(i, i + 4)].join('-');
}

/// base64url without padding, as sésame uses it everywhere.
String b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

List<int> fromB64url(String s) => base64Url.decode(s + '=' * ((4 - s.length % 4) % 4));
