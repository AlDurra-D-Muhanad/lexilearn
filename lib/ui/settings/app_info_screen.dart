import 'package:flutter/material.dart';
import 'package:lexilearn/design/app_version.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/dictionary/attribution_screen.dart';
import 'package:lexilearn/ui/dictionary/dictionary_controller.dart';
import 'package:lexilearn/ui/link/external_link.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:provider/provider.dart';

/// The chrome, in Arabic, as every other screen in this app is.
const String _title = 'حول التطبيق';
const String _appName = 'LexiLearn';
const String _whatItIs = 'تطبيق لتعلّم الكلمات الإنجليزية وترجمتها إلى العربية.';
const String _developerLabel = 'المطور';
const String _versionLabel = 'الإصدار';
const String _contactLabel = 'تواصل معي على تيلغرام';
const String _contactBody = 'MUHANAD_D';
const String _sourcesLabel = 'المصادر';
const String _sourcesBody = 'الترخيص ومصادر القاموس';
const String _privacyTitle = 'خصوصيتك أولاً';
const String _privacyBody =
    'يعمل دون إنترنت. لا يطلب التطبيق أي أذونات، ولا يتصل بأي خادم. '
    'كل بياناتك محفوظة على جهازك فقط.';

/// What the sources row says while the dictionary is not ready to be read.
const String _sourcesLoading = 'جارٍ فتح المصادر…';
const String _sourcesInstalling = 'جارٍ تجهيز القاموس… ستظهر المصادر بعد اكتماله.';
const String _sourcesUnavailable = 'المصادر تُقرأ من القاموس، ولم يتوفر بعد.';
const String _sourcesFailed = 'تعذّر تجهيز القاموس، لذلك لم تتوفر المصادر.';
const String _sourcesReadFailed = 'تعذّر قراءة المصادر.';

/// The developer's name, as the user gave it.
///
/// **Written once, here, and nowhere else in `lib/`.** It is the one fact in the
/// app that no other screen has any reason to know, so it lives with the screen
/// that shows it. Pinned by `test/ui/app_settings_test.dart` -> *the about screen
/// names the developer*, which fails if the string is edited or the row is
/// removed, which is what a comment cannot do.
///
/// Deliberately **not** read from `pubspec.yaml`, from
/// `package_info_plus`, or from `AndroidManifest.xml`. Each of those would mean a
/// second source of truth or a new dependency for a name that changes about once
/// a year, and none of them is what the user sees when they tap the row.
const String developerName = 'Muhanad';

/// The app's «حول التطبيق» screen.
///
/// **A pushed route, and that is how every other full screen in this app is
/// reached** — `WordDetailScreen`, `FavoritesScreen` and `StatsScreen` are all
/// `Navigator.push`ed, and a modal sheet for a static page of text would be the
/// one screen in the app that behaves differently from its siblings for no reason.
///
/// **Where the overflow menu's entries went.** The three-dot menu was removed
/// app-wide; «حول التطبيق» is now reached from the More screen, and «المصادر»
/// lives here as a row rather than in a popup panel. Its licence obligation did
/// not go away with the menu.
///
/// The screen itself is static except for two rows that leave it: the Telegram
/// contact, which needs the [OpenExternalUrl] provider `LexiLearnApp` installs,
/// and the sources row, which reads the dictionary's `meta` table.
class AppInfoScreen extends StatelessWidget {
  const AppInfoScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Read once, not per row: the launcher is a provider, and a `watch` would
    // rebuild this whole page if the seam were ever swapped.
    final openUrl = context.read<OpenExternalUrl>();

    return Scaffold(
      appBar: AppBar(
        // On the background, for the reason every other screen's is: Material's
        // default `surfaceContainer` would draw a second tone across the top of
        // a screen whose only surfaces are the cards below it.
        backgroundColor:
            isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
        surfaceTintColor: Colors.transparent,
        title: const Text(_title),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.m),
          children: <Widget>[
            _BrandCard(isDark: isDark),
            const SizedBox(height: AppSpacing.l),
            _InfoCard(isDark: isDark),
            const SizedBox(height: AppSpacing.l),
            _PrivacyCard(isDark: isDark),
            const SizedBox(height: AppSpacing.l),
            _SourcesCard(isDark: isDark),
            const SizedBox(height: AppSpacing.l),
            _ContactRow(onTap: () => openUrl(telegramContactUri)),
          ],
        ),
      ),
    );
  }
}

/// The brand card at the top: the app's mark, its name, and its version pill.
///
/// Styled after the reference's About screen — a gold-edged card with the icon
/// in a bordered tile, the name in the display Latin face and the version in a
/// pill. The colours are the app's own tokens, so the light and dark modes both
/// stay on the brand palette.
class _BrandCard extends StatelessWidget {
  const _BrandCard({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = AppColors.accentInk(isDark);
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return AppSurface(
      borderRadius: BorderRadius.circular(AppRadii.lg),
      fill: isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
      borderColor: AppColors.goldEdge,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceDarkAlt
                    : AppColors.backgroundLight,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.goldEdge),
              ),
              child: Icon(
                Icons.auto_stories_rounded,
                size: 38,
                color: accent,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          // The name, in the app's Latin face: it is a brand mark, not a
          // sentence, so `AppText.latinDisplay` rather than the ambient Arabic
          // family — the same rule every pack key follows.
          //
          // **The accent ink, not the primary.** The primary is the gold, and
          // the gold is a *fill*: it measures 1.95 : 1 on the light surface this
          // name sits on, so light mode carries the body ink here and dark mode
          // carries the gold.
          Text(
            _appName,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: AppText.latinDisplay.copyWith(color: accent, fontSize: 28),
          ),
          const SizedBox(height: AppSpacing.s),
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.m,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(color: AppColors.goldEdge),
              ),
              child: Text(
                '$_versionLabel ${AppVersion.version}',
                textDirection: TextDirection.rtl,
                style: theme.textTheme.bodySmall?.copyWith(color: accent),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          Text(
            _whatItIs,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
          ),
        ],
      ),
    );
  }
}

