import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/ui/more/more_screen.dart';
import 'package:lexilearn/ui/packs/packs_controller.dart';
import 'package:lexilearn/ui/settings/app_info_screen.dart';
import 'package:lexilearn/ui/settings/settings_screen.dart';
import 'package:lexilearn/ui/stats/stats_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../helpers/test_env.dart';

/// The chrome, as `lib/ui/more/more_screen.dart` spells it.
const _title = 'المزيد';
const _appName = 'LexiLearn';
const _settingsTitle = 'الإعدادات';
const _statsTitle = 'إحصائياتك';
const _aboutTitle = 'حول التطبيق';
const _privacyTitle = 'خصوصيتك أولاً';

const _settingsRow = ValueKey<String>('more-settings-row');
const _statsRow = ValueKey<String>('more-stats-row');
const _aboutRow = ValueKey<String>('more-about-row');

/// Anything on the More screen carrying [text].
Finder inMore(String text) =>
    find.descendant(of: find.byType(MoreScreen), matching: find.text(text));

Future<void> _pumpMore(
  WidgetTester tester,
  VocabRepository repository, {
  String packKey = 'en_ar',
  ValueChanged<String>? onPackSelected,
}) async {
  final packs = PacksController(
    repository: repository,
    pickJsonFile: () async => null,
  );
  addTearDown(packs.dispose);
  await tester.pumpWidget(
    _MoreApp(
      repository: repository,
      packs: packs,
      packKey: packKey,
      onPackSelected: onPackSelected,
    ),
  );
  await settleDatabase(tester);
}

class _MoreApp extends StatelessWidget {
  const _MoreApp({
    required this.repository,
    required this.packs,
    required this.packKey,
    this.onPackSelected,
  });

  final VocabRepository repository;
  final PacksController packs;
  final String packKey;
  final ValueChanged<String>? onPackSelected;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: <SingleChildWidget>[
        Provider<VocabRepository>.value(value: repository),
        ChangeNotifierProvider<PacksController>.value(value: packs),
        ...appSeamProviders(settings: createAppSettings(repository)),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: ThemeMode.light,
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: MoreScreen(
          packKey: packKey,
          onPackSelected: onPackSelected ?? (_) {},
        ),
      ),
    );
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  await settleDatabase(tester);
}

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create();
  });

  tearDown(() async {
    await harness.dispose();
  });

  testWidgets('is a short hub: brand card, Settings then Statistics then About',
      (tester) async {
    await _pumpMore(tester, harness.repository);

    expect(inMore(_title), findsOneWidget);
    expect(inMore(_appName), findsOneWidget);
    expect(inMore(_privacyTitle), findsOneWidget);

    final settings = tester.getTopLeft(find.byKey(_settingsRow)).dy;
    final stats = tester.getTopLeft(find.byKey(_statsRow)).dy;
    final about = tester.getTopLeft(find.byKey(_aboutRow)).dy;

    expect(settings, lessThan(stats));
    expect(stats, lessThan(about));
  });

  testWidgets('does not show the old statistics block or pack list on More',
      (tester) async {
    await _pumpMore(tester, harness.repository);

    expect(inMore('نسبة الدقة'), findsNothing);
    expect(inMore('الحزم'), findsNothing);
    expect(inMore('النسخ الاحتياطي'), findsNothing);
    expect(inMore('مسح التقدم'), findsNothing);
  });

  testWidgets('carries no three-dot menu, and nothing is a bare Card',
      (tester) async {
    await _pumpMore(tester, harness.repository);

    expect(find.byIcon(Icons.more_vert), findsNothing,
        reason: 'the three-dot menu was removed app-wide');
    expect(find.byType(Card), findsNothing);
    expect(
      find.descendant(
          of: find.byType(MoreScreen), matching: find.byType(AppSurface)),
      findsNWidgets(3),
      reason: 'the brand card, the grouped rows and the privacy card',
    );
  });

  testWidgets('the Settings row opens the settings screen', (tester) async {
    await _pumpMore(tester, harness.repository);

    await _tap(tester, find.byKey(_settingsRow));

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text(_settingsTitle), findsOneWidget);
    expect(find.text('المظهر'), findsOneWidget);
    expect(find.text('الحزم'), findsOneWidget);
    expect(find.text('النسخ الاحتياطي'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Statistics row opens StatsScreen scoped to the active pack',
      (tester) async {
    await _pumpMore(tester, harness.repository, packKey: 'en_ar');

    await _tap(tester, find.byKey(_statsRow));

    expect(find.byType(StatsScreen), findsOneWidget);
    expect(tester.widget<StatsScreen>(find.byType(StatsScreen)).packKey,
        'en_ar');
    expect(find.text(_statsTitle), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the About row opens the about screen', (tester) async {
    await _pumpMore(tester, harness.repository);

    await _tap(tester, find.byKey(_aboutRow));

    expect(find.byType(AppInfoScreen), findsOneWidget);
    expect(find.text(_aboutTitle), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reached from the bottom bar', (tester) async {
    await pumpShell(tester, harness.repository);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(_title),
      ),
    );
    await tester.pumpAndSettle();
    await settleDatabase(tester);

    expect(find.byType(MoreScreen), findsOneWidget);
    expect(find.byKey(_settingsRow), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
