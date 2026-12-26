import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/home/home_screen.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';

import '../helpers/test_env.dart';
import '../helpers/translation_env.dart';

const _sheetTitle = 'لغة الترجمة';
const _activeLabel = 'اللغة الحالية';
const _hint =
    'تظهر هنا اللغات المنزّلة فقط. لإضافة لغات أخرى اذهب إلى الإعدادات ثم حِزم الترجمة.';

final Finder _packPill =
    find.byKey(const ValueKey<String>('home-pack-pill'));

Finder _option(String code) =>
    find.byKey(ValueKey<String>('translation-bundle-option-$code'));

Finder _inHome(String text) =>
    find.descendant(of: find.byType(HomeScreen), matching: find.text(text));

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create();
  });

  tearDown(() => harness.dispose());

  Future<
      ({
        TranslationBundleController controller,
        TranslationCatalog catalog,
        TranslationBundleStore store,
      })> createFixture(
    WidgetTester tester, {
    Set<String> install = const <String>{},
  }) async {
    final root = createTempBundleRoot();
    final catalog = buildTestCatalog();
    final result = await tester.runAsync(() async {
      final store = TranslationBundleStore(root);
      for (final code in install) {
        await installTestBundle(store, catalog, code);
      }
      final controller = _newController(store, catalog, harness.repository);
      await controller.load();
      return (controller: controller, catalog: catalog, store: store);
    });
    return result!;
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(_packPill);
    await tester.pumpAndSettle();
  }

  testWidgets('tapping the pill offers only installed bundles and marks the active one',
      (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    await pumpShell(tester, harness.repository, translation: fixture.controller);

    expect(find.descendant(of: _packPill, matching: find.text('AR<==>EN')),
        findsOneWidget);
    await openSheet(tester);

    expect(find.text(_sheetTitle), findsOneWidget);
    expect(find.text('اختر الحزمة'), findsNothing,
        reason: 'the old study-pack picker copy is gone');
    expect(_option('ar'), findsOneWidget);
    expect(_option('es'), findsOneWidget);
    expect(_option('fr'), findsNothing,
        reason: 'uninstalled bundles are not listed on Home');
    expect(find.text(_activeLabel), findsOneWidget);
    expect(
      find.descendant(
        of: _option('ar'),
        matching: find.text(_activeLabel),
      ),
      findsOneWidget,
    );
    expect(find.text(_hint), findsOneWidget);
    expect(find.text('AR<==>EN'), findsNWidgets(2),
        reason: 'the pill behind the sheet and the sheet option');
    expect(find.text('ES<==>EN'), findsOneWidget);
    expect(find.text('العربية · Arabic'), findsOneWidget);
    expect(find.text('الإسبانية · Spanish'), findsOneWidget);
  });

  testWidgets('choosing another installed bundle updates Home and persists the choice',
      (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    await pumpShell(tester, harness.repository, translation: fixture.controller);
    expect(_inHome('AR<==>EN'), findsOneWidget);

    await openSheet(tester);
    await tester.tap(_option('es'));
    await tester.pumpAndSettle();

    expect(find.text(_sheetTitle), findsNothing);
    expect(fixture.controller.activeCode, 'es');
    expect(_inHome('ES<==>EN'), findsOneWidget);
    expect(_inHome('AR<==>EN'), findsNothing);
    expect(
      await readOutsideFakeAsync(
        tester,
        () => harness.repository.setting(translationBundleSettingKey),
      ),
      'es',
      reason: 'the translation bundle is remembered separately from study packs',
    );
  });

  testWidgets('the chosen bundle survives remounting the app', (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    await pumpShell(tester, harness.repository, translation: fixture.controller);
    await openSheet(tester);
    await tester.tap(_option('es'));
    await tester.pumpAndSettle();
    expect(
      await readOutsideFakeAsync(
        tester,
        () => harness.repository.setting(translationBundleSettingKey),
      ),
      'es',
    );

    // Unmount the first app (it owns and disposes the first controller).
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final second = await tester.runAsync(() async {
      final controller =
          _newController(fixture.store, fixture.catalog, harness.repository);
      await controller.load();
      return controller;
    });
    await pumpShell(tester, harness.repository, translation: second);

    expect(second!.activeCode, 'es');
    expect(_inHome('ES<==>EN'), findsOneWidget);
    expect(_inHome('AR<==>EN'), findsNothing);
  });

  testWidgets('the sheet lists only the bundled bundle when nothing else is installed',
      (tester) async {
    final fixture = await createFixture(tester);
    await pumpShell(tester, harness.repository, translation: fixture.controller);

    await openSheet(tester);

    expect(_option('ar'), findsOneWidget);
    expect(_option('es'), findsNothing);
    expect(_option('fr'), findsNothing);
    expect(find.text('العربية · Arabic'), findsOneWidget);
    expect(find.text(_hint), findsOneWidget);
  });

  testWidgets('choosing the active bundle leaves the setting alone', (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    await pumpShell(tester, harness.repository, translation: fixture.controller);

    await openSheet(tester);
    await tester.tap(_option('ar'));
    await tester.pumpAndSettle();

    expect(find.text(_sheetTitle), findsNothing);
    expect(fixture.controller.activeCode, 'ar');
    expect(_inHome('AR<==>EN'), findsOneWidget);
    expect(
      await readOutsideFakeAsync(
        tester,
        () => harness.repository.setting(translationBundleSettingKey),
      ),
      isNull,
    );
  });

  testWidgets('dismissing the sheet leaves the active bundle alone', (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    await pumpShell(tester, harness.repository, translation: fixture.controller);

    await openSheet(tester);
    await tester.tap(find.byTooltip('إغلاق'));
    await tester.pumpAndSettle();

    expect(find.text(_sheetTitle), findsNothing);
    expect(fixture.controller.activeCode, 'ar');
    expect(_inHome('AR<==>EN'), findsOneWidget);
    expect(_inHome('ES<==>EN'), findsNothing);
  });
}

TranslationBundleController _newController(
  TranslationBundleStore store,
  TranslationCatalog catalog,
  VocabRepository repository,
) {
  return TranslationBundleController(
    catalog: catalog,
    store: store,
    downloader: BundleDownloader(
      store: store,
      fetcher: MemoryBundleFetcher()..serveCatalog(catalog),
      maxAttempts: 1,
      retryDelay: Duration.zero,
    ),
    repository: repository,
    runtime: FakeTranslatorRuntime(),
  );
}
