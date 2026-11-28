// The purpose of this file is to fetch the categories from the database

import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentacle/tentacle.dart';
import 'package:jellybook/providers/fetchBooks.dart';
import 'package:jellybook/providers/syncProgress.dart';
import 'package:jellybook/providers/folderProvider.dart';
import 'package:jellybook/models/entry.dart';
import 'package:jellybook/models/folder.dart';
import 'package:isar/isar.dart';
import 'package:package_info_plus/package_info_plus.dart' as p_info;
import 'package:jellybook/variables.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

// Incremental sync tuning: refreshes only ask the server for items saved
// after the last successful sync, minus a clock-skew margin (server and
// phone clocks may disagree by a few minutes). A full scan still runs when
// there is no watermark yet or the last full scan is older than this, so
// missed changes and server-side deletions are eventually picked up.
const int incrementalClockSkewMinutes = 10;
const int fullSyncIntervalDays = 7;

// Library selection (settings screen): keep only the ids the user picked.
// A null selection means "sync everything" (default, nothing stored yet);
// unknown ids are ignored so a view removed on the server cannot break sync.
// An empty selection syncs nothing and leaves the local data untouched.
List<String> selectedLibraryIds(List<String> allIds, List<String>? selected) {
  if (selected == null) return allIds;
  return allIds.where((id) => selected.contains(id)).toList();
}

