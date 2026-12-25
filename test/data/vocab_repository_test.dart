import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/backup_codec.dart';
import 'package:lexilearn/domain/backup_document.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/dictionary_pack.dart';
import 'package:lexilearn/domain/my_favourites_pack.dart';
import 'package:lexilearn/domain/pack_codec.dart';
import 'package:lexilearn/domain/quiz_session_result.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/domain/word_progress.dart';

import '../helpers/test_env.dart';

/// Everything the repository exposes, flattened to plain values that two
/// snapshots can be compared with `expect`.
///
/// The fields are projected explicitly rather than comparing the objects
/// directly, because `PackSummary` does not implement `operator ==` — two
/// identical summaries compare unequal by identity, which would make this
/// helper report a change on every single call.
///
/// Takes the harness rather than a `VocabRepository` so this file needs no
/// import of the type under test.
Future<List<Object?>> _snapshot(TestHarness harness) async {
  final seen = <Object?>[];
  for (final summary in await harness.repository.packs()) {
    seen.add(<Object?>[
      'pack',
      summary.packKey,
      summary.title,
      summary.sourceLanguage,
      summary.targetLanguage,
      summary.entryCount,
      summary.isBundled,
      summary.importedAt.toUtc().toIso8601String(),
    ]);
    for (final entry in await harness.repository.entries(summary.packKey)) {
      seen.add(<Object?>[
        'entry',
        entry.id,
        entry.term,
        entry.translations,
        entry.note,
        entry.phonetic,
        entry.partOfSpeech,
        entry.synonyms,
        entry.examples,
      ]);
    }
  }
  return seen;
}