/// The version and developer, as label/value rows on one card.
class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return AppSurface(
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _InfoRow(
            label: _versionLabel,
            value: AppVersion.version,
            latin: true,
            secondary: secondary,
          ),
          const Divider(height: 1),
          _InfoRow(
            label: _developerLabel,
            // Latin run: a person's name, and Inter is this app's Latin.
            value: developerName,
            latin: true,
            secondary: secondary,
          ),
        ],
      ),
    );
  }
}

/// A label and a value, as one row on a card.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    required this.latin,
    required this.secondary,
  });

  final String label;
  final String value;
  final bool latin;
  final Color secondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.m,
        vertical: AppSpacing.m,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(color: secondary),
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textDirection: latin ? TextDirection.ltr : TextDirection.rtl,
              style: latin
                  ? theme.textTheme.bodyLarge?.merge(AppText.latin)
                  : theme.textTheme.bodyLarge,
            ),
          ),
        ],
      ),
    );
  }
}

/// The privacy note, as the reference's dark card with a shield tile.
class _PrivacyCard extends StatelessWidget {
  const _PrivacyCard({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return AppSurface(
      padding: const EdgeInsets.all(AppSpacing.m),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      fill: isDark ? AppColors.surfaceDarkAlt : AppColors.surfaceLight,
      borderColor: isDark ? AppColors.borderDark : AppColors.borderLight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: isDark ? AppColors.goldField : AppColors.backgroundLight,
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Icon(
              Icons.verified_user_outlined,
              color: AppColors.accentInk(isDark),
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _privacyTitle,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _privacyBody,
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The dictionary's attribution page, as a whole-row button.
///
/// **Reachable without the removed overflow menu.** The licence is a real
/// obligation, so the row is always present; if the dictionary is not ready it
/// says what is happening in words rather than waiting on a future that may
/// never complete (the idle or failed controller used to leave this hanging).
class _SourcesCard extends StatefulWidget {
  const _SourcesCard({required this.isDark});

  final bool isDark;

  @override
  State<_SourcesCard> createState() => _SourcesCardState();
}

class _SourcesCardState extends State<_SourcesCard> {
  bool _opening = false;
  String? _notice;

  Future<void> _open(DictionaryController? controller) async {
    if (_opening) return;
    final navigator = Navigator.of(context);
    if (controller == null || !controller.isReady) {
      final status = controller?.status;
      setState(() {
        _notice = status == DictionaryStatus.installing
            ? _sourcesInstalling
            : status == DictionaryStatus.failed
                ? _sourcesFailed
                : _sourcesUnavailable;
      });
      return;
    }
    setState(() {
      _opening = true;
      _notice = _sourcesLoading;
    });
    try {
      final attribution = await controller.attribution();
      if (!mounted) return;
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => AttributionScreen(attribution: attribution),
        ),
      );
    } on Object {
      if (!mounted) return;
      setState(() => _notice = _sourcesReadFailed);
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          if (_notice == _sourcesLoading) _notice = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = widget.isDark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final controller = context.watch<DictionaryController?>();

    return AppSurface(
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            container: true,
            button: true,
            label: _sourcesLabel,
            child: InkWell(
              key: const ValueKey<String>('about-sources-row'),
              onTap: () => _open(controller),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.m),
                child: Row(
                  children: <Widget>[
                    Icon(
                      // **A library of books, not a pair of scales.** The row
                      // is about where the words came from and who wrote them,
                      // which is a collection of books, not a weighing.
                      Icons.library_books_outlined,
                      color: AppColors.accentInk(isDark),
                    ),
                    const SizedBox(width: AppSpacing.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            _sourcesLabel,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            _sourcesBody,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: secondary),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_left_rounded,
                      color: secondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_notice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                0,
                AppSpacing.m,
                AppSpacing.m,
              ),
              child: Text(
                _notice!,
                style: theme.textTheme.bodySmall?.copyWith(color: secondary),
              ),
            ),
        ],
      ),
    );
  }
}

/// The Telegram contact, as a whole-row tap target.
///
/// **An `AppSurface` with an `InkWell`, not a `ListTile`.** Every other card in
/// this app is an `AppSurface`, and the app-wide rule
/// (`docs/engineering-standards.md` §6) is that a card is never a bare `Card`.
class _ContactRow extends StatelessWidget {
  const _ContactRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Semantics(
      container: true,
      button: true,
      label: _contactLabel,
      child: AppSurface(
        padding: EdgeInsets.zero,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        child: InkWell(
          key: const ValueKey<String>('about-telegram-row'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Row(
              children: <Widget>[
                // The Telegram mark itself, because the user asked for a
                // Telegram icon and not a generic share glyph.
                //
                // **The accent ink, and the reason it is not the gold in light
                // mode**: the gold measures 1.95 : 1 on this surface, and the
                // icon is the one thing on the row the user has to be able to
                // see.
                Icon(
                  Icons.telegram,
                  color: AppColors.accentInk(isDark),
                  size: 28,
                ),
                const SizedBox(width: AppSpacing.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(_contactLabel, style: theme.textTheme.titleMedium),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        // Latin run: a handle, and LTR so the leading `@` is not
                        // reordered to the end of the line by the ambient RTL.
                        '@$_contactBody',
                        textDirection: TextDirection.ltr,
                        style: AppText.latin
                            .copyWith(color: secondary, fontSize: AppText.caption),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_left_rounded, color: secondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
