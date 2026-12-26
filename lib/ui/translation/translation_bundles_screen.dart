import 'package:flutter/material.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';
import 'package:provider/provider.dart';

const String _title = 'حِزم الترجمة';
const String _introTitle = 'ترجمة دون إنترنت';
const String _introBody =
    'نزّل أي لغة مرة واحدة لتترجم بينها وبين الإنجليزية دون اتصال. '
    'العربية مدمجة مع التطبيق وجاهزة دائماً.';
const String _bundledLabel = 'مدمجة مع التطبيق';
const String _installedLabel = 'منزّلة على الجهاز';
const String _notInstalledLabel = 'غير منزّلة';
const String _activeLabel = 'اللغة النشطة للترجمة';
const String _download = 'تنزيل';
const String _delete = 'حذف';
const String _cancel = 'إلغاء';
const String _downloadFailed =
    'تعذّر تنزيل الحزمة. تحقق من الاتصال ثم أعد المحاولة.';
const String _verificationFailed =
    'تعذّر التحقق من ملفات الحزمة. أعد التنزيل.';

/// Lists every language bundle the catalog ships or offers for download.
///
/// One row per language (`AR<==>EN`, `ES<==>EN`, ...): the bundled Arabic
/// bundle is always installed; every other language can be downloaded (both
/// directions together), used offline, and deleted again.
class TranslationBundlesScreen extends StatelessWidget {
  const TranslationBundlesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final controller = context.watch<TranslationBundleController>();
    final bundles = controller.bundles;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Scaffold(
      appBar: AppBar(
        title: const Text(_title),
        backgroundColor:
            isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.m),
          children: <Widget>[
            AppSurface(
              padding: const EdgeInsets.all(AppSpacing.m),
              borderRadius: BorderRadius.circular(AppRadii.lg),
              fill: isDark ? AppColors.surfaceDarkAlt : AppColors.surfaceLight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.goldField
                          : AppColors.backgroundLight,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(
                        color: isDark
                            ? AppColors.goldEdge
                            : AppColors.borderLight,
                      ),
                    ),
                    child: Icon(
                      Icons.translate_rounded,
                      color: AppColors.accentInk(isDark),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _introTitle,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          _introBody,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: secondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.l),
            for (final bundle in bundles) ...<Widget>[
              _BundleRow(bundle: bundle, controller: controller),
              const SizedBox(height: AppSpacing.s),
            ],
          ],
        ),
      ),
    );
  }
}

class _BundleRow extends StatelessWidget {
  const _BundleRow({required this.bundle, required this.controller});

  final TranslationBundleSpec bundle;
  final TranslationBundleController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final installed = controller.isInstalled(bundle.code);
    final downloading = controller.isDownloading(bundle.code);
    final progress = controller.progressOf(bundle.code);
    final error = controller.errorFor(bundle.code);
    final isActive = controller.activeCode == bundle.code;

    final String status;
    if (bundle.isBundled) {
      status = _bundledLabel;
    } else if (downloading) {
      status = 'جارٍ التنزيل… ${(progress * 100).round()}%';
    } else if (installed) {
      status = _installedLabel;
    } else {
      status = _notInstalledLabel;
    }

    return AppSurface(
      key: ValueKey<String>('translation-bundle-row-${bundle.code}'),
      padding: const EdgeInsets.all(AppSpacing.m),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      fill: isDark ? AppColors.surfaceDarkAlt : AppColors.surfaceLight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                constraints: const BoxConstraints(minWidth: 64),
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.goldField
                      : AppColors.backgroundLight,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: isDark ? AppColors.goldEdge : AppColors.borderLight,
                  ),
                ),
                child: Text(
                  bundle.label,
                  textDirection: TextDirection.ltr,
                  style: AppText.latin.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.accentInk(isDark),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bundle.nameAr,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      bundle.nameEn,
                      textDirection: TextDirection.ltr,
                      style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: installed || bundle.isBundled
                            ? AppColors.accentInk(isDark)
                            : secondary,
                        fontWeight: installed || bundle.isBundled
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    if (isActive && installed) ...<Widget>[
                      const SizedBox(height: AppSpacing.xs),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.s,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.gold,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                        child: Text(
                          _activeLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: AppColors.onGold,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              _action(installed: installed, downloading: downloading),
            ],
          ),
          if (downloading) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: progress > 0 ? progress : null,
                minHeight: 6,
                backgroundColor:
                    isDark ? AppColors.borderDark : AppColors.borderLight,
                color: AppColors.gold,
              ),
            ),
          ],
          if (error != null && !downloading) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              error.contains('verification') ? _verificationFailed : _downloadFailed,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }

  Widget _action({required bool installed, required bool downloading}) {
    if (bundle.isBundled) {
      return Icon(
        Icons.verified_rounded,
        color: AppColors.gold,
        semanticLabel: _bundledLabel,
      );
    }
    if (downloading) {
      return IconButton(
        key: ValueKey<String>('translation-cancel-${bundle.code}'),
        onPressed: () => controller.cancelDownload(bundle.code),
        tooltip: _cancel,
        icon: const Icon(Icons.close_rounded),
      );
    }
    if (installed) {
      return IconButton(
        key: ValueKey<String>('translation-delete-${bundle.code}'),
        onPressed: () => controller.deleteBundle(bundle.code),
        tooltip: _delete,
        icon: const Icon(Icons.delete_outline_rounded),
      );
    }
    return ElevatedButton(
      key: ValueKey<String>('translation-download-${bundle.code}'),
      onPressed: () => controller.downloadBundle(bundle.code),
      style: ElevatedButton.styleFrom(
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
        shape: const StadiumBorder(),
      ),
      child: const Text(_download),
    );
  }
}
