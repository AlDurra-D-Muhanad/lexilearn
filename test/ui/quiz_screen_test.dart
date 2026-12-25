import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/pack_dao.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/quiz_question.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/ui/home/home_screen.dart';
import 'package:lexilearn/ui/quiz/quiz_controller.dart';
import 'package:lexilearn/ui/quiz/quiz_result_screen.dart';
import 'package:lexilearn/ui/quiz/quiz_screen.dart';
import 'package:lexilearn/ui/quiz/quiz_setup_screen.dart';
import 'package:lexilearn/ui/settings/app_settings_controller.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:lexilearn/ui/theme/app_verdict_colors.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:sqflite/sqflite.dart' show Database;

import '../helpers/test_env.dart';

/// Four words, so every question has exactly four options.
const VocabPack _pack = VocabPack(
  schemaVersion: 1,
  packId: 'p',
  title: 'P',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'a', term: 'alpha', translations: <String>['ألف']),
    VocabEntry(id: 'b', term: 'beta', translations: <String>['بيتا']),
    VocabEntry(id: 'c', term: 'gamma', translations: <String>['جاما']),
    VocabEntry(id: 'd', term: 'delta', translations: <String>['دلتا']),
  ],
);

/// A second installed pack, so the picker has something to switch *to*.
///
/// Three words, so the two labels the picker draws differ in their entry count as
/// well as their title — a test that only looked for the title could pass while
/// the field was still showing the other pack's row.
const VocabPack _secondPack = VocabPack(
  schemaVersion: 1,
  packId: 'q',
  title: 'Second',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'x', term: 'xray', translations: <String>['إكس']),
    VocabEntry(id: 'y', term: 'yoga', translations: <String>['يوغا']),
    VocabEntry(id: 'z', term: 'zinc', translations: <String>['زنك']),
  ],
);

/// The picker labels, spelled out rather than interpolated into the assertions.
const String _packTitle = 'P';
const int _packEntries = 4;
const String _secondTitle = 'Second';const int _secondEntries = 3;

/// The chrome these tests assert on.
///
/// Copied here rather than imported, because the screens keep their strings
/// private and a test that reached into a screen's private constants could not
/// fail for the reason it exists. Arabic, because the artwork's chrome is Arabic
/// and the app is RTL end to end.
const String _next = 'التالي';
const String _finish = 'إنهاء';
const String _correctBanner = 'إجابة صحيحة';
const String _wrongBanner = 'إجابة خاطئة';
const String _advanceToSetup = 'العودة إلى الإعدادات';
const String _startQuiz = 'ابدأ الاختبار';
const String _lengthError = 'أدخل رقمًا صحيحًا، مثل 10';
const String _lengthCap = 'الحد الأقصى 200 سؤال في الجلسة';
const String _loadFailed = 'تعذّر تحميل الأسئلة.';
const String _retry = 'إعادة المحاولة';
const String _back = 'رجوع';
const String _packsLoadFailed = 'تعذّر قراءة قائمة الحزم.';

/// The results screen's subtitle, as `quiz_result_screen.dart` spells it.
const String _resultSubtitle = 'أحسنت! لقد أتممت جلسة التعلم بنجاح';

/// The pack chooser's cap line, for the four-word fixture pack.
///
/// **Built from the pack's own size**, because the cap *is* the pack's size:
/// the fixture pack holds four words, so four questions is the most it can
/// carry.
String _packCap(int questions) => 'الحد الأقصى $questions سؤال في هذه الحزمة';

/// The line that says the request was cut down to the pack's size.
String _cappedToPack(int questions) =>
    'تم تقليص عدد الأسئلة إلى $questions، وهو عدد كلمات الحزمة';

