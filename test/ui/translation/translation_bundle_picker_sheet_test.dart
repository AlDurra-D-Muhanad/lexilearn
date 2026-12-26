import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';
import 'package:lexilearn/ui/translation/translation_bundle_picker_sheet.dart';
import 'package:provider/provider.dart';

import '../../helpers/test_env.dart';
import '../../helpers/translation_env.dart';

const _title = 'لغة الترجمة';
const _closeTooltip = 'إغلاق';
const _activeLabel = 'اللغة الحالية';
const _hint =
    'تظهر هنا اللغات المنزّلة فقط. لإضافة لغات أخرى اذهب إلى الإعدادات ثم حِزم الترجمة.';

ValueKey<String> _option(String code) =>
    ValueKey<String>('translation-bundle-option-$code');

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create();
  });

  tearDown(() => harness.dispose());

  Future<
      ({
        TranslationBundleController controller,
        TranslationBundleStore store,
        TranslationCatalog catalog,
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
      final fetcher = MemoryBundleFetcher()..serveCatalog(catalog);
      final downloader = BundleDownloader(
        store: store,
        fetcher: fetcher,
        maxAttempts: 1,
        retryDelay: Duration.zero,
      );
      final controller = TranslationBundleController(
        catalog: catalog,
        store: store,
        downloader: downloader,
        repository: harness.repository,
        runtime: FakeTranslatorRuntime(),
      );
      await controller.load();
      return (controller: controller, store: store, catalog: catalog);
    });
    return result!;
  }

  Future<void> pumpPickerHost(
    WidgetTester tester,
    TranslationBundleController controller,
    void Function(String?) onResult, {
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
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: ElevatedButton(
                  key: const ValueKey<String>('open-picker'),
                  onPressed: () async {
                    final picked = await showTranslationBundlePickerSheet(
                      context: context,
                      controller: controller,
                    );
                    onResult(picked);
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openPicker(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey<String>('open-picker')));
    await tester.pumpAndSettle();
  }

  testWidgets('lists only installed bundles and marks the active one',
      (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    await pumpPickerHost(tester, fixture.controller, (_) {});
    await openPicker(tester);

    expect(find.text(_title), findsOneWidget);
    expect(find.byTooltip(_closeTooltip), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    expect(find.byKey(_option('ar')), findsOneWidget);
    expect(find.byKey(_option('es')), findsOneWidget);
    expect(find.byKey(_option('fr')), findsNothing,
        reason: 'a bundle that is not installed is not offered from Home');

    expect(find.text('AR<==>EN'), findsOneWidget);
    expect(find.text('ES<==>EN'), findsOneWidget);
    expect(find.text('العربية · Arabic'), findsOneWidget);
    expect(find.text('الإسبانية · Spanish'), findsOneWidget);
    expect(find.text('الفرنسية · French'), findsNothing);

    expect(find.text(_activeLabel), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(_option('ar')),
        matching: find.text(_activeLabel),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(_option('es')),
        matching: find.text(_activeLabel),
      ),
      findsNothing,
    );
    expect(find.text(_hint), findsOneWidget);

    final arSurface = tester.widget<AppSurface>(
      find.ancestor(
        of: find.byKey(_option('ar')),
        matching: find.byType(AppSurface),
      ),
    );
    final esSurface = tester.widget<AppSurface>(
      find.ancestor(
        of: find.byKey(_option('es')),
        matching: find.byType(AppSurface),
      ),
    );
    expect(arSurface.fill, AppColors.goldField);
    expect(arSurface.borderColor, AppColors.goldEdge);
    expect(esSurface.fill, AppColors.backgroundLight);
    expect(esSurface.borderColor, AppColors.borderLight);

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.button == true &&
            widget.properties.selected == true &&
            widget.properties.label == 'AR<==>EN العربية',
        description: 'the active Arabic option semantics',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.button == true &&
            widget.properties.selected == false &&
            widget.properties.label == 'ES<==>EN الإسبانية',
        description: 'the Spanish option semantics',
      ),
      findsOneWidget,
    );
  });

  testWidgets('tapping an option returns its code and closes the sheet',
      (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    String? picked = 'unset';
    var called = false;
    await pumpPickerHost(tester, fixture.controller, (value) {
      called = true;
      picked = value;
    });
    await openPicker(tester);

    await tester.tap(find.byKey(_option('es')));
    await tester.pumpAndSettle();

    expect(called, isTrue);
    expect(picked, 'es');
    expect(find.text(_title), findsNothing);
    expect(fixture.controller.activeCode, 'ar',
        reason: 'the sheet only reports the choice; the caller applies it');
  });

  testWidgets('tapping the already active bundle returns its code', (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    String? picked = 'unset';
    await pumpPickerHost(tester, fixture.controller, (value) => picked = value);
    await openPicker(tester);

    await tester.tap(find.byKey(_option('ar')));
    await tester.pumpAndSettle();

    expect(picked, 'ar');
    expect(find.text(_title), findsNothing);
  });

  testWidgets('closing the sheet returns null and changes nothing', (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    String? picked = 'unset';
    var called = false;
    await pumpPickerHost(tester, fixture.controller, (value) {
      called = true;
      picked = value;
    });
    await openPicker(tester);

    await tester.tap(find.byTooltip(_closeTooltip));
    await tester.pumpAndSettle();

    expect(called, isTrue);
    expect(picked, isNull);
    expect(find.text(_title), findsNothing);
    expect(fixture.controller.activeCode, 'ar');
  });

  testWidgets('follows the controller when the installed list grows', (tester) async {
    final fixture = await createFixture(tester);
    await pumpPickerHost(tester, fixture.controller, (_) {});
    await openPicker(tester);

    expect(find.byKey(_option('ar')), findsOneWidget);
    expect(find.byKey(_option('es')), findsNothing);

    await tester.runAsync(() async {
      await installTestBundle(fixture.store, fixture.catalog, 'es');
      await fixture.controller.load();
    });
    await tester.pumpAndSettle();

    expect(find.byKey(_option('ar')), findsOneWidget);
    expect(find.byKey(_option('es')), findsOneWidget);
    expect(find.text('ES<==>EN'), findsOneWidget);
  });

  testWidgets('renders in dark mode with the same options and active fill',
      (tester) async {
    final fixture = await createFixture(tester, install: const <String>{'es'});
    await pumpPickerHost(tester, fixture.controller, (_) {},
        theme: AppTheme.dark());
    await openPicker(tester);

    expect(find.text(_title), findsOneWidget);
    expect(find.byKey(_option('ar')), findsOneWidget);
    expect(find.byKey(_option('es')), findsOneWidget);
    expect(find.text(_activeLabel), findsOneWidget);
    expect(find.text(_hint), findsOneWidget);

    final arSurface = tester.widget<AppSurface>(
      find.ancestor(
        of: find.byKey(_option('ar')),
        matching: find.byType(AppSurface),
      ),
    );
    final esSurface = tester.widget<AppSurface>(
      find.ancestor(
        of: find.byKey(_option('es')),
        matching: find.byType(AppSurface),
      ),
    );
    expect(arSurface.fill, AppColors.goldField);
    expect(esSurface.fill, AppColors.backgroundDark);
    expect(esSurface.borderColor, AppColors.borderDark);
  });
}
