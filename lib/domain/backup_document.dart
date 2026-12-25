// ignore: depend_on_referenced_packages
import 'package:meta/meta.dart';

import 'quiz_session_result.dart';
import 'vocab_pack.dart';
import 'word_progress.dart';

/// The settings-table key for the theme choice.
///
/// Defined here, in the domain, so the backup codec, the repository and
/// `AppSettingsController` share one literal rather than three copies that can
/// drift apart. The valid values are the names of Flutter's `ThemeMode` values:
/// `system`, `light` and `dark`.
const String themeModeSettingKey = 'theme_mode';

/// The theme values a backup may carry under [themeModeSettingKey].
const Set<String> themeModeSettingValues = <String>{'system', 'light', 'dark'};

/// One file that contains everything: every pack, every word's progress, every
/// finished session, every word the user saved, and the app settings whose
/// value is a user choice. Restoring it puts a new phone back where the old one
/// was.
///
/// **Pure Dart, deliberately.** No `package:flutter` import reaches this
/// directory — `lib/domain/` is the layer the whole app is built on and the one
/// the tests can run without a widget binding. The restore path that writes
/// these four lists back into SQLite lives in `lib/data/vocab_repository.dart`.
@immutable
class BackupDocument {
  const BackupDocument({
    required this.exportedAt,
    required this.packs,
    required this.progress,
    required this.sessions,
    this.favorites = const <BackupFavorite>[],
    this.settings = const <String, String>{},
  });

  /// **This is the backup *file's* version, and it is not
  /// `databaseSchemaVersion`.** They are two different numbers with two different
  /// jobs: that one versions the app's SQLite schema, this one versions the shape
  /// of the JSON a user saves to Drive.
  ///
  /// **They are both 3 now, and that is a coincidence.** The backup file moved
  /// to 2 when `favorites` was added, and to 3 for `settings`. The database
  /// moved to 2 for its `settings` table and to 3 for a session-history index —
  /// independently of the backup file. The test that pins their independence
  /// therefore checks each consumer reads its own constant rather than relying
  /// on the two numbers differing: `BackupCodec` reads *this* constant and
  /// `PackCodec` reads `VocabPack.currentSchemaVersion` (still 1), which is why
  /// the identical number 3 is accepted in a backup file and refused in a pack
  /// file. See *the backup file version and the database version are two
  /// counters* and *the same version number means different things to the two
  /// formats* in `test/domain/backup_codec_test.dart`.
  ///
  /// It went to **2** because a v1 file has no `favorites` key at all, and
  /// decoding one as "no favourites" would wipe the new phone's saved words on
  /// the restore. It went to **3** because a v2 file has no `settings` map, and
  /// restoring it as "no settings" would silently reset the new phone's theme
  /// choice. An older file is **refused, by name**, rather than half-read:
  /// `BackupCodec` refuses it with a sentence naming the version it reads. A
  /// user who exports with this build cannot restore that file with an older
  /// build.
  static const int currentSchemaVersion = 3;

  /// When the file was written, always stored as a UTC ISO-8601 string.
  final DateTime exportedAt;

  /// Full pack contents, not just the summary rows: an entry that is not in
  /// here is a word the restored phone cannot search, quiz or study.
  final List<VocabPack> packs;

  /// Per-word history. Keyed by `(packKey, entryId)`, which is why this is a
  /// flat list of pairs rather than anything nested under [packs].
  final List<WordProgress> progress;

  /// Finished sessions, so the "recent sessions" card is not empty on a restored
  /// phone.
  final List<QuizSessionResult> sessions;

  /// The words the user saved by hand.
  ///
  /// **The one list in this file that is a decision rather than a record.**
  /// Progress and sessions are the app's own account of what the user did and can
  /// be rebuilt by doing it again; a favourite is a curation, and nothing else
  /// anywhere records which words a person cared about. It is here because
  /// `favorites.pack_key` carries `ON DELETE CASCADE` and
  /// `VocabRepository.importBackupJson` deletes every `packs` row inside its
  /// transaction — so a restore used to destroy the whole list, silently, with no
  /// warning and no error. Pinned by
  /// `test/data/vocab_repository_test.dart` → *a backup carries the user's
  /// favourites, and restores them*.
  final List<BackupFavorite> favorites;

  /// App settings, as `key -> stored string value`.
  ///
  /// Deliberately a small map rather than one typed field per setting: the
  /// `settings` table is itself a key/value store, and a backup carrying the
  /// user's choices should not need a codec change for every new preference.
  /// The codec still validates strictly — only keys and values this build
  /// understands are accepted — so an unknown setting from a future build is
  /// refused by name instead of silently dropped.
  ///
  /// Currently this carries only [themeModeSettingKey], whose value is one of
  /// [themeModeSettingValues]. An absent or null `settings` object decodes as
  /// empty, which is also what a backup with no stored theme carries.
  final Map<String, String> settings;
}

/// One saved word: which pack it belongs to and which word in it.
///
/// A flat pair rather than something nested under a pack, for the same reason
/// [BackupDocument.progress] is: `favorites` is keyed `(packKey, entryId)`, and
/// the same word id can be saved in two different packs.
@immutable
class BackupFavorite {
  const BackupFavorite({required this.packKey, required this.entryId});

  final String packKey;
  final String entryId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupFavorite &&
          other.packKey == packKey &&
          other.entryId == entryId;

  // Structural, for the same reason [WordProgress] hashes its list fields: two
  // equal favourites built from different literals must compare and hash alike.
  @override
  int get hashCode => Object.hash(packKey, entryId);

  @override
  String toString() => 'BackupFavorite($packKey, $entryId)';
}
