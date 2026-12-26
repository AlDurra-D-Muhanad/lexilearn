import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/settings/attribution_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';

/// The static sources and licences screen the about screen opens.
///
/// **No dictionary, no database, no provider.** The page names the translation
/// engine, its models and their licences as constants next to the screen, so it
/// mounts on a bare `MaterialApp` with nothing installed above it. Every string
/// asserted here is the licence credit the page exists to show.

const String _title = 'المصادر والتراخيص';
const String _intro =
    'يعمل محرك الترجمة داخل التطبيق على جهازك، دون إرسال النصوص إلى أي خادم.';

const String _motorHeading = 'محرك الترجمة';
const String _motorName = 'Bergamot Translator';
const String _motorPackage = '@browsermt/bergamot-translator';
const String _motorVersion = '0.4.9';
const String _motorLicense = 'MPL-2.0';
const String _motorUrl = 'https://github.com/browsermt/bergamot-translator';
const String _motorNote = 'يعتمد المحرك على Marian NMT، ويُستخدم وفق ترخيص MIT.';

const String _modelsHeading = 'نماذج الترجمة';
const String _modelsName = 'نماذج Firefox Translations من مؤسسة Mozilla';
const String _modelsFile = 'models.json';
const String _modelsDate = '2026-12-13';
const String _modelsLicense = 'CC-BY 4.0';
const String _modelsUrl = 'https://github.com/mozilla/firefox-translations-models';
const String _projectUrl = 'https://github.com/mozilla/firefox-translations';
const String _modelsLicenseNote = 'تُستخدم النماذج وفق ترخيص CC-BY 4.0';
const String _modelsDownloadNote =
    'عند اختيارك لغة، تُنزَّل النماذج من مساحة التخزين العامة لمؤسسة Mozilla.';

const String _textsHeading = 'النصوص';
const String _textsBody =
    'لا يجمع التطبيق أي بيانات ولا يرسل أي نصوص أو إحصاءات استخدام.';

const ValueKey<String> _motorCardKey =
    ValueKey<String>('attribution-motor-card');
const ValueKey<String> _modelsCardKey =
    ValueKey<String>('attribution-models-card');
const ValueKey<String> _textsCardKey =
    ValueKey<String>('attribution-texts-card');