// have optional perameter to have the function return the list of folders
Future<(List<Entry>, List<Folder>)> getServerCategories({
  force = false,
}) async {
  logger.d("getting server categories");
  final p_info.PackageInfo packageInfo =
      await p_info.PackageInfo.fromPlatform();
  final prefs = await SharedPreferences.getInstance();
  final token = prefs.getString('accessToken') ?? "";
  final url = prefs.getString('server') ?? "";
  final userId = prefs.getString('UserId') ?? "";
  final client = prefs.getString('client') ?? "JellyBook";
  final device = prefs.getString('device') ?? "";
  final deviceId = prefs.getString('deviceId') ?? "";
  final version = prefs.getString('version') ?? packageInfo.version;

  // check if already has books and folders
  final isar = Isar.getInstance();
  final List<Folder> foldersTemp = await isar!.folders.where().findAll();
  QueryBuilder<Entry, Entry, QAfterFilterCondition> typeNotBook =
      await isar.entrys.filter().not().typeEqualTo(EntryType.folder);
  List<Entry> booksTemp =
      await typeNotBook.and().isFavoritedEqualTo(true).sortByTitle().findAll();
  booksTemp.addAll(await typeNotBook
      .and()
      .isFavoritedEqualTo(false)
      .sortByTitle()
      .findAll());
  // A previous sync is only reusable when it completed for every library:
  // otherwise a partially synced catalog would be served forever.
  // `force` (manual refresh) always syncs again.
  final bool syncComplete = prefs.getBool('syncComplete') ?? false;
  if (foldersTemp.length > 0 &&
      booksTemp.length > 0 &&
      syncComplete &&
      !force) {
    return (booksTemp, foldersTemp);
  }

  // turn all the previous logger.d's into a single logger.d with multiple lines
  logger.i(
      "accessToken: $token\nserver: $url\nUserId: $userId\nclient: $client\ndevice: $device\ndeviceId: $deviceId\nversion: $version");

  logger.d("got prefs");
  Map<String, String> headers =
      getHeaders(url, client, device, deviceId, version, token);
  final api = Tentacle(basePathOverride: url).getUserViewApi();
  var response;
  try {
    response = await api.getUserViews(
      userId: userId,
      headers: headers,
      includeHidden: true,
    );
    // logger.d(response);
  } catch (e, s) {
    bool useSentry = prefs.getBool('useSentry') ?? false;
    if (useSentry) await Sentry.captureException(e, stackTrace: s);
    logger.e(e);
  }

  logger.d("got response");
  logger.d(response?.statusCode.toString());
  final data = response.data.items
      .where((element) => element.collectionType == CollectionType.books)
      .toList();

  bool hasComics = true;
  if (hasComics) {
    String comicsId = '';
    String etag = '';
    List<String> categories = [];
    // Optional library selection (settings): only sync the picked views.
    final keptIds = selectedLibraryIds(
        // `data` is dynamic (untyped `response` above), so this map must
        // declare its type explicitly: otherwise it builds a List<dynamic>
        // at runtime, which crashes when passed as List<String>.
        data.map<String>((e) => e.id as String).toList(),
        prefs.getStringList('syncLibraries'));
    final views = data.where((e) => keptIds.contains(e.id)).toList();
    // add all data['Items'] to categories
    views.forEach((element) {
      categories.add(element.name);
    });

    List<Entry> comics = [];
    List<String> comicsIds = [];
    logger.d("selected: " + categories.toString());
    views.forEach((element) {
      comicsId = element.id;
      comicsIds.add(comicsId);
      etag = element.etag;
      // comicsArray.add(getComics(comicsId, etag));
    });
    // A failing library must never block the others: sync each view in
    // isolation and report the failures instead of throwing.
    if (force) {
      // A manual refresh restarts every library from the first page
      // instead of resuming a previous offset.
      for (final id in comicsIds) {
        await prefs.remove('syncOffset_$id');
      }
    }
    final syncToken = startSync();
    final failures = <String>[];
    bool cancelled = false;
    // Every id synced from the server: used after a fully successful sync
    // to delete local entries that no longer exist on the server.
    final seenIds = <String>{};
    // Incremental syncs only cover changed items, so deletions are only
    // reconciled when every library ran a full scan in this run.
    bool allFullSync = true;
    final now = DateTime.now();
    try {
      for (int i = 0; i < comicsIds.length; i++) {
        if (syncToken.isCancelled) {
          cancelled = true;
          break;
        }
        syncProgress.value = SyncProgress(library: categories[i], done: 0);
        // Incremental sync when possible: only fetch items saved since the
        // last successful sync of this library. A full scan runs on manual
        // refresh, without watermark, or when the last full scan is too old.
        final libraryId = comicsIds[i];
        DateTime? minSaved;
        bool fullSync = true;
        if (!force) {
          final lastFull = prefs.getInt('lastFullSyncAt_$libraryId');
          final lastSync = prefs.getInt('lastSyncAt_$libraryId');
          if (lastFull != null &&
              lastSync != null &&
              now.millisecondsSinceEpoch - lastFull <
                  fullSyncIntervalDays * 24 * 60 * 60 * 1000) {
            minSaved = DateTime.fromMillisecondsSinceEpoch(lastSync)
                .subtract(Duration(minutes: incrementalClockSkewMinutes));
            fullSync = false;
          }
        }
        if (!fullSync) {
          allFullSync = false;
        }
        try {
          final synced = await getComics(
            libraryId,
            cancelToken: syncToken,
            seenIds: seenIds,
            minDateLastSaved: minSaved,
            onProgress: (done, total) {
              syncProgress.value = SyncProgress(
                library: categories[i],
                done: done,
                total: total,
              );
            },
          );
          await prefs.setInt(
              'lastSyncAt_$libraryId', now.millisecondsSinceEpoch);
          if (fullSync) {
            await prefs.setInt(
                'lastFullSyncAt_$libraryId', now.millisecondsSinceEpoch);
          }
          logger.d("synced $synced items from ${categories[i]}");
        } catch (e, s) {
          if (syncToken.isCancelled) {
            cancelled = true;
            break;
          }
          failures.add(categories[i]);
          logger.e("failed to sync ${categories[i]}: $e");
          bool useSentry = prefs.getBool('useSentry') ?? false;
          if (useSentry) await Sentry.captureException(e, stackTrace: s);
        }
      }
    } finally {
      endSync();
    }
    // Delete entries removed from the server, but only after a fully
    // successful FULL sync: with a partial view any local entry could
    // wrongly look removed, and an incremental sync only sees changed items.
    // Best effort: a failure here only logs, the sync itself already
    // succeeded and the next sync retries the cleanup.
    if (failures.isEmpty && !cancelled && allFullSync && seenIds.isNotEmpty) {
      try {
        final deleted = await reconcileEntries(seenIds);
        logger.d("reconciled $deleted removed entries");
      } catch (e, s) {
        logger.e("failed to reconcile removed entries: $e");
        bool useSentry = prefs.getBool('useSentry') ?? false;
        if (useSentry) await Sentry.captureException(e, stackTrace: s);
      }
    }
    await prefs.setBool('syncComplete', failures.isEmpty && !cancelled);
    syncProgress.value = SyncProgress(
      library: '',
      done: 0,
      complete: true,
      failures: failures,
      cancelled: cancelled,
    );
    comics = await typeNotBook.sortByTitle().findAll();
    comics.sort((a, b) => a.title.compareTo(b.title));

    prefs.setStringList('comicsIds', comicsIds);

    List<Entry> likedComics = [];
    List<Entry> unlikedComics = [];
    logger.d(comics.length.toString());
    for (int i = 0; i < comics.length; i++) {
      if (comics[i].isFavorited) {
        likedComics.add(comics[i]);
      } else {
        unlikedComics.add(comics[i]);
      }
    }

    likedComics.sort((a, b) => a.title.compareTo(b.title));
    unlikedComics.sort((a, b) => a.title.compareTo(b.title));

    logger.d("likedComics: " + likedComics.length.toString());
    logger.d("unlikedComics: " + unlikedComics.length.toString());
    comics = likedComics + unlikedComics;
    logger.d("comics: " + comics.length.toString());

    // final isar = Isar.getInstance();
    List<String> categoriesList = [];
    for (int i = 0; i < views.length; i++) {
      categoriesList.add(views[i].name);
    }
    logger.i("categoriesList: $categoriesList");
    prefs.setStringList('categories', categoriesList);
    // List<Entry> entries = await isar!.entrys.where().findAll();

    await CreateFolders.getFolders(categoriesList);
    List<Folder> folders = await isar.folders.where().findAll();

    // for (int i = 0; i < comics.length; i++) {
    //   logger.d("${comics[i].title} : ${comics[i].isarId}");
    // }

    // first 50 comics
    comics = comics.take(50).toList();

    return (comics, folders);
  }
}

