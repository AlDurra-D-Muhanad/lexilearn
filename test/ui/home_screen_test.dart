import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/domain/word_of_the_day.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/custom_dictionary/custom_dictionary_screen.dart';
import 'package:lexilearn/ui/favorites/favorites_screen.dart';
import 'package:lexilearn/ui/flashcards/flashcards_screen.dart';
import 'package:lexilearn/ui/home/home_screen.dart';
import 'package:lexilearn/ui/more/more_screen.dart';
import 'package:lexilearn/ui/stats/stats_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';
import 'package:lexilearn/ui/translator/translator_runtime.dart';
import 'package:lexilearn/ui/wallpaper/nature_photo.dart';
import 'package:lexilearn/ui/wallpaper/wallpaper_catalog.dart';
import 'package:lexilearn/ui/wallpaper/wallpaper_gradient.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../helpers/test_env.dart';
import '../helpers/translation_env.dart';

/// The chrome strings the artwork draws on the Home phone. Pinned here rather
/// than derived, so a changed string is a failing test.
const _greeting = 'مرحباً بك!';
const _subheading = 'كل كلمة جديدة تقرّبك من هدفك';
const _translateHint = 'اكتب كلمة أو جملة للترجمة...';
const _translateButton = 'ترجمة';
const _wordOfTheDayLabel = 'Word of the Day';
const _meaningButton = 'معرفة المعنى';
const _copied = 'تم نسخ الترجمة';
const _translating = 'جارٍ الترجمة…';
const _bundlePickerTitle = 'لغة الترجمة';
const _activeBundleLabel = 'اللغة الحالية';

/// The 2×2 quick-launch grid, in reading order: title, then the grey subtitle.
const _tiles = <List<String>>[
  <String>[customDictionaryTitle, 'أنشئ قاموسك الخاص'],
  <String>['بطاقات التعلم', 'ابدأ الآن'],
  <String>['إحصائياتك', 'تقدمك وإنجازك'],
  <String>['المفضلة', 'كلماتك المفضلة'],
];

/// Everything inside the Home screen and nothing outside it.
Finder inHome(String text) =>
    find.descendant(of: find.byType(HomeScreen), matching: find.text(text));

const _fieldKey = ValueKey<String>('home-translate-field');
const _clearKey = ValueKey<String>('home-translate-clear');
const _swapKey = ValueKey<String>('home-translate-swap');
const _labelKey = ValueKey<String>('home-direction-label');
const _buttonKey = ValueKey<String>('home-translate-button');
const _progressKey = ValueKey<String>('home-translate-progress');
const _errorKey = ValueKey<String>('home-translate-error');
const _resultKey = ValueKey<String>('home-translate-result');
const _outputKey = ValueKey<String>('home-translate-output');
const _copyKey = ValueKey<String>('home-translate-copy');
const _pillKey = ValueKey<String>('home-pack-pill');

String _directionLabelText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_labelKey)).data!;

ElevatedButton _translateButtonWidget(WidgetTester tester) =>
    tester.widget<ElevatedButton>(find.byKey(_buttonKey));

/// A script-plausible fake translation: Arabic output for into-Arabic,
/// English output for into-English. Keeps the script detector deterministic in
/// tests that exercise the swap button.
FakeTranslatorRuntime _scriptRuntime({
  Completer<void>? gate,
  Object? Function()? error,
}) {
  return FakeTranslatorRuntime(
    onTranslate: ({
      required String from,
      required String to,
      required String text,
      required TranslationModelFiles files,
    }) async {
      if (gate != null) await gate.future;
      final failure = error?.call();
      if (failure != null) throw failure;
      if (to == 'en') return text == 'مرحبا' ? 'hello' : 'english';
      if (to == 'ar') return 'مرحبا';
      if (to == 'es') return 'hola';
      return text;
    },
  );
}

/// An enabled controller over the small test catalog, with the requested
/// bundles already installed on disk and state loaded.
Future<
    ({
      TranslationBundleController controller,
      FakeTranslatorRuntime runtime,
      TranslationCatalog catalog,
      MemoryBundleFetcher fetcher,
    })> _enabledFixture(
  WidgetTester tester, {
  required VocabRepository repository,
  List<String> install = const <String>[],
  FakeTranslatorRuntime? runtime,
}) async {
  final root = createTempBundleRoot();
  final rt = runtime ?? FakeTranslatorRuntime();
  final result = await tester.runAsync(() async {
    final catalog = buildTestCatalog();
    final store = TranslationBundleStore(root);
    for (final code in install) {
      await installTestBundle(store, catalog, code);
    }
    final fetcher = MemoryBundleFetcher()..serveCatalog(catalog);
    final downloader = BundleDownloader(
      store: store,
      fetcher: fetcher,
      retryDelay: Duration.zero,
    );
    final controller = TranslationBundleController(
      catalog: catalog,
      store: store,
      downloader: downloader,
      repository: repository,
      runtime: rt,
    );
    await controller.load();
    return (
      controller: controller,
      runtime: rt,
      catalog: catalog,
      fetcher: fetcher,
    );
  });
  return result!;
}

