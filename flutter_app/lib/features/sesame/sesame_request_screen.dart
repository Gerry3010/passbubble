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

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_service.dart';
import '../../core/crypto/vault_crypto.dart';
import '../../core/sesame/sesame_api.dart';
import '../../core/sesame/sesame_approve.dart';
import '../../core/sesame/sesame_canon.dart' as canon;
import '../../core/sesame/sesame_passkey.dart';
import '../../core/sesame/sesame_pins.dart';
import '../../core/sesame/sesame_resolve.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/pb_button.dart';
import '../../shared/widgets/prompt_title.dart';

/// A sésame request for Passbubble fields (`passbubble://open/sesame/<id>`):
/// shows target and exactly the requested fields, resolves them in the vault,
/// seals each value to the target and approves with the sésame passkey.
class SesameRequestScreen extends ConsumerStatefulWidget {
  const SesameRequestScreen({super.key, required this.requestId, this.api, this.pins, this.passkey, this.loadEntries});
  final String requestId;

  /// Replaceable for tests; the defaults talk to the real relay, keychain,
  /// platform passkey and vault.
  final SesameApi? api;
  final TargetPinStore? pins;
  final SesamePasskey? passkey;
  final Future<List<VaultEntry>> Function(SesameAppRequest req)? loadEntries;

  @override
  ConsumerState<SesameRequestScreen> createState() => _SesameRequestScreenState();
}

enum _Phase { loading, ready, approving, done, failed }

class _SesameRequestScreenState extends ConsumerState<SesameRequestScreen> {
  late final _api = widget.api ?? SesameApi();
  late final _pins = widget.pins ?? TargetPinStore();
  late final _passkey = widget.passkey ?? const SesamePasskey();
  _Phase _phase = _Phase.loading;
  String? _error;
  SesameAppRequest? _req;
  TargetPin? _pin;
  List<VaultEntry> _entries = const [];
  final Map<String, String> _chosen = {};
  bool _keyChangeConfirmed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    // Decrypted entries live only while this screen does.
    _entries = const [];
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final req = await _api.request(widget.requestId);
      final own = await canon.fingerprint(canon.fromB64url(req.target.publicKey));
      if (own != req.target.fingerprint) throw FingerprintMismatch();
      final pin = await _pins.get(req.target.name);
      final entries = await (widget.loadEntries ?? _decryptCandidates)(req);
      if (!mounted) return;
      setState(() {
        _req = req;
        _pin = pin;
        _entries = entries;
        _phase = _Phase.ready;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _phase = _Phase.failed;
      });
    }
  }

  /// Decrypts only entries whose plaintext name or id matches a reference.
  Future<List<VaultEntry>> _decryptCandidates(SesameAppRequest req) async {
    final auth = ref.read(authServiceProvider);
    final privX = auth.privX25519;
    final privM = auth.privMLKEM;
    if (privX == null || privM == null) throw StateError('Vault is locked. Unlock it and open the request again.');
    final out = <VaultEntry>[];
    for (final e in await ref.read(apiClientProvider).listEntriesFull()) {
      if (!req.fields.any((f) => refMatches(id: e.id, name: e.name, entryRef: f.entry))) continue;
      final key = e.entryKey;
      if (key == null) continue;
      try {
        final dataKey = await VaultCrypto.decryptDataKey(key.encryptedKey, privX, privM);
        final data = await VaultCrypto.decryptEntryData(e.encryptedData, Uint8List.fromList(dataKey));
        out.add(VaultEntry(id: e.id, name: e.name, type: e.type, data: data));
      } catch (_) {
        // An entry this account cannot read counts as not found.
      }
    }
    return out;
  }

  Resolution _resolve(SesameFieldRef f) => resolve(_entries, f.entry, f.field, chosenEntryId: _chosen[f.id]);

  Future<void> _approve() async {
    final req = _req!;
    final values = <String, FieldValue>{};
    for (final f in req.fields) {
      final r = _resolve(f);
      if (r is! Resolved) return;
      values[f.id] = (entryId: r.entry.id, value: r.value);
    }
    setState(() {
      _phase = _Phase.approving;
      _error = null;
    });
    try {
      final prepared = await prepareFill(req, values);
      final assertion = await _passkey.getAssertion(rpId: _api.rpId, challenge: canon.b64url(prepared.challenge));
      await _api.fill(req.id, prepared.fields, assertion);
      await _pins.remember(req.target.name, req.target.fingerprint, DateTime.now());
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _phase = _Phase.done;
      });
    } on SesamePasskeyException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.ready;
        _error = e.code == 'cancelled' ? 'Passkey cancelled. Nothing was sent.' : 'Passkey failed: ${e.message ?? e.code}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.ready;
        _error = '$e';
      });
    }
  }

  Future<void> _openInSesame() => launchUrl(Uri.parse(_api.pageUrl(widget.requestId)), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const PromptTitle('sesame')),
      body: SafeArea(
        child: switch (_phase) {
          _Phase.loading => const Center(child: CircularProgressIndicator()),
          _Phase.failed => _message(_error ?? 'Something went wrong.', error: true),
          _Phase.done => _doneView(),
          _ => _requestView(_req!),
        },
      ),
    );
  }

  Widget _message(String text, {bool error = false}) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(text, style: TextStyle(color: error ? AppTheme.error : AppTheme.onBg)),
          const SizedBox(height: 20),
          PbButton(label: 'Back to vault', outlined: true, onPressed: () => context.go('/entries')),
        ],
      );

  Widget _doneView() {
    final t = _req!.target;
    return _message('Approved. Only ${t.name} can open it. It waits 15 minutes on sésame and can be fetched once.');
  }

  Widget _requestView(SesameAppRequest req) {
    final now = DateTime.now();
    final t = req.target;
    final pinState = pinStateFor(t);
    final resolutions = {for (final f in req.fields) f.id: _resolve(f)};
    final allResolved = resolutions.values.every((r) => r is Resolved);
    final blockedByKey = pinState == PinState.changed && !_keyChangeConfirmed;
    final canApprove = req.isOpen(now) && t.passbubble && allResolved && !blockedByKey && _phase == _Phase.ready;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        Text('FOR ${t.host.toUpperCase()}', style: AppTheme.mono(fontSize: 12, color: AppTheme.onBgDim, letterSpacing: 1.5)),
        const SizedBox(height: 4),
        Text(t.name, style: AppTheme.mono(fontSize: 30, fontWeight: FontWeight.w700, color: AppTheme.onBg)),
        const SizedBox(height: 6),
        SelectableText('key ${t.fingerprint}', style: AppTheme.mono(fontSize: 14, color: AppTheme.onBg)),
        const SizedBox(height: 14),
        if (!t.passbubble) _banner('This target is not allowed to receive Passbubble fields.', AppTheme.error),
        if (pinState == PinState.changed) ...[
          _banner(
            "The key of ${t.name} changed since you last approved for it (was ${_pin!.fingerprint}). "
            'Only continue if ${t.name} really got a new key.',
            AppTheme.error,
          ),
          CheckboxListTile(
            value: _keyChangeConfirmed,
            onChanged: _phase == _Phase.ready ? (v) => setState(() => _keyChangeConfirmed = v ?? false) : null,
            title: const Text('I checked the new key'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
          ),
        ],
        if (isYoung(t.decidedAt, now))
          _banner('${t.name} was approved less than a day ago. Only continue if you set it up yourself.', AppTheme.error),
        if (pinState == PinState.firstUse && !isYoung(t.decidedAt, now))
          _banner('First request from ${t.name} in this app. Compare the key with the target.', AppTheme.amber),
        Text(req.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        if (req.description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('From Claude (unverified): ${req.description}', style: const TextStyle(color: AppTheme.onBgDim)),
        ],
        const SizedBox(height: 16),
        for (final f in req.fields) _fieldCard(f, resolutions[f.id]!),
        if (!req.isOpen(now))
          _banner(switch (req.status) {
            'filled' || 'fetched' => 'This request was already filled.',
            'cancelled' => 'This request was discarded.',
            _ => 'This request has expired.',
          }, AppTheme.amber),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: AppTheme.error)),
        ],
        const SizedBox(height: 16),
        if (req.isOpen(now)) ...[
          PbButton(
            label: _phase == _Phase.approving ? 'Waiting for passkey…' : 'Approve with passkey',
            icon: Icons.key,
            loading: _phase == _Phase.approving,
            onPressed: canApprove ? _approve : null,
          ),
          const SizedBox(height: 10),
          Text(
            'The value is encrypted here for ${t.name} only. sésame never sees it.',
            style: const TextStyle(color: AppTheme.onBgDim, fontSize: 13),
          ),
          const SizedBox(height: 16),
          PbButton(label: 'Type it yourself in sésame', outlined: true, onPressed: _phase == _Phase.ready ? _openInSesame : null),
          const SizedBox(height: 10),
          PbButton(label: 'Decline in sésame', outlined: true, onPressed: _phase == _Phase.ready ? _openInSesame : null),
        ],
      ],
    );
  }

  PinState pinStateFor(SesameTarget t) => pinState(_pin, t.fingerprint);

  Widget _banner(String text, Color color) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: color),
          borderRadius: AppTheme.radiusMd,
          color: color.withValues(alpha: 0.08),
        ),
        child: Text(text, style: TextStyle(color: color)),
      );

  Widget _fieldCard(SesameFieldRef f, Resolution r) {
    final children = <Widget>[
      Text('${f.entry} → ${f.field}', style: AppTheme.mono(fontSize: 16, fontWeight: FontWeight.w600, color: AppTheme.onBg)),
      Text('as ${f.key}', style: AppTheme.mono(fontSize: 12, color: AppTheme.onBgDim)),
      const SizedBox(height: 8),
    ];
    switch (r) {
      case Resolved(:final entry, :final value):
        children.addAll([
          Text('from ${_entryLabel(entry)}', style: const TextStyle(color: AppTheme.onBgDim, fontSize: 13)),
          Text(preview(value), style: AppTheme.mono(fontSize: 13, color: AppTheme.green)),
        ]);
      case Ambiguous(:final candidates):
        children.addAll([
          const Text('Several entries have this name. Pick one:', style: TextStyle(color: AppTheme.amber)),
          RadioGroup<String>(
            groupValue: _chosen[f.id],
            onChanged: (v) {
              if (_phase == _Phase.ready && v != null) setState(() => _chosen[f.id] = v);
            },
            child: Column(children: [
              for (final c in candidates)
                RadioListTile<String>(value: c.id, title: Text(_entryLabel(c)), contentPadding: EdgeInsets.zero, dense: true),
            ]),
          ),
        ]);
      case EntryNotFound():
        children.add(const Text('No entry with this exact name in your vault.', style: TextStyle(color: AppTheme.error)));
      case FieldMissing(:final entry):
        children.add(Text('${_entryLabel(entry)} has no such field, or it is empty.', style: const TextStyle(color: AppTheme.error)));
      case NotDeliverable(:final entry, :final reason):
        children.add(Text('${_entryLabel(entry)}: $reason.', style: const TextStyle(color: AppTheme.error)));
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: AppTheme.border), borderRadius: AppTheme.radiusMd),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  String _entryLabel(VaultEntry e) => [e.name, if (e.hint.isNotEmpty) e.hint, e.shortId].join(' · ');
}
