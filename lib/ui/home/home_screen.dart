import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/domain/translation_direction.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/word_of_the_day.dart';
import 'package:lexilearn/ui/custom_dictionary/custom_dictionary_screen.dart';
import 'package:lexilearn/ui/favorites/favorites_screen.dart';
import 'package:lexilearn/ui/home_shell.dart';
import 'package:lexilearn/ui/stats/stats_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';
import 'package:lexilearn/ui/translation/translation_bundle_picker_sheet.dart';
import 'package:lexilearn/ui/wallpaper/nature_photo.dart';
import 'package:lexilearn/ui/wallpaper/nature_rotation.dart';
import 'package:lexilearn/ui/wallpaper/wallpaper_gradient.dart';
import 'package:provider/provider.dart';

/// The chrome strings, in Arabic.
const String _subheading = 'كل كلمة جديدة تقرّبك من هدفك';
const String _translateHint = 'اكتب كلمة أو جملة للترجمة...';
const String _translateButton = 'ترجمة';
const String _clearTooltip = 'مسح';
const String _swapTooltip = 'عكس الاتجاه';
const String _copyTooltip = 'نسخ الترجمة';
const String _copied = 'تم نسخ الترجمة';
const String _translating = 'جارٍ الترجمة…';
const String _resultLabel = 'الترجمة';
const String _wordOfTheDayLabel = 'Word of the Day';
const String _meaningButton = 'معرفة المعنى';
const String _englishName = 'الإنجليزية';
const String _bundlePickerTooltip = 'تبديل لغة الترجمة';

/// **The greeting, in the four runs the reference draws it in.**
///
/// **The four runs concatenate to «مرحباً بك!»** — the greeting as one string
/// is in the test file, which asserts on the whole phrase.
///
/// **The tanween is a character of its own, and it has to be a run of its own.**
/// In «مرحباً» the fathatan is `U+064B`, written *after* the alef in the
/// logical string and drawn *above* it on screen. So a colour on the whole word
/// colours the word, and the reference's own treatment — white «مرحبا» with the
/// tanween in the brand gold — cannot be expressed without splitting the run.
const String _greetingWord = 'مرحبا';
const String _greetingTanween = '\u064B';
const String _greetingTail = ' بك';
const String _greetingBang = '!';