/// Mounts the app on the harness repository. The app owns the controller.
Future<TranslationBundleController> _pumpApp(
  WidgetTester tester,
  VocabRepository repository, {
  TranslationBundleController? translation,
}) async {
  final controller = translation ??
      TranslationBundleController.disabled(repository: repository);
  await pumpShell(tester, repository, translation: controller);
  return controller;
}

/// Mounts [HomeScreen] on its own, with a translation controller in the tree.
Future<void> _pumpHome(
  WidgetTester tester,
  TestHarness harness, {
  required String packKey,
  void Function(VocabEntry)? onOpenWord,
  double textScale = 1.0,
  TranslationBundleController? translation,
}) async {
  final controller = translation ??
      TranslationBundleController.disabled(repository: harness.repository);
  await tester.pumpWidget(
    Provider<VocabRepository>.value(
      value: harness.repository,
      child: MultiProvider(
        providers: <SingleChildWidget>[
          ...appSeamProviders(
            settings: createAppSettings(harness.repository),
            translation: controller,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: child!,
            ),
          ),
          home: HomeScreen(
            packKey: packKey,
            onOpenWord: onOpenWord ?? (_) {},
          ),
        ),
      ),
    ),
  );
  await realTurnThenSettle(tester);
  if (translation == null) addTearDown(controller.dispose);
}

/// Types [value] into the translator field and pumps one frame.
Future<void> _enter(WidgetTester tester, String value) async {
  await tester.enterText(find.byKey(_fieldKey), value);
  await tester.pump();
}

/// Taps the translate button and pumps enough frames for the fake runtime to
/// answer.
Future<void> _tapTranslate(WidgetTester tester) async {
  await tester.tap(find.byKey(_buttonKey));
  await tester.pump();
  await tester.pump();
}

