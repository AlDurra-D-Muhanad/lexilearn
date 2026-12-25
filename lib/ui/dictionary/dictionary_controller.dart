import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:lexilearn/data/dictionary/dictionary_database.dart';
import 'package:lexilearn/data/dictionary/dictionary_engine.dart';
import 'package:lexilearn/data/dictionary/dictionary_installer.dart';
import 'package:lexilearn/data/dictionary/dictionary_models.dart';
import 'package:lexilearn/data/dictionary/dictionary_schema.dart';
import 'package:lexilearn/data/dictionary/morphology_table.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:sqflite/sqflite.dart';

/// Where the dictionary is in its own life.
enum DictionaryStatus {
  /// Nothing has been asked of it yet.
  idle,

  /// The copy onto the device is running.
  installing,

  /// The dictionary is on the device and open.
  ready,

  /// The copy or the open failed.
  failed,
}

/// The dictionary, as the app sees it: a copy on the device, a progress
/// figure, and an engine once it is there.
///
/// **Everything here happens off the UI path.** [start] is fired and not
/// awaited; the app opens, navigates and shows the home screen while the copy
/// runs, and the home screen says what is happening rather than showing an
/// empty search with no explanation.
///
/// **The controller is a `ChangeNotifier` because the progress is a number the
/// screen draws**, and a number that changes has to redraw. The engine itself
/// is not a listener: it is a plain object behind a query.
class DictionaryController extends ChangeNotifier {
  DictionaryController({
    this.repository,
    this.onEngineReady,
    this.installer = const DictionaryInstaller(),
    this.loadAsset,
    this.loadMorphology,
    this.targetPath,
    this.databaseFactory,
    this.assetPath = dictionaryAssetPath,
  });

  /// A controller that never starts.
  ///
  /// **For a screen mounted on its own and for a test.** The app itself
  /// always builds a real one; this is the shape a widget test can mount
  /// without a device, a bundle or a file system.
  factory DictionaryController.idle() => DictionaryController();

  /// A controller that already has its engine.
  ///
  /// **For a test that has one.** The shipped artefact is a committed file, so
  /// a test can open it and hand the engine over — which is how a screen that
  /// needs the dictionary is exercised without a 26 MB copy.
  factory DictionaryController.ready(DictionaryEngine engine) {
    final controller = DictionaryController();
    controller._engine = engine;
    controller._status = DictionaryStatus.ready;
    controller._progress = 1;
    controller._settled.complete();
    return controller;
  }

  /// The repository the engine is attached to, when there is one.
  final VocabRepository? repository;

  /// Called with the engine once the dictionary is open.
  ///
  /// **A callback and not the repository itself**, so a controller can exist
  /// without a database — which is what makes the idle one possible and what
  /// lets a widget test mount a screen that reads this controller without
  /// standing up a repository it does not need.
  final void Function(DictionaryEngine engine)? onEngineReady;

  final DictionaryInstaller installer;

  /// Reads the dictionary out of the bundle. Null means "there is nothing to
  /// install", and the controller stays idle.
  final Future<ByteData> Function(String key)? loadAsset;

  /// Reads the morphology table out of the bundle.
  final Future<String> Function(String key)? loadMorphology;

  /// Where the finished dictionary lives on the device.
  final String? targetPath;

  /// The SQLite factory the dictionary is opened with.
  final DatabaseFactory? databaseFactory;

  /// The asset path inside the bundle.
  final String assetPath;

  DictionaryStatus _status = DictionaryStatus.idle;
  double _progress = 0;
  Object? _error;
  DictionaryEngine? _engine;
  bool _disposed = false;

  /// Completed once [start] has settled — with an engine, a failure, or a
  /// disposal while the copy was in flight.
  ///
  /// **A completer rather than a poll**, so a caller that needs the dictionary
  /// while it is installing can wait for the outcome instead of being told "not
  /// yet" and having to ask again. It is deliberately `void`, not an engine: the
  /// outcome is read back off [status] and [engine], which is the one place that
  /// knows whether the wait ended in success, failure or teardown. Completing
  /// with an error would leave an unhandled error whenever nobody happened to
  /// be waiting at the moment [start] failed.
  final Completer<void> _settled = Completer<void>();

  /// The attribution, read once out of `meta`.
  Future<DictionaryAttribution>? _attribution;

  /// Where the dictionary is in its own life.
  DictionaryStatus get status => _status;

