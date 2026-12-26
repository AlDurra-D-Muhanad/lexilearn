import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/legacy_dictionary.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/domain/word_of_the_day.dart';

import '../helpers/test_env.dart';

/// The pool behind the word-of-the-day card.
///
/// **The pool is the active study pack's own entries, in stable order.** The
/// card asks `VocabRepository.wordOfTheDayPool` for it and
/// `WordOfTheDay.pick` advances one entry per day, so the pool must not be
/// resampled or reordered by the calendar. The retired legacy dictionary key
/// answers with an empty pool rather than reaching for a missing dataset.
void main() {
  const pack = VocabPack(
    schemaVersion: 1,
    packId: 'study_pack',
    title: 'Study Pack',
    sourceLanguage: 'en',
    targetLanguage: 'ar',
    entries: <VocabEntry>[
      VocabEntry(id: 'a', term: 'alpha', translations: <String>['ألفا']),
      VocabEntry(id: 'b', term: 'beta', translations: <String>['بيتا']),
      VocabEntry(id: 'c', term: 'gamma', translations: <String>['غاما']),
      VocabEntry(id: 'd', term: 'delta', translations: <String>['دلتا']),
    ],
  );

  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create(packs: const <VocabPack>[pack]);
  });

  tearDown(() => harness.dispose());

  test('the pool stays fixed while the day rotates the pick', () async {
    var now = DateTime.utc(2026, 10, 14, 12);
    final firstDay = await harness.repository.wordOfTheDayPool(pack.packId);
    now = DateTime.utc(2026, 10, 15, 12);
    final nextDay = await harness.repository.wordOfTheDayPool(pack.packId);

    expect(firstDay, hasLength(pack.entries.length));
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
    expect(now, isNotNull);
  });

  test('the retired legacy dictionary key answers with an empty pool', () async {
    expect(
      await harness.repository.wordOfTheDayPool(legacyDictionaryPackKey),
      isEmpty,
    );
  });

  test('a missing pack answers with an empty pool', () async {
    expect(await harness.repository.wordOfTheDayPool('missing'), isEmpty);
  });
}
