// Pure helpers for the server -> Entry mapping.
//
// Extracted from `fetchBooks.dart` so they can be unit-tested without Isar
// or network access: the old type detection compared the *full* path
// (`bookFileTypes.contains(entryPath)`), which was always false and
// classified every file as `EntryType.book`.

import 'package:jellybook/models/entry.dart';

/// Recognized extensions by category (lowercase, without the dot).
const Set<String> bookFileTypes = {'pdf', 'epub', 'mobi', 'azw3', 'kpf'};
const Set<String> comicFileTypes = {'cbz', 'cbr', 'zip', 'rar'};
const Set<String> audioFileTypes = {
  'flac',
  'mpga',
  'mp3',
  'm3u',
  'm3u8',
  'm4a',
  'm4b',
  'wav',
};

/// Resolves the [EntryType] from the file path.
///
/// Only the extension (suffix after the last `.`) is compared, lowercased.
/// Folders always stay `EntryType.folder`. Any unknown or missing extension
/// falls back to `EntryType.book`, preserving the historical behavior
/// instead of dropping the entry.
EntryType entryTypeForPath(String? path, {required bool isFolder}) {
  if (isFolder) {
    return EntryType.folder;
  }
  final lower = path?.toLowerCase() ?? '';
  // Strip any query (?Tag=...) or fragment (#...) appended to the URL.
  final clean = lower.split('?').first.split('#').first;
  final dot = clean.lastIndexOf('.');
  // No extension (or path ending with `.` or `/`) -> book default.
  if (dot == -1 || dot == clean.length - 1 || clean.endsWith('/')) {
    return EntryType.book;
  }
  final ext = clean.substring(dot + 1);
  if (bookFileTypes.contains(ext)) {
    return EntryType.book;
  }
  if (comicFileTypes.contains(ext)) {
    return EntryType.comic;
  }
  if (audioFileTypes.contains(ext)) {
    return EntryType.audiobook;
  }
  return EntryType.book;
}

/// Builds the thumbnail URL, or `'Asset'` (local placeholder).
///
/// The `!` on `imageTags` in the old code crashed whenever the server
/// returned no image tag; here a missing/empty tag yields `'Asset'`.
String entryImagePath({
  required String serverUrl,
  required String itemId,
  required Map<String, String?>? imageTags,
}) {
  final tag = imageTags?['Primary'];
  if (tag == null || tag.isEmpty) {
    return 'Asset';
  }
  return '$serverUrl/Items/$itemId/Images/Primary?&quality=90&Tag=$tag';
}

/// Displayable production year: `''` when unknown.
///
/// The old code produced the literal string `"null"`.
String releaseYear(int? productionYear) =>
    productionYear?.toString() ?? '';