/// Mounts the screen on a phone, in the app's theme and RTL direction, with no
/// providers at all.
Future<void> _pumpAttribution(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const AttributionScreen(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Scrolls the page down until [finder] is on screen. The page is read top to
/// bottom, so every call moves further down than the one before it.
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    160,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('mounts with no providers and shows the title and intro',
      (tester) async {
    await _pumpAttribution(tester);

    expect(find.byType(AttributionScreen), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(find.text(_intro), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('names the translation engine, its licence and its repository',
      (tester) async {
    await _pumpAttribution(tester);

    // The motor section starts on screen right under the intro card.
    expect(find.text(_motorHeading), findsOneWidget);
    expect(find.text(_motorName), findsOneWidget);
    expect(find.text(_motorPackage), findsOneWidget);
    expect(find.text(_motorVersion), findsOneWidget);
    expect(find.text(_motorLicense), findsOneWidget);

    await _scrollTo(tester, find.text(_motorUrl));
    expect(find.text(_motorUrl), findsOneWidget);
    expect(tester.widget<Text>(find.text(_motorUrl)).textDirection,
        TextDirection.ltr);

    await _scrollTo(tester, find.text(_motorNote));
    expect(find.text(_motorNote), findsOneWidget);
    expect(find.textContaining('Marian NMT'), findsOneWidget);
    expect(find.textContaining('MIT'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('names Mozilla’s models, the manifest date, the licence and the '
      'repositories', (tester) async {
    await _pumpAttribution(tester);

    await _scrollTo(tester, find.text(_modelsHeading));
    expect(find.text(_modelsHeading), findsOneWidget);
    expect(find.text(_modelsName), findsOneWidget);

    await _scrollTo(tester, find.text(_modelsFile));
    expect(find.text(_modelsFile), findsOneWidget);

    await _scrollTo(tester, find.text(_modelsDate));
    expect(find.text(_modelsDate), findsOneWidget);

    await _scrollTo(tester, find.text(_modelsLicense));
    expect(find.text(_modelsLicense), findsOneWidget);

    await _scrollTo(tester, find.text(_modelsUrl));
    expect(find.text(_modelsUrl), findsOneWidget);

    await _scrollTo(tester, find.text(_projectUrl));
    expect(find.text(_projectUrl), findsOneWidget);

    await _scrollTo(tester, find.text(_modelsLicenseNote));
    expect(find.text(_modelsLicenseNote), findsOneWidget,
        reason: 'the models are used under CC-BY 4.0, in those words');

    await _scrollTo(tester, find.text(_modelsDownloadNote));
    expect(find.text(_modelsDownloadNote), findsOneWidget);
    expect(find.textContaining('مساحة التخزين العامة لمؤسسة Mozilla'),
        findsOneWidget,
        reason: 'the download source is named');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the texts card closes the page with the no-collection promise',
      (tester) async {
    await _pumpAttribution(tester);

    await _scrollTo(tester, find.text(_textsHeading));
    expect(find.text(_textsHeading), findsOneWidget);

    await _scrollTo(tester, find.byKey(_textsCardKey));
    expect(find.text(_textsBody), findsOneWidget);
    expect(find.byKey(_textsCardKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every section is an AppSurface card, in top-to-bottom order',
      (tester) async {
    await _pumpAttribution(tester);

    for (final key in <ValueKey<String>>[
      _motorCardKey,
      _modelsCardKey,
      _textsCardKey,
    ]) {
      await _scrollTo(tester, find.byKey(key));
      final surface = tester.widget<AppSurface>(find.byKey(key));
      expect(surface.borderRadius, BorderRadius.circular(AppRadii.lg));
      expect(surface.padding, const EdgeInsets.all(AppSpacing.m));
    }

    final listView = tester.widget<ListView>(find.byType(ListView));
    final delegate = listView.childrenDelegate as SliverChildListDelegate;
    final types =
        delegate.children.map((Widget w) => w.runtimeType.toString()).toList();
    expect(types.last, '_TextsCard',
        reason: 'the texts card is the last card of the page');
    expect(types.where((String t) => t == '_SourceCard'), hasLength(2),
        reason: 'one engine card and one models card');
    expect(types.where((String t) => t == '_IntroCard'), hasLength(1));
    expect(types, isNot(contains('Card')),
        reason: 'the app builds cards with AppSurface, never a bare Material Card');
  });

  testWidgets('the Latin title takes accent ink, never raw gold on light',
      (tester) async {
    for (final brightness in Brightness.values) {
      await _pumpAttribution(tester, brightness: brightness);

      final isDark = brightness == Brightness.dark;
      final title = tester.widget<Text>(find.text(_motorName));
      expect(title.style?.color, AppColors.accentInk(isDark),
          reason: 'the engine title in $brightness');
      expect(title.style?.fontFamily, 'Inter',
          reason: 'a Latin name is set on the Latin face');
      if (!isDark) {
        expect(title.style?.color, isNot(AppColors.gold),
            reason: 'gold is a fill, never ink on the light surface');
      }
    }
  });

  testWidgets('the AppBar follows the app background rules in both modes',
      (tester) async {
    for (final brightness in Brightness.values) {
      await _pumpAttribution(tester, brightness: brightness);

      final isDark = brightness == Brightness.dark;
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(
        bar.backgroundColor,
        isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
        reason: 'the AppBar sits on the page background in $brightness',
      );
      expect(bar.surfaceTintColor, Colors.transparent);
      expect(bar.title, isA<Text>());
      expect((bar.title! as Text).data, _title);
    }
  });

  testWidgets('long licence URLs stay inside their card and are not clipped',
      (tester) async {
    await _pumpAttribution(tester);

    for (final url in <String>[_motorUrl, _modelsUrl, _projectUrl]) {
      await _scrollTo(tester, find.text(url));
      final urlText = tester.widget<Text>(find.text(url));
      expect(urlText.textDirection, TextDirection.ltr);
      expect(urlText.maxLines, isNull,
          reason: 'a licence link must wrap, never be truncated');
      expect(urlText.overflow, isNull,
          reason: 'a licence link must wrap, never be ellipsized');

      final cardKey = url == _motorUrl ? _motorCardKey : _modelsCardKey;
      final cardRect = tester.getRect(find.byKey(cardKey));
      final urlRect = tester.getRect(find.text(url));
      expect(urlRect.left, greaterThanOrEqualTo(cardRect.left),
          reason: '$url stays inside its card');
      expect(urlRect.right, lessThanOrEqualTo(cardRect.right),
          reason: '$url stays inside its card');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('no dictionary-era attribution survives on the page',
      (tester) async {
    await _pumpAttribution(tester);

    // Old dictionary names and licences are gone; this page is about the
    // translation engine and its models only.
    await _scrollTo(tester, find.byKey(_textsCardKey));
    expect(find.textContaining('koreader'), findsNothing);
    expect(find.textContaining('WordNet'), findsNothing);
    expect(find.textContaining('CC-BY-SA'), findsNothing);
    expect(find.textContaining('القاموس'), findsNothing);
    expect(find.textContaining('DanielGregorini'), findsNothing);
  });
}