/// The brand's first destination: the greeting, the translator, the word of
/// the day, and the 2×2 quick-launch grid.
///
/// **The top pill is the translation language, not a study pack.** Tapping it
/// opens a sheet listing only the translation bundles installed on the device
/// (the bundled Arabic one plus anything downloaded from Settings); choosing
/// one switches the translator immediately. The word-of-the-day card and the
/// grid remain scoped to the study pack `HomeShell` resolves.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.packKey,
    required this.onOpenWord,
    this.wallpaperSeed,
  });

  /// Seeds the rotation that chooses which photograph the word-of-the-day card
  /// opens on. Null means the app's own behaviour — a fresh [Random].
  final int? wallpaperSeed;

  /// The study pack every study widget on this screen is scoped to. Empty until
  /// `HomeShell` resolves it, and empty for good when nothing is installed.
  final String packKey;

  /// Opens one word. `HomeShell` points this at `WordDetailRoute`.
  final ValueChanged<VocabEntry> onOpenWord;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _field = TextEditingController();

  /// The repository, read once in `initState` to fill the word-of-the-day pool.
  late final VocabRepository _repository;

  /// **Home's rotating photograph.**
  ///
  /// Owned here and not inside the card, so a rebuild of the card does not
  /// re-roll its starting index. Timed at `AppDurations.wallpaper`.
  NatureRotation? _rotation;

  /// The whole active study pack's curated pool, read once per pack switch.
  List<VocabEntry> _entries = const <VocabEntry>[];

  /// The translation direction currently shown in the direction row.
  ///
  /// `true` translates the bundle's own language into English; `false`
  /// translates English into the bundle's language. Starts from
  /// [defaultToEnglish] and follows the script of what the user types when
  /// [detectToEnglish] can tell.
  bool _toEnglish = true;

  /// The active bundle code the direction above was last reset for.
  String? _activeCode;

  /// Whether the installed-bundle picker sheet is already open.
  bool _pickerOpen = false;

  Random? get _seededGenerator =>
      widget.wallpaperSeed == null ? null : Random(widget.wallpaperSeed!);

  @override
  void initState() {
    super.initState();
    _repository = context.read<VocabRepository>();
    final bundles = context.read<TranslationBundleController>();
    _activeCode = bundles.activeCode;
    _toEnglish = defaultToEnglish(bundles.activeCode);
    _loadPack(widget.packKey);
  }

  @override
  void dispose() {
    _rotation?.dispose();
    _field.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final brightness = Theme.of(context).brightness;
    final existing = _rotation;
    if (existing == null) {
      _rotation = NatureRotation(
        brightness: brightness,
        interval: AppDurations.wallpaper,
        random: _seededGenerator,
      );
      return;
    }
    existing.brightness = brightness;
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packKey == widget.packKey) return;
    _loadPack(widget.packKey);
  }

  Future<void> _loadPack(String packKey) async {
    List<VocabEntry> entries;
    try {
      entries = packKey.isEmpty
          ? const <VocabEntry>[]
          : await _repository.wordOfTheDayPool(packKey);
    } catch (_) {
      return;
    }
    if (!mounted || widget.packKey != packKey) return;
    setState(() => _entries = entries);
  }

  /// Opens the installed-bundle picker and switches the translator to what the
  /// user picks.
  Future<void> _openBundlePicker() async {
    if (_pickerOpen) return;
    _pickerOpen = true;
    try {
      final controller = context.read<TranslationBundleController>();
      final selected = await showTranslationBundlePickerSheet(
        context: context,
        controller: controller,
      );
      if (!mounted || selected == null || selected == controller.activeCode) {
        return;
      }
      await controller.selectBundle(selected);
    } finally {
      _pickerOpen = false;
    }
  }

  void _onInputChanged(String value) {
    final controller = context.read<TranslationBundleController>();
    final detected = detectToEnglish(controller.activeCode, value);
    setState(() {
      if (detected != null) _toEnglish = detected;
    });
    if (controller.status != TranslationStatus.idle &&
        controller.sourceText != value.trim()) {
      controller.clearTranslation();
    }
  }

  void _clearInput() {
    _field.clear();
    context.read<TranslationBundleController>().clearTranslation();
    setState(() {});
  }

  void _swapDirection() {
    final controller = context.read<TranslationBundleController>();
    final translation = controller.translatedText;
    setState(() {
      _toEnglish = !_toEnglish;
      if (translation.isNotEmpty) {
        _field.value = TextEditingValue(
          text: translation,
          selection: TextSelection.collapsed(offset: translation.length),
        );
      }
    });
    if (controller.status != TranslationStatus.idle) {
      controller.clearTranslation();
    }
  }

  Future<void> _translate() async {
    final text = _field.text.trim();
    if (text.isEmpty) return;
    final controller = context.read<TranslationBundleController>();
    final detected = detectToEnglish(controller.activeCode, text);
    final toEnglish = detected ?? _toEnglish;
    if (toEnglish != _toEnglish) {
      setState(() => _toEnglish = toEnglish);
    }
    await controller.translate(text, toEnglish: toEnglish);
  }

  Future<void> _copyTranslation(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(content: Text(_copied)),
    );
  }

  String _directionLabel(TranslationBundleSpec bundle, bool toEnglish) {
    final own = bundle.nameAr.isEmpty ? bundle.nameEn : bundle.nameAr;
    return toEnglish ? '$own ← $_englishName' : '$_englishName ← $own';
  }

  TextDirection _textDirectionFor(String text) {
    final systems = writingSystemsIn(text);
    if (systems.contains(WritingSystem.arabic) ||
        systems.contains(WritingSystem.hebrew)) {
      return TextDirection.rtl;
    }
    return TextDirection.ltr;
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<TranslationBundleController>();
    if (controller.activeCode != _activeCode) {
      _activeCode = controller.activeCode;
      _toEnglish = defaultToEnglish(controller.activeCode);
    }
    final bundle = controller.activeBundle;
    final canTranslate =
        _field.text.trim().isNotEmpty && !controller.isTranslating;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _Header(title: bundle.label, onPackTap: _openBundlePicker),
            const SizedBox(height: AppSpacing.m),
            _TranslatorField(
              controller: _field,
              onChanged: _onInputChanged,
              onClear: _clearInput,
              hasText: _field.text.isNotEmpty,
            ),
            const SizedBox(height: AppSpacing.s),
            _DirectionBar(
              label: _directionLabel(bundle, _toEnglish),
              onSwap: _swapDirection,
              onTranslate: canTranslate
                  ? () {
                      unawaited(_translate());
                    }
                  : null,
            ),
            const SizedBox(height: AppSpacing.s),
            Expanded(child: _body(controller)),
          ],
        ),
      ),
    );
  }

  Widget _body(TranslationBundleController controller) {
    final wordOfTheDay =
        _entries.isEmpty ? null : WordOfTheDay.pick(_entries, DateTime.now());

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.m,
        0,
        AppSpacing.m,
        AppSpacing.m,
      ),
      children: <Widget>[
        if (controller.isTranslating) ...<Widget>[
          const _TranslationProgressCard(),
          const SizedBox(height: AppSpacing.m),
        ],
        if (!controller.isTranslating && controller.translationError != null) ...[
          _TranslationErrorCard(message: controller.translationError!),
          const SizedBox(height: AppSpacing.m),
        ],
        if (!controller.isTranslating &&
            controller.translationError == null &&
            controller.translatedText.isNotEmpty) ...<Widget>[
          _TranslationResultCard(
            source: controller.sourceText,
            translation: controller.translatedText,
            sourceDirection: _textDirectionFor(controller.sourceText),
            resultDirection: _textDirectionFor(controller.translatedText),
            onCopy: () {
              unawaited(_copyTranslation(controller.translatedText));
            },
          ),
          const SizedBox(height: AppSpacing.m),
        ],
        if (wordOfTheDay != null) ...<Widget>[
          _WordOfTheDayCard(
            entry: wordOfTheDay,
            onOpenWord: widget.onOpenWord,
            rotation: _rotation!,
          ),
          const SizedBox(height: AppSpacing.m),
        ],
        _QuickLaunchGrid(
          packKey: widget.packKey,
          onOpenWord: widget.onOpenWord,
        ),
      ],
    );
  }
}

