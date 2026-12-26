import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/database.dart';
import 'package:lexilearn/domain/backup_codec.dart';
import 'package:lexilearn/domain/backup_document.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/legacy_dictionary.dart';
import 'package:lexilearn/domain/my_favourites_pack.dart';
import 'package:lexilearn/domain/pack_codec.dart';
import 'package:lexilearn/domain/quiz_session_result.dart';
import 'package:lexilearn/domain/study_packs.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/domain/word_progress.dart';

const VocabPack pack = VocabPack(
  schemaVersion: 1,
  packId: 'p',
  title: 'English to Arabic',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'a', term: 'alpha', translations: <String>['ألف']),
    VocabEntry(
      id: 'b',
      term: 'beta',
      translations: <String>['بيتا', '第二个'],
      note: 'two senses',
      phonetic: '/ˈbiːtə/',
      partOfSpeech: 'noun',
      synonyms: <String>['beta ray'],
      examples: <String>['a beta tester'],
    ),
  ],
);

/// A second pack, so "favourites across two packs" can mean it.
///
/// Added in fix round 2: the round-1 version of that test declared a saved word
/// in a pack the file never carried, which no restore could have honoured.
const VocabPack secondPack = VocabPack(
  schemaVersion: 1,
  packId: 'q',
  title: 'English to Turkish',
  sourceLanguage: 'en',
  targetLanguage: 'tr',
  entries: <VocabEntry>[
    VocabEntry(id: 'a', term: 'alpha', translations: <String>['alfa']),
  ],
);

// NOT `const`: `DateTime.utc` is a factory constructor, not a const one, so
// `const DateTime exportedAt = DateTime.utc(...)` fails to compile and — being
// the one bad `const` — poisons every `const` list literal that mentions it.
// `pack` above stays `const` because `VocabPack` and `VocabEntry` genuinely
// are const-constructible; only the timestamps are not.
final DateTime exportedAt = DateTime.utc(2026, 10, 14, 12);

/// The same pack as the literal above, as the **object** the file carries.
///
/// Needed because the favourites checks below are about **hand-written files**,
/// and those embed a pack. `BackupCodec.encode` writes `pack.toJson()` for each
/// pack, so the fixture is built from that rather than typed out by hand — which
/// also means it cannot drift from what the encoder actually writes.
String jsonFor(VocabPack value) => jsonEncode(value.toJson());

/// A backup document with whichever raw fields a test wants to vary.
String _backup({
  String? schemaVersion,
  String exportedAt = '"2026-10-14T00:00:00Z"',
  String packs = '[]',
  String progress = '[]',
  String sessions = '[]',
  String favorites = '[]',
  String? settings,
}) {
  final parts = <String>[
    '"kind":"backup"',
    '"schemaVersion":${schemaVersion ?? '${BackupDocument.currentSchemaVersion}'}',
    '"exportedAt":$exportedAt',
    '"packs":$packs',
    '"progress":$progress',
    '"sessions":$sessions',
    '"favorites":$favorites',
    if (settings != null) '"settings":$settings',
  ];
  return '{${parts.join(',')}}';
}

BackupDocument sample() => BackupDocument(
      exportedAt: exportedAt,
      packs: const <VocabPack>[pack],
      progress: const <WordProgress>[
        WordProgress(entryId: 'a', packKey: 'p', attempts: 5, correct: 4),
      ],
      sessions: const <QuizSessionResult>[],
      favorites: const <BackupFavorite>[
        BackupFavorite(packKey: 'p', entryId: 'a'),
      ],
    );