void main() {
  late TestHarness harness;
  late QuizController controller;

  /// A controller over a pack that is not installed, so its first read answers
  /// with nothing and the session is over before it starts.
  late QuizController empty;

  /// A second install, used only by the picker test, which needs a pack to switch
  /// *to*. Opened once in `setUpAll` rather than per test: opening a database is
  /// a real async round trip, and a `testWidgets` body runs in a fake-async zone
  /// where that never completes — a test that opened its own hung until the
  /// ten-minute timeout. It is deliberately **not** the per-test harness: two
  /// installed packs make `HomeShell` resolve whichever `listPacks` orders first,
  /// and the setup-flow tests assert on sessions recorded under `p`.
  late TestHarness twoPacks;

  setUpAll(() async {
    twoPacks = await TestHarness.create(packs: <VocabPack>[_pack, _secondPack]);
  });

  tearDownAll(() => twoPacks.dispose());

  setUp(() async {
    harness = await TestHarness.create(packs: <VocabPack>[_pack]);
    controller = QuizController(
      repository: harness.repository,
      packKey: 'p',
      questionCount: 2,
      random: Random(4),
    );
    empty = QuizController(
      repository: harness.repository,
      packKey: 'no-such-pack',
      questionCount: 3,
      random: Random(1),
    );
    // Both controllers are **started here**, not in the test bodies. A
    // `testWidgets` body runs inside a fake-async zone in which a real `Future`
    // never completes on its own, so `start()`'s pack read would never answer
    // and every test would sit there until the ten-minute timeout — which is
    // what happened before this moved. `setUp` runs outside that zone, and
    // `pumpShell` documents the same trap from the shell's side.
    await controller.start();
    await empty.start();
  });

  tearDown(() => harness.dispose());

  Future<void> pumpQuiz(
      WidgetTester tester, {
      Brightness brightness = Brightness.light,
    }) async {
      await tester.pumpWidget(
        _QuizApp(controller: controller, brightness: brightness),
      );
      await settleDatabase(tester);
    }

  Finder optionText(QuizQuestion question, int index) =>
      find.text(question.options[index].text);

  /// **The text the pack picker is showing, and only that.**
  ///
  /// **Scoped to the picker**, because the screen names the pack in two
  /// places: the pill above the picker and the picker's own field. The user
  /// asked for the number beside the pack's name to go — «ازل الرقم من جانب
  /// اسم الحزمة» — so the name now stands alone in the picker, and this is
  /// the finder that says so.
  ///
  /// **The picker's own subtree, so it is the *closed* field that is being
  /// looked at.** An open dropdown draws its items in an overlay, outside the
  /// field, so this finder answers about what the field is showing rather
  /// than about what is on the screen.
  Finder inPicker(String text) => find.descendant(
        of: find.byType(DropdownButtonFormField<String>),
        matching: find.text(text),
      );

  /// The decoration the option row at [index] is actually painting.
  ///
  /// Read from the rendered `AnimatedContainer` rather than from a constant in
  /// `quiz_screen.dart`, so an assertion about it measures what the user's phone
  /// draws and goes red when the source changes — which is the entire difference
  /// between this helper and `expect(AppColors.successLight, AppColors.successLight)`.
  BoxDecoration optionDecoration(
    WidgetTester tester,
    QuizQuestion question,
    int index,
  ) {
    final button = find.ancestor(
      of: optionText(question, index),
      matching: find.byType(AnimatedContainer),
    );
    expect(button, findsOneWidget, reason: 'option $index is not a button');
    return tester.widget<AnimatedContainer>(button).decoration! as BoxDecoration;
  }

  /// The fill of the option row at [index].
  Color optionFill(WidgetTester tester, QuizQuestion question, int index) =>
      optionDecoration(tester, question, index).color!;

  /// The 2px verdict border of the option row at [index].
  ///
  /// `top` rather than a `Border` comparison: `Border.all` builds the same colour
  /// on all four sides, so reading one side cannot pass while a side is wrong —
  /// and it is the side that is visible next to the field.
  Color optionBorderColor(WidgetTester tester, QuizQuestion question, int index) =>
      (optionDecoration(tester, question, index).border! as Border).top.color;

  /// The fill the feedback banner above the options is actually painting.
  ///
  /// Read from the rendered widget, like [optionDecoration], for the same
  /// reason: a test that asserted a constant would still pass with the banner on
  /// screen saying the opposite.
  ///
  /// Scoped by the banner's own text, which is the one thing that separates it
  /// from an option row — the option rows are `AnimatedContainer`s too. Both
  /// spellings are searched, because the banner says `إجابة صحيحة` for a right
  /// answer and `إجابة خاطئة — …` for a wrong one, and either one is enough to
  /// find it.
  Color bannerFill(WidgetTester tester) {
    final banner = find.ancestor(
      of: find.textContaining(_correctBanner).evaluate().isNotEmpty
          ? find.textContaining(_correctBanner)
          : find.textContaining(_wrongBanner),
      matching: find.byType(AnimatedContainer),
    );
    expect(banner, findsOneWidget, reason: 'exactly one feedback banner');
    return (tester.widget<AnimatedContainer>(banner).decoration! as BoxDecoration)
        .color!;
  }

  /// The controller behind the screen under test.
  ///
  /// Read from the tree rather than captured, because the setup screen builds
  /// and owns its own: a test that answered through the outer controller would
  /// be grading a screen nobody is looking at.
  QuizController controllerOf(WidgetTester tester) => Provider.of<QuizController>(
        tester.element(find.byType(QuizScreen)),
        listen: false,
      );

  testWidgets('shows the asked term and four options', (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    expect(find.text(question.answer.term), findsOneWidget);
    expect(question.options, hasLength(4));
    for (var i = 0; i < question.options.length; i++) {
      expect(optionText(question, i), findsOneWidget);
    }
  });

  testWidgets('the options are four full-width stacked rows, not lettered chips',
      (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    // The artwork draws a full-width option button per answer. A row of lettered
    // chips would put all four at the same height, and would put a letter on the
    // screen; both are pinned here because the lettering is exactly the reading
    // this task had to rule out.
    final centres = <double>[
      for (var i = 0; i < question.options.length; i++)
        tester.getCenter(optionText(question, i)).dy,
    ];
    expect(centres, orderedEquals(<double>[...centres]..sort()));
    expect(centres.toSet(), hasLength(4));
    for (final letter in <String>['A', 'B', 'C', 'D']) {
      expect(find.text(letter), findsNothing, reason: 'a "$letter" chip is back');
    }

    // …and *full-width* is the other half of the claim, so it is measured rather
    // than assumed. The screen's own `EdgeInsets.symmetric(horizontal: AppSpacing.m)`
    // is the only inset between a row and the edge, so every option is exactly as
    // wide as the question card above it — and that card is nearly the whole
    // screen, which is what stops the equality passing for a narrow column.
    //
    // Measuring the `InkWell` rather than the text matters: the text is as wide
    // as the word, which a chip layout would satisfy too.
    final screenWidth = tester.getSize(find.byType(MaterialApp)).width;
    final expectedWidth = screenWidth - 2 * AppSpacing.m;
    for (var i = 0; i < question.options.length; i++) {
      // The *button*, not the `InkWell` inside it: measured, the InkWell comes
      // out 2px narrower than the box it is in, and the box is what the artwork
      // draws and what the user aims at. Measured on the button box, each option
      // is the screen less the screen's own `AppSpacing.m` inset on both sides.
      final button = find.ancestor(
        of: optionText(question, i),
        matching: find.byType(AnimatedContainer),
      );
      expect(button, findsOneWidget, reason: 'option $i is not a button');
      expect(tester.getSize(button).width, closeTo(expectedWidth, 0.5),
          reason: 'option $i is not full-width');
      // …and the floor, so the equality above cannot be satisfied by a column
      // that is narrow on both screens.
      expect(tester.getSize(button).width, greaterThan(screenWidth * 0.9),
          reason: 'option $i is not full-width');
    }
  });

  testWidgets('the option rows and the progress track keep their measured heights',
      (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    // **Measured, not derived — and this test exists because nothing measured
    // them.** Naming these two numbers through `AppSpacing` arithmetic once
    // changed both of them: `AppSpacing.s - AppSpacing.xs` is 4, not 6, and
    // `AppSpacing.m - AppSpacing.xs` is 12, not 14. Every test in the suite
    // stayed green through both changes, because no test asserted a height and a
    // tap target 4px shorter than the artwork draws looks exactly as plausible
    // as one that is right. Pinning the measurements is what makes the next one
    // a failure instead of a surprise.
    //
    // 54 is the row's 24px of text, plus `2 × 14` of vertical padding, plus
    // `2 × 1` for the `Border.all` on its top and bottom edge: 24 + 28 + 2.
    // The border is the part this used to leave out — the comment said
    // "the text plus 2 × 14", which is 52, not 54. 6 is
    // `LinearProgressIndicator.minHeight`.
    final track = find.byType(LinearProgressIndicator);
    expect(track, findsOneWidget);
    expect(tester.getSize(track).height, 6.0);

    final button = find.ancestor(
      of: optionText(question, 0),
      matching: find.byType(AnimatedContainer),
    );
    expect(button, findsOneWidget);
    expect(tester.getSize(button).height, 54.0);

    // Both measured at the same place in the same tree, so neither number can
    // move without this going red.
  });

  testWidgets('the advance button is disabled until an option is tapped', (tester) async {
    await pumpQuiz(tester);

    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, _next));
    expect(button.onPressed, isNull);
  });

  testWidgets('a correct answer is confirmed and advances', (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    await _tap(tester, optionText(question, question.correctIndex));

    expect(find.text(_correctBanner), findsOneWidget);
    expect(find.textContaining(_wrongBanner), findsNothing);
    expect(controller.correctCount, 1);
    expect(controller.answeredCount, 1);

    await _tap(tester, find.widgetWithText(FilledButton, _next));
    expect(controller.answeredCount, 1);
    expect(controller.isFinished, isFalse);
    expect(controller.question, isNotNull);
  });

  testWidgets('the banner above the answer announces the same verdict',
      (tester) async {
    // **Item 6.** The banner used to paint `scheme.primaryContainer` for a right
    // answer — the brand purple, `#E9DDFF` light and `#4C3E76` dark, 101,226 px
    // of it in the dark reference image — directly *above* the green
    // correct-option field round 1 introduced. A screen that said "right answer,
    // here it is" in purple, above the answer in green, was saying two different
    // things at once, and the one carrying the verdict was the wrong one.
    //
    // **Asserted as a relationship, not as a hex.** Both branches are checked,
    // because the defect only exists on the correct branch and a one-sided test
    // would pass with the wrong branch broken instead.
    await pumpQuiz(tester);
    final question = controller.question!;

    await _tap(tester, optionText(question, question.correctIndex));

    expect(bannerFill(tester), optionFill(tester, question, question.correctIndex),
        reason: 'the banner and the field it points at are one verdict, in '
            'correctFill');
    expect(bannerFill(tester),
        isNot(Theme.of(tester.element(find.byType(QuizScreen))).colorScheme.primaryContainer),
        reason: 'primaryContainer is the brand purple, and it is not a verdict');
  });

  testWidgets('the wrong-answer banner and the wrong field agree', (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;
    final wrong = _firstWrongIndex(question);

    await _tap(tester, optionText(question, wrong));

    expect(bannerFill(tester), optionFill(tester, question, wrong),
        reason: 'the wrong half must stay the scheme\'s own error container, so '
            'the banner and the picked row still agree');
  });

  testWidgets('the banner is green in dark mode too, not purple',
      (tester) async {
    // The dark half is its own test because the light one cannot see it: in
    // light mode `primaryContainer` is a pale lavender that reads as "not this"
    // at a glance, while `#4C3E76` sat directly above a dark green field and
    // was the state the user photographed.
    await pumpQuiz(tester, brightness: Brightness.dark);
    final question = controller.question!;

    await _tap(tester, optionText(question, question.correctIndex));

    final scheme = Theme.of(tester.element(find.byType(QuizScreen))).colorScheme;
    expect(bannerFill(tester), isNot(scheme.primaryContainer));
    expect(bannerFill(tester),
        optionFill(tester, question, question.correctIndex));
  });

  testWidgets('the correct option is marked in the brand success colour',
      (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    expect(find.byIcon(Icons.check_circle), findsNothing);
    await _tap(tester, optionText(question, question.correctIndex));

    // `AppVerdictColors.correctInk`, and in light mode that is `#1C5128` — the
    // on-colour of the green fill, **not** `AppColors.successLight`. Asserting the
    // border token here is what this test used to do, and it is why the check mark
    // read as a dim green glyph on a purple field: the tick has to be legible
    // against what is under it, not against the card.
    //
    // The dark half of that is its own test below, because a light-mode-only
    // assertion here is exactly what let the defect through.
    final check = tester.widget<Icon>(find.byIcon(Icons.check_circle));
    expect(check.color, AppTheme.light().extension<AppVerdictColors>()!.correctInk);
    expect(check.color, isNot(AppColors.successLight));
    expect(contrastRatio(check.color!, optionFill(tester, question, question.correctIndex)),
        greaterThanOrEqualTo(4.5));
    expect(find.byIcon(Icons.cancel), findsNothing);

    // The border is still the brand's success token for the mode.
    expect(optionBorderColor(tester, question, question.correctIndex),
        AppColors.successLight);
  });

  testWidgets('the correct answer is a green field, not a purple one',
      (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    await _tap(tester, optionText(question, question.correctIndex));

    // The user's own words: «الاختيار الصحيح يكون فقط اطاره بالاخضر و الحقل
    // بنفسجي». A green *border* around a purple *field* reads as purple, because
    // the field is the larger area — measured over their screenshot as `#E8DDFF`
    // light / `#4C3F77` dark, which is `colorScheme.primaryContainer` (the theme
    // measures `#E9DDFF` / `#4C3E76`; the screenshot reads one channel higher,
    // which is what a resampled image does).
    final fill = optionFill(tester, question, question.correctIndex);
    expect(fill, isNot(AppTheme.light().colorScheme.primaryContainer));

    // Green, defined as green and not as "some colour that is not purple".
    final hsl = HSLColor.fromColor(fill);
    expect(hsl.hue, inInclusiveRange(80, 170));
    expect(fill.g, greaterThan(fill.r));
    expect(fill.g, greaterThan(fill.b));

    // …and in dark mode too, which is the phone the defect shipped on. The same
    // controller, re-mounted under the dark theme: the answer is already committed
    // and a re-read is what the app does on a theme change anyway.
    await tester.pumpWidget(
      _QuizApp(controller: controller, brightness: Brightness.dark),
    );
    await settleDatabase(tester);
    final darkFill = optionFill(tester, question, question.correctIndex);
    expect(darkFill, isNot(AppTheme.dark().colorScheme.primaryContainer));
    expect(HSLColor.fromColor(darkFill).hue, inInclusiveRange(80, 170));
    expect(darkFill.g, greaterThan(darkFill.r));
    expect(darkFill, isNot(fill), reason: 'both modes drew the same green');
  });

  testWidgets('the wrong answer is filled, so the correct one is too',
      (tester) async {
    // The shape the user approved: «ممتاز و هو المطلوب» — the wrong option is
    // *filled*, not outlined. The right answer now gets the same treatment, which
    // is why the correct fill is checked for being green above rather than for
    // being some specific pastel: the relationship being restored is
    // "both verdicts are filled", and the colour is checked separately.
    await pumpQuiz(tester);
    final question = controller.question!;
    final wrong = _firstWrongIndex(question);

    await _tap(tester, optionText(question, wrong));

    expect(optionFill(tester, question, wrong),
        AppTheme.light().colorScheme.errorContainer);
    // …and the right one is filled with a different colour, not left neutral.
    expect(optionFill(tester, question, question.correctIndex),
        isNot(AppTheme.light().colorScheme.errorContainer));
    expect(optionFill(tester, question, question.correctIndex),
        isNot(AppTheme.light().colorScheme.surface));
  });

  testWidgets('a wrong answer reveals the correct translation', (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    await _tap(tester, optionText(question, _firstWrongIndex(question)));

    expect(find.text(_correctBanner), findsNothing);
    expect(find.textContaining(_wrongBanner), findsOneWidget);
    expect(find.textContaining(question.answer.displayText), findsWidgets);
    // The right option is marked too: the user has to see what they were being
    // offered, not only what they picked.
    //
    // The cross is the wrong verdict's **ink** — `onErrorContainer`, the same
    // relationship the tick has to the green — and the border is the error token
    // for the mode. This test used to assert `AppColors.errorLight` here and again
    // in the dark-theme test below, which is how two light-mode constants came to
    // be pinned as correct in a dark-mode screen.
    expect(
      tester.widget<Icon>(find.byIcon(Icons.cancel)).color,
      AppTheme.light().extension<AppVerdictColors>()!.wrongInk,
    );
    expect(optionBorderColor(tester, question, _firstWrongIndex(question)),
        AppColors.errorLight);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(controller.correctCount, 0);
  });

  testWidgets('a second tap cannot change the recorded answer', (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;

    // Tapped through the widget tree, so this pins `_OptionTile`'s guard: it
    // nulls its `onTap` once answered, and that is the layer a finger reaches.
    await _tap(tester, optionText(question, question.correctIndex));
    await _tap(tester, optionText(question, 0));

    expect(controller.answeredCount, 1);
    expect(controller.correctCount, 1);

    // `readOutsideFakeAsync` rather than awaited directly: this is a real SQLite
    // round trip, and a `testWidgets` body runs in a fake-async zone where a real
    // `Future` never completes on its own — awaited bare, the test would sit
    // until the ten-minute timeout instead of failing.
    final stats = await readOutsideFakeAsync(
      tester,
      () => harness.repository.stats('p'),
    );
    expect(stats.totalAttempts, 1);
  });

  testWidgets('answering twice through the controller is one answer and one row',
      (tester) async {
    await pumpQuiz(tester);
    final question = controller.question!;
    final wrong = _firstWrongIndex(question);
    final pushed = controllerOf(tester);

    // **The controller's own guard, not the tile's.** Driven through the object
    // the screen is watching, so `_OptionTile`'s nulled `onTap` is bypassed:
    // delete `if (_selectedIndex != null) return` from `QuizController.answer`
    // and the test above still passes, while this one goes red. The Python
    // original re-read its file on every keystroke, so one question scored twice
    // — once from the widget, once from here.
    //
    // `commitAndSettle` rather than a bare `await`: `answer` reaches the
    // database, and awaiting it in a fake-async zone never completes. Firing and
    // pumping is also what the app does — `_OptionTile`'s `onTap` discards the
    // future.
    await commitAndSettle(tester, () => pushed.answer(question.correctIndex));
    await commitAndSettle(tester, () => pushed.answer(wrong));

    expect(pushed.answeredCount, 1);
    expect(pushed.correctCount, 1);
    // The first answer is still the one held: the second call did not move it.
    expect(pushed.isSelectedOption(question.correctIndex), isTrue);
    expect(pushed.isSelectedOption(wrong), isFalse);

    final stats = await readOutsideFakeAsync(
      tester,
      () => harness.repository.stats('p'),
    );
    expect(stats.totalAttempts, 1);
    expect(stats.totalCorrect, 1);
  });

  testWidgets('the final advance shows the result screen', (tester) async {
    await pumpQuiz(tester);

    for (var i = 0; i < 2; i++) {
      final question = controller.question!;
      await _tap(tester, optionText(question, question.correctIndex));
      await _tap(tester, find.widgetWithText(FilledButton, i == 1 ? _finish : _next));
    }

    expect(controller.isFinished, isTrue);
    expect(find.byType(QuizResultScreen), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.textContaining('100%'), findsOneWidget);
  });

  testWidgets('the result screen counts right answers over answered ones', (tester) async {
    await pumpQuiz(tester);

    var question = controller.question!;
    await _tap(tester, optionText(question, question.correctIndex));
    await _tap(tester, find.widgetWithText(FilledButton, _next));

    question = controller.question!;
    await _tap(tester, optionText(question, _firstWrongIndex(question)));
    await _tap(tester, find.widgetWithText(FilledButton, _finish));

    // Half the answers were right. The session was 100% *complete*, which is the
    // number the plan's result screen printed as a percentage correct.
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.textContaining('50%'), findsOneWidget);
    expect(find.textContaining('100%'), findsNothing);
  });

  testWidgets('the setup screen caps the session at the pack\'s size, and says '
      'so', (tester) async {
    // **The user's own words: «لا تسمح بعمل اختبار بأكثر من الكلمات الموجودة
    // بحزمة المفضلة» — do not allow a quiz with more questions than the words
    // in the favourites pack.** With one saved word and a hundred questions
    // asked for, the same word was asked a hundred times.
    //
    // **The fixture pack holds four words**, so four is the most a session over
    // it can be — and the cap is on the screen *before* the user asks for
    // anything, because a cap that is applied without being shown is a cap
    // the user cannot see.
    await _openSetup(tester, harness.repository);

    expect(find.text(_packCap(_packEntries)), findsOneWidget,
        reason: 'the cap is the pack\'s own size, and it is on the screen');

    // **And a request over the cap says what will happen to it**, while the
    // user is still typing, rather than being cut behind their back.
    await tester.enterText(find.byType(TextField), '100');
    await tester.pump();
    expect(find.text(_cappedToPack(_packEntries)), findsOneWidget,
        reason: 'the screen says the number will be cut down, and to what');

    // **And the session that runs is the capped one.**
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));
    final pushed = controllerOf(tester);
    expect(pushed.questionCount, _packEntries,
        reason: 'a hundred questions over a four-word pack is four questions');
  });

  testWidgets('the result screen is the reference: the disc, the gold score, '
      'the accuracy card, the star and the gold pill', (tester) async {
    // **The user's own instruction: «عدل شاشة النتائج الى مثل new result
    // window.png» — adjust the results screen to be like the reference
    // image.** What this asserts is the reference's *structure*, measured
    // rather than described.
    await _openSetup(tester, harness.repository);
    await tester.enterText(find.byType(TextField), '2');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    final pushed = controllerOf(tester);
    var question = pushed.question!;
    await _tap(tester, optionText(question, question.correctIndex));
    await _tap(tester, find.widgetWithText(FilledButton, _next));
    question = pushed.question!;
    await _tap(tester, optionText(question, _firstWrongIndex(question)));
    await _tap(tester, find.widgetWithText(FilledButton, _finish));
    expect(find.byType(QuizResultScreen), findsOneWidget);

    // 1. **The subtitle**, which the reference puts under the title.
    expect(find.text(_resultSubtitle), findsOneWidget);

    // 2. **The book disc, on the card's top edge.**
    //
    // The disc is a circle with a gold ring, and its **centre** is on the
    // card's top edge — that is what notches the card's border, and it is
    // what the reference draws: the ring runs from y 344 to y 501 and the
    // card's top edge is at y 425.
    final disc = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration! as BoxDecoration).shape == BoxShape.circle &&
          (widget.decoration! as BoxDecoration).border != null &&
          ((widget.decoration! as BoxDecoration).border!
              as Border)
              .top
              .color ==
              AppColors.gold,
    );
    expect(disc, findsOneWidget, reason: 'the gold-ringed disc is on screen');
    expect(tester.getSize(disc), const Size(68, 68),
        reason: 'the disc is 68 logical px across, as the reference measures it');
    // **The card's own border is drawn as an `AppSurface`, and the outer one
    // is the big card.**
    final card = find.byType(AppSurface).first;
    expect(
      tester.getCenter(disc).dy,
      closeTo(tester.getTopLeft(card).dy, 0.5),
      reason: 'the disc is centred on the card\'s top edge, so it notches the '
          'card\'s border',
    );
    // **And the book is in it** — the app's own book glyph, which is the one
    // the reference draws.
    expect(
      find.descendant(of: disc, matching: find.byIcon(Icons.menu_book_rounded)),
      findsOneWidget,
    );

    // 3. **The score: the correct count in gold, the total in white.**
    final score = tester.widget<Text>(find.text('1 / 2'));
    final spans = (score.textSpan! as TextSpan).children!;
    expect(spans.first.style!.color, AppColors.gold,
        reason: 'the correct count is the brand gold');
    expect(spans.first.style!.fontWeight, FontWeight.w700,
        reason: 'the reference draws the gold count bold');
    expect(spans.last.style?.color, isNot(AppColors.gold),
        reason: 'the total is not gold: the reference draws it in the ink');

    // 4. **The accuracy card: the target icon and the gold percentage.**
    expect(find.byIcon(Icons.gps_fixed), findsOneWidget,
        reason: 'the reference draws a target beside «نسبة الدقة»');
    final percent = tester.widget<Text>(find.text('50%'));
    expect(percent.style!.color, AppColors.gold,
        reason: 'the percentage is the brand gold');

    // 5. **The gold star** beside «استمر في الممارسة».
    final star = tester.widget<Icon>(find.byIcon(Icons.star));
    expect(star.color, AppColors.gold);

    // 6. **The gold pill**, with the arrow and the app's darkest ink on it.
    final pill = find.widgetWithText(FilledButton, _advanceToSetup);
    expect(pill, findsOneWidget);
    // **The colour the button is actually painting**, and not the style it
    // declares: the fill comes from the theme's primary, which is the brand
    // gold, and a test that read the style would read a null.
    final material = tester.widget<Material>(
      find.descendant(of: pill, matching: find.byType(Material)).first,
    );
    expect(material.color, AppColors.gold,
        reason: 'the pill is a solid gold fill');
    expect(
      tester.widget<Text>(find.text(_advanceToSetup)).style!.color,
      AppColors.onGold,
      reason: 'the ink on a gold fill is the app\'s darkest navy',
    );
    expect(
      find.descendant(of: pill, matching: find.byIcon(Icons.arrow_back)),
      findsOneWidget,
    );
  });

  testWidgets('the quiz screen draws no bare Card', (tester) async {
    await pumpQuiz(tester);

    // A `Card` under this rasteriser strokes out as an opaque black keyline —
    // 29,111 pixels of it the last time it was measured. Every surface here is
    // an `AppSurface` or the brand decoration composed locally.
    expect(find.byType(Card), findsNothing);
    expect(find.byType(AppSurface), findsWidgets);
  });

  testWidgets('the progress fill is the mode ink and clears the track contrast',
      (tester) async {
    // **The fill follows `accentInk`, and the track is visible.** The gold fill
    // on the light track was 1.95 : 1, below the 3 : 1 non-text minimum, and the
    // track used to be the card's own surface. Both modes are asserted, and the
    // contrast is computed from the rendered values rather than restated.
    LinearProgressIndicator bar(WidgetTester tester) =>
        tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );

    for (final brightness in <Brightness>[Brightness.light, Brightness.dark]) {
      final isDark = brightness == Brightness.dark;
      await tester.pumpWidget(
        _QuizApp(controller: controller, brightness: brightness),
      );
      await settleDatabase(tester);

      final fill = bar(tester);
      final track = isDark ? AppColors.borderDark : AppColors.borderLight;
      expect(fill.backgroundColor, track, reason: '$brightness track');
      expect(fill.valueColor?.value, AppColors.accentInk(isDark),
          reason: '$brightness fill');
      expect(fill.color, isNull,
          reason: 'a single fill colour would ignore `valueColor`');
      expect(contrastRatio(fill.valueColor!.value!, track),
          greaterThanOrEqualTo(3.0),
          reason: '$brightness fill against its track');
    }
  });

  testWidgets('the quiz screen survives a dark theme', (tester) async {
    await tester.pumpWidget(_QuizApp(controller: controller, brightness: Brightness.dark));
    await settleDatabase(tester);
    final question = controller.question!;

    await _tap(tester, optionText(question, _firstWrongIndex(question)));

    expect(tester.takeException(), isNull);
    expect(find.textContaining(_wrongBanner), findsOneWidget);
    // Both verdicts still read, in this brightness's own tokens. These four lines
    // are the defect's own record: they asserted `AppColors.successLight` and
    // `AppColors.errorLight` **in a dark theme**, and passed, for as long as the
    // screen drew the light-mode hexes on the user's phone.
    final verdict = AppTheme.dark().extension<AppVerdictColors>()!;
    expect(tester.widget<Icon>(find.byIcon(Icons.check_circle)).color,
        verdict.correctInk);
    expect(tester.widget<Icon>(find.byIcon(Icons.cancel)).color, verdict.wrongInk);
  });

  testWidgets('dark mode draws the dark verdict borders, not the light ones',
      (tester) async {
    // The one assertion that fails if `AppColors.successLight` / `errorLight` are
    // ever typed into this screen again. Read from the *rendered* `Border`, not
    // from a constant in the source, so it measures what the user sees rather
    // than what the file says.
    await tester.pumpWidget(
      _QuizApp(controller: controller, brightness: Brightness.dark),
    );
    await settleDatabase(tester);
    final question = controller.question!;

    // Before an answer, no verdict is on screen: every row is the plain dark
    // hairline. Asserted so the verdict assertions below cannot be satisfied by a
    // row that was already green before the user tapped anything.
    expect(optionBorderColor(tester, question, question.correctIndex),
        AppColors.borderDark);

    await _tap(tester, optionText(question, question.correctIndex));

    expect(optionBorderColor(tester, question, question.correctIndex),
        AppColors.successDark);
    expect(optionBorderColor(tester, question, question.correctIndex),
        isNot(AppColors.successLight));

    // A second tap cannot change the answer (`QuizController.answer` guards it),
    // so the wrong verdict needs the next question rather than this one.
    await _tap(tester, find.widgetWithText(FilledButton, _next));
    final second = controller.question!;
    final wrong = _firstWrongIndex(second);
    await _tap(tester, optionText(second, wrong));

    expect(optionBorderColor(tester, second, wrong), AppColors.errorDark);
    expect(optionBorderColor(tester, second, wrong), isNot(AppColors.errorLight));

    // The icons too — they were `const`, which is why they *could* not read the
    // theme even in principle.
    expect(tester.widget<Icon>(find.byIcon(Icons.check_circle)).color,
        isNot(AppColors.successLight));
    expect(tester.widget<Icon>(find.byIcon(Icons.cancel)).color,
        isNot(AppColors.errorLight));
  });

  testWidgets('a tick sits beside the right answer whenever one is revealed',
      (tester) async {
    // The user reported no ✅ beside the correct option («لايوجد علامة صح (✅)
    // بجانبه»), so this asserts the whole relationship rather than the icon's
    // existence: it appears only once an answer is committed, and it appears even
    // when the committed answer was a *different* option — that second half is the
    // case the report is about, and the one a naive "after a correct answer" test
    // never reaches.
    await pumpQuiz(tester);
    final question = controller.question!;

    expect(find.byIcon(Icons.check_circle), findsNothing);

    // Answered wrongly: the right option is not the picked one, and it is still
    // ticked. Exactly one tick, so it cannot be marking the wrong row as well.
    await _tap(tester, optionText(question, _firstWrongIndex(question)));
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsOneWidget);
    expect(tester.getCenter(find.byIcon(Icons.check_circle)).dy,
        closeTo(tester.getCenter(optionText(question, question.correctIndex)).dy, 1.0),
        reason: 'the tick is on the correct row, not the picked one');

    // And answered correctly: still exactly one, and no cross.
    await _tap(tester, find.widgetWithText(FilledButton, _next));
    final second = controller.question!;
    await _tap(tester, optionText(second, second.correctIndex));
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsNothing);
  });

  testWidgets('an empty pack lands on the result screen rather than throwing',
      (tester) async {
    await tester.pumpWidget(_QuizApp(controller: empty));
    await settleDatabase(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(QuizResultScreen), findsOneWidget);
    expect(find.text('0 / 0'), findsOneWidget);
  });

  testWidgets('the setup screen rejects a zero length and explains why', (tester) async {
    await _openSetup(tester, harness.repository);

    await tester.enterText(find.byType(TextField), '0');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    expect(find.textContaining(_lengthError), findsOneWidget);
    expect(find.byType(QuizScreen), findsNothing);
  });

  testWidgets('the setup screen rejects a length over the cap', (tester) async {
    await _openSetup(tester, harness.repository);

    await tester.enterText(find.byType(TextField), '500');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    expect(find.textContaining(_lengthCap), findsOneWidget);
    expect(find.byType(QuizScreen), findsNothing);
  });

  testWidgets('the setup screen rejects an empty length', (tester) async {
    await _openSetup(tester, harness.repository);

    // The third bad answer the original could be given. `Search.py` re-prompted
    // by recursing — `return loop()` after an `isdigit()` failure — so the third
    // mistake blew the stack. Here there is no recursion to blow: `_start` is a
    // `void` with an early return per failure, so the *same* message the `0`
    // case shows is what an empty field shows, and the tap is simply refused.
    await tester.enterText(find.byType(TextField), '');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    expect(find.textContaining(_lengthError), findsOneWidget);
    expect(find.byType(QuizScreen), findsNothing);
  });

  testWidgets('the setup screen offers one-tap lengths', (tester) async {
    await _openSetup(tester, harness.repository);

    await _tap(tester, find.widgetWithText(ActionChip, '20'));

    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, '20');
    expect(find.textContaining(_lengthError), findsNothing);
  });

  testWidgets('the setup screen starts a quiz of the requested length', (tester) async {
    await _openSetup(tester, harness.repository);

    await tester.enterText(find.byType(TextField), '2');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    expect(find.byType(QuizScreen), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, _next), findsOneWidget);
  });

  testWidgets('the result screen returns to setup', (tester) async {
    await _openSetup(tester, harness.repository);
    await tester.enterText(find.byType(TextField), '1');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    // Driven through the screen's own controller, which the setup screen built.
    final pushed = controllerOf(tester);
    final question = pushed.question!;
    await _tap(tester, optionText(question, question.correctIndex));
    await _tap(tester, find.widgetWithText(FilledButton, _finish));
    expect(find.byType(QuizResultScreen), findsOneWidget);

    await _tap(tester, find.widgetWithText(FilledButton, _advanceToSetup));

    expect(find.byType(QuizSetupScreen), findsOneWidget);
    expect(find.byType(QuizResultScreen), findsNothing);

    // And the session the pushed screen ran is on disk, not in the widget tree.
    // Read outside the fake zone, for the same reason as the read above.
    final stats = await readOutsideFakeAsync(
      tester,
      () => harness.repository.stats('p'),
    );
    expect(stats.recentSessions, hasLength(1));
  });

  testWidgets('the picker reports the pack the user chooses', (tester) async {
    // The one part of this destination with no coverage at all: nothing in the
    // suite opened the dropdown, so `onChanged` and its `value != packKey` guard
    // were unexercised. Both are load-bearing — delete the guard and this test
    // reports `['q', 'q']`. The `ValueKey` beside them is defensive and
    // currently redundant; see the comment below and the one in
    // `quiz_setup_screen.dart`, which do not claim otherwise.
    // Mounted against a host that owns the active key exactly as `HomeShell`
    // does, because a host that only records the call would prove the callback
    // fires and nothing about what the screen does next.
    final two = twoPacks;
    final selected = <String>[];

    await tester.pumpWidget(_SetupApp(
      repository: two.repository,
      selected: selected,
      settings: createAppSettings(two.repository),
    ));
    await settleDatabase(tester);

    // The field opens on the pack it was handed, named.
    //
    // **The name and nothing else.** The picker used to draw the pack's
    // size beside its name — 'P (4)' — and the user asked for that number to
    // go: «ازل الرقم من جانب اسم الحزمة» — remove the number from beside the
    // pack's name. The size is still on the screen, in the line under the
    // length field, where it is the **cap** rather than a stray number on a
    // name.
    expect(inPicker('$_packTitle ($_packEntries)'), findsNothing,
        reason: 'the number beside the pack name is gone');
    expect(inPicker(_packTitle), findsOneWidget);
    // **The pill names the pack by its title, not by its key.** It used to
    // show the key — `p` — and a pack key is an identifier: the shell reads
    // the pack list and hands the *name* down.
    expect(find.text(_packTitle), findsNWidgets(2),
        reason: 'the pill above the picker and the picker itself both name '
            'the pack, and the number that used to tell them apart is gone');
    expect(find.text('p'), findsNothing,
        reason: 'a pack key is an identifier and must not reach the user');

    await _tap(tester, find.byType(DropdownButton<String>));
    // **Every pack's label is the name alone**, not only the one the field
    // happens to be showing: the open list is where the user reads the names.
    expect(find.text('$_secondTitle ($_secondEntries)'), findsNothing,
        reason: 'the number beside the pack name is gone');
    await _tap(tester, find.text(_secondTitle).last);

    // 1. `onChanged` fired, carrying the key the screen was handed…
    expect(selected, <String>['q']);
    // 2. …the host rebuilt, so the field shows the pack that was chosen…
    expect(inPicker(_secondTitle), findsOneWidget);
    // …and so does the pill, which is drawn from the same key the quiz would
    // draw from, so the screen cannot show one pack and quiz another.
    //
    // This assertion was previously annotated with a claim about the
    // `ValueKey` — that without it `initialValue` is read once and the field
    // would still read 'P (4)'. **That claim was false and has been removed.**
    // On Flutter 3.44.6 `_DropdownButtonFormFieldState.didUpdateWidget` calls
    // `setValue(widget.initialValue)` when `initialValue` changes, so deleting
    // the key leaves this whole test green — verified, not assumed. What this
    // test pins is the *end behaviour*; the key is defensive only, and the
    // comment on it in `quiz_setup_screen.dart` says so.
    // **The pill names the pack by its title.** It used to name it by its key
    // — `q` — and a pack key is an identifier; the shell reads the pack list
    // and hands the *name* down.
    expect(find.text(_secondTitle), findsNWidgets(2),
        reason: 'the pill and the picker both name the chosen pack');
    expect(find.text('q'), findsNothing,
        reason: 'a pack key is an identifier and must not reach the user');
    expect(inPicker(_packTitle), findsNothing);

    // 3. Re-choosing the pack that is already active must not report it again:
    //    the guard is what stops a no-op tap from resetting the whole app's
    //    pack behind the user's back.
    await _tap(tester, find.byType(DropdownButton<String>));
    await _tap(tester, find.text(_secondTitle).last);

    expect(selected, <String>['q'],
        reason: 're-picking the active pack reported a pack switch');
  });

  testWidgets(
      'starting after picking a pack uses the picked pack, even when the '
      'host never echoes the new key', (tester) async {
    // A host that only records `onPackSelected` and leaves `packKey` at its
    // old value — the exact situation that made `_start` read a stale key and
    // quiz a different pack from the one the picker and the cap named.
    final two = twoPacks;
    final selected = <String>[];
    await tester.pumpWidget(_SetupApp(
      repository: two.repository,
      selected: selected,
      settings: createAppSettings(two.repository),
      echo: false,
    ));
    await settleDatabase(tester);

    await _tap(tester, find.byType(DropdownButton<String>));
    await _tap(tester, find.text(_secondTitle).last);
    expect(selected, <String>['q']);
    expect(inPicker(_secondTitle), findsOneWidget);
    expect(find.textContaining(_packCap(_secondEntries)), findsOneWidget,
        reason: 'the cap line follows the picked pack, not the stale key');

    await tester.enterText(find.byType(TextField), '2');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    final pushed = controllerOf(tester);
    expect(pushed.packKey, 'q',
        reason: 'the quiz must draw from the pack the picker is showing');
    expect(pushed.questionCount, 2);
    expect(_secondPack.entries.map((entry) => entry.term),
        contains(pushed.question!.answer.term),
        reason: 'the question is drawn from the picked pack\'s words');
  });

  testWidgets('the echoed pick starts a quiz from the chosen pack',
      (tester) async {
    final two = twoPacks;
    final selected = <String>[];
    await tester.pumpWidget(_SetupApp(
      repository: two.repository,
      selected: selected,
      settings: createAppSettings(two.repository),
    ));
    await settleDatabase(tester);

    await _tap(tester, find.byType(DropdownButton<String>));
    await _tap(tester, find.text(_secondTitle).last);
    expect(selected, <String>['q']);
    expect(inPicker(_secondTitle), findsOneWidget);
    expect(find.text(_secondTitle), findsNWidgets(2));

    await tester.enterText(find.byType(TextField), '2');
    await _tap(tester, find.widgetWithText(FilledButton, _startQuiz));

    final pushed = controllerOf(tester);
    expect(pushed.packKey, 'q');
    expect(pushed.questionCount, 2);
    expect(_secondPack.entries.map((entry) => entry.term),
        contains(pushed.question!.answer.term));
  });

  testWidgets('an external active-pack change realigns the picker',
      (tester) async {
    final two = twoPacks;
    final selected = <String>[];
    final hostKey = GlobalKey<_SetupHostState>();
    await tester.pumpWidget(_SetupApp(
      repository: two.repository,
      selected: selected,
      settings: createAppSettings(two.repository),
      hostKey: hostKey,
    ));
    await settleDatabase(tester);

    await _tap(tester, find.byType(DropdownButton<String>));
    await _tap(tester, find.text(_secondTitle).last);
    expect(inPicker(_secondTitle), findsOneWidget);
    expect(selected, <String>['q']);

    // The shell changes the active pack to something other than the local
    // pick: the picker follows the key it is handed.
    hostKey.currentState!.setPackKey('p');
    await tester.pumpAndSettle();
    await settleDatabase(tester);

    expect(inPicker(_packTitle), findsOneWidget);
    expect(inPicker(_secondTitle), findsNothing);
    expect(find.text(_packTitle), findsNWidgets(2));
  });

  testWidgets('the Home tab does not build the quiz screen', (tester) async {
    // The committed golden renders the Home tab alone, and the shell builds one
    // destination at a time. This is what keeps that PNG valid across this task.
    await pumpShell(tester, harness.repository);

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(QuizSetupScreen), findsNothing);
  });

  testWidgets('a failed start shows an error with retry, not a loading line',
      (tester) async {
    final repository = _FlakyReadRepository(harness.database)
      ..entriesFailures = 1;
    final failing = QuizController(
      repository: repository,
      packKey: 'p',
      questionCount: 2,
      random: Random(4),
    );
    addTearDown(failing.dispose);
    await tester.runAsync(failing.start);
    expect(failing.startError, isNotNull);

    await tester.pumpWidget(_QuizApp(controller: failing));
    await settleDatabase(tester);

    expect(find.text(_loadFailed), findsOneWidget);
    expect(find.text('جارٍ التحميل…'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final retry = find.widgetWithText(FilledButton, _retry);
    expect(retry, findsOneWidget);
    expect(find.widgetWithText(TextButton, _back), findsOneWidget);

    await _tap(tester, retry);
    await settleDatabase(tester);

    expect(failing.startError, isNull);
    expect(find.text(_loadFailed), findsNothing);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, _next), findsOneWidget);
  });

  testWidgets('the error screen back action leaves the quiz route',
      (tester) async {
    final repository = _FlakyReadRepository(harness.database)
      ..entriesFailures = 1;
    final failing = QuizController(
      repository: repository,
      packKey: 'p',
      questionCount: 2,
      random: Random(4),
    );
    addTearDown(failing.dispose);
    await tester.runAsync(failing.start);

    await tester.pumpWidget(
      ChangeNotifierProvider<QuizController>.value(
        value: failing,
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const QuizScreen(),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(_loadFailed), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, _back));
    await tester.pumpAndSettle();

    expect(find.byType(QuizScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a failed pack list read shows a readable error and blocks start',
      (tester) async {
    final repository = _FlakyReadRepository(harness.database)
      ..packFailures = 1;
    await tester.pumpWidget(_SetupApp(
      repository: repository,
      selected: <String>[],
      settings: createAppSettings(repository),
    ));
    await settleDatabase(tester);

    expect(find.text(_packsLoadFailed), findsOneWidget);
    expect(find.widgetWithText(TextButton, _retry), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);

    final start = find.widgetWithText(FilledButton, _startQuiz);
    expect(tester.widget<FilledButton>(start).onPressed, isNull,
        reason: 'there is no resolved pack to quiz');
    await tester.tap(start);
    await settleDatabase(tester);
    expect(find.byType(QuizScreen), findsNothing);

    await _tap(tester, find.widgetWithText(TextButton, _retry));
    await settleDatabase(tester);

    expect(find.text(_packsLoadFailed), findsNothing);
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull,
        reason: 'the retry delivered the pack list');

    await tester.enterText(find.byType(TextField), '2');
    await _tap(tester, start);
    final pushed = controllerOf(tester);
    expect(pushed.packKey, 'p');
    expect(pushed.questionCount, 2);
  });
}

/// Mounts `QuizSetupScreen` the way the shell does — the brand theme, the
/// app-wide RTL direction, the repository from `provider` — over a host that owns
/// the active pack key exactly as `HomeShell` does.
///
/// The host is the point. `QuizSetupScreen` cannot change the pack itself; it
/// reports the choice and the shell rebuilds it. A host that only recorded the
/// callback would prove the `onChanged` wiring and nothing about the re-keying,
/// which is half of what had no coverage.
class _SetupApp extends StatelessWidget {
  const _SetupApp({
    required this.repository,
    required this.selected,
    required this.settings,
    this.echo = true,
    this.hostKey,
  });

  final VocabRepository repository;

  /// Every pack key the screen reported, in order.
  final List<String> selected;

  /// The theme/launcher seams `LexiLearnApp` installs above its `MaterialApp`;
  /// this stand-in supplies them — see `appSeamProviders` in
  /// `test/helpers/test_env.dart`.
  final AppSettingsController settings;

  /// Whether the stand-in host rebuilds the screen with the pack key the
  /// screen reported, as `HomeShell` does. False models a host that only
  /// records the callback.
  final bool echo;

  /// Lets a test drive the host's active pack from outside the screen.
  final GlobalKey<_SetupHostState>? hostKey;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: <SingleChildWidget>[
        Provider<VocabRepository>.value(value: repository),
        ...appSeamProviders(settings: settings),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: _SetupHost(key: hostKey, selected: selected, echo: echo),
      ),
    );
  }
}

