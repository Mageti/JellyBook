// the purpose of this file is to fetch books from the database to be displayed in the app

import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentacle/tentacle.dart';
import 'package:built_collection/built_collection.dart';
import 'package:dio/dio.dart';

// database imports
import 'package:jellybook/models/entry.dart';
import 'package:jellybook/models/folder.dart';
import 'package:isar/isar.dart';
import 'package:jellybook/variables.dart';
import 'package:jellybook/providers/entry_mapping.dart';

// Number of items requested per page from the Jellyfin server.
// Small enough to keep each response far below mobile timeout and memory
// limits, large enough to sync big libraries in a reasonable time.
const int syncPageSize = 200;

// Sync one library view (e.g. "Livres") into the local Isar database.
//
// Pages through the whole view with startIndex/limit (Jellyfin returns at
// most [syncPageSize] items per request) and upserts each page in its own
// write transaction, so memory and transaction size stay bounded no matter
// how large the library is. Only catalog fields are requested: the
// description is loaded lazily when an entry is opened, and cover tags
// stay enabled so existing artwork keeps working.
// Throws on failure so the caller can isolate per-library errors.
// [onProgress] reports the persisted position after each page; [cancelToken]
// aborts the sync, keeping the persisted offset for a later resume.
// [seenIds] collects every synced server id when provided, so the caller
// can delete local entries that no longer exist on the server.
// [minDateLastSaved] restricts the sync to items saved on the server after
// this date (incremental sync): pagination, upsert and progress work the
// same, only the server-side selection is narrower.
Future<int> getComics(
  String comicsId, {
  void Function(int done, int? total)? onProgress,
  CancelToken? cancelToken,
  Set<String>? seenIds,
  DateTime? minDateLastSaved,
}) async {
  logger.d('getting comics');
  final prefs = await SharedPreferences.getInstance();
  final token = prefs.getString('accessToken');
  final url = prefs.getString('server');
  final userId = prefs.getString('UserId');
  final client = prefs.getString('client');
  final device = prefs.getString('device');
  final deviceId = prefs.getString('deviceId');
  final version = prefs.getString('version');
  var headers = {
    'Accept': 'application/json',
    'Connection': 'keep-alive',
    'Accept-Language': 'en-US,en;q=0.5',
    'Accept-Encoding': 'gzip, deflate',
    'Authorization':
        'MediaBrowser Client="$client", Device="$device", DeviceId="$deviceId", Version="$version", Token="$token"',
  };
  // make a built list of the fields
  // Catalog fields only: no overview (loaded lazily when an entry is
  // opened) and no childCount/mediaSourceCount which the app never reads.
  BuiltList<ItemFields> fieldsList = BuiltList<ItemFields>([
    ItemFields.sortName,
    ItemFields.path,
    ItemFields.tags,
    ItemFields.parentId,
    ItemFields.dateCreated,
  ]);

  // turn into built list
  final api = Tentacle(basePathOverride: url).getLibraryApi();
  final isar = Isar.getInstance();
  logger.d("Now saving comics to database");

  // sortBy must stay identical on every page: Jellyfin pagination is only
  // stable when the ordering cannot change between requests.
  final sortBy =
      BuiltList<ItemSortBy>([ItemSortBy.isFolder, ItemSortBy.sortName]);
  final sortOrder = BuiltList<SortOrder>([SortOrder.ascending]);

  int startIndex = prefs.getInt('syncOffset_$comicsId') ?? 0;
  int synced = 0;
  int? total;
  // Count the total once per run (not per page, and again after a resume so
  // the progress bar always has a denominator).
  bool countTotal = true;
  while (true) {
    // No try/catch here on purpose: a failure throws so the caller can
    // isolate it to this library instead of silently syncing zero items.
    final response = await api.getItems(
      userId: userId!,
      headers: headers,
      startIndex: startIndex,
      limit: syncPageSize,
      enableTotalRecordCount: countTotal,
      fields: fieldsList,
      imageTypeLimit: 1,
      parentId: comicsId,
      recursive: true,
      sortBy: sortBy,
      sortOrder: sortOrder,
      cancelToken: cancelToken,
      minDateLastSaved: minDateLastSaved,
    );
    final BuiltList<BaseItemDto> page = response.data?.items ?? BuiltList();
    if (page.isEmpty) {
      break;
    }

    // Load only the entries of this page so local-only state (progress,
    // downloads, descriptions) survives the sync.
    final ids = page.map((item) => item.id ?? '').toList();
    final existing = await isar!.entrys
        .filter()
        .anyOf(ids, (q, String id) => q.idEqualTo(id))
        .findAll();
    final existingById = {for (final known in existing) known.id: known};

    final batch = <Entry>[];
    for (final element in page) {
      final itemId = element.id;
      if (itemId == null || itemId.isEmpty) {
        continue;
      }
      seenIds?.add(itemId);
      final previous = existingById[itemId];
      // The extension is taken from the suffix (see entry_mapping.dart);
      // the old code compared the full path and always fell back to book.
      final isFolder = element.isFolder ?? false;
      Entry entry = Entry(
        id: itemId,
        title: element.name ?? '',
        imagePath: entryImagePath(
          serverUrl: url ?? '',
          itemId: itemId,
          imageTags: element.imageTags?.asMap(),
        ),
        releaseDate: releaseYear(element.productionYear),
        path: element.path ?? '',
        // The sync request does not fetch overviews: keep the locally
        // stored description (filled lazily when the entry is opened).
        description: previous?.description ?? '',
        url: url ?? '',
        rating: element.communityRating ?? -1,
        type: entryTypeForPath(element.path, isFolder: isFolder),
        tags: element.tags != null ? element.tags!.toList() : [],
        parentId: element.parentId ?? '',
        isFavorited: element.userData?.isFavorite ?? false,
        downloaded: false,
      );

      if (previous != null) {
        entry.isarId = previous.isarId;
        entry.downloaded = previous.downloaded;
        entry.progress = previous.progress;
        entry.folderPath = previous.folderPath;
        entry.filePath = previous.filePath;
        entry.epubCfi = previous.epubCfi;
        entry.pageNum = previous.pageNum;
      }
      batch.add(entry);
    }
    await isar.writeTxn(() async {
      await isar.entrys.putAll(batch);
    });
    synced += batch.length;
    startIndex += page.length;
    total ??= response.data?.totalRecordCount;
    countTotal = false;
    // Persist the offset before reporting: a crash or cancel resumes here.
    await prefs.setInt('syncOffset_$comicsId', startIndex);
    onProgress?.call(startIndex, total);
    logger.d("synced $synced items");
    if (page.length < syncPageSize) {
      break;
    }
  }

  // The library is fully synced: drop the resume offset.
  await prefs.remove('syncOffset_$comicsId');

  // Rebuild folders only when something changed: the rebuild scans the
  // whole table, which would defeat an (empty) incremental sync.
  if (synced > 0) {
    await updateFolders();
  }
  return synced;
}