  /// How far the copy has got, between 0 and 1.
  double get progress => _progress;

  /// The last failure, as an object. The screen renders a sentence of its own.
  Object? get error => _error;

  /// The engine, or null until the dictionary is ready.
  DictionaryEngine? get engine => _engine;

  /// Whether this controller has been disposed or its engine closed.
  bool get isClosed => _disposed || (_engine?.isClosed ?? false);

  /// Whether the dictionary can be searched.
  bool get isReady => _engine != null;

  /// Whether the copy is running.
  bool get isInstalling => _status == DictionaryStatus.installing;

  /// The dictionary's attribution, read out of `meta`.
  ///
  /// **The licence obligation, and it is read once.** The attribution screen
  /// needs the licence, its URL and the three upstream sources, and they do
  /// not change while the app is running.
  ///
  /// **Never hangs on a dictionary that will not arrive.** When the engine is
  /// open this reads `meta`; while [start] is still installing it waits for the
  /// outcome and then either reads `meta` or fails; and when no install is
  /// running — [DictionaryStatus.idle], [DictionaryStatus.failed], or a
  /// controller that has been disposed — it fails immediately with a
  /// [StateError] instead of returning a future that never completes. The
  /// caller (`_SourcesCard`) catches that and shows its failure sentence, which
  /// is what discharges the licence obligation honestly: it says the sources
  /// could not be read rather than spinning forever.
  Future<DictionaryAttribution> attribution() async {
    final ready = _engine;
    if (ready != null) {
      return _attribution ??= ready.attribution();
    }
    if (_status == DictionaryStatus.installing && !_disposed) {
      await _settled.future;
      final opened = _engine;
      if (opened != null && !_disposed) {
        return _attribution ??= opened.attribution();
      }
    }
    throw StateError(_attributionUnavailableMessage());
  }

  String _attributionUnavailableMessage() {
    if (_disposed) return 'Dictionary controller has been disposed.';
    switch (_status) {
      case DictionaryStatus.idle:
        return 'Dictionary has not been started.';
      case DictionaryStatus.installing:
        return 'Dictionary installation did not finish.';
      case DictionaryStatus.failed:
        return 'Dictionary installation failed: $_error';
      case DictionaryStatus.ready:
        return 'Dictionary engine is not open.';
    }
  }

  /// Installs the dictionary, if the seams for it are there.
  ///
  /// **Never throws.** A failure lands in [error] and the app carries on with
  /// the starter pack, because an app that will not open because a 26 MB
  /// asset could not be copied is worse than an app with no dictionary in it.
  Future<void> start() async {
    final load = loadAsset;
    final morphologyLoader = loadMorphology;
    final target = targetPath;
    final factory = databaseFactory;
    if (load == null || morphologyLoader == null || target == null ||
        factory == null) {
      return;
    }
    _status = DictionaryStatus.installing;
    _progress = 0;
    _error = null;
    _notifyIfAlive();
    try {
      await installer.install(
        load: load,
        targetPath: target,
        assetPath: assetPath,
        onProgress: (value) {
          _progress = value.fraction;
          _notifyIfAlive();
        },
      );
      final morphology =
          MorphologyTable.parse(await morphologyLoader(morphologyAssetPath));
      final engine = await openDictionaryEngine(
        factory: factory,
        path: target,
        morphology: morphology,
      );
      if (_disposed) {
        // **Disposed while the copy or open was in flight.** The engine was
        // opened after the widget that owned this controller went away, so
        // close it here rather than attach a ready database to nothing.
        await engine.close();
        _completeSettled();
        return;
      }
      _engine = engine;
      repository?.attachDictionary(engine);
      onEngineReady?.call(engine);
      _status = DictionaryStatus.ready;
      _progress = 1;
      _completeSettled();
      _notifyIfAlive();
    } on Object catch (error) {
      _error = error;
      _status = DictionaryStatus.failed;
      // A caller waiting in `attribution()` while the copy ran must be woken
      // so it can fail promptly rather than wait on a completer nothing will
      // ever complete.
      _completeSettled();
      _notifyIfAlive();
    }
  }

  void _completeSettled() {
    if (!_settled.isCompleted) _settled.complete();
  }

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // Wake anyone waiting inside `attribution()` while the copy was in flight;
    // they re-check `_disposed` and fail instead of waiting forever.
    _completeSettled();
    final engine = _engine;
    _engine = null;
    if (engine != null) unawaited(engine.close());
    super.dispose();
  }
}
