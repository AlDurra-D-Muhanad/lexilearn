import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/ui/translator/translator_runtime.dart';

/// The Dart side of the `com.lexilearn/translator` method channel.
///
/// These tests pin the wire contract with `MainActivity` / `TranslatorWebHost`:
/// method names, argument shapes, request ids, error mapping and idempotent
/// lifecycle. The native WebView itself is exercised on a device, not here.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.lexilearn/translator');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const files = TranslationModelFiles(
    model: '/assets/translation/ar/ar-en/model.aren.intgemm.alphas.bin',
    shortlist: '/assets/translation/ar/ar-en/lex.50.50.aren.s2t.bin',
    vocabs: <String>['/assets/translation/ar/ar-en/vocab.aren.spm'],
  );

  final calls = <MethodCall>[];

  /// Registers a mock native handler that records every call.
  void mock(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, null);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('TranslationModelFiles', () {
    test('serializes to the map the native host expects', () {
      expect(files.toMap(), <String, Object?>{
        'model': '/assets/translation/ar/ar-en/model.aren.intgemm.alphas.bin',
        'shortlist': '/assets/translation/ar/ar-en/lex.50.50.aren.s2t.bin',
        'vocabs': <String>['/assets/translation/ar/ar-en/vocab.aren.spm'],
      });
    });
  });

  group('initialize', () {
    test(
      'invokes the native initialize method once and is idempotent',
      () async {
        mock((call) async => null);
        final runtime = MethodChannelTranslatorRuntime();

        await runtime.initialize();
        await runtime.initialize();
        await runtime.initialize();

        expect(calls, hasLength(1));
        expect(calls.single.method, 'initialize');
        expect(calls.single.arguments, isNull);
      },
    );

    test('concurrent callers share one in-flight native call', () async {
      final gate = Completer<void>();
      mock((call) async {
        await gate.future;
        return null;
      });
      final runtime = MethodChannelTranslatorRuntime();

      final first = runtime.initialize();
      final second = runtime.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(calls, hasLength(1));

      gate.complete();
      await Future.wait(<Future<void>>[first, second]);
      await runtime.initialize();
      expect(calls, hasLength(1));
    });

    test('a failed initialize is reported and can be retried', () async {
      var attempts = 0;
      mock((call) async {
        attempts++;
        if (attempts == 1) {
          throw PlatformException(
            code: 'INIT_TIMEOUT',
            message: 'The translation runtime did not become ready in time',
          );
        }
        return null;
      });
      final runtime = MethodChannelTranslatorRuntime();

      await expectLater(
        runtime.initialize(),
        throwsA(
          isA<TranslatorRuntimeException>().having(
            (e) => e.message,
            'message',
            'The translation runtime did not become ready in time',
          ),
        ),
      );

      await runtime.initialize();
      await runtime.initialize();
      expect(attempts, 2);
    });

    test('a timeout becomes a TranslatorRuntimeException', () async {
      mock((call) => Completer<Object?>().future);
      final runtime = MethodChannelTranslatorRuntime(
        timeout: const Duration(milliseconds: 30),
      );

      await expectLater(
        runtime.initialize(),
        throwsA(
          isA<TranslatorRuntimeException>().having(
            (e) => e.message,
            'message',
            contains('timed out'),
          ),
        ),
      );
    });
  });

  group('translate', () {
    test(
      'sends id, languages, text and files and returns the native text',
      () async {
        mock((call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'translate':
              return 'مرحبا';
            default:
              fail('unexpected method ${call.method}');
          }
        });
        final runtime = MethodChannelTranslatorRuntime();
        await runtime.initialize();

        final translated = await runtime.translate(
          from: 'ar',
          to: 'en',
          text: 'Hello',
          files: files,
        );
        expect(translated, 'مرحبا');

        final args = Map<String, Object?>.from(
          calls.singleWhere((c) => c.method == 'translate').arguments as Map,
        );
        expect(args, <String, Object?>{
          'id': 't1',
          'from': 'ar',
          'to': 'en',
          'text': 'Hello',
          'files': <String, Object?>{
            'model':
                '/assets/translation/ar/ar-en/model.aren.intgemm.alphas.bin',
            'shortlist': '/assets/translation/ar/ar-en/lex.50.50.aren.s2t.bin',
            'vocabs': <String>['/assets/translation/ar/ar-en/vocab.aren.spm'],
          },
        });
      },
    );

    test(
      'gives every request a fresh id, even after a failed request',
      () async {
        var translateCalls = 0;
        mock((call) async {
          if (call.method == 'initialize') return null;
          translateCalls++;
          if (translateCalls == 1) {
            throw PlatformException(
              code: 'TRANSLATION_FAILED',
              message: 'model missing',
            );
          }
          return 'ok';
        });
        final runtime = MethodChannelTranslatorRuntime();
        await runtime.initialize();

        await expectLater(
          runtime.translate(from: 'ar', to: 'en', text: 'one', files: files),
          throwsA(isA<TranslatorRuntimeException>()),
        );
        expect(
          await runtime.translate(
            from: 'ar',
            to: 'en',
            text: 'two',
            files: files,
          ),
          'ok',
        );

        final ids = calls
            .where((c) => c.method == 'translate')
            .map((c) => (c.arguments as Map)['id'])
            .toList();
        expect(ids, <String>['t1', 't2']);
      },
    );

    test('a PlatformException becomes a TranslatorRuntimeException with its '
        'message', () async {
      mock((call) async {
        if (call.method == 'initialize') return null;
        throw PlatformException(
          code: 'TRANSLATION_FAILED',
          message: 'Could not load model (HTTP 404)',
          details: null,
        );
      });
      final runtime = MethodChannelTranslatorRuntime();
      await runtime.initialize();

      await expectLater(
        runtime.translate(from: 'ar', to: 'en', text: 'Hello', files: files),
        throwsA(
          isA<TranslatorRuntimeException>().having(
            (e) => e.message,
            'message',
            'Could not load model (HTTP 404)',
          ),
        ),
      );
    });

    test(
      'a PlatformException without a message falls back to its code',
      () async {
        mock((call) async {
          if (call.method == 'initialize') return null;
          throw PlatformException(code: 'RUNTIME_CRASHED');
        });
        final runtime = MethodChannelTranslatorRuntime();
        await runtime.initialize();

        await expectLater(
          runtime.translate(from: 'ar', to: 'en', text: 'Hello', files: files),
          throwsA(
            isA<TranslatorRuntimeException>().having(
              (e) => e.message,
              'message',
              'RUNTIME_CRASHED',
            ),
          ),
        );
      },
    );

    test(
      'a null reply from the native side is an error, not an empty string',
      () async {
        mock((call) async {
          if (call.method == 'initialize') return null;
          return null;
        });
        final runtime = MethodChannelTranslatorRuntime();
        await runtime.initialize();

        await expectLater(
          runtime.translate(from: 'ar', to: 'en', text: 'Hello', files: files),
          throwsA(isA<TranslatorRuntimeException>()),
        );
      },
    );

    test(
      'NOT_READY forgets the cached initialization so initialize runs again',
      () async {
        var initializeCalls = 0;
        mock((call) async {
          if (call.method == 'initialize') {
            initializeCalls++;
            return null;
          }
          if (initializeCalls == 1) {
            throw PlatformException(
              code: 'NOT_READY',
              message: 'The translation runtime is not initialized',
            );
          }
          return 'Hello';
        });
        final runtime = MethodChannelTranslatorRuntime();

        await runtime.initialize();
        await expectLater(
          runtime.translate(from: 'ar', to: 'en', text: 'مرحبا', files: files),
          throwsA(
            isA<TranslatorRuntimeException>().having(
              (e) => e.message,
              'message',
              'The translation runtime is not initialized',
            ),
          ),
        );

        // The engine is rebuilt only because the cached success was forgotten.
        await runtime.initialize();
        expect(initializeCalls, 2);
        expect(
          await runtime.translate(
            from: 'ar',
            to: 'en',
            text: 'مرحبا',
            files: files,
          ),
          'Hello',
        );
      },
    );

    test('a timeout becomes a TranslatorRuntimeException', () async {
      mock((call) {
        if (call.method == 'initialize') {
          return Future<Object?>.value(null);
        }
        return Completer<Object?>().future;
      });
      final runtime = MethodChannelTranslatorRuntime(
        timeout: const Duration(milliseconds: 30),
      );
      await runtime.initialize();

      await expectLater(
        runtime.translate(from: 'ar', to: 'en', text: 'Hello', files: files),
        throwsA(
          isA<TranslatorRuntimeException>().having(
            (e) => e.message,
            'message',
            'Translation timed out',
          ),
        ),
      );
    });
  });

  group('missing plugin', () {
    test(
      'initialize and translate report the runtime as unavailable',
      () async {
        // No mock handler is registered, so the test messenger answers null and
        // MethodChannel throws MissingPluginException, as on a host without the
        // native implementation.
        final runtime = MethodChannelTranslatorRuntime();

        await expectLater(
          runtime.initialize(),
          throwsA(
            isA<TranslatorRuntimeException>().having(
              (e) => e.message,
              'message',
              contains('not available'),
            ),
          ),
        );
        await expectLater(
          runtime.translate(from: 'ar', to: 'en', text: 'Hello', files: files),
          throwsA(
            isA<TranslatorRuntimeException>().having(
              (e) => e.message,
              'message',
              contains('not available'),
            ),
          ),
        );
      },
    );
  });

  group('dispose', () {
    test(
      'invokes the native dispose method and resets initialization',
      () async {
        mock((call) async => null);
        final runtime = MethodChannelTranslatorRuntime();

        await runtime.initialize();
        await runtime.dispose();
        expect(calls.map((c) => c.method), <String>['initialize', 'dispose']);
        expect(calls.last.arguments, isNull);

        await runtime.initialize();
        expect(calls.map((c) => c.method), <String>[
          'initialize',
          'dispose',
          'initialize',
        ]);
      },
    );

    test('completes normally when the plugin is missing', () async {
      final runtime = MethodChannelTranslatorRuntime();
      await expectLater(runtime.dispose(), completes);
    });

    test(
      'completes normally when the native side throws or never answers',
      () async {
        mock((call) async {
          throw PlatformException(code: 'RUNTIME_DISPOSED', message: 'gone');
        });
        final failing = MethodChannelTranslatorRuntime();
        await expectLater(failing.dispose(), completes);

        mock((call) => Completer<Object?>().future);
        final hung = MethodChannelTranslatorRuntime(
          timeout: const Duration(milliseconds: 30),
        );
        await expectLater(hung.dispose(), completes);
      },
    );

    test(
      'an initialize still in flight during dispose cannot mark it ready',
      () async {
        final initGate = Completer<Object?>();
        var initializeCalls = 0;
        mock((call) {
          if (call.method == 'initialize') {
            initializeCalls++;
            return initializeCalls == 1
                ? initGate.future
                : Future<Object?>.value(null);
          }
          return Future<Object?>.value(null);
        });
        final runtime = MethodChannelTranslatorRuntime();

        final firstInit = runtime.initialize();
        await Future<void>.delayed(Duration.zero);
        await runtime.dispose();

        initGate.complete(null);
        await firstInit;

        // The stale init must not have cached success: initialize really calls
        // native again.
        await runtime.initialize();
        expect(initializeCalls, 2);
      },
    );
  });
}
