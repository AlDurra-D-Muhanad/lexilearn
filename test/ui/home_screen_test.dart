import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/dictionary/dictionary_artifact.dart';
import 'package:lexilearn/data/dictionary/dictionary_installer.dart';
import 'package:lexilearn/data/dictionary/dictionary_models.dart';
import 'package:lexilearn/data/dictionary/dictionary_schema.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/dictionary_pack.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/domain/word_of_the_day.dart';
import 'package:lexilearn/ui/custom_dictionary/custom_dictionary_screen.dart';
import 'package:lexilearn/ui/dictionary/dictionary_controller.dart';
import 'package:lexilearn/ui/favorites/favorites_screen.dart';
import 'package:lexilearn/ui/flashcards/flashcards_screen.dart';
import 'package:lexilearn/ui/home/home_screen.dart';
import 'package:lexilearn/ui/more/more_screen.dart';
import 'package:lexilearn/ui/stats/stats_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:lexilearn/ui/wallpaper/nature_photo.dart';
import 'package:lexilearn/ui/wallpaper/wallpaper_catalog.dart';
import 'package:lexilearn/ui/wallpaper/wallpaper_gradient.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../data/dictionary/dictionary_test_env.dart';
import '../helpers/test_env.dart';

/// The chrome strings the artwork draws on the Home phone. Pinned here rather
/// than derived, so a changed string is a failing test and not a silent drift
/// away from `docs/design/brand-reference.png`.
const _greeting = 'مرحباً بك!';
const _subheading = 'كل كلمة جديدة تقرّبك من هدفك';
const _searchHint = 'ابحث عن كلمة...';
const _wordOfTheDayLabel = 'Word of the Day';
const _meaningButton = 'معرفة المعنى';
const _noResults = 'لا توجد نتائج. جرّب جزءاً من الكلمة.';
const _dictionaryUnavailable = 'المعجم غير جاهز للبحث بعد.';

/// The English note on one fixture entry, so the row's note alignment has a
/// string to point at that is not the term above it.
const _buriedNote = 'buried treasure';

/// The 2×2 quick-launch grid, in reading order: title, then the grey subtitle
/// the artwork prints under it.
///
/// **The custom dictionary took the quiz's place**, because the quiz is still
/// one tap away in the bottom bar. The order here is the order the grid builds
/// its children in, which is also reading order: the first child is top-right
/// in this app's RTL layout.
const _tiles = <List<String>>[
  <String>[customDictionaryTitle, 'أنشئ قاموسك الخاص'],
  <String>['بطاقات التعلم', 'ابدأ الآن'],
  <String>['إحصائياتك', 'تقدمك وإنجازك'],
  <String>['المفضلة', 'كلماتك المفضلة'],
];

/// Everything inside the Home screen and nothing outside it.
///
/// The bottom bar is mounted alongside Home, so every grid assertion is scoped
/// here. Unscoped, a string the bar also draws matches twice and `tap` throws
/// instead of navigating — and the bar's own «الاختبارات» must never satisfy an
/// assertion about the grid.
Finder inHome(String text) =>
    find.descendant(of: find.byType(HomeScreen), matching: find.text(text));

/// A `Text` carrying exactly [text].
///
/// `find.text` also matches an `EditableText`, so once the search field holds
/// `'مدفون'` a plain `find.text('مدفون')` finds the field *and* the result row.
/// The RTL assertion is about the result row, so it needs the `Text` alone.
Finder textWidget(String text) =>
    find.byWidgetPredicate((widget) => widget is Text && widget.data == text,
        description: 'a Text widget showing "$text"');

/// Sizes the surface like the phone the artwork is drawn on.
///
/// A thin alias for the shared `useAPhone`, kept only so this file's intent is
/// readable at the call site, exactly as `_pumpApp` is for `pumpShell`. The
/// helper itself lives in `test/helpers/test_env.dart` because
/// `test/ui/stats_screen_test.dart` needs the identical thing and the two copies
/// were byte-for-byte the same.
void _useAPhone(WidgetTester tester) => useAPhone(tester);

/// Mounts the app and waits for both start-up reads.
///
/// A thin alias for the shared `pumpShell`, kept only so this file's intent is
/// readable at the call site. `HomeScreen` reads the pack a second time — it
/// cannot until the shell has resolved the pack key — and `pumpShell` waits for
/// both, so no test here needs a private `runAsync` turn of its own.
Future<void> _pumpApp(WidgetTester tester, VocabRepository repository) =>
    pumpShell(tester, repository);

/// Types [value] into the search field and lets both halves of the wait finish.
///
/// Two different clocks, and both are needed. The debounce is a `Timer` on the
/// fake-async clock, so it needs `pump(300ms)` — `pumpAndSettle` returns as soon
/// as no frame is scheduled, and a pending timer schedules none. The read that
/// follows is a real sqflite FFI future, which only completes on the real event
/// loop, which is the same one-line reason `pumpShell` exists.
///
/// **The second half is [realTurnThenSettle] and not `settleDatabase`, and the
/// order is the whole point.** Home's results list shows an indeterminate
/// `CircularProgressIndicator` while that read is in flight, and a
/// `pumpAndSettle` that runs while one is on screen never returns. These two
/// lines used to be written out privately here as well as in `golden_test.dart`,
/// which is two copies of a dance whose ordering is the thing worth sharing.
Future<void> _search(WidgetTester tester, String value) async {
  await tester.enterText(find.byType(TextField), value);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await realTurnThenSettle(tester);
}

/// Types [value] into the dictionary search and waits for the row to appear.
///
/// **The polling loop is the dictionary's own settle.** The shared
/// `settleDatabase` / `realTurnThenSettle` count the app database's
/// operations; the dictionary is a separate read-only database on another
/// isolate, so its answer is not one of them. `golden_test.dart`'s
/// `_typeDictionaryQuery` documents the same gap and gives real time in small
/// slices until the answer is on screen.
Future<void> _searchDictionary(WidgetTester tester, String value) async {
  await tester.enterText(find.byType(TextField), value);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  for (var round = 0; round < 50; round++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (textWidget(value).evaluate().isNotEmpty) break;
  }
  await realTurnThenSettle(tester);
}

