// The purpose of this file is to show the whole library as an infinite grid.
// The home screen only shows small bounded sections and links here, so a
// large catalog is never materialized on the home screen.
import 'package:flutter/material.dart';
import 'package:jellybook/l10n/app_localizations.dart';
import 'package:jellybook/models/entry.dart';
import 'package:jellybook/providers/fetchCategories.dart';
import 'package:jellybook/screens/MainScreens/mainMenu.dart';
import 'package:jellybook/screens/MainScreens/searchScreen.dart';
import 'package:jellybook/variables.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen();

  @override
  _LibraryScreenState createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  static const _pageSize = 20;
  late final PagingController<int, Entry> _pagingController =
      PagingController<int, Entry>(
    getNextPageKey: (state) {
      if (state.pages == null) return 0;
      final lastPage = state.pages!.last;
      if (lastPage.length < _pageSize) return null;
      return state.keys!.last + lastPage.length;
    },
    fetchPage: _fetchPage,
  );

  Future<List<Entry>> _fetchPage(int pageKey) async {
    logger.i('pageKey: $pageKey');
    try {
      final result = await fetchEntries(pageKey, _pageSize);
      logger.i("result.\$1: ${result.$1}");
      return result.$2;
    } catch (error, stackTrace) {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      bool useSentry = prefs.getBool('useSentry') ?? false;
      if (useSentry) {
        await Sentry.captureException(error, stackTrace: stackTrace);
      }
      rethrow;
    }
  }

  @override
  void dispose() {
    _pagingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)?.library ?? "Library"),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: AppLocalizations.of(context)?.search ?? 'Search',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => SearchScreen(),
                ),
              );
            },
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: <Widget>[
          PagingListener<int, Entry>(
            controller: _pagingController,
            builder: (context, state, fetchNextPage) => PagedSliverGrid<int, Entry>(
              state: state,
              fetchNextPage: fetchNextPage,
              addRepaintBoundaries: true,
              addSemanticIndexes: true,
              addAutomaticKeepAlives: true,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 1,
              ),
              builderDelegate: PagedChildBuilderDelegate<Entry>(
                itemBuilder: (context, entry, index) => SizedBox(
                  child: GridEntryWidget(entry),
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 80)),
        ],
      ),
    );
  }
}