/// Brings [finder] into view in Home's list, taps it and settles.
Future<void> _tapRevealed(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

const _fixtureEntries = <VocabEntry>[
  VocabEntry(
    id: 'a',
    term: 'ghost clusters',
    translations: <String>['أشباح عنقودية'],
    phonetic: '/ɡoʊst klˈʌstərz/',
  ),
  VocabEntry(
    id: 'b',
    term: 'Buried',
    translations: <String>['دفن', 'مدفون'],
    phonetic: '/ˈbɛrid/',
    note: 'buried treasure',
  ),
  VocabEntry(
    id: 'c',
    term: 'check up',
    translations: <String>['فحص - مراجعة'],
    phonetic: '/tʃɛk ʌp/',
  ),
];

void main() {
  late TestHarness harness;

  Future<TestHarness> createHarness() => TestHarness.create(packs: <VocabPack>[
        VocabPack(
          schemaVersion: 1,
          packId: 'en_ar',
          title: 'English to Arabic',
          sourceLanguage: 'en',
          targetLanguage: 'ar',
          entries: _fixtureEntries,
        ),
      ]);

  setUp(() async => harness = await createHarness());
  tearDown(() => harness.dispose());

  group('the dashboard the artwork draws', () {
    testWidgets('the greeting, the translator field and the grid are all there',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      expect(inHome(_greeting), findsOneWidget);
      expect(inHome(_subheading), findsOneWidget);
      expect(find.byKey(_fieldKey), findsOneWidget);
      expect(inHome(_translateHint), findsOneWidget);
      expect(inHome(_translateButton), findsOneWidget);
      expect(inHome(_wordOfTheDayLabel), findsOneWidget);
    });

    testWidgets('the grid carries the artwork\'s four tiles', (tester) async {
      await _pumpApp(tester, harness.repository);

      for (final tile in _tiles) {
        expect(inHome(tile[0]), findsOneWidget,
            reason: 'missing tile "${tile[0]}"');
        expect(inHome(tile[1]), findsOneWidget,
            reason: 'missing "${tile[1]}"');
      }
    });

    testWidgets('every surface on the dashboard is an AppSurface',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      for (final tile in _tiles) {
        expect(
          find.ancestor(of: inHome(tile[0]), matching: find.byType(AppSurface)),
          findsOneWidget,
          reason: '"${tile[0]}" is not inside an AppSurface',
        );
      }
      expect(
        find.ancestor(
            of: inHome(_meaningButton), matching: find.byType(AppSurface)),
        findsOneWidget,
        reason: 'the word-of-the-day card is not an AppSurface',
      );
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('the word-of-the-day card asks for the second-surface fill',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      final surface = tester.widget<AppSurface>(
        find.ancestor(
          of: inHome(_meaningButton),
          matching: find.byType(AppSurface),
        ),
      );
      expect(surface.fill, AppColors.backgroundLight);
      expect(surface.fill, isNot(AppColors.gold),
          reason: 'the gold is a fill for buttons, not for this card');
    });

    testWidgets('the active translation bundle is named on the screen',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      expect(inHome('AR<==>EN'), findsOneWidget,
          reason: 'the pill shows the active translation bundle label');
      expect(inHome('en_ar'), findsNothing,
          reason: 'a pack key is an identifier and must not reach the user');
      expect(
        tester.widget<Text>(find.byKey(_labelKey)).data,
        'العربية ← الإنجليزية',
        reason: 'Arabic-first: the bundled Arabic bundle starts Arabic to English',
      );
    });

    testWidgets('the field takes its outline from the theme, not from itself',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      final field = tester.widget<TextField>(find.byKey(_fieldKey));
      expect(field.decoration?.border, isNull);
      expect(field.decoration?.enabledBorder, isNull);
      expect(field.decoration?.focusedBorder, isNull);
      expect(field.decoration?.disabledBorder, isNull);

      final decoration =
          tester.widget<InputDecorator>(find.byType(InputDecorator)).decoration;
      expect(
        (decoration.enabledBorder! as OutlineInputBorder).borderSide.color,
        AppColors.borderLight,
      );
    });

    testWidgets('the field does not bind its text to Inter', (tester) async {
      await _pumpApp(tester, harness.repository);

      final field = tester.widget<TextField>(find.byKey(_fieldKey));
      expect(field.style?.fontFamily, isNot('Inter'),
          reason: 'an explicit Inter style would render Arabic as tofu');
      expect(
        Theme.of(tester.element(find.byKey(_fieldKey)))
            .textTheme
            .bodyLarge
            ?.fontFamily,
        AppTheme.arabicFamily,
      );
    });

    testWidgets('the word-of-the-day card opens the word', (tester) async {
      final expected = WordOfTheDay.pick(_fixtureEntries, DateTime.now());
      await _pumpApp(tester, harness.repository);

      expect(inHome(_meaningButton), findsOneWidget);
      expect(inHome(expected.term), findsOneWidget);
    });

    testWidgets('the word of the day does not reshuffle after a rebuild',
        (tester) async {
      final expected = WordOfTheDay.pick(_fixtureEntries, DateTime.now());
      await _pumpApp(tester, harness.repository);

      // A failed translation adds the error card above the word-of-the-day
      // card, rebuilding the body without remounting Home.
      await _enter(tester, 'مرحبا');
      await _tapTranslate(tester);
      expect(find.byKey(_errorKey), findsOneWidget,
          reason: 'the app stand-in has no translation runtime');
      expect(inHome(expected.term), findsOneWidget,
          reason: 'the card came back with a different word');
      expect(inHome(_meaningButton), findsOneWidget);
    });

    testWidgets('the card carries one of the user\'s photographs',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      final photo = find.byType(NaturePhoto);
      expect(photo, findsOneWidget);
      final card = tester.widget<NaturePhoto>(photo);
      expect(card.assetPath, isIn(Wallpapers.light));
      expect(card.nextAssetPath, isIn(Wallpapers.light));
      expect(card.nextAssetPath, isNot(card.assetPath));
      expect(card.fit, BoxFit.cover);
    });

    testWidgets('it holds the photograph for ten seconds and then changes it',
        (tester) async {
      await _pumpApp(tester, harness.repository);
      expect(AppDurations.wallpaper, const Duration(seconds: 10));

      String shown() =>
          tester.widget<NaturePhoto>(find.byType(NaturePhoto)).assetPath;
      final first = shown();

      await tester.pump(const Duration(seconds: 9));
      expect(shown(), first, reason: 'it changed early');

      await tester.pump(const Duration(seconds: 1));
      expect(shown(), isNot(first), reason: 'ten seconds passed and it did not');
      expect(find.byType(Image), findsNWidgets(2));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('the label, the term and the phonetic sit inside the ramp, and '
        'the ramp holds past the button', (tester) async {
      await _pumpApp(tester, harness.repository);

      final surface = find.ancestor(
        of: inHome(_meaningButton),
        matching: find.byType(AppSurface),
      );
      final card = tester.getRect(surface);
      double topOf(Finder text) =>
          (tester.getRect(text).top - card.top) / card.height;
      double bottomOf(Finder text) =>
          (tester.getRect(text).bottom - card.top) / card.height;

      expect(topOf(inHome(_wordOfTheDayLabel)),
          lessThan(WallpaperGradient.wordBandTop));
      expect(bottomOf(inHome(_wordOfTheDayLabel)),
          lessThan(WallpaperGradient.wordBandTop),
          reason: 'the label sits entirely above the knee, on bare photograph');
      expect(
        topOf(inHome(WordOfTheDay.pick(_fixtureEntries, DateTime.now()).term)),
        lessThanOrEqualTo(WallpaperGradient.wordBandTop),
        reason: 'the ramp has to be at its peak before the word starts',
      );
      expect(
        topOf(inHome(_meaningButton)),
        greaterThan(WallpaperGradient.wordBandTop),
        reason: 'the button is inside the ramp\'s held region',
      );

      final ramps = <Gradient>[];
      for (final element in find
          .descendant(of: surface, matching: find.byType(DecoratedBox))
          .evaluate()) {
        final decoration = (element.widget as DecoratedBox).decoration;
        if (decoration is! BoxDecoration) continue;
        final gradient = decoration.gradient;
        if (gradient is! LinearGradient) continue;
        if (gradient.colors.isEmpty) continue;
        if (gradient.colors.first !=
            WallpaperGradient.colour.withValues(alpha: 0)) {
          continue;
        }
        ramps.add(gradient);
      }
      expect(ramps, hasLength(1), reason: 'the card carries one ink ramp');
      final gradient = ramps.single as LinearGradient;
      expect(gradient.colors.first.a, 0.0);
      expect(gradient.colors.last.a, WallpaperGradient.peakAlpha);
      expect(gradient.stops![1], WallpaperGradient.wordBandTop);
    });

    testWidgets('the card\'s text is white in light mode, as the artwork draws '
        'it', (tester) async {
      await _pumpApp(tester, harness.repository);

      final term = tester.widget<Text>(
        inHome(WordOfTheDay.pick(_fixtureEntries, DateTime.now()).term),
      );
      expect(term.style?.color, AppColors.onPhoto);
      expect(AppColors.onPhoto, const Color(0xFFFFFFFF));
    });

    testWidgets('the card\'s text is white in dark mode too', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await _pumpApp(tester, harness.repository);

      final term = tester.widget<Text>(
        inHome(WordOfTheDay.pick(_fixtureEntries, DateTime.now()).term),
      );
      expect(term.style?.color, AppColors.onPhoto);
      expect(AppColors.onPhoto, const Color(0xFFFFFFFF));
      expect(AppColors.textDark, AppColors.onPhoto);
    });

    testWidgets('the card\'s text bands are the ones the legibility test '
        'measures over', (tester) async {
      useAPhone(tester);
      await _pumpApp(tester, harness.repository);

      final surface = find.ancestor(
        of: inHome(_meaningButton),
        matching: find.byType(AppSurface),
      );
      final card = tester.getRect(surface);
      final entry = WordOfTheDay.pick(_fixtureEntries, DateTime.now());

      List<double> bandOf(Finder text) {
        final r = tester.getRect(text);
        return <double>[
          (r.top - card.top) / card.height,
          (r.bottom - card.top) / card.height,
        ];
      }

      final measured = <String, List<double>>{
        'label': bandOf(inHome(_wordOfTheDayLabel)),
        'word': bandOf(inHome(entry.term)),
        'phonetic': bandOf(inHome(entry.phonetic)),
        'button': bandOf(inHome(_meaningButton)),
      };

      for (final name in measured.keys) {
        final expected = wordOfTheDayBands[name]!;
        expect(measured[name]![0], closeTo(expected[0], 0.002),
            reason: 'the $name band has moved');
        expect(measured[name]![1], closeTo(expected[1], 0.002),
            reason: 'the $name band has moved');
      }
    });

    testWidgets('the label, the word and the phonetic carry the artwork\'s '
        'text shadow', (tester) async {
      await _pumpApp(tester, harness.repository);

      final shadow = AppShadows.onPhoto.single;
      expect(shadow.color.a, greaterThan(0.5));
      expect(shadow.blurRadius, greaterThan(0.0));

      final onPhoto = <Finder>[
        inHome(_wordOfTheDayLabel),
        inHome(WordOfTheDay.pick(_fixtureEntries, DateTime.now()).term),
      ];
      for (final finder in onPhoto) {
        final style = tester.widget<Text>(finder).style;
        expect(style?.shadows, AppShadows.onPhoto,
            reason: 'this text sits on the photograph and needs the shadow');
      }
    });

    testWidgets('the phonetic carries the artwork\'s text shadow too',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      final entry = WordOfTheDay.pick(_fixtureEntries, DateTime.now());
      expect(entry.phonetic, isNotEmpty);
      final phonetic = find.descendant(
        of: find.byType(HomeScreen),
        matching: find.text(entry.phonetic),
      );
      expect(phonetic, findsOneWidget);
      expect(tester.widget<Text>(phonetic).style?.shadows, AppShadows.onPhoto);
    });

    testWidgets('the pronunciation icon is the brand\'s gold', (tester) async {
      await _pumpApp(tester, harness.repository);

      expect(AppColors.gold, const Color(0xFFF3AC43));
      final speaker = tester.widget<Icon>(find.byIcon(Icons.volume_up_rounded));
      expect(speaker.color, AppColors.gold);
      expect(speaker.color, isNot(AppColors.surfaceLight));
    });

    testWidgets('the button is the gold pill with the app\'s darkest ink on it',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      final button = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, _meaningButton),
      );
      final style = button.style;
      expect(style, isNotNull);
      final fill = style!.backgroundColor!.resolve(<WidgetState>{});
      expect(fill, AppColors.gold);
      expect(fill!.a, 1.0);

      final label = tester.widget<Text>(find.text(_meaningButton));
      expect(label.style?.color ?? AppColors.onGold, AppColors.onGold);
      expect(contrastRatio(AppColors.onGold, AppColors.gold),
          greaterThanOrEqualTo(4.5));
    });
  });

  group('the translator field, without an engine', () {
    testWidgets('an empty field has a disabled translate button and no clear',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      expect(_translateButtonWidget(tester).onPressed, isNull);
      expect(find.byKey(_clearKey), findsNothing);
    });

    testWidgets('typing enables translate and shows the clear button',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      await _enter(tester, 'hello');

      expect(_translateButtonWidget(tester).onPressed, isNotNull);
      expect(find.byKey(_clearKey), findsOneWidget);
    });

    testWidgets('spaces can be cleared but cannot be translated',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      await _enter(tester, '   ');

      expect(find.byKey(_clearKey), findsOneWidget,
          reason: 'any typed text can be erased');
      expect(_translateButtonWidget(tester).onPressed, isNull,
          reason: 'spaces are nothing to translate');
    });

    testWidgets('the clear button empties the field and drops the result',
        (tester) async {
      final fixture = await _enabledFixture(tester, repository: harness.repository, runtime: _scriptRuntime());
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await _enter(tester, 'مرحبا');
      await _tapTranslate(tester);
      expect(find.byKey(_resultKey), findsOneWidget);

      await tester.tap(find.byKey(_clearKey));
      await tester.pump();

      expect(tester.widget<TextField>(find.byKey(_fieldKey)).controller?.text,
          isEmpty);
      expect(find.byKey(_clearKey), findsNothing);
      expect(find.byKey(_resultKey), findsNothing);
      expect(fixture.controller.status, TranslationStatus.idle);
      expect(_translateButtonWidget(tester).onPressed, isNull);
    });

    testWidgets(
        'the stand-in controller reports unavailable instead of hanging',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      await _enter(tester, 'مرحبا');
      await _tapTranslate(tester);

      expect(find.byKey(_errorKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_errorKey),
          matching: find.text('الترجمة غير متاحة في هذه النسخة.'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(_progressKey), findsNothing);
      expect(find.byKey(_resultKey), findsNothing);
    });
  });

  group('translating on Home', () {
    testWidgets('Arabic text translates Arabic to English with the bundled '
        'model files', (tester) async {
      final runtime = _scriptRuntime();
      final fixture = await _enabledFixture(tester, repository: harness.repository, runtime: runtime);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      expect(_directionLabelText(tester), 'العربية ← الإنجليزية');
      await _enter(tester, 'مرحبا');
      expect(_directionLabelText(tester), 'العربية ← الإنجليزية',
          reason: 'Arabic script keeps the Arabic-to-English direction');
      await _tapTranslate(tester);

      expect(runtime.calls, hasLength(1));
      final call = runtime.calls.single;
      expect(call.from, 'ar');
      expect(call.to, 'en');
      expect(call.text, 'مرحبا');
      expect(call.files.model, '/assets/translation/ar/ar-en/model.ar.bin');
      expect(call.files.shortlist, '/assets/translation/ar/ar-en/lex.ar.bin');
      expect(call.files.vocabs, <String>[
        '/assets/translation/ar/ar-en/vocab.ar.spm',
      ]);

      expect(find.byKey(_resultKey), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_outputKey)).data,
        'hello',
      );
      expect(tester.widget<Text>(find.byKey(_outputKey)).textDirection,
          TextDirection.ltr);
      final source = tester.widget<Text>(find.descendant(
        of: find.byKey(_resultKey),
        matching: find.text('مرحبا'),
      ));
      expect(source.textDirection, TextDirection.rtl);
      expect(find.byKey(_errorKey), findsNothing);
    });

    testWidgets('English text switches the direction to English to Arabic',
        (tester) async {
      final runtime = _scriptRuntime();
      final fixture = await _enabledFixture(tester, repository: harness.repository, runtime: runtime);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await _enter(tester, 'Hello');
      expect(_directionLabelText(tester), 'الإنجليزية ← العربية',
          reason: 'Latin text under the Arabic bundle flips the direction');

      await _tapTranslate(tester);
      expect(runtime.calls.single.from, 'en');
      expect(runtime.calls.single.to, 'ar');
      expect(runtime.calls.single.files.model,
          '/assets/translation/ar/en-ar/model.enar.bin');
      expect(runtime.calls.single.files.shortlist,
          '/assets/translation/ar/en-ar/lex.enar.bin');
      expect(runtime.calls.single.files.vocabs,
          <String>['/assets/translation/ar/en-ar/vocab.enar.spm']);
      expect(tester.widget<Text>(find.byKey(_outputKey)).data, 'مرحبا');
      expect(tester.widget<Text>(find.byKey(_outputKey)).textDirection,
          TextDirection.rtl);
      final source = tester.widget<Text>(find.descendant(
        of: find.byKey(_resultKey),
        matching: find.text('Hello'),
      ));
      expect(source.textDirection, TextDirection.ltr);
    });

    testWidgets('the swap button moves the result into the field and flips '
        'the direction', (tester) async {
      final runtime = _scriptRuntime();
      final fixture = await _enabledFixture(tester, repository: harness.repository, runtime: runtime);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await _enter(tester, 'مرحبا');
      await _tapTranslate(tester);
      expect(tester.widget<Text>(find.byKey(_outputKey)).data, 'hello');

      await tester.tap(find.byKey(_swapKey));
      await tester.pump();

      expect(tester.widget<TextField>(find.byKey(_fieldKey)).controller?.text,
          'hello');
      expect(find.byKey(_resultKey), findsNothing,
          reason: 'the old result was consumed by the swap');
      expect(_directionLabelText(tester), 'الإنجليزية ← العربية');
      expect(fixture.controller.status, TranslationStatus.idle);

      await _tapTranslate(tester);
      expect(runtime.calls, hasLength(2));
      expect(runtime.calls.last.from, 'en');
      expect(runtime.calls.last.to, 'ar');
      expect(runtime.calls.last.text, 'hello');
      expect(tester.widget<Text>(find.byKey(_outputKey)).data, 'مرحبا');
      expect(_directionLabelText(tester), 'الإنجليزية ← العربية');
    });

    testWidgets('swapping with no result just flips the direction',
        (tester) async {
      final fixture = await _enabledFixture(tester, repository: harness.repository);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await tester.tap(find.byKey(_swapKey));
      await tester.pump();

      expect(_directionLabelText(tester), 'الإنجليزية ← العربية');
      expect(fixture.runtime.calls, isEmpty);
    });

    testWidgets('a request in flight shows the progress card and disables the '
        'button', (tester) async {
      final gate = Completer<void>();
      final runtime = _scriptRuntime(gate: gate);
      final fixture = await _enabledFixture(tester, repository: harness.repository, runtime: runtime);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await _enter(tester, 'مرحبا');
      await tester.tap(find.byKey(_buttonKey));
      await tester.pump();

      expect(find.byKey(_progressKey), findsOneWidget);
      expect(inHome(_translating), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing,
          reason: 'the progress is a text card, not an indeterminate spinner');
      expect(_translateButtonWidget(tester).onPressed, isNull);
      expect(find.byKey(_resultKey), findsNothing);

      gate.complete();
      await tester.pump();
      await tester.pump();

      expect(find.byKey(_progressKey), findsNothing);
      expect(find.byKey(_resultKey), findsOneWidget);
      expect(_translateButtonWidget(tester).onPressed, isNotNull);
    });

    testWidgets('a runtime timeout is shown in Arabic and cleared by editing',
        (tester) async {
      final runtime = _scriptRuntime(
        error: () => const TranslatorRuntimeException(
          'Translation timed out',
        ),
      );
      final fixture = await _enabledFixture(tester, repository: harness.repository, runtime: runtime);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await _enter(tester, 'مرحبا');
      await _tapTranslate(tester);

      expect(find.byKey(_errorKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_errorKey),
          matching: find.text('انتهت مهلة الترجمة. حاول مرة أخرى.'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(_progressKey), findsNothing);
      expect(find.byKey(_resultKey), findsNothing);
      expect(fixture.controller.status, TranslationStatus.failed);

      await _enter(tester, 'مرحبا بك');
      expect(find.byKey(_errorKey), findsNothing,
          reason: 'editing the input drops the stale failure');
    });

    testWidgets('the copy button copies the translation and confirms it',
        (tester) async {
      final copied = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform,
          (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<Object?, Object?>;
          copied.add(args['text']! as String);
        }
        return null;
      });
      addTearDown(() => messenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      final fixture = await _enabledFixture(tester, repository: harness.repository, runtime: _scriptRuntime());
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await _enter(tester, 'مرحبا');
      await _tapTranslate(tester);
      await tester.tap(find.byKey(_copyKey));
      await tester.pump();

      expect(copied, <String>['hello']);
      expect(find.text(_copied), findsOneWidget);

      // Let the SnackBar's auto-dismiss timer fire before the tree is torn
      // down, so no pending timer outlives the test.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });

  group('choosing the translation bundle from Home', () {
    testWidgets('the pill lists only installed bundles and switching updates '
        'the label, direction and model paths', (tester) async {
      final runtime = _scriptRuntime();
      final fixture = await _enabledFixture(tester, repository: harness.repository,
        install: const <String>['es'],
        runtime: runtime,
      );
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      expect(inHome('AR<==>EN'), findsOneWidget);
      await tester.tap(find.byKey(_pillKey));
      await tester.pumpAndSettle();

      expect(find.text(_bundlePickerTitle), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('translation-bundle-option-ar')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('translation-bundle-option-es')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('translation-bundle-option-fr')),
          findsNothing,
          reason: 'only installed bundles are offered from Home');
      expect(find.text(_activeBundleLabel), findsOneWidget,
          reason: 'the active bundle is marked in the sheet');

      await tester
          .tap(find.byKey(const ValueKey<String>('translation-bundle-option-es')));
      await tester.pumpAndSettle();

      expect(fixture.controller.activeCode, 'es');
      expect(inHome('ES<==>EN'), findsOneWidget);
      expect(inHome('AR<==>EN'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('translation-bundle-option-es')),
        findsNothing,
        reason: 'the sheet closed after the choice',
      );
      expect(_directionLabelText(tester), 'الإنجليزية ← الإسبانية',
          reason: 'a non-Arabic bundle starts from English');
      expect(
        await readOutsideFakeAsync(
          tester,
          () => harness.repository.setting(translationBundleSettingKey),
        ),
        'es',
        reason: 'the chosen translation bundle is remembered separately from '
            'the study pack',
      );

      await _enter(tester, 'hola');
      await _tapTranslate(tester);
      final call = runtime.calls.single;
      expect(call.from, 'en',
          reason: 'a Latin-script bundle cannot tell Spanish from English, '
              'so the chosen direction (English into Spanish) stands');
      expect(call.to, 'es');
      expect(call.files.model, '/models/es/en-es/model.enes.bin');
      expect(call.files.shortlist, '/models/es/en-es/lex.enes.bin');
      expect(call.files.vocabs, <String>['/models/es/en-es/vocab.enes.spm']);
    });

    testWidgets('the hint sends the user to Settings for more languages',
        (tester) async {
      final fixture = await _enabledFixture(tester, repository: harness.repository);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await tester.tap(find.byKey(_pillKey));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('الإعدادات'),
        findsOneWidget,
        reason: 'the sheet explains where the other languages are downloaded',
      );
      expect(
        find.textContaining('حِزم الترجمة'),
        findsOneWidget,
      );
    });

    testWidgets('dismissing the sheet leaves the active bundle alone',
        (tester) async {
      final fixture = await _enabledFixture(tester, repository: harness.repository, install: const <String>['es']);
      await _pumpApp(tester, harness.repository, translation: fixture.controller);

      await tester.tap(find.byKey(_pillKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      expect(fixture.controller.activeCode, 'ar');
      expect(inHome('AR<==>EN'), findsOneWidget);
    });
  });

  group('the tiles, as the reference draws them', () {
    testWidgets('each tile carries a circular badge and a trailing chevron',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      Finder circleIn(Finder scope) => find.descendant(
            of: scope,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is DecoratedBox &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration as BoxDecoration).shape == BoxShape.circle,
              description: 'a circular badge',
            ),
          );

      for (final tile in _tiles) {
        final tileSurface = find.ancestor(
          of: inHome(tile[0]),
          matching: find.byType(AppSurface),
        );
        expect(circleIn(tileSurface), findsOneWidget,
            reason: '"${tile[0]}" has no circular badge around its icon');
      }

      final chevrons = find.byIcon(Icons.chevron_left_rounded);
      expect(chevrons, findsNWidgets(4),
          reason: 'one chevron on each tile\'s trailing side');

      for (final tile in _tiles) {
        final title = tester.getRect(inHome(tile[0]));
        final chevron = tester.getRect(
          find.descendant(
            of: find.ancestor(
              of: inHome(tile[0]),
              matching: find.byType(AppSurface),
            ),
            matching: find.byIcon(Icons.chevron_left_rounded),
          ),
        );
        expect(chevron.center.dx, lessThan(title.center.dx),
            reason: 'the chevron of "${tile[0]}" is on the leading side');
      }
    });
  });

  group('the quick-launch grid', () {
    void expectSwitchedTo(WidgetTester tester, int index, Type screen) {
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.selectedIndex, index,
          reason: 'the bar did not follow the tile');
      expect(find.byType(screen), findsOneWidget);
      expect(find.byType(HomeScreen, skipOffstage: false), findsNothing,
          reason: 'Home is still in the tree, so a route was pushed over it');
    }

    testWidgets('بطاقات التعلم switches the bar to the deck', (tester) async {
      useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await _tapRevealed(tester, inHome(_tiles[1][0]));
      await settleDatabase(tester);

      expectSwitchedTo(tester, 1, FlashcardsScreen);
    });

    testWidgets('قاموسك الخاص pushes the user\'s dictionary, and the quiz tile '
        'is gone', (tester) async {
      useAPhone(tester);
      await _pumpApp(tester, harness.repository);

      expect(inHome(customDictionaryTitle), findsOneWidget);
      expect(inHome('الاختبارات'), findsNothing,
          reason: 'the quiz tile was replaced by the custom dictionary tile');
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('الاختبارات'),
        ),
        findsOneWidget,
        reason: 'the quiz is still reachable from the bottom bar',
      );

      await _tapRevealed(tester, inHome(customDictionaryTitle));
      await settleDatabase(tester);

      expect(find.byType(CustomDictionaryScreen), findsOneWidget);
      expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget,
          reason: 'the tile pushed a route; Home is still underneath it');
      expect(
        tester
            .widget<NavigationBar>(
                find.byType(NavigationBar, skipOffstage: false))
            .selectedIndex,
        0,
        reason: 'the custom dictionary is not one of the bar\'s four '
            'destinations',
      );
    });

    testWidgets('the grid reads custom, flashcards, statistics, favourites',
        (tester) async {
      useAPhone(tester);
      await _pumpApp(tester, harness.repository);

      Rect tile(String title) {
        final finder = inHome(title);
        if (finder.evaluate().isEmpty) return const Rect.fromLTWH(0, 0, 0, 0);
        return tester.getRect(finder);
      }

      // The grid is at the bottom of Home's scroll view; scroll it into view
      // before comparing the four tiles' laid-out positions.
      await tester.ensureVisible(inHome(customDictionaryTitle));
      await tester.pumpAndSettle();
      final custom = tile(customDictionaryTitle);
      final flashcards = tile('بطاقات التعلم');
      final statistics = tile('إحصائياتك');
      final favourites = tile('المفضلة');

      expect(custom.top, closeTo(flashcards.top, 1),
          reason: 'the first two tiles share the top row');
      expect(custom.left, greaterThan(flashcards.left),
          reason: 'the custom dictionary is first, at the right of the top row');
      expect(statistics.top, closeTo(favourites.top, 1),
          reason: 'the last two tiles share the second row');
      expect(statistics.left, greaterThan(favourites.left),
          reason: 'statistics is third, at the right of the second row');
      expect(custom.bottom, lessThanOrEqualTo(statistics.top),
          reason: 'the custom dictionary is above statistics');
    });

    testWidgets('إحصائياتك pushes statistics and leaves the bar where it was',
        (tester) async {
      useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await _tapRevealed(tester, inHome(_tiles[2][0]));
      await settleDatabase(tester);

      expect(find.byType(StatsScreen), findsOneWidget);
      expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget,
          reason: 'a push leaves Home mounted underneath; a tab switch removes it');
      expect(
        tester
            .widget<NavigationBar>(
                find.byType(NavigationBar, skipOffstage: false))
            .selectedIndex,
        0,
        reason: 'statistics is not one of the bar\'s four destinations',
      );
      expect(find.byType(MoreScreen, skipOffstage: false), findsNothing,
          reason: 'المزيد is a different destination, not a stand-in for stats');
    });

    testWidgets('the bar follows the tile and Back is not needed to return',
        (tester) async {
      useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await _tapRevealed(tester, inHome(_tiles[1][0]));
      await settleDatabase(tester);
      expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);

      await tester.tap(find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('الرئيسية'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
          0);
    });

    testWidgets('المفضلة pushes, because it is not a bar destination',
        (tester) async {
      useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await _tapRevealed(tester, inHome(_tiles[3][0]));
      await settleDatabase(tester);

      expect(find.byType(FavoritesScreen), findsOneWidget);
      expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
      expect(
        tester
            .widget<NavigationBar>(
                find.byType(NavigationBar, skipOffstage: false))
            .selectedIndex,
        0,
      );
    });

    testWidgets('a tile is a button to a screen reader', (tester) async {
      await _pumpApp(tester, harness.repository);

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.button == true &&
              widget.properties.label?.contains(_tiles[3][0]) == true,
          description: 'a semantics node flagged as a button for "${_tiles[3][0]}"',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the tiles grow with the text scale instead of clipping it',
        (tester) async {
      useAPhone(tester);

      Rect tileSurface(String title) => tester.getRect(
            find.ancestor(
              of: inHome(title),
              matching: find.byType(AppSurface),
            ),
          );

      await _pumpHome(tester, harness, packKey: 'not-installed');
      expect(tester.takeException(), isNull);
      final baseHeight = tileSurface(_tiles[0][0]).height;

      await _pumpHome(
        tester,
        harness,
        packKey: 'not-installed',
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
      final scaledHeight = tileSurface(_tiles[0][0]).height;

      expect(scaledHeight, greaterThan(baseHeight),
          reason: 'the height follows the measured text, not a fixed ratio');
      for (final tile in _tiles) {
        expect(inHome(tile[0]), findsOneWidget);
        expect(inHome(tile[1]), findsOneWidget);
        expect(tileSurface(tile[0]).height, closeTo(scaledHeight, 0.5),
            reason: 'every tile in a row shares the measured height');
      }
    });
  });

  group('opening a word', () {
    testWidgets('the word-of-the-day button hands its word to onOpenWord',
        (tester) async {
      final opened = <VocabEntry>[];
      final expected = WordOfTheDay.pick(_fixtureEntries, DateTime.now());

      await _pumpHome(tester, harness,
          packKey: 'en_ar', onOpenWord: opened.add);

      await tester.tap(inHome(_meaningButton));
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single, expected);
    });
  });

  group('with no pack installed', () {
    testWidgets('the grid still stands and no word of the day is invented',
        (tester) async {
      await _pumpHome(tester, harness, packKey: 'not-installed');

      expect(tester.takeException(), isNull);
      expect(inHome(_wordOfTheDayLabel), findsNothing);
      expect(inHome(_tiles[0][0]), findsOneWidget);
      expect(inHome(_greeting), findsOneWidget);
    });

    testWidgets('the header is drawn while the pack key is still resolving',
        (tester) async {
      await _pumpHome(tester, harness, packKey: '');

      expect(inHome(_greeting), findsOneWidget);
      expect(inHome(_wordOfTheDayLabel), findsNothing);
      expect(inHome(_tiles[0][0]), findsOneWidget);
    });
  });
}
