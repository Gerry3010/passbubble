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

// Resolves a sésame reference ("Stripe live" | "Secret Key") against the
// decrypted vault. Pure functions; the screen decrypts only the entries whose
// name or id matches, then asks this for the one field the request names.

import 'dart:convert';

/// sésame's limit for one value.
const maxValueBytes = 4096;

/// Payload keys that never leave through sésame: passkeys carry private keys
/// of their own and are not a "value"; the rest are lists, not strings.
const _notDeliverable = {'passkeys', 'custom_fields', 'tags', 'sign_in_with'};

/// A decrypted entry as the resolver sees it.
class VaultEntry {
  const VaultEntry({required this.id, required this.name, required this.type, required this.data});
  final String id;
  final String name;
  final String type;
  final Map<String, dynamic> data;

  /// What tells two entries with the same name apart (like `pwmgr` lists
  /// them): username, else email, else host.
  String get hint {
    for (final k in const ['username', 'email', 'host']) {
      final v = data[k];
      if (v is String && v.isNotEmpty) return v;
    }
    return '';
  }

  String get shortId => id.length > 8 ? id.substring(0, 8) : id;
}

sealed class Resolution {
  const Resolution();
}

/// Exactly one entry and a deliverable value.
class Resolved extends Resolution {
  const Resolved(this.entry, this.value);
  final VaultEntry entry;
  final String value;
}

/// No entry with that name or id (or the vault cannot read it).
class EntryNotFound extends Resolution {
  const EntryNotFound();
}

/// Several entries carry that exact name; Gerry picks one.
class Ambiguous extends Resolution {
  const Ambiguous(this.candidates);
  final List<VaultEntry> candidates;
}

/// The entry exists, the field does not or is empty.
class FieldMissing extends Resolution {
  const FieldMissing(this.entry);
  final VaultEntry entry;
}

/// The field exists but cannot go through sésame.
class NotDeliverable extends Resolution {
  const NotDeliverable(this.entry, this.reason);
  final VaultEntry entry;
  final String reason;
}

/// Whether [e] is what [entryRef] names: `id:<uuid>` or the exact name.
bool matchesEntry(VaultEntry e, String entryRef) {
  if (entryRef.startsWith('id:')) return e.id.toLowerCase() == entryRef.substring(3).trim().toLowerCase();
  return e.name == entryRef;
}

/// Same rule as [matchesEntry], usable before decrypting (id and name are
/// plaintext on the server), so only candidates get decrypted.
bool refMatches({required String id, required String name, required String entryRef}) =>
    matchesEntry(VaultEntry(id: id, name: name, type: '', data: const {}), entryRef);

Resolution resolve(List<VaultEntry> entries, String entryRef, String fieldRef, {String? chosenEntryId}) {
  final found = entries.where((e) => matchesEntry(e, entryRef)).toList();
  if (found.isEmpty) return const EntryNotFound();
  VaultEntry entry;
  if (found.length == 1) {
    entry = found.single;
  } else {
    final chosen = found.where((e) => e.id == chosenEntryId);
    if (chosen.isEmpty) return Ambiguous(found);
    entry = chosen.single;
  }
  return _field(entry, fieldRef);
}

Resolution _field(VaultEntry entry, String fieldRef) {
  final forceCustom = fieldRef.startsWith('feld:');
  final label = forceCustom ? fieldRef.substring(5).trim() : fieldRef;
  if (!forceCustom && entry.data.containsKey(label)) {
    if (_notDeliverable.contains(label)) return NotDeliverable(entry, 'cannot be sent through sésame');
    return _value(entry, entry.data[label]);
  }
  final custom = (entry.data['custom_fields'] as List?)?.whereType<Map>().where((f) => f['label'] == label).toList() ?? const [];
  if (custom.isEmpty) return FieldMissing(entry);
  if (custom.length > 1) return NotDeliverable(entry, 'several custom fields are called "$label"');
  if (custom.single['type'] == 'file') return NotDeliverable(entry, 'files cannot be sent through sésame');
  return _value(entry, custom.single['value']);
}

Resolution _value(VaultEntry entry, Object? v) {
  if (v is! String || v.isEmpty) return FieldMissing(entry);
  if (utf8.encode(v).length > maxValueBytes) return NotDeliverable(entry, 'longer than 4096 bytes');
  return Resolved(entry, v);
}

/// What the screen shows instead of the value: length, and the last four
/// characters only when the value is long enough that they reveal little
/// (they tell a live key from a test key).
String preview(String value) {
  final n = value.runes.length;
  if (n < 12) return '$n characters';
  final tail = String.fromCharCodes(value.runes.skip(n - 4));
  return '$n characters, ends in $tail';
}
