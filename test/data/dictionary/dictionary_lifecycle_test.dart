import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/dictionary/dictionary_artifact.dart';
import 'package:lexilearn/data/dictionary/dictionary_database.dart';
import 'package:lexilearn/data/dictionary/dictionary_engine.dart';
import 'package:lexilearn/data/dictionary/dictionary_installer.dart';
import 'package:lexilearn/data/dictionary/dictionary_schema.dart';
import 'package:lexilearn/data/dictionary/dictionary_store.dart';
import 'package:lexilearn/ui/dictionary/dictionary_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'dictionary_test_env.dart';

/// The dictionary database's close lifecycle.
///
/// **A handle that is never closed leaks with the app's lifetime.** The
/// dictionary is a 26 MB read-only SQLite file opened beside the writable app
/// database. These tests pin the whole ownership chain: `DictionaryStore` closes
/// only a real `Database` handle, `DictionaryEngine.close` is idempotent, and
/// `DictionaryController` closes its engine on dispose - including when it is
/// disposed while `start()` is still copying or opening, in which case the
/// engine that arrives afterwards is closed instead of attached to a dead
/// controller.
void main() {
  setUpAll(sqfliteFfiInit);

  final dictionaryPath = File(dictionaryAssetPath).absolute.path;

  test('DictionaryStore.close closes a real database handle', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final store = DictionaryStore(db);
    expect(await store.query('SELECT 1 AS one'), isNotEmpty);

    await store.close();

    expect(db.isOpen, isFalse);
  });

  test('DictionaryStore.close leaves a narrow executor alone', () async {
    final executor = _NarrowExecutor();

    await DictionaryStore(executor).close();

    expect(
      executor.calls,
      0,
      reason: 'only a Database owns a handle to close',
    );
  });

  test('DictionaryEngine.close closes the database once and is idempotent',
      () async {
    final factory = _TrackingFactory(databaseFactoryFfi);
    final engine = await openDictionaryEngine(
      factory: factory,
      path: dictionaryPath,
      morphology: shippedMorphologyTable(),
    );
    final database = factory.opened.single;
    expect(engine.isClosed, isFalse);
    expect(database.isOpen, isTrue);

    await engine.close();
    expect(engine.isClosed, isTrue);
    expect(database.closeCalls, 1);
    await database.closed.future;
    expect(database.isOpen, isFalse);
    await expectLater(engine.meta(), throwsA(anything));

    await engine.close();
    expect(
      database.closeCalls,
      1,
      reason: 'a second close must not touch the closed handle',
    );
  });

  test('disposing a ready controller closes its engine', () async {
    final factory = _TrackingFactory(databaseFactoryFfi);
    final engine = await openDictionaryEngine(
      factory: factory,
      path: dictionaryPath,
      morphology: shippedMorphologyTable(),
      singleInstance: false,
    );
    final database = factory.opened.single;
    final controller = DictionaryController.ready(engine);
    expect(controller.isClosed, isFalse);
    expect(controller.engine, same(engine));

    controller.dispose();

    expect(controller.isClosed, isTrue);
    expect(controller.engine, isNull);
    expect(engine.isClosed, isTrue);
    expect(database.closeCalls, 1);
    await database.closed.future;
    expect(database.isOpen, isFalse);

    // Disposing the controller twice and closing the engine again stay safe.
    controller.dispose();
    await engine.close();
    expect(database.closeCalls, 1);
  });

  test('disposing during start attaches nothing and closes the late engine',
      () async {
    final factory = _TrackingFactory(databaseFactoryFfi);
    final installer = _GatedInstaller();
    final readyCalls = <DictionaryEngine>[];
    final morphology = await File(morphologyAssetPath).readAsString();
    final controller = DictionaryController(
      installer: installer,
      onEngineReady: readyCalls.add,
      loadAsset: (_) async => ByteData(0),
      loadMorphology: (_) async => morphology,
      targetPath: dictionaryPath,
      databaseFactory: factory,
    );

    final start = controller.start();
    await installer.entered.future;
    controller.dispose();
    installer.release.complete();
    await start;

    expect(controller.error, isNull);
    expect(controller.engine, isNull);
    expect(controller.isReady, isFalse);
    expect(readyCalls, isEmpty);
    expect(controller.isClosed, isTrue);
    expect(factory.opened, hasLength(1));
    final database = factory.opened.single;
    expect(
      database.closeCalls,
      1,
      reason: 'the engine opened after dispose must be closed',
    );
    await database.closed.future;
    expect(database.isOpen, isFalse);
  });

  group('attribution', () {
    test('fails fast on an idle controller', () async {
      final controller = DictionaryController.idle();
      addTearDown(controller.dispose);

      await expectLater(
        controller.attribution().timeout(const Duration(seconds: 2)),
        throwsA(isA<StateError>()),
      );
    });

    test('fails fast when start returned with seams missing', () async {
      final controller = DictionaryController(
        loadAsset: (_) async => ByteData(0),
      );
      addTearDown(controller.dispose);

      await controller.start();
      expect(controller.status, DictionaryStatus.idle);

      await expectLater(
        controller.attribution().timeout(const Duration(seconds: 2)),
        throwsA(isA<StateError>()),
      );
    });

    test('fails fast once a ready controller has been disposed', () async {
      final factory = _TrackingFactory(databaseFactoryFfi);
      final engine = await openDictionaryEngine(
        factory: factory,
        path: dictionaryPath,
        morphology: shippedMorphologyTable(),
        singleInstance: false,
      );
      final database = factory.opened.single;
      final controller = DictionaryController.ready(engine);
      controller.dispose();
      await database.closed.future;

      await expectLater(
        controller.attribution().timeout(const Duration(seconds: 2)),
        throwsA(isA<StateError>()),
      );
    });

    test('waits for an in-flight install, then reads the licence', () async {
      final factory = _TrackingFactory(databaseFactoryFfi);
      final installer = _GatedInstaller();
      final morphology = await File(morphologyAssetPath).readAsString();
      final controller = DictionaryController(
        installer: installer,
        loadAsset: (_) async => ByteData(0),
        loadMorphology: (_) async => morphology,
        targetPath: dictionaryPath,
        databaseFactory: factory,
      );

      final start = controller.start();
      await installer.entered.future;
      var settled = false;
      final attribution = controller.attribution();
      unawaited(attribution.then((_) => settled = true));
      await Future<void>.delayed(Duration.zero);
      expect(settled, isFalse,
          reason: 'the attribution must wait while the copy is running');

      installer.release.complete();
      await start;

      final result = await attribution.timeout(const Duration(seconds: 5));
      expect(result.license, 'CC-BY-SA-4.0');
      expect(result.sources, isNotEmpty);
      expect(factory.opened, hasLength(1));

      controller.dispose();
      await factory.opened.single.closed.future;
      expect(factory.opened.single.isOpen, isFalse);
    });

    test('waiting attribution fails promptly when the install fails',
        () async {
      final factory = _TrackingFactory(databaseFactoryFfi);
      final installer = _GatedInstaller();
      final controller = DictionaryController(
        installer: installer,
        loadAsset: (_) async => ByteData(0),
        loadMorphology: (_) async => throw StateError('missing morphology'),
        targetPath: dictionaryPath,
        databaseFactory: factory,
      );
      addTearDown(controller.dispose);

      final start = controller.start();
      await installer.entered.future;
      final failed = expectLater(
        controller.attribution().timeout(const Duration(seconds: 2)),
        throwsA(isA<StateError>()),
      );

      installer.release.complete();
      await start;

      expect(controller.status, DictionaryStatus.failed);
      expect(controller.error, isNotNull);
      await failed;
      expect(factory.opened, isEmpty);
    });

    test('waiting attribution fails promptly when disposed during the copy',
        () async {
      final factory = _TrackingFactory(databaseFactoryFfi);
      final installer = _GatedInstaller();
      final morphology = await File(morphologyAssetPath).readAsString();
      final controller = DictionaryController(
        installer: installer,
        loadAsset: (_) async => ByteData(0),
        loadMorphology: (_) async => morphology,
        targetPath: dictionaryPath,
        databaseFactory: factory,
      );

      final start = controller.start();
      await installer.entered.future;
      final failed = expectLater(
        controller.attribution().timeout(const Duration(seconds: 2)),
        throwsA(isA<StateError>()),
      );
      controller.dispose();
      await failed;

      installer.release.complete();
      await start;

      expect(controller.engine, isNull);
      expect(factory.opened, hasLength(1));
      await factory.opened.single.closed.future;
      expect(factory.opened.single.isOpen, isFalse);
    });
  });
}

