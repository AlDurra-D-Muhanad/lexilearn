import 'dart:convert';

import 'backup_document.dart';
import 'dictionary_pack.dart';
import 'my_favourites_pack.dart';
import 'pack_codec.dart';
import 'quiz_session_result.dart';
import 'vocab_pack.dart';
import 'word_progress.dart';

/// Reads and writes the one file that carries packs, progress, sessions and the
/// user's saved words.
///
/// **Every failure throws `PackDecodeException`**, not `FormatException` and not
/// a bare `TypeError`. The UI renders `message` verbatim, so a malformed or
/// wrongly-shaped file reaches the user as one readable sentence rather than as
/// a stack trace — and the restore path decodes *before* it opens a
/// transaction, so a rejected file never touches the database at all.
class BackupCodec {
  const BackupCodec._();

  /// The marker that separates the two file kinds, both of which are `.json` and
  /// both of which a user might hand to either action.
  ///
  /// This one string is why `PackCodec.packFromDocument` can say "that is a
  /// backup, use Restore backup" instead of failing on a missing `entries` list,
  /// and why [decode] can reject a plain pack with the mirror-image message.
  static const String kind = 'backup';

  /// Indented on purpose: this is the file a user is told they can read and
  /// hand-edit, and a single-line JSON blob of 300 entries defeats that.
  static String encode(BackupDocument document) =>
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'kind': kind,
        'schemaVersion': BackupDocument.currentSchemaVersion,
        'exportedAt': document.exportedAt.toUtc().toIso8601String(),
        'packs': <Map<String, Object?>>[
          for (final pack in document.packs) pack.toJson(),
        ],
        'progress': <Map<String, Object?>>[
          for (final row in document.progress)
            <String, Object?>{
              'entryId': row.entryId,
              'packKey': row.packKey,
              'attempts': row.attempts,
              'correct': row.correct,
              'lastSeenAt': row.lastSeenAt?.toUtc().toIso8601String(),
            },
        ],
        'sessions': <Map<String, Object?>>[
          for (final session in document.sessions)
            <String, Object?>{
              'packKey': session.packKey,
              'startedAt': session.startedAt.toUtc().toIso8601String(),
              'totalQuestions': session.totalQuestions,
              'correctCount': session.correctCount,
            },
        ],
        'favorites': <Map<String, Object?>>[
          for (final favorite in document.favorites)
            <String, Object?>{
              'packKey': favorite.packKey,
              'entryId': favorite.entryId,
            },
        ],
        'settings': <String, String>{...document.settings},
      });

  static BackupDocument decode(String jsonText) {
    // `decodeDocument` owns "not JSON at all" and "root is not an object", so
    // there is exactly one place that reports those two, whatever the caller.
    final document = PackCodec.decodeDocument(jsonText);

    if (document['kind'] != kind) {
      throw const PackDecodeException(
          'This is not a backup file. Import it as a vocabulary pack instead.');
    }

    final rawVersion = document['schemaVersion'];
    if (rawVersion is! num) {
      throw const PackDecodeException(
          'The backup is missing a numeric "schemaVersion".');
    }
    final version = wholeNumberOrNull(rawVersion);
    if (version == null) {
      throw const PackDecodeException(
          'The backup\'s "schemaVersion" must be a whole number.');
    }
    if (version != BackupDocument.currentSchemaVersion) {
      throw PackDecodeException(
          'Unsupported backup version $version. This app reads version '
          '${BackupDocument.currentSchemaVersion}.');
    }

    final exportedAtRaw = document['exportedAt'];
    if (exportedAtRaw is! String) {
      throw const PackDecodeException('The backup is missing "exportedAt".');
    }
    final exportedAt = _parseDate(exportedAtRaw, '"exportedAt"');

    final rawPacks = _list(document, 'packs');
    final packs = <VocabPack>[];
    final seenPackIds = <String>{};
    for (var index = 0; index < rawPacks.length; index++) {
      final raw = rawPacks[index];
      if (raw is! Map) {
        throw PackDecodeException(
            'Pack #${index + 1} in the backup is not an object.');
      }
      final pack =
          PackCodec.packFromDocument(PackCodec.stringKeyedMap(raw, 'Pack #${index + 1}'));
      if (pack.packId == myFavouritesPackKey) {
        throw const PackDecodeException(
            'This file claims the reserved pack id "my_favourites", which belongs '
            'to "My favourites" and cannot be imported.');
      }
      if (pack.packId == dictionaryPackKey) {
        throw const PackDecodeException(
            'This backup claims the reserved pack id "dictionary_en_ar", which '
            'belongs to the built-in dictionary. The dictionary is reference '
            'data and is never carried in a backup.');
      }
      if (!seenPackIds.add(pack.packId)) {
        throw PackDecodeException(
            'The backup has more than one pack with the id "${pack.packId}".');
      }
      packs.add(pack);
    }

    final rawProgress = _list(document, 'progress');
    final progress = <WordProgress>[
      for (var index = 0; index < rawProgress.length; index++)
        _progressFromJson(_object(rawProgress[index], 'Progress row #${index + 1}')),
    ];
    final rawSessions = _list(document, 'sessions');
    final sessions = <QuizSessionResult>[
      for (var index = 0; index < rawSessions.length; index++)
        _sessionFromJson(_object(rawSessions[index], 'Session row #${index + 1}')),
    ];
    final rawFavorites = _list(document, 'favorites');
    final favorites = <BackupFavorite>[
      for (var index = 0; index < rawFavorites.length; index++)
        _favoriteFromJson(
            _object(rawFavorites[index], 'Saved word #${index + 1}')),
    ];
    final settings = _settingsFromJson(document['settings']);
    _checkFavoritesResolve(packs, favorites);
    _checkProgressResolve(packs, progress);
    _checkSessionsResolve(packs, sessions);

    return BackupDocument(
      exportedAt: exportedAt,
      packs: packs,
      progress: progress,
      sessions: sessions,
      favorites: favorites,
      settings: settings,
    );
  }

  /// Decodes the optional `settings` map.
  ///
  /// Missing or null is an empty map. Anything else must be an object whose
  /// keys and values this build understands: a future build's setting cannot
  /// be restored safely, and silently dropping it would be a silent change on
  /// the new phone rather than the refusal the schema promises.
  static Map<String, String> _settingsFromJson(Object? raw) {
    if (raw == null) return const <String, String>{};
    if (raw is! Map) {
      throw const PackDecodeException(
          'The backup\'s "settings" is not an object.');
    }
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) {
        throw const PackDecodeException(
            'The backup\'s "settings" has a non-string key.');
      }
      if (key != themeModeSettingKey) {
        throw PackDecodeException(
            'The backup\'s "settings" names an unknown setting "$key".');
      }
      final value = entry.value;
      if (value is! String) {
        throw PackDecodeException(
            'The backup\'s setting "$key" must be a string.');
      }
      if (!themeModeSettingValues.contains(value)) {
        throw PackDecodeException(
            'The backup\'s "$key" has an unknown value "$value".');
      }
      result[key] = value;
    }
    return result;
  }

  /// A row of a list in the backup, or a sentence saying which row is not an
  /// object. `(raw as Map)` used to throw a bare `TypeError`.
  static Map<String, Object?> _object(Object? raw, String at) {
    if (raw is! Map) {
      throw PackDecodeException('$at in the backup is not an object.');
    }
    return PackCodec.stringKeyedMap(raw, at);
  }

  /// Parses an ISO-8601 date, naming the field and the value on failure.
  ///
  /// `DateTime.parse` throws `FormatException`, which `PacksController` does
  /// not catch; a hand-edited date must reach the user as a sentence like every
  /// other malformed input.
  static DateTime _parseDate(String raw, String field) {
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw PackDecodeException(
          'The backup\'s $field is not a valid date: "$raw".');
    }
    return parsed;
  }

  static String _requiredString(
    Map<String, Object?> json,
    String key,
    String at,
  ) {
    final value = json[key];
    if (value is! String) {
      throw PackDecodeException('$at in the backup is missing a string "$key".');
    }
    return value;
  }

  static int _optionalInt(
    Map<String, Object?> json,
    String key,
    String at,
  ) {
    final value = json[key];
    if (value == null) return 0;
    if (value is! num) {
      throw PackDecodeException('$at in the backup has a non-numeric "$key".');
    }
    final whole = wholeNumberOrNull(value);
    if (whole == null) {
      throw PackDecodeException('$at in the backup has a non-integer "$key".');
    }
    return whole;
  }

  static int _nonNegativeInt(
    Map<String, Object?> json,
    String key,
    String at,
  ) {
    final value = _optionalInt(json, key, at);
    if (value < 0) {
      throw PackDecodeException('$at in the backup has a negative "$key".');
    }
    return value;
  }

  static String _packIdsMessage(String list, String packKey) =>
      'The backup\'s "$list" names a pack called "$packKey", and this file has '
      'no pack by that name. Either the pack was removed before it was exported, '
      'or the file was edited.';

  /// Every saved word must name a pack **this file carries**.
  ///
  /// `favorites.pack_key` is a real foreign key onto `packs(pack_key)`, so a file
  /// whose `favorites` block names a pack the document does not contain cannot be
  /// restored at all. Left uncaught it failed deep inside the restore with a raw
  /// `SqfliteFfiException(sqlite_error: 787)` — SQLite's constraint, not a
  /// message. The transaction rolled back and the device was untouched, so it was
  /// never data loss; but this codec advertises the file as one a user is told
  /// they can hand-edit, and **every other malformed input here becomes a
  /// sentence.** This one was the exception, and it is now not.
  ///
  /// **Checked here rather than caught around the transaction**, for the reason
  /// `importBackupJson` decodes before it opens one: the pack ids are in hand, and
  /// refusing before any write means the device is never touched at all.
  ///
  /// **Only the pack is checked. An unknown `entry_id` is deliberately allowed**
  /// — see `_checkFavoritesResolve`'s caller in
  /// `test/data/vocab_repository_test.dart` →
  /// *a saved word whose entry the pack no longer has is KEPT, and shown as none*.
  /// There is no foreign key onto `entries` on purpose, so a row may outlive the
  /// word it names; dropping it would destroy a curation for a pack whose entries
  /// could come back.
  ///
  /// **The dictionary pack is the one exception, and it is not an oversight.**
  /// The dictionary is reference data: it is not carried in the backup — 25 MB
  /// of it must never reach a file the user emails to themselves — but its **row**
  /// survives a restore, because the row is what the `favorites` foreign key
  /// points at. A saved dictionary word is the user's data and it is in the
  /// backup; the words it names are not.
  static void _checkFavoritesResolve(
    List<VocabPack> packs,
    List<BackupFavorite> favorites,
  ) {
    if (favorites.isEmpty) return;
    final packIds = <String>{for (final pack in packs) pack.packId};
    for (final favorite in favorites) {
      if (packIds.contains(favorite.packKey)) continue;
      if (favorite.packKey == dictionaryPackKey) continue;
      // The **first** offender, named specifically: a user with a 300-word file
      // needs to know which line to fix, not that favourites are involved.
      throw PackDecodeException(
          'The backup\'s "favorites" saves "${favorite.entryId}" under a pack called '
          '"${favorite.packKey}", and this file has no pack by that name. Either the '
          'pack was removed before it was exported, or the file was edited.');
    }
  }

  /// A missing list is an **empty** list, not an error.
  ///
  /// Measured, not assumed: the plan's version wrote
  /// `(document['progress'] as List<dynamic>? ?? const [])`, which treats "key
  /// absent" and "key null" as empty but throws a raw `TypeError` on any *other*
  /// non-list value — and a raw `TypeError` is not a `PackDecodeException`, so
  /// `PacksController`'s `on PackDecodeException` handler would miss it and the
  /// user would watch an exception escape instead of reading a sentence.
  static List<dynamic> _list(Map<String, Object?> document, String key) {
    final value = document[key];
    if (value == null) return const <dynamic>[];
    if (value is! List) {
      throw PackDecodeException('The backup\'s "$key" is not a list.');
    }
    return value;
  }

  /// **Progress must name a pack this file carries (or the dictionary), for
  /// the same reason the favourites check above exists.** A row filed under a
  /// pack the document never names used to decode cleanly and restore as an
  /// orphan: harmless at best, a record of work done in a pack that is not on
  /// the phone at worst. The dictionary is allowed because its row survives a
  /// restore and its progress is real user data; `my_favourites` is not, because
  /// answers given through the derived pack are filed under the source pack and
  /// a row under that key can only be a duplicate left by an older build.
  static void _checkProgressResolve(
    List<VocabPack> packs,
    List<WordProgress> progress,
  ) {
    if (progress.isEmpty) return;
    final packIds = <String>{for (final pack in packs) pack.packId};
    for (final row in progress) {
      if (packIds.contains(row.packKey)) continue;
      if (row.packKey == dictionaryPackKey) continue;
      throw PackDecodeException(_packIdsMessage('progress', row.packKey));
    }
  }

  /// **Sessions use the same rule, with one extra legitimate key.**
  ///
  /// A quiz played in the derived «مفضلتي» pack is filed under
  /// `my_favourites` itself — a session row carries no entry id, so there is
  /// nothing to resolve — and [VocabRepository.exportBackupJson] exports it. If
  /// this check refused that key, a user who had played a favourites quiz could
  /// export a backup and then be refused their own file.
  static void _checkSessionsResolve(
    List<VocabPack> packs,
    List<QuizSessionResult> sessions,
  ) {
    if (sessions.isEmpty) return;
    final packIds = <String>{for (final pack in packs) pack.packId};
    for (final session in sessions) {
      if (packIds.contains(session.packKey)) continue;
      if (session.packKey == dictionaryPackKey) continue;
      if (session.packKey == myFavouritesPackKey) continue;
      throw PackDecodeException(_packIdsMessage('sessions', session.packKey));
    }
  }

  static WordProgress _progressFromJson(Map<String, Object?> json) {
    const at = 'A progress row';
    final entryId = _requiredString(json, 'entryId', at);
    final packKey = _requiredString(json, 'packKey', at);
    final lastSeenRaw = json['lastSeenAt'];
    final DateTime? lastSeenAt;
    if (lastSeenRaw == null) {
      lastSeenAt = null;
    } else if (lastSeenRaw is String) {
      lastSeenAt = _parseDate(lastSeenRaw, '"lastSeenAt"');
    } else {
      throw const PackDecodeException(
          'A progress row in the backup has a non-string "lastSeenAt".');
    }
    final attempts = _nonNegativeInt(json, 'attempts', at);
    final correct = _nonNegativeInt(json, 'correct', at);
    if (correct > attempts) {
      throw const PackDecodeException(
          'A progress row in the backup has more "correct" answers than '
          '"attempts".');
    }
    return WordProgress(
      entryId: entryId,
      packKey: packKey,
      attempts: attempts,
      correct: correct,
      lastSeenAt: lastSeenAt,
    );
  }

  static QuizSessionResult _sessionFromJson(Map<String, Object?> json) {
    const at = 'A session row';
    final packKey = _requiredString(json, 'packKey', at);
    final startedAtRaw = json['startedAt'];
    if (startedAtRaw is! String) {
      throw const PackDecodeException(
          'A session row in the backup is missing a string "startedAt".');
    }
    final totalQuestions = _nonNegativeInt(json, 'totalQuestions', at);
    final correctCount = _nonNegativeInt(json, 'correctCount', at);
    if (correctCount > totalQuestions) {
      throw const PackDecodeException(
          'A session row in the backup has more "correctCount" answers than '
          '"totalQuestions".');
    }
    return QuizSessionResult(
      packKey: packKey,
      startedAt: _parseDate(startedAtRaw, '"startedAt"'),
      totalQuestions: totalQuestions,
      correctCount: correctCount,
    );
  }

  /// Both keys are required, not defaulted.
  ///
  /// A missing `packKey` would produce a favourite that restores under a pack
  /// that does not exist, and the foreign key would reject the whole restore with
  /// a raw SQLite error instead of a sentence — so a `null` is caught here, where
  /// `BackupCodec` can throw the `PackDecodeException` its doc promises.
  static BackupFavorite _favoriteFromJson(Map<String, Object?> json) {
    final packKey = json['packKey'];
    final entryId = json['entryId'];
    if (packKey is! String || entryId is! String) {
      throw const PackDecodeException(
          'A saved word in the backup is missing its pack or its word id.');
    }
    return BackupFavorite(packKey: packKey, entryId: entryId);
  }
}
