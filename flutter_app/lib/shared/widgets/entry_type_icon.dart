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

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// The square type badge in front of an entry in lists.
class EntryTypeIcon extends StatelessWidget {
  const EntryTypeIcon(this.type, {super.key});

  /// The entry's type, e.g. `password`, `totp` or `server`.
  final String type;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (type) {
      'totp' => (Icons.schedule, AppTheme.green),
      'note' => (Icons.note_outlined, Colors.amber),
      'api-key' => (Icons.api_outlined, Colors.purple),
      'ssh-key' => (Icons.terminal_outlined, Colors.cyan),
      'credit-card' => (Icons.credit_card, Colors.lightBlue),
      'bank-account' => (Icons.account_balance_outlined, Colors.teal),
      'identity' => (Icons.person_outline, Colors.orange),
      'license' => (Icons.workspace_premium_outlined, Colors.purpleAccent),
      'server' => (Icons.dns_outlined, Colors.indigoAccent),
      _ => (Icons.lock_outline, AppTheme.onBgDim),
    };
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        border: Border.all(color: AppTheme.border),
        color: AppTheme.surfaceVariant,
      ),
      child: Icon(icon, size: 18, color: color),
    );
  }
}
