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

// What the quick search copies from an entry: user name, password and the
// current 2FA code, read from the decrypted entry JSON.

import 'entry_totp.dart';

/// The fields the quick search can copy.
enum CopyField { username, password, totp }

/// The user name to copy: `username`, else `account`, else `email`.
String copyUsernameOf(Map<String, dynamic> data) {
  for (final key in const ['username', 'account', 'email']) {
    final v = data[key];
    if (v is String && v.trim().isNotEmpty) return v;
  }
  return '';
}

/// The value of [field] in [data] at [timeMs], or null when the entry has
/// none. For [CopyField.totp] that is the code valid at [timeMs].
String? copyValueOf(Map<String, dynamic> data, CopyField field, int timeMs) {
  switch (field) {
    case CopyField.username:
      final u = copyUsernameOf(data);
      return u.isEmpty ? null : u;
    case CopyField.password:
      final p = data['password'];
      return p is String && p.isNotEmpty ? p : null;
    case CopyField.totp:
      final secret = totpSecretOf(data);
      if (secret == null) return null;
      return totpCodeAt(secret, TotpOptions.stored(data), timeMs)?.code;
  }
}

/// Which fields an entry can copy, plus its user name for display. Kept in
/// the search index, so the copy menu opens without decrypting first; the
/// values themselves are decrypted only when copied.
class EntryCopyInfo {
  final String username;
  final bool hasPassword;
  final bool hasTotp;

  const EntryCopyInfo({this.username = '', this.hasPassword = false, this.hasTotp = false});

  factory EntryCopyInfo.of(Map<String, dynamic> data) {
    final p = data['password'];
    return EntryCopyInfo(
      username: copyUsernameOf(data),
      hasPassword: p is String && p.isNotEmpty,
      hasTotp: totpSecretOf(data) != null,
    );
  }

  /// The fields that can be copied, in menu order.
  List<CopyField> get fields => [
        if (username.isNotEmpty) CopyField.username,
        if (hasPassword) CopyField.password,
        if (hasTotp) CopyField.totp,
      ];
}
