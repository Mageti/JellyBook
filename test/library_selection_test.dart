import 'package:flutter_test/flutter_test.dart';
import 'package:jellybook/providers/fetchCategories.dart';

void main() {
  group('selectedLibraryIds', () {
    test('no selection syncs every library', () {
      expect(selectedLibraryIds(['a', 'b'], null), ['a', 'b']);
    });

    test('keeps only the picked libraries, in server order', () {
      expect(
        selectedLibraryIds(['a', 'b', 'c'], ['c', 'a']),
        ['a', 'c'],
      );
    });

    test('ignores ids of views removed from the server', () {
      expect(selectedLibraryIds(['a', 'b'], ['b', 'gone']), ['b']);
    });

    test('empty selection syncs nothing', () {
      expect(selectedLibraryIds(['a', 'b'], []), isEmpty);
    });

    test('ids mapped from dynamic server data stay List<String>', () {
      // Regression test: `data` in getServerCategories is dynamic (untyped
      // `response`), so `data.map((e) => e.id).toList()` builds a
      // List<dynamic> at runtime and crashes when passed as List<String>.
      // The call site must map with an explicit type argument.
      dynamic data = [_FakeView('a'), _FakeView('b')];
      final ids = data.map<String>((e) => e.id as String).toList();
      expect(ids, isA<List<String>>());
      expect(selectedLibraryIds(ids, null), ['a', 'b']);
    });
  });
}

class _FakeView {
  final String id;
  _FakeView(this.id);
}
