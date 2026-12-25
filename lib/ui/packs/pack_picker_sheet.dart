import 'package:flutter/material.dart';
import 'package:lexilearn/data/pack_dao.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';

/// Opens the pack list and returns the key the user picked, or null when the
/// sheet was dismissed without choosing.
///
/// **A sheet rather than a dropdown anchored to the pill.** The pill sits in
/// the Home header and has to shrink for a long pack name; a dropdown would
/// have to inherit that cramped width and would clip the names it exists to
/// show. A sheet gets the screen's width, scrolls once more than a handful of
/// packs are installed, and still reads as one choice from the pill that opened
/// it.
Future<String?> showPackPickerSheet({
  required BuildContext context,
  required VocabRepository repository,
  required String activePackKey,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor:
        isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.lg)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (BuildContext context) => _PackPickerSheet(
      repository: repository,
      activePackKey: activePackKey,
    ),
  );
}

const String _title = 'اختر الحزمة';
const String _closeTooltip = 'إغلاق';
const String _loading = 'جارٍ تحميل الحزم…';
const String _loadFailed = 'تعذّر قراءة قائمة الحزم.';
const String _retryLabel = 'إعادة المحاولة';
const String _empty = 'لا توجد حزم مثبتة بعد.';
const String _activePack = 'الحزمة الحالية';
const String _wordUnit = 'كلمة';

class _PackPickerSheet extends StatefulWidget {
  const _PackPickerSheet({
    required this.repository,
    required this.activePackKey,
  });

  final VocabRepository repository;
  final String activePackKey;

  @override
  State<_PackPickerSheet> createState() => _PackPickerSheetState();
}

class _PackPickerSheetState extends State<_PackPickerSheet> {
  late Future<List<PackSummary>> _packs;

  @override
  void initState() {
    super.initState();
    _packs = widget.repository.packs();
  }

  void _retry() {
    setState(() => _packs = widget.repository.packs());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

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
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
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
            child: FutureBuilder<List<PackSummary>>(
              future: _packs,
              builder: (
                BuildContext context,
                AsyncSnapshot<List<PackSummary>> snapshot,
              ) {
                if (snapshot.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(AppSpacing.l),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          _loadFailed,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: secondary),
                        ),
                        const SizedBox(height: AppSpacing.m),
                        OutlinedButton(
                          onPressed: _retry,
                          child: const Text(_retryLabel),
                        ),
                      ],
                    ),
                  );
                }
                final packs = snapshot.data;
                if (packs == null) {
                  return Padding(
                    padding: const EdgeInsets.all(AppSpacing.l),
                    child: Text(
                      _loading,
                      textAlign: TextAlign.center,
                      style:
                          theme.textTheme.bodyMedium?.copyWith(color: secondary),
                    ),
                  );
                }
                if (packs.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(AppSpacing.l),
                    child: Text(
                      _empty,
                      textAlign: TextAlign.center,
                      style:
                          theme.textTheme.bodyMedium?.copyWith(color: secondary),
                    ),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.m,
                    AppSpacing.s,
                    AppSpacing.m,
                    AppSpacing.l,
                  ),
                  itemCount: packs.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.s),
                  itemBuilder: (BuildContext context, int index) {
                    final pack = packs[index];
                    return _PackOption(
                      pack: pack,
                      isActive: pack.packKey == widget.activePackKey,
                      onTap: () => Navigator.of(context).pop(pack.packKey),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// One pack in the picker: name, word count, and whether it is active.
class _PackOption extends StatelessWidget {
  const _PackOption({
    required this.pack,
    required this.isActive,
    required this.onTap,
  });

  final PackSummary pack;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final ink = AppColors.accentInk(isDark);
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final isArabic = _writesArabic(pack.title);
    final radius = BorderRadius.circular(AppRadii.md);

    return Semantics(
      container: true,
      button: true,
      selected: isActive,
      label: pack.title,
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
          key: ValueKey<String>('pack-option-${pack.packKey}'),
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
                        pack.title,
                        textDirection:
                            isArabic ? null : TextDirection.ltr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: isArabic
                            ? theme.textTheme.titleMedium
                            : theme.textTheme.titleMedium?.merge(AppText.latin),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        children: <Widget>[
                          Text(
                            '${pack.entryCount} $_wordUnit',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: secondary),
                          ),
                          if (isActive) ...<Widget>[
                            const SizedBox(width: AppSpacing.s),
                            Text(
                              _activePack,
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: ink),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether [value] carries an Arabic letter.
///
/// The same blocks the app's other screens use, so an Arabic pack name keeps
/// the ambient family and direction and a Latin one asks for Inter explicitly.
bool _writesArabic(String value) => value.runes.any(
      (rune) =>
          (rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F) ||
          (rune >= 0x08A0 && rune <= 0x08FF),
    );
