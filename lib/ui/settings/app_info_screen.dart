import 'package:flutter/material.dart';
import 'package:lexilearn/design/app_version.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/link/external_link.dart';
import 'package:lexilearn/ui/settings/attribution_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:provider/provider.dart';

/// The chrome, in Arabic, as every other screen in this app is.
const String _title = 'حول التطبيق';
const String _appName = 'LexiLearn';
const String _whatItIs =
    'تطبيق للترجمة وتعلّم الكلمات بين العربية والإنجليزية.';
const String _developerLabel = 'المطور';
const String _versionLabel = 'الإصدار';
const String _telegramLabel = 'تيليغرام';
const String _telegramHandle = 'MUHANAD_D@';
const String _sourcesLabel = 'المصادر';
const String _sourcesBody = 'تراخيص الترجمة ومصادر النماذج';
const String _privacyTitle = 'خصوصيتك أولاً';
const String _privacyBody =
    'الترجمة تعمل على جهازك دون إنترنت. يُستخدم الإنترنت فقط لتنزيل حزم '
    'اللغات التي تختارها. لا حسابات ولا تتبّع ولا أذونات تخزين، وكل بياناتك '
    'محفوظة على جهازك.';

/// The developer's name, as the user gave it.
///
/// **Written once, here, and nowhere else in `lib/`.** It is the one fact in the
/// app that no other screen has any reason to know, so it lives with the screen
/// that shows it. Pinned by `test/ui/app_settings_test.dart` -> *names the
/// developer the user gave*, which fails if the string is edited or the row is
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
/// **The body order, top to bottom:** the brand card, the reference's dark navy
/// info card (version, developer, Telegram), the sources card, and the privacy
/// card **last** — the note is the final word on the page, not a card wedged
/// between two controls.
///
/// The screen itself is static except for two rows that leave it: the Telegram
/// row, which needs the [OpenExternalUrl] provider `LexiLearnApp` installs, and
/// the sources card, which pushes [AttributionScreen]. Both are always
/// available: nothing here waits on a dictionary or any other controller.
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
            _InfoCard(onTelegramTap: () => openUrl(telegramContactUri)),
            const SizedBox(height: AppSpacing.l),
            _SourcesCard(isDark: isDark),
            const SizedBox(height: AppSpacing.l),
            _PrivacyCard(isDark: isDark),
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

/// The version, the developer and the Telegram contact, as the reference's
/// single dark navy card with three rows.
///
/// **The card is the same navy in both modes.** The reference draws it as a dark
/// panel, so it takes its own fill ([AppColors.infoCardNavy]) and its own inks
/// ([AppColors.infoValueInk], [AppColors.infoLabelInk], [AppColors.infoHairline])
/// rather than the page-brightness tokens — in light mode the card is a navy
/// island on the off-white page, and every ink on it keeps its measured contrast
/// because none of them invert.
class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.onTelegramTap});

  /// Opens the Telegram chat. Fired only by the third row.
  final VoidCallback onTelegramTap;

  @override
  Widget build(BuildContext context) {
    return AppSurface(
      key: const ValueKey<String>('about-info-card'),
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      fill: AppColors.infoCardNavy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _InfoRow(
            key: const ValueKey<String>('about-version-row'),
            label: _versionLabel,
            // The one source of the version: never a literal on this screen.
            value: AppVersion.version,
            icon: Icons.web_asset,
          ),
          const _InfoDivider(),
          _InfoRow(
            key: const ValueKey<String>('about-developer-row'),
            label: _developerLabel,
            value: developerName,
            icon: Icons.person_outline_rounded,
          ),
          const _InfoDivider(),
          _InfoRow(
            label: _telegramLabel,
            value: _telegramHandle,
            icon: Icons.telegram,
            onTap: onTelegramTap,
            actionKey: const ValueKey<String>('about-telegram-row'),
          ),
        ],
      ),
    );
  }
}

/// The hairline between two rows of the info card — inset to the card's content
/// edges, never drawn after the last row.
class _InfoDivider extends StatelessWidget {
  const _InfoDivider();

  @override
  Widget build(BuildContext context) => const Divider(
        height: 1,
        thickness: 1,
        indent: AppSpacing.m,
        endIndent: AppSpacing.m,
        color: AppColors.infoHairline,
      );
}

/// One row of the info card: muted label on the right, the value hugging the
/// gold icon tile on the left.
///
/// **The row is pinned RTL.** The reference is an Arabic layout — label
/// rightmost, value in the middle, icon tile leftmost — so the row names its
/// direction instead of inheriting it and renders the same even in a host that
/// forgot the app's global `Directionality`. The value itself is a Latin run
/// (`TextDirection.ltr`), and because it sits in an `Expanded` its text starts
/// at the tile side while the slack falls between the value and the label,
/// which is the reference's spacing.
///
/// **Only the row with [onTap] is a button.** Version and developer are
/// read-only facts: they carry no `InkWell`, no ripple and no button semantics.
/// The tappable row is a `Semantics` container marked as a button with the
/// label as its name, wrapped around the keyed `InkWell`.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.onTap,
    this.actionKey,
  });

  final String label;
  final String value;
  final IconData icon;
  final VoidCallback? onTap;

  /// Key placed on the tappable surface itself, so a test can tap the row.
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.m,
        vertical: AppSpacing.m,
      ),
      child: Row(
        textDirection: TextDirection.rtl,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: AppColors.infoLabelInk,
              fontSize: 15,
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Text(
              // A Latin run: the version is numerals, the developer's name is a
              // person's name, and the handle is ASCII. All three take Inter.
              value,
              textDirection: TextDirection.ltr,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.latinDisplay.copyWith(
                color: AppColors.infoValueInk,
                fontSize: 19,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          _InfoIconTile(icon: icon),
        ],
      ),
    );

    if (onTap == null) return row;

    return Semantics(
      container: true,
      button: true,
      label: label,
      child: InkWell(
        key: actionKey,
        onTap: onTap,
        child: row,
      ),
    );
  }
}

/// The reference's gold-outlined icon tile: a warm dark square with a full-gold
/// glyph, the same in both modes because the card under it never changes.
class _InfoIconTile extends StatelessWidget {
  const _InfoIconTile({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: AppColors.infoIconTile,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: AppColors.infoIconTileBorder,
          width: 1.2,
        ),
      ),
      child: Icon(
        icon,
        // Gold is ink here because the tile is dark in both modes: 8.10 : 1 on
        // the card, and the glyph sits on the card's own palette rather than on
        // a light surface, so `accentInk` (which turns dark in light mode) is
        // not the rule for this tile.
        color: AppColors.gold,
        size: 24,
      ),
    );
  }
}

/// The sources card: the row that opens the licences and model credits.
///
/// Replaces the old dictionary-backed row. `AttributionScreen` is static — the
/// licences of the translation engine and its models do not depend on any
/// controller — so the row pushes it directly, with no loading, error or
/// unavailable state to report.
class _SourcesCard extends StatelessWidget {
  const _SourcesCard({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return AppSurface(
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Semantics(
        container: true,
        button: true,
        label: _sourcesLabel,
        child: InkWell(
          key: const ValueKey<String>('about-sources-row'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const AttributionScreen(),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Row(
              children: <Widget>[
                Icon(
                  // **A library of books, not a pair of scales.** The row is
                  // about where the words and the models came from and who
                  // wrote them, which is a collection of books, not a weighing.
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
    );
  }
}

/// The privacy note, as the reference's dark card with a shield tile.
///
/// **Last on the page**, below the sources card: the closing statement, not a
/// card between two tappable rows.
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
