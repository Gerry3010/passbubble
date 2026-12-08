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

// Turns resolved Passbubble values into what sésame takes: one HPKE
// ciphertext per field, sealed to the target and bound to the reference
// (aad secret/v2), plus the fill/v1 challenge the passkey signs. What the
// screen shows and what goes out are built from the same request object.

import 'dart:convert';

import 'sesame_api.dart';
import 'sesame_canon.dart' as canon;
import 'sesame_hpke.dart' as hpke;

/// The value for one field and the entry it came from.
typedef FieldValue = ({String entryId, String value});

class PreparedFill {
  const PreparedFill(this.fields, this.challenge);
  final List<SealedField> fields;
  final List<int> challenge;
}

class FingerprintMismatch implements Exception {
  @override
  String toString() => "The target's key does not match its fingerprint. Do not approve.";
}

/// Seals every field of [req]. [values] must have one entry per field id.
Future<PreparedFill> prepareFill(SesameAppRequest req, Map<String, FieldValue> values) async {
  final pub = canon.fromB64url(req.target.publicKey);
  // The app computes the fingerprint itself from the key it seals to.
  if (await canon.fingerprint(pub) != req.target.fingerprint) throw FingerprintMismatch();
  final sealed = <SealedField>[];
  final digests = <canon.FillDigest>[];
  for (final f in req.fields) {
    final v = values[f.id];
    if (v == null) throw StateError('no value for ${f.key}');
    final aad = canon.secretAADv2(req.id, req.target.name, f.id, f.key, v.entryId, f.field);
    final s = await hpke.seal(pub, aad, utf8.encode(v.value));
    sealed.add(SealedField(id: f.id, enc: canon.b64url(s.enc), ct: canon.b64url(s.ct), entryId: v.entryId));
    digests.add((fieldId: f.id, digest: await hpke.digest(s.enc, s.ct)));
  }
  final challenge = await canon.challenge(canon.fillValues(req.id, req.target.name, req.target.fingerprint, digests));
  return PreparedFill(sealed, challenge);
}
