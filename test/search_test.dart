import 'package:flutter_test/flutter_test.dart';
import 'package:jellybook/models/entry.dart';
import 'package:jellybook/providers/fetchBooks.dart';

Entry _entry(String id) => Entry(
      id: id,
      title: 'title $id',
      description: '',
      imagePath: 'Asset',
      releaseDate: '',
      path: '',
      url: '',
      tags: const <String>[],
      rating: -1,
    );

void main() {
  group('mergeSearchResults', () {
    test('books come first, total capped at the default limit', () {
      final books = List.generate(40, (i) => _entry('b$i'));
      final comics = List.generate(40, (i) => _entry('c$i'));
      final merged = mergeSearchResults(books, comics);
      expect(merged.length, 50);
      expect(merged.first.id, 'b0');
      expect(merged[39].id, 'b39');
      expect(merged[40].id, 'c0');
    });

    test('short lists are returned whole', () {
      final merged = mergeSearchResults([_entry('b0')], [_entry('c0')]);
      expect(merged.map((e) => e.id).toList(), ['b0', 'c0']);
    });

    test('empty lists give an empty result', () {
      expect(mergeSearchResults([], []), isEmpty);
    });

    test('custom limit is honored', () {
      final books = List.generate(10, (i) => _entry('b$i'));
      expect(mergeSearchResults(books, [], limit: 3).length, 3);
    });
  });
}
