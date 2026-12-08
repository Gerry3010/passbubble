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

// The app remembers each sésame target's key after the first approval. The
// relay delivers target and key; a taken-over relay could point a known name
// at a foreign key. This app does not come from that server, so its memory is
// a check the relay cannot fake.

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TargetPin {
  const TargetPin({required this.fingerprint, required this.firstSeen});
  final String fingerprint;
  final DateTime firstSeen;

  Map<String, Object> toJson() => {'fingerprint': fingerprint, 'first_seen': firstSeen.toUtc().toIso8601String()};

  static TargetPin? fromJson(Object? j) {
    if (j is! Map) return null;
    final fp = j['fingerprint'];
    final seen = DateTime.tryParse('${j['first_seen']}');
    return fp is String && seen != null ? TargetPin(fingerprint: fp, firstSeen: seen) : null;
  }
}

enum PinState {
  /// This app has never approved anything for this target name.
  firstUse,

  /// Same key as at earlier approvals.
  known,

  /// The key changed since this app last approved for this name.
  changed,
}

PinState pinState(TargetPin? stored, String fingerprint) {
  if (stored == null) return PinState.firstUse;
  return stored.fingerprint == fingerprint ? PinState.known : PinState.changed;
}

/// Gerry's rule (05.12.2026): warn in red when the target was approved less
/// than a day ago. A target the relay reports without approval time counts as
/// young.
bool isYoung(DateTime? decidedAt, DateTime now) => decidedAt == null || now.difference(decidedAt) < const Duration(days: 1);

/// Pins in the iOS keychain (flutter_secure_storage), one JSON map
/// name → pin.
class TargetPinStore {
  TargetPinStore([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;
  static const _key = 'sesame_target_pins';

  Future<Map<String, TargetPin>> _all() async {
    final raw = await _s.read(key: _key);
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final out = <String, TargetPin>{};
      for (final e in m.entries) {
        final pin = TargetPin.fromJson(e.value);
        if (pin != null) out[e.key] = pin;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<TargetPin?> get(String target) async => (await _all())[target];

  /// Records the key after a successful approval. A changed key replaces the
  /// old one only here, after Gerry confirmed the change explicitly.
  Future<void> remember(String target, String fingerprint, DateTime now) async {
    final all = await _all();
    final old = all[target];
    all[target] = TargetPin(
      fingerprint: fingerprint,
      firstSeen: old != null && old.fingerprint == fingerprint ? old.firstSeen : now,
    );
    await _s.write(key: _key, value: jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}));
  }
}
