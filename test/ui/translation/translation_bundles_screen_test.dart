import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';
import 'package:lexilearn/ui/translation/translation_bundles_screen.dart';
import 'package:provider/provider.dart';

import '../../helpers/test_env.dart';
import '../../helpers/translation_env.dart';

const _title = 'حِزم الترجمة';
const _introTitle = 'ترجمة دون إنترنت';
const _introBody =
    'نزّل أي لغة مرة واحدة لتترجم بينها وبين الإنجليزية دون اتصال. '
    'العربية مدمجة مع التطبيق وجاهزة دائماً.';
const _bundledLabel = 'مدمجة مع التطبيق';
const _installedLabel = 'منزّلة على الجهاز';
const _notInstalledLabel = 'غير منزّلة';
const _activeLabel = 'اللغة النشطة للترجمة';
const _download = 'تنزيل';
const _delete = 'حذف';
const _cancel = 'إلغاء';
const _downloadFailed =
    'تعذّر تنزيل الحزمة. تحقق من الاتصال ثم أعد المحاولة.';
const _verificationFailed =
    'تعذّر التحقق من ملفات الحزمة. أعد التنزيل.';

ValueKey<String> _row(String code) =>
    ValueKey<String>('translation-bundle-row-$code');
ValueKey<String> _downloadKey(String code) =>
    ValueKey<String>('translation-download-$code');
ValueKey<String> _deleteKey(String code) =>
    ValueKey<String>('translation-delete-$code');