class _SetupHost extends StatefulWidget {
  const _SetupHost({super.key, required this.selected, this.echo = true});

  final List<String> selected;
  final bool echo;

  @override
  State<_SetupHost> createState() => _SetupHostState();
}

class _SetupHostState extends State<_SetupHost> {
  /// `HomeShell` starts from the first installed pack; the harness installs `p`
  /// first, so this is the same starting state the real app reaches.
  String _packKey = 'p';

  /// The pack's **name**, as the shell hands it down.
  ///
  /// **The name and not the key**, for the same reason the app does it: a
  /// pack key is an identifier and the pill is in front of the user.
  String get _packName => _packKey == 'p' ? _packTitle : _secondTitle;

  /// Hands the screen a new active pack from outside, as the shell does when
  /// the active pack changes for a reason other than this screen's picker.
  void setPackKey(String packKey) => setState(() => _packKey = packKey);

  @override
  Widget build(BuildContext context) {
    return QuizSetupScreen(
      packKey: _packKey,
      packTitle: _packName,
      onPackSelected: (packKey) {
        widget.selected.add(packKey);
        if (widget.echo) setState(() => _packKey = packKey);
      },
    );
  }
}

/// A tap, and then one real turn of the event loop.
///
/// A tap runs the controller's synchronous half inside the test's fake-async
/// zone, so the pixels the user sees are already right by the time
/// `pumpAndSettle` returns — but the repository write that follows it can only
/// complete on the real loop. Without this turn those writes are still in flight
/// when the harness closes its database in `tearDown`.
///
/// This is `pumpAndSettle`, `settleDatabase` and one `tap`, and the middle two
/// are [settleDatabase] rather than a second copy of it. It stays private
/// because it is a tap *first*: `commitAndSettle` covers the other direction,
/// where the write is fired directly instead of reached through a gesture.
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await settleDatabase(tester);
}

