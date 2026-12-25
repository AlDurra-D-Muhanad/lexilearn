import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The index columns on `quiz_sessions`, in declared order, for every index
/// that starts with `pack_key, started_at`.
Future<List<List<String>>> _packStartedSessionIndexes(Database db) async {
  final indexes = await db.rawQuery('PRAGMA index_list(quiz_sessions)');
  final found = <List<String>>[];
  for (final index in indexes) {
    final name = index['name']! as String;
    final columns = await db.rawQuery('PRAGMA index_info("$name")');
    final ordered =
        columns.map((column) => column['name']! as String).toList();
    if (ordered.length >= 2 &&
        ordered[0] == 'pack_key' &&
        ordered[1] == 'started_at') {
      found.add(ordered);
    }
  }
  return found;
}

void main() {
  setUpAll(sqfliteFfiInit);

  test('creates every table on a fresh install', () async {
    final db = await openAppDatabase(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name");
    final names = rows.map((r) => r['name']).toSet();
    expect(names, containsAll(<String>{
      'packs',
      'entries',
      'word_progress',
      'quiz_sessions',
    }));
    await db.close();
  });

  test('enables foreign keys so cascade deletes fire', () async {
    final db = await openAppDatabase(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    final result = await db.rawQuery('PRAGMA foreign_keys');
    expect(result.first.values.first, 1);
    await db.close();
  });

  test('does not throw when opened at the current version', () async {
    final db = await openAppDatabase(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    expect(await db.getVersion(), databaseSchemaVersion);
    await db.close();
  });

  test('schema v3 indexes quiz sessions by pack and start time', () async {
    expect(databaseSchemaVersion, 3);
    final db = await openAppDatabase(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(db.close);
    expect(await _packStartedSessionIndexes(db), isNotEmpty,
        reason: 'stats( packKey ) filters by pack and orders by started_at; '
            'without this index every stats read scans the whole history');
  });

  test('a v2 database gains the session index on upgrade and keeps its rows',
      () async {
    final dir = await Directory.systemTemp.createTemp('lexilearn_migrate_');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'lexilearn.db');

    // Stand up a real database, remove the v3 index and stamp the version back
    // to 2: that is the shape a phone that has run the previous release has.
    final old = await openAppDatabase(
        factory: databaseFactoryFfi, path: path, singleInstance: false);
    await old.execute('DROP INDEX IF EXISTS idx_sessions_pack_started');
    await old.insert('quiz_sessions', <String, Object?>{
      'pack_key': 'p1',
      'started_at': '2026-10-14T09:00:00.000Z',
      'total_questions': 10,
      'correct_count': 7,
    });
    await old.setVersion(2);
    await old.close();

    final upgraded = await openAppDatabase(
        factory: databaseFactoryFfi, path: path, singleInstance: false);
    addTearDown(upgraded.close);

    expect(await upgraded.getVersion(), 3);
    expect(await _packStartedSessionIndexes(upgraded), isNotEmpty);
    final rows = await upgraded.query('quiz_sessions',
        where: 'pack_key = ?', whereArgs: <Object?>['p1']);
    expect(rows, hasLength(1),
        reason: 'the migration adds an index and never rewrites data');
    expect(rows.single['correct_count'], 7);
  });
}
