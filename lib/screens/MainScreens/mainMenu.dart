// The purpose of this file is to create the main menu screen (this is part of the list of screens in the bottom navigation bar)
import 'package:flutter/material.dart';
import 'package:jellybook/models/folder.dart';
import 'package:jellybook/providers/fetchCategories.dart';
import 'package:jellybook/screens/collectionScreen.dart';
import 'package:jellybook/screens/infoScreen.dart';
import 'package:jellybook/screens/loginScreen.dart';
import 'package:jellybook/screens/MainScreens/libraryScreen.dart';
import 'package:jellybook/screens/MainScreens/searchScreen.dart';
import 'package:jellybook/models/login.dart';
import 'package:jellybook/screens/offlineBookReader.dart';
import 'package:isar/isar.dart';
import 'package:isar_flutter_libs/isar_flutter_libs.dart';
import 'package:jellybook/models/entry.dart';
import 'package:jellybook/providers/syncProgress.dart';
import 'package:auto_size_text/auto_size_text.dart';
import 'package:fancy_shimmer_image/fancy_shimmer_image.dart';
import 'package:jellybook/l10n/app_localizations.dart';
import 'package:jellybook/variables.dart';
import 'package:jellybook/widgets/roundedImageWithShadow.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MainMenu extends StatefulWidget {
  @override
  _MainMenuState createState() => _MainMenuState();
}

class _MainMenuState extends State<MainMenu> {
  /*
           Heres what this should look like:
           - should be a grid view of cards
           - each comic should have its own card
           - the cards should have:
                - a photo
                - the title
                - the release data if known
                - a more info button
                - a progress bar if book has been started
           - At the bottom will be a bar witch will contain the following sections:
                - a library section
                - a search section
                - a settings section
        */
  Future<void> logout() async {
    final isar = Isar.getInstance();
    List<Login> logins = await isar!.logins.where().findAll();
    List<int> loginIds = logins.map((e) => e.isarId).toList();
    List<Entry> entries = await isar.entrys.where().findAll();
    List<int> entryIds = entries.map((e) => e.isarId).toList();
    List<Folder> folders = await isar.folders.where().findAll();
    List<int> folderIds = folders.map((e) => e.isarId).toList();
    await isar.writeTxn(() async {
      logger.i('deleted ${loginIds.length} logins');
      isar.logins.deleteAll(loginIds);
      logger.i('deleted ${entryIds.length} entries');
      isar.entrys.deleteAll(entryIds);
      logger.i('deleted ${folderIds.length} folders');
      isar.folders.deleteAll(folderIds);
    });
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (context) => LoginScreen()),
    );
  }

  bool force = false;
  SharedPreferences? prefs;
  bool _syncSnackVisible = false;

  // Created once, not on every build: building a new future in build()
  // would restart a full library sync on each setState.
  late Future<(List<Folder>, List<Entry>, List<Entry>)> _homeFuture;

  // Runs the library sync, then reads only the small bounded sections
  // displayed on the home screen.
  Future<(List<Folder>, List<Entry>, List<Entry>)> _loadHome(
      {required bool force}) async {
    await getServerCategories(force: force);
    return fetchHomeSections();
  }

  // Manual refresh, also used as the retry action after a partial sync.
  void _refresh() {
    setState(
      () {
        force = true;
        _homeFuture = _loadHome(force: true);
      },
    );
  }

  // Shows the running sync as a persistent snackbar (its content updates
  // itself from [syncProgress]) and reports libraries that failed to sync.
  void _onSyncProgressChanged() {
    if (!mounted) {
      return;
    }
    final progress = syncProgress.value;
    if (progress == null) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (!progress.complete) {
      if (_syncSnackVisible) {
        return;
      }
      _syncSnackVisible = true;
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(days: 1),
          content: const _SyncSnackContent(),
          action: SnackBarAction(
            label: AppLocalizations.of(context)?.cancel ?? 'Cancel',
            onPressed: cancelSync,
          ),
        ),
      );

      return;
    }
    if (_syncSnackVisible) {
      _syncSnackVisible = false;
      messenger.hideCurrentSnackBar();
    }
    if (progress.failures.isNotEmpty) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)?.syncFailed ??
                'Some libraries could not be synced',
          ),
          action: SnackBarAction(
            label: AppLocalizations.of(context)?.refresh ?? 'Refresh',
            onPressed: _refresh,
          ),
        ),
      );
    }
  }

  Future<void> getSharedPrefs() async {
    prefs = await SharedPreferences.getInstance();
  }

  @override
  void initState() {
    super.initState();
    _homeFuture = _loadHome(force: false);
    syncProgress.addListener(_onSyncProgressChanged);
    getSharedPrefs().then((value) => setUseSentry());
  }

  @override
  void dispose() {
    syncProgress.removeListener(_onSyncProgressChanged);
    super.dispose();
  }

  bool useSentryNull() {
    return prefs?.getBool("useSentry") == null;
  }

  Future<void> setUseSentry() async {
    if (useSentryNull()) {
      showDialog(
        context: context,
        builder: (BuildContext context) {
          return AlertDialog(
            title: Text(
              AppLocalizations.of(context)?.useSentry ?? "Use Sentry",
            ),
            content: Text(AppLocalizations.of(context)?.sentryExplanation ??
                "Enable Sentry logging to quickly diagnose and fix issues! This provides us with real-time error tracking without compromising your privacy. Please help support JellyBook's development by turning on logging."),
            actions: [
              TextButton(
                onPressed: () {
                  prefs?.setBool("useSentry", true);
                  Navigator.of(context).pop();
                },
                child: Text(
                  AppLocalizations.of(context)?.yes ?? "Yes",
                ),
              ),
              TextButton(
                onPressed: () {
                  prefs?.setBool("useSentry", false);
                  Navigator.of(context).pop();
                },
                child: Text(
                  AppLocalizations.of(context)?.no ?? "No",
                ),
              ),
            ],
          );
        },
      );
    }
  }

