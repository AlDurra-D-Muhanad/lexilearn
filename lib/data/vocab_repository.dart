import 'package:lexilearn/core/clock.dart';
import 'package:lexilearn/data/dictionary/dictionary_artifact.dart';
import 'package:lexilearn/data/dictionary/dictionary_engine.dart';
import 'package:lexilearn/data/dictionary/dictionary_models.dart';
import 'package:lexilearn/domain/dictionary_pack.dart';
import 'package:lexilearn/domain/backup_codec.dart';
import 'package:lexilearn/domain/backup_document.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/my_favourites_pack.dart';
import 'package:lexilearn/domain/pack_codec.dart';
import 'package:lexilearn/domain/quiz_session_result.dart';
import 'package:lexilearn/domain/search_matcher.dart';
import 'package:lexilearn/domain/stats_summary.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/domain/word_progress.dart';
import 'package:sqflite/sqflite.dart';

import 'favorite_dao.dart';
import 'pack_dao.dart';
import 'progress_dao.dart';
import 'session_dao.dart';
import 'settings_dao.dart';

/// The only class the UI layer is allowed to know about.
class VocabRepository {
  VocabRepository({required Database database, Clock? clock})
      : _db = database,
        _packs = PackDao(database),
        _progress = ProgressDao(database),
        _sessions = SessionDao(database),
        _favorites = FavoriteDao(database),
        _settings = SettingsDao(database),
        _clock = clock ?? DateTime.now;

  final Database _db;
  final PackDao _packs;
  final ProgressDao _progress;
  final SessionDao _sessions;
  final FavoriteDao _favorites;
  final SettingsDao _settings;
  final Clock _clock;

  /// The dictionary engine, once the copy on the device has finished.
  ///
  /// **Null until then, and the app is fully usable while it is null.** The
  /// dictionary is 26 MB and the copy is off the UI path; the home screen, the
  /// flashcards, the quiz and the starter pack all work before it lands.
  DictionaryEngine? _dictionary;

  /// The dictionary, or null when it has not been installed yet.
  DictionaryEngine? get dictionary => _dictionary;

  /// Attaches the dictionary engine.
  ///
  /// **Late-bound on purpose.** The engine cannot exist until the 26 MB copy
  /// has finished, and the copy must not be on the start-up path, so the
  /// repository is built first and the dictionary arrives afterwards.
  void attachDictionary(DictionaryEngine engine) => _dictionary = engine;

  // --- settings ---------------------------------------------------------------
  //
  // The theme preference and nothing else, so far. Two thin forwarders rather
  // than a `SettingsDao` handed to the UI layer, for the reason every other DAO
  // here is private: `VocabRepository`'s own doc comment says it is the only
  // class the UI layer is allowed to know about, and a screen that reached for
  // `SettingsDao` directly would be the first thing in `lib/ui/` to hold a
  // `Database`.

  /// The stored value for [key], or null when nothing has been written.
  ///
  /// Null is the honest answer for "the user has never chosen" and the only
  /// thing `AppSettingsController` treats as an error-free state.
  Future<String?> setting(String key) => _settings.read(key);

  /// Stores [value] under [key], replacing whatever was there.
  Future<void> setSetting(String key, String value) =>
      _settings.write(key, value);

  /// Every pack on the device, the **dictionary first**.
  ///
  /// **The dictionary is the default, and the starter set is the other one.**
  /// The order is the default: `HomeShell` takes the first pack as the active
  /// one, and the brief asks for the dictionary to be the default. The
  /// dictionary is only in the list once its engine is attached, so a user
  /// whose copy has not finished yet is looking at the starter set and a pack
  /// list with one entry — which is honest, rather than a pack that cannot be
  /// searched.
  ///
  /// The starter pack keeps its own row and its own title; the title says
  /// "starter set", because it is one and because the dictionary is 31,600
  /// entries wide.
  ///
  /// **The derived "My Favourites" pack is LAST, and that is load-bearing.**
  /// `HomeShell` takes `packs.first` as the active pack, and the active pack
  /// is what the word of the day and the flashcards draw from — so a derived
  /// pack that sorted first would take over the app the moment a user saved
  /// one word. It must be selectable, and it must not become active by
  /// accident; `test/data/my_favourites_test.dart` → *the derived pack never
  /// becomes the active pack by accident* is what holds that.
  ///
  /// **And it is in the list only when it has at least one entry.** A pack with
  /// nothing in it is not a pack: an empty «مفضلتي» in the list would be a
  /// promise of words the user has not saved.
  ///
  /// **The dictionary is in the list exactly once, and that is the second
  /// half of the user's report: «حزمة القاموس الشامل معروضة مرتين» — the
  /// Comprehensive Dictionary pack is shown twice.**
  ///
  /// The cause is not the row and not the title. It is that the dictionary is
  /// in the list **twice over**: once as [_dictionarySummary], which is built
  /// from the dictionary's own row when there is one, and once more as that
  /// same row, carried through [_withStarterTitle] with everything else. Both
  /// carry the same `pack_key`, so both rows were marked as the active pack
  /// and both showed the same size — which is exactly what the user's
  /// screenshot shows.
  ///
  /// The earlier round's fix removed a **pill** that named the active pack
  /// above the list. That pill was a real duplicate of the *name*, and removing
  /// it was right, but the *row* was never the thing that was duplicated in the
  /// user's mind — and it still was.
  ///
  /// **The rule: the dictionary's row is the dictionary's summary.** When the
  /// engine is attached the summary stands for the row and the row is not
  /// carried again; when it is not attached there is no summary and the row is
  /// the only thing there is, so it is carried.
  Future<List<PackSummary>> packs() async {
    final installed = await _packs.listPacks();
    final dictionary = _dictionary;
    // The dictionary's row, when the summary below is going to stand for it.
    final stored = dictionary == null
        ? installed
        : installed
            .where((summary) => summary.packKey != dictionaryPackKey)
            .toList();
    final summaries = <PackSummary>[
      if (dictionary != null) _dictionarySummary(installed),
      ..._withStarterTitle(stored),
    ];
    final favouriteCount = await _favorites.count();
    if (favouriteCount > 0) {
      summaries.add(_favouritesSummary(favouriteCount));
    }
    // **An empty custom dictionary is not a pack.** A row exists so its words
    // can have a parent, and it stays when the last word is deleted so the
    // quiz sessions played in it are not wiped with it — but a pack list is a
    // list of things to study, and a pack with no words in it has nothing to
    // offer. The same reasoning as the empty «مفضلتي» above.
    summaries.removeWhere(
      (summary) =>
          summary.packKey == customDictionaryPackKey && summary.entryCount == 0,
    );
    // **The dictionary is the default pack, and the default is the first row**
    // because `HomeShell` takes the first pack as the active one. Its row can
    // share `imported_at` with the starter set on a pinned clock, so the order
    // is stated here rather than left to SQLite's tie-break.
    final dictionaryIndex =
        summaries.indexWhere((summary) => summary.packKey == dictionaryPackKey);
    if (dictionaryIndex > 0) {
      summaries.insert(0, summaries.removeAt(dictionaryIndex));
    }
    return summaries;
  }

  /// The derived pack's own row, with the size it really is.
  ///
  /// **`isBundled` is true, and the reason is that it cannot be deleted.** The
  /// pack list uses that flag for exactly one thing — to hide the delete
  /// control — and the derived pack must not be deletable: it is not a
  /// dataset on the device, it is the user's own favourites read a second
  /// way. Its row says where its words come from instead, so the chip on it
  /// is not the «مدمجة» one.
  PackSummary _favouritesSummary(int entryCount) => PackSummary(
        packKey: myFavouritesPackKey,
        title: myFavouritesPackTitle,
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entryCount: entryCount,
        isBundled: true,
        importedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );

