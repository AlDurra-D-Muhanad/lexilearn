import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/database.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/domain/dictionary_pack.dart';
import 'package:lexilearn/domain/word_of_the_day.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'dictionary/dictionary_test_env.dart';

/// The dictionary pool behind the word-of-the-day card.
///
/// **The pool is fixed and the calendar rotates through it.** Salting the pool
/// by the day resampled it at every midnight, so the card jumped unpredictably,
/// repeated some words and skipped others. The repository asks the dictionary
/// for one stable sample and lets `WordOfTheDay.pick` advance one entry per day.
void main() {
  setUpAll(sqfliteFfiInit);

  test('the pool stays fixed while the day rotates the pick', () async {
    final fixture = await DictionaryFixture.open();
    addTearDown(fixture.close);
    final database = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
    addTearDown(database.close);

    var now = DateTime.utc(2026, 10, 14, 12);
    final repository = VocabRepository(
      database: database,
      clock: () => now,
    );
    repository.attachDictionary(fixture.engine);

    final firstDay = await repository.wordOfTheDayPool(dictionaryPackKey);
    now = DateTime.utc(2026, 10, 15, 12);
    final nextDay = await repository.wordOfTheDayPool(dictionaryPackKey);

    expect(firstDay, hasLength(dictionaryStudyPoolSize));
    expect(
      firstDay.map((entry) => entry.id).toList(),
      nextDay.map((entry) => entry.id).toList(),
      reason: 'the calendar must not resample the pool',
    );
    expect(
      WordOfTheDay.pick(firstDay, DateTime.utc(2026, 10, 14)).id,
      isNot(WordOfTheDay.pick(firstDay, DateTime.utc(2026, 10, 15)).id),
      reason: 'the daily pick still moves through the fixed pool',
    );
  });
}