/// Opens the quiz destination through the shell.
///
/// `pumpShell` and `settleDatabase` are both shared helpers and neither is
/// copied here. What this adds is only the ordering: `pumpShell` is the shell's
/// two reads, the tap switches destination, and the second [settleDatabase] is
/// the read that destination issues once *it* is on screen, which the shell's
/// own turns cannot cover.
Future<void> _openSetup(WidgetTester tester, VocabRepository repository) async {
  await pumpShell(tester, repository);
  await _tap(tester, find.byIcon(Icons.check_box_outlined));
  await settleDatabase(tester);
  expect(find.byType(QuizSetupScreen), findsOneWidget);
}

/// Mounts the quiz screen the way the app does: the brand theme, the app-wide
/// RTL direction, and the controller read from `provider`.
class _QuizApp extends StatelessWidget {
  const _QuizApp({required this.controller, this.brightness = Brightness.light});

  final QuizController controller;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<QuizController>.value(
      value: controller,
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode:
            brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const QuizScreen(),
      ),
    );
  }
}

/// A repository whose pack-list or entry reads fail a chosen number of times.
class _FlakyReadRepository extends VocabRepository {
  _FlakyReadRepository(Database database) : super(database: database);

  int packFailures = 0;
  int entriesFailures = 0;

  @override
  Future<List<PackSummary>> packs() async {
    if (packFailures > 0) {
      packFailures--;
      throw StateError('pack list read failed');
    }
    return super.packs();
  }

  @override
  Future<List<VocabEntry>> entries(String packKey) async {
    if (entriesFailures > 0) {
      entriesFailures--;
      throw StateError('entries read failed');
    }
    return super.entries(packKey);
  }
}

/// The index of an option that is not the answer.
///
/// By identity, from [QuizQuestion.isCorrect]. Never by comparing text: that is
/// the bug this port exists to remove, and a helper that guessed with it would
/// quietly make these tests agree with the bug.
int _firstWrongIndex(QuizQuestion question) {
  for (var i = 0; i < question.options.length; i++) {
    if (!question.isCorrect(i)) return i;
  }
  throw StateError('the generated question had no wrong option');
}
