import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';
import 'package:lexilearn/ui/translator/translator_runtime.dart';

import '../../helpers/test_env.dart';
import '../../helpers/translation_env.dart';

class _Fixture {
  _Fixture({
    required this.controller,
    required this.runtime,
    required this.fetcher,
    required this.catalog,
    required this.downloader,
  });

  final TranslationBundleController controller;
  final FakeTranslatorRuntime runtime;
  final MemoryBundleFetcher fetcher;
  final TranslationCatalog catalog;
  final BundleDownloader downloader;
}

void main() {
  late TestHarness harness;
  late Directory root;
  late TranslationBundleStore store;

  setUp(() async {
    harness = await TestHarness.create();
    root = Directory.systemTemp.createTempSync('lexilearn_controller_');
    store = TranslationBundleStore(root);
  });

  tearDown(() async {
    await harness.dispose();
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {
      // Best effort; the OS temp cleaner removes stragglers.
    }
  });

  Future<_Fixture> createController({
    TranslationCatalog? catalog,
    Set<String> install = const <String>{},
    FakeTranslatorRuntime? runtime,
    MemoryBundleFetcher? fetcher,
    BundleDownloader? downloader,
    bool load = true,
    String? storedCode,
  }) async {
    final cat = catalog ?? buildTestCatalog();
    for (final code in install) {
      await installTestBundle(store, cat, code);
    }
    if (storedCode != null) {
      await harness.repository.setSetting(translationBundleSettingKey, storedCode);
    }
    final fakeFetcher = fetcher ?? (MemoryBundleFetcher()..serveCatalog(cat));
    final rt = runtime ?? FakeTranslatorRuntime();
    final dl = downloader ??
        BundleDownloader(
          store: store,
          fetcher: fakeFetcher,
          maxAttempts: 1,
          retryDelay: Duration.zero,
        );
    final controller = TranslationBundleController(
      catalog: cat,
      store: store,
      downloader: dl,
      repository: harness.repository,
      runtime: rt,
    );
    addTearDown(() {
      if (!controller.isClosed) controller.dispose();
    });
    if (load) await controller.load();
    return _Fixture(
      controller: controller,
      runtime: rt,
      fetcher: fakeFetcher,
      catalog: cat,
      downloader: dl,
    );
  }

  Future<void> until(bool Function() condition, String description) async {
    for (var i = 0; i < 500; i++) {
      if (condition()) return;
      await Future<void>.delayed(Duration.zero);
    }
    fail('Timed out waiting for $description');
  }

  group('disabled stand-in', () {
    test('exposes only the bundled Arabic bundle and never touches storage', () async {
      final controller =
          TranslationBundleController.disabled(repository: harness.repository);
      addTearDown(() {
        if (!controller.isClosed) controller.dispose();
      });

      expect(controller.loaded, isTrue);
      expect(controller.bundles.map((b) => b.code), <String>['ar']);
      expect(controller.installedBundles.map((b) => b.code), <String>['ar']);
      expect(controller.activeCode, 'ar');
      expect(controller.activeBundle.label, 'AR<==>EN');
      expect(controller.isInstalled('ar'), isTrue);
      expect(controller.isInstalled('es'), isFalse);

      await controller.load();
      expect(await controller.selectBundle('ar'), isFalse);
      expect(await controller.selectBundle('es'), isFalse);
      await controller.downloadBundle('es');
      await controller.deleteBundle('ar');
      controller.cancelDownload('es');
      expect(controller.isDownloading('es'), isFalse);
      expect(controller.errorFor('es'), isNull);
      expect(controller.progressOf('es'), 0);
      expect(controller.activeCode, 'ar');

      await controller.translate('مرحبا', toEnglish: true);
      expect(controller.status, TranslationStatus.failed);
      expect(controller.sourceText, 'مرحبا');
      expect(controller.translatedText, isEmpty);
      expect(controller.translationError, 'الترجمة غير متاحة في هذه النسخة.');
      expect(controller.translatedToEnglish, isFalse);

      await controller.translate('   ', toEnglish: true);
      expect(controller.status, TranslationStatus.idle);
      expect(controller.sourceText, isEmpty);
      expect(controller.translationError, isNull);

      expect(controller.isClosed, isFalse);
      controller.dispose();
      expect(controller.isClosed, isTrue);
    });
  });

  group('load', () {
    test('starts with only the bundled bundle before load reads the disk', () async {
      final fixture = await createController(
        install: const <String>{'es'},
        load: false,
      );

      expect(fixture.controller.loaded, isFalse);
      expect(fixture.controller.isInstalled('ar'), isTrue);
      expect(fixture.controller.isInstalled('es'), isFalse);
      expect(fixture.controller.activeCode, 'ar');

      await fixture.controller.load();
      expect(fixture.controller.loaded, isTrue);
      expect(fixture.controller.isInstalled('es'), isTrue);
      expect(
        fixture.controller.installedBundles.map((b) => b.code),
        <String>['ar', 'es'],
      );
    });

    test('promotes installed bundles and remembers the stored choice', () async {
      final fixture = await createController(
        install: const <String>{'es', 'fr'},
        storedCode: 'es',
      );

      expect(fixture.controller.loaded, isTrue);
      expect(fixture.controller.activeCode, 'es');
      expect(fixture.controller.activeBundle.label, 'ES<==>EN');
      expect(
        fixture.controller.installedBundles.map((b) => b.code),
        <String>['ar', 'es', 'fr'],
      );
    });

    test('ignores a stored bundle that is not installed', () async {
      final fixture = await createController(storedCode: 'fr');

      expect(fixture.controller.activeCode, 'ar');
      expect(fixture.controller.isInstalled('fr'), isFalse);
    });

    test('ignores an unknown stored code', () async {
      final fixture = await createController(storedCode: 'zz');

      expect(fixture.controller.activeCode, 'ar');
    });

    test('is safe to call twice', () async {
      final fixture = await createController(
        install: const <String>{'es'},
        storedCode: 'es',
      );
      await fixture.controller.load();
      expect(fixture.controller.activeCode, 'es');
      expect(
        fixture.controller.installedBundles.map((b) => b.code),
        <String>['ar', 'es'],
      );
    });

    test('a malformed manifest leaves the bundle uninstalled', () async {
      final manifest = store.manifestFile('es');
      await manifest.parent.create(recursive: true);
      await manifest.writeAsString('not json', flush: true);
      final fixture = await createController(storedCode: 'es');

      expect(fixture.controller.loaded, isTrue);
      expect(fixture.controller.isInstalled('es'), isFalse);
      expect(fixture.controller.activeCode, 'ar');
    });

    test('reads the real catalog and keeps its bundle order', () async {
      final real = TranslationCatalog.fromJsonString(
        File('assets/translation/catalog.json').readAsStringSync(),
      );
      expect(real.bundles, hasLength(54));
      final fixture = await createController(
        catalog: real,
        install: const <String>{'zh_hant', 'es'},
      );

      expect(fixture.controller.bundles, hasLength(54));
      expect(fixture.controller.bundles.first.code, 'ar');
      final expected = <String>[
        for (final bundle in real.bundles)
          if (const <String>{'ar', 'es', 'zh_hant'}.contains(bundle.code))
            bundle.code,
      ];
      expect(
        fixture.controller.installedBundles.map((b) => b.code).toList(),
        expected,
      );
      final zh = fixture.controller.activeBundle;
      expect(zh.label, 'AR<==>EN');
      expect(real.byCode('zh_hant')!.label, 'ZH-HANT<==>EN');
    });
  });

  group('selectBundle', () {
    test('switches to an installed bundle, persists the choice and clears the result',
        () async {
      final fixture = await createController(install: const <String>{'es'});
      final controller = fixture.controller;
      await controller.translate('مرحبا', toEnglish: true);
      expect(controller.status, TranslationStatus.done);

      var notifications = 0;
      controller.addListener(() => notifications++);
      expect(await controller.selectBundle('es'), isTrue);

      expect(controller.activeCode, 'es');
      expect(controller.activeBundle.label, 'ES<==>EN');
      expect(notifications, 1);
      expect(
        await harness.repository.setting(translationBundleSettingKey),
        'es',
      );
      expect(controller.status, TranslationStatus.idle);
      expect(controller.sourceText, isEmpty);
      expect(controller.translatedText, isEmpty);
      expect(controller.translationError, isNull);
    });

    test('choosing the already active bundle succeeds without persisting', () async {
      final fixture = await createController();
      var notifications = 0;
      fixture.controller.addListener(() => notifications++);

      expect(await fixture.controller.selectBundle('ar'), isTrue);
      expect(notifications, 0);
      expect(
        await harness.repository.setting(translationBundleSettingKey),
        isNull,
      );
    });

    test('refuses uninstalled and unknown bundles', () async {
      final fixture = await createController(install: const <String>{'es'});
      var notifications = 0;
      fixture.controller.addListener(() => notifications++);

      expect(await fixture.controller.selectBundle('fr'), isFalse);
      expect(await fixture.controller.selectBundle('zz'), isFalse);
      expect(fixture.controller.activeCode, 'ar');
      expect(notifications, 0);
      expect(
        await harness.repository.setting(translationBundleSettingKey),
        isNull,
      );
    });

    test('a stored selection survives a new controller over the same store',
        () async {
      final first = await createController(install: const <String>{'es'});
      expect(await first.controller.selectBundle('es'), isTrue);

      final second = await createController(install: const <String>{'es'});
      expect(second.controller.activeCode, 'es');
    });
  });

  group('modelFilesFor', () {
    test('serves the bundled bundle from /assets and downloaded ones from /models',
        () async {
      final fixture = await createController(
        install: const <String>{'es', 'fr'},
      );
      final controller = fixture.controller;
      final ar = controller.catalog.byCode('ar')!;
      final es = controller.catalog.byCode('es')!;
      final fr = controller.catalog.byCode('fr')!;

      final arToEnglish = controller.modelFilesFor(ar, ar.toEnglish);
      expect(arToEnglish.model, '/assets/translation/ar/ar-en/model.ar.bin');
      expect(arToEnglish.shortlist, '/assets/translation/ar/ar-en/lex.ar.bin');
      expect(arToEnglish.vocabs, <String>[
        '/assets/translation/ar/ar-en/vocab.ar.spm',
      ]);

      final arFromEnglish = controller.modelFilesFor(ar, ar.fromEnglish);
      expect(arFromEnglish.model, '/assets/translation/ar/en-ar/model.enar.bin');
      expect(arFromEnglish.shortlist, '/assets/translation/ar/en-ar/lex.enar.bin');
      expect(arFromEnglish.vocabs, <String>[
        '/assets/translation/ar/en-ar/vocab.enar.spm',
      ]);

      final esToEnglish = controller.modelFilesFor(es, es.toEnglish);
      expect(esToEnglish.model, '/models/es/es-en/model.es.bin');
      expect(esToEnglish.shortlist, '/models/es/es-en/lex.es.bin');
      expect(esToEnglish.vocabs, <String>['/models/es/es-en/vocab.es.spm']);

      final esFromEnglish = controller.modelFilesFor(es, es.fromEnglish);
      expect(esFromEnglish.model, '/models/es/en-es/model.enes.bin');
      expect(esFromEnglish.shortlist, '/models/es/en-es/lex.enes.bin');
      expect(esFromEnglish.vocabs, <String>['/models/es/en-es/vocab.enes.spm']);

      final frFromEnglish = controller.modelFilesFor(fr, fr.fromEnglish);
      expect(frFromEnglish.model, '/models/fr/en-fr/model.enfr.bin');
      expect(frFromEnglish.vocabs, <String>[
        '/models/fr/en-fr/srcvocab.enfr.spm',
        '/models/fr/en-fr/trgvocab.enfr.spm',
      ]);
    });
  });

  group('translate', () {
    test('translates Arabic into English through the bundled model files',
        () async {
      final fixture = await createController();
      final controller = fixture.controller;
      final statuses = <TranslationStatus>[];
      controller.addListener(() => statuses.add(controller.status));

      await controller.translate('  مرحبا  ', toEnglish: true);

      expect(statuses, <TranslationStatus>[
        TranslationStatus.translating,
        TranslationStatus.done,
      ]);
      expect(fixture.runtime.initializeCalls, 1);
      final call = fixture.runtime.calls.single;
      expect(call.from, 'ar');
      expect(call.to, 'en');
      expect(call.text, 'مرحبا');
      expect(call.files.model, '/assets/translation/ar/ar-en/model.ar.bin');
      expect(call.files.shortlist, '/assets/translation/ar/ar-en/lex.ar.bin');
      expect(call.files.vocabs, <String>[
        '/assets/translation/ar/ar-en/vocab.ar.spm',
      ]);
      expect(controller.status, TranslationStatus.done);
      expect(controller.isTranslating, isFalse);
      expect(controller.sourceText, 'مرحبا');
      expect(controller.translatedText, '[ar>en] مرحبا');
      expect(controller.translatedToEnglish, isTrue);
      expect(controller.translationError, isNull);
    });

    test('translates English into Arabic with the reverse direction', () async {
      final fixture = await createController();
      final controller = fixture.controller;

      await controller.translate('Hello', toEnglish: false);

      final call = fixture.runtime.calls.single;
      expect(call.from, 'en');
      expect(call.to, 'ar');
      expect(call.text, 'Hello');
      expect(call.files.model, '/assets/translation/ar/en-ar/model.enar.bin');
      expect(call.files.shortlist, '/assets/translation/ar/en-ar/lex.enar.bin');
      expect(call.files.vocabs, <String>[
        '/assets/translation/ar/en-ar/vocab.enar.spm',
      ]);
      expect(controller.translatedText, '[en>ar] Hello');
      expect(controller.translatedToEnglish, isFalse);
    });

    test('uses the active downloaded bundle served from /models', () async {
      final fixture = await createController(install: const <String>{'es'});
      final controller = fixture.controller;
      await controller.selectBundle('es');

      await controller.translate('Hola', toEnglish: false);

      final call = fixture.runtime.calls.single;
      expect(call.from, 'en');
      expect(call.to, 'es');
      expect(call.files.model, '/models/es/en-es/model.enes.bin');
      expect(call.files.shortlist, '/models/es/en-es/lex.enes.bin');
      expect(call.files.vocabs, <String>['/models/es/en-es/vocab.enes.spm']);
      expect(controller.translatedText, '[en>es] Hola');
    });

    test('whitespace input clears the previous result without calling the runtime',
        () async {
      final fixture = await createController();
      final controller = fixture.controller;
      await controller.translate('مرحبا', toEnglish: true);
      expect(fixture.runtime.calls, hasLength(1));

      await controller.translate('   \n\t ', toEnglish: true);

      expect(fixture.runtime.calls, hasLength(1));
      expect(controller.status, TranslationStatus.idle);
      expect(controller.sourceText, isEmpty);
      expect(controller.translatedText, isEmpty);
      expect(controller.translationError, isNull);
    });

    test('maps runtime exceptions to Arabic messages', () async {
      Future<String?> errorFor(String message) async {
        final runtime = FakeTranslatorRuntime(
          onTranslate: ({
            required String from,
            required String to,
            required String text,
            required TranslationModelFiles files,
          }) async {
            throw TranslatorRuntimeException(message);
          },
        );
        final fixture = await createController(runtime: runtime);
        await fixture.controller.translate('Hello', toEnglish: false);
        expect(fixture.controller.status, TranslationStatus.failed);
        expect(fixture.controller.translatedText, isEmpty);
        expect(fixture.controller.translatedToEnglish, isFalse);
        expect(fixture.controller.sourceText, 'Hello');
        return fixture.controller.translationError;
      }

      expect(
        await errorFor('Translation timed out'),
        'انتهت مهلة الترجمة. حاول مرة أخرى.',
      );
      expect(
        await errorFor('Timeout waiting for worker'),
        'انتهت مهلة الترجمة. حاول مرة أخرى.',
      );
      expect(
        await errorFor('Translator is not available'),
        'الترجمة غير متاحة على هذا الجهاز.',
      );
      expect(
        await errorFor('Model missing'),
        'الترجمة غير متاحة على هذا الجهاز.',
      );
      expect(
        await errorFor('model file failed to load'),
        'تعذّر تجهيز ملفات الترجمة. أعد تنزيل الحزمة.',
      );
      expect(
        await errorFor('vocab load error'),
        'تعذّر تجهيز ملفات الترجمة. أعد تنزيل الحزمة.',
      );
      expect(
        await errorFor('unexpected explosion'),
        'تعذّر إكمال الترجمة. حاول مرة أخرى.',
      );
    });

    test('maps a failing initialize to the same Arabic messages', () async {
      final runtime = FakeTranslatorRuntime(
        onInitialize: () async {
          throw const TranslatorRuntimeException('Translation timed out');
        },
      );
      final fixture = await createController(runtime: runtime);

      await fixture.controller.translate('Hello', toEnglish: false);

      expect(fixture.controller.status, TranslationStatus.failed);
      expect(
        fixture.controller.translationError,
        'انتهت مهلة الترجمة. حاول مرة أخرى.',
      );
      expect(runtime.calls, isEmpty);
    });

    test('maps a non-runtime exception to the generic message', () async {
      final runtime = FakeTranslatorRuntime(
        onTranslate: ({
          required String from,
          required String to,
          required String text,
          required TranslationModelFiles files,
        }) async {
          throw StateError('boom');
        },
      );
      final fixture = await createController(runtime: runtime);

      await fixture.controller.translate('Hello', toEnglish: false);

      expect(fixture.controller.status, TranslationStatus.failed);
      expect(
        fixture.controller.translationError,
        'تعذّر إكمال الترجمة. حاول مرة أخرى.',
      );
      expect(fixture.controller.translatedText, isEmpty);
    });

    test('a stale response cannot overwrite a newer request', () async {
      final first = Completer<void>();
      final runtime = FakeTranslatorRuntime(
        onTranslate: ({
          required String from,
          required String to,
          required String text,
          required TranslationModelFiles files,
        }) async {
          if (text == 'first') {
            await first.future;
            return 'stale';
          }
          return 'fresh';
        },
      );
      final fixture = await createController(runtime: runtime);
      final controller = fixture.controller;

      final pending = controller.translate('first', toEnglish: false);
      await until(() => controller.isTranslating && runtime.calls.length == 1,
          'first request in flight');
      await controller.translate('second', toEnglish: false);
      expect(controller.translatedText, 'fresh');

      first.complete();
      await pending;

      expect(controller.status, TranslationStatus.done);
      expect(controller.sourceText, 'second');
      expect(controller.translatedText, 'fresh');
    });

    test('clearing while a request is in flight drops its answer', () async {
      final gate = Completer<void>();
      final runtime = FakeTranslatorRuntime(
        onTranslate: ({
          required String from,
          required String to,
          required String text,
          required TranslationModelFiles files,
        }) async {
          await gate.future;
          return 'late';
        },
      );
      final fixture = await createController(runtime: runtime);
      final controller = fixture.controller;

      final pending = controller.translate('Hello', toEnglish: false);
      await until(() => runtime.calls.length == 1, 'request in flight');
      controller.clearTranslation();
      expect(controller.status, TranslationStatus.idle);

      gate.complete();
      await pending;

      expect(controller.status, TranslationStatus.idle);
      expect(controller.translatedText, isEmpty);
      expect(controller.sourceText, isEmpty);
    });

    test('switching bundle while a request is in flight drops its answer',
        () async {
      final gate = Completer<void>();
      final runtime = FakeTranslatorRuntime(
        onTranslate: ({
          required String from,
          required String to,
          required String text,
          required TranslationModelFiles files,
        }) async {
          await gate.future;
          return 'late';
        },
      );
      final fixture = await createController(
        install: const <String>{'es'},
        runtime: runtime,
      );
      final controller = fixture.controller;

      final pending = controller.translate('Hello', toEnglish: false);
      await until(() => runtime.calls.length == 1, 'request in flight');
      await controller.selectBundle('es');
      gate.complete();
      await pending;

      expect(controller.activeCode, 'es');
      expect(controller.status, TranslationStatus.idle);
      expect(controller.translatedText, isEmpty);
    });

    test('clearTranslation resets state once and is a no-op when already idle',
        () async {
      final fixture = await createController();
      final controller = fixture.controller;
      var notifications = 0;
      controller.addListener(() => notifications++);
      controller.clearTranslation();
      expect(notifications, 0);

      await controller.translate('Hello', toEnglish: false);
      final afterTranslate = notifications;
      controller.clearTranslation();
      expect(controller.status, TranslationStatus.idle);
      expect(notifications, afterTranslate + 1);
      controller.clearTranslation();
      expect(notifications, afterTranslate + 1);
    });
  });

  group('arabicRuntimeError', () {
    test('maps technical wording to the four Arabic sentences', () {
      String map(String message) =>
          arabicRuntimeError(TranslatorRuntimeException(message));
      expect(map('Timed out'), 'انتهت مهلة الترجمة. حاول مرة أخرى.');
      expect(map('TIMEOUT'), 'انتهت مهلة الترجمة. حاول مرة أخرى.');
      expect(map('engine not available'), 'الترجمة غير متاحة على هذا الجهاز.');
      expect(map('Model missing'), 'الترجمة غير متاحة على هذا الجهاز.');
      expect(map('model file failed to load'),
          'تعذّر تجهيز ملفات الترجمة. أعد تنزيل الحزمة.');
      expect(map('vocab error'), 'تعذّر تجهيز ملفات الترجمة. أعد تنزيل الحزمة.');
      expect(map('file error'), 'تعذّر تجهيز ملفات الترجمة. أعد تنزيل الحزمة.');
      expect(map('something else'), 'تعذّر إكمال الترجمة. حاول مرة أخرى.');
    });
  });

  group('downloadBundle', () {
    test('downloads, installs and reports progress through the real downloader',
        () async {
      final fixture = await createController();
      final controller = fixture.controller;
      var sawDownloading = false;
      var maxFraction = 0.0;
      controller.addListener(() {
        if (controller.isDownloading('es')) sawDownloading = true;
        maxFraction = maxFraction > controller.progressOf('es')
            ? maxFraction
            : controller.progressOf('es');
      });

      await controller.downloadBundle('es');

      expect(sawDownloading, isTrue);
      expect(maxFraction, greaterThan(0));
      expect(controller.isDownloading('es'), isFalse);
      expect(controller.isInstalled('es'), isTrue);
      expect(controller.errorFor('es'), isNull);
      expect(controller.activeCode, 'ar');
      expect(
        fixture.fetcher.requests.map((r) => r.url),
        fixture.catalog
            .byCode('es')!
            .directions
            .expand((d) => d.files)
            .map(fixture.catalog.remoteUrl),
      );
      final record = await store.readRecord('es');
      expect(record, isNotNull);
      expect(record!.directionFileSizes.keys.toSet(), <String>{'es-en', 'en-es'});
      expect(
        await store.installedCodes(fixture.catalog),
        <String>{'ar', 'es'},
      );
      expect(store.modelFile('es', 'es-en', 'model.es.bin').existsSync(), isTrue);

      // The freshly downloaded bundle can be selected and used right away.
      expect(await controller.selectBundle('es'), isTrue);
      await controller.translate('Hola', toEnglish: false);
      expect(fixture.runtime.calls.single.to, 'es');
    });

    test('ignores bundled, already installed and unknown codes', () async {
      final fixture = await createController(install: const <String>{'es'});
      final controller = fixture.controller;
      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.downloadBundle('ar');
      await controller.downloadBundle('es');
      await controller.downloadBundle('zz');

      expect(fixture.fetcher.requests, isEmpty);
      expect(notifications, 0);
      expect(controller.errorFor('ar'), isNull);
      expect(controller.errorFor('es'), isNull);
      expect(controller.errorFor('zz'), isNull);
      expect(controller.isDownloading('ar'), isFalse);
    });

    test('stores the downloader failure message and clears it on dismiss',
        () async {
      final fixture = await createController();
      final controller = fixture.controller;
      final es = fixture.catalog.byCode('es')!;
      fixture.fetcher.statusOverrides[fixture.catalog.remoteUrl(es.toEnglish.files.first)] =
          404;

      await controller.downloadBundle('es');

      expect(controller.isDownloading('es'), isFalse);
      expect(controller.isInstalled('es'), isFalse);
      expect(controller.progressOf('es'), 0);
      expect(controller.errorFor('es'), 'HTTP 404');
      expect(await store.installedCodes(fixture.catalog), <String>{'ar'});

      final before = controller.errorFor('es');
      controller.dismissError('es');
      expect(before, isNotNull);
      expect(controller.errorFor('es'), isNull);

      var notifications = 0;
      controller.addListener(() => notifications++);
      controller.dismissError('es');
      expect(notifications, 0);
    });

    test('a mismatch between downloader success and installed files is an error',
        () async {
      final scripted = ScriptedBundleDownloader(store: store);
      final fixture = await createController(downloader: scripted);

      await fixture.controller.downloadBundle('es');

      expect(scripted.started, <String>['es']);
      expect(fixture.controller.isDownloading('es'), isFalse);
      expect(fixture.controller.isInstalled('es'), isFalse);
      expect(
        fixture.controller.errorFor('es'),
        'The downloaded files failed verification',
      );
      expect(
        await harness.repository.setting(translationBundleSettingKey),
        isNull,
      );
    });

    test('cancel stops the download without an error and clears progress',
        () async {
      final gate = Completer<void>();
      final scripted = ScriptedBundleDownloader(store: store)
        ..onDownload = (String code, void Function(double) report,
            bool Function()? isCancelled) async {
          report(0.25);
          await gate.future;
          if (isCancelled?.call() ?? false) {
            throw const BundleDownloadCancelledException();
          }
          report(1);
        };
      final fixture = await createController(downloader: scripted);
      final controller = fixture.controller;

      controller.cancelDownload('es');
      expect(controller.isDownloading('es'), isFalse);

      final pending = controller.downloadBundle('es');
      await until(() => controller.progressOf('es') == 0.25, 'first progress');
      expect(controller.isDownloading('es'), isTrue);

      controller.cancelDownload('es');
      gate.complete();
      await pending;

      expect(controller.isDownloading('es'), isFalse);
      expect(controller.isInstalled('es'), isFalse);
      expect(controller.errorFor('es'), isNull);
      expect(scripted.started, <String>['es']);
    });
  });

  group('deleteBundle', () {
    test('removes a downloaded bundle and its files', () async {
      final fixture = await createController(install: const <String>{'es'});
      final controller = fixture.controller;
      final before = await harness.repository.setting(translationBundleSettingKey);

      await controller.deleteBundle('es');

      expect(controller.isInstalled('es'), isFalse);
      expect(store.bundleDir('es').existsSync(), isFalse);
      expect(await store.installedCodes(fixture.catalog), <String>{'ar'});
      expect(controller.activeCode, 'ar');
      expect(before, isNull);
      expect(
        await harness.repository.setting(translationBundleSettingKey),
        isNull,
      );
    });

    test('deleting the active bundle falls back to Arabic and persists it',
        () async {
      final fixture = await createController(install: const <String>{'es'});
      final controller = fixture.controller;
      await controller.selectBundle('es');
      await controller.translate('Hola', toEnglish: false);
      expect(controller.status, TranslationStatus.done);

      await controller.deleteBundle('es');

      expect(controller.activeCode, 'ar');
      expect(controller.activeBundle.label, 'AR<==>EN');
      expect(
        await harness.repository.setting(translationBundleSettingKey),
        'ar',
      );
      expect(controller.status, TranslationStatus.idle);
      expect(controller.translatedText, isEmpty);
    });

    test('falls back to the first installed bundle when Arabic is not bundled',
        () async {
      final catalog = TranslationCatalog(
        generated: 'v1',
        catalogVersion: 'v1',
        baseUrl: 'https://example.test/models',
        bundledLanguage: 'es',
        bundles: <TranslationBundleSpec>[
          testBundle('fr'),
          testBundle('es', isBundled: true, nameAr: 'الإسبانية', nameEn: 'Spanish'),
        ],
      );
      final fixture = await createController(
        catalog: catalog,
        install: const <String>{'fr'},
      );
      final controller = fixture.controller;
      expect(controller.activeCode, 'fr',
          reason: 'without Arabic the first installed bundle in catalog order '
              'is the fallback');
      expect(await controller.selectBundle('es'), isTrue);
      expect(await controller.selectBundle('fr'), isTrue);

      await controller.deleteBundle('fr');

      expect(controller.activeCode, 'es');
      expect(
        await harness.repository.setting(translationBundleSettingKey),
        'es',
      );
    });

    test('refuses the bundled bundle and ignores unknown codes', () async {
      final fixture = await createController(install: const <String>{'es'});
      final controller = fixture.controller;
      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.deleteBundle('ar');
      await controller.deleteBundle('zz');

      expect(controller.isInstalled('ar'), isTrue);
      expect(controller.isInstalled('es'), isTrue);
      expect(controller.activeCode, 'ar');
      expect(notifications, 0);
    });

    test('clears a stored error for the deleted bundle', () async {
      final scripted = ScriptedBundleDownloader(store: store)
        ..onDownload = (String code, void Function(double) report,
            bool Function()? isCancelled) async {
          throw const BundleDownloadException('HTTP 500');
        };
      final fixture = await createController(downloader: scripted);
      final controller = fixture.controller;
      await controller.downloadBundle('fr');
      expect(controller.errorFor('fr'), 'HTTP 500');

      await controller.deleteBundle('fr');

      expect(controller.errorFor('fr'), isNull);
      expect(controller.isInstalled('fr'), isFalse);
    });

    test('is ignored while that bundle is downloading', () async {
      final gate = Completer<void>();
      final scripted = ScriptedBundleDownloader(store: store)
        ..onDownload = (String code, void Function(double) report,
            bool Function()? isCancelled) async {
          report(0.4);
          await gate.future;
        };
      final fixture = await createController(downloader: scripted);
      final controller = fixture.controller;
      await installTestBundle(store, fixture.catalog, 'es');

      final pending = controller.downloadBundle('es');
      await until(() => controller.isDownloading('es'), 'download in flight');
      await controller.deleteBundle('es');

      expect(controller.isDownloading('es'), isTrue);
      gate.complete();
      await pending;

      expect(controller.isInstalled('es'), isTrue);
      expect(store.bundleDir('es').existsSync(), isTrue);
    });
  });

  group('dispose', () {
    test('disposes the runtime, closes the controller and ignores later calls',
        () async {
      final fixture = await createController(install: const <String>{'es'});
      final controller = fixture.controller;
      await controller.translate('Hello', toEnglish: false);
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(controller.isClosed, isTrue);
      expect(fixture.runtime.disposeCalls, 1);
      expect(fixture.runtime.disposed, isTrue);

      await controller.load();
      expect(await controller.selectBundle('es'), isFalse);
      await controller.downloadBundle('fr');
      await controller.deleteBundle('es');
      expect(controller.isInstalled('es'), isTrue);
      expect(controller.activeCode, 'ar');
      expect(fixture.fetcher.requests, isEmpty);
      expect(notifications, 0);
    });

    test('a request answered after dispose is dropped', () async {
      final gate = Completer<void>();
      final runtime = FakeTranslatorRuntime(
        onTranslate: ({
          required String from,
          required String to,
          required String text,
          required TranslationModelFiles files,
        }) async {
          await gate.future;
          return 'late';
        },
      );
      final fixture = await createController(runtime: runtime);
      final controller = fixture.controller;
      var notifications = 0;
      controller.addListener(() => notifications++);

      final pending = controller.translate('Hello', toEnglish: false);
      await until(() => runtime.calls.length == 1, 'request in flight');
      final beforeDispose = notifications;
      controller.dispose();
      gate.complete();
      await pending;
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, TranslationStatus.translating);
      expect(controller.translatedText, isEmpty);
      expect(notifications, beforeDispose);
      expect(runtime.disposeCalls, 1);
    });

    test('a failing runtime dispose is swallowed', () async {
      final runtime = FakeTranslatorRuntime(
        onDispose: () async {
          throw StateError('worker already gone');
        },
      );
      final fixture = await createController(runtime: runtime);

      fixture.controller.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(fixture.controller.isClosed, isTrue);
      expect(runtime.disposeCalls, 1);
    });

    test('a download in flight stops without notifying after dispose', () async {
      final gate = Completer<void>();
      final scripted = ScriptedBundleDownloader(store: store)
        ..onDownload = (String code, void Function(double) report,
            bool Function()? isCancelled) async {
          report(0.3);
          await gate.future;
        };
      final fixture = await createController(downloader: scripted);
      final controller = fixture.controller;
      final pending = controller.downloadBundle('es');
      await until(() => controller.isDownloading('es'), 'download in flight');
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.dispose();
      gate.complete();
      await pending;
      await Future<void>.delayed(Duration.zero);

      expect(controller.isClosed, isTrue);
      expect(controller.isInstalled('es'), isFalse);
      expect(notifications, 0);
    });
  });
}
