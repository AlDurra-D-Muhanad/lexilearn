import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/design/app_version.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/link/external_link.dart';
import 'package:lexilearn/ui/settings/app_info_screen.dart';
import 'package:lexilearn/ui/settings/attribution_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:provider/provider.dart';

/// The about screen, its dark navy info card, and the static sources screen it
/// opens.
///
/// **No translation controller, no repository, no database.** The screen reads
/// exactly one provider — [OpenExternalUrl] — and the sources row pushes a
/// static page, so the whole file mounts `AppInfoScreen` with nothing but that
/// seam. If the screen ever grows a dependency on a translation controller or
/// a vocabulary repository again, every test here fails at mount.

const String _title = 'حول التطبيق';
const String _versionLabel = 'الإصدار';
const String _developerLabel = 'المطور';
const String _telegramLabel = 'تيليغرام';
const String _telegramHandle = 'MUHANAD_D@';
const String _sourcesLabel = 'المصادر';
const String _sourcesBody = 'تراخيص الترجمة ومصادر النماذج';
const String _privacyTitle = 'خصوصيتك أولاً';
const String _privacyBody =
    'الترجمة تعمل على جهازك دون إنترنت. يُستخدم الإنترنت فقط لتنزيل حزم '
    'اللغات التي تختارها. لا حسابات ولا تتبّع ولا أذونات تخزين، وكل بياناتك '
    'محفوظة على جهازك.';
const String _brandBody =
    'تطبيق للترجمة وتعلّم الكلمات بين العربية والإنجليزية.';

const ValueKey<String> _infoCardKey = ValueKey<String>('about-info-card');
const ValueKey<String> _versionRowKey = ValueKey<String>('about-version-row');
const ValueKey<String> _developerRowKey =
    ValueKey<String>('about-developer-row');
const ValueKey<String> _telegramRowKey =
    ValueKey<String>('about-telegram-row');
const ValueKey<String> _sourcesRowKey = ValueKey<String>('about-sources-row');