/// The raw `word_progress` rows.
///
/// Read directly rather than through `stats`, because the rollback test below
/// drops the `quiz_sessions` table and `stats()` reads sessions on its way to
/// building `StatsSummary` — asking it afterwards would fail on the missing
/// table instead of reporting what the restore did. The plan's version of that
/// test did exactly this and failed with `no such table: quiz_sessions`.
///
/// Taking the harness rather than the repository keeps this file free of an
/// import of the type under test, like [_snapshot].
Future<List<Map<String, Object?>>> _progressRows(TestHarness harness) =>
    harness.database.query('word_progress');

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create(packs: <VocabPack>[
      VocabPack(
        schemaVersion: 1,
        packId: 'en_ar',
        title: 'English to Arabic',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entries: const <VocabEntry>[
          VocabEntry(id: 'fever-1', term: 'fever', translations: <String>['حمى']),
          VocabEntry(
              id: 'buried-1', term: 'Buried', translations: <String>['دفن', 'مدفون']),
          VocabEntry(id: 'checkup-1', term: 'checkup', translations: <String>['فحص']),
          VocabEntry(
              id: 'multi-1', term: 'multi   space', translations: <String>['مسافة']),
        ],
      ),
    ]);
  });

  tearDown(() => harness.dispose());

  test('returns every entry for an empty query', () async {
    final results = await harness.repository.search(packKey: 'en_ar', query: '   ');
    expect(results, hasLength(4));
  });

  test('matches an English term case-insensitively', () async {
    final results = await harness.repository.search(packKey: 'en_ar', query: 'BURI');
    expect(results.single.term, 'Buried');
  });

  test('matches a substring in the middle of a term', () async {
    final results = await harness.repository.search(packKey: 'en_ar', query: 'heck');
    expect(results.single.term, 'checkup');
  });

  test('matches an Arabic translation', () async {
    final results = await harness.repository.search(packKey: 'en_ar', query: 'مدفون');
    expect(results.single.term, 'Buried');
  });

  test('matches across a run of internal whitespace in the term', () async {
    // 'multi   space' is stored verbatim. Both a single-space query and a
    // differently-cased multi-space query must reach it, which only holds if
    // whitespace is collapsed on both sides before comparison.
    expect(
        await harness.repository.search(packKey: 'en_ar', query: 'multi space'),
        hasLength(1));
    expect(
        await harness.repository
            .search(packKey: 'en_ar', query: 'MULTI   SPACE'),
        hasLength(1));
  });

  test('returns nothing when no entry matches', () async {
    expect(await harness.repository.search(packKey: 'en_ar', query: 'zzzz'), isEmpty);
  });

  test('imports a pack and makes it searchable', () async {
    final json = PackCodec.encodePack(VocabPack(
      schemaVersion: 1,
      packId: 'imported',
      title: 'Imported',
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entries: const <VocabEntry>[
        VocabEntry(id: 'extra-1', term: 'lantern', translations: <String>['فانوس']),
      ],
    ));

    final pack = await harness.repository.importPack(json);
    expect(pack.packId, 'imported');
    expect((await harness.repository.packs()).map((p) => p.packKey),
        contains('imported'));
    expect(await harness.repository.search(packKey: 'imported', query: 'lant'),
        hasLength(1));
  });

  test('every rejected document leaves the database byte-for-byte unchanged',
      () async {
    // Every one of these parses as JSON and is rejected only by the *strict*
    // pack decode. That is the point: a document that dies inside jsonDecode
    // proves nothing about ordering, because no implementation could have
    // written anything before it failed. These fail after parsing, so an
    // implementation that writes a placeholder row before the strict decode
    // gets caught here.
    const rejected = <String, String>{
      'not JSON at all': '{ not json',
      'unsupported schemaVersion':
          '{"schemaVersion":99,"packId":"ghost","title":"t","entries":[{"id":"g1","term":"A","translations":["x"]}]}',
      'a backup document':
          '{"kind":"backup","schemaVersion":1,"packId":"ghost","title":"t","entries":[{"id":"g1","term":"A","translations":["x"]}]}',
      'a missing entries list': '{"schemaVersion":1,"packId":"ghost","title":"t"}',
      'two entries sharing an id':
          '{"schemaVersion":1,"packId":"ghost","title":"t","entries":['
              '{"id":"dup","term":"A","translations":["x"]},'
              '{"id":"dup","term":"B","translations":["y"]}]}',
      'an empty term':
          '{"schemaVersion":1,"packId":"ghost","title":"t","entries":['
              '{"id":"g1","term":"  ","translations":["x"]}]}',
      'a non-string translation':
          '{"schemaVersion":1,"packId":"ghost","title":"t","entries":['
              '{"id":"g1","term":"A","translations":[7]}]}',
    };

    // The fixture pack has four entries, so the entries half of the snapshot is
    // non-empty and a clobbered entry row would actually be visible.
    expect(await harness.repository.entries('en_ar'), hasLength(4));

    for (final document in rejected.entries) {
      final before = await _snapshot(harness);

      await expectLater(
        harness.repository.importPack(document.value),
        throwsA(isA<PackDecodeException>()),
        reason: '"${document.key}" must be rejected',
      );

      expect(await _snapshot(harness), before,
          reason: 'a failed import of "${document.key}" changed the database');
    }
  });

  test('built-in pack ids cannot be claimed by an imported pack file',
      () async {
    // The dictionary and starter set are installed by the app itself. A pack
    // file claiming either key would stand in front of the real pack, replace
    // its row, or make the pack list show a fake bundled dataset.
    for (final reserved in <String>[
      'dictionary_en_ar',
      'english_ar_v1',
      'my_dictionary',
      'my_favourites',
    ]) {
      final json = PackCodec.encodePack(VocabPack(
        schemaVersion: 1,
        packId: reserved,
        title: 'Impostor',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entries: const <VocabEntry>[
          VocabEntry(id: 'x-1', term: 'x', translations: <String>['س']),
        ],
      ));
      await expectLater(
        harness.repository.importPack(json),
        throwsA(isA<PackDecodeException>().having(
            (e) => e.message, 'message', contains(reserved))),
        reason: '"$reserved" is reserved against pack files',
      );
    }
    expect((await harness.repository.packs()).map((p) => p.packKey),
        <String>['en_ar']);
  });

  test('a backup claiming the dictionary pack id is refused untouched',
      () async {
    final before = await _snapshot(harness);
    final json = BackupCodec.encode(BackupDocument(
      exportedAt: DateTime.utc(2026, 10, 14),
      packs: const <VocabPack>[
        VocabPack(
          schemaVersion: 1,
          packId: 'dictionary_en_ar',
          title: 'Not the dictionary',
          sourceLanguage: 'en',
          targetLanguage: 'ar',
          entries: <VocabEntry>[
            VocabEntry(id: 'x-1', term: 'x', translations: <String>['س']),
          ],
        ),
      ],
      progress: const <WordProgress>[],
      favorites: const <BackupFavorite>[],
      sessions: const <QuizSessionResult>[],
    ));

    await expectLater(
      harness.repository.importBackupJson(json),
      throwsA(isA<PackDecodeException>().having(
          (e) => e.message, 'message', contains('dictionary_en_ar'))),
    );
    expect(await _snapshot(harness), before);
  });

  test('a backup with a malformed progress row is refused untouched',
      () async {
    // Decode validates progress pack keys before the transaction opens, so a
    // file naming a pack it does not carry never reaches the database. The
    // backup's own pack would otherwise replace the fixture's `en_ar` row.
    await harness.repository.recordAnswer(
        packKey: 'en_ar', entryId: 'fever-1', wasCorrect: true);
    final before = await _snapshot(harness);
    final progressBefore = await _progressRows(harness);
    expect(progressBefore, hasLength(1));

    final json = '{"kind":"backup","schemaVersion":'
        '${BackupDocument.currentSchemaVersion},'
        '"exportedAt":"2026-10-14T12:00:00.000Z",'
        '"packs":[{"schemaVersion":1,"packId":"en_ar",'
        '"title":"English to Arabic","sourceLanguage":"en",'
        '"targetLanguage":"ar","entries":[{"id":"fever-1","term":"fever",'
        '"translations":["\u062d\u0645\u0649"]}]}],'
        '"progress":[{"entryId":"fever-1","packKey":"ghost"}],'
        '"sessions":[],"favorites":[]}';

    await expectLater(
      harness.repository.importBackupJson(json),
      throwsA(isA<PackDecodeException>().having(
          (e) => e.message, 'message', contains('ghost'))),
    );
    expect(await _snapshot(harness), before,
        reason: 'the rejected backup did not replace any pack');
    expect(await _progressRows(harness), progressBefore,
        reason: 'the rejected backup did not replace progress');
  });

  test('restore remembers which packs shipped with the app', () async {
    final pinned = DateTime.utc(2031, 3, 4, 5, 6, 7);
    final source = await TestHarness.create(now: pinned);
    addTearDown(source.dispose);
    await source.repository.seedBundledPack(PackCodec.encodePack(
      const VocabPack(
        schemaVersion: 1,
        packId: 'english_ar_v1',
        title: 'English to Arabic',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entries: <VocabEntry>[
          VocabEntry(id: 'x-1', term: 'fever', translations: <String>['حمى']),
        ],
      ),
    ));
    await source.repository.importPack(PackCodec.encodePack(
      const VocabPack(
        schemaVersion: 1,
        packId: 'imported',
        title: 'Imported',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entries: <VocabEntry>[
          VocabEntry(id: 'y-1', term: 'lantern', translations: <String>['فانوس']),
        ],
      ),
    ));
    await source.repository.addCustomWord(
        term: 'serendipity', meaning: 'حظ');
    final json = await source.repository.exportBackupJson();

    final target = await TestHarness.create(now: pinned);
    addTearDown(target.dispose);
    await target.repository.importBackupJson(json);

    final summaries = {
      for (final summary in await target.repository.packs())
        summary.packKey: summary,
    };
    expect(summaries['english_ar_v1']!.isBundled, isTrue,
        reason: 'the starter set still ships with the app after a restore');
    expect(summaries['imported']!.isBundled, isFalse);
    expect(summaries['my_dictionary']!.isBundled, isFalse,
        reason: 'the user\'s own words are never marked bundled');
  });

  test('exportPackJson round-trips through importPack', () async {
    final json = await harness.repository.exportPackJson('en_ar');
    await harness.repository.importPack(json);
    expect(await harness.repository.entries('en_ar'), hasLength(4));
  });

  test('exportPackJson throws a readable error for an unknown pack', () async {
    await expectLater(harness.repository.exportPackJson('nope'),
        throwsA(isA<PackDecodeException>()));
  });

  test('deletePack removes the pack and its entries', () async {
    await harness.repository.deletePack('en_ar');
    expect(await harness.repository.packs(), isEmpty);
    expect(await harness.repository.entries('en_ar'), isEmpty);
  });

  // --- Beyond the brief: interface surface the brief's tests do not reach. ---

  test('a bidi control character on either side does not block a match', () async {
    // The source dataset really does contain bidi marks, and the plan's global
    // rule strips them on ingest. Either way a user pasting text out of a
    // rich-text editor must still find the word.
    final json = PackCodec.encodePack(VocabPack(
      schemaVersion: 1,
      packId: 'bidi',
      title: 'Bidi',
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entries: const <VocabEntry>[
        VocabEntry(id: 'bidi-1', term: 'serenity', translations: <String>['الهدوء\u200f']),
      ],
    ));
    await harness.repository.importPack(json);

    expect(await harness.repository.search(packKey: 'bidi', query: 'الهدوء'),
        hasLength(1));
    expect(
        await harness.repository.search(packKey: 'bidi', query: 'الهدوء\u200e'),
        hasLength(1));
  });

  test('invisible marks never block a match on either side', () async {
    // U+061C ARABIC LETTER MARK is the one most likely to appear in Arabic text
    // pasted out of a rich-text editor; the zero-width family rides with it.
    // Each mark is embedded in its own entry, so every entry normalises to the
    // same clean text and a clean query must reach all of them.
    const marks = <String>['\u061c', '\u200b', '\u200c', '\u200d', '\ufeff'];
    final json = PackCodec.encodePack(VocabPack(
      schemaVersion: 1,
      packId: 'marks',
      title: 'Marks',
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entries: <VocabEntry>[
        for (var i = 0; i < marks.length; i++)
          VocabEntry(
            id: 'mark-$i',
            term: 'mark${marks[i]}ed',
            translations: <String>['تع${marks[i]}ريب'],
          ),
      ],
    ));
    await harness.repository.importPack(json);

    for (final mark in marks) {
      final label = 'U+${mark.codeUnitAt(0).toRadixString(16).toUpperCase()}';
      expect(await harness.repository.search(packKey: 'marks', query: 'marked'),
          hasLength(marks.length), reason: '$label inside the term');
      expect(await harness.repository.search(packKey: 'marks', query: 'تعريب'),
          hasLength(marks.length), reason: '$label inside the translation');
    }
  });

  test('importPack stamps importedAt from the injected clock, not the wall',
      () async {
    // Task 7 records progress against the same clock. If importPack ever falls
    // back to DateTime.now(), that pinning breaks silently.
    final pinned = DateTime.utc(2031, 3, 4, 5, 6, 7);
    final fresh = await TestHarness.create(now: pinned);
    addTearDown(fresh.dispose);

    await fresh.repository.importPack(PackCodec.encodePack(VocabPack(
      schemaVersion: 1,
      packId: 'timed',
      title: 'Timed',
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entries: const <VocabEntry>[
        VocabEntry(id: 'timed-1', term: 'a', translations: <String>['b']),
      ],
    )));

    expect((await fresh.repository.packs()).single.importedAt, pinned);
  });

  test('three harnesses live at the same time do not share a database',
      () async {
    // Guards the harness itself: the harnesses open `:memory:` with
    // `singleInstance: false`. Left at the default, sqflite keys its
    // open-database helper by path and would hand every harness in this isolate
    // the *same* database — each one created successfully and silently wrong.
    final second = await TestHarness.create();
    addTearDown(second.dispose);
    final third = await TestHarness.create();
    addTearDown(third.dispose);

    for (final empty in <TestHarness>[second, third]) {
      expect(await empty.repository.packs(), isEmpty);
      expect(await empty.repository.entries('en_ar'), isEmpty);
    }

    final json = PackCodec.encodePack(VocabPack(
      schemaVersion: 1,
      packId: 'only_in_second',
      title: 'Only In Second',
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entries: const <VocabEntry>[
        VocabEntry(id: 'only-1', term: 'lantern', translations: <String>['فانوس']),
      ],
    ));
    await second.repository.importPack(json);

    expect((await second.repository.packs()).map((p) => p.packKey),
        <String>['only_in_second']);
    expect((await third.repository.packs()), isEmpty);
    expect((await harness.repository.packs()).map((p) => p.packKey),
        <String>['en_ar']);
  });

  test('seedBundledPack installs the bundled pack once and marks it bundled',
      () async {
    // Pinned far from the wall clock: the default harness clock sits close to
    // real time, which is exactly why a seeding path that ignored it went
    // unnoticed.
    final pinned = DateTime.utc(2031, 3, 4, 5, 6, 7);
    final fresh = await TestHarness.create(now: pinned);
    addTearDown(fresh.dispose);
    final json = PackCodec.encodePack(VocabPack(
      schemaVersion: 1,
      packId: 'english_ar_v1',
      title: 'English to Arabic',
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entries: const <VocabEntry>[
        VocabEntry(id: 'x-1', term: 'fever', translations: <String>['حمى']),
        VocabEntry(id: 'x-2', term: 'checkup', translations: <String>['فحص']),
      ],
    ));

    expect(await fresh.repository.seedBundledPack(json), isTrue);
    expect(await fresh.repository.seedBundledPack(json), isFalse);

    final summary = (await fresh.repository.packs()).single;
    expect(summary.packKey, 'english_ar_v1');
    expect(summary.isBundled, isTrue);
    expect(summary.entryCount, 2);
    expect(summary.importedAt, pinned);
  });

  test('seedBundledPack rejects a corrupt asset without writing anything',
      () async {
    final before = await _snapshot(harness);
    await expectLater(
        harness.repository.seedBundledPack('{"schemaVersion":99,"packId":"g",'
            '"title":"t","entries":[{"id":"g1","term":"A","translations":["x"]}]}'),
        throwsA(isA<PackDecodeException>()));
    expect(await _snapshot(harness), before);
  });

  // --- backup: export, restore, and the transaction that has to be real -------

  /// A second pack, so "every pack" is a claim the tests can actually make.
  ///
  /// It holds the **same entry ids** as `en_ar`, which is the only thing that
  /// can tell two packs' progress rows apart once they are in the same file.
  const VocabPack secondPack = VocabPack(
    schemaVersion: 1,
    packId: 'en_tr',
    title: 'English to Turkish',
    sourceLanguage: 'en',
    targetLanguage: 'tr',
    entries: <VocabEntry>[
      VocabEntry(id: 'fever-1', term: 'fever', translations: <String>['ateş']),
      VocabEntry(
        id: 'buried-1',
        term: 'Buried',
        translations: <String>['gömülü'],
        note: 'a note the brief never writes',
        phonetic: '/ˈbʌrid/',
        partOfSpeech: 'adjective',
        synonyms: <String>['interred'],
        examples: <String>['a buried city'],
      ),
    ],
  );

  Future<TestHarness> twoPackHarness() async {
    final two = await TestHarness.create(packs: const <VocabPack>[
      VocabPack(
        schemaVersion: 1,
        packId: 'en_ar',
        title: 'English to Arabic',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entries: <VocabEntry>[
          VocabEntry(id: 'fever-1', term: 'fever', translations: <String>['حمى']),
        ],
      ),
      secondPack,
    ]);
    addTearDown(two.dispose);
    return two;
  }

  test('a backup round-trips every pack and its progress', () async {
    await harness.repository.recordAnswer(
        packKey: 'en_ar', entryId: 'fever-1', wasCorrect: true);
    final json = await harness.repository.exportBackupJson();

    final fresh = await TestHarness.create();
    addTearDown(fresh.dispose);
    final restored = await fresh.repository.importBackupJson(json);

    expect(restored, 1);
    expect((await fresh.repository.packs()).map((p) => p.packKey), <String>['en_ar']);
    final stats = await fresh.repository.stats('en_ar');
    expect(stats.totalAttempts, 1);
    expect(stats.totalCorrect, 1);
  });

  test("a backup carries the user's favourites, and restores them", () async {
    // **This test exists because a restore used to destroy them.**
    //
    // `importBackupJson` deletes every `packs` row inside its transaction, and
    // `favorites.pack_key` carries `ON DELETE CASCADE` — so every favourite was
    // destroyed by any restore, silently, and none came back because
    // `BackupDocument` carried only packs, progress and sessions. A user who
    // restored a backup to move to a new phone lost the one list they had
    // curated by hand, with no warning and no error.
    //
    // `BackupDocument`'s own doc comment is the standard this is held to:
    // restoring it *"puts a new phone back exactly where the old one was"*.
    //
    // Two packs, each saving a different word, because `favorites` is keyed
    // `(packKey, entryId)` and a backup that lost the key's half would restore
    // every saved word under the wrong pack — which a single-pack fixture cannot
    // see. (`en_tr` holds `fever-1` too, so `en_tr`'s *unsaved* `fever-1` is the
    // control: a real entry of the real pack that the file never mentions.)
    final two = await twoPackHarness();
    await two.repository.setFavorite(
        packKey: 'en_ar', entryId: 'fever-1', isFavorite: true);
    await two.repository.setFavorite(
        packKey: 'en_tr', entryId: 'buried-1', isFavorite: true);
    final json = await two.repository.exportBackupJson();

    final fresh = await TestHarness.create();
    addTearDown(fresh.dispose);
    await fresh.repository.importBackupJson(json);

    expect((await fresh.repository.favorites('en_ar')).map((e) => e.id),
        <String>['fever-1']);
    expect((await fresh.repository.favorites('en_tr')).map((e) => e.id),
        <String>['buried-1'],
        reason: 'the same word id is saved in one pack and not the other');
    expect(await fresh.repository.isFavorite(
        packKey: 'en_tr', entryId: 'fever-1'), isFalse,
        reason: 'a real entry of the real pack that the file never mentions');
  });

  test('restoring onto a device that already had favourites replaces them',
      () async {
    // The restore is a replace, not a merge — for every table it touches. A
    // favourite that was saved on the target device and is not in the file must
    // therefore be gone afterwards, exactly like a progress row is.
    final two = await twoPackHarness();
    await two.repository.setFavorite(
        packKey: 'en_tr', entryId: 'buried-1', isFavorite: true);
    final json = await two.repository.exportBackupJson();

    // A third device whose only saved word is one the file never mentions.
    final target = await TestHarness.create(
        packs: const <VocabPack>[secondPack]);
    addTearDown(target.dispose);
    await target.repository.setFavorite(
        packKey: 'en_tr', entryId: 'fever-1', isFavorite: true);
    expect(await target.repository.isFavorite(
        packKey: 'en_tr', entryId: 'buried-1'), isFalse);

    await target.repository.importBackupJson(json);

    expect(await target.repository.isFavorite(
        packKey: 'en_tr', entryId: 'buried-1'), isTrue);
    expect(await target.repository.isFavorite(
        packKey: 'en_tr', entryId: 'fever-1'), isFalse,
        reason: 'a restore replaces; it does not merge onto whatever was there');
  });

  test('a backup with no favourites restores a device that had them to none',
      () async {
    // The other direction, and the one that used to be *silent* rather than
    // wrong: a device with favourites, restored from a file that carries none,
    // ends with none. Stated out loud here so the behaviour is a decision on the
    // record instead of a surprise.
    //
    // A harness **with a pack**, because `setFavorite` on a pack that was never
    // installed is rejected by the foreign key — measured, and the first draft of
    // this test tripped it.
    final target = await twoPackHarness();
    await target.repository.setFavorite(
        packKey: 'en_ar', entryId: 'fever-1', isFavorite: true);
    expect(await target.repository.isFavorite(
        packKey: 'en_ar', entryId: 'fever-1'), isTrue);

    final json = '{"kind":"backup","schemaVersion":'
        '${BackupDocument.currentSchemaVersion},'
        '"exportedAt":"2026-10-14T12:00:00.000Z","packs":[],'
        '"progress":[],"sessions":[],"favorites":[]}';
    await target.repository.importBackupJson(json);

    expect(await target.repository.favorites('en_ar'), isEmpty);
  });

  test('a saved word whose entry the pack no longer has is KEPT, and shown as '
      'none', () async {
    // **This is a ruling, written down because the silent option was not on the
    // table.** `favorites` carries no foreign key onto `entries` — deliberately,
    // for the same reason `word_progress` does not: re-importing a pack replaces
    // its entry rows, and a key here would make re-importing a pack delete the
    // words the user saved from it. So a favourite can name an entry that is not
    // there, by hand-editing or by a pack whose entries changed between export
    // and restore.
    //
    // **The row is kept and it is NOT counted as a favourite.**
    //
    // Discarding it on import was the option considered first and rejected: a
    // pack whose entries were trimmed between two restores would silently lose a
    // curated list, and re-importing the fuller pack would not bring it back.
    // Refusing the whole import was rejected too — one stale row should not block
    // restoring an otherwise perfect backup. And "render them as orphaned in the
    // UI" needs a row shape with no word behind it, which the artwork does not
    // draw and which would be inventing content.
    //
    // What is left is the honest version of the truth: **the row survives, and
    // the app does not pretend it is a favourite.** Read at the RAW table, not
    // through the accessor — this test exists to prove the row is present, which
    // the accessor by definition cannot show.
    final target = await twoPackHarness();
    final backup = '{"kind":"backup","schemaVersion":'
        '${BackupDocument.currentSchemaVersion},'
        '"exportedAt":"2026-10-14T12:00:00.000Z",'
        '"packs":[{"schemaVersion":1,"packId":"en_ar","title":"English to Arabic",'
        '"sourceLanguage":"en","targetLanguage":"ar",'
        '"entries":[{"id":"fever-1","term":"fever","translations":["حمى"]}]}],'
        '"progress":[],"sessions":[],'
        '"favorites":[{"packKey":"en_ar","entryId":"fever-1"},'
        '{"packKey":"en_ar","entryId":"ghost-1"}]}';

    await target.repository.importBackupJson(backup);

    // The raw row is there, and was not silently dropped on the way in.
    final rows = await target.database.query('favorites',
        where: 'pack_key = ?', whereArgs: <Object?>['en_ar']);
    expect(rows.map((row) => row['entry_id']).toList()..sort(),
        <String>['fever-1', 'ghost-1']);

    // And the accessor shows only what has a word behind it.
    expect((await target.repository.favorites('en_ar')).map((e) => e.id),
        <String>['fever-1']);
    // While `isFavorite` — which is a question about the row, not about a
    // word — still answers truthfully. That difference is the whole ruling.
    expect(await target.repository.isFavorite(
        packKey: 'en_ar', entryId: 'ghost-1'), isTrue);
  });

  test('a saved word naming a pack the file does not carry is refused as a '
      'sentence', () async {
    // The other half of the ruling above, and deliberately the opposite of it: an
    // unknown **pack** is a corrupt file, because `favorites.pack_key` really is a
    // foreign key and the restore could not honour it. An unknown **entry** is a
    // legitimate row with nothing to show. So: pack refused, entry kept.
    //
    // Measured before this was converted: the restore threw
    // `SqfliteFfiException(sqlite_error: 787)` — SQLite's constraint, not a
    // message. The transaction rolled back and the device was unchanged, so it
    // was never data loss, but `BackupCodec` promises a sentence for every
    // failure and this was the one it missed.
    final target = await twoPackHarness();
    final before = await _snapshot(target);
    final backup = '{"kind":"backup","schemaVersion":'
        '${BackupDocument.currentSchemaVersion},'
        '"exportedAt":"2026-10-14T12:00:00.000Z",'
        '"packs":[{"schemaVersion":1,"packId":"en_ar","title":"English to Arabic",'
        '"sourceLanguage":"en","targetLanguage":"ar",'
        '"entries":[{"id":"fever-1","term":"fever","translations":["حمى"]}]}],'
        '"progress":[],"sessions":[],'
        '"favorites":[{"packKey":"not-a-pack","entryId":"fever-1"}]}';

    await expectLater(
      target.repository.importBackupJson(backup),
      throwsA(isA<PackDecodeException>()
          .having((e) => e.message, 'message', contains('not-a-pack'))
          .having((e) => e.message, 'message', contains('favorites'))),
    );
    expect(await _snapshot(target), before,
        reason: 'a rejected file never reaches the database at all');
  });

  test('a v1 backup file is refused by name, and nothing on the device moves',
      () async {
    // The version bump that carried favourites in lives **inside the backup
    // document**. (`databaseSchemaVersion` later moved to 2 too, for the unrelated
    // `settings` table, so the two counters now coincide — see
    // `test/domain/backup_codec_test.dart`.) A file written by an older build
    // therefore has to be refused, and refused in words a user can act on, rather
    // than half-read.
    //
    // **The snapshot is taken AFTER the word is saved, and that is the point.**
    // Saving a word adds the derived "My Favourites" pack to the pack list —
    // it is computed from the favourites — so a snapshot taken before the save
    // would differ afterwards for a reason that has nothing to do with the
    // restore. The claim under test is "a refused file changes nothing", and
    // that is measured over the window around the refusal alone.
    //
    // **And the snapshot now covers the derived pack**, because `_snapshot`
    // walks `packs()` and then each pack's entries. The derived pack is in
    // that list, so a restore that disturbed it would be visible here — which
    // it was not before this pack existed.
    await harness.repository.setFavorite(
        packKey: 'en_ar', entryId: 'fever-1', isFavorite: true);
    final before = await _snapshot(harness);
    expect(before, isNotEmpty);
    final json = '{"kind":"backup","schemaVersion":1,'
        '"exportedAt":"2026-10-14T12:00:00.000Z","packs":[],'
        '"progress":[],"sessions":[]}';

    await expectLater(
      harness.repository.importBackupJson(json),
      throwsA(isA<PackDecodeException>()
          .having((e) => e.message, 'message', contains('version'))),
    );
    expect(await _snapshot(harness), before,
        reason: 'a rejected file must not reach the database at all');
    expect(await harness.repository.isFavorite(
        packKey: 'en_ar', entryId: 'fever-1'), isTrue,
        reason: 'including the favourites the rejected file could not describe');
  });

  test('a backup carries every pack, not only the one the shell is showing',
      () async {
    // `word_progress` is keyed on `(pack_key, entry_id)` and the repository has
    // no notion of an "active" pack, so a backup that gathered one pack's rows
    // and stopped would restore a second phone with one pack and no way to tell.
    final two = await twoPackHarness();
    await two.repository.recordAnswer(
        packKey: 'en_tr', entryId: 'fever-1', wasCorrect: true);

    final json = await two.repository.exportBackupJson();
    final fresh = await TestHarness.create();
    addTearDown(fresh.dispose);
    expect(await fresh.repository.importBackupJson(json), 2);

    expect((await fresh.repository.packs()).map((p) => p.packKey),
        containsAll(<String>['en_ar', 'en_tr']));
    // The entry ids are identical across the two packs, so only the `pack_key`
    // filter can attribute this row.
    expect((await fresh.repository.stats('en_tr')).totalAttempts, 1);
    expect((await fresh.repository.stats('en_ar')).totalAttempts, 0);
  });

  test('a restored entry keeps the fields a hand-written backup can carry',
      () async {
    // `en_tr` is built with a note, a phonetic, a part of speech, a synonym and
    // an example — none of which the bundled dataset populates. They survive the
    // SQLite columns only if the codec wrote them, the DAO stored them and the
    // restore put them back.
    final two = await twoPackHarness();
    final json = await two.repository.exportBackupJson();
    final fresh = await TestHarness.create();
    addTearDown(fresh.dispose);
    await fresh.repository.importBackupJson(json);

    final entries = await fresh.repository.entries('en_tr');
    final buried = entries.firstWhere((entry) => entry.id == 'buried-1');
    expect(buried.term, 'Buried');
    expect(buried.translations, <String>['gömülü']);
    expect(buried.note, 'a note the brief never writes');
    expect(buried.phonetic, '/ˈbʌrid/');
    expect(buried.partOfSpeech, 'adjective');
    expect(buried.synonyms, <String>['interred']);
    expect(buried.examples, <String>['a buried city']);
  });

  test('a backup round-trips the session history', () async {
    await harness.repository.recordAnswer(
        packKey: 'en_ar', entryId: 'fever-1', wasCorrect: true);
    await harness.repository.finishSession(
      packKey: 'en_ar',
      startedAt: DateTime.utc(2026, 10, 14, 9),
      totalQuestions: 4,
      correctCount: 3,
    );

    final json = await harness.repository.exportBackupJson();
    final fresh = await TestHarness.create();
    addTearDown(fresh.dispose);
    await fresh.repository.importBackupJson(json);

    final sessions = (await fresh.repository.stats('en_ar')).recentSessions;
    expect(sessions, hasLength(1));
    expect(sessions.single.totalQuestions, 4);
    expect(sessions.single.correctCount, 3);
    expect(sessions.single.startedAt.toUtc(), DateTime.utc(2026, 10, 14, 9));
  });

  test('importing a backup replaces progress rather than doubling it',
      () async {
    await harness.repository.recordAnswer(
        packKey: 'en_ar', entryId: 'fever-1', wasCorrect: true);
    final json = await harness.repository.exportBackupJson();

    await harness.repository.importBackupJson(json);
    expect((await harness.repository.stats('en_ar')).totalAttempts, 1);

    // And again, because `replace` writes an absolute value while `record`
    // increments: restoring twice must be idempotent, or a user who restores
    // onto a phone that already has the data watches their accuracy halve.
    await harness.repository.importBackupJson(json);
    expect((await harness.repository.stats('en_ar')).totalAttempts, 1);
  });

  test('restore removes the packs that were on the device but not in the file',
      () async {
    final two = await twoPackHarness();
    final json = await two.repository.exportPackJson('en_ar');
    // A file carrying only `en_ar`: `en_tr` is on the device and not in the
    // backup, so restoring must not silently keep it alongside a document that
    // does not mention it.
    final backup = '{"kind":"backup","schemaVersion":'
        '${BackupDocument.currentSchemaVersion},'
        '"exportedAt":"2026-10-14T12:00:00.000Z","packs":[$json],'
        '"progress":[],"sessions":[],"favorites":[]}';

    expect(await two.repository.importBackupJson(backup), 1);
    expect((await two.repository.packs()).map((p) => p.packKey), <String>['en_ar']);
  });

  test('a malformed backup is rejected and changes nothing', () async {
    final before = await _snapshot(harness);
    await expectLater(
        harness.repository.importBackupJson('nope'), throwsA(isA<PackDecodeException>()));
    expect(await _snapshot(harness), before);
  });

  test('a plain pack document is refused by the restore path too', () async {
    // The mirror image of `importPack refuses a backup document`: both files are
    // `.json` and a user may hand either one to either action, so each has to
    // refuse the other's shape with a sentence that names the alternative.
    final before = await _snapshot(harness);
    await expectLater(
      harness.repository.importBackupJson(await harness.repository.exportPackJson('en_ar')),
      throwsA(isA<PackDecodeException>().having(
        (e) => e.message,
        'message',
        contains('vocabulary pack'),
      )),
    );
    expect(await _snapshot(harness), before);
  });

  test('importPack refuses a backup document', () async {
    final json = await harness.repository.exportBackupJson();
    await expectLater(
        harness.repository.importPack(json), throwsA(isA<PackDecodeException>()));
  });

  test('a failure mid-restore rolls back rather than half-applying', () async {
    // Proves the transaction is real: drop the table the SECOND delete in the
    // loop targets, so the failure happens *after* `_progress.reset` has already
    // run inside the transaction. If `_progress.reset` had not been on the same
    // transaction it would not have committed early either — it would have
    // **waited**, on the lock `transaction()` holds (`database_mixin.dart:496`,
    // waited on at `:549-592`), so the restore would have hung and failed the
    // guard-timeout test instead of rolling back. The half-applied device this
    // test rules out is the other ordering: `deletePack` alone, committing its
    // deletes with no transaction around them. See
    // `docs/engineering-standards.md` §3.
    await harness.repository.recordAnswer(
        packKey: 'en_ar', entryId: 'fever-1', wasCorrect: true);
    final packsBefore = await _snapshot(harness);
    final progressBefore = await _progressRows(harness);
    expect(progressBefore, hasLength(1));

    final json = await harness.repository.exportBackupJson();
    await harness.database.execute('DROP TABLE quiz_sessions');

    await expectLater(
        harness.repository.importBackupJson(json), throwsA(anything));

    expect(await _progressRows(harness), progressBefore,
        reason: 'the progress rows the restore had already deleted were restored');
    expect(await _snapshot(harness), packsBefore,
        reason: 'the pack the restore had already deleted is back');
  });

  test('a backup of a device with no packs at all restores to no packs',
      () async {
    final empty = await TestHarness.create();
    addTearDown(empty.dispose);

    final json = await empty.repository.exportBackupJson();
    expect(await empty.repository.importBackupJson(json), 0);
    expect(await empty.repository.packs(), isEmpty);
  });

  test('exportBackupJson stamps the injected clock, not the wall', () async {
    // Same pinning as `importPack stamps importedAt from the injected clock`.
    // Without it a golden or a diff of two exports would be unreproducible.
    final pinned = DateTime.utc(2031, 3, 4, 5, 6, 7);
    final fresh = await TestHarness.create(now: pinned);
    addTearDown(fresh.dispose);

    final document = BackupCodec.decode(await fresh.repository.exportBackupJson());
    expect(document.exportedAt, pinned);
  });

  test('restore completes inside five seconds — the executor: txn guard',
      () async {
    // **This is the guard for `docs/engineering-standards.md` §3, and it exists
    // because the failure it catches is a hang, not an error.**
    //
    // Reread `importBackupJson`, not this comment
    // (`docs/engineering-standards.md` §1). `importBackupJson` makes twelve DAO
    // calls inside one `transaction()`, and the fixture below reaches every one
    // of them. A call made **without** that transaction's handle does not fail
    // and does not return: it waits. Read out of `sqflite_common-2.5.14`:
    //
    // * `database_mixin.dart:894-902` — `transaction()` wraps its whole body in
    //   `txnWriteSynchronized`, which takes `_rawLock`, a **Dart-side
    //   non-reentrant `Lock` declared at `:496`**.
    // * `database_mixin.dart:549-592` — `txnSynchronized` runs immediately when
    //   `txn != null`; otherwise it queues on `_rawLock.synchronized(…)`. The
    //   comment above it reads *"synchronized call to the database / not
    //   re-entrant"*.
    // * after `utils.lockWarningDuration` — **10 seconds**,
    //   `constant.dart:174` — `utils.dart:43-49` prints
    //   `Warning database has been locked for … Make sure you always use the
    //   transaction object for database operations during a transaction`.
    // * `sqflite_common_ffi-2.4.4/lib/src/sqflite_ffi_impl.dart:275-315` —
    //   `handleTransactionId`, whose own doc comment is *"If a transaction is in
    //   progress and we are not in it, queue for later"*: a statement issued with
    //   no transaction id is parked in `_noTransactionHandlerQueue` and only run
    //   by `_runQueuedHandlers()` once the transaction closes.
    //
    // **It is the same `Database` object, not a second connection, and nothing
    // here is about SQLite taking a file lock.** `database_mixin.dart:423` opens
    // with `BEGIN IMMEDIATE`, not a deferred `BEGIN`, and the block does not
    // depend on whether any rows exist — the *first* call inside the transaction
    // blocks whether it reads or writes and whether the table is empty. (Both of
    // those were the wrong story in the first draft of this comment; see §Fix
    // round 1 of the report.)
    //
    // So an ordinary `expectLater(…, completes)` would sit there until the
    // ten-minute test timeout and CI would report a suite that simply stopped,
    // with nothing pointing at the cause. Bounding the future with `.timeout`
    // converts the hang into a red test naming the restore. Measured by dropping
    // one argument at a time: each dropped argument fails at exactly 5.0 s with
    // `TimeoutException after 0:00:05.000000: Future not completed`, and sqflite
    // prints its own `Warning database has been locked` twice behind it.
    //
    // **What the fixture is actually for, measured rather than asserted.** Six
    // of the twelve are only *reached* at all if the fixture carries what they
    // iterate, and reaching them is the whole point — an unreached call is
    // silently uncovered, not red. Dropping each argument against a fixture with
    // **zero** progress rows, **zero** sessions, **zero** favourites, **no**
    // dictionary row and **no stored theme** gives:
    //
    // | site | reached by | caught with that fixture? |
    // |---|---|---|
    // | 1 `listPacks` | the device having ≥1 pack | yes |
    // | 2 `progress.reset` | the device having ≥1 pack | yes |
    // | 3 `sessions.deleteForPack` | the device having ≥1 pack | yes |
    // | 4 `packs.deletePack` | the device having ≥1 pack | yes |
    // | 5 `packs.insertPack` | the file having ≥1 pack | yes (1 is enough) |
    // | 6 `favorites.replace` | the file having ≥1 **favourite** | **no — missed** |
    // | 7 `progress.replace` | the file having ≥1 **progress row** | **no — missed** |
    // | 8 `sessions.insert` | the file having ≥1 **session** | **no — missed** |
    // | 9 `progress.reset(my_favourites)` | always | yes |
    // | 10 `sessions.deleteForPack(my_favourites)` | always | yes |
    // | 11 `favorites.clear(dictionary)` | the device carrying the dictionary row | **no — missed** |
    // | 12 `settings.write` (theme) | the file carrying a `settings` entry | **no — missed** |
    //
    // So the progress row, the session, **the saved word**, **the dictionary
    // row** and **the stored theme** are load-bearing, and the second pack is
    // not: one pack is enough for sites 1–5. Two are seeded anyway so each of
    // the three loops runs its body more than once. Removing any of the
    // load-bearing fixture pieces makes the guard pass without proving its site —
    // the dictionary row in particular is what reaches the explicit clear that
    // keeps a restore from leaving stale dictionary favourites behind, and the
    // theme is what reaches the settings write site instead of only its delete
    // sibling.
    //
    // The bound is 5 s against an in-memory sqflite round trip measured in
    // milliseconds, so it is slack rather than a tuning target: far below any
    // plausible suite timeout, far above a healthy restore.
    final two = await twoPackHarness();
    // The dictionary's row makes the restore's kept-dictionary branch run,
    // which is the only path that reaches `_favorites.clear`.
    await two.repository.ensureDictionaryPack();
    await two.repository.recordAnswer(
        packKey: 'en_ar', entryId: 'fever-1', wasCorrect: true);
    await two.repository.recordAnswer(
        packKey: 'en_tr', entryId: 'fever-1', wasCorrect: true);
    // A finished session as well, because `_sessions.insert` is the eighth
    // call and it is only *reached* if the file carries one: with no sessions in
    // the backup the loop body never runs, and dropping its `executor: txn` left
    // this test **green**. Measured, not assumed — see the table above.
    await two.repository.finishSession(
      packKey: 'en_ar',
      startedAt: DateTime.utc(2026, 10, 14, 9),
      totalQuestions: 4,
      correctCount: 3,
    );
    // A saved word as well, because `_favorites.replace` is the **sixth** call
    // and it is only *reached* if the file carries one. A guard that skipped
    // that fixture piece would report itself complete while proving nothing
    // about the site.
    await two.repository.setFavorite(
        packKey: 'en_ar', entryId: 'fever-1', isFavorite: true);
    // A stored theme as well, because only one of the two `_settings` calls in
    // the transaction runs: with no theme stored the restore takes the delete
    // branch, so the write branch (site 12's other half) would never be reached.
    await two.repository
        .setSetting(themeModeSettingKey, themeModeSettingValues.last);
    final json = await two.repository.exportBackupJson();

    await expectLater(
      two.repository.importBackupJson(json).timeout(const Duration(seconds: 5)),
      completes,
    );

    // Not a tautology: the restore really happened, so a green run is not a
    // hung future being abandoned rather than the work being done.
    expect((await two.repository.packs()).map((p) => p.packKey),
        containsAll(<String>['en_ar', 'en_tr']));
    expect((await two.repository.stats('en_ar')).totalAttempts, 1);
    expect((await two.repository.stats('en_ar')).recentSessions, hasLength(1));
  });

  group('reserved pack keys and backup settings', () {
    test('a backup with duplicate pack ids is refused before the device is '
        'touched', () async {
      final target = await twoPackHarness();
      await target.repository.setFavorite(
          packKey: 'en_ar', entryId: 'fever-1', isFavorite: true);
      final before = await _snapshot(target);
      final backup = BackupCodec.encode(BackupDocument(
        exportedAt: DateTime.utc(2026, 10, 14, 12),
        packs: <VocabPack>[
          secondPack,
          VocabPack(
            schemaVersion: 1,
            packId: secondPack.packId,
            title: 'Duplicate row',
            sourceLanguage: 'en',
            targetLanguage: 'ar',
            entries: const <VocabEntry>[
              VocabEntry(id: 'dup-1', term: 'dup', translations: <String>['مكرر']),
            ],
          ),
        ],
        progress: const <WordProgress>[],
        sessions: const <QuizSessionResult>[],
      ));

      await expectLater(
        target.repository.importBackupJson(backup),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('more than one pack'))
            .having((e) => e.message, 'message', contains(secondPack.packId))),
      );
      expect(await _snapshot(target), before,
          reason: 'a refused backup must not reach the database at all');
      expect(
          await target.repository.isFavorite(
              packKey: 'en_ar', entryId: 'fever-1'),
          isTrue);
    });

    test('a backup claiming my_favourites is refused before the device is '
        'touched', () async {
      final target = await twoPackHarness();
      await target.repository.setFavorite(
          packKey: 'en_ar', entryId: 'fever-1', isFavorite: true);
      final before = await _snapshot(target);
      final backup = BackupCodec.encode(BackupDocument(
        exportedAt: DateTime.utc(2026, 10, 14, 12),
        packs: const <VocabPack>[
          VocabPack(
            schemaVersion: 1,
            packId: myFavouritesPackKey,
            title: 'Impostor',
            sourceLanguage: 'en',
            targetLanguage: 'ar',
            entries: <VocabEntry>[
              VocabEntry(id: 'imp-1', term: 'impostor', translations: <String>['دخيل']),
            ],
          ),
        ],
        progress: const <WordProgress>[],
        sessions: const <QuizSessionResult>[],
      ));

      await expectLater(
        target.repository.importBackupJson(backup),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains(myFavouritesPackKey))
            .having((e) => e.message, 'message', contains('reserved'))),
      );
      expect(await _snapshot(target), before);
      expect(
          await target.repository.isFavorite(
              packKey: 'en_ar', entryId: 'fever-1'),
          isTrue);
    });

    test('a backup carrying my_dictionary restores the user\'s own words',
        () async {
      final source = await twoPackHarness();
      await source.repository
          .addCustomWord(term: 'serendipity', meaning: 'حظ سعيد');
      final json = await source.repository.exportBackupJson();

      final fresh = await TestHarness.create();
      addTearDown(fresh.dispose);
      expect(await fresh.repository.importBackupJson(json), 3);

      final custom = await fresh.repository.entries(customDictionaryPackKey);
      expect(custom.single.term, 'serendipity');
      expect(custom.single.translations, <String>['حظ سعيد']);
      final summary = (await fresh.repository.packs())
          .firstWhere((p) => p.packKey == customDictionaryPackKey);
      expect(summary.isBundled, isFalse,
          reason: 'the user\'s own dictionary is not shipped data');
      expect(summary.entryCount, 1);
    });

    test('a backup carries the stored theme and restores it', () async {
      final source = await twoPackHarness();
      await source.repository.setSetting(themeModeSettingKey, 'dark');
      final json = await source.repository.exportBackupJson();

      final target = await twoPackHarness();
      await target.repository.setSetting(themeModeSettingKey, 'light');
      await target.repository.importBackupJson(json);

      expect(await target.repository.setting(themeModeSettingKey), 'dark');
    });

    test('a backup with no theme clears the target\'s stored theme', () async {
      final source = await twoPackHarness();
      final json = await source.repository.exportBackupJson();
      expect(await source.repository.setting(themeModeSettingKey), isNull);

      final target = await twoPackHarness();
      await target.repository.setSetting(themeModeSettingKey, 'dark');
      await target.repository.importBackupJson(json);

      expect(await target.repository.setting(themeModeSettingKey), isNull,
          reason: 'restoring a file with no choice returns to system');
    });

    test('an unknown stored theme is omitted from the export', () async {
      final source = await twoPackHarness();
      await source.repository.setSetting(themeModeSettingKey, 'neon');
      final json = await source.repository.exportBackupJson();
      final document = jsonDecode(json) as Map<String, dynamic>;
      expect(document['settings'], <String, dynamic>{});

      // And the file the app wrote is one the app itself can read back.
      final fresh = await TestHarness.create();
      addTearDown(fresh.dispose);
      expect(await fresh.repository.importBackupJson(json), 2);
    });

    test('exportPackJson refuses built-in, derived and user-owned packs',
        () async {
      await harness.repository
          .addCustomWord(term: 'serendipity', meaning: 'حظ سعيد');

      await expectLater(
        harness.repository.exportPackJson(dictionaryPackKey),
        throwsA(isA<PackDecodeException>().having((e) => e.message, 'message',
            allOf(contains('dictionary'), contains('reference data')))),
      );
      await expectLater(
        harness.repository.exportPackJson(myFavouritesPackKey),
        throwsA(isA<PackDecodeException>().having((e) => e.message, 'message',
            allOf(contains('My favourites'), contains('not exported')))),
      );
      await expectLater(
        harness.repository.exportPackJson(customDictionaryPackKey),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains(customDictionaryPackKey))
            .having((e) => e.message, 'message', contains('reserved'))),
      );

      // The refusals are scoped to the reserved keys: an ordinary stored pack
      // still exports after them.
      expect(await harness.repository.exportPackJson('en_ar'),
          contains('fever-1'));
    });

    test('deletePack refuses built-in, starter, own-dictionary and derived '
        'packs', () async {
      await harness.repository.ensureDictionaryPack();
      await harness.repository
          .addCustomWord(term: 'serendipity', meaning: 'حظ سعيد');
      final before = await _snapshot(harness);

      for (final key in <String>[
        dictionaryPackKey,
        starterPackKey,
        customDictionaryPackKey,
        myFavouritesPackKey,
      ]) {
        await expectLater(
          harness.repository.deletePack(key),
          throwsA(isA<PackDecodeException>()),
          reason: '"$key" must not be deletable through the repository',
        );
      }

      expect(await _snapshot(harness), before,
          reason: 'none of the refusals may reach the database');
      expect(
        (await harness.repository.entries(customDictionaryPackKey))
            .map((e) => e.term),
        <String>['serendipity'],
      );
    });
  });
}