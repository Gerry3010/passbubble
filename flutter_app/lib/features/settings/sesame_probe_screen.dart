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

import '../../core/sesame/sesame_probe.dart';

/// Debug-only screen (Settings, not in release builds): runs [SesameProbe]
/// and lists each step, so a device test shows where a native sésame passkey
/// assertion passes or fails.
class SesameProbeScreen extends StatefulWidget {
  const SesameProbeScreen({super.key});

  @override
  State<SesameProbeScreen> createState() => _SesameProbeScreenState();
}

class _SesameProbeScreenState extends State<SesameProbeScreen> {
  final _url = TextEditingController(text: sesameBaseUrl);
  List<ProbeStep>? _steps;
  bool _running = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _steps = null;
    });
    final steps = await SesameProbe(baseUrl: _url.text.trim()).run();
    if (!mounted) return;
    setState(() {
      _running = false;
      _steps = steps;
    });
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    return Scaffold(
      appBar: AppBar(title: const Text('sésame passkey probe')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Signs in to sésame with a passkey from inside this app. '
            'A 200 on login/finish means the relay accepts native assertions.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _url,
            decoration: const InputDecoration(labelText: 'sésame URL'),
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _running ? null : _run,
            child: Text(_running ? 'Running…' : 'Run probe'),
          ),
          const SizedBox(height: 16),
          if (steps != null)
            for (final s in steps)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(s.ok ? Icons.check_circle_outline : Icons.error_outline),
                title: Text('${s.ok ? 'OK' : 'FAILED'} · ${s.label}'),
                subtitle: SelectableText(s.detail),
              ),
        ],
      ),
    );
  }
}