/// The greeting, the active translation language, and the brand's book mark.
class _Header extends StatelessWidget {
  const _Header({required this.title, required this.onPackTap});

  /// The active translation bundle's label, e.g. `AR<==>EN`.
  final String title;

  /// Opens the installed-bundle picker from the leading pill.
  final VoidCallback onPackTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final accent = AppColors.accentInk(isDark);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.m,
        AppSpacing.m,
        AppSpacing.m,
        0,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text.rich(
                  TextSpan(
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                    children: <InlineSpan>[
                      const TextSpan(text: _greetingWord),
                      TextSpan(
                        text: _greetingTanween,
                        style: TextStyle(color: accent),
                      ),
                      const TextSpan(text: _greetingTail),
                      TextSpan(
                        text: _greetingBang,
                        style: TextStyle(color: accent),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _subheading,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: _PackPill(title: title, onTap: onPackTap),
          ),
          const SizedBox(width: AppSpacing.s),
          const _BookMark(),
        ],
      ),
    );
  }
}

/// Whether [value] carries an Arabic letter.
bool _writesArabic(String value) => value.runes.any(
      (rune) => (rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F) ||
          (rune >= 0x08A0 && rune <= 0x08FF),
    );

/// The active translation bundle's label, and the door to the picker.
///
/// Shows the bundle `label` (`AR<==>EN`, `ES<==>EN`, ...), never the raw code;
/// tapping it opens a sheet that lists only installed bundles.
class _PackPill extends StatelessWidget {
  const _PackPill({required this.title, required this.onTap});

  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final isArabic = _writesArabic(title);