/// Mounts [HomeScreen] on its own, with callbacks this test can observe.
///
/// `HomeShell` wires `onOpenWord` to the real `Navigator.push` of
/// `WordDetailRoute` — Task 14 landed it — so this file does not depend on that
/// to observe the callback, and mounts the screen directly instead. `HomeScreen`
/// reads its pack from SQLite in `initState`, so it needs the same one real turn
/// `pumpShell` gives the shell — **[realTurnThenSettle], not a copy of it.** The
/// two lines this used to spell out *were* that helper's body, line for line,
/// under a doc comment that claimed they were not a copy.
Future<void> _pumpHome(
  WidgetTester tester,
  TestHarness harness, {
  required String packKey,
  void Function(VocabEntry)? onOpenWord,
  void Function(String)? onPackSelected,
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(
    Provider<VocabRepository>.value(
      value: harness.repository,
      // The screen reads the dictionary's status and the app's theme seams.
      // This stand-in bypasses the app, so it supplies them here — the same
      // reason it supplies the repository.
      child: MultiProvider(
        providers: appSeamProviders(
          settings: createAppSettings(harness.repository),
        ),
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
            onPackSelected: onPackSelected ?? (_) {},
            onOpenWord: onOpenWord ?? (_) {},
          ),
        ),
      ),
    ),
  );
  await realTurnThenSettle(tester);
}

/// An installer that reports half-way and then never finishes.
///
/// The progress banner exists only while the copy is running, so a test needs a
/// copy that stays running. The returned future is never completed: the test
/// disposes the controller, and nothing here holds a timer or a file.
class _StalledInstaller extends DictionaryInstaller {
  _StalledInstaller();

  @override
  Future<DictionaryInstallOutcome> install({
    required Future<ByteData> Function(String key) load,
    required String targetPath,
    required String assetPath,
    int expectedBytes = 0,
    void Function(DictionaryInstallProgress progress)? onProgress,
  }) async {
    onProgress?.call(const DictionaryInstallProgress(
      bytesWritten: 50,
      totalBytes: 100,
    ));
    return Completer<DictionaryInstallOutcome>().future;
  }
}

/// An installer that reports half-way and waits for the test to release it.
///
/// Unlike [_StalledInstaller] this one can finish, so the test can drive the
/// real `DictionaryController.start()` through to an open engine and watch the
/// screen react to the arrival.
class _GatedProgressInstaller extends DictionaryInstaller {
  final Completer<void> release = Completer<void>();

  @override
  Future<DictionaryInstallOutcome> install({
    required Future<ByteData> Function(String key) load,
    required String targetPath,
    required String assetPath,
    int expectedBytes = dictionaryArtifactBytes,
    void Function(DictionaryInstallProgress progress)? onProgress,
  }) async {
    onProgress?.call(const DictionaryInstallProgress(
      bytesWritten: 50,
      totalBytes: 100,
    ));
    await release.future;
    return DictionaryInstallOutcome.alreadyInstalled;
  }
}

