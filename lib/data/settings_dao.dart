import 'package:sqflite/sqflite.dart';

/// Key/value rows of app settings — currently only the theme choice.
///
/// **Why SQLite and not `shared_preferences`.** `docs/engineering-standards.md`
/// has no rule that names it, but the ruling behind the theme toggle was
/// explicit: *look at what the repository already uses and follow it, do not
/// invent a second storage mechanism*. The only thing this app has ever written
/// to disk is `lexilearn.db`, and every screen's state already survives a restart
/// because it lives there. A second on-disk store — `shared_preferences`, a JSON
/// file, `dart:io` in the documents directory — would be a second thing to back
/// up, a second thing to migrate and a second thing `docs/engineering-standards.md`
/// §12's privacy review has to reason about. One table and one DAO is cheaper than
/// any of those.
///
/// **`write` and `delete` take an `executor`, and `read` deliberately does
/// not.** The first version of this DAO had no transaction handle on any
/// method, because the only callers were `AppSettingsController`'s reads and
/// writes. Backup restore changed that: `importBackupJson` now replaces the
/// stored theme inside its transaction, so [write] and [delete] are called
/// from inside one and must join it or wait on its SQLite lock (see
/// `docs/engineering-standards.md` §3). [read] is still only ever called
/// outside a transaction, and a parameter nobody exercises is untested surface
/// pretending to be a guarantee.
///
/// **Writes are absolute and idempotent.** [write] sets the value rather than
/// appending, so choosing `داكن` twice leaves one row, and `null` from [read] is
/// the honest answer for "the user has never chosen" rather than a guess.
/// [delete] removes a key, which is how a restore whose backup carries no theme
/// returns the device to "never chosen" instead of leaving the previous
/// phone's choice behind.
class SettingsDao {
  const SettingsDao(this._db);

  final Database _db;

  /// The stored value for [key], or null when nothing has been written.
  Future<String?> read(String key) async {
    final rows = await _db.query(
      'settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>[key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  /// Stores [value] under [key], replacing whatever was there.
  ///
  /// `ConflictAlgorithm.replace` on a primary key of `key` alone, which is what
  /// makes this idempotent — see the class doc. [executor] joins the caller's
  /// transaction when a restore writes the backed-up theme atomically.
  Future<void> write(
    String key,
    String value, {
    DatabaseExecutor? executor,
  }) =>
      (executor ?? _db).insert(
        'settings',
        <String, Object?>{'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  /// Removes [key], if it exists, returning how many rows went.
  ///
  /// [executor] joins the caller's transaction, for the same reason [write]
  /// has one.
  Future<int> delete(String key, {DatabaseExecutor? executor}) =>
      (executor ?? _db).delete(
        'settings',
        where: 'key = ?',
        whereArgs: <Object?>[key],
      );
}