    return Semantics(
      button: true,
      label: _bundlePickerTooltip,
      child: Material(
        key: const ValueKey<String>('home-pack-pill'),
        color: isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
        shape: StadiumBorder(
          side: BorderSide(
            color: isDark ? AppColors.outlineDark : AppColors.outlineLight,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.s,
              AppSpacing.xs,
              AppSpacing.xs,
              AppSpacing.xs,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(
                  child: Text(
                    title.isEmpty ? '—' : title,
                    textDirection:
                        isArabic ? TextDirection.rtl : TextDirection.ltr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: isArabic
                        ? theme.textTheme.bodySmall?.copyWith(color: secondary)
                        : AppText.latin.copyWith(
                            fontSize: 12,
                            color: secondary,
                          ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.expand_more_rounded,
                  size: 18,
                  color: secondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The book mark, on the circle the artwork draws it in.
class _BookMark extends StatelessWidget {
  const _BookMark();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = AppColors.accentInk(isDark);
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: isDark ? AppColors.iconBadgeDark : AppColors.backgroundLight,
        shape: BoxShape.circle,
        border: Border.all(color: ink, width: 1.5),
      ),
      child: Icon(Icons.menu_book_rounded, color: ink, size: 22),
    );
  }
}

/// The translator input: a pill per the theme's `inputDecorationTheme`.
class _TranslatorField extends StatelessWidget {
  const _TranslatorField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
    required this.hasText,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final bool hasText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
      child: TextField(
        key: const ValueKey<String>('home-translate-field'),
        controller: controller,
        onChanged: onChanged,
        minLines: 1,
        maxLines: 3,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        // Deliberately no `AppText.latin`: the field accepts Arabic, English
        // and every other script the user's active bundle covers.
        decoration: InputDecoration(
          hintText: _translateHint,
          hintTextDirection: TextDirection.rtl,
          prefixIcon: Icon(Icons.translate_rounded, color: secondary),
          suffixIcon: !hasText
              ? null
              : IconButton(
                  key: const ValueKey<String>('home-translate-clear'),
                  icon: const Icon(Icons.close),
                  tooltip: _clearTooltip,
                  onPressed: onClear,
                ),
        ),
      ),
    );
  }
}

/// The direction label, the swap button and the gold translate action.
class _DirectionBar extends StatelessWidget {
  const _DirectionBar({
    required this.label,
    required this.onSwap,
    required this.onTranslate,
  });

  final String label;
  final VoidCallback onSwap;

  /// Null while there is nothing to translate or a request is already running.
  final VoidCallback? onTranslate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
      child: Row(
        children: <Widget>[
          IconButton(
            key: const ValueKey<String>('home-translate-swap'),
            tooltip: _swapTooltip,
            icon: const Icon(Icons.swap_horiz_rounded),
            onPressed: onSwap,
          ),
          Expanded(
            child: Text(
              label,
              key: const ValueKey<String>('home-direction-label'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: secondary),
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          ElevatedButton(
            key: const ValueKey<String>('home-translate-button'),
            onPressed: onTranslate,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.onGold,
              disabledBackgroundColor: AppColors.gold.withValues(alpha: 0.35),
              disabledForegroundColor: AppColors.onGold.withValues(alpha: 0.55),
              shape: const StadiumBorder(),
              elevation: 0,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.l,
                vertical: 12,
              ),
            ),
            child: const Text(_translateButton),
          ),
        ],
      ),
    );
  }
}

/// Shown while the last translation request is still running.
class _TranslationProgressCard extends StatelessWidget {
  const _TranslationProgressCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    return AppSurface(
      key: const ValueKey<String>('home-translate-progress'),
      padding: const EdgeInsets.all(AppSpacing.m),
      child: Row(
        children: <Widget>[
          Icon(Icons.hourglass_top_rounded, color: secondary, size: 20),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              _translating,
              style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown when the last translation request failed.
class _TranslationErrorCard extends StatelessWidget {
  const _TranslationErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    return AppSurface(
      key: const ValueKey<String>('home-translate-error'),
      padding: const EdgeInsets.all(AppSpacing.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, color: error, size: 20),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(color: error),
            ),
          ),
        ],
      ),
    );
  }
}

/// The result of the last translation, with a copy action.
class _TranslationResultCard extends StatelessWidget {
  const _TranslationResultCard({
    required this.source,
    required this.translation,
    required this.sourceDirection,
    required this.resultDirection,
    required this.onCopy,
  });

  final String source;
  final String translation;
  final TextDirection sourceDirection;
  final TextDirection resultDirection;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final accent = AppColors.accentInk(isDark);