/// The pack under test, as literals.
///
/// **Every entry carries a phonetic**, so the card's third line is always
/// drawn. Without one the phonetic branch of the card never renders, and a
/// test that says "the phonetic carries the artwork's shadow" would be
/// asserting nothing on the days the word of the day happens to be an entry
/// without a phonetic.
///
/// Declared once and used for *both* the installed pack and the expected word of
/// the day. Reading them back out of the database inside a `testWidgets` body
/// would be the fake-async trap `test_env.dart` documents: a real sqflite future
/// never completes in that zone, and the test hangs instead of failing.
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
    note: _buriedNote,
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
    testWidgets('the greeting, the search field and the grid are all there',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      expect(inHome(_greeting), findsOneWidget);
      expect(inHome(_subheading), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(inHome(_searchHint), findsOneWidget);
      expect(inHome(_wordOfTheDayLabel), findsOneWidget);
    });

    testWidgets('the grid carries the artwork\'s four tiles', (tester) async {
      await _pumpApp(tester, harness.repository);

      for (final tile in _tiles) {
        expect(inHome(tile[0]), findsOneWidget, reason: 'missing tile "${tile[0]}"');
        expect(inHome(tile[1]), findsOneWidget, reason: 'missing "${tile[1]}"');
      }
    });

    testWidgets('every surface on the dashboard is an AppSurface', (tester) async {
      // The rule is meant to be checkable, not argued: the four grid tiles and
      // the word-of-the-day card all go through the shared surface, which is what
      // carries the brand shadow and the radius. The card says "not the neutral
      // fill" through `AppSurface.fill`, so it is still one of these.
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
      // And nothing anywhere on the dashboard is a bare Card, which is the other
      // half of the same rule.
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
      // **The frame under the photograph, and it is the second surface** — the
      // reference's own card interior, `#071937` in the dark palette and the
      // page background in the inverted one. It is the colour the card shows
      // before the photograph's first decode, and the one it falls back to if
      // a photograph never loads.
      expect(surface.fill, AppColors.backgroundLight);
      expect(surface.fill, isNot(AppColors.gold),
          reason: 'the gold is a fill for buttons, not for this card');
    });

    testWidgets('the active pack is named on the screen', (tester) async {
      await _pumpApp(tester, harness.repository);

      // **The name, not the key.** The key was on this chip in front of the
      // user — `dictionary_en_ar` — and a pack key is an identifier.
      expect(inHome('English to Arabic'), findsOneWidget);
      expect(inHome('en_ar'), findsNothing,
          reason: 'a pack key is an identifier and must not reach the user');
    });

    testWidgets('the field takes its outline from the theme, not from itself',
        (tester) async {
      // Material 3 synthesises a filled field's outline from `enabledBorder` /
      // `focusedBorder` / `disabledBorder` and ignores `border` when they are
      // null, falling back to `colorScheme.onSurfaceVariant` — the muted text
      // role. So the outline lives in `AppTheme`, exactly once, and this screen
      // restates none of it. The screen-side assertion is that the borders are
      // *absent* here; the theme-side guard is `test/design/input_outline_test.dart`.
      await _pumpApp(tester, harness.repository);

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration?.border, isNull);
      expect(field.decoration?.enabledBorder, isNull);
      expect(field.decoration?.focusedBorder, isNull);
      expect(field.decoration?.disabledBorder, isNull);

      // And the mounted decorator still resolves the brand hairline, so this is
      // a check that the theme supplies it rather than that it is missing.
      final decoration =
          tester.widget<InputDecorator>(find.byType(InputDecorator)).decoration;
      expect(
        (decoration.enabledBorder! as OutlineInputBorder).borderSide.color,
        AppColors.borderLight,
      );
    });

    testWidgets('the field does not bind its text to Inter', (tester) async {
      // An Arabic query typed into an Inter-bound field renders as tofu, which
      // would make the bilingual search unreadable in the one place it is typed.
      await _pumpApp(tester, harness.repository);

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration?.hintText, isNotNull);
      expect(field.style?.fontFamily, isNot('Inter'),
          reason: 'an explicit Inter style would render an Arabic query as tofu');
      // With no explicit style the field inherits the theme's family, which must
      // be the one that carries Arabic.
      expect(
        Theme.of(tester.element(find.byType(TextField))).textTheme.bodyLarge?.fontFamily,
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

      // Search, which replaces the whole body, then come back.
      await _search(tester, 'bur');
      expect(inHome(_meaningButton), findsNothing,
          reason: 'the dashboard should have given way to the results');

      await _search(tester, '');
      expect(inHome(expected.term), findsOneWidget,
          reason: 'the card came back with a different word');
    });

    testWidgets('the card carries one of the user\'s photographs', (tester) async {
      await _pumpApp(tester, harness.repository);

      final photo = find.byType(NaturePhoto);
      expect(photo, findsOneWidget,
          reason: 'the card is the artwork\'s photograph, not a brand wash');
      final card = tester.widget<NaturePhoto>(photo);
      expect(card.assetPath, isIn(Wallpapers.light),
          reason: 'a light phone draws the light set, as the user filed it');
      expect(card.nextAssetPath, isIn(Wallpapers.light),
          reason: 'the next one warmed is from the same set');
      expect(card.nextAssetPath, isNot(card.assetPath));
      expect(card.fit, BoxFit.cover,
          reason: 'the card is not 2:1, so contain would letterbox it');
    });

    testWidgets('it holds the photograph for ten seconds and then changes it',
        (tester) async {
      // The interval is read from the token the screen passes in, so a change to
      // `AppDurations.wallpaper` is what this test would have to be re-read for
      // — it does not carry a private copy of the number.
      await _pumpApp(tester, harness.repository);
      expect(AppDurations.wallpaper, const Duration(seconds: 10));

      String shown() =>
          tester.widget<NaturePhoto>(find.byType(NaturePhoto)).assetPath;
      final first = shown();

      await tester.pump(const Duration(seconds: 9));
      expect(shown(), first, reason: 'it changed early');

      await tester.pump(const Duration(seconds: 1));
      expect(shown(), isNot(first), reason: 'ten seconds passed and it did not');
      // The fade is still running, so the previous frame is on screen too.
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
      double topOf(Finder text) {
        final r = tester.getRect(text);
        return (r.top - card.top) / card.height;
      }

      double bottomOf(Finder text) {
        final r = tester.getRect(text);
        return (r.bottom - card.top) / card.height;
      }

      // Measured off this very tree, so the constant
      // `WallpaperGradient.wordBandTop` is checked against the layout it exists
      // for rather than against a comment about a layout that might have moved.
      //
      // **The knee is the word's *top*, not its bottom.** The ramp has to be at
      // its peak across the *whole* of the word, so the word's top is the last
      // moment the ramp can still reach 0.60.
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
      // And the ramp holds past the button, because the artwork's card is dark
      // from the word to the bottom edge.
      expect(
        topOf(inHome(_meaningButton)),
        greaterThan(WallpaperGradient.wordBandTop),
        reason: 'the button is inside the ramp\'s held region, which is what '
            'the scrim never had',
      );

      // And the card really carries one gradient, in the ramp's shape.
      // **Found by its gradient, not by being the first DecoratedBox** — the
      // card contains several (the button's own among them) and `.first` picked
      // one of those, which is how the first version of this assertion died on
      // a null `gradient`.
      //
      // **Counted by the INK ramp, and not by every gradient on the card.**
      // The card carries a second gradient now — the short gold rule beside
      // the "Word of the Day" label, which the reference draws and the user
      // asked for — and the assertion has always been about the *ink* ramp
      // (its own name says so). Filtering by the ramp's own first colour
      // keeps the count exact rather than loose.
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
      expect(ramps, hasLength(1),
          reason: 'the card carries exactly one ink ramp');
      final gradient = ramps.single as LinearGradient;
      // **The scrim's shape is gone.** It held 0.60 across the top 58% and
      // released to nothing at the bottom; this one starts at nothing on the
      // top edge and holds 0.60 to the bottom.
      expect(gradient.colors.first.a, 0.0,
          reason: 'the top of the card is bare photograph, as in the artwork');
      expect(gradient.colors.last.a, WallpaperGradient.peakAlpha,
          reason: 'the ramp dims the bottom gradually and holds');
      expect(gradient.stops![1], WallpaperGradient.wordBandTop);
    });

    testWidgets('the card\'s text is white in light mode, as the artwork '
        'draws it', (tester) async {
      await _pumpApp(tester, harness.repository);

      // **The artwork draws "serenity" in white** on its light card, and the
      // card's text sits on a photograph — so the ink is the app's white, not
      // the light mode's body ink.
      //
      // **The term, not the label.** The label is the one run of the card's
      // text that is *not* white: it is the brand's gold, because the
      // reference draws it in gold and the user asked for it — «جملة word of
      // the day ليست ذهبية». The word and the phonetic are still the card's
      // own white ink, and this is the test that says so.
      final term = tester.widget<Text>(
        inHome(WordOfTheDay.pick(_fixtureEntries, DateTime.now()).term),
      );
      expect(term.style?.color, AppColors.onPhoto);
      expect(AppColors.onPhoto, const Color(0xFFFFFFFF));
    });

    testWidgets('the card\'s text is white in dark mode too', (tester) async {
      // **The artwork draws "ambition" in white** on its dark card, and the
      // photograph does not change with the phone's theme. The app's dark
      // *body* ink `#F9FAFB` is 3.3% the weaker over the same photograph, and
      // that put the word over one of the user's photographs at 4.497:1 —
      // 0.003 below AA. See `AppColors.onPhoto`.
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await _pumpApp(tester, harness.repository);

      final term = tester.widget<Text>(
        inHome(WordOfTheDay.pick(_fixtureEntries, DateTime.now()).term),
      );
      expect(term.style?.color, AppColors.onPhoto);
      // **The card keeps its own ink token, and the reason is the photograph.**
      // The app's dark body ink is now `#FFFFFF` too — the new identity's text
      // is white in both modes — so the two colours coincide and the old
      // "not the app's dark body ink" assertion no longer says anything. What
      // it *does* say is that the card's ink is the **photograph's** ink and
      // not the theme's: it is drawn on a picture, and a picture does not
      // change with the phone's theme.
      expect(AppColors.onPhoto, const Color(0xFFFFFFFF));
      expect(AppColors.textDark, AppColors.onPhoto,
          reason: 'in the new identity the dark body ink is white as well, so '
              'the card\'s ink is the photograph\'s own and not the theme\'s');
    });

    testWidgets('the card\'s text bands are the ones the legibility test '
        'measures over', (tester) async {
      // **The four bands are shared, and this is what keeps them honest.**
      // `test/ui/wallpaper_legibility_test.dart` samples the photographs over
      // these four bands, and it cannot see the tree — so if the card's layout
      // moved and the shared numbers did not, the legibility numbers would
      // quietly be about a card that no longer exists. This measures the
      // rendered tree and compares it.
      //
      // **On the golden phone**, because the bands are fractions of the card's
      // height and the card is as wide as the phone: at the default 800x600
      // surface the card is a different shape and the fractions are different
      // numbers, so the comparison would be against a card that is not the
      // shipped one.
      _useAPhone(tester);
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
            reason: 'the $name band has moved: the legibility test samples '
                'the photographs over the shared number, not over this one');
        expect(measured[name]![1], closeTo(expected[1], 0.002),
            reason: 'the $name band has moved: the legibility test samples '
                'the photographs over the shared number, not over this one');
      }
    });

    testWidgets('the label, the word and the phonetic carry the artwork\'s '
        'text shadow', (tester) async {
      await _pumpApp(tester, harness.repository);

      // **The artwork keeps its text legible with a soft dark shadow, not with
      // a band of ink over the picture.** Every run of text that sits on the
      // photograph carries it.
      final shadow = AppShadows.onPhoto.single;
      expect(shadow.color.a, greaterThan(0.5),
          reason: 'the shadow has to be dark enough to read as one');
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
      expect(entry.phonetic, isNotEmpty,
          reason: 'every fixture entry carries a phonetic, so this test is not '
              'vacuous');
      final phonetic = find.descendant(
        of: find.byType(HomeScreen),
        matching: find.text(entry.phonetic),
      );
      expect(phonetic, findsOneWidget);
      final style = tester.widget<Text>(phonetic).style;
      expect(style?.shadows, AppShadows.onPhoto);
    });

    testWidgets('the pronunciation icon is the brand\'s gold',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      // **The artwork draws the speaker in gold, and the gold is one value in
      // both modes.** It sits on the ramp, which is the app's darkest navy at
      // 0.60, so it is legible over every one of the thirteen photographs in
      // both brightnesses.
      expect(AppColors.gold, const Color(0xFFF3AC43));

      // `find.byIcon`, not `find.widgetWithIcon(Icon, …)`: the latter is
      // `find.ancestor(of: find.byIcon(icon), matching: find.byType(Icon))`,
      // and an `Icon` is not its own ancestor, so it finds nothing.
      final speaker = tester.widget<Icon>(find.byIcon(Icons.volume_up_rounded));
      expect(speaker.color, AppColors.gold);
      expect(speaker.color, isNot(AppColors.surfaceLight),
          reason: 'the artwork draws the speaker in gold, not in white');
    });

    testWidgets('the button is the gold pill with the app\'s darkest ink on it',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      final button = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, _meaningButton),
      );
      final style = button.style;
      expect(style, isNotNull);

      // **The primary is a FILL**, and this is the button the identity
      // document's rule 1 is about: a solid gold pill.
      final fill = style!.backgroundColor!.resolve(<WidgetState>{});
      expect(fill, AppColors.gold);
      expect(fill!.a, 1.0,
          reason: 'the gold pill is opaque, not a translucent wash');

      // **And the ink on it is the darkest ink in the app**, which measures
      // 9.89 : 1 against the gold in both modes.
      final label = tester.widget<Text>(find.text(_meaningButton));
      expect(label.style?.color ?? AppColors.onGold, AppColors.onGold);
      expect(contrastRatio(AppColors.onGold, AppColors.gold),
          greaterThanOrEqualTo(4.5));
    });
  });

  group('searching', () {
    testWidgets('typing an English prefix narrows the list', (tester) async {
      await _pumpApp(tester, harness.repository);
      await _search(tester, 'bur');

      expect(inHome('Buried'), findsOneWidget);
      expect(inHome('ghost clusters'), findsNothing);
    });

    testWidgets('an Arabic query matches the translation and renders it RTL',
        (tester) async {
      await _pumpApp(tester, harness.repository);
      await _search(tester, 'مدفون');

      expect(inHome('Buried'), findsOneWidget);
      expect(textWidget('مدفون'), findsOneWidget);
      // An English term in an Arabic app must not be reordered by the app's
      // direction; a translation must be.
      final term = tester.widget<Text>(textWidget('Buried'));
      expect(term.textDirection, TextDirection.ltr);
      expect(term.textAlign, TextAlign.right,
          reason: 'an LTR term still sits against the RTL row\'s right edge');
      expect(tester.widget<Text>(textWidget('مدفون')).textDirection,
          TextDirection.rtl);
      // The English note is LTR for the same shaping reason, and aligns with
      // the term above it rather than against the row's LTR start (the left).
      final note = tester.widget<Text>(textWidget(_buriedNote));
      expect(note.textDirection, TextDirection.ltr);
      expect(note.textAlign, TextAlign.right);
    });

    testWidgets('a query with no matches shows an empty message', (tester) async {
      await _pumpApp(tester, harness.repository);
      await _search(tester, 'zzzzzz');

      expect(inHome(_noResults), findsOneWidget);
    });

    testWidgets('the results wait for the field to pause', (tester) async {
      // The debounce: 250ms is long enough to coalesce a fast typist and short
      // enough to feel immediate, and it is what keeps every keystroke from
      // hitting SQLite.
      await _pumpApp(tester, harness.repository);

      await tester.enterText(find.byType(TextField), 'bur');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Asserted on the results list rather than on the word "Buried": the word
      // of the day is one of this pack's three terms, so on some days of the
      // year the dashboard *is* showing "Buried" and the assertion would pass
      // or fail with the calendar instead of with the code.
      expect(find.byType(ListTile), findsNothing,
          reason: 'the database was queried before the field paused');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(inHome(_tiles[0][0]), findsOneWidget,
          reason: 'the dashboard should still be standing');
    });

    testWidgets('clearing the field brings the dashboard back', (tester) async {
      await _pumpApp(tester, harness.repository);
      await _search(tester, 'bur');
      expect(inHome('Buried'), findsOneWidget);

      await _search(tester, '');
      expect(inHome(_tiles[0][0]), findsOneWidget);
    });

    testWidgets('the clear button empties the field', (tester) async {
      await _pumpApp(tester, harness.repository);
      await _search(tester, 'bur');
      expect(find.byIcon(Icons.close), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await realTurnThenSettle(tester);

      expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
          isEmpty);
      expect(inHome(_tiles[0][0]), findsOneWidget);
    });

    testWidgets('the clear button is not drawn while the field is empty',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      expect(find.byIcon(Icons.close), findsNothing);
    });

    testWidgets('the clear button appears with the first keystroke, not after '
        'the debounce', (tester) async {
      // Driven by the controller's query this button waited 250 ms for a
      // character the user had already typed: 0 clear buttons before typing,
      // 0 at +100 ms, 1 only once the debounce had fired. The field's own text
      // is the thing the button erases, so that is what it now reads.
      await _pumpApp(tester, harness.repository);
      expect(find.byIcon(Icons.close), findsNothing);

      await tester.enterText(find.byType(TextField), 'b');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byIcon(Icons.close), findsOneWidget,
          reason: 'the clear button must not wait for the debounce');
    });

    testWidgets('a field holding only spaces shows no clear button',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();

      expect(find.byIcon(Icons.close), findsNothing,
          reason: 'spaces are not something to clear');
    });
  });

  group('the tiles, as the reference draws them', () {
    testWidgets('each tile carries a circular badge and a trailing chevron',
        (tester) async {
      await _pumpApp(tester, harness.repository);

      // **The badge.** One per tile, each a circle of the icon badge's own
      // colour with the tile's icon inside it. Scoped to the tile, because the
      // header's book mark is a circle too.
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

      // **The chevron, on the trailing side.** The app reads right to left, so
      // the trailing side is the left, and the glyph points the way the
      // reading goes. The reference is a left-to-right mock, so its own
      // chevron is on the right and points right — the mirror of this one.
      final chevrons = find.byIcon(Icons.chevron_left_rounded);
      expect(chevrons, findsNWidgets(4),
          reason: 'one chevron on each tile\'s trailing side');

      // **And it really is on the trailing side**, not merely present: the
      // chevron of a tile sits to the left of that tile's own title.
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

  group('the word of the day, and the dictionary that carries it', () {
    /// The shipped dictionary, opened once.
    ///
    /// **In `setUpAll`, never inside a `testWidgets` body.** A real sqflite
    /// future never completes inside a fake-async zone, and the failure mode
    /// is a ten-minute hang with no message naming the cause
    /// (`docs/engineering-standards.md` §5).
    late DictionaryFixture fixture;
    late DictionaryEntry childEntry;

    setUpAll(() async {
      fixture = await DictionaryFixture.open();
      childEntry = (await fixture.store.entryByNorm('child'))!;
    });

    tearDownAll(() async {
      await fixture.close();
    });

    Widget hostWith(DictionaryController dictionary) => MultiProvider(
          providers: <SingleChildWidget>[
            Provider<VocabRepository>.value(value: harness.repository),
            ...appSeamProviders(
              settings: createAppSettings(harness.repository),
              dictionary: dictionary,
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) =>
                Directionality(textDirection: TextDirection.rtl, child: child!),
            home: HomeScreen(
              packKey: dictionaryPackKey,
              onPackSelected: (_) {},
              onOpenWord: (_) {},
            ),
          ),
        );

    testWidgets(
        'a query typed while the copy runs is re-run when the engine lands, '
        'not declared "no results"', (tester) async {
      final installer = _GatedProgressInstaller();
      final dictionary = DictionaryController(
        repository: harness.repository,
        installer: installer,
        loadAsset: (_) async => ByteData(0),
        loadMorphology: (_) async =>
            File(morphologyAssetPath).readAsStringSync(),
        targetPath: File(dictionaryAssetPath).absolute.path,
        databaseFactory: databaseFactoryFfi,
      );
      addTearDown(dictionary.dispose);
      unawaited(dictionary.start());

      await tester.pumpWidget(hostWith(dictionary));
      await realTurnThenSettle(tester);
      expect(dictionary.isInstalling, isTrue);

      await tester.enterText(find.byType(TextField), 'child');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // While the copy runs: the determinate progress banner explains the wait
      // instead of a false "no results" (or a pack search that cannot find the
      // dictionary's words).
      final progress = find.descendant(
        of: find.byType(HomeScreen),
        matching: find.byType(LinearProgressIndicator),
      );
      expect(progress, findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(progress).value, 0.5);
      expect(inHome(_noResults), findsNothing);
      expect(inHome(_dictionaryUnavailable), findsNothing);
      expect(textWidget(childEntry.word), findsNothing);

      // The copy finishes and the engine opens. The query the field already
      // holds must run by itself, with no further typing.
      installer.release.complete();
      for (var round = 0;
          round < 200 && !textWidget(childEntry.word).evaluate().isNotEmpty;
          round++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await realTurnThenSettle(tester);

      expect(dictionary.isReady, isTrue);
      expect(textWidget(childEntry.word), findsOneWidget,
          reason: 'the pending query ran as soon as the engine arrived');
      expect(inHome(_noResults), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('with no engine coming, a dictionary query says it is not ready '
        'instead of "no results"', (tester) async {
      final dictionary = DictionaryController.idle();
      addTearDown(dictionary.dispose);
      unawaited(dictionary.start());

      await tester.pumpWidget(hostWith(dictionary));
      await realTurnThenSettle(tester);

      await tester.enterText(find.byType(TextField), 'child');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await realTurnThenSettle(tester);

      expect(inHome(_dictionaryUnavailable), findsOneWidget);
      expect(inHome(_noResults), findsNothing);
      expect(textWidget(childEntry.word), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('the card appears when the dictionary lands, with no '
        'navigation at all', (tester) async {
      // **The defect, and the fix.**
      //
      // The dictionary is copied onto the device **off the UI path**: 26 MB,
      // on the first launch, while the app is already on screen. Until that
      // copy lands, the dictionary's pack has no readable words at all, so
      // there is nothing for the word of the day to pick and the card is not
      // drawn.
      //
      // The read that filled the card's entries happened in `initState`,
      // before the copy finished, and nothing read the pack again — so the
      // user saw no card until they navigated away and back, because *coming
      // back* is what built a new `State` and ran a new `initState`.
      //
      // The signal is the dictionary's arrival, and this test drives it:
      // the engine lands on the repository and the controller says so, which
      // is exactly what `DictionaryController.start` does — it attaches the
      // engine and *then* notifies.
      final dictionary = DictionaryController.idle();
      addTearDown(dictionary.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: <SingleChildWidget>[
            Provider<VocabRepository>.value(value: harness.repository),
            ...appSeamProviders(
              settings: createAppSettings(harness.repository),
              dictionary: dictionary,
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) =>
                Directionality(textDirection: TextDirection.rtl, child: child!),
            home: HomeScreen(
              packKey: dictionaryPackKey,
              onPackSelected: (_) {},
              onOpenWord: (_) {},
            ),
          ),
        ),
      );
      await realTurnThenSettle(tester);

      // **No card, because the dictionary has no engine yet.**
      expect(inHome(_meaningButton), findsNothing,
          reason: 'the pack has no words to pick a word from');

      // **The copy finishes.**
      harness.repository.attachDictionary(fixture.engine);
      dictionary.notifyListeners();
      await realTurnThenSettle(tester);

      // **The card is there — and nothing navigated.**
      expect(inHome(_meaningButton), findsOneWidget,
          reason: 'the card must appear on the signal, not after a navigation');
      expect(find.byType(HomeScreen), findsOneWidget,
          reason: 'the screen is still the one that was mounted');
    });

    testWidgets('a dictionary row aligns its Latin headword and phonetic '
        'against the right edge', (tester) async {
      // The dictionary's rows are RTL, like every other row in the app, but
      // the headword and its phonetic are Latin runs. LTR on them decides how
      // the run is shaped and ordered; without an explicit right alignment
      // they sit against the start of their own LTR box — the *left* edge of
      // an RTL row — while the Arabic sense under them sits on the right.
      harness.repository.attachDictionary(fixture.engine);
      // **Not disposed here.** `DictionaryController.dispose` closes its
      // engine, and this fixture's engine and database are shared by every
      // test in the group and closed in `tearDownAll`.
      final dictionary = DictionaryController.ready(fixture.engine);

      await tester.pumpWidget(
        MultiProvider(
          providers: <SingleChildWidget>[
            Provider<VocabRepository>.value(value: harness.repository),
            ...appSeamProviders(
              settings: createAppSettings(harness.repository),
              dictionary: dictionary,
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) =>
                Directionality(textDirection: TextDirection.rtl, child: child!),
            home: HomeScreen(
              packKey: dictionaryPackKey,
              onPackSelected: (_) {},
              onOpenWord: (_) {},
            ),
          ),
        ),
      );
      await realTurnThenSettle(tester);

      await _searchDictionary(tester, 'child');

      expect(textWidget(childEntry.word), findsOneWidget);
      final headword = tester.widget<Text>(textWidget(childEntry.word));
      expect(headword.textDirection, TextDirection.ltr);
      expect(headword.textAlign, TextAlign.right,
          reason: 'an LTR headword still starts at the RTL row\'s right edge');

      expect(childEntry.ipa, isNotNull);
      final phonetic = tester.widget<Text>(textWidget(childEntry.ipa!));
      expect(phonetic.textDirection, TextDirection.ltr);
      expect(phonetic.textAlign, TextAlign.right,
          reason: 'the phonetic lines up with the headword it describes');
      expect(tester.takeException(), isNull);
    });
  });

  group('the dictionary copy banner', () {
    testWidgets('the progress bar has a visible track and a legible fill',
        (tester) async {
      // The bar's unfilled track used to be the card's own surface, so the
      // part still to copy was invisible, and the fill was the bare brand gold
      // which measures 1.95 : 1 on a light surface. The track is the mode's
      // border hairline and the fill is `accentInk`, the same rule the
      // flashcards and quiz bars follow.
      final dictionary = DictionaryController(
        repository: harness.repository,
        installer: _StalledInstaller(),
        loadAsset: (_) async => ByteData(0),
        loadMorphology: (_) async => '',
        targetPath: 'unused-dictionary.db',
        databaseFactory: databaseFactoryFfi,
      );
      addTearDown(dictionary.dispose);
      unawaited(dictionary.start());

      Widget host(ThemeMode mode) => MultiProvider(
            providers: <SingleChildWidget>[
              Provider<VocabRepository>.value(value: harness.repository),
              ...appSeamProviders(
                settings: createAppSettings(harness.repository),
                dictionary: dictionary,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: mode,
              builder: (context, child) =>
                  Directionality(textDirection: TextDirection.rtl, child: child!),
              home: HomeScreen(
                packKey: dictionaryPackKey,
                onPackSelected: (_) {},
                onOpenWord: (_) {},
              ),
            ),
          );

      for (final mode in <ThemeMode>[ThemeMode.light, ThemeMode.dark]) {
        await tester.pumpWidget(host(mode));
        await realTurnThenSettle(tester);
        expect(tester.takeException(), isNull);

        final isDark = mode == ThemeMode.dark;
        final bar = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        final track = isDark ? AppColors.borderDark : AppColors.borderLight;
        expect(bar.value, 0.5, reason: 'the reported half-way progress is drawn');
        expect(bar.backgroundColor, track,
            reason: 'the unfilled track is visible, not the card\'s own fill');
        expect(bar.valueColor?.value, AppColors.accentInk(isDark));
        expect(bar.color, isNull);
        expect(contrastRatio(bar.valueColor!.value!, track),
            greaterThanOrEqualTo(3.0),
            reason: 'the fill clears the track at the non-text contrast floor');
      }
    });
  });

  group('the quick-launch grid', () {
    /// Asserts the tile *switched the bar* rather than pushing a route.
    ///
    /// The distinction is the whole point of the test and it has two halves: the
    /// bar's `selectedIndex` must have moved, and Home must be **gone from the
    /// tree**. A push leaves `HomeScreen` mounted underneath the pushed route and
    /// leaves `selectedIndex` at 0, so either half alone would pass for the
    /// behaviour this replaced.
    ///
    /// `skipOffstage: false` is load-bearing: the default skips offstage widgets,
    /// and a route pushed over Home makes it offstage — so the default finder
    /// reports "no HomeScreen" for a push and would pass this test for the wrong
    /// reason.
    void expectSwitchedTo(WidgetTester tester, int index, Type screen) {
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.selectedIndex, index,
          reason: 'the bar did not follow the tile');
      expect(find.byType(screen), findsOneWidget);
      expect(find.byType(HomeScreen, skipOffstage: false), findsNothing,
          reason: 'Home is still in the tree, so a route was pushed over it');
    }

    testWidgets('بطاقات التعلم switches the bar to the deck', (tester) async {
      _useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await tester.tap(inHome(_tiles[1][0]));
      await tester.pumpAndSettle();
      // The tile switched the bar rather than pushing, so the destination
      // mounted for the first time and its own read is now in flight. A body that
      // ends here leaves that read running - found by the slow-database sweep,
      // which turned this into `A Timer is still pending even after the widget
      // tree was disposed` in every tile below that mounts a read.
      await settleDatabase(tester);

      expectSwitchedTo(tester, 1, FlashcardsScreen);
    });

    testWidgets('قاموسك الخاص pushes the user\'s dictionary, and the quiz tile '
        'is gone', (tester) async {
      // **The artwork's replacement, and why it loses nothing.** The Home grid
      // used to carry an «الاختبارات» tile; the artwork replaces it with the
      // user's own dictionary, and the quiz is still one tap away in the bottom
      // bar. Both halves are asserted: the grid no longer offers the quiz, and
      // the bar still does.
      _useAPhone(tester);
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

      await tester.tap(inHome(customDictionaryTitle));
      await tester.pumpAndSettle();
      // The landing screen may issue its own read from `initState`; drained
      // before the body ends. Its inner text is another task's contract, so
      // this test asserts only that the right screen was pushed.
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
      // **Reading order, measured from the laid-out tree.** The app reads right
      // to left, so the first child is the top-right tile, the second is
      // top-left, and the next row starts beneath them. This is the artwork's
      // order once its left-to-right mock is mirrored into this app.
      _useAPhone(tester);
      await _pumpApp(tester, harness.repository);

      Rect tile(String title) => tester.getRect(inHome(title));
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
      // **A deliberate decision, replacing a placeholder this file used to pin.**
      // This test previously asserted `expectSwitchedTo(tester, 3, MoreScreen)` —
      // that the tile selected bar index 3, which is `المزيد`. It did so because
      // `المزيد` was still a placeholder with nothing behind it, and it was
      // flagged in review as a risk inherited by accident: it pinned a number
      // that stood for "somewhere else", not for a decision about statistics.
      //
      // The decision, and the evidence for it: `docs/design/brand-reference.png`
      // draws the bottom bar with exactly four items — الرئيسية, البطاقات,
      // الاختبارات, المزيد — in the light phone and again in the dark one, and
      // statistics is not among them in either. The same artwork draws a fourth
      // Home grid tile carrying the bar-chart glyph, and this is it. So
      // statistics is a route pushed from the grid, exactly as `المفضلة` is, and
      // index 3 stays `المزيد`.
      //
      // The push/switch distinction is asserted in both directions, because
      // either half alone passes for the other: a push leaves `HomeScreen`
      // mounted but offstage and the bar at 0, and a tab switch takes
      // `HomeScreen` out of the tree and moves the bar.
      _useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await tester.tap(inHome(_tiles[2][0]));
      await tester.pumpAndSettle();
      // The pushed screen issues its own read from `initState`, and
      // `pumpShell`'s two turns happened before it existed.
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
      _useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await tester.tap(inHome(_tiles[1][0]));
      await tester.pumpAndSettle();
      // **Task 15, and a timing assumption this test made implicitly.**
      // `_tiles[1][0]` is `بطاقات التعلم`, the one grid tile that is a **bar
      // destination**, and as of Task 15 it is the one that mounts a database
      // read of its own: `FlashcardsScreen` reads the pack to learn how many
      // cards the deck has. `pumpAndSettle` does not drive the real event loop —
      // only `runAsync` does — so without this turn the read is still in flight
      // when the test body ends, and the run fails with `A Timer is still pending
      // even after the widget tree was disposed` followed by
      // `SqfliteFfiException(error, Bad state: This database has already been
      // closed)`, thrown *after* the test had completed.
      //
      // Measured, not assumed: with `_DeckOwner` issuing **no read at all** this
      // test passes, and with the read restored and this line removed it fails.
      // So the read is what the wait is for — and the read is not optional, since
      // a deck cannot be dealt without the pack's words.
      //
      // This is the same helper, and the same reason, as `_openDestination` in
      // `home_shell_test.dart`, whose own doc comment names this situation: "a
      // destination or widget that mounts its own read needs only this".
      await settleDatabase(tester);
      expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);

      // Back through the bar, not through the navigator: the user is changing
      // tabs, not unwinding a route.
      await tester.tap(find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('الرئيسية'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 0);
    });

    testWidgets('المفضلة pushes, because it is not a bar destination',
        (tester) async {
      // Favourites is deliberately not a bottom-bar tab, per the artwork. The
      // tile is one of the two doors the brand draws to it, so it must stay a
      // push: there is no tab for it to switch to.
      _useAPhone(tester);
      await _pumpApp(tester, harness.repository);
      await tester.tap(inHome(_tiles[3][0]));
      await tester.pumpAndSettle();
      // `FavoritesScreen` reads the saved words in its `initState`, and it
      // mounted on this tap. Drained before the body ends, for the reason the
      // other two tiles carry - and the sweep caught this one twice over: the
      // read outlived the test and came back as `Bad state: This database has
      // already been closed` on `SELECT entry_id FROM favorites ...`, thrown
      // after the test had completed.
      await settleDatabase(tester);

      expect(find.byType(FavoritesScreen), findsOneWidget);
      // Home is still in the tree underneath — offstage, because a route is now
      // over it. That is what a push means here, and it is the one tile where it
      // is correct. `skipOffstage: false` is what makes this assertion say
      // something: the default finder would report zero and pass a push test
      // with a tab switch in it.
      expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
      // The bar is on the Home route underneath, so it is offstage too and the
      // finder has to be told not to skip it.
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
      // The grid used to fix each tile's height with a 1.15 aspect ratio, so a
      // larger text scale clipped the title and subtitle inside the tile. The
      // row height is now the larger of that ratio and the measured content.
      // On the 360-dp phone the default row is the ratio's 135.7 dp; at 1.3x
      // the measured title and subtitle exceed it, so the row has to grow.
      // No pack is installed so the word-of-the-day card — and its own label
      // row, which is not what this test is about — is not in the tree; the
      // test font is much wider than the shipped Arabic face, so at 1.3x the
      // label would overflow for a reason the grid's geometry has nothing to do
      // with.
      _useAPhone(tester);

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

    testWidgets('tapping a result hands that word to onOpenWord', (tester) async {
      final opened = <VocabEntry>[];
      await _pumpHome(tester, harness,
          packKey: 'en_ar', onOpenWord: opened.add);
      await _search(tester, 'bur');

      await tester.tap(inHome('Buried'));
      await tester.pumpAndSettle();

      expect(opened.single.term, 'Buried');
    });
  });

  group('with no pack installed', () {
    testWidgets('the grid still stands and no word of the day is invented',
        (tester) async {
      // `WordOfTheDay.pick` throws on an empty list, on purpose. The screen has
      // to decide what an empty pack looks like before it calls, and the answer
      // is "no card", not "an empty one".
      await _pumpHome(tester, harness, packKey: 'not-installed');

      expect(tester.takeException(), isNull);
      expect(inHome(_wordOfTheDayLabel), findsNothing);
      expect(inHome(_tiles[0][0]), findsOneWidget);
      expect(inHome(_greeting), findsOneWidget);
    });

    testWidgets('the header is drawn while the pack key is still resolving',
        (tester) async {
      // `HomeShell` starts with an empty key and fills it in once SQLite
      // answers. The screen must render through that window rather than sitting
      // on a blank page.
      await _pumpHome(tester, harness, packKey: '');

      expect(inHome(_greeting), findsOneWidget);
      expect(inHome(_wordOfTheDayLabel), findsNothing);
      expect(inHome(_tiles[0][0]), findsOneWidget);
    });
  });
}