// Deletes local entries whose server id is missing from [seenIds].
//
// Only call after every library synced without error or cancellation: with
// a partial view of the server, any local entry could look "removed". Only
// the lightweight id list is loaded to find the stale entries; deletions
// run in bounded batches so memory stays flat on large libraries.
Future<int> reconcileEntries(Set<String> seenIds) async {
  final isar = Isar.getInstance();
  if (isar == null) {
    return 0;
  }
  final allIds = await isar.entrys.where().idProperty().findAll();
  final staleIds = allIds.where((id) => !seenIds.contains(id)).toList();
  // Delete in bounded batches: each chunk loads at most 500 entries.
  const batchSize = 500;
  for (var i = 0; i < staleIds.length; i += batchSize) {
    final end =
        i + batchSize < staleIds.length ? i + batchSize : staleIds.length;
    final chunk = staleIds.sublist(i, end);
    final doomed = await isar.entrys
        .filter()
        .anyOf(chunk, (q, String id) => q.idEqualTo(id))
        .findAll();
    await isar.writeTxn(() async {
      await isar.entrys.deleteAll(doomed.map((e) => e.isarId).toList());
    });
  }
  return staleIds.length;
}

// Maximum server-side search results per query: small enough to include
// overviews (shown in the results list) without a heavy response.
const int serverSearchLimit = 40;

// Merges the bounded offline search results (books first, then comics) and
// caps the total so the results list never materializes the whole catalog.
List<Entry> mergeSearchResults(
  List<Entry> books,
  List<Entry> comics, {
  int limit = 50,
}) {
  return [...books, ...comics].take(limit).toList();
}

