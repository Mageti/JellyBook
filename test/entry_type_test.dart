import 'package:flutter_test/flutter_test.dart';
import 'package:jellybook/models/entry.dart';
import 'package:jellybook/providers/entry_mapping.dart';

void main() {
  group('entryTypeForPath', () {
    test('detects books by suffix, not by full path', () {
      // Non-regression for the bug: the full path is never equal to 'pdf'.
      expect(
        entryTypeForPath('/media/pdf/book.epub', isFolder: false),
        EntryType.book,
      );
      expect(
        entryTypeForPath('/books/novel.PDF', isFolder: false),
        EntryType.book,
      );
      expect(
        entryTypeForPath('/books/novel.mobi', isFolder: false),
        EntryType.book,
      );
    });

    test('detects comics by suffix', () {
      expect(
        entryTypeForPath('/bd/album.cbz', isFolder: false),
        EntryType.comic,
      );
      expect(
        entryTypeForPath('/bd/album.CBR', isFolder: false),
        EntryType.comic,
      );
      // Trap of the old code: a folder named "cbz" must not turn
      // an epub into a comic.
      expect(
        entryTypeForPath('/media/cbz/novel.epub', isFolder: false),
        EntryType.book,
      );
    });

    test('detects audiobooks by suffix', () {
      expect(
        entryTypeForPath('/audio/book.mp3', isFolder: false),
        EntryType.audiobook,
      );
      expect(
        entryTypeForPath('/audio/book.m4b', isFolder: false),
        EntryType.audiobook,
      );
    });

    test('folders stay folders whatever the extension', () {
      expect(
        entryTypeForPath('/media/my.series', isFolder: true),
        EntryType.folder,
      );
      expect(entryTypeForPath(null, isFolder: true), EntryType.folder);
    });

    test('unknown or missing extension -> book (historical behavior)', () {
      expect(
        entryTypeForPath('/books/no_extension', isFolder: false),
        EntryType.book,
      );
      expect(
        entryTypeForPath('/books/file.txt', isFolder: false),
        EntryType.book,
      );
      expect(entryTypeForPath(null, isFolder: false), EntryType.book);
      expect(entryTypeForPath('', isFolder: false), EntryType.book);
    });
  });

  group('entryImagePath', () {
    test('builds the thumbnail URL when the tag exists', () {
      expect(
        entryImagePath(
          serverUrl: 'http://server:8096',
          itemId: 'abc123',
          imageTags: {'Primary': 'tagxyz'},
        ),
        'http://server:8096/Items/abc123/Images/Primary?&quality=90&Tag=tagxyz',
      );
    });

    test('returns Asset when the tag is missing (imageTags! guard)', () {
      expect(
        entryImagePath(
          serverUrl: 'http://server:8096',
          itemId: 'abc123',
          imageTags: null,
        ),
        'Asset',
      );
      expect(
        entryImagePath(
          serverUrl: 'http://server:8096',
          itemId: 'abc123',
          imageTags: const {},
        ),
        'Asset',
      );
      expect(
        entryImagePath(
          serverUrl: 'http://server:8096',
          itemId: 'abc123',
          imageTags: const {'Primary': null},
        ),
        'Asset',
      );
    });
  });

  group('releaseYear', () {
    test('known year', () {
      expect(releaseYear(2021), '2021');
    });

    test('unknown year -> empty string (not "null")', () {
      expect(releaseYear(null), '');
    });
  });
}
