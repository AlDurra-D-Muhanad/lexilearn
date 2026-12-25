import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/dictionary/dictionary_store.dart';
import 'package:sqflite/sqflite.dart';

import 'dictionary_test_env.dart';

/// The dictionary's large reads, and the two queries whose results have to be
/// internally consistent.
///
/// **SQLite has a placeholder limit**, 999 on older Android builds and 32,766
/// in the desktop library the tests link against. The dictionary holds 31,600
/// headwords, 81,451 senses and 37,063 examples, so any batch read that puts
/// every id into one `IN (...)` list eventually hits that limit. Every list is
/// chunked to at most 500 placeholders, and these tests exercise batches that
/// exceed the desktop limit.
void main() {
  late DictionaryFixture fixture;

  setUpAll(() async {
    fixture = await DictionaryFixture.open();
  });

  tearDownAll(() async {
    await fixture.close();
  });

  test('entriesByNormsWithSenses loads every headword and all examples in '
      'chunks, over the variable limit', () async {
    final rows = await fixture.store.query(
      'SELECT norm FROM entries ORDER BY id',
    );
    final norms = <String>[
      for (final row in rows) row['norm']! as String,
    ];
    expect(norms.length, 31600);

    // 81,451 senses have to be looked up and 37,063 examples fetched; a single
    // `IN` list for either is over SQLite's 32,766-variable limit.
    final entries = await fixture.store.entriesByNormsWithSenses(
      norms,
      withExamples: true,
    );

    expect(entries.length, 31600);
    expect(entries.first.norm, norms.first);
    expect(entries.last.norm, norms.last);
    final senses = entries.expand((entry) => entry.senses);
    expect(senses.length, 81451);
    final withExamples = senses.where((sense) => sense.examples.isNotEmpty);
    expect(withExamples, isNotEmpty);
  });

  test('entriesByIds reads more than one chunk of ids and keeps id order',
      () async {
    final rows = await fixture.store.query(
      'SELECT id FROM entries ORDER BY id LIMIT 1200',
    );
    final ids = <int>[
      for (final row in rows) row['id']! as int,
    ];
    expect(ids.length, 1200);

    final entries = await fixture.store.entriesByIds(ids);

    expect(entries.length, 1200);
    expect(entries.map((entry) => entry.id).toList(), ids);
    expect(entries.every((entry) => entry.senses.isNotEmpty), isTrue);
  });

  test('studyableEntries loads every admitted entry\'s senses in chunks',
      () async {
    final entries = await fixture.store.studyableEntries();
    expect(entries.length, greaterThan(999));
    expect(entries.every((entry) => entry.senses.isNotEmpty), isTrue);
  });

  test('an Arabic hit reports the Arabic and part of speech of one sense, '
      'not the minimum of each column', () async {
    // The normalised key `هارون` is carried by the headword `Aaron` through
    // three senses. The smallest id is `prop. n` with a diacritic-bearing
    // Arabic string; the column-wise minima are different values belonging to
    // different senses. The old query returned `n` with the unvocalised
    // Arabic - a pair that no sense in the dictionary has.
    const key = '\u0647\u0627\u0631\u0648\u0646';
    final firstSense = (await fixture.store.query(
      'SELECT s.pos AS pos, s.ar AS ar FROM senses s '
      'JOIN entries e ON e.id = s.entry_id '
      'WHERE e.norm = ? AND s.norm_ar = ? ORDER BY s.id LIMIT 1',
      <Object?>['aaron', key],
    ))
        .single;
    final columnMinima = (await fixture.store.query(
      'SELECT MIN(s.pos) AS pos, MIN(s.ar) AS ar FROM senses s '
      'JOIN entries e ON e.id = s.entry_id '
      'WHERE e.norm = ? AND s.norm_ar = ?',
      <Object?>['aaron', key],
    ))
        .single;
    expect(firstSense['pos'], isNot(columnMinima['pos']),
        reason: 'the fixture must distinguish one sense from column minima');
    expect(firstSense['ar'], isNot(columnMinima['ar']),
        reason: 'the fixture must distinguish one sense from column minima');

    final hits = await fixture.store.searchArabic(key, limit: 100);
    final aaron = hits.singleWhere((hit) => hit.entry.norm == 'aaron');

    expect(aaron.partOfSpeech, firstSense['pos']);
    expect(aaron.arabic, firstSense['ar']);
  });

  test('the word-of-the-day pool is built once and slices are cheap',
      () async {
    final counting = _CountingExecutor(fixture.database);
    final store = DictionaryStore(counting);

    final first = await store.wordOfTheDayEntries(limit: 40, salt: 1);
    final afterFirst = counting.rawQueryCalls;
    final second = await store.wordOfTheDayEntries(limit: 40, salt: 1);
    final afterSecond = counting.rawQueryCalls;

    expect(first.map((entry) => entry.norm).toList(),
        second.map((entry) => entry.norm).toList());
    // The first call reads the curated headwords and their senses. The second
    // call serves the slice from the cached ordering and only reads senses for
    // the 40 entries - one query, not the full predicate scan and sort again.
    expect(afterFirst, 2);
    expect(afterSecond - afterFirst, 1);
  });

  test('the word-of-the-day pool still changes with the salt', () async {
    final today = await fixture.store.wordOfTheDayEntries(limit: 40, salt: 1);
    final tomorrow = await fixture.store.wordOfTheDayEntries(limit: 40, salt: 2);
    expect(
      today.map((entry) => entry.norm).toList(),
      isNot(tomorrow.map((entry) => entry.norm).toList()),
    );
    final all = await fixture.store.wordOfTheDayEntries();
    expect(all.length, 18913);
  });
}

/// Counts the `rawQuery` calls a [DictionaryStore] makes.
///
/// `DictionaryStore` only ever calls `rawQuery`, so the rest of the executor
/// interface is deliberately unsupported.
class _CountingExecutor implements DatabaseExecutor {
  _CountingExecutor(this._inner);

  final DatabaseExecutor _inner;
  int rawQueryCalls = 0;

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) {
    rawQueryCalls++;
    return _inner.rawQuery(sql, arguments);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('DictionaryStore used $invocation');
}
