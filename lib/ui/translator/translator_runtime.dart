import 'dart:async';

import 'package:flutter/services.dart';

/// The model files for one translation direction.
///
/// Each entry is a root-relative URL path served by the Android WebView host
/// on its virtual origin (`https://lexilearn.invalid`):
///
///  * bundled models: `/assets/translation/<lang>/<direction>/<file>`
///  * downloaded language bundles: `/models/<lang>/<direction>/<file>`
class TranslationModelFiles {
  const TranslationModelFiles({
    required this.model,
    required this.shortlist,
    required this.vocabs,
  });

  /// Transformer weights, e.g. `model.aren.intgemm.alphas.bin`.
  final String model;

  /// Lexical shortlist, e.g. `lex.50.50.aren.s2t.bin`.
  final String shortlist;

  /// SentencePiece vocabulary path(s): one shared file or one per language.
  final List<String> vocabs;

  Map<String, Object?> toMap() => <String, Object?>{
    'model': model,
    'shortlist': shortlist,
    'vocabs': vocabs,
  };
}

/// A translation runtime failure with a technical, human-readable [message].
///
/// Messages are English diagnostics; the UI layer localizes what it shows.
class TranslatorRuntimeException implements Exception {
  const TranslatorRuntimeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Offline translation engine contract.
abstract class TranslatorRuntime {
  /// Loads the engine. Safe to call repeatedly; a failed attempt may be
  /// retried.
  Future<void> initialize();

  /// Translates [text] from [from] to [to] using [files].
  Future<String> translate({
    required String from,
    required String to,
    required String text,
    required TranslationModelFiles files,
  });

  /// Releases the engine. Best effort; completes normally when no native
  /// plugin is present.
  Future<void> dispose();
}

/// [TranslatorRuntime] backed by the Android `com.lexilearn/translator`
/// method channel (see `TranslatorWebHost.kt` on the native side).
///
/// Native error codes are converted to [TranslatorRuntimeException]; the
/// message carries the native failure text (`PlatformException.message`).
/// Passing [timeout] overrides all three default timeouts (45 s initialize,
/// 120 s translate, 10 s dispose), which is mainly useful in tests.
class MethodChannelTranslatorRuntime implements TranslatorRuntime {
  MethodChannelTranslatorRuntime({
    MethodChannel channel = const MethodChannel('com.lexilearn/translator'),
    Duration? timeout,
  }) : // The public parameter is `channel`; the field stays private.
       // ignore: prefer_initializing_formals
       _channel = channel,
       _initializeTimeout = timeout ?? const Duration(seconds: 45),
       _translateTimeout = timeout ?? const Duration(seconds: 120),
       _disposeTimeout = timeout ?? const Duration(seconds: 10);

  final MethodChannel _channel;
  final Duration _initializeTimeout;
  final Duration _translateTimeout;
  final Duration _disposeTimeout;

  bool _initialized = false;
  Future<void>? _initializing;

  /// Bumped by [dispose] so an in-flight [initialize] from before the dispose
  /// can never mark the runtime as initialized again.
  int _generation = 0;

  int _nextRequestId = 0;

  @override
  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    final inFlight = _initializing;
    if (inFlight != null) return inFlight;
    final generation = _generation;
    final future = _doInitialize(generation);
    _initializing = future;
    return future;
  }

  Future<void> _doInitialize(int generation) async {
    try {
      await _channel
          .invokeMethod<void>('initialize')
          .timeout(_initializeTimeout);
      if (generation == _generation) _initialized = true;
    } on TimeoutException {
      throw const TranslatorRuntimeException(
        'Translation engine initialization timed out',
      );
    } on PlatformException catch (e) {
      throw TranslatorRuntimeException(_platformMessage(e));
    } on MissingPluginException {
      throw const TranslatorRuntimeException(
        'Translation is not available on this platform',
      );
    } finally {
      if (generation == _generation) _initializing = null;
    }
  }

  @override
  Future<String> translate({
    required String from,
    required String to,
    required String text,
    required TranslationModelFiles files,
  }) async {
    final id = 't${++_nextRequestId}';
    try {
      final translated = await _channel
          .invokeMethod<String>('translate', <String, Object?>{
            'id': id,
            'from': from,
            'to': to,
            'text': text,
            'files': files.toMap(),
          })
          .timeout(_translateTimeout);
      if (translated == null) {
        throw const TranslatorRuntimeException(
          'The translation engine returned no text',
        );
      }
      return translated;
    } on TimeoutException {
      throw const TranslatorRuntimeException('Translation timed out');
    } on PlatformException catch (e) {
      if (e.code == 'NOT_READY') {
        // The native WebView is gone (renderer crash or a fatal page error)
        // or was never initialized. Forget the cached success so the next
        // initialize() really rebuilds the engine.
        _initialized = false;
      }
      throw TranslatorRuntimeException(_platformMessage(e));
    } on MissingPluginException {
      throw const TranslatorRuntimeException(
        'Translation is not available on this platform',
      );
    }
  }

  @override
  Future<void> dispose() async {
    _generation++;
    _initialized = false;
    _initializing = null;
    try {
      await _channel.invokeMethod<void>('dispose').timeout(_disposeTimeout);
    } on PlatformException {
      // Best effort: the native host may already be gone.
    } on MissingPluginException {
      // Best effort: no native host on this platform.
    } on TimeoutException {
      // Best effort: never keep teardown waiting on an unresponsive host.
    }
  }

  String _platformMessage(PlatformException e) {
    final message = e.message;
    if (message != null && message.isNotEmpty) return message;
    if (e.code.isNotEmpty) return e.code;
    return 'Translation failed';
  }
}
