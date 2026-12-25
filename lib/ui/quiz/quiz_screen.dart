import 'package:flutter/material.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/quiz_option.dart';
import 'package:lexilearn/domain/quiz_question.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_verdict_colors.dart';
import 'package:provider/provider.dart';

import 'quiz_controller.dart';
import 'quiz_result_screen.dart';

/// The chrome, in Arabic: the app is RTL end to end and the artwork's chrome is
/// Arabic. Only the English term being asked about is a Latin run, and it says
/// so with [AppText.latinDisplay] and an explicit LTR direction.
const String _title = 'الاختبارات';
const String _prompt = 'ما معنى هذه الكلمة؟';
const String _chooseOne = 'اختر الترجمة الصحيحة';
const String _correctBanner = 'إجابة صحيحة';
const String _wrongBanner = 'إجابة خاطئة';
const String _next = 'التالي';
const String _finish = 'إنهاء';
const String _loading = 'جارٍ التحميل…';
const String _loadFailed = 'تعذّر تحميل الأسئلة.';
const String _retry = 'إعادة المحاولة';
const String _back = 'رجوع';

/// The counter row's height: the Latin caption line plus the gap under it, and
/// the thickness of the fill it sits beside.
///
/// 28 = `AppSpacing.l + AppSpacing.xs`, and that arithmetic genuinely evaluates
/// to the 28 this row was drawn at, so the scale is the right home for it.
const double _progressRowHeight = AppSpacing.l + AppSpacing.xs;

/// The thickness of the progress fill.
///
/// **A literal, not arithmetic on the scale.** `AppSpacing` is a scale of *gaps*
/// — 4, 8, 16, 24, 32 — and a 6px stroked track is not on it. The first version
/// of this constant was written `AppSpacing.s - AppSpacing.xs`, which is **4,
/// not 6**: a 2px-shorter track that turned no test red, because nothing here
/// measured a height. Named, spelled out, and pinned by
/// `the option rows and the progress track keep their measured heights`.
const double _progressTrackHeight = 6;

/// The vertical padding inside an option row.
///
/// **A literal, not arithmetic on the scale**, for the same reason and the same
/// lesson as [_progressTrackHeight]: this was written
/// `AppSpacing.m - AppSpacing.xs`, which is **12, not 14**. Four rows, so the
/// mistake was worth 16px of option-column height, and the whole suite stayed
/// green through it. 14 is what puts the row at the 54px this screen draws.
const double _optionVerticalPadding = 14;

/// One question: the word, four translations, and — once an answer is given —
/// whether it was right.
class QuizScreen extends StatelessWidget {
  const QuizScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<QuizController>();
    final question = controller.question;

    // Between being pushed and the pack read answering there is no question yet
    // and the session has not finished either. Showing the result screen here
    // would open every quiz on "session complete". A read that failed is a
    // third case: it must say so and offer a retry rather than leaving the
    // static loading sentence on screen forever.
    if (question == null) {
      if (controller.startError != null) {
        return _StartErrorScreen(controller: controller);
      }
      return controller.isFinished
          ? const QuizResultScreen()
          : const _LoadingScreen();
    }

    final answered = controller.canAdvance;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        title: const Text(_title),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(_progressRowHeight),
          child: _ProgressRow(controller: controller),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const SizedBox(height: AppSpacing.s),
              _QuestionCard(question: question),
              const SizedBox(height: AppSpacing.m),
              if (answered) ...<Widget>[
                _FeedbackBanner(controller: controller),
                const SizedBox(height: AppSpacing.m),
              ],
              // `Expanded` rather than a scroll view: the four options are the
              // whole point of the screen and a user must be able to see all of
              // them at once. The column above is fixed-height for that reason.
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: <Widget>[
                    for (var i = 0; i < question.options.length; i++)
                      _OptionTile(
                        index: i,
                        option: question.options[i],
                        question: question,
                        controller: controller,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.m),
              FilledButton(
                // **No local `elevation: 0` here, and that is now a deliberate
                // statement rather than an omission.** It used to read that
                // `FilledButton` "draws no elevation shadow at all", which is
                // false: `filled_button.dart:588-603` returns **1.0** for
                // `WidgetState.hovered`, so a mouse-over is `canvas.drawShadow`
                // again. It rests at 0.0, which is why nobody noticed and why the
                // sentence survived a whole task.
                //
                // `app_theme.dart` now zeroes `filledButtonTheme` app-wide, so
                // this button is covered at rest *and* on hover. Measured: removing
                // that theme entry leaves this screen's own tests green, because
                // nothing here asserts it — which is why the theme entry is pinned
                // in `test/design/app_theme_test.dart` and resolves `hovered`, and
                // why the per-widget line was **deleted** here instead of added.
                // Adding it would have been the fourth per-widget opt-out, and the
                // failure mode of those is precisely what the theme change exists
                // to end.
                onPressed: answered ? controller.next : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.m),
                  // A pill, like every other full-width action in the app and
                  // every action button in the artwork: the theme's default is a
                  // 20px radius, which is a shape the brand does not use.
                  shape: const StadiumBorder(),
                ),
                child: Text(controller.isLastQuestion ? _finish : _next),
              ),
              const SizedBox(height: AppSpacing.m),
            ],
          ),
        ),
      ),
    );
  }
}

