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

import '../../core/securitykey/security_key.dart';

/// Runs [action] and, when the key asks for its PIN (or the PIN was wrong),
/// asks for it and runs again. Returns null when the user cancels the PIN
/// dialog; other key errors are rethrown.
Future<T?> withSecurityKeyPin<T>(
  BuildContext context,
  Future<T> Function(String? pin) action,
) async {
  String? pin;
  while (true) {
    try {
      return await action(pin);
    } on SecurityKeyException catch (e) {
      final ask = e.error == SecurityKeyError.pinRequired ||
          (e.error == SecurityKeyError.pinInvalid && pin != null);
      if (!ask || !context.mounted) rethrow;
      pin = await showDialog<String>(
        context: context,
        builder: (_) => _PinDialog(wrong: e.error == SecurityKeyError.pinInvalid),
      );
      if (pin == null) return null;
    }
  }
}

class _PinDialog extends StatefulWidget {
  final bool wrong;
  const _PinDialog({required this.wrong});

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_ctrl.text.isNotEmpty) Navigator.of(context).pop(_ctrl.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Security key PIN'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.wrong
              ? 'Wrong PIN. Too many wrong PINs block the key.'
              : 'Your security key asks for its PIN.'),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('security-key-pin'),
            controller: _ctrl,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'PIN'),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Continue')),
      ],
    );
  }
}
