import 'package:flutter/material.dart';
import 'package:lexilearn/design/app_version.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/home_shell.dart';
import 'package:lexilearn/ui/settings/app_info_screen.dart';
import 'package:lexilearn/ui/settings/settings_screen.dart';
import 'package:lexilearn/ui/stats/stats_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';

/// The chrome, in Arabic — the app is RTL end to end.
const String _title = 'المزيد';
const String _appName = 'LexiLearn';
const String _tagline = 'مساحتك الهادئة لتعلّم الكلمات الإنجليزية';
const String _settingsTitle = 'الإعدادات';
const String _settingsSubtitle = 'المظهر وإدارة الحزم والنسخ الاحتياطي';
const String _statsTitle = 'إحصائياتك';
const String _statsSubtitle = 'تقدّمك وإنجازك';
const String _aboutTitle = 'حول التطبيق';
const String _aboutSubtitle = 'الإصدار والمطور والمصادر';
const String _privacyTitle = 'خصوصيتك أولاً';
const String _privacyBody =
    'الترجمة تعمل على جهازك دون إنترنت. يُستخدم الإنترنت فقط لتنزيل حزم '
    'اللغات التي تختارها. لا حسابات ولا تتبّع ولا أذونات تخزين، وكل بياناتك '
    'محفوظة على جهازك.';
const String _versionLabel = 'الإصدار';

/// The brand's fourth destination: `المزيد`, reached from the bottom bar.
///
/// **What is on this page, in this order.** The user asked for the three-dot
/// overflow menu to be removed and its contents folded in here, with the page
/// ordered as:
///
/// 1. `الإعدادات` — the theme choice, pack management (import, export, backup
///    and restore) and the installed packs all live on that screen;
/// 2. `إحصائياتك` — a button that opens `StatsScreen`;
/// 3. `حول التطبيق` — the brand/about screen, which also carries `المصادر`.
///
/// **No appended statistics block and no reset control on this page any more.**
/// The previous `MoreScreen` embedded the accuracy ring, the pack cards and the
/// backup buttons directly; that made More a second statistics screen and left
/// the settings entry nowhere to go. `StatsScreen` already owns the figures and
/// the confirmed reset, and it is now one tap from here. Pack management lives
/// in `SettingsScreen`, which owns the `PacksController` it needs.
class MoreScreen extends StatelessWidget {
  const MoreScreen({
    super.key,
    required this.packKey,
    required this.onPackSelected,
  });

  /// The pack the app is currently scoped to.
  ///
  /// Handed to `StatsScreen` when the statistics row is opened. Empty until
  /// `HomeShell` resolves it at start-up, and empty for good when nothing is
  /// installed.
  final String packKey;

  /// Switches the app's active pack.
  ///
  /// Passed through to `SettingsScreen`, where the installed packs are listed.
  final ValueChanged<String> onPackSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // `ShellBackToHome` is this destination's share of the app's back button:
    // Android's back returns to `الرئيسية` rather than closing the app, which is
    // what the user asked for and what `HomeShell` documents. See that widget.
    // The hub itself has no confirmation of its own — the destructive ones
    // live on the pushed Settings and Statistics screens — so back always
    // returns to Home from here.
    return ShellBackToHome(
      child: Scaffold(
        appBar: AppBar(
          title: const Text(_title),
          // The header sits on the background rather than on a raised surface,
          // matching every other destination's AppBar.
          backgroundColor:
              isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
          surfaceTintColor: Colors.transparent,
          automaticallyImplyLeading: false,
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.m),
            children: <Widget>[
              _BrandCard(isDark: isDark),
              const SizedBox(height: AppSpacing.l),
              _MoreGroup(
                children: <Widget>[
                  _MoreRow(
                    rowKey: const ValueKey<String>('more-settings-row'),
                    icon: Icons.settings_outlined,
                    title: _settingsTitle,
                    subtitle: _settingsSubtitle,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SettingsScreen(
                          packKey: packKey,
                          onPackSelected: onPackSelected,
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 76, endIndent: AppSpacing.m),
                  _MoreRow(
                    rowKey: const ValueKey<String>('more-stats-row'),
                    icon: Icons.bar_chart_rounded,
                    title: _statsTitle,
                    subtitle: _statsSubtitle,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => StatsScreen(packKey: packKey),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 76, endIndent: AppSpacing.m),
                  _MoreRow(
                    rowKey: const ValueKey<String>('more-about-row'),
                    icon: Icons.info_outline,
                    title: _aboutTitle,
                    subtitle: _aboutSubtitle,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AppInfoScreen(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.l),
              _PrivacyCard(isDark: isDark),
            ],
          ),
        ),
      ),
    );
  }
}

/// The gold brand card at the top, as the reference's More screen draws it.
class _BrandCard extends StatelessWidget {
  const _BrandCard({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppSurface(
      borderRadius: BorderRadius.circular(AppRadii.lg),
      fill: AppColors.gold,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  _appName,
                  textDirection: TextDirection.ltr,
                  style: AppText.latinDisplay.copyWith(
                    fontSize: 26,
                    color: AppColors.onGold,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _tagline,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppColors.onGold.withValues(alpha: 0.82),
                  ),
                ),
                const SizedBox(height: AppSpacing.m),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _versionLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.onGold.withValues(alpha: 0.82),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      AppVersion.version,
                      textDirection: TextDirection.ltr,
                      style: AppText.latin.copyWith(
                        fontSize: AppText.caption,
                        color: AppColors.onGold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppColors.onGold.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            child: const Icon(
              Icons.menu_book_rounded,
              size: 32,
              color: AppColors.onGold,
            ),
          ),
        ],
      ),
    );
  }
}

/// One grouped card of rows, split by hairlines.
class _MoreGroup extends StatelessWidget {
  const _MoreGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return AppSurface(
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// One destination row: icon tile, title and subtitle, and a chevron.
class _MoreRow extends StatelessWidget {
  const _MoreRow({
    required this.rowKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Key rowKey;
  final IconData icon;
  final String title;
  final String subtitle;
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
      label: title,
      child: InkWell(
        key: rowKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.m,
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.goldField
                      : AppColors.backgroundLight,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: isDark ? AppColors.goldEdge : AppColors.borderLight,
                  ),
                ),
                child: Icon(icon, color: AppColors.accentInk(isDark)),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      subtitle,
                      style:
                          theme.textTheme.bodySmall?.copyWith(color: secondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Icon(Icons.chevron_left_rounded, color: secondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// The privacy note at the foot of the page, after the reference.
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
