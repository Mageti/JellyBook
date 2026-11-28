// Progress reporting and cancellation for library syncs.
//
// The sync runs inside getServerCategories while the UI only observes this
// file: [syncProgress] carries the current progress (or the outcome of the
// last sync) and [cancelSync] aborts the running sync, if any.
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

// Progress of a library sync, shared between the sync code and the UI.
//
// Null means no sync has run yet in this session. [complete] is true once
// the sync finished (successfully or not); [failures] lists the libraries
// that could not be synced and [cancelled] tells whether the user aborted it.
class SyncProgress {
  const SyncProgress({
    required this.library,
    required this.done,
    this.total,
    this.complete = false,
    this.failures = const [],
    this.cancelled = false,
  });

  final String library;
  final int done;
  final int? total;
  final bool complete;
  final List<String> failures;
  final bool cancelled;
}

// The current (or last) sync progress. Null until the first sync runs.
final ValueNotifier<SyncProgress?> syncProgress =
    ValueNotifier<SyncProgress?>(null);

CancelToken? _activeSyncToken;

// Registers a new sync run and returns its cancellation token. The token
// stays valid until [endSync]; [cancelSync] aborts it from the UI.
CancelToken startSync() {
  _activeSyncToken = CancelToken();

  return _activeSyncToken!;
}

// Marks the end of a sync run so a later cancel cannot leak into it.
void endSync() {
  _activeSyncToken = null;
}

// Aborts the running sync, if any. Persisted page offsets are kept, so the
// next sync resumes where this one stopped.
void cancelSync() {
  _activeSyncToken?.cancel();
}
