import 'package:flutter/material.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';

const String _title = 'لغة الترجمة';
const String _closeTooltip = 'إغلاق';
const String _activeLabel = 'اللغة الحالية';
const String _hint =
    'تظهر هنا اللغات المنزّلة فقط. لإضافة لغات أخرى اذهب إلى الإعدادات ثم حِزم الترجمة.';

/// Opens a sheet listing only the installed translation bundles and returns
/// the code the user picked, or null when dismissed.
Future<String?> showTranslationBundlePickerSheet({
  required BuildContext context,
  required TranslationBundleController controller,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.lg)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (BuildContext context) => _BundlePickerSheet(controller: controller),
  );
}

class _BundlePickerSheet extends StatelessWidget {
  const _BundlePickerSheet({required this.controller});

  final TranslationBundleController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, _) {
        final bundles = controller.installedBundles;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const SizedBox(height: AppSpacing.s),
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.borderDark : AppColors.borderLight,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  AppSpacing.m,
                  AppSpacing.s,
                  AppSpacing.s,
                  0,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        _title,
                        style: theme.textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      tooltip: _closeTooltip,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.m,
                    AppSpacing.s,
                    AppSpacing.m,
                    AppSpacing.l,
                  ),
                  children: <Widget>[
                    for (final bundle in bundles) ...<Widget>[
                      _BundleOption(
                        bundle: bundle,
                        isActive: bundle.code == controller.activeCode,
                        onTap: () => Navigator.of(context).pop(bundle.code),
                      ),
                      const SizedBox(height: AppSpacing.s),
                    ],
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      _hint,
                      style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BundleOption extends StatelessWidget {
  const _BundleOption({
    required this.bundle,
    required this.isActive,
    required this.onTap,
  });

  final TranslationBundleSpec bundle;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final ink = AppColors.accentInk(isDark);
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final radius = BorderRadius.circular(AppRadii.md);

    return Semantics(
      container: true,
      button: true,
      selected: isActive,
      label: '${bundle.label} ${bundle.nameAr}',
      child: AppSurface(
        borderRadius: radius,
        fill: isActive
            ? AppColors.goldField
            : (isDark ? AppColors.backgroundDark : AppColors.backgroundLight),
        borderColor: isActive
            ? AppColors.goldEdge
            : (isDark ? AppColors.borderDark : AppColors.borderLight),
        padding: EdgeInsets.zero,
        child: InkWell(
          key: ValueKey<String>('translation-bundle-option-${bundle.code}'),
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Row(
              children: <Widget>[
                Icon(
                  isActive
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: isActive ? ink : secondary,
                ),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        bundle.label,
                        textDirection: TextDirection.ltr,
                        style: theme.textTheme.titleMedium
                            ?.merge(AppText.latin)
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '${bundle.nameAr} · ${bundle.nameEn}',
                        style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                      ),
                    ],
                  ),
                ),
                if (isActive) ...<Widget>[
                  const SizedBox(width: AppSpacing.s),
                  Text(
                    _activeLabel,
                    style: theme.textTheme.bodySmall?.copyWith(color: ink),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
