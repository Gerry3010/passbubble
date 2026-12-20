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
import 'package:passbubble/core/util/search_words.dart';

void main() {
  group('searchWords', () {
    test('splits on any whitespace and lowercases', () {
      expect(searchWords('  IONOS \t neu\n'), ['ionos', 'neu']);
      expect(searchWords(''), isEmpty);
      expect(searchWords('   '), isEmpty);
    });
  });

  group('matchesAllWords', () {
    test('word order does not matter', () {
      expect(matchesAllWords(searchWords('ionos neu'), ['Neu IONOS']), isTrue);
      expect(matchesAllWords(searchWords('neu ionos'), ['IONOS neu']), isTrue);
    });

    test('words may come from different fields', () {
      expect(
          matchesAllWords(
              searchWords('ionos gerry'), ['IONOS', 'https://ionos.de', 'gerry@example.org']),
          isTrue);
    });

    test('every word has to occur somewhere', () {
      expect(matchesAllWords(searchWords('ionos alt'), ['IONOS neu']), isFalse);
    });

    test('parts of words match, as before', () {
      expect(matchesAllWords(searchWords('ion ne'), ['IONOS neu']), isTrue);
    });

    test('no words match everything, empty and null fields are skipped', () {
      expect(matchesAllWords(const [], const []), isTrue);
      expect(matchesAllWords(searchWords('x'), [null, '']), isFalse);
    });
  });
}