void main() {
  group('BackupCodec', () {
    test('round-trips packs and progress without loss', () {
      final decoded = BackupCodec.decode(BackupCodec.encode(sample()));

      expect(decoded.packs.single.packId, 'p');
      expect(decoded.packs.single.title, 'English to Arabic');
      expect(decoded.packs.single.sourceLanguage, 'en');
      expect(decoded.packs.single.targetLanguage, 'ar');
      // The plan's fixture pack held ONE entry, so its assertion read
      // `entries.single.term`. This file widened the pack to two entries (to
      // cover the optional fields below), which left that `.single` throwing
      // "Bad state: Too many elements" on a codec that was working. Asserting
      // the whole list instead is also the stronger claim: a codec that dropped
      // an entry would pass `entries.first` but fail this.
      expect(decoded.packs.single.entries.first.term, 'alpha');
      expect(decoded.packs.single.entries, pack.entries);
      expect(decoded.progress.single.attempts, 5);
      expect(decoded.progress.single.correct, 4);
      expect(decoded.progress.single.entryId, 'a');
      expect(decoded.progress.single.packKey, 'p');
      expect(decoded.exportedAt, exportedAt);
    });

    test('round-trips every optional field on an entry', () {
      // The plan's sample entry carries only a term and one translation, so a
      // codec that silently drops `note`, `phonetic`, `partOfSpeech`,
      // `synonyms` or `examples` would pass its own test. The dataset itself
      // never populates those, but a hand-written backup can, and Task 16's
      // word-detail screen reads all five.
      final decoded = BackupCodec.decode(BackupCodec.encode(sample()));

      final beta = decoded.packs.single.entries.last;
      expect(beta.id, 'b');
      expect(beta.term, 'beta');
      expect(beta.translations, <String>['بيتا', '第二个']);
      expect(beta.note, 'two senses');
      expect(beta.phonetic, '/ˈbiːtə/');
      expect(beta.partOfSpeech, 'noun');
      expect(beta.synonyms, <String>['beta ray']);
      expect(beta.examples, <String>['a beta tester']);
    });

    test('round-trips session history and a last-seen timestamp', () {
      final document = BackupDocument(
        exportedAt: exportedAt,
        packs: const <VocabPack>[pack],
        progress: <WordProgress>[
          WordProgress(
            entryId: 'a',
            packKey: 'p',
            attempts: 1,
            correct: 1,
            lastSeenAt: DateTime.utc(2026, 10, 13, 7, 5),
          ),
        ],
        sessions: <QuizSessionResult>[
          QuizSessionResult(
            packKey: 'p',
            startedAt: DateTime.utc(2026, 10, 13, 9),
            totalQuestions: 4,
            correctCount: 3,
          ),
        ],
      );

      final decoded = BackupCodec.decode(BackupCodec.encode(document));

      expect(decoded.progress.single.lastSeenAt, DateTime.utc(2026, 10, 13, 7, 5));
      final session = decoded.sessions.single;
      expect(session.packKey, 'p');
      expect(session.startedAt, DateTime.utc(2026, 10, 13, 9));
      expect(session.totalQuestions, 4);
      expect(session.correctCount, 3);
    });

    test('marks the document as a backup so pack import can reject it', () {
      final json = BackupCodec.encode(sample());

      expect(json.contains('"kind": "backup"'), isTrue,
          reason: 'the marker is what tells the two file kinds apart');
      expect(() => PackCodec.decodePack(json), throwsA(isA<PackDecodeException>()));
    });

    test('rejects a plain pack document, naming the alternative', () {
      final json = PackCodec.encodePack(pack);

      expect(
        () => BackupCodec.decode(json),
        throwsA(isA<PackDecodeException>().having(
          (e) => e.message,
          'message',
          contains('vocabulary pack'),
        )),
      );
    });

    test('rejects malformed JSON', () {
      expect(() => BackupCodec.decode('{oops'), throwsA(isA<PackDecodeException>()));
    });

    test('rejects a document whose root is not an object', () {
      expect(() => BackupCodec.decode('[1,2,3]'), throwsA(isA<PackDecodeException>()));
    });

    test('rejects an unsupported version', () {
      expect(
        () => BackupCodec.decode(
            '{"kind":"backup","schemaVersion":42,"exportedAt":"2026-10-14T00:00:00Z",'
            '"packs":[],"progress":[],"sessions":[]}'),
        throwsA(isA<PackDecodeException>()),
      );
    });

    test('rejects a backup with no exportedAt', () {
      expect(
        () => BackupCodec.decode(
            '{"kind":"backup","schemaVersion":'
            '${BackupDocument.currentSchemaVersion},'
            '"packs":[],"progress":[],"sessions":[],"favorites":[]}'),
        throwsA(isA<PackDecodeException>()),
      );
    });

    test('accepts a backup with no progress and no sessions', () {
      final decoded = BackupCodec.decode(
          '{"kind":"backup","schemaVersion":'
          '${BackupDocument.currentSchemaVersion},'
          '"exportedAt":"2026-10-14T00:00:00Z",'
          '"packs":[],"progress":[],"sessions":[],"favorites":[]}');

      expect(decoded.packs, isEmpty);
      expect(decoded.progress, isEmpty);
      expect(decoded.sessions, isEmpty);
      expect(decoded.favorites, isEmpty);
      expect(decoded.exportedAt, DateTime.utc(2026, 10, 14));
    });

    test('rejects a non-list where a list belongs, for every list key', () {
      // **The one test that distinguishes `_list` from the plan's
      // `(document[key] as List<dynamic>? ?? const [])`, and it was missing.**
      //
      // The plan's version was in place and the whole file stayed 11/11 green
      // with it — so "the codec's three improvements are verified" was a claim
      // about a behaviour nothing tested. Both versions treat an *absent* key as
      // an empty list, and both treat `null` as empty; they differ only on a
      // non-list value, where the plan's version throws a **raw `TypeError`**.
      //
      // That matters because `PacksController` catches `PackDecodeException` and
      // renders `message` verbatim. A raw `TypeError` escapes that handler, so a
      // hand-edited file with `"packs": {}` would reach the user as an
      // unhandled exception instead of a sentence — which is the entire reason
      // `BackupCodec` documents that every failure throws `PackDecodeException`.
      //
      // All four list keys are checked, not just this one, because `_list` is
      // called four times and a fix applied to one call site is not a fix.
      //
      // The document names the malformed key **once**. A hand-written literal
      // that also carried `"packs":[]` would hand `jsonDecode` a duplicate key,
      // and Dart keeps the last one — so the object would parse cleanly as a
      // list and the test would fail for a reason that has nothing to do with
      // `_list`. Measured: that is exactly what the first draft of this test did.
      String documentWith(String malformedKey) {
        final rest = <String>['packs', 'progress', 'sessions', 'favorites']
            .where((key) => key != malformedKey)
            .map((key) => '"$key":[]')
            .join(',');
        return '{"kind":"backup","schemaVersion":'
            '${BackupDocument.currentSchemaVersion},'
            '"exportedAt":"2026-10-14T00:00:00Z",'
            '"$malformedKey":{},$rest}';
      }

      for (final key in <String>['packs', 'progress', 'sessions', 'favorites']) {
        expect(
          () => BackupCodec.decode(documentWith(key)),
          throwsA(isA<PackDecodeException>()),
          reason: 'a non-list "$key" must be a PackDecodeException, not a TypeError',
        );
      }
    });

    test('a decoded document is itself re-encodable without loss', () {
      // Two round trips, not one. `encode(decode(encode(x))) == encode(x)` is
      // what makes a backup that has been through the app's own decoder still
      // readable by the app — the property a user cares about when they restore
      // onto a second phone and export again.
      final once = BackupCodec.encode(sample());
      final twice = BackupCodec.encode(BackupCodec.decode(once));

      expect(BackupCodec.decode(twice).packs.single.entries, pack.entries);
      expect(BackupCodec.decode(twice).progress.single.attempts, 5);
    });

    // --- favourites (Task 14, fix round 1) ---------------------------------------
    //
    // Favourites are the one list a user curates **by hand**. Progress and
    // sessions are the app's own record of what the user did; a favourite is a
    // decision, and losing it is losing something nothing else records. It
    // therefore belongs in the file whose stated job is to put a new phone back
    // where the old one was.

    test('round-trips the saved words', () {
      final decoded = BackupCodec.decode(BackupCodec.encode(sample()));

      expect(decoded.favorites, hasLength(1));
      expect(decoded.favorites.single.packKey, 'p');
      expect(decoded.favorites.single.entryId, 'a');
    });

    test('round-trips several favourites across two packs', () {
      // **This fixture was wrong when it was written in round 1**, and the codec
      // was right to refuse it. It declared a saved word in a pack called `q`
      // while carrying only the pack `p` — a file that could never be restored,
      // because `favorites.pack_key` really is a foreign key. The round-1 codec
      // read it happily and the round-1 test passed, which is the tell: a fixture
      // no restore can honour is a fixture testing nothing. A real second pack
      // is what the claim "across two packs" needs.
      final document = BackupDocument(
        exportedAt: exportedAt,
        packs: const <VocabPack>[pack, secondPack],
        progress: const <WordProgress>[],
        sessions: const <QuizSessionResult>[],
        favorites: const <BackupFavorite>[
          BackupFavorite(packKey: 'p', entryId: 'a'),
          BackupFavorite(packKey: 'p', entryId: 'b'),
          BackupFavorite(packKey: 'q', entryId: 'a'),
        ],
      );

      final decoded = BackupCodec.decode(BackupCodec.encode(document));

      // The same word id in two packs is the case that matters: `favorites` is
      // keyed `(packKey, entryId)`, so the pair has to survive intact.
      expect(
        decoded.favorites.map((f) => '${f.packKey}/${f.entryId}').toList(),
        <String>['p/a', 'p/b', 'q/a'],
      );
    });

    test('an absent favourites list is an empty one, not an error', () {
      // A hand-written file, or one from a build before the version bump that
      // carried them — except that one is refused by version, so this is about
      // a *current-version* file that simply has nothing saved.
      final decoded = BackupCodec.decode(
          '{"kind":"backup","schemaVersion":'
          '${BackupDocument.currentSchemaVersion},'
          '"exportedAt":"2026-10-14T00:00:00Z",'
          '"packs":[],"progress":[],"sessions":[]}');

      expect(decoded.favorites, isEmpty);
    });

    test('a v1 file is refused by name rather than half-read', () {
      // **The version bump that carried favourites in is inside the backup
      // document.** This constant moved to 2 for favourites and to 3 for
      // settings; `databaseSchemaVersion` also moved independently. A file
      // written by an older build has no `favorites` or `settings` key, so
      // reading it as "none" would silently wipe the new phone's data on the
      // restore — which is the exact data loss this change exists to stop,
      // reintroduced from the other direction. Refuse it, and say what version
      // the app reads.
      expect(
        () => BackupCodec.decode(
            '{"kind":"backup","schemaVersion":1,'
            '"exportedAt":"2026-10-14T00:00:00Z",'
            '"packs":[],"progress":[],"sessions":[]}'),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('version'))
            .having((e) => e.message, 'message',
                contains('${BackupDocument.currentSchemaVersion}'))),
      );
    });

    test('the backup file version and the database version are two counters',
        () {
      // **The point of this test is that these two numbers are unrelated, and
      // until this round the way it said so was by making them differ.**
      // Task 14's fix round moved the backup file to 2 and left the database at 1,
      // so `expect(databaseSchemaVersion, 1)` doubled as proof that nobody had
      // merged them. Backup v3 added `settings` and database v3 added a
      // session-history index, independently and in different changes; the two
      // **coincide** again by accident, so an inequality technique would stop
      // working. It would pass identically whether the counters were independent
      // or the same counter written twice.
      //
      // So the purpose is re-expressed rather than the number changed. What is
      // pinned now: each constant to its own value, and — in the next test — each
      // consumer to its own constant. That holds whether the numbers differ,
      // coincide, or one overtakes the other again.
      expect(BackupDocument.currentSchemaVersion, 3,
          reason: 'v1 had no favorites and v2 had no settings; both must stay '
              'refused rather than half-read');
      expect(databaseSchemaVersion, 3,
          reason: 'the app database moved to v2 for the settings table and '
              'v3 for the session-history index, independently of the backup '
              'file');
    });

    test('the same version number means different things to the two formats',
        () {
      // **The independence proof that does not depend on the numbers differing.**
      //
      // `schemaVersion: 3` is accepted in a *backup* file and refused in a *pack*
      // file — same number, opposite verdicts, because `BackupCodec` validates
      // against `BackupDocument.currentSchemaVersion` (3) and `PackCodec` against
      // `VocabPack.currentSchemaVersion` (1). If either codec were reading the
      // other's constant, or the wrong one were read in place of its own, one of
      // these two expectations would fail.
      //
      // This is strictly stronger than the inequality it replaces: an inequality
      // only proves the numbers are not currently equal, which two independent
      // counters and one merged counter can both satisfy. Two consumers reading
      // one shared constant can only satisfy *this*.
      final backup = _backup(
        schemaVersion: '${BackupDocument.currentSchemaVersion}',
      );
      expect(() => BackupCodec.decode(backup), returnsNormally,
          reason: 'this is the version a backup file is');

      final packWithSameVersion = PackCodec.encodePack(VocabPack(
        schemaVersion: BackupDocument.currentSchemaVersion,
        packId: 'p',
        title: 't',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entries: const <VocabEntry>[
          VocabEntry(id: 'a', term: 'a', translations: <String>['x']),
        ],
      ));
      expect(() => PackCodec.decodePack(packWithSameVersion),
          throwsA(isA<PackDecodeException>().having(
              (e) => e.message, 'message', contains('version'))),
          reason: 'the identical number is not what a pack file is - it is 1, and '
              'a reader that conflated the two counters would accept this');
    });

    test('round-trips the theme setting', () {
      final document = BackupDocument(
        exportedAt: exportedAt,
        packs: const <VocabPack>[pack],
        progress: const <WordProgress>[],
        sessions: const <QuizSessionResult>[],
        settings: const <String, String>{
          themeModeSettingKey: 'dark',
        },
      );
      final json = BackupCodec.encode(document);
      expect(json, contains('"settings"'));
      expect(json, contains('"theme_mode": "dark"'));

      final decoded = BackupCodec.decode(json);
      expect(decoded.settings, <String, String>{themeModeSettingKey: 'dark'});
    });

    test('an absent or null settings object decodes as empty', () {
      expect(BackupCodec.decode(_backup()).settings, isEmpty);
      expect(BackupCodec.decode(_backup(settings: 'null')).settings, isEmpty);
      expect(BackupCodec.decode(_backup(settings: '{}')).settings, isEmpty);
    });

    test('settings are validated strictly', () {
      final cases = <String, String>{
        'a string': '"dark"',
        'a list': '["dark"]',
        'a number': '7',
        'a non-string value': '{"theme_mode":7}',
        'an unknown key': '{"font_size":"large"}',
        'an unknown theme': '{"theme_mode":"purple"}',
      };
      for (final entry in cases.entries) {
        expect(
          () => BackupCodec.decode(_backup(settings: entry.value)),
          throwsA(isA<PackDecodeException>()),
          reason: 'settings ${entry.key} must be a sentence',
        );
      }
      expect(
        () => BackupCodec.decode(_backup(settings: '{"font_size":"large"}')),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('font_size'))),
      );
      expect(
        () => BackupCodec.decode(_backup(settings: '{"theme_mode":"purple"}')),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('purple'))),
      );
    });

    test('reserved pack ids are refused in a backup', () {
      for (final reserved in <String>[
        myFavouritesPackKey,
        legacyDictionaryPackKey,
      ]) {
        final encoded = jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'packId': reserved,
          'title': 'Impostor',
          'sourceLanguage': 'en',
          'targetLanguage': 'ar',
          'entries': <Map<String, Object?>>[
            <String, Object?>{
              'id': 'x-1',
              'term': 'x',
              'translations': <String>['س'],
            },
          ],
        });
        expect(
          () => BackupCodec.decode(_backup(packs: '[$encoded]')),
          throwsA(isA<PackDecodeException>()
              .having((e) => e.message, 'message', contains(reserved))),
          reason: '"$reserved" is reserved against backups',
        );
      }
    });

    test('duplicate pack ids in a backup are refused by name', () {
      expect(
        () => BackupCodec.decode(_backup(packs: '[${jsonFor(pack)},'
            '${jsonFor(pack)}]')),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('"p"'))
            .having((e) => e.message, 'message', contains('more than one'))),
      );
    });

    test('the starter and custom-dictionary packs are allowed in a backup',
        () {
      for (final allowed in <String>[
        starterPackKey,
        customDictionaryPackKey,
      ]) {
        final encoded = jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'packId': allowed,
          'title': 'Allowed',
          'sourceLanguage': 'en',
          'targetLanguage': 'ar',
          'entries': <Map<String, Object?>>[
            <String, Object?>{
              'id': 'x-1',
              'term': 'x',
              'translations': <String>['س'],
            },
          ],
        });
        final decoded = BackupCodec.decode(_backup(packs: '[$encoded]'));
        expect(decoded.packs.single.packId, allowed);
      }
    });

    test('a favourite naming a pack the file does not carry is refused by name',
        () {
      // **This one was missed.** `BackupCodec` advertises this file as one a user
      // is told they can hand-edit, and every other malformed input is turned
      // into a sentence here on purpose. A `favorites` block naming a pack the
      // file has no row for used to decode cleanly and then fail deep inside
      // `importBackupJson` with a raw
      // `SqfliteFfiException(sqlite_error: 787)` — SQLite's foreign key, not a
      // message. The transaction rolled back and the device was untouched, so it
      // was never data loss, but the user got a code where the rest of this file
      // gives them a sentence.
      //
      // It is refused **here** rather than caught around the transaction because
      // the decode is a pure function of the document: the pack ids are right
      // there, and refusing before the transaction opens means the device is
      // never touched at all.
      expect(
        () => BackupCodec.decode(
            '{"kind":"backup","schemaVersion":'
            '${BackupDocument.currentSchemaVersion},'
            '"exportedAt":"2026-10-14T00:00:00Z",'
            '"packs":[],"progress":[],"sessions":[],'
            '"favorites":[{"packKey":"ghost","entryId":"a"}]}'),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('ghost'))
            .having((e) => e.message, 'message', contains('favorites'))),
      );
    });

    test('one bad saved word fails the file, and names that row', () {
      // The message has to be about **this** row, not about the version and not
      // about favourites in general: a user hand-editing a file needs to know
      // which line to fix. And the file is refused **whole** rather than
      // half-read, because a restore that skipped the bad row would silently
      // drop a saved word — the exact data loss `favorites` was added to the
      // backup to stop.
      expect(
        () => BackupCodec.decode(
            '{"kind":"backup","schemaVersion":'
            '${BackupDocument.currentSchemaVersion},'
            '"exportedAt":"2026-10-14T00:00:00Z",'
            '"packs":[${jsonFor(pack)}],"progress":[],"sessions":[],'
            '"favorites":[{"packKey":"p","entryId":"a"},'
            '{"packKey":"not-a-pack","entryId":"b"}]}'),
        throwsA(isA<PackDecodeException>()
            // The offending row's own pair, not "some" saved word.
            .having((e) => e.message, 'message', contains('not-a-pack'))
            .having((e) => e.message, 'message', contains('"b"'))
            // And not the other word, which was fine.
            .having((e) => e.message, 'message', isNot(contains('"a"')))),
      );
    });

    test('a saved word missing its pack or its id is refused', () {
      for (final row in <String>[
        '{"entryId":"a"}',
        '{"packKey":"p"}',
        '{"packKey":"p","entryId":7}',
        '{"packKey":"p","entryId":null}',
      ]) {
        expect(
          () => BackupCodec.decode(
              '{"kind":"backup","schemaVersion":'
              '${BackupDocument.currentSchemaVersion},'
              '"exportedAt":"2026-10-14T00:00:00Z",'
              '"packs":[${jsonFor(pack)}],"progress":[],"sessions":[],'
              '"favorites":[$row]}'),
          throwsA(isA<PackDecodeException>()),
          reason: 'a row of $row must be a sentence, not a raw TypeError',
        );
      }
    });

    group('malformed input is always a PackDecodeException', () {
      const version = BackupDocument.currentSchemaVersion;

      String document({
        String exportedAt = '"2026-10-14T00:00:00Z"',
        String schemaVersion = '$version',
        String packs = '[]',
        String progress = '[]',
        String sessions = '[]',
        String favorites = '[]',
        String? settings,
      }) =>
          _backup(
            exportedAt: exportedAt,
            schemaVersion: schemaVersion,
            packs: packs,
            progress: progress,
            sessions: sessions,
            favorites: favorites,
            settings: settings,
          );

      test('a non-numeric schemaVersion is a sentence, not a TypeError', () {
        for (final bad in <String>['"2"', 'null', 'true', '[]', '{}']) {
          expect(
            () => BackupCodec.decode(document(schemaVersion: bad)),
            throwsA(isA<PackDecodeException>()),
            reason: 'schemaVersion $bad',
          );
        }
      });

      test('a non-integer schemaVersion is refused instead of truncated', () {
        for (final bad in <String>['$version.5', '2.5', '1.9']) {
          expect(
            () => BackupCodec.decode(document(schemaVersion: bad)),
            throwsA(isA<PackDecodeException>().having(
              (e) => e.message,
              'message',
              contains('whole number'),
            )),
            reason: 'schemaVersion $bad',
          );
        }
        // A whole number written with a decimal point is still whole.
        expect(() => BackupCodec.decode(document(schemaVersion: '$version.0')),
            returnsNormally);
      });

      test('an invalid exportedAt is a sentence, not a FormatException', () {
        for (final bad in <String>['"not a date"', '7', 'null', '""']) {
          expect(
            () => BackupCodec.decode(document(exportedAt: bad)),
            throwsA(isA<PackDecodeException>().having(
              (e) => e.message,
              'message',
              contains('exportedAt'),
            )),
            reason: 'exportedAt $bad',
          );
        }
      });

      test('a non-object row in any list is a PackDecodeException', () {
        final cases = <String, String>{
          'packs': document(packs: '[7]'),
          'progress': document(progress: '[7]'),
          'sessions': document(sessions: '[7]'),
          'favorites': document(favorites: '[7]'),
        };
        for (final entry in cases.entries) {
          expect(
            () => BackupCodec.decode(entry.value),
            throwsA(isA<PackDecodeException>()),
            reason: 'a non-object row in "${entry.key}"',
          );
        }
      });

      test('a malformed pack row is a PackDecodeException', () {
        for (final bad in <String>[
          '{"schemaVersion":1,"packId":"p","title":"t","entries":7}',
          '{"schemaVersion":1,"packId":"p","title":"t","entries":[7]}',
          '{"schemaVersion":1,"packId":"p","title":"t","entries":'
              '[{"id":"a","term":"a","translations":["x"],"phonetic":7}]}',
          '{"schemaVersion":1,"packId":"p","title":"t","entries":'
              '[{"id":"a","term":"a","translations":["x"],"synonyms":[7]}]}',
        ]) {
          expect(
            () => BackupCodec.decode(document(packs: '[$bad]')),
            throwsA(isA<PackDecodeException>()),
            reason: 'pack $bad',
          );
        }
      });

      test('an empty pack in a backup is refused rather than installed', () {
        expect(
          () => BackupCodec.decode(document(packs: '['
              '{"schemaVersion":1,"packId":"p","title":"t",'
              '"sourceLanguage":"en","targetLanguage":"ar","entries":[]}]')),
          throwsA(isA<PackDecodeException>()
              .having((e) => e.message, 'message', contains('no entries'))),
        );
      });

      test('a pack in a backup is validated as strictly as a pack file', () {
        final badEntries = <String, String>{
          'a non-object entry': '[7]',
          'a missing id': '[{"term":"a","translations":["x"]}]',
          'a blank term': '[{"id":"a","term":"  ","translations":["x"]}]',
          'an empty translations list':
              '[{"id":"a","term":"a","translations":[]}]',
          'a blank translation':
              '[{"id":"a","term":"a","translations":["  "]}]',
          'a non-string translation':
              '[{"id":"a","term":"a","translations":["x",7]}]',
          'a duplicate id': '[{"id":"a","term":"a","translations":["x"]},'
              '{"id":"a","term":"b","translations":["y"]}]',
        };
        for (final entry in badEntries.entries) {
          final bad = '{"schemaVersion":1,"packId":"p","title":"t",'
              '"sourceLanguage":"en","targetLanguage":"ar",'
              '"entries":${entry.value}}';
          expect(
            () => BackupCodec.decode(document(packs: '[$bad]')),
            throwsA(isA<PackDecodeException>()),
            reason: entry.key,
          );
        }
      });

      test('per-pack schemaVersion is checked in a backup', () {
        for (final bad in <String>[
          '2',
          '99',
          '1.5',
          '"1"',
        ]) {
          final packJson = '{"schemaVersion":$bad,"packId":"p","title":"t",'
              '"sourceLanguage":"en","targetLanguage":"ar","entries":'
              '[{"id":"a","term":"a","translations":["x"]}]}';
          expect(
            () => BackupCodec.decode(document(packs: '[$packJson]')),
            throwsA(isA<PackDecodeException>()),
            reason: 'pack schemaVersion $bad',
          );
        }
      });

      test('a backup pack over the entry cap is refused', () {
        final tooMany = <String, Object?>{
          'schemaVersion': 1,
          'packId': 'big',
          'title': 'Big',
          'sourceLanguage': 'en',
          'targetLanguage': 'ar',
          'entries': <Map<String, Object?>>[
            for (var i = 0; i <= PackCodec.maxEntriesPerPack; i++)
              <String, Object?>{
                'id': 'e$i',
                'term': 'w$i',
                'translations': <String>['x'],
              },
          ],
        };
        expect(
          () => BackupCodec.decode(
              document(packs: jsonEncode(<Object?>[tooMany]))),
          throwsA(isA<PackDecodeException>().having((e) => e.message,
              'message', contains('${PackCodec.maxEntriesPerPack}'))),
        );
      });

      test('progress counts reject negative, fractional and impossible values',
          () {
        final badRows = <Map<String, Object?>>[
          <String, Object?>{
            'entryId': 'a',
            'packKey': 'p',
            'attempts': -1,
          },
          <String, Object?>{
            'entryId': 'a',
            'packKey': 'p',
            'attempts': 2,
            'correct': -1,
          },
          <String, Object?>{
            'entryId': 'a',
            'packKey': 'p',
            'attempts': 2,
            'correct': 3,
          },
          <String, Object?>{
            'entryId': 'a',
            'packKey': 'p',
            'attempts': 1.5,
          },
          <String, Object?>{
            'entryId': 'a',
            'packKey': 'p',
            'correct': 0.5,
          },
        ];
        for (final row in badRows) {
          expect(
            () => BackupCodec.decode(document(
              packs: '[${jsonFor(pack)}]',
              progress: '[${jsonEncode(row)}]',
            )),
            throwsA(isA<PackDecodeException>()),
            reason: 'progress row $row',
          );
        }
        final accepted = BackupCodec.decode(document(
          packs: '[${jsonFor(pack)}]',
          progress: '[{"entryId":"a","packKey":"p",'
              '"attempts":2.0,"correct":1.0}]',
        ));
        expect(accepted.progress.single.attempts, 2);
        expect(accepted.progress.single.correct, 1);
      });

      test('malformed progress rows are refused', () {
        final rows = <String>[
          '{"packKey":"p"}',
          '{"entryId":"a"}',
          '{"entryId":7,"packKey":"p"}',
          '{"entryId":"a","packKey":7}',
          '{"entryId":"a","packKey":"p","attempts":"5"}',
          '{"entryId":"a","packKey":"p","correct":{}}',
          '{"entryId":"a","packKey":"p","lastSeenAt":7}',
          '{"entryId":"a","packKey":"p","lastSeenAt":"nope"}',
        ];
        for (final row in rows) {
          expect(
            () => BackupCodec.decode(document(
              packs: '[${jsonFor(pack)}]',
              progress: '[$row]',
            )),
            throwsA(isA<PackDecodeException>()),
            reason: 'progress row $row',
          );
        }
      });

      test('malformed session rows are refused', () {
        final rows = <String>[
          '{"startedAt":"2026-10-14T00:00:00Z"}',
          '{"packKey":"p"}',
          '{"packKey":7,"startedAt":"2026-10-14T00:00:00Z"}',
          '{"packKey":"p","startedAt":7}',
          '{"packKey":"p","startedAt":"nope"}',
          '{"packKey":"p","startedAt":"2026-10-14T00:00:00Z","totalQuestions":"4"}',
          '{"packKey":"p","startedAt":"2026-10-14T00:00:00Z","correctCount":[]}',
        ];
        for (final row in rows) {
          expect(
            () => BackupCodec.decode(document(
              packs: '[${jsonFor(pack)}]',
              sessions: '[$row]',
            )),
            throwsA(isA<PackDecodeException>()),
            reason: 'session row $row',
          );
        }
      });

      test('session counts reject negative, fractional and impossible values',
          () {
        final badRows = <Map<String, Object?>>[
          <String, Object?>{
            'packKey': 'p',
            'startedAt': '2026-10-14T00:00:00Z',
            'totalQuestions': -1,
          },
          <String, Object?>{
            'packKey': 'p',
            'startedAt': '2026-10-14T00:00:00Z',
            'totalQuestions': 2,
            'correctCount': -1,
          },
          <String, Object?>{
            'packKey': 'p',
            'startedAt': '2026-10-14T00:00:00Z',
            'totalQuestions': 2,
            'correctCount': 3,
          },
          <String, Object?>{
            'packKey': 'p',
            'startedAt': '2026-10-14T00:00:00Z',
            'totalQuestions': 2.5,
          },
          <String, Object?>{
            'packKey': 'p',
            'startedAt': '2026-10-14T00:00:00Z',
            'totalQuestions': 2,
            'correctCount': 1.5,
          },
        ];
        for (final row in badRows) {
          expect(
            () => BackupCodec.decode(document(
              packs: '[${jsonFor(pack)}]',
              sessions: '[${jsonEncode(row)}]',
            )),
            throwsA(isA<PackDecodeException>()),
            reason: 'session row $row',
          );
        }
        final accepted = BackupCodec.decode(document(
          packs: '[${jsonFor(pack)}]',
          sessions: '[{"packKey":"p",'
              '"startedAt":"2026-10-14T00:00:00Z",'
              '"totalQuestions":4.0,"correctCount":3.0}]',
        ));
        expect(accepted.sessions.single.totalQuestions, 4);
        expect(accepted.sessions.single.correctCount, 3);
      });

      test('progress and sessions must name a pack the file carries', () {
        expect(
          () => BackupCodec.decode(document(
            packs: '[${jsonFor(pack)}]',
            progress: '[{"entryId":"a","packKey":"ghost"}]',
          )),
          throwsA(isA<PackDecodeException>()
              .having((e) => e.message, 'message', contains('ghost'))
              .having((e) => e.message, 'message', contains('progress'))),
        );
        expect(
          () => BackupCodec.decode(document(
            packs: '[${jsonFor(pack)}]',
            sessions: '[{"packKey":"ghost",'
                '"startedAt":"2026-10-14T00:00:00Z"}]',
          )),
          throwsA(isA<PackDecodeException>()
              .having((e) => e.message, 'message', contains('ghost'))
              .having((e) => e.message, 'message', contains('sessions'))),
        );
      });

      test('a progress row under the derived pack is an orphan, while a '
          'legacy dictionary row is dropped', () {
        expect(
          () => BackupCodec.decode(document(
            packs: '[${jsonFor(pack)}]',
            progress: '[{"entryId":"a","packKey":"$myFavouritesPackKey"}]',
          )),
          throwsA(isA<PackDecodeException>()
              .having((e) => e.message, 'message', contains('progress'))
              .having((e) => e.message, 'message',
                  contains(myFavouritesPackKey))),
        );
        final decoded = BackupCodec.decode(document(
          packs: '[${jsonFor(pack)}]',
          progress: '[{"entryId":"a","packKey":"$legacyDictionaryPackKey"}]',
        ));
        expect(decoded.progress, isEmpty,
            reason: 'the retired dictionary no longer exists to attach it to');
      });

      test('legacy dictionary favourites are dropped while an orphan under '
          'any other pack is refused', () {
        final decoded = BackupCodec.decode(document(
          packs: '[${jsonFor(pack)}]',
          favorites: '[{"packKey":"$legacyDictionaryPackKey",'
              '"entryId":"dict:abandon"}]',
        ));
        expect(decoded.favorites, isEmpty);
        expect(
          () => BackupCodec.decode(document(
            packs: '[${jsonFor(pack)}]',
            favorites: '[{"packKey":"$myFavouritesPackKey",'
                '"entryId":"derived:1"}]',
          )),
          throwsA(isA<PackDecodeException>()
              .having((e) => e.message, 'message', contains('favorites'))
              .having((e) => e.message, 'message', contains(myFavouritesPackKey))),
        );
      });

      test('legacy dictionary progress and sessions are dropped, while '
          'derived-pack sessions are legitimate', () {
        final decoded = BackupCodec.decode(document(
          packs: '[${jsonFor(pack)}]',
          progress: '[{"entryId":"dict:abandon",'
              '"packKey":"$legacyDictionaryPackKey"}]',
          sessions: '['
              '{"packKey":"$legacyDictionaryPackKey",'
              '"startedAt":"2026-10-14T00:00:00Z","totalQuestions":4,'
              '"correctCount":3},'
              '{"packKey":"$myFavouritesPackKey",'
              '"startedAt":"2026-10-14T01:00:00Z","totalQuestions":5,'
              '"correctCount":2}]',
        ));
        expect(decoded.progress, isEmpty);
        expect(
          decoded.sessions.map((session) => session.packKey).toList(),
          <String>[myFavouritesPackKey],
        );
      });
    });
  });
}