    return AppSurface(
      key: const ValueKey<String>('home-translate-result'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.m,
        AppSpacing.s,
        AppSpacing.s,
        AppSpacing.m,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _resultLabel,
                  style: theme.textTheme.labelLarge?.copyWith(color: accent),
                ),
              ),
              IconButton(
                key: const ValueKey<String>('home-translate-copy'),
                tooltip: _copyTooltip,
                icon: const Icon(Icons.copy_rounded, size: 20),
                onPressed: onCopy,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  source,
                  textDirection: sourceDirection,
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
                const SizedBox(height: AppSpacing.s),
                Text(
                  translation,
                  key: const ValueKey<String>('home-translate-output'),
                  textDirection: resultDirection,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The word-of-the-day card, full-bleed photograph under a gradient ramp.
class _WordOfTheDayCard extends StatelessWidget {
  const _WordOfTheDayCard({
    required this.entry,
    required this.onOpenWord,
    required this.rotation,
  });

  final VocabEntry entry;
  final ValueChanged<VocabEntry> onOpenWord;
  final NatureRotation rotation;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onFill = AppColors.onPhoto;
    final fill =
        isDark ? AppColors.surfaceDarkAlt : AppColors.backgroundLight;

    return AppSurface(
      fill: fill,
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: ListenableBuilder(
                listenable: rotation,
                builder: (context, _) => NaturePhoto(
                  assetPath: rotation.assetPath,
                  nextAssetPath: rotation.nextAssetPath,
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: WallpaperGradient.gradient),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.l),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const _WordOfTheDayLabel(),
                  const SizedBox(height: AppSpacing.s),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          entry.term,
                          textDirection: TextDirection.ltr,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.latinDisplay.copyWith(
                            fontSize: AppText.wordOfTheDay,
                            color: onFill,
                            shadows: AppShadows.onPhoto,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s),
                      const Icon(Icons.volume_up_rounded, color: AppColors.gold),
                    ],
                  ),
                  if (entry.phonetic.isNotEmpty)
                    Text(
                      entry.phonetic,
                      textDirection: TextDirection.ltr,
                      style: AppText.latin.copyWith(
                        fontSize: 14,
                        color: onFill,
                        shadows: AppShadows.onPhoto,
                      ),
                    ),
                  const SizedBox(height: AppSpacing.m),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ElevatedButton(
                      onPressed: () => onOpenWord(entry),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.gold,
                        foregroundColor: AppColors.onGold,
                        shape: const StadiumBorder(),
                        elevation: 0,
                      ),
                      child: const Text(
                        _meaningButton,
                        style: TextStyle(color: AppColors.onGold),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Word of the Day" label: gold star, gold phrase, fading gold rule.
class _WordOfTheDayLabel extends StatelessWidget {
  const _WordOfTheDayLabel();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Icon(Icons.star_rounded, color: AppColors.gold, size: 13),
        const SizedBox(width: AppSpacing.xs),
        Text(
          _wordOfTheDayLabel,
          style: AppText.latin.copyWith(
            fontSize: 13,
            color: AppColors.gold,
            shadows: AppShadows.onPhoto,
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Container(
          width: _labelRuleWidth,
          height: _labelRuleHeight,
          decoration: BoxDecoration(
            gradient: AppGradients.goldRule,
          ),
        ),
      ],
    );
  }
}

const double _labelRuleWidth = 28;
const double _labelRuleHeight = 2;

/// The four quick-launch tiles' copy, in reading order.
const List<({String title, String subtitle})> _quickLaunchSpecs =
    <({String title, String subtitle})>[
  (title: customDictionaryTitle, subtitle: 'أنشئ قاموسك الخاص'),
  (title: 'بطاقات التعلم', subtitle: 'ابدأ الآن'),
  (title: 'إحصائياتك', subtitle: 'تقدمك وإنجازك'),
  (title: 'المفضلة', subtitle: 'كلماتك المفضلة'),
];

/// The 2×2 quick-launch grid the artwork draws under the card.
class _QuickLaunchGrid extends StatelessWidget {
  const _QuickLaunchGrid({
    required this.packKey,
    required this.onOpenWord,
  });

  final String packKey;
  final ValueChanged<VocabEntry> onOpenWord;

  void _goToTab(BuildContext context, int index) =>
      ShellTabScope.of(context)?.selectTab(index);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = theme.textTheme.titleSmall;
    final subtitleStyle = theme.textTheme.bodySmall;

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        final tileWidth = constraints.maxWidth.isFinite
            ? (constraints.maxWidth - AppSpacing.m) / 2
            : 0.0;
        final textWidth = max(0.0, tileWidth - AppSpacing.m * 2 - 2.0);

        double lineHeight(String sample, TextStyle? style, double maxWidth) {
          final painter = TextPainter(
            text: TextSpan(text: sample, style: style),
            textDirection: direction,
            textScaler: textScaler,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: maxWidth);
          final height = painter.height;
          painter.dispose();
          return height;
        }

        double contentHeight = 0;
        for (final spec in _quickLaunchSpecs) {
          final titleHeight = max(
            lineHeight(
              spec.title,
              titleStyle,
              max(0.0, textWidth - 20 - AppSpacing.xs),
            ),
            20.0,
          );
          final subtitleHeight = lineHeight(
            spec.subtitle,
            subtitleStyle,
            textWidth,
          );
          final needed = AppSpacing.m * 2 +
              2.0 +
              48 +
              AppSpacing.s +
              titleHeight +
              AppSpacing.xs +
              subtitleHeight;
          if (needed > contentHeight) contentHeight = needed;
        }

        final aspectHeight = tileWidth > 0 ? tileWidth / 1.15 : 0.0;
        final extent = aspectHeight >= contentHeight
            ? aspectHeight
            : contentHeight.ceilToDouble();

        return GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: AppSpacing.m,
            crossAxisSpacing: AppSpacing.m,
            mainAxisExtent: extent,
          ),
          children: <Widget>[
            _QuickLaunchTile(
              icon: Icons.add_rounded,
              iconColor: AppColors.accentInk(
                theme.brightness == Brightness.dark,
              ),
              title: _quickLaunchSpecs[0].title,
              subtitle: _quickLaunchSpecs[0].subtitle,
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const CustomDictionaryScreen(),
              )),
            ),
            _QuickLaunchTile(
              icon: Icons.style_outlined,
              iconColor: AppColors.accentInk(
                theme.brightness == Brightness.dark,
              ),
              title: _quickLaunchSpecs[1].title,
              subtitle: _quickLaunchSpecs[1].subtitle,
              onTap: () => _goToTab(context, 1),
            ),
            _QuickLaunchTile(
              icon: Icons.bar_chart_rounded,
              iconColor: AppColors.accentInk(
                theme.brightness == Brightness.dark,
              ),
              title: _quickLaunchSpecs[2].title,
              subtitle: _quickLaunchSpecs[2].subtitle,
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => StatsScreen(packKey: packKey),
              )),
            ),
            _QuickLaunchTile(
              icon: Icons.favorite_outlined,
              iconColor: AppColors.accentInk(
                theme.brightness == Brightness.dark,
              ),
              title: _quickLaunchSpecs[3].title,
              subtitle: _quickLaunchSpecs[3].subtitle,
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => FavoritesScreen(
                  packKey: packKey,
                  onOpenWord: onOpenWord,
                ),
              )),
            ),
          ],
        );
      },
    );
  }
}

/// One of the four quick-launch tiles.
class _QuickLaunchTile extends StatelessWidget {
  const _QuickLaunchTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final radius = BorderRadius.circular(AppRadii.md);

    return Semantics(
      container: true,
      button: true,
      label: title,
      child: AppSurface(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          customBorder: RoundedRectangleBorder(borderRadius: radius),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _TileBadge(icon: icon, colour: iconColor),
                const SizedBox(height: AppSpacing.s),
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        title,
                        textAlign: TextAlign.start,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 20,
                      color: AppColors.accentInk(isDark),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  subtitle,
                  textAlign: TextAlign.start,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The circle behind a quick-launch tile's icon.
class _TileBadge extends StatelessWidget {
  const _TileBadge({required this.icon, required this.colour});

  final IconData icon;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          gradient: AppGradients.iconBadge(isDark),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: colour, size: 24),
      ),
    );
  }
}