  /// The dictionary's own row, with the size the dictionary really is.
  PackSummary _dictionarySummary(List<PackSummary> installed) {
    final existing = installed
        .where((summary) => summary.packKey == dictionaryPackKey)
        .toList();
    if (existing.isNotEmpty) {
      return PackSummary(
        packKey: existing.first.packKey,
        title: dictionaryPackTitle,
        sourceLanguage: existing.first.sourceLanguage,
        targetLanguage: existing.first.targetLanguage,
        entryCount: existing.first.entryCount,
        isBundled: true,
        importedAt: existing.first.importedAt,
      );
    }
    return PackSummary(
      packKey: dictionaryPackKey,
      title: dictionaryPackTitle,
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entryCount: dictionaryEntryCount,
      isBundled: true,
      importedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  /// The starter pack's row, relabelled.
  ///
  /// **The label is the only thing that changes.** The pack's entries, its
  /// id and its key are untouched, so a favourite saved against it under the
  /// old title is still there.
  ///
  /// **The user's own dictionary is relabelled the same way**, and for a
  /// second reason: a backup restored from another device carries whatever
  /// title that device stored, and the custom dictionary is the one pack the
  /// app itself has a name for. The name the user learned on the Home tile is
  /// the name they must find in the pack list.
  List<PackSummary> _withStarterTitle(List<PackSummary> installed) => <PackSummary>[
        for (final summary in installed)
          if (summary.packKey == starterPackKey)
            PackSummary(
              packKey: summary.packKey,
              title: starterPackTitle,
              sourceLanguage: summary.sourceLanguage,
              targetLanguage: summary.targetLanguage,
              entryCount: summary.entryCount,
              isBundled: summary.isBundled,
              importedAt: summary.importedAt,
            )
          else if (summary.packKey == customDictionaryPackKey)
            PackSummary(
              packKey: summary.packKey,
              title: customDictionaryTitle,
              sourceLanguage: summary.sourceLanguage,
              targetLanguage: summary.targetLanguage,
              entryCount: summary.entryCount,
              isBundled: summary.isBundled,
              importedAt: summary.importedAt,
            )
          else
            summary,
      ];

  /// The title a pack is shown under.
  ///
  /// **Never a key.** A pack's key is an identifier — `dictionary_en_ar`,
  /// `english_ar_v1` — and it was on the home screen's chip, in front of the
  /// user, where a name belongs. This is the one place that answers "what is
  /// this pack called", and every screen that shows a pack chip asks it.
  ///
  /// The two packs the app ships are named here; an imported pack is named by
  /// the file the user chose, which is in the database already. A key with no
  /// pack behind it answers with the empty string, and the chip draws its
  /// placeholder instead of inventing a name.
  ///
  /// **The derived pack is named here too**, and it is named before the
  /// database is asked: it has no row, so `_packs.packRow` would answer with
  /// nothing and the chip would draw a dash on the very pack the user just
  /// chose.
  Future<String> packTitle(String packKey) async {
    if (packKey.isEmpty) return '';
    if (packKey == dictionaryPackKey) return dictionaryPackTitle;
    if (packKey == starterPackKey) return starterPackTitle;
    if (packKey == myFavouritesPackKey) return myFavouritesPackTitle;
    if (packKey == customDictionaryPackKey) return customDictionaryTitle;
    final row = await _packs.packRow(packKey);
    return row?.title ?? '';
  }

  /// The pack's words.
  ///
  /// **The dictionary's words come from the dictionary, not from this
  /// table.** The dictionary is a read-only file of its own; the app's
  /// `entries` table holds the starter pack and whatever the user has
  /// imported, and putting 31,600 dictionary rows in it would put them in
  /// every backup as well.
  ///
  /// The dictionary's pool is **a sample, and the sample is bounded**. A
  /// deck of ten cards and a quiz of ten questions need a few dozen words,
  /// and reading 31,600 of them on every screen mount would be a second of
  /// waiting for nothing.
  ///
  /// **The derived pack's words come from the favourites table**, for the same
  /// reason the dictionary's do not come from this table: it has no rows
  /// anywhere. See [myFavourites].
  Future<List<VocabEntry>> entries(String packKey) async {
    if (packKey == myFavouritesPackKey) return myFavourites();
    if (packKey == dictionaryPackKey) {
      final engine = _dictionary;
      if (engine == null) return const <VocabEntry>[];
      final heads = await engine.studyableEntries(
        limit: dictionaryStudyPoolSize,
        salt: _studySalt(),
      );
      return <VocabEntry>[for (final head in heads) _toVocabEntry(head)];
    }
    return _packs.entriesOf(packKey);
  }

  /// The pool the word-of-the-day card draws from.
  ///
  /// **The dictionary's card used to draw from every studyable headword**, and
  /// the user's ruling after seeing it on the phone was that it must draw from
  /// the curated set. The entry it produced was «creating by removal» — a
  /// phrase, and a gloss rather than a word.
  ///
  /// The curated set is therefore narrower than the study surface:
  ///
  /// * a **single token**, so a phrase cannot be the word of the day;
  /// * **letters only at the start and no digits**, so `44th`, `1` and `7 Up`
  ///   are not words of the day;
  /// * **lowercase at the start**, which is what removes the names that
  ///   survived the proper-noun rule (`Aaron`, `Abadan`, `Italian`) — the
  ///   dictionary marks most names, and not all of them;
  /// * **an Arabic sense**, because the card's button opens a meaning and a
  ///   word with no meaning would open an empty screen;
  /// * no affix and no proper noun — [StudyFilter]'s own rules.
  ///
  /// **The other packs are not filtered.** A starter pack and the user's own
  /// dictionary are curated by construction, and a user who typed «my
  /// pleasure» as a word means it. The rule above is about the 31,600-entry
  /// dataset, not about the words a person chose.
  ///
  /// **A separate read from [entries]**, and not a filter over it. The
  /// dictionary's study pool is a hash-ordered sample of 400; filtering that
  /// sample in Dart would leave a different-sized pool every day and would
  /// eventually deal the same word twice in a week. The store answers the
  /// question in SQL, over the whole file.
  ///
  /// **The pool is stable, and the calendar does the rotating.** The card
  /// rotates through the pool with `WordOfTheDay.pick`, which already advances
  /// by one entry per day. Salting the pool by the day as well changed both the
  /// pool and the position every midnight, so the card jumped unpredictably,
  /// repeating some words and skipping others. A fixed salt keeps the pool the
  /// same and lets the daily index be a real rotation through it.
  Future<List<VocabEntry>> wordOfTheDayPool(String packKey) async {
    if (packKey != dictionaryPackKey) return entries(packKey);
    final engine = _dictionary;
    if (engine == null) return const <VocabEntry>[];
    final heads = await engine.wordOfTheDayEntries(
      limit: dictionaryStudyPoolSize,
      // Stable on purpose: `WordOfTheDay.pick` is the day's rotation.
      salt: 0,
    );
    return <VocabEntry>[for (final head in heads) _toVocabEntry(head)];
  }

  /// Every word the user has typed, in the order they typed them.
  Future<List<VocabEntry>> customWords() =>
      _packs.entriesOf(customDictionaryPackKey);

  /// Adds one word to the user's own dictionary.
  ///
  /// **Both fields are required, and an empty one is refused here as well as
  /// on the screen.** The screen disables nothing and validates on save, so
  /// this is the layer that makes the rule true even if a caller forgets it;
  /// the user's brief is explicit: *«عندنا يضيف المستخدم كلمة كلمة دون معنى او
  /// معنى دون كلمة يرفض الحفظ»*.
  ///
  /// **A duplicate is refused rather than merged.** The same English word with
  /// two meanings would be two entries the quiz asks as one word twice, and
  /// this dictionary is for the meaning the user's curriculum wants — one word,
  /// one meaning. The comparison is [normaliseCustomTerm], so `Serendipity`
  /// and `serendipity` are the same word.
  ///
  /// The whole write is one transaction: the pack row, the entry, and the
  /// count. A failure part-way leaves the dictionary exactly as it was.
  Future<VocabEntry> addCustomWord({
    required String term,
    required String meaning,
  }) async {
    final word = cleanCustomTerm(term);
    final definition = meaning.trim();
    if (word.isEmpty) {
      throw const CustomDictionaryException('اكتب الكلمة أولاً.');
    }
    if (definition.isEmpty) {
      throw const CustomDictionaryException('اكتب معنى الكلمة أولاً.');
    }
    if (word.length > customWordMaxLength) {
      throw const CustomDictionaryException(
          'الكلمة أطول من الحد المسموح به.');
    }
    if (definition.length > customMeaningMaxLength) {
      throw const CustomDictionaryException(
          'المعنى أطول من 500 حرف.');
    }
    final key = normaliseCustomTerm(word);
    final entry = customEntry(term: word, meaning: definition);
    late VocabEntry stored;
    await _db.transaction((txn) async {
      final existing =
          await _packs.entriesOf(customDictionaryPackKey, executor: txn);
      if (existing.any((row) => normaliseCustomTerm(row.term) == key)) {
        throw const CustomDictionaryException(
            'هذه الكلمة موجودة في قاموسك بالفعل.');
      }
      // **A digest collision must not overwrite an existing word.**
      // `customEntryId` is a 24-bit digest, so two different terms can share an
      // id; `insertEntry` aborts on a duplicate primary key, which would make
      // adding the second word fail. The earlier word keeps its id and the new
      // one gets a deterministic suffix until the id is free.
      final ids = existing.map((row) => row.id).toSet();
      stored = entry;
      if (ids.contains(stored.id)) {
        for (var suffix = 2;; suffix++) {
          final candidate = '${entry.id}-$suffix';
          if (!ids.contains(candidate)) {
            stored = entry.copyWith(id: candidate);
            break;
          }
        }
      }
      await _packs.insertPackRow(
        PackSummary(
          packKey: customDictionaryPackKey,
          title: customDictionaryTitle,
          sourceLanguage: 'en',
          targetLanguage: 'ar',
          entryCount: existing.length + 1,
          // **Not bundled**, and that flag is what the backup uses to decide a
          // pack is the user's data. The pack list hides its delete control by
          // key, not by this flag; see `more_screen.dart`.
          isBundled: false,
          importedAt: _clock(),
        ),
        executor: txn,
      );
      await _packs.insertEntry(
        customDictionaryPackKey,
        stored,
        sortIndex: await _packs.nextSortIndex(customDictionaryPackKey,
            executor: txn),
        executor: txn,
      );
      await _packs.refreshEntryCount(customDictionaryPackKey, executor: txn);
    });
    return stored;
  }

  /// Removes one word from the user's own dictionary.
  ///
  /// **The word's favourite and its progress go with it.** Neither table has a
  /// foreign key onto `entries` (on purpose — see `database.dart`), so nothing
  /// removes them automatically. A favourite row left behind would be a row
  /// «مفضلتي» can never resolve and would silently drop; a progress row left
  /// behind would be history for a word that no longer exists. Progress for a
  /// custom word that is deleted and typed again returns, because the id is
  /// stable — which is the one case where keeping a row would have been
  /// defensible, and it is not: the user deleted the word.
  Future<void> deleteCustomWord(String entryId) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'favorites',
        where: 'pack_key = ? AND entry_id = ?',
        whereArgs: <Object?>[customDictionaryPackKey, entryId],
      );
      await txn.delete(
        'word_progress',
        where: 'pack_key = ? AND entry_id = ?',
        whereArgs: <Object?>[customDictionaryPackKey, entryId],
      );
      await _packs.deleteEntry(customDictionaryPackKey, entryId, executor: txn);
      await _packs.refreshEntryCount(customDictionaryPackKey, executor: txn);
    });
  }

  /// The salt that makes the dictionary's pool stable within a day.
  ///
  /// **Days since the epoch, so the order is the same all day and different
  /// tomorrow.** A pool that changed on every read would make the word of the
  /// day change within the day, and a pool that never changed would deal the
  /// same words for ever.
  int _studySalt() {
    final now = _clock();
    return now.difference(DateTime.utc(2000)).inHours ~/ 24;
  }

  /// A dictionary headword as an entry the app's study surfaces can use.
  VocabEntry _toVocabEntry(DictionaryEntry head) {
    final arabic = <String>[
      for (final sense in head.senses)
        if (sense.arabic != null && sense.arabic!.trim().isNotEmpty)
          sense.arabic!,
    ];
    final glosses = <String>[
      for (final sense in head.senses)
        if (sense.gloss != null && sense.gloss!.trim().isNotEmpty) sense.gloss!,
    ];
    return VocabEntry(
      // **The namespaced id**, so the two packs' favourites cannot collide.
      id: dictionaryEntryId(head.norm),
      term: head.word,
      translations: arabic,
      note: glosses.isEmpty ? '' : glosses.first,
      phonetic: head.ipa ?? '',
      partOfSpeech: head.senses.isEmpty ? '' : (head.senses.first.pos ?? ''),
      examples: <String>[
        for (final sense in head.senses) ...sense.examples,
      ],
    );
  }

  /// Makes sure the dictionary has a row in `packs`.
  ///
  /// **A row and no entries.** The `favorites` table's foreign key points at
  /// `packs(pack_key)`, so a favourite for a dictionary word needs the pack to
  /// exist — and the pack carries no entries, which is what keeps 31,600
  /// dictionary rows out of every backup.
  Future<void> ensureDictionaryPack() async {
    await _packs.insertPackRow(
      PackSummary(
        packKey: dictionaryPackKey,
        title: dictionaryPackTitle,
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entryCount: dictionaryEntryCount,
        isBundled: true,
        importedAt: _clock(),
      ),
    );
  }

  /// **THE DERIVATION.** Every word the user has starred, in either integrated
  /// pack, as one pack's worth of entries.
  ///
  /// **Derived, never stored.** There is no row for this pack in `packs`, no
  /// rows for it in `entries`, and no rows for it in `favorites`: the contents
  /// are computed from the favourites table every time the pack list is read.
  /// So it cannot drift from the favourites, and it cannot be deleted or
  /// imported — there is nothing to delete and nothing to import.
  ///
  /// **The two sources are different places, and each favourite is resolved
  /// against the one that owns it:**
  ///
  /// * a favourite filed under a stored pack's key is resolved against that
  ///   pack's rows in `entries`, **in the pack's own `sort_index` order** —
  ///   the same order the favourites list and the search results use;
  /// * a favourite filed under the dictionary's key is resolved through the
  ///   **dictionary engine**, because the dictionary's words are in a
  ///   read-only file of their own and not in this database at all.
  ///
  /// **A favourite whose word cannot be resolved is dropped, not guessed.** A
  /// word the user saved and then deleted from its pack is still a row in
  /// `favorites` — there is no foreign key onto `entries`, on purpose — and
  /// the derived pack has no entry to show for it. The same is true of a
  /// dictionary favourite while the dictionary's copy is still landing: the
  /// engine is not there yet, so the word cannot be read, so it is not in the
  /// pack. A pack of entries it cannot describe would be a lie.
  ///
  /// **The ids are namespaced and stable.** Each entry carries
  /// [myFavouritesEntryId]'s result, which is
  /// `myfav:<sourcePackKey>:<sourceEntryId>` for the integrated packs (a pack
  /// key containing a colon is percent-escaped), so the same favourite
  /// produces the same id on every derivation — the progress recorded against
  /// it survives a rebuild — and two packs holding the same English word
  /// produce two different entries under two different ids.
  ///
  /// **The order is the favourites table's own**, because the table is asked
  /// for it rather than assumed: the derived pack has to read the same on
  /// every derivation or the reference images taken of it would move.
  Future<List<VocabEntry>> myFavourites() async {
    final rows = await _favorites.allFavorites();
    if (rows.isEmpty) return const <VocabEntry>[];
    return _resolveFavourites(rows, namespaced: true);
  }

  /// Turns favourite rows into entries, resolving each against its own source.
  ///
  /// **One place, because the derived pack and the favourites list must agree
  /// about the same truth.** The derived pack is "every saved word"; the
  /// favourites list is "the saved words of this pack". If the two resolved
  /// their words differently they would be two answers to one question, and
  /// the user would see a word in one and not the other.
  ///
  /// **[namespaced] is the difference between the two views, and it is only the
  /// id.** The derived pack's entries carry [myFavouritesEntryId]'s result, so
  /// the same word can be in the derived pack twice — once from each source —
  /// and the progress recorded against it survives a rebuild. The favourites
  /// list's entries carry **the pack's own ids**, because that list removes a
  /// word by writing `(pack_key, entry_id)` and the row it has to write is the
  /// pack's own.
  Future<List<VocabEntry>> _resolveFavourites(
    List<({String packKey, String entryId})> rows, {
    bool namespaced = false,
  }) async {
    if (rows.isEmpty) return const <VocabEntry>[];

    // Split by the source that owns each row.
    final stored = <String, List<String>>{};
    final dictionaryNorms = <String>[];
    for (final row in rows) {
      if (row.packKey == dictionaryPackKey) {
        final norm = dictionaryNormFromEntryId(row.entryId);
        if (norm == null) continue;
        dictionaryNorms.add(norm);
        continue;
      }
      (stored[row.packKey] ??= <String>[]).add(row.entryId);
    }

    final entries = <VocabEntry>[];

    // **The stored packs, in the pack's own order.** The loop walks the pack's
    // entries and tests membership rather than walking the id set, because
    // that is what puts the words in `sort_index` order — the order a search
    // result, the favourites list and the flashcards deck all use.
    final storedKeys = stored.keys.toList()..sort();
    for (final packKey in storedKeys) {
      final wanted = stored[packKey]!.toSet();
      if (wanted.isEmpty) continue;
      final all = await _packs.entriesOf(packKey);
      for (final entry in all) {
        if (!wanted.contains(entry.id)) continue;
        entries.add(namespaced
            ? entry.copyWith(id: myFavouritesEntryId(packKey, entry.id))
            : entry);
      }
    }

    // **The dictionary, through its own engine.** One batched read for every
    // saved dictionary word, not one per word, and the answers are keyed by
    // the norm rather than by position — a norm that is not a headword is
    // simply absent from the answer.
    final engine = _dictionary;
    if (engine != null && dictionaryNorms.isNotEmpty) {
      final heads = await engine.entriesByNorms(
        dictionaryNorms,
        // **With the examples**, so a saved dictionary word opens with the
        // same entry the dictionary's own word screen shows.
        withExamples: true,
      );
      final byNorm = <String, DictionaryEntry>{
        for (final head in heads) head.norm: head,
      };
      for (final norm in dictionaryNorms) {
        final head = byNorm[norm];
        if (head == null) continue;
        final entryId = dictionaryEntryId(norm);
        final entry = _toVocabEntry(head);
        entries.add(namespaced
            ? entry.copyWith(id: myFavouritesEntryId(dictionaryPackKey, entryId))
            : entry);
      }
    }

    return entries;
  }

  /// Every saved word, with the pack it was saved from.
  ///
  /// **One read of the whole favourites table.** These rows are the only place
  /// the answer to "where does this word really live?" can be got right, and
  /// three questions ask it — the favourites, the progress and the statistics —
  /// so it is read once per question and not once per word.
  Future<List<({String packKey, String entryId})>> _favouriteSources() async =>
      _favorites.allFavorites();

  /// The source of every derived entry, keyed by the derived entry's id.
  ///
  /// **Found by recomputing the id, never by parsing it.** The derived id is
  /// built by [myFavouritesEntryId], which escapes a colon in the source pack
  /// key, and the source entry id carries colons of its own (`dict:abandon`).
  /// Recomputing it from the favourites table is exact: those rows are the only
  /// place the answer can be got right, whatever an imported pack key contains.
  ///
  /// **One map, every entry.** A caller that needs the source of many derived
  /// entries — the statistics read every one of them — pays for one query
  /// rather than one query per entry.
  Future<Map<String, ({String packKey, String entryId})>> _derivedSources() async {
    final rows = await _favouriteSources();
    return <String, ({String packKey, String entryId})>{
      for (final row in rows) myFavouritesEntryId(row.packKey, row.entryId): row,
    };
  }

  /// The saved word behind a derived pack's entry id, or null.
  ///
  /// **Found by recomputing the id, never by parsing it** — see
  /// [_derivedSources], which is where the recomputation happens.
  ///
  /// This is what makes the derived pack **a second view of the same truth**
  /// rather than a copy of it: saving or unsaving through the derived pack
  /// writes the row it really belongs to, in the pack it really belongs to —
  /// and so does an answer given about it.
  Future<({String packKey, String entryId})?> _sourceOfDerivedEntry(
    String derivedEntryId,
  ) async {
    final sources = await _derivedSources();
    return sources[derivedEntryId];
  }

  /// Looks the pack up, then hands the comparison to `SearchMatcher`.
  ///
  /// The matching rule itself lives in `lib/domain/search_matcher.dart` and is
  /// not restated here: two copies of a normalisation rule is how a bidi mark
  /// ends up stripped on one path and not the other.
  ///
  /// **The derived pack is searched through its own entries**, because it has
  /// no rows in `entries` to search — the same reason [entries] resolves it
  /// through the favourites.
  Future<List<VocabEntry>> search({
    required String packKey,
    required String query,
  }) async {
    if (packKey == myFavouritesPackKey) {
      return SearchMatcher.filter(await myFavourites(), query);
    }
    if (packKey == dictionaryPackKey) {
      return _searchDictionary(query);
    }
    return SearchMatcher.filter(await _packs.entriesOf(packKey), query);
  }

  /// Searches the dictionary through its own engine, in the same bands the
  /// dictionary screen uses.
  ///
  /// **The dictionary has no rows in `entries`**, so the generic search path
  /// used to return an empty list for every query. `_searchDictionary` mirrors
  /// `DictionarySearchController`'s routing: Arabic queries ask
  /// `searchArabic`, English queries try the exact/stem lookup and the prefix
  /// band, then fall back to definition text and finally spelling suggestions
  /// only when nothing has answered yet. Results are deduplicated by norm so a
  /// word reached by more than one band is shown once.
  Future<List<VocabEntry>> _searchDictionary(String query) async {
    final engine = _dictionary;
    final trimmed = query.trim();
    if (engine == null || trimmed.isEmpty) return const <VocabEntry>[];
    final entries = <VocabEntry>[];
    final seen = <String>{};
    void add(DictionaryEntry head) {
      if (!seen.add(head.norm)) return;
      entries.add(_toVocabEntry(head));
    }

    if (_queryWritesArabic(trimmed)) {
      for (final hit in await engine.searchArabic(trimmed)) {
        add(hit.entry);
      }
      return entries;
    }

    final lookup = await engine.lookupEnglish(trimmed);
    if (lookup is ExactWord) {
      add(lookup.entry);
    } else if (lookup is StemSuggestion) {
      add(lookup.entry);
    }
    for (final entry in await engine.searchEnglishPrefix(trimmed)) {
      add(entry);
    }
    if (entries.isEmpty) {
      for (final entry in await engine.searchEnglishText(trimmed)) {
        add(entry);
      }
    }
    if (entries.isEmpty) {
      final near = await engine.spellingSuggestions(trimmed);
      for (final suggestion in near.suggestions) {
        add(suggestion.entry);
      }
    }
    return entries;
  }

  /// Whether [value] carries an Arabic letter, using the same Unicode blocks
  /// as `DictionarySearchController`.
  static bool _queryWritesArabic(String value) => value.runes.any(
        (rune) =>
            (rune >= 0x0600 && rune <= 0x06FF) ||
            (rune >= 0x0750 && rune <= 0x077F) ||
            (rune >= 0x08A0 && rune <= 0x08FF),
      );

  Future<VocabPack> importPack(String jsonText) async {
    // Decode first: a bad file must never reach the database, so a failed
    // import leaves the previous state exactly as it was.
    final pack = PackCodec.decodePack(jsonText);
    _refuseReservedKey(pack.packId);
    await _packs.insertPack(pack, isBundled: false, importedAt: _clock());
    return pack;
  }

  /// Refuses a stored pack that claims a reserved key.
  ///
  /// **The key is reserved, and a reservation that can be claimed is not a
  /// reservation.** The derived pack has no row of its own, so an imported
  /// pack that took its key would appear in the pack list *twice* — once as
  /// the user's own favourites and once as somebody's dataset — and the two
  /// would be told apart by nothing at all.
  ///
  /// **The user's own dictionary is reserved against pack files and allowed in
  /// backups**, and the distinction is the whole reason [fromBackup] exists. A
  /// `.json` pack claiming `my_dictionary` would install somebody else's
  /// dataset under the name of the user's own words. A backup is a snapshot of
  /// a device — the custom dictionary is part of that snapshot, and refusing it
  /// would make the one pack the user created by hand the one pack a restore
  /// cannot bring back.
  ///
  /// **The two built-in packs are reserved too.** A `.json` file may not claim
  /// `english_ar_v1` or `dictionary_en_ar`: both are installed by the app, and
  /// a file using either key would pretend to be shipped data or replace the
  /// built-in row. The starter set is allowed in a backup (so it can be
  /// restored as bundled), but the dictionary is never part of a backup and is
  /// refused there as well as from pack files.
  ///
  /// **Checked before anything is written**, so a refused import leaves the
  /// device exactly as it was.
  void _refuseReservedKey(String packId, {bool fromBackup = false}) {
    if (packId == myFavouritesPackKey) {
      throw const PackDecodeException(
          'This file claims the reserved pack id "my_favourites", which belongs '
          'to "My favourites" and cannot be imported.');
    }
    if (packId == dictionaryPackKey) {
      throw PackDecodeException(
          fromBackup
              ? 'This backup claims the reserved pack id "$dictionaryPackKey", '
                  'which belongs to the built-in dictionary. The dictionary is '
                  'reference data and is never carried in a backup.'
              : 'This file claims the reserved pack id "$dictionaryPackKey", '
                  'which belongs to the built-in dictionary and cannot be '
                  'imported as a pack.');
    }
    if (!fromBackup && packId == customDictionaryPackKey) {
      throw const PackDecodeException(
          'This file claims the reserved pack id "my_dictionary", which belongs '
          'to the dictionary you wrote yourself and cannot be imported as a '
          'pack.');
    }
    if (!fromBackup && packId == starterPackKey) {
      throw const PackDecodeException(
          'This file claims the reserved pack id "english_ar_v1", which belongs '
          'to the starter set that ships with the app and cannot be imported as '
          'a pack.');
    }
  }

  Future<String> exportPackJson(String packKey) async {
    if (packKey == dictionaryPackKey) {
      // **The dictionary is reference data and is not exportable.** A backup
      // carries the user's favourites, never 25 MB of dictionary.
      throw PackDecodeException(
        'The dictionary is reference data and is not exported. It ships with '
        'the app and is installed on first launch.',
      );
    }
    if (packKey == myFavouritesPackKey) {
      // **The derived pack is not exportable either, and for the mirror
      // reason.** It is not a dataset on the device: it is computed from the
      // favourites, and the favourites are already in the backup. Exporting it
      // would put a copy of the user's own curation into a file that is
      // already carrying it.
      throw const PackDecodeException(
        '"My favourites" is computed from the words you save, and those words '
        'are already in the backup. It is not exported as a pack.');
    }
    if (packKey == customDictionaryPackKey) {
      // **The user's own dictionary is a stored pack but still not a pack
      // file.** `importPack` refuses "my_dictionary" as a reserved key, so
      // exporting it would write a file this same app can never import again.
      // Its words already travel in the backup, under their own key.
      throw const PackDecodeException(
        'Your own dictionary is not exported as a pack file: "my_dictionary" '
        'is reserved and cannot be imported again. Export a backup instead to '
        'carry your words.');
    }
    final pack = await _packs.getPack(packKey);
    if (pack == null) {
      throw PackDecodeException('No vocabulary pack named "$packKey" is installed.');
    }
    return PackCodec.encodePack(pack);
  }

  Future<void> deletePack(String packKey) async {
    // **The derived pack is not deletable, and the reason is that it is not
    // there.** It has no row in `packs` and no rows in `entries`, so a delete
    // would find nothing to delete — and it would take the user's own saved
    // words with it, because those rows are filed under the packs they came
    // from. A pack that fills itself from the user's favourites cannot be
    // emptied by deleting a row that was never there.
    if (packKey == myFavouritesPackKey) {
      throw const PackDecodeException(
          '"My favourites" is filled and emptied by the words you save, so it '
          'cannot be deleted. Unsave the words instead.');
    }
    // **Defense in depth for the packs the app owns.** The UI hides the delete
    // control for bundled rows, but the repository is the layer that must not
    // let a caller delete reference data or a user-authored dictionary by
    // mistake; deleting the dictionary row would also cascade its favourites,
    // and deleting the custom dictionary would take every word the user typed.
    if (packKey == dictionaryPackKey) {
      throw const PackDecodeException(
          'The built-in dictionary cannot be deleted. It ships with the app.');
    }
    if (packKey == starterPackKey) {
      throw const PackDecodeException(
          'The starter set is bundled with the app and cannot be deleted.');
    }
    if (packKey == customDictionaryPackKey) {
      throw const PackDecodeException(
          '"My dictionary" holds the words you wrote yourself, so the pack '
          'cannot be deleted. Delete individual words instead.');
    }
    await _packs.deletePack(packKey);
  }

  /// Saves or removes one word, per [isFavorite].
  ///
  /// Sets the state rather than inverting it; see
  /// [FavoriteDao.toggle] for why that is the shape worth having.
  ///
  /// **The derived pack writes the row it really belongs to.** A word in the
  /// derived pack is a view of a word in a real pack, so saving or unsaving it
  /// through the derived pack writes the `favorites` row under *that* pack's
  /// key — and the derived pack, which is computed from those rows, changes
  /// with it. That is what makes it a second view of the same truth rather
  /// than a copy of it.
  Future<void> setFavorite({
    required String packKey,
    required String entryId,
    required bool isFavorite,
  }) async {
    if (packKey != myFavouritesPackKey) {
      await _favorites.toggle(
        packKey: packKey,
        entryId: entryId,
        isFavorite: isFavorite,
      );
      return;
    }
    final source = await _sourceOfDerivedEntry(entryId);
    if (source == null) {
      // **Removing a word that is not saved is not an error.** The derived
      // pack holds only saved words, so this is a tap on a word that was
      // already unsaved — the same state the write would have produced.
      if (!isFavorite) return;
      // **Saving is impossible without a source**, and saying so is better than
      // writing a row under a key nobody owns. The id is not a favourite of any
      // pack, so there is no pack to file it under.
      throw StateError(
          'Cannot save "$entryId" through the derived pack: it is not a saved '
          'word of any pack, so there is no pack to file it under.');
    }
    await _favorites.toggle(
      packKey: source.packKey,
      entryId: source.entryId,
      isFavorite: isFavorite,
    );
  }

  /// Whether one word in [packKey] is saved.
  ///
  /// What the word detail screen's heart needs on opening, and the only reason
  /// [FavoriteDao] has a method beyond the two the favourites list itself uses.
  ///
  /// **The derived pack answers for the word it is a view of**, so the heart on
  /// a word reached through the derived pack is filled — the word *is* saved.
  Future<bool> isFavorite({
    required String packKey,
    required String entryId,
  }) async {
    if (packKey != myFavouritesPackKey) {
      return _favorites.isFavorite(packKey: packKey, entryId: entryId);
    }
    final source = await _sourceOfDerivedEntry(entryId);
    if (source == null) return false;
    return _favorites.isFavorite(
      packKey: source.packKey,
      entryId: source.entryId,
    );
  }

  /// Every saved word in [packKey], as entries, in the pack's own order.
  ///
  /// **Two round trips, and the second is skipped when there is nothing to
  /// resolve.** `favoritesIn` answers with ids; the entries themselves live in
  /// `entries`, which this repository already reads for search and for the home
  /// screen. Resolving here rather than joining in SQL keeps `FavoriteDao` from
  /// needing to know the `entries` table at all.
  ///
  /// The order is `sort_index` — the same order a search result and the
  /// flashcards deck use — because the loop walks [all] and tests membership,
  /// rather than walking the id set. A favourites list that ordered itself by
  /// `added_at` would be the only list in the app doing so.
  ///
  /// An empty pack key answers with nothing rather than querying for it, for the
  /// reason `HomeScreen._loadPack` gives: an empty key is `HomeShell`'s start-up
  /// window, not a missing pack, and asking would turn a normal frame into an
  /// error state.
  ///
  /// **The derived pack answers with every saved word**, in both packs — the
  /// same list the derived pack itself holds, so the two views of the truth
  /// cannot disagree.
  ///
  /// **And the dictionary answers with its own saved words**, resolved through
  /// the dictionary engine rather than through this database's `entries` table.
  /// It used to answer with nothing at all: the dictionary has no rows here, so
  /// the favourites list was empty for a user whose active pack was the
  /// dictionary — while the derived pack, which resolves the same rows against
  /// the right source, showed them. Two views of one truth must agree.
  Future<List<VocabEntry>> favorites(String packKey) async {
    if (packKey.isEmpty) return const <VocabEntry>[];
    if (packKey == myFavouritesPackKey) return myFavourites();
    final ids = await _favorites.favoritesIn(packKey);
    if (ids.isEmpty) return const <VocabEntry>[];
    return _resolveFavourites(<({String packKey, String entryId})>[
      for (final id in ids) (packKey: packKey, entryId: id),
    ]);
  }

  /// Installs the bundled asset on first launch, and after the user deletes it.
  /// Returns false when the pack is already present, so it is safe to call on
  /// every start.
  ///
  /// Deliberately does the work here rather than delegating to `PackSeeder`:
  /// `PackSeeder.seedIfMissing` stamps `DateTime.now()` internally and cannot be
  /// given this repository's [Clock], so seeding wrote a wall-clock timestamp
  /// while every other write honoured the injected one.
  Future<bool> seedBundledPack(String assetJson) async {
    // Decode first, same rule as [importPack]: a corrupt asset must never
    // reach the database.
    final pack = PackCodec.decodePack(assetJson);
    final existing = await _packs.listPacks();
    if (existing.any((summary) => summary.packKey == pack.packId)) return false;
    await _packs.insertPack(pack, isBundled: true, importedAt: _clock());
    return true;
  }

  /// Closes only the app's own database. The read-only dictionary handle is
  /// owned by the `DictionaryEngine`, and its `DictionaryController` closes it
  /// when the app is disposed; closing it here as well would make two owners
  /// and could close a test fixture another harness still uses.
  Future<void> close() => _db.close();

  /// Records one answer.
  ///
  /// **A word studied through the derived pack is recorded in the pack it came
  /// from.** The derived pack is a view of the words the user has saved, not a
  /// set of words of its own, so an answer given about one of them is an
  /// answer about the word in the pack that owns it — the same rule the
  /// favourites already follow, where a star toggled through the derived pack
  /// is written to the row the word really belongs to.
  ///
  /// **One word, one record.** A row filed under the derived pack's own key
  /// would be a *second* record of the same work: the statistics would count
  /// the word twice — once in the source pack's figures and once in the
  /// derived pack's — and the row would never reach a backup, because
  /// [exportBackupJson] walks the `packs` table and the derived pack has no
  /// row in it. Filed under the source pack, the answer is counted once and it
  /// travels with the pack that owns it.
  ///
  /// **An answer about a word that is no longer saved is not recorded at all.**
  /// The word has left the derived pack, so there is no pack to file it under
  /// and no record of it to add to. A row under the derived pack's key would
  /// be exactly the row this method exists to avoid.
  Future<void> recordAnswer({
    required String packKey,
    required String entryId,
    required bool wasCorrect,
  }) async {
    if (packKey != myFavouritesPackKey) {
      await _progress.record(
          packKey: packKey,
          entryId: entryId,
          wasCorrect: wasCorrect,
          at: _clock());
      return;
    }
    final source = await _sourceOfDerivedEntry(entryId);
    if (source == null) return;
    await _progress.record(
        packKey: source.packKey,
        entryId: source.entryId,
        wasCorrect: wasCorrect,
        at: _clock());
  }

  /// Writes the summary of one quiz session.
  ///
  /// **A session played in the derived pack is filed under the derived pack's
  /// key, and that is deliberate.** A session row carries a pack key and no
  /// entry id, so there is nothing to resolve: a quiz over the favourites may
  /// draw words from either integrated pack, and filing it under one of them
  /// would be a claim about words it never saw.
  ///
  /// **Nothing is lost by that choice.** The backup carries the whole session
  /// history — [exportBackupJson] reads the sessions with no pack filter, not
  /// one pack at a time — so a session played in the derived pack is exported,
  /// restored, and shown again on the derived pack's own statistics screen,
  /// where it is counted once.
  Future<int> finishSession({
    required String packKey,
    required DateTime startedAt,
    required int totalQuestions,
    required int correctCount,
  }) =>
      _sessions.insert(QuizSessionResult(
        packKey: packKey,
        startedAt: startedAt,
        totalQuestions: totalQuestions,
        correctCount: correctCount,
      ));

  /// The statistics for one pack.
  ///
  /// **The derived pack's figures are the source packs' rows, resolved.**
  ///
  /// The derived pack holds no progress rows of its own — every answer given
  /// about one of its words is filed in the pack the word came from, so that
  /// there is one record of what the user did with it — and so its figures are
  /// read from the packs its words live in. **Resolved, not added:** the rows
  /// filed under the derived pack's own key are never read, so a word cannot
  /// be counted twice, once from each side.
  ///
  /// **Which is what makes the two views agree.** The favourites list and the
  /// derived pack show the same words, one with the pack's own ids and one
  /// namespaced; the two statistics screens show the same words' progress for
  /// the same reason. Two views of one truth must agree.
  Future<StatsSummary> stats(String packKey) async {
    final progressRows = packKey == myFavouritesPackKey
        ? await _derivedProgressRows()
        : await _progress.allForPack(packKey);
    return StatsSummary(
      totalAttempts:
          progressRows.fold<int>(0, (sum, row) => sum + row.attempts),
      totalCorrect: progressRows.fold<int>(0, (sum, row) => sum + row.correct),
      wordsPracticed: progressRows.length,
      wordsMastered: progressRows.where((row) => row.isMastered).length,
      // Scoped to this pack like every other field here. Returning every
      // pack's sessions would put a foreign session under tiles that are all
      // counting this pack's words.
      recentSessions: await _sessions.recent(packKey: packKey),
    );
  }

  /// The derived pack's progress: the rows of the packs its words came from.
  ///
  /// **One query per source pack, not one per word.** The favourites rows say
  /// which pack owns which word; the progress rows are then read a pack at a
  /// time, exactly the way [exportBackupJson] reads them.
  ///
  /// **The rows filed under the derived pack's own key are not read.** They are
  /// the duplicates this resolution exists to prevent — an answer recorded
  /// twice, once in each place — and reading them here would count every such
  /// word twice in the accuracy ring, the mastery count and the "words
  /// practised" figure.
  ///
  /// **A saved word whose entry cannot be resolved is still counted.** The
  /// pack drops such a word — a dictionary word whose engine has not landed
  /// yet is not in the pack yet — but its progress row is a fact about the
  /// device, and the pack will show the word as soon as the engine arrives.
  /// The alternative is to derive the whole pack on every statistics read,
  /// which is a read of every source pack's entries for a number that is
  /// about rows.
  Future<List<WordProgress>> _derivedProgressRows() async {
    final sources = await _favouriteSources();
    if (sources.isEmpty) return const <WordProgress>[];
    final wanted = <String, Set<String>>{};
    for (final source in sources) {
      (wanted[source.packKey] ??= <String>{}).add(source.entryId);
    }
    final rows = <WordProgress>[];
    for (final entry in wanted.entries) {
      for (final progress in await _progress.allForPack(entry.key)) {
        if (entry.value.contains(progress.entryId)) rows.add(progress);
      }
    }
    return rows;
  }

  /// Clears a pack's progress AND its session history.
  ///
  /// Both halves are in one transaction so a failure mid-reset cannot leave a
  /// pack with zeroed word counts and a full "Recent sessions" list — which
  /// reads, to the user, exactly like Reset did nothing.
  ///
  /// **The derived pack clears the progress of its words, in the packs they
  /// came from.** Its figures are the source packs' rows (see [stats]), so a
  /// reset that only cleared the rows filed under the derived pack's own key
  /// would leave every number on the screen exactly as it was — a reset that
  /// reads, to the user, like Reset did nothing. The words it clears are the
  /// saved words, and no other: a word the user has not saved is not in the
  /// pack and keeps its progress in the pack it belongs to.
  ///
  /// **The favourites rows are read before the transaction opens**, because
  /// [FavoriteDao.allFavorites] takes no executor and a DAO call made without
  /// the transaction's handle does not fail — it *waits*, for the whole of the
  /// transaction's body. `docs/engineering-standards.md` §3.
  Future<int> resetProgress(String packKey) async {
    if (packKey != myFavouritesPackKey) {
      return _db.transaction<int>((txn) async {
        final cleared = await _progress.reset(packKey, executor: txn);
        await _sessions.deleteForPack(packKey, executor: txn);
        return cleared;
      });
    }
    final sources = await _favouriteSources();
    final wanted = <String, Set<String>>{};
    for (final source in sources) {
      (wanted[source.packKey] ??= <String>{}).add(source.entryId);
    }
    return _db.transaction<int>((txn) async {
      var cleared = 0;
      for (final entry in wanted.entries) {
        cleared +=
            await _progress.resetEntries(entry.key, entry.value, executor: txn);
      }
      await _sessions.deleteForPack(myFavouritesPackKey, executor: txn);
      return cleared;
    });
  }

  /// Everything on this device, as one JSON document: every pack with all of its
  /// entries, every word's progress, the session history, and **every word the
  /// user saved by hand.** This is the file a user saves to Drive or Dropbox, and
  /// the file [importBackupJson] reads back.
  ///
  /// **The saved words are in here because without them a restore was data loss.**
  /// `favorites.pack_key` carries `ON DELETE CASCADE` and [importBackupJson]
  /// deletes every `packs` row inside its transaction, so restoring a file that
  /// did not carry favourites wiped the user's whole list - silently, with no
  /// error and no test. `BackupDocument`'s own contract is that restoring it puts
  /// a new phone back where the old one was, and a curated list is part of where
  /// the old phone was. Pinned by `test/data/vocab_repository_test.dart` ->
  /// *a backup carries the user's favourites, and restores them*.
  ///
  /// **Every pack is walked separately on purpose.** `word_progress` and
  /// `favorites` are both keyed on `(pack_key, entry_id)`, so a backup has to
  /// gather one pack's rows at a time rather than assume there is a single active
  /// pack.
  ///
  /// **The derived "My Favourites" pack is not walked, and adds nothing to the
  /// file.** It has no row in `packs`, so the walk never reaches it — and it
  /// does not need to: its contents *are* the `favorites` rows below, filed
  /// under the packs the words came from. The backup document is therefore
  /// **exactly what it was before this pack existed**: same schema, same
  /// version, and no new pack key anywhere in it. The derived pack is rebuilt
  /// from the restored favourites, which is the whole point of deriving it.
  ///
  /// **And its progress is in the file, without the file knowing it was
  /// there.** An answer given about a word of the derived pack is filed in the
  /// pack that word came from — one word, one record — so it is one of the
  /// rows this walk already reads. That is what makes the progress of a
  /// favourites pack survive a restore: the walk visits the *source* pack, and
  /// the word's history is filed there.
  Future<String> exportBackupJson() async {
    final summaries = await _packs.listPacks();
    final packs = <VocabPack>[];
    final progress = <WordProgress>[];
    final favorites = <BackupFavorite>[];
    for (final summary in summaries) {
      // **The dictionary is not exported, and the reason is the ruling.** A
      // backup carries the user's favourites, never 25 MB of dictionary. The
      // dictionary's words live in a read-only file of their own and are not
      // in this table at all, so there is nothing to export — but its *row*
      // is, and a row exported as an empty pack would come back from a
      // restore as a pack of nothing, with its size and its title lost.
      if (summary.packKey == dictionaryPackKey) {
        progress.addAll(await _progress.allForPack(summary.packKey));
        for (final entryId in await _favorites.favoritesIn(summary.packKey)) {
          favorites.add(BackupFavorite(packKey: summary.packKey, entryId: entryId));
        }
        continue;
      }
      final pack = await _packs.getPack(summary.packKey);
      // A pack row whose entries have gone is skipped rather than exported as an
      // empty vocabulary list: it would restore as a real pack that cannot be
      // searched, quizzed or studied, and the current pack codec rejects an
      // empty pack anyway. Its progress and favourites are skipped with it so
      // the file never contains rows naming a pack it does not carry, which
      // `BackupCodec.decode` refuses as orphans.
      if (pack == null || pack.entries.isEmpty) continue;
      packs.add(pack);
      progress.addAll(await _progress.allForPack(summary.packKey));
      for (final entryId in await _favorites.favoritesIn(summary.packKey)) {
        favorites.add(BackupFavorite(packKey: summary.packKey, entryId: entryId));
      }
    }
    // **Sessions are filtered to packs this file actually carries**, plus the
    // dictionary and derived favourites keys, which are legitimate without a
    // pack object of their own. A session belonging to a skipped empty pack (or
    // a stale row from a deleted pack) would decode as an orphan and make the
    // whole backup unrestorable.
    final allowedSessionKeys = <String>{
      for (final pack in packs) pack.packId,
      dictionaryPackKey,
      myFavouritesPackKey,
    };
    final recentSessions = await _sessions.recent(limit: 1000);
    final sessions = <QuizSessionResult>[
      for (final session in recentSessions)
        if (allowedSessionKeys.contains(session.packKey)) session,
    ];
    // **Settings are backed up with the same strictness they are decoded
    // with.** Only a known, valid theme value is written; a corrupted or
    // future row is omitted rather than producing a file the app itself would
    // refuse to restore.
    final storedTheme = await _settings.read(themeModeSettingKey);
    final settings = <String, String>{
      if (storedTheme != null && themeModeSettingValues.contains(storedTheme))
        themeModeSettingKey: storedTheme,
    };
    return BackupCodec.encode(BackupDocument(
      exportedAt: _clock(),
      packs: packs,
      progress: progress,
      favorites: favorites,
      // Capped, deliberately: a year of daily quizzes is a few hundred rows and
      // the file is meant to be readable by a person. There is no screen in the
      // app that would notice the difference.
      sessions: sessions,
      settings: settings,
    ));
  }

  /// Replaces packs, progress, and sessions in a single transaction, returning
  /// how many packs were restored. A failure part-way leaves the device exactly
  /// as it was.
  ///
  /// The document is decoded **before** the transaction opens, so a rejected
  /// file never reaches the database at all — the same ordering
  /// [importPack] uses, and for the same reason.
  ///
  /// **CRITICAL: every DAO call inside the transaction receives `executor: txn`,
  /// and there are TWELVE of them.** A call made without the transaction's handle
  /// does not fail fast — **it waits**, with no exception, no log line and no
  /// timeout message you wrote. `docs/engineering-standards.md` §3, and the
  /// mechanism is read out of `sqflite_common-2.5.14` rather than recalled:
  ///
  /// * `transaction()` (`:894-902`) wraps its whole body in `txnWriteSynchronized`,
  ///   which takes `_rawLock` — a **Dart-side non-reentrant `Lock`** declared at
  ///   `:496`.
  /// * `txnSynchronized` (`:549-592`) runs straight through when it is handed
  ///   the transaction, and otherwise queues on `_rawLock.synchronized(…)`. Its
  ///   own comment reads *"synchronized call to the database / not re-entrant"*.
  /// * after `utils.lockWarningDuration` — 10 s, `constant.dart:174` —
  ///   `utils.dart:43-49` prints `Warning database has been locked … Make sure
  ///   you always use the transaction object for database operations during a
  ///   transaction`.
  /// * `sqflite_common_ffi-2.4.4/lib/src/sqflite_ffi_impl.dart:275-315` queues
  ///   them on the FFI side as well: `handleTransactionId`, *"If a transaction is
  ///   in progress and we are not in it, queue for later"*.
  ///
  /// **It is the same `Database` object, not a second connection, and this has
  /// nothing to do with a SQLite file lock.** `:423` opens with `BEGIN IMMEDIATE`
  /// rather than a deferred `BEGIN`, and the block is not data-dependent: the
  /// first call inside the transaction blocks whether it reads or writes and
  /// whether the table is empty. (Both of those were the wrong story in the first
  /// version of this comment.)
  ///
  /// The original eight, and why each one is easy to forget:
  ///
  /// | # | Call | Easy to forget because |
  /// |---|---|---|
  /// | 1 | `_packs.listPacks(executor: txn)` | — |
  /// | 2 | `_progress.reset(..., executor: txn)` | already had the parameter from Task 7 |
  /// | 3 | `_sessions.deleteForPack(..., executor: txn)` | already had it from Task 7 |
  /// | 4 | `_packs.deletePack(..., executor: txn)` | `PackDao` had no `executor` on any method until this task |
  /// | 5 | `_packs.insertPack(..., executor: txn)` | same |
  /// | 6 | `_favorites.replace(..., executor: txn)` | `FavoriteDao` had no `executor` at all until Task 14's fix round added favourites to the backup |
  /// | 7 | `_progress.replace(..., executor: txn)` | written by this task, in the same loop |
  /// | 8 | `_sessions.insert(..., executor: txn)` | same |
  ///
  /// **And three more, added with the derived pack and the dictionary
  /// cleanup on restore, for the same reason.**
  ///
  /// The derived pack has **no row in `packs`**, so the loop over the stored
  /// packs never reaches it — and a restore that leaves its rows behind would
  /// leave a pack whose contents had just been replaced by somebody else's
  /// device's contents, carrying progress and sessions that belonged to a
  /// different set of words. A restore replaces everything; the derived pack's
  /// own rows are part of "everything". The dictionary row is kept rather than
  /// deleted, so its favourites do not cascade and must be cleared explicitly.
  ///
  /// | # | Call | Easy to forget because |
  /// |---|---|---|
  /// | 9 | `_progress.reset(myFavouritesPackKey, executor: txn)` | the pack has no row, so nothing in the loop above mentions it |
  /// | 10 | `_sessions.deleteForPack(myFavouritesPackKey, executor: txn)` | same |
  /// | 11 | `_favorites.clear(dictionaryPackKey, executor: txn)` | the dictionary's row is kept, so its delete cannot cascade |
  /// | 12 | `_settings.delete` / `_settings.write` for `theme_mode`, `executor: txn` | either one runs on every restore, and the settings table is easy to forget because it was added after the rest of the backup |
  ///
  /// Because the failure mode is a hang and not an error, a missing argument is
  /// invisible to CI. `test/data/vocab_repository_test.dart` → *restore completes
  /// inside five seconds* is the guard: it bounds the future with
  /// `.timeout(Duration(seconds: 5))`, so the regression surfaces as a red test.
  /// **Its fixture carries a saved word, a progress row, a session, the
  /// dictionary row and a stored theme on purpose** — site 6 is only *reached*
  /// when the file holds a favourite, site 11 only when the device carries the
  /// dictionary row, and site 12 is reached through the theme setting (the
  /// fixture sets one so the write branch runs), so without them the guard would
  /// look complete while reaching fewer than twelve.
  Future<int> importBackupJson(String jsonText) async {
    final backup = BackupCodec.decode(jsonText);
    // **The reserved key is checked before the transaction opens**, so a file
    // that claims it is refused without the device being touched at all. A
    // stored pack under the derived pack's key would put two packs with the
    // same key in the pack list — one of them the user's own favourites.
    for (final pack in backup.packs) {
      _refuseReservedKey(pack.packId, fromBackup: true);
    }
    await _db.transaction((txn) async {
      // **A LANDMINE, and this comment is the only thing standing in front of
      // it.** Sites 2 and 3 below look redundant: `PackDao.deletePack` already
      // deletes `word_progress` and `quiz_sessions` for the pack
      // (`pack_dao.dart:123-126`), so a "simplification" that drops the two
      // explicit deletes is *semantically* correct and *silently* drops them
      // from the executor guard — sites 2 and 3 are no longer exercised for
      // ordinary packs, nothing fails, and `test/data/vocab_repository_test.dart`'s
      // executor guard stops proving anything about them. Kept, and asserted on,
      // so that "it was redundant" is a reading of this comment rather than a
      // change somebody makes.
      for (final summary in await _packs.listPacks(executor: txn)) {
        // **The dictionary's row survives a restore.** It is not in the
        // backup - the dictionary is reference data and is never exported -
        // so deleting it here would leave the device with no dictionary pack
        // at all. The row itself stays, but the restorable data filed under
        // its key is replaced just like every other pack's: stale progress,
        // sessions and favourites from this device must not survive a restore
        // of a backup that does not contain them. The favourites are cleared
        // explicitly because the kept row's delete cannot cascade. The backup's
        // own dictionary favourites are reinserted in the favourites loop below.
        if (summary.packKey == dictionaryPackKey) {
          await _progress.reset(summary.packKey, executor: txn);
          await _sessions.deleteForPack(summary.packKey, executor: txn);
          await _favorites.clear(summary.packKey, executor: txn);
          continue;
        }
        await _progress.reset(summary.packKey, executor: txn);
        await _sessions.deleteForPack(summary.packKey, executor: txn);
        await _packs.deletePack(summary.packKey, executor: txn);
      }
      // **The derived pack's own rows go too**, for the reason the table above
      // gives: it has no row in `packs`, so the loop above never reaches it,
      // and a restore that left them behind would carry the previous device's
      // progress and sessions into a pack whose contents are about to be
      // somebody else's.
      //
      // **The sessions are the half that still matters.** A quiz played in the
      // derived pack is filed under the derived pack's own key — a session row
      // carries a pack key and no entry id, so there is nothing to resolve it
      // to — and those rows are in the backup, so they are put back below.
      //
      // **The progress rows are the half that is now empty**, and the reset is
      // kept anyway: an answer given through the derived pack is filed in the
      // pack the word came from, so a row under this key can only be a
      // duplicate left by an earlier version of the app, and a restore that
      // left one behind would count that word twice.
      await _progress.reset(myFavouritesPackKey, executor: txn);
      await _sessions.deleteForPack(myFavouritesPackKey, executor: txn);
      for (final pack in backup.packs) {
        await _packs.insertPack(pack,
            // The starter set is still the app's bundled pack after a restore;
            // every other pack in a backup came from the user or a file.
            isBundled: pack.packId == starterPackKey,
            importedAt: _clock(),
            executor: txn);
      }
      // Immediately after the packs, and before the other two loops, because
      // `favorites.pack_key` is a foreign key onto `packs(pack_key)`: a saved
      // word written before its pack exists is rejected by SQLite, which would
      // roll the whole restore back with a raw constraint error rather than a
      // sentence.
      for (final favorite in backup.favorites) {
        await _favorites.replace(favorite, addedAt: _clock(), executor: txn);
      }
      for (final row in backup.progress) {
        await _progress.replace(row, executor: txn);
      }
      for (final session in backup.sessions) {
        await _sessions.insert(session, executor: txn);
      }
      // **The theme is part of the restored state, and restoring it replaces
      // the device's choice.** A backup with no theme returns the device to
      // "never chosen" (system) rather than leaving the target's old dark
      // choice behind. This is site 12 in the executor guard; one of these two
      // calls always runs, and both take `executor: txn`.
      final restoredTheme = backup.settings[themeModeSettingKey];
      if (restoredTheme == null) {
        await _settings.delete(themeModeSettingKey, executor: txn);
      } else {
        await _settings.write(themeModeSettingKey, restoredTheme, executor: txn);
      }
    });
    return backup.packs.length;
  }
}