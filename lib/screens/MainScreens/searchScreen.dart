// The purpose of this screen is to allow the user to search for a specific book/comic
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:isar/isar.dart';
import 'package:isar_flutter_libs/isar_flutter_libs.dart';
import 'package:jellybook/models/entry.dart';
import 'package:jellybook/providers/fetchBooks.dart';
import 'package:jellybook/providers/fixRichText.dart';
import 'package:jellybook/screens/infoScreen.dart';
import 'package:fancy_shimmer_image/fancy_shimmer_image.dart';
import 'package:auto_size_text/auto_size_text.dart';
import 'package:jellybook/l10n/app_localizations.dart';
import 'package:jellybook/variables.dart';
import 'package:jellybook/widgets/roundedImageWithShadow.dart';

class SearchScreen extends StatefulWidget {
  @override
  _SearchScreenState createState() => _SearchScreenState();
}

// _SearchScreenState
class _SearchScreenState extends State<SearchScreen> {
  final _searchController = TextEditingController();
  final isar = Isar.getInstance();
  // Typing debounce: each keystroke restarts the timer so the server is only
  // hit after a typing pause instead of once per character.
  Timer? _debounce;
  bool _searching = false;
  // Latest requested query: a slower request must never overwrite a newer one.
  String _latestQuery = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  List<Entry> searchResults = [];
  // List<Map<String, dynamic>> searchResults = [];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Container(
          width: double.infinity,
          height: 40,
          decoration: BoxDecoration(
            color: Theme.of(context).primaryColor,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            child: TextField(
              autofocus: true,
              controller: _searchController,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _debounce?.cancel();
                    setState(() {
                      searchResults = [];
                      _searching = false;
                    });
                    _searchController.clear();
                  },
                ),
                // only have suffix icon when the search bar is selected
                hintText:
                    (AppLocalizations.of(context)?.search ?? 'Search') + '...',
                border: InputBorder.none,
              ),
              onChanged: _onSearchChanged,
              onSubmitted: (value) async {
                await getSearchResults(value);
              },
            ),
          ),
        ),
      ),

      // body based on if searchResults is 0 or not
      // While the first search is in flight, show a spinner instead of "no
      // results" so an empty answer is not flashed on every keystroke.
      body: _searching && searchResults.isEmpty
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : searchResults.length == 0
              ? _searchController.text.toString().length == 0
                  ? Center(
                      child: Text(
                          AppLocalizations.of(context)?.searchBook ??
                              'Please search for a book',
                          style: const TextStyle(
                            fontSize: 20,
                          )),
                    )
                  : Center(
                      child: Text(
                          AppLocalizations.of(context)?.noResults ??
                              'No results found',
                          style: const TextStyle(
                            fontSize: 20,
                          )),
                    )
              : ListView(
                  children: [
                    for (var i = 0; i < searchResults.length; i++)
                      Card(
                        child: InkWell(
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: SizedBox(
                                  width:
                                      MediaQuery.of(context).size.width * 0.2,
                                  child: Container(
                                    width:
                                        MediaQuery.of(context).size.width * 0.2,
                                    height:
                                        MediaQuery.of(context).size.width * 0.3,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withOpacity(0.4),
                                          spreadRadius: 5,
                                          blurRadius: 7,
                                          // offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: RoundedImageWithShadow(
                                      imageUrl: searchResults[i].imagePath,
                                    ),
                                  ),
                                ),
                              ),
                              // have the name be at the top, not centered
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(
                                          top: 8.0, bottom: 4.0),
                                      child: AutoSizeText(
                                        searchResults[i].title,
                                        style: const TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        maxLines: 1,
                                      ),
                                    ),
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(bottom: 8.0),
                                      child: AutoSizeText.rich(
                                        maxLines: 6,
                                        // richtext to allow for bolding
                                        TextSpan(
                                          text: "\t\t\t" +
                                              fixRichText(
                                                  searchResults[i].description),
                                          style: const TextStyle(
                                            fontSize: 14,
                                            color: Colors.grey,
                                            fontStyle: FontStyle.italic,
                                            height: 1.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          onTap: () async {
                            await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => InfoScreen(
                                    entry: searchResults[i],
                                  ),
                                )).whenComplete(() async {
                              // update the search results
                              await getSearchResults(
                                  _searchController.text.toString());
                            });
                          },
                        ),
                      ),
                  ],
                ),
    );
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    if (value.isEmpty) {
      setState(() {
        searchResults = [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () {
      getSearchResults(value);
    });
  }

  Future<void> getSearchResults(String searchQuery) async {
    if (searchQuery.isEmpty) {
      setState(() {
        searchResults = [];
        _searching = false;
      });
      return;
    }
    _latestQuery = searchQuery;
    setState(() {
      _searching = true;
    });
    // Server-side search: the database is never scanned, so this stays fast
    // no matter how large the library is. Offline (or when the server call
    // fails), fall back to a bounded local title search.
    List<Entry> results = [];
    try {
      if (await _isOnline()) {
        results = await searchServerEntries(searchQuery);
      } else {
        results = await _offlineSearch(searchQuery);
      }
    } catch (_) {
      try {
        results = await _offlineSearch(searchQuery);
      } catch (_) {
        results = [];
      }
    }
    if (!mounted || _latestQuery != searchQuery) {
      return;
    }
    setState(() {
      searchResults = results;
      _searching = false;
    });
  }

  Future<bool> _isOnline() async {
    final status = await Connectivity().checkConnectivity();
    return !status.contains(ConnectivityResult.none);
  }

  // Bounded local fallback: title match on books and comics, capped so the
  // whole catalog is never materialized.
  Future<List<Entry>> _offlineSearch(String searchQuery) async {
    final isar = Isar.getInstance();
    final books = await isar!.entrys
        .filter()
        .typeEqualTo(EntryType.book)
        .titleContains(searchQuery, caseSensitive: false)
        .limit(50)
        .findAll();
    final comics = await isar.entrys
        .filter()
        .typeEqualTo(EntryType.comic)
        .titleContains(searchQuery, caseSensitive: false)
        .limit(50)
        .findAll();
    return mergeSearchResults(books, comics);
  }
}