ValueKey<String> _cancelKey(String code) =>
    ValueKey<String>('translation-cancel-$code');

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create();
  });

  tearDown(() => harness.dispose());

  Future<
      ({
        TranslationBundleController controller,
        ScriptedBundleDownloader downloader,
        TranslationBundleStore store,
        TranslationCatalog catalog,
      })> createFixture(
    WidgetTester tester, {
    Set<String> install = const <String>{},
    String? storedCode,
  }) async {
    final root = createTempBundleRoot();
    final catalog = buildTestCatalog();
    final result = await tester.runAsync(() async {
      final store = TranslationBundleStore(root);
      for (final code in install) {
        await installTestBundle(store, catalog, code);
      }
      if (storedCode != null) {
        await harness.repository
            .setSetting(translationBundleSettingKey, storedCode);
      }
      final downloader = ScriptedBundleDownloader(store: store);
      final controller = TranslationBundleController(
        catalog: catalog,
        store: store,
        downloader: downloader,
        repository: harness.repository,
        runtime: FakeTranslatorRuntime(),
      );
      await controller.load();
      return (
        controller: controller,
        downloader: downloader,
        store: store,
        catalog: catalog,
      );
    });
    return result!;
  }

  Future<void> pumpScreen(
    WidgetTester tester,
    TranslationBundleController controller, {
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<TranslationBundleController>.value(
        value: controller,
        child: MaterialApp(
          theme: theme ?? AppTheme.light(),
          builder: (BuildContext context, Widget? child) => Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
          home: const TranslationBundlesScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  /// Alternates real event-loop turns with frames until [condition] holds.
  Future<void> waitFor(
    WidgetTester tester,
    bool Function() condition,
    String description,
  ) async {
    for (var i = 0; i < 400; i++) {
      if (condition()) {
        await tester.pump();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
    fail('Timed out waiting for $description');
  }

  Future<void> waitForSetting(WidgetTester tester, String expected) async {
    for (var i = 0; i < 400; i++) {
      final value = await tester.runAsync(
        () => harness.repository.setting(translationBundleSettingKey),
      );
      if (value == expected) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
    fail('The translation bundle setting never became $expected');
  }

  Finder inRow(String code, Finder matching) =>
      find.descendant(of: find.byKey(_row(code)), matching: matching);

  testWidgets('lists bundles with bundled, installed and not-installed states',
      (tester) async {
    useAPhone(tester);
    final fixture = await createFixture(
      tester,
      install: const <String>{'es'},
      storedCode: 'es',
    );
    await pumpScreen(tester, fixture.controller);

    expect(find.text(_title), findsOneWidget);
    expect(find.text(_introTitle), findsOneWidget);
    expect(find.text(_introBody), findsOneWidget);
    expect(find.byKey(_row('ar')), findsOneWidget);
    expect(find.byKey(_row('es')), findsOneWidget);
    expect(find.byKey(_row('fr')), findsOneWidget);

    // Arabic: bundled, not deletable, not the active bundle right now.
    expect(inRow('ar', find.text('AR<==>EN')), findsOneWidget);
    expect(inRow('ar', find.text('العربية')), findsOneWidget);
    expect(inRow('ar', find.text('Arabic')), findsOneWidget);
    expect(inRow('ar', find.text(_bundledLabel)), findsOneWidget);
    expect(inRow('ar', find.byIcon(Icons.verified_rounded)), findsOneWidget);
    expect(inRow('ar', find.text(_activeLabel)), findsNothing);
    expect(find.byKey(_downloadKey('ar')), findsNothing);
    expect(find.byKey(_deleteKey('ar')), findsNothing);
    expect(find.byKey(_cancelKey('ar')), findsNothing);

    // Spanish: installed, active, deletable.
    expect(inRow('es', find.text('ES<==>EN')), findsOneWidget);
    expect(inRow('es', find.text('الإسبانية')), findsOneWidget);
    expect(inRow('es', find.text('Spanish')), findsOneWidget);
    expect(inRow('es', find.text(_installedLabel)), findsOneWidget);
    expect(inRow('es', find.text(_activeLabel)), findsOneWidget);
    expect(find.byKey(_deleteKey('es')), findsOneWidget);
    expect(find.byKey(_downloadKey('es')), findsNothing);
    expect(inRow('es', find.byIcon(Icons.verified_rounded)), findsNothing);
    final deleteButton = tester.widget<IconButton>(find.byKey(_deleteKey('es')));
    expect(deleteButton.tooltip, _delete);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.delete_outline_rounded)).icon,
      Icons.delete_outline_rounded,
    );

    // French: not installed, can be downloaded.
    expect(inRow('fr', find.text('FR<==>EN')), findsOneWidget);
    expect(inRow('fr', find.text('الفرنسية')), findsOneWidget);
    expect(inRow('fr', find.text('French')), findsOneWidget);
    expect(inRow('fr', find.text(_notInstalledLabel)), findsOneWidget);
    expect(find.byKey(_downloadKey('fr')), findsOneWidget);
    expect(inRow('fr', find.text(_download)), findsOneWidget);
    expect(find.byKey(_deleteKey('fr')), findsNothing);
    expect(inRow('fr', find.text(_activeLabel)), findsNothing);

    expect(find.text(_activeLabel), findsOneWidget);
    expect(find.text(_download), findsOneWidget);
    expect(find.byIcon(Icons.verified_rounded), findsOneWidget);

    final lightRow = tester.widget<AppSurface>(find.byKey(_row('es')));
    expect(lightRow.fill, AppColors.surfaceLight);
    expect(fixture.controller.isInstalled('es'), isTrue);
  });

  testWidgets('tapping download shows progress, then the installed row',
      (tester) async {
    useAPhone(tester);
    final fixture = await createFixture(tester);
    await pumpScreen(tester, fixture.controller);
    // Files are on disk before the download finishes, but the controller has
    // not been told about them yet.
    await tester.runAsync(
      () => installTestBundle(fixture.store, fixture.catalog, 'es'),
    );

    final gate = Completer<void>();
    fixture.downloader.onDownload = (
      String code,
      void Function(double fraction) report,
      bool Function()? isCancelled,
    ) async {
      report(0.25);
      await gate.future;
      if (isCancelled?.call() ?? false) {
        throw const BundleDownloadCancelledException();
      }
      report(0.75);
    };

    expect(inRow('es', find.text(_notInstalledLabel)), findsOneWidget);
    expect(inRow('ar', find.text(_activeLabel)), findsOneWidget);

    await tester.tap(find.byKey(_downloadKey('es')));
    await tester.pump();

    expect(fixture.downloader.started, <String>['es']);
    expect(inRow('es', find.text('جارٍ التنزيل… 25%')), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byKey(_row('es')),
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(bar.value, 0.25);
    expect(bar.color, AppColors.gold);
    expect(find.byKey(_cancelKey('es')), findsOneWidget);
    expect(find.byKey(_downloadKey('es')), findsNothing);
    expect(find.byKey(_deleteKey('es')), findsNothing);
    final cancelButton = tester.widget<IconButton>(find.byKey(_cancelKey('es')));
    expect(cancelButton.tooltip, _cancel);
    expect(inRow('es', find.text(_activeLabel)), findsNothing);

    gate.complete();
    await waitFor(tester, () => fixture.controller.isInstalled('es'),
        'the bundle to install');

    expect(inRow('es', find.text(_installedLabel)), findsOneWidget);
    expect(find.byKey(_deleteKey('es')), findsOneWidget);
    expect(find.byKey(_cancelKey('es')), findsNothing);
    expect(find.byKey(_downloadKey('es')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(_row('es')),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsNothing,
    );
    expect(find.text(_downloadFailed), findsNothing);
    expect(find.text(_verificationFailed), findsNothing);
    expect(inRow('ar', find.text(_activeLabel)), findsOneWidget,
        reason: 'downloading does not switch the active language');
  });

  testWidgets('cancelling a download restores the download button silently',
      (tester) async {
    useAPhone(tester);
    final fixture = await createFixture(tester);
    await pumpScreen(tester, fixture.controller);

    final gate = Completer<void>();
    fixture.downloader.onDownload = (
      String code,
      void Function(double fraction) report,
      bool Function()? isCancelled,
    ) async {
      report(0.3);
      await gate.future;
      if (isCancelled?.call() ?? false) {
        throw const BundleDownloadCancelledException();
      }
      report(1);
    };

    await tester.tap(find.byKey(_downloadKey('es')));
    await tester.pump();
    expect(inRow('es', find.text('جارٍ التنزيل… 30%')), findsOneWidget);
    expect(find.byKey(_cancelKey('es')), findsOneWidget);

    await tester.tap(find.byKey(_cancelKey('es')));
    await tester.pump();
    gate.complete();
    await waitFor(tester, () => !fixture.controller.isDownloading('es'),
        'the cancelled download to stop');

    expect(fixture.controller.isInstalled('es'), isFalse);
    expect(inRow('es', find.text(_notInstalledLabel)), findsOneWidget);
    expect(find.byKey(_downloadKey('es')), findsOneWidget);
    expect(find.byKey(_cancelKey('es')), findsNothing);
    expect(find.byKey(_deleteKey('es')), findsNothing);
    expect(find.text(_downloadFailed), findsNothing);
    expect(find.text(_verificationFailed), findsNothing);
    expect(fixture.downloader.started, <String>['es']);
  });

  testWidgets('a failed download shows the Arabic error and a retry clears it',
      (tester) async {
    useAPhone(tester);
    final fixture = await createFixture(tester);
    await pumpScreen(tester, fixture.controller);

    fixture.downloader.onDownload = (
      String code,
      void Function(double fraction) report,
      bool Function()? isCancelled,
    ) async {
      report(0.5);
      throw const BundleDownloadException('HTTP 500');
    };

    await tester.tap(find.byKey(_downloadKey('es')));
    await tester.pump();
    await waitFor(tester, () => fixture.controller.errorFor('es') != null,
        'the download error');

    expect(inRow('es', find.text(_downloadFailed)), findsOneWidget);
    expect(inRow('es', find.text(_notInstalledLabel)), findsOneWidget);
    expect(find.byKey(_downloadKey('es')), findsOneWidget);
    expect(find.byKey(_cancelKey('es')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(_row('es')),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsNothing,
    );

    // The next attempt succeeds.
    await tester.runAsync(
      () => installTestBundle(fixture.store, fixture.catalog, 'es'),
    );
    fixture.downloader.onDownload = null;

    await tester.tap(find.byKey(_downloadKey('es')));
    await tester.pump();
    await waitFor(tester, () => fixture.controller.isInstalled('es'),
        'the retried download to install');

    expect(inRow('es', find.text(_installedLabel)), findsOneWidget);
    expect(find.text(_downloadFailed), findsNothing);
    expect(find.byKey(_deleteKey('es')), findsOneWidget);
    expect(fixture.downloader.started, <String>['es', 'es']);
  });

  testWidgets('a bundle whose files fail verification shows the verification error',
      (tester) async {
    useAPhone(tester);
    final fixture = await createFixture(tester);
    await pumpScreen(tester, fixture.controller);

    // The downloader reports success but nothing was installed on disk.
    await tester.tap(find.byKey(_downloadKey('es')));
    await tester.pump();
    await waitFor(tester, () => fixture.controller.errorFor('es') != null,
        'the verification error');

    expect(inRow('es', find.text(_verificationFailed)), findsOneWidget);
    expect(inRow('es', find.text(_notInstalledLabel)), findsOneWidget);
    expect(find.byKey(_downloadKey('es')), findsOneWidget);
    expect(find.text(_downloadFailed), findsNothing);
    expect(fixture.controller.isInstalled('es'), isFalse);
  });

  testWidgets('deleting the active bundle falls back to Arabic and frees the row',
      (tester) async {
    useAPhone(tester);
    final fixture = await createFixture(
      tester,
      install: const <String>{'es'},
      storedCode: 'es',
    );
    await pumpScreen(tester, fixture.controller);
    expect(inRow('es', find.text(_activeLabel)), findsOneWidget);

    await tester.tap(find.byKey(_deleteKey('es')));
    await tester.pump();
    await waitFor(
      tester,
      () => !fixture.controller.isInstalled('es') &&
          fixture.controller.activeCode == 'ar',
      'the bundle to be deleted',
    );
    await waitForSetting(tester, 'ar');
    await tester.pump();

    expect(inRow('es', find.text(_notInstalledLabel)), findsOneWidget);
    expect(find.byKey(_downloadKey('es')), findsOneWidget);
    expect(find.byKey(_deleteKey('es')), findsNothing);
    expect(find.byKey(_cancelKey('es')), findsNothing);
    expect(inRow('es', find.text(_activeLabel)), findsNothing);
    expect(inRow('ar', find.text(_activeLabel)), findsOneWidget);
    expect(find.text(_activeLabel), findsOneWidget);
    expect(fixture.store.bundleDir('es').existsSync(), isFalse);
    expect(
      await readOutsideFakeAsync(
        tester,
        () => harness.repository.setting(translationBundleSettingKey),
      ),
      'ar',
    );
  });

  testWidgets('the inert controller lists only the bundled bundle',
      (tester) async {
    useAPhone(tester);
    final controller =
        TranslationBundleController.disabled(repository: harness.repository);
    addTearDown(() {
      if (!controller.isClosed) controller.dispose();
    });
    await pumpScreen(tester, controller);

    expect(find.byKey(_row('ar')), findsOneWidget);
    expect(find.byKey(_row('es')), findsNothing);
    expect(find.byKey(_row('fr')), findsNothing);
    expect(inRow('ar', find.text(_bundledLabel)), findsOneWidget);
    expect(inRow('ar', find.text(_activeLabel)), findsOneWidget);
    expect(find.byIcon(Icons.verified_rounded), findsOneWidget);
    expect(find.text(_download), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('renders in dark mode with the dark row surfaces', (tester) async {
    useAPhone(tester);
    final fixture = await createFixture(
      tester,
      install: const <String>{'es'},
      storedCode: 'es',
    );
    await pumpScreen(tester, fixture.controller, theme: AppTheme.dark());

    expect(find.text(_title), findsOneWidget);
    expect(find.text(_introTitle), findsOneWidget);
    expect(inRow('ar', find.text(_bundledLabel)), findsOneWidget);
    expect(inRow('es', find.text(_installedLabel)), findsOneWidget);
    expect(inRow('fr', find.text(_notInstalledLabel)), findsOneWidget);
    expect(inRow('es', find.text(_activeLabel)), findsOneWidget);

    for (final code in <String>['ar', 'es', 'fr']) {
      final surface = tester.widget<AppSurface>(find.byKey(_row(code)));
      expect(surface.fill, AppColors.surfaceDarkAlt, reason: code);
    }
  });
}
