import 'package:flutter/foundation.dart';

import '../../data/vocab_repository.dart';
import '../../domain/vocab_entry.dart';

/// The state behind the Home screen's search field.
///
/// Holds no widget and no timer: the field's debounce belongs to the screen,
/// because that is what decides how long a human is likely to take between
/// keystrokes. What lives here is the part that is worth testing on its own —
/// what the user has typed, what came back, whether a read is running, and
/// whether it failed.
class SearchController extends ChangeNotifier {
  SearchController({required this.repository});

  /// Public and final rather than a private field set from a named parameter:
  /// the interface later tasks were given names that parameter `repository`, and
  /// a private named parameter is not legal Dart, so the field has to carry the
  /// same name for `this.repository` to be an initialising formal.
  final VocabRepository repository;

  String _query = '';

  /// The pack the last search ran against.
  ///
  /// Remembered rather than passed every time: after the user switches packs the
  /// screen re-runs the query it already has, and `search` therefore takes
  /// `packKey` as optional and falls back to this.
  String _packKey = '';

  List<VocabEntry> _results = const <VocabEntry>[];
  bool _isSearching = false;
  Object? _error;

  /// Which search request is the current one.
  ///
  /// **A read is asynchronous, and the user keeps typing while it runs.** Two
  /// overlapping searches can finish out of order — the older, slower read
  /// landing after the newer one — and without a token it would overwrite the
  /// results for the query that is actually in the field. Every call to
  /// [search] and [clear] increments this; a read whose token is no longer
  /// current is discarded instead of publishing its results, error or
  /// "finished" state.
  int _generation = 0;

  /// `ChangeNotifier` has no public `isDisposed`, and its `notifyListeners`
  /// throws once disposed. The Home screen disposes this controller while a
  /// debounced read may still be in flight, so the flag is tracked here and
  /// every notification goes through [_notifyIfAlive].
  bool _disposed = false;

  /// What the user typed, verbatim — not normalised. The field echoes this back,
  /// so normalising it would rewrite the user's typing under their cursor.
  String get query => _query;

  List<VocabEntry> get results => _results;
  bool get isSearching => _isSearching;
  Object? get error => _error;

  /// Runs [rawQuery] against [packKey], or against the last pack used.
  ///
  /// Never throws: a missing pack or an unreadable database lands in [error]
  /// with an empty [results], because this is called straight from a timer in a
  /// widget and an escaping exception would take the screen down with it.
  Future<void> search(String rawQuery, {String? packKey}) async {
    _query = rawQuery;
    _packKey = packKey ?? _packKey;
    final generation = ++_generation;
    _isSearching = true;
    _error = null;
    _notifyIfAlive();

    List<VocabEntry> results = const <VocabEntry>[];
    Object? error;
    try {
      results = await repository.search(packKey: _packKey, query: _query);
    } on Object catch (caught) {
      error = caught;
    }

    // A newer search or a clear superseded this read while it was in flight.
    // Publishing now would paint the old query's answer over the new state.
    if (generation != _generation) return;
    _results = results;
    _error = error;
    _isSearching = false;
    _notifyIfAlive();
  }

  /// Empties the query and the results. Does not re-run the search: clearing the
  /// field is the screen's cue to go back to its own empty state, not to query
  /// the database for everything again.
  void clear() {
    // Invalidates any read still in flight, so it cannot repopulate a field the
    // user has just emptied.
    _generation++;
    _query = '';
    _results = const <VocabEntry>[];
    _error = null;
    _isSearching = false;
    _notifyIfAlive();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }
}