// Searches the server catalog and upserts the results locally, returning them.
//
// Unlike the sync, overviews ARE requested: the page is small (see
// [serverSearchLimit]) and the results list displays descriptions. A
// non-empty server overview wins (it is fresher than anything stored); an
// empty one never wipes the locally stored description (see lazy loading).
// Local-only state (progress, downloads, ...) survives like in the sync.
// Throws on failure so the caller can fall back to the offline search.
Future<List<Entry>> searchServerEntries(
  String query, {
  int limit = serverSearchLimit,
  CancelToken? cancelToken,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final token = prefs.getString('accessToken');
  final url = prefs.getString('server');
  final userId = prefs.getString('UserId');
  final client = prefs.getString('client');
  final device = prefs.getString('device');
  final deviceId = prefs.getString('deviceId');
  final version = prefs.getString('version');
  var headers = {
    'Accept': 'application/json',
    'Connection': 'keep-alive',
    'Accept-Language': 'en-US,en;q=0.5',
    'Accept-Encoding': 'gzip, deflate',
    'Authorization':
        'MediaBrowser Client="$client", Device="$device", DeviceId="$deviceId", Version="$version", Token="$token"',
  };
  // Overview is included on purpose here: the search page is tiny and the
  // results list shows descriptions.
  BuiltList<ItemFields> fieldsList = BuiltList<ItemFields>([
    ItemFields.sortName,
    ItemFields.path,
    ItemFields.tags,
    ItemFields.parentId,
    ItemFields.dateCreated,
    ItemFields.overview,
  ]);

  final api = Tentacle(basePathOverride: url).getLibraryApi();
  final isar = Isar.getInstance();
  final response = await api.getItems(
    userId: userId!,
    headers: headers,
    searchTerm: query,
    limit: limit,
    recursive: true,
    fields: fieldsList,
    includeItemTypes: BuiltList<BaseItemKind>([BaseItemKind.book]),
    imageTypeLimit: 1,
    enableTotalRecordCount: false,
    cancelToken: cancelToken,
  );
  final BuiltList<BaseItemDto> items = response.data?.items ?? BuiltList();

  final ids = items.map((item) => item.id ?? '').toList();
  final existing = await isar!.entrys
      .filter()
      .anyOf(ids, (q, String id) => q.idEqualTo(id))
      .findAll();
  final existingById = {for (final known in existing) known.id: known};

  final results = <Entry>[];
  for (final element in items) {
    final itemId = element.id;
    if (itemId == null || itemId.isEmpty) {
      continue;
    }
    final previous = existingById[itemId];
    final isFolder = element.isFolder ?? false;
    final serverOverview = element.overview ?? '';
    Entry entry = Entry(
      id: itemId,
      title: element.name ?? '',
      imagePath: entryImagePath(
        serverUrl: url ?? '',
        itemId: itemId,
        imageTags: element.imageTags?.asMap(),
      ),
      releaseDate: releaseYear(element.productionYear),
      path: element.path ?? '',
      // The search request fetches overviews: a non-empty server value is
      // fresher than the stored one, but an empty one must not wipe a
      // description loaded lazily when the entry was opened.
      description: serverOverview.isNotEmpty
          ? serverOverview
          : previous?.description ?? '',
      url: url ?? '',
      rating: element.communityRating ?? -1,
      type: entryTypeForPath(element.path, isFolder: isFolder),
      tags: element.tags != null ? element.tags!.toList() : [],
      parentId: element.parentId ?? '',
      isFavorited: element.userData?.isFavorite ?? false,
      downloaded: false,
    );

    if (previous != null) {
      entry.isarId = previous.isarId;
      entry.downloaded = previous.downloaded;
      entry.progress = previous.progress;
      entry.folderPath = previous.folderPath;
      entry.filePath = previous.filePath;
      entry.epubCfi = previous.epubCfi;
      entry.pageNum = previous.pageNum;
    }
    results.add(entry);
  }
  await isar.writeTxn(() async {
    await isar.entrys.putAll(results);
  });
  return results;
}

Future<void> updateFolders() async {
  final isar = Isar.getInstance();
  List<Entry> entryFolders =
      await isar!.entrys.filter().typeEqualTo(EntryType.folder).findAll();
  List<Entry> entrys = await isar.entrys.where().findAll();
  List<Folder> folders = await isar.folders.where().findAll();
  final foldersById = {for (final folder in folders) folder.id: folder};
  // check if any folders are missing
  for (Entry e in entryFolders) {
    if (!foldersById.containsKey(e.id)) {
      // add folder
      final folder = Folder(
        id: e.id,
        name: e.title,
        image: e.imagePath,
      );
      folders.add(folder);
      foldersById[folder.id] = folder;
    }
  }
  // Rebuild folder contents from scratch: one pass over all entries grouped
  // by parentId, instead of one indexWhere scan per entry. Rebuilding (and
  // not only appending) also drops entries that no longer exist.
  final childrenByParent = <String, Set<String>>{};
  for (Entry e in entrys) {
    if (e.parentId.isEmpty) {
      continue;
    }
    (childrenByParent[e.parentId] ??= <String>{}).add(e.id);
  }
  for (final folder in folders) {
    folder.bookIds = childrenByParent[folder.id]?.toList() ?? [];
  }

  await isar.writeTxn(() async {
    await isar.folders.putAll(folders);
  });
}

Map<String, String> getHeaders(
  String url,
  String client,
  String device,
  String deviceId,
  String version,
  String token,
) {
  var uri = Uri.parse(url);
  var headers = {
    'Accept': 'application/json',
    'Accept-Language': 'en-US,en;q=0.5',
    'Accept-Encoding': 'gzip, deflate',
    'Authorization':
        'MediaBrowser Client="$client", Device="$device", DeviceId="$deviceId", Version="$version", Token="$token"',
    'Connection': 'keep-alive',
  };

  if (uri.scheme == "https") {
    headers.addAll({
      'Host': uri.host,
      'Sec-Fetch-Dest': 'empty',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Site': 'same-origin',
    });
  }

  return headers;
}