/// The counter and the bar, as the artwork draws them under the flashcards
/// heading: the fraction asked on the left of the row, the fill on the rest.
class _ProgressRow extends StatelessWidget {
  const _ProgressRow({required this.controller});

  final QuizController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.m,
        0,
        AppSpacing.m,
        AppSpacing.s,
      ),
      child: Row(
        children: <Widget>[
          Text(
            // Numerals, so Inter and LTR rather than the ambient family.
            '${controller.questionNumber} / ${controller.questionCount}',
            textDirection: TextDirection.ltr,
            style: AppText.latin.copyWith(fontSize: AppText.caption, color: secondary),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: controller.progress,
                minHeight: _progressTrackHeight,
                backgroundColor: isDark ? AppColors.borderDark : AppColors.borderLight,
                // **The accent ink, per mode: gold in the dark theme and the
                // body ink in the light one.** The old gold fill was only
                // 1.95 : 1 against the light track, which is below the 3 : 1
                // non-text minimum. `accentInk` is the same token the flashcards
                // bar and every other accent use, and it clears the threshold
                // in both modes. Filling, never body text.
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.accentInk(isDark),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The word being asked about, on the brand surface.
///
/// The English term is the largest text on this screen, per
/// `docs/design/style-direction.md` → Typography.
class _QuestionCard extends StatelessWidget {
  const _QuestionCard({required this.question});

  final QuizQuestion question;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppSurface(
      padding: const EdgeInsets.all(AppSpacing.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _prompt,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            question.answer.term,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: AppText.latinDisplay.copyWith(
              fontSize: theme.textTheme.displaySmall?.fontSize,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            _chooseOne,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// The verdict on the answer just given, and — when it was wrong — the
/// translation that was wanted.
///
/// This is the quiz form of the artwork's «أعرف» / «لا أعرف» pairing on the
/// flashcards screen: the same reveal, reached by picking an option instead of
/// swiping.
class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({required this.controller});

  final QuizController controller;

  @override
  Widget build(BuildContext context) {
    final correct = controller.lastSelectedWasCorrect;

    // **The verdict palette, not the scheme's own containers.** This banner
    // used to read `scheme.primaryContainer` for a right answer, which is the
    // brand purple — `#E9DDFF` light and `#4C3E76` dark, 101,226 px of it in the
    // dark reference image — sitting *directly above* the green correct-option
    // field the previous round introduced. A screen that announced "right answer,
    // here it is" in purple above the green answer itself was saying two
    // different things at once, and it was the purple one that carried the
    // verdict.
    //
    // The fix is the role `AppVerdictColors` already exists for, used here for
    // both branches rather than only the correct one: `wrongFill` **is**
    // `scheme.errorContainer` and `wrongInk` **is** `scheme.onErrorContainer` —
    // pinned by `test/design/app_theme_test.dart` — so the wrong half is
    // unchanged to the pixel while the right half stops disagreeing with the
    // field under it. One read, two colours, and the banner is finally the same
    // fact as the row it points at.
    final verdict = AppVerdictColors.of(context);

    return AnimatedContainer(
      // The answer reveal is a movement, so it gets the brand's fast duration —
      // `AppDurations.fast`, reserved for exactly this — rather than the
      // standard one `AppSurface` cross-fades themes with.
      duration: AppDurations.fast,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.m,
        vertical: AppSpacing.s,
      ),
      decoration: BoxDecoration(
        color: correct ? verdict.correctFill : verdict.wrongFill,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Text(
        correct
            ? _correctBanner
            : '$_wrongBanner — الإجابة الصحيحة: ${controller.lastAnswerText}',
        textAlign: TextAlign.center,
        textDirection: TextDirection.rtl,
        style: TextStyle(
          color: correct ? verdict.correctInk : verdict.wrongInk,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// One option: a full-width button, as the artwork draws its answer choices.
///
/// **Not a lettered chip.** The original printed `a:` / `b:` / `c:` / `d:`
/// before each option; the artwork has no lettering here at all, and a column of
/// lettered chips is what a left-to-right mock of an Arabic list looks like. So
/// the options are four full-width rows of Arabic, which is also why the answer
/// is a tap target big enough to hit without reading it.
class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.index,
    required this.option,
    required this.question,
    required this.controller,
  });

  final int index;
  final QuizOption option;
  final QuizQuestion question;
  final QuizController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    // The verdict palette, read from the theme once and used for all three
    // things that carry a verdict: the fill, the 2px border, and the icon's ink.
    // Reading it here rather than per-branch is what makes "the right answer is
    // green in both brightnesses" one fact instead of three.
    final verdict = AppVerdictColors.of(context);

    // "Answered" means the user has committed, so feedback is revealed;
    // "selected" means *this* is the row they chose. They are different things:
    // a wrong pick goes red while the genuinely right option goes green, and
    // `answerCorrectness` alone cannot tell the two apart.
    final answered = controller.canAdvance;
    final selected = controller.isSelectedOption(index);
    final isRight = question.isCorrect(index);

    var fill = isDark ? AppColors.surfaceDark : AppColors.surfaceLight;
    var border = isDark ? AppColors.borderDark : AppColors.borderLight;
    var width = 1.0;
    var ink = scheme.onSurface;
    if (answered && isRight) {
      // The green the user asked for — «الاختيار الصحيح يكون فقط اطاره بالاخضر
      // و الحقل بنفسجي» — resolved from the theme, and matched to the wrong
      // answer's treatment below: fully filled, a 2px border, ink on the fill.
      //
      // **The fill was `scheme.primaryContainer` until this task**, which
      // measures `#E9DDFF` light and `#4C3E76` dark — the brand purple, and
      // what the user photographed (their screenshot reads `#E8DDFF` / `#4C3F77`
      // for it, one channel higher in each, which is what a resampled image
      // does). That is why it read as purple rather than as "correct": the border
      // and the field disagreed, and the field is the larger area — in the
      // reference image below the field is 143,668 px against the border's
      // 12,901. `colorScheme` has no success role at all, so the purple was the
      // only thing on screen when the code was written; `AppVerdictColors`
      // supplies the green that role was missing. It is Material's own container
      // tone for the success seed, not a literal — see that file for the
      // derivation and the measured hexes.
      fill = verdict.correctFill;
      border = verdict.correctBorder;
      width = 2;
      ink = verdict.correctInk;
    } else if (answered && selected) {
      fill = verdict.wrongFill;
      border = verdict.wrongBorder;
      width = 2;
      ink = verdict.wrongInk;
    } else if (answered) {
      // The options that were neither picked nor right recede rather than
      // vanish: they were real options and the user may be reading them.
      ink = scheme.onSurfaceVariant;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.s),
      child: AnimatedContainer(
        duration: AppDurations.fast,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: border, width: width),
          // The same composition `AppSurface` uses, and for the same reason: a
          // bare `Card` would trade this for Material's elevation shadow, which
          // the test rasteriser strokes as an opaque black keyline. It cannot be
          // an `AppSurface` because a supplied `fill` paints the border in the
          // fill colour, and this row's border is the one thing on screen that
          // says whether the answer was right.
          boxShadow: isDark ? AppShadows.none : AppShadows.light,
        ),
        child: Material(
          type: MaterialType.transparency,
          // Clipped to the option's own radius so the pressed wash fills the
          // rounded tile rather than spilling into square corners.
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadii.md),
            onTap: answered ? null : () => controller.answer(index),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.m,
                vertical: _optionVerticalPadding,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      option.text,
                      textDirection: TextDirection.rtl,
                      style: theme.textTheme.titleMedium?.copyWith(color: ink),
                    ),
                  ),
                  // **Not `const`, and that is the fix.** Both of these were
                  // `const Icon(…, color: AppColors.successLight)`, so they
                  // could not read the theme at all: on a dark phone the user
                  // measured **0** pixels of `#F87171` and `#4ADE80` across the
                  // whole answered quiz, and 15,795 / 15,719 pixels of the
                  // *light* `#16A34A` / `#DC2626`. The ink is the on-colour of
                  // the fill it sits on, so the tick is dark-on-green in light
                  // and light-on-green in dark — 7.22:1 and 7.23:1, over AA for
                  // a 24px glyph and over AAA. On the wrong answer the cross
                  // reads the same way against `#FFDAD6` / `#93000A`.
                  //
                  // The tick is what makes the right option unmistakable when
                  // the user's own pick was a different one, which is the case
                  // the user reported («لايوجد علامة صح (✅) بجانبه»).
                  if (answered && isRight)
                    Icon(Icons.check_circle, color: verdict.correctInk),
                  if (answered && selected && !isRight)
                    Icon(Icons.cancel, color: verdict.wrongInk),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The pack read failed, with a way to try again or leave.
///
/// The static loading screen used to be the last thing on screen when the read
/// failed, because [QuizController.start] had no error state to publish. This
/// replaces it with a sentence and two real actions; it uses no indeterminate
/// spinner for the same reason [_LoadingScreen] does not.
class _StartErrorScreen extends StatelessWidget {
  const _StartErrorScreen({required this.controller});

  final QuizController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  _loadFailed,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
                ),
                const SizedBox(height: AppSpacing.m),
                FilledButton(
                  onPressed: controller.start,
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(_retry),
                ),
                const SizedBox(height: AppSpacing.s),
                TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text(_back),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The pack read the controller issued when it was created, still in flight.
///
/// **A static label rather than a `CircularProgressIndicator`.** An indeterminate
/// progress indicator schedules frames forever, so `pumpAndSettle` never settles
/// while one is on screen — and every route onto this screen is a push followed
/// by a `pumpAndSettle`, so a spinner here hangs the very tests that drive the
/// transition this state exists for. What it is waiting on is one indexed SQLite
/// query over an already-installed pack, so a static line names the state for as
/// long as it lasts and the question simply replaces it.
class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Text(
            _loading,
            style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
          ),
        ),
      ),
    );
  }
}
