import 'dart:async';

import 'package:lexilearn/data/vocab_repository.dart';

import 'test_env.dart';

/// A repository whose favourite reads and writes wait for the test.
///
/// The word-detail routes read the saved state when they mount and write it
/// when the heart is tapped. A real SQLite answer is fast enough that the two
/// never overlap, so the races those routes guard against cannot be reproduced
/// without holding one of them open. This repository holds every `isFavorite`
/// read behind [readGate] (when one is set) and every `setFavorite` write
/// behind its own gate; [releaseWrite] lets a chosen write finish or fail.
///
/// Writes that are let through call the real repository, so a test can still
/// assert what reached the database.
class GatedFavoriteRepository extends VocabRepository {
  GatedFavoriteRepository(TestHarness harness)
      : super(database: harness.database);

  /// Every write the route has started, in the order it started.
  final List<({String packKey, String entryId, bool isFavorite})> writes =
      <({String packKey, String entryId, bool isFavorite})>[];

  final List<Completer<void>> _writeGates = <Completer<void>>[];
  final Set<int> _writeFailures = <int>{};
  int _activeWrites = 0;

  /// The largest number of writes that were in flight at the same time.
  int maxActiveWrites = 0;

  /// How many times `isFavorite` has been called.
  int readCalls = 0;

  /// When set, every `isFavorite` call answers from this gate instead of the
  /// database, so the test decides when (and what) the read answers.
  Completer<bool>? readGate;

  @override
  Future<bool> isFavorite({
    required String packKey,
    required String entryId,
  }) async {
    readCalls++;
    final gate = readGate;
    if (gate != null) return gate.future;
    return super.isFavorite(packKey: packKey, entryId: entryId);
  }

  @override
  Future<void> setFavorite({
    required String packKey,
    required String entryId,
    required bool isFavorite,
  }) async {
    final index = writes.length;
    writes.add((packKey: packKey, entryId: entryId, isFavorite: isFavorite));
    _activeWrites++;
    if (_activeWrites > maxActiveWrites) maxActiveWrites = _activeWrites;
    final gate = Completer<void>();
    _writeGates.add(gate);
    try {
      await gate.future;
      if (_writeFailures.contains(index)) {
        throw StateError('favorite write $index failed');
      }
      await super.setFavorite(
        packKey: packKey,
        entryId: entryId,
        isFavorite: isFavorite,
      );
    } finally {
      _activeWrites--;
    }
  }

  /// Lets write [index] reach the database, or fail if [fail] is true.
  void releaseWrite(int index, {bool fail = false}) {
    if (fail) _writeFailures.add(index);
    _writeGates[index].complete();
  }
}