// should be a futureBuilder
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          // icon: const Icon(Icons.home),
          icon: const Icon(Icons.refresh_rounded),
          tooltip: AppLocalizations.of(context)?.refresh ?? 'Refresh',
          onPressed: _refresh,
        ),
        title: Container(
          width: double.infinity,
          height: 40,
          decoration: BoxDecoration(
            color: Theme.of(context).primaryColor,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
              child: TextButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => SearchScreen(),
                ),
              );
            },
            child: Row(
              children: [
                Icon(
                  Icons.search,
                  color: Theme.of(context).secondaryHeaderColor,
                ),
                const SizedBox(width: 10),
                Text(
                  (AppLocalizations.of(context)?.search ?? 'Search') + '…',
                  style: TextStyle(
                    color: Theme.of(context).secondaryHeaderColor,
                    fontSize: 17,
                  ),
                ),
              ],
            ),
          )),
        ),
        // title: const Text('Home'),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Logout',
            onPressed: () {
              logout();
            },
          ),
        ],
      ),
      body: FutureBuilder<(List<Folder>, List<Entry>, List<Entry>)>(
        future: _homeFuture,
        builder: (context, AsyncSnapshot snapshot) {
          if (snapshot.connectionState == ConnectionState.done) {
            if (snapshot.hasData && snapshot.data != null) {
              final List<Folder> folders = snapshot.data.$1;
              final List<Entry> favorites = snapshot.data.$2;
              final List<Entry> inProgress = snapshot.data.$3;
              // Wrap Column in SliverToBoxAdapter for compatibility
              return CustomScrollView(
                slivers: <Widget>[
                  const SliverToBoxAdapter(child: SizedBox(height: 10)),
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Text(
                              AppLocalizations.of(context)?.collections ??
                                  "Collections",
                              style: const TextStyle(
                                  fontSize: 30, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: MediaQuery.of(context).size.height / 6 * 1.2,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            itemCount: folders.length,
                            itemExtent: MediaQuery.of(context).size.width / 3,
                            itemBuilder: (context, index) {
                              return SizedBox(
                                child: Card(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: InkWell(
                                    onTap: () async {
                                      logger.i("tapped");
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) =>
                                              collectionScreen(
                                            folderId: folders
                                                .elementAt(index)
                                                .id,
                                            name: folders
                                                .elementAt(index)
                                                .name,
                                            image: folders
                                                .elementAt(index)
                                                .image,
                                            bookIds: folders
                                                .elementAt(index)
                                                .bookIds,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Column(
                                      children: <Widget>[
                                        SizedBox(
                                          height: 10 *
                                              MediaQuery.of(context)
                                                  .size
                                                  .height /
                                              1000,
                                        ),
                                        Padding(
                                          padding: EdgeInsets.only(
                                              left: 10 *
                                                  MediaQuery.of(context)
                                                      .size
                                                      .width /
                                                  1000,
                                              right: 10 *
                                                  MediaQuery.of(context)
                                                      .size
                                                      .width /
                                                  1000),
                                          child: AutoSizeText(
                                            folders
                                                .elementAt(index)
                                                .name,
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            minFontSize: 5,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        // start all images at the same height rather than same offset
                                        SizedBox(
                                          height: 5 *
                                              MediaQuery.of(context)
                                                  .size
                                                  .height /
                                              1000,
                                        ),
                                        Flexible(
                                          child: SizedBox(
                                            child: RoundedImageWithShadow(
                                              imageUrl: folders
                                                  .elementAt(index)
                                                  .image,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(
                                          height: 10,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(
                          height: 10,
                        ),
                        const Divider(
                          height: 5,
                          thickness: 5,
                        ),
                        const SizedBox(
                          height: 10,
                        ),
                        if (favorites.isNotEmpty)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Text(
                                AppLocalizations.of(context)?.favorites ??
                                    "Favorites",
                                style: const TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        if (favorites.isNotEmpty)
                          const SizedBox(
                            height: 10,
                          ),
                        if (favorites.isNotEmpty)
                          SizedBox(
                            width: double.infinity,
                            height:
                                MediaQuery.of(context).size.height / 6 * 1.8,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              itemCount: favorites.length,
                              itemExtent:
                                  MediaQuery.of(context).size.width / 3,
                              itemBuilder: (context, index) =>
                                  GridEntryWidget(favorites[index]),
                            ),
                          ),
                        if (favorites.isNotEmpty)
                          const SizedBox(
                            height: 10,
                          ),
                        if (favorites.isNotEmpty)
                          const Divider(
                            height: 5,
                            thickness: 5,
                          ),
                        if (favorites.isNotEmpty)
                          const SizedBox(
                            height: 10,
                          ),
                        if (inProgress.isNotEmpty)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Text(
                                AppLocalizations.of(context)
                                        ?.continueReading ??
                                    "Continue Reading",
                                style: const TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        if (inProgress.isNotEmpty)
                          const SizedBox(
                            height: 10,
                          ),
                        if (inProgress.isNotEmpty)
                          SizedBox(
                            width: double.infinity,
                            height:
                                MediaQuery.of(context).size.height / 6 * 1.8,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              itemCount: inProgress.length,
                              itemExtent:
                                  MediaQuery.of(context).size.width / 3,
                              itemBuilder: (context, index) =>
                                  GridEntryWidget(inProgress[index]),
                            ),
                          ),
                        if (inProgress.isNotEmpty)
                          const SizedBox(
                            height: 10,
                          ),
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.library_books),
                              label: Text(
                                AppLocalizations.of(context)?.seeAll ??
                                    "See all",
                              ),
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) =>
                                        const LibraryScreen(),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(
                          height: 80,
                        ),
                      ],
                    ),
                  ),
                ],
              );
            } else if (snapshot.hasError) {
              // Handle error state
              return Center(
                child: Text(
                  "Error: ${snapshot.error}",
                  style: const TextStyle(color: Colors.red),
                ),
              );
            } else {
              // Handle null data state
              return const Center(
                child: Text("No data found"),
              );
            }
          } else {
            // Handle loading state
            return const Center(child: CircularProgressIndicator());
          }
        },
      ),
    );
  }
}

// Content of the sync progress snackbar: updates itself from [syncProgress].
class _SyncSnackContent extends StatelessWidget {
  const _SyncSnackContent();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SyncProgress?>(
      valueListenable: syncProgress,
      builder: (context, progress, _) {
        final done = progress?.done ?? 0;
        final total = progress?.total;
        final library = progress?.library ?? '';

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              total == null ? '$library • $done' : '$library • $done / $total',
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: total == null || total == 0 ? null : done / total,
            ),
          ],
        );
      },
    );
  }
}

class GridEntryWidget extends StatefulWidget {
  final Entry entry;

  const GridEntryWidget(this.entry);

  // createState function
  @override
  GridEntryWidgetState createState() => GridEntryWidgetState();
}

class GridEntryWidgetState extends State<GridEntryWidget> {
  @override
  Widget build(BuildContext context) {
    return Card(
      borderOnForeground: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        onTap: () async {
          logger.i("tapped");
          // logger.i(snapshot.data.$1.elementAt(index));
          Entry? updatedEntry = await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => InfoScreen(entry: widget.entry),
            ),
          );
          setState(() {
            widget.entry.isFavorited =
                updatedEntry?.isFavorited ?? widget.entry.isFavorited;
          });
        },
        child: Column(
          children: <Widget>[
            const SizedBox(
              height: 10,
            ),
            Stack(
              children: <Widget>[
                SizedBox(
                  // height should be 80% of the card
                  height: MediaQuery.of(context).size.height / 6 * 0.8,
                  child: RoundedImageWithShadow(
                    imageUrl: widget.entry.imagePath ?? 'Asset',
                  ),
                ),
                if (widget.entry.isFavorited == true)
                  // icon in circle in bottom $2 corner
                  // allow it to be off the image without being cut off
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context).primaryColor.withOpacity(0.8),
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.all(5),
                        child: Icon(
                          Icons.favorite,
                          color: Colors.red,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(
              height: 10,
            ),
            // auto size text to fit the width of the card (max 2 lines)

            Expanded(
              flex: 3,
              // give some padding to the text
              child: Padding(
                padding: const EdgeInsets.only(left: 5, right: 5),
                child: AutoSizeText(
                  widget.entry.title,
                  maxLines: 3,
                  minFontSize: 10,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),

            if (widget.entry.releaseDate != "null")
              Flexible(
                // give some padding to the text
                child: Padding(
                  padding: const EdgeInsets.only(left: 5, right: 5),
                  child: AutoSizeText(
                    widget.entry.releaseDate,
                    maxLines: 1,
                    minFontSize: 10,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                      color: Colors.grey,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
