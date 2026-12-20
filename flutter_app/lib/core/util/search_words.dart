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

// Word search: every word of the query has to appear somewhere in the entry,
// in any order and in any field. "ionos neu" finds "neu ionos" as well as an
// entry named "IONOS" whose notes say "neu".

final _whitespace = RegExp(r'\s+');

/// The lowercased words of [query], without empty ones.
List<String> searchWords(String query) => [
      for (final w in query.toLowerCase().split(_whitespace))
        if (w.isNotEmpty) w,
    ];

/// Whether each of [words] (from [searchWords]) occurs in at least one of
/// [fields]. No words match everything. Fields are compared lowercased.
bool matchesAllWords(List<String> words, Iterable<String?> fields) {
  if (words.isEmpty) return true;
  final haystack = [
    for (final f in fields)
      if (f != null && f.isNotEmpty) f.toLowerCase(),
  ];
  return words.every((w) => haystack.any((f) => f.contains(w)));
}