/// A `DatabaseExecutor` that is not a `Database`, like a transaction.
///
/// Its `close` does not exist; if [DictionaryStore.close] tried to close it,
/// `noSuchMethod` would record the call and throw.
class _NarrowExecutor implements DatabaseExecutor {
  int calls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls++;
    throw UnsupportedError('a narrow executor must not be touched');
  }
}

/// A real database wrapper that counts and awaits [close].
class _TrackedDatabase implements Database {
  _TrackedDatabase(this._inner);

  final Database _inner;
  int closeCalls = 0;
  final Completer<void> closed = Completer<void>();

  @override
  String get path => _inner.path;

  @override
  bool get isOpen => _inner.isOpen;

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) =>
      _inner.rawQuery(sql, arguments);

  @override
  Future<void> close() async {
    closeCalls++;
    await _inner.close();
    if (!closed.isCompleted) closed.complete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
        'unexpected database call: ${invocation.memberName}',
      );
}

/// Hands out [_TrackedDatabase] handles over the real FFI factory.
class _TrackingFactory implements DatabaseFactory {
  _TrackingFactory(this._inner);

  final DatabaseFactory _inner;
  final List<_TrackedDatabase> opened = <_TrackedDatabase>[];

  @override
  Future<Database> openDatabase(
    String path, {
    OpenDatabaseOptions? options,
  }) async {
    final database = await _inner.openDatabase(path, options: options);
    final tracked = _TrackedDatabase(database);
    opened.add(tracked);
    return tracked;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
        'unexpected factory call: ${invocation.memberName}',
      );
}

/// An installer whose copy is held open until the test releases it.
class _GatedInstaller extends DictionaryInstaller {
  final Completer<void> entered = Completer<void>();
  final Completer<void> release = Completer<void>();

  @override
  Future<DictionaryInstallOutcome> install({
    required Future<ByteData> Function(String key) load,
    required String targetPath,
    required String assetPath,
    int expectedBytes = dictionaryArtifactBytes,
    void Function(DictionaryInstallProgress progress)? onProgress,
  }) async {
    entered.complete();
    await release.future;
    return DictionaryInstallOutcome.alreadyInstalled;
  }
}
