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

// The libfido2 backend against a real key. Skipped unless asked for: connect
// a FIDO2 key (or PhoneKey) and run
//   PB_REAL_FIDO=1 flutter test test/manual/security_key_device_test.dart
// The key asks three times: create, read the secret, read it again.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/securitykey/security_key.dart';

void main() {
  test('a real key gives the same secret for the same salt', () async {
    final backend = createSecurityKeyBackend();
    expect(backend.isAvailable, isTrue, reason: 'libfido2 not found');
    final salt = Uint8List.fromList(List.generate(32, (i) => i));

    final enrolled = await backend.enroll(salt: salt);
    expect(enrolled.secret, hasLength(32));
    final again = await backend.secret(credentialIds: [enrolled.credentialId], salt: salt);
    expect(again.credentialId, enrolled.credentialId);
    expect(again.secret, enrolled.secret);

    final otherSalt = Uint8List.fromList(List.generate(32, (i) => 255 - i));
    final other = await backend.secret(credentialIds: [enrolled.credentialId], salt: otherSalt);
    expect(other.secret, isNot(enrolled.secret));
  },
      skip: Platform.environment['PB_REAL_FIDO'] == '1' ? false : 'needs a FIDO2 key',
      timeout: const Timeout(Duration(minutes: 3)));
}