/// Mounts the about screen on a phone with only the link seam installed, the
/// same way `LexiLearnApp` mounts it — theme, RTL direction, one provider.
Future<void> _pumpAbout(
  WidgetTester tester, {
  OpenExternalUrl? openUrl,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    Provider<OpenExternalUrl>.value(
      value: openUrl ?? (Uri url) async => true,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? AppTheme.dark()
            : AppTheme.light(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const AppInfoScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    160,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
}

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  testWidgets('mounts with only the link seam and shows every section',
      (tester) async {
    // No translation controller, no VocabRepository, no TestHarness: the only
    // provider in the tree is OpenExternalUrl.
    await _pumpAbout(tester);

    expect(find.byType(AppInfoScreen), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(find.text(_brandBody), findsOneWidget);

    // The three rows of the info card.
    expect(find.text(_versionLabel), findsOneWidget);
    expect(find.text(_developerLabel), findsOneWidget);
    expect(find.text(_telegramLabel), findsOneWidget);
    expect(find.byKey(_versionRowKey), findsOneWidget);
    expect(find.byKey(_developerRowKey), findsOneWidget);
    expect(find.byKey(_telegramRowKey), findsOneWidget);

    // Sources sits below the info card and is reachable without scrolling far.
    await _scrollTo(tester, find.byKey(_sourcesRowKey));
    expect(find.text(_sourcesLabel), findsOneWidget);
    expect(find.text(_sourcesBody), findsOneWidget);

    // Privacy is last and still present.
    await _scrollTo(tester, find.text(_privacyTitle));
    expect(find.text(_privacyTitle), findsOneWidget);
    expect(find.text(_privacyBody), findsOneWidget);

    expect(find.byType(AttributionScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows AppVersion.version, never the reference image number',
      (tester) async {
    await _pumpAbout(tester);

    final versionRow = find.byKey(_versionRowKey);
    expect(
      find.descendant(of: versionRow, matching: find.text(AppVersion.version)),
      findsOneWidget,
      reason: 'the version row reads AppVersion.version',
    );
    expect(
      find.descendant(of: versionRow, matching: find.text(_versionLabel)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: versionRow, matching: find.byIcon(Icons.web_asset)),
      findsOneWidget,
      reason: 'the version row carries the window/layout icon',
    );

    // The version the user sees is the one constant, in the row and in the
    // brand pill — and the number from the design reference is nowhere.
    expect(find.text('1.2.2'), findsNothing);
    expect(find.text('$_versionLabel ${AppVersion.version}'), findsOneWidget);

    // Version is a fact, not a control.
    expect(
      find.descendant(of: versionRow, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(
      find.descendant(of: versionRow, matching: find.byType(ButtonStyleButton)),
      findsNothing,
    );
  });

  testWidgets('shows the developer and the Telegram handle as Latin runs',
      (tester) async {
    await _pumpAbout(tester);

    expect(developerName, 'Muhanad');

    final developerRow = find.byKey(_developerRowKey);
    final developerValue =
        find.descendant(of: developerRow, matching: find.text('Muhanad'));
    expect(developerValue, findsOneWidget);
    expect(
      find.descendant(of: developerRow, matching: find.text(_developerLabel)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: developerRow,
        matching: find.byIcon(Icons.person_outline_rounded),
      ),
      findsOneWidget,
    );

    final telegramRow = find.byKey(_telegramRowKey);
    final telegramValue =
        find.descendant(of: telegramRow, matching: find.text(_telegramHandle));
    expect(telegramValue, findsOneWidget);
    expect(
      find.descendant(of: telegramRow, matching: find.text(_telegramLabel)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: telegramRow, matching: find.byIcon(Icons.telegram)),
      findsOneWidget,
    );

    // Latin runs are pinned LTR so the handle's trailing `@` is not reordered
    // by the ambient RTL direction.
    expect(
      tester.widget<Text>(telegramValue).textDirection,
      TextDirection.ltr,
    );
    expect(
      tester.widget<Text>(developerValue).textDirection,
      TextDirection.ltr,
    );

    // The developer row is a fact, not a control.
    expect(
      find.descendant(of: developerRow, matching: find.byType(InkWell)),
      findsNothing,
    );

    // The old contact sentence is gone for good.
    expect(find.textContaining('تواصل معي'), findsNothing);
  });

  testWidgets('lays the info card out like the reference: label right, value '
      'middle, gold tile left', (tester) async {
    await _pumpAbout(tester);

    // One dark navy AppSurface with the card radius.
    final cardFinder = find.byKey(_infoCardKey);
    expect(cardFinder, findsOneWidget);
    final card = tester.widget<AppSurface>(cardFinder);
    expect(card.fill, AppColors.infoCardNavy);
    expect(card.borderRadius, BorderRadius.circular(AppRadii.lg));
    expect(card.borderColor, isNull,
        reason: 'the reference card is separated by its fill, not an outline');

    // Rows top to bottom: version, developer, Telegram.
    final versionRow = find.byKey(_versionRowKey);
    final developerRow = find.byKey(_developerRowKey);
    final telegramRow = find.byKey(_telegramRowKey);
    final versionTop = tester.getTopLeft(versionRow).dy;
    final developerTop = tester.getTopLeft(developerRow).dy;
    final telegramTop = tester.getTopLeft(telegramRow).dy;
    expect(versionTop, lessThan(developerTop));
    expect(developerTop, lessThan(telegramTop));

    // Each row is at least 80 logical pixels tall: the 48-point tile plus
    // 16 points of padding above and below.
    for (final row in <Finder>[versionRow, developerRow, telegramRow]) {
      expect(tester.getSize(row).height, greaterThanOrEqualTo(80));
    }

    // Inside the version row, the visual order is label (rightmost) → value →
    // icon tile (leftmost), which in the RTL row is child order label, value,
    // tile.
    final label = find.descendant(of: versionRow, matching: find.text(_versionLabel));
    final value =
        find.descendant(of: versionRow, matching: find.text(AppVersion.version));
    final glyph = find.descendant(of: versionRow, matching: find.byIcon(Icons.web_asset));
    final labelX = tester.getCenter(label).dx;
    final valueX = tester.getCenter(value).dx;
    final tileX = tester.getCenter(glyph).dx;
    expect(labelX, greaterThan(valueX),
        reason: 'the label is on the right in the RTL card');
    expect(valueX, greaterThan(tileX),
        reason: 'the value sits between the label and the tile');

    // The tile is 48×48, warm dark fill, dim gold outline, 16-point radius,
    // and the glyph is the full brand gold.
    final tileFinder = find
        .ancestor(of: glyph, matching: find.byType(Container))
        .first;
    expect(tester.getSize(tileFinder), const Size(48, 48));
    final tile = tester.widget<Container>(tileFinder);
    final decoration = tile.decoration! as BoxDecoration;
    expect(decoration.color, AppColors.infoIconTile);
    expect(decoration.borderRadius, BorderRadius.circular(AppRadii.md));
    final border = decoration.border! as Border;
    expect(border.top.color, AppColors.infoIconTileBorder);
    expect(tester.widget<Icon>(glyph).color, AppColors.gold);

    // Two hairlines only — between row 1–2 and row 2–3, never after the last.
    final dividers = find.descendant(
      of: cardFinder,
      matching: find.byType(Divider),
    );
    expect(dividers, findsNWidgets(2));
    for (final divider in tester.widgetList<Divider>(dividers)) {
      expect(divider.color, AppColors.infoHairline);
      expect(divider.height, 1);
      expect(divider.thickness, 1);
      expect(divider.indent, AppSpacing.m);
      expect(divider.endIndent, AppSpacing.m);
    }

    // The last child of the card is the Telegram row, after the second divider.
    expect(
      tester.getTopLeft(dividers.at(1)).dy,
      lessThan(tester.getTopLeft(telegramRow).dy),
    );
  });

  testWidgets('the info card keeps its navy palette and inks in both modes',
      (tester) async {
    for (final brightness in Brightness.values) {
      await _pumpAbout(tester, brightness: brightness);

      final card = tester.widget<AppSurface>(find.byKey(_infoCardKey));
      expect(card.fill, AppColors.infoCardNavy,
          reason: 'the card stays navy in $brightness');

      final value = tester.widget<Text>(
        find.descendant(
          of: find.byKey(_versionRowKey),
          matching: find.text(AppVersion.version),
        ),
      );
      expect(value.style?.color, AppColors.infoValueInk,
          reason: 'the value ink in $brightness');
      expect(value.style?.fontFamily, 'Inter',
          reason: 'the value is a Latin run on the Latin face');

      final label = tester.widget<Text>(
        find.descendant(
          of: find.byKey(_versionRowKey),
          matching: find.text(_versionLabel),
        ),
      );
      expect(label.style?.color, AppColors.infoLabelInk,
          reason: 'the label ink in $brightness');

      final glyph = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(_versionRowKey),
          matching: find.byIcon(Icons.web_asset),
        ),
      );
      expect(glyph.color, AppColors.gold,
          reason: 'the gold glyph sits on a tile that is dark in both modes');

      // Measured, not assumed: every ink on the card clears AA against the navy.
      expect(
        _contrastRatio(AppColors.infoValueInk, AppColors.infoCardNavy),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.infoLabelInk, AppColors.infoCardNavy),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.gold, AppColors.infoCardNavy),
        greaterThanOrEqualTo(4.5),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('tapping the Telegram row opens the contact link through the '
      'seam', (tester) async {
    Uri? opened;
    await _pumpAbout(
      tester,
      openUrl: (Uri url) async {
        opened = url;
        return true;
      },
    );

    final telegramRow = find.byKey(_telegramRowKey);
    expect(telegramRow, findsOneWidget);
    final inkWell = tester.widget<InkWell>(telegramRow);
    expect(inkWell.onTap, isNotNull);

    // The whole row is one semantic button named by its label.
    final semantics = tester.widget<Semantics>(
      find.ancestor(of: telegramRow, matching: find.byType(Semantics)).first,
    );
    expect(semantics.container, isTrue);
    expect(semantics.properties.button, isTrue);
    expect(semantics.properties.label, _telegramLabel);

    await tester.tap(telegramRow);
    await tester.pumpAndSettle();

    expect(opened, isNotNull);
    expect(opened, telegramContactUri);
    expect(opened.toString(), 'https://t.me/MUHANAD_D');
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the sources row pushes the new attribution screen',
      (tester) async {
    await _pumpAbout(tester);

    await _scrollTo(tester, find.byKey(_sourcesRowKey));
    expect(find.byIcon(Icons.library_books_outlined), findsOneWidget);
    expect(find.byType(AttributionScreen), findsNothing);

    await tester.tap(find.byKey(_sourcesRowKey));
    await tester.pumpAndSettle();

    expect(find.byType(AttributionScreen), findsOneWidget);
    expect(find.text('المصادر والتراخيص'), findsOneWidget);
    expect(find.text('Bergamot Translator'), findsOneWidget);
    expect(find.text('MPL-2.0'), findsOneWidget);

    // The models section is further down the same pushed page.
    await _scrollTo(
      tester,
      find.text('نماذج Firefox Translations من مؤسسة Mozilla'),
    );
    expect(find.text('models.json'), findsOneWidget);
    expect(find.textContaining('Mozilla'), findsWidgets);

    await _scrollTo(tester, find.text('CC-BY 4.0'));
    expect(find.text('CC-BY 4.0'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // It is an ordinary pushed route: back returns to the about screen.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AppInfoScreen), findsOneWidget);
  });

  testWidgets('the privacy card is the last card on the page, below the '
      'sources card', (tester) async {
    await _pumpAbout(tester);

    // The scroll view's children, in the order the screen builds them:
    // brand → info → sources → privacy, with nothing after privacy.
    final listView = tester.widget<ListView>(find.byType(ListView));
    final delegate = listView.childrenDelegate as SliverChildListDelegate;
    final types =
        delegate.children.map((Widget w) => w.runtimeType.toString()).toList();
    expect(types.indexOf('_BrandCard'), 0);
    expect(types.indexOf('_InfoCard'),
        lessThan(types.indexOf('_SourcesCard')));
    expect(types.indexOf('_SourcesCard'),
        lessThan(types.indexOf('_PrivacyCard')));
    expect(types.where((String t) => t == '_PrivacyCard'), hasLength(1));
    expect(types.last, '_PrivacyCard',
        reason: 'privacy is the very last card of the scroll view');
    expect(types, isNot(contains('_ContactRow')),
        reason: 'Telegram lives inside the info card, not in a separate card');

    // And the pixels agree: sources is above privacy once privacy is visible.
    await _scrollTo(tester, find.text(_privacyTitle));
    final sourcesTop = tester.getTopLeft(find.byKey(_sourcesRowKey)).dy;
    final privacyTop = tester.getTopLeft(find.text(_privacyTitle)).dy;
    expect(sourcesTop, lessThan(privacyTop));

    // The privacy card keeps its shield tile and has nothing tappable after it.
    final privacyCard = find
        .ancestor(of: find.text(_privacyTitle), matching: find.byType(AppSurface))
        .first;
    expect(
      find.descendant(
        of: privacyCard,
        matching: find.byIcon(Icons.verified_user_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: privacyCard, matching: find.byType(InkWell)),
      findsNothing,
    );
  });

  testWidgets('the privacy copy describes the translation product accurately',
      (tester) async {
    await _pumpAbout(tester);

    await _scrollTo(tester, find.text(_privacyTitle));

    expect(find.text(_privacyTitle), findsOneWidget);
    expect(find.text(_privacyBody), findsOneWidget);
    expect(find.textContaining('الترجمة تعمل على جهازك دون إنترنت'), findsOneWidget);
    expect(find.textContaining('تنزيل حزم اللغات'), findsOneWidget);
    expect(find.textContaining('لا حسابات ولا تتبّع'), findsOneWidget);
    expect(find.textContaining('أذونات تخزين'), findsOneWidget);
    expect(find.textContaining('كل بياناتك محفوظة على جهازك'), findsOneWidget);

    // The old dictionary-era promise ("does not connect to any server") is not
    // true of an app that downloads language packs by choice, and is gone.
    expect(find.textContaining('ولا يتصل بأي خادم'), findsNothing);
  });

  testWidgets('the sources card describes licences and models, not a dictionary',
      (tester) async {
    await _pumpAbout(tester);

    await _scrollTo(tester, find.byKey(_sourcesRowKey));

    // The subtitle reflects the translation product.
    expect(find.text(_sourcesBody), findsOneWidget);
    expect(find.textContaining('القاموس'), findsNothing);
    expect(find.textContaining('المعجم'), findsNothing);

    // The books icon is the one on the sources row.
    final row = find
        .ancestor(of: find.text(_sourcesLabel), matching: find.byType(Row))
        .first;
    expect(
      find.descendant(
        of: row,
        matching: find.byIcon(Icons.library_books_outlined),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.balance_outlined), findsNothing);
  });
}