Future<(int, List<Entry>)> fetchEntries(int offset, int limit) async {
  final isar = Isar.getInstance();
  // Favorites first, then everything else, but only the requested page is
  // ever loaded: two bounded queries instead of two full-table scans.
  // (offset, limit) apply to the favorites-then-rest concatenation, so a
  // page straddling the boundary is served with one query per section.
  QueryBuilder<Entry, Entry, QAfterFilterCondition> typeNotBook =
      isar!.entrys.filter().not().typeEqualTo(EntryType.folder);
  final int favoritesCount =
      await typeNotBook.and().isFavoritedEqualTo(true).count();
  final int othersCount =
      await typeNotBook.and().isFavoritedEqualTo(false).count();
  final List<Entry> entries = [];
  if (offset < favoritesCount) {
    entries.addAll(await typeNotBook
        .and()
        .isFavoritedEqualTo(true)
        .sortByTitle()
        .offset(offset)
        .limit(limit)
        .findAll());
  }
  if (entries.length < limit) {
    final int othersOffset =
        offset <= favoritesCount ? 0 : offset - favoritesCount;
    entries.addAll(await typeNotBook
        .and()
        .isFavoritedEqualTo(false)
        .sortByTitle()
        .offset(othersOffset)
        .limit(limit - entries.length)
        .findAll());
  }
  logger.f("entries: " + entries.length.toString());
  return (favoritesCount + othersCount, entries);
}

// Maximum entries loaded for one home-screen section.
const int homeSectionLimit = 20;

// Bounded home-screen content: folders plus small favorites and in-progress
// selections. Never materialize the whole catalog on the home screen; the
// full library lives on the dedicated library screen.
Future<(List<Folder>, List<Entry>, List<Entry>)> fetchHomeSections() async {
  final isar = Isar.getInstance();
  final folders = await isar!.folders.where().findAll();
  final favorites = await isar.entrys
      .filter()
      .not()
      .typeEqualTo(EntryType.folder)
      .and()
      .isFavoritedEqualTo(true)
      .sortByTitle()
      .limit(homeSectionLimit)
      .findAll();
  // Same "started but not finished" definition as ContinueReadingScreen.
  final inProgress = await isar.entrys
      .filter()
      .group((q) => q.downloadedEqualTo(true).and().pageNumGreaterThan(0))
      .or()
      .group((q) => q.epubCfiIsNotEmpty().and().downloadedEqualTo(true))
      .sortByTitle()
      .limit(homeSectionLimit)
      .findAll();
  return (folders, favorites, inProgress);
}

// check to see if a folder isn't a subfolder of another folder
Future<List<Map<String, dynamic>>> compareFolders(
  List<Map<String, dynamic>> folders,
) async {
  logger.d("comparing folders");
  List<Map<String, dynamic>> newFolders = [];
  logger.d("folders: " + folders.length.toString());
  for (int i = 0; i < folders.length; i++) {
    logger.d("folder: " + folders[i]['name']);
    bool isSubfolder = false;
    for (int j = 0; j < folders.length; j++) {
      if (i != j) {
        if (folders[j]['entries'].contains(folders[i]['id'])) {
          isSubfolder = true;
        }
      }
    }
    if (!isSubfolder) {
      newFolders.add(folders[i]);
    }
  }
  logger.d("newFolders: " + newFolders.length.toString());
  return newFolders;
}

Future<(List<Entry>, List<Folder>)> getServerCategoriesOffline() async {
  logger.d("getting server categories");

  bool hasComics = true;
  if (hasComics) {
    // get the comics and folders from the database
    final isar = Isar.getInstance();
    List<Entry> entries = await isar!.entrys
        .where()
        .filter()
        .group((q) {
          return q
              .typeEqualTo(EntryType.book)
              .or()
              .typeEqualTo(EntryType.comic)
              .or()
              .typeEqualTo(EntryType.audiobook);
        })
        .and()
        .downloadedEqualTo(true)
        .and()
        .isFavoritedEqualTo(false)
        .sortByTitle()
        .findAll();
    entries.addAll(await isar.entrys
        .where()
        .filter()
        .group((q) {
          return q
              .typeEqualTo(EntryType.book)
              .or()
              .typeEqualTo(EntryType.comic)
              .or()
              .typeEqualTo(EntryType.audiobook);
        })
        .and()
        .downloadedEqualTo(true)
        .and()
        .isFavoritedEqualTo(true)
        .sortByTitle()
        .findAll());

    List<Folder> folders = await isar.folders.where().findAll();
    logger.d("got entries and folders");
    logger.d(folders.toString());

    return (entries, folders);
  }
}
