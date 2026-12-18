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
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_service.dart';
import '../../core/securitykey/security_key.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/pb_button.dart';
import '../auth/security_key_prompt.dart';

/// Settings entry for unlocking with FIDO2 keys. Hidden where the app cannot
/// talk to keys (anything but Linux with libfido2 for now).
class SecurityKeysTile extends ConsumerStatefulWidget {
  const SecurityKeysTile({super.key});

  @override
  ConsumerState<SecurityKeysTile> createState() => _SecurityKeysTileState();
}

class _SecurityKeysTileState extends ConsumerState<SecurityKeysTile> {
  int? _count;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final svc = ref.read(authStateProvider.notifier).svc;
    if (!svc.securityKeysSupported) return;
    final keys = await svc.securityKeys();
    if (mounted) setState(() => _count = keys.length);
  }

  @override
  Widget build(BuildContext context) {
    final svc = ref.read(authStateProvider.notifier).svc;
    if (!svc.securityKeysSupported) return const SizedBox.shrink();
    final count = _count;
    return ListTile(
      leading: const Icon(Icons.key_outlined),
      title: const Text('Security keys'),
      subtitle: Text(count == null
          ? 'Checking…'
          : count == 0
              ? 'Off — unlock with a YubiKey or an iPhone running PhoneKey'
              : '$count ${count == 1 ? 'key' : 'keys'} can unlock this device'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SecurityKeysScreen()),
        );
        await _refresh();
      },
    );
  }
}

class SecurityKeysScreen extends ConsumerStatefulWidget {
  const SecurityKeysScreen({super.key});

  @override
  ConsumerState<SecurityKeysScreen> createState() => _SecurityKeysScreenState();
}

class _SecurityKeysScreenState extends ConsumerState<SecurityKeysScreen> {
  List<EnrolledSecurityKey>? _keys;

  AuthService get _svc => ref.read(authStateProvider.notifier).svc;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final keys = await _svc.securityKeys();
    if (mounted) setState(() => _keys = keys);
  }

  Future<void> _add() async {
    final added = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _AddSecurityKeyDialog(),
    );
    if (added == true) await _refresh();
  }

  Future<void> _remove(EnrolledSecurityKey key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${key.name}"?'),
        content: const Text(
            'This key will no longer unlock Passbubble on this device. '
            'The key itself keeps its credential; you can add it again later.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove', style: TextStyle(color: AppTheme.error)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _svc.removeSecurityKey(key.id);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final keys = _keys;
    return Scaffold(
      appBar: AppBar(title: const Text('Security keys')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Unlock this device with a FIDO2 security key, such as a YubiKey or '
            'an iPhone running PhoneKey, instead of typing your master password. '
            'The key must have a PIN or a fingerprint. Keys are set up per '
            'device; signing out removes them.',
            style: TextStyle(fontSize: 12, color: AppTheme.onBgDim),
          ),
          const SizedBox(height: 16),
          if (keys == null)
            const Center(child: CircularProgressIndicator())
          else if (keys.isEmpty)
            const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('No security key yet'),
            )
          else
            for (final k in keys)
              ListTile(
                key: ValueKey('security-key-${k.id}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.key, color: AppTheme.green),
                title: Text(k.name),
                subtitle: Text('Added ${_date(k.createdAt)}'),
                trailing: IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _remove(k),
                ),
              ),
          const SizedBox(height: 16),
          PbButton(
            label: 'Add security key',
            icon: Icons.add,
            outlined: true,
            onPressed: _add,
          ),
        ],
      ),
    );
  }

  static String _date(DateTime d) {
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)}';
  }
}

class _AddSecurityKeyDialog extends ConsumerStatefulWidget {
  const _AddSecurityKeyDialog();

  @override
  ConsumerState<_AddSecurityKeyDialog> createState() => _AddSecurityKeyDialogState();
}

class _AddSecurityKeyDialogState extends ConsumerState<_AddSecurityKeyDialog> {
  final _nameCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_passCtrl.text.isEmpty) {
      setState(() => _error = 'Enter your master password');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final svc = ref.read(authStateProvider.notifier).svc;
    var wrongPassword = false;
    try {
      final added = await withSecurityKeyPin(context, (pin) async {
        final key = await svc.addSecurityKey(_passCtrl.text, name: _nameCtrl.text, pin: pin);
        wrongPassword = key == null;
        return key;
      });
      if (!mounted) return;
      if (added != null) {
        Navigator.of(context).pop(true);
        return;
      }
      // null: wrong master password, or the PIN dialog was cancelled.
      setState(() {
        _busy = false;
        _error = wrongPassword ? 'Wrong master password' : null;
      });
    } on SecurityKeyException catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.message; });
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.toString(); });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add security key'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('security-key-name'),
              controller: _nameCtrl,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Name (optional)',
                hintText: 'e.g. iPhone, YubiKey',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('security-key-master-password'),
              controller: _passCtrl,
              enabled: !_busy,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Master password'),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 16),
            Text(
              _busy
                  ? 'Confirm on your security key. It asks twice: once to create '
                      'the credential, once to read its secret.'
                  : 'Connect the key first. On PhoneKey you confirm with Touch ID.',
              style: const TextStyle(fontSize: 12, color: AppTheme.onBgDim),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: AppTheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Waiting for the key…' : 'Add'),
        ),
      ],
    );
  }
}
