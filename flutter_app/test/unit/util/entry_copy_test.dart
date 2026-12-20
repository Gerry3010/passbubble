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

import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/util/entry_copy.dart';

void main() {
  const now = 1700000000000;

  test('user name falls back to account, then email', () {
    expect(copyUsernameOf({'username': 'u', 'account': 'a'}), 'u');
    expect(copyUsernameOf({'username': ' ', 'account': 'a'}), 'a');
    expect(copyUsernameOf({'email': 'e@x'}), 'e@x');
    expect(copyUsernameOf({}), '');
  });

  test('copy info lists only the fields there are', () {
    expect(EntryCopyInfo.of({'username': 'u', 'password': 'p', 'totp_secret': 'JBSWY3DPEHPK3PXP'}).fields,
        [CopyField.username, CopyField.password, CopyField.totp]);
    expect(EntryCopyInfo.of({'password': 'p'}).fields, [CopyField.password]);
    expect(EntryCopyInfo.of({'notes': 'n'}).fields, isEmpty);
    // A stray copy of the password is no 2FA key.
    expect(EntryCopyInfo.of({'password': 'p', 'totp_secret': 'p'}).fields, [CopyField.password]);
  });

  test('values: the password as stored, the 2FA code of the moment', () {
    final data = {'username': 'u', 'password': 'p', 'totp_secret': 'JBSWY3DPEHPK3PXP'};
    expect(copyValueOf(data, CopyField.username, now), 'u');
    expect(copyValueOf(data, CopyField.password, now), 'p');
    final code = copyValueOf(data, CopyField.totp, now);
    expect(code, matches(RegExp(r'^\d{6}$')));
    expect(copyValueOf({'password': ''}, CopyField.password, now), isNull);
    expect(copyValueOf({}, CopyField.totp, now), isNull);
  });
}
