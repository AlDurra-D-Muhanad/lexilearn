import 'package:flutter/material.dart';
import 'package:lexilearn/data/pack_dao.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/my_favourites_pack.dart';
import 'package:lexilearn/ui/packs/packs_controller.dart';
import 'package:lexilearn/ui/settings/app_settings_controller.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/translation/translation_bundles_screen.dart';
import 'package:provider/provider.dart';

/// The chrome, in Arabic — the app is RTL end to end.
const String _title = 'الإعدادات';
const String _appearanceHeading = 'المظهر';
const String _themeSystem = 'حسب النظام';
const String _themeLight = 'فاتح';
const String _themeDark = 'داكن';
const String _packsHeading = 'الحزم';
const String _translationHeading = 'حِزم الترجمة';
const String _translationSubtitle = 'نزّل لغات إضافية للترجمة دون إنترنت';
const String _backupHeading = 'النسخ الاحتياطي';
const String _bundledChip = 'مدمجة';
const String _importPack = 'استيراد حزمة';
const String _exportBackup = 'تصدير نسخة احتياطية';
const String _restoreBackup = 'استعادة نسخة احتياطية';
const String _delete = 'حذف';
const String _deleteTooltip = 'حذف الحزمة';
const String _deleteTitle = 'حذف الحزمة؟';
const String _deleteBody =
    'سيؤدي هذا إلى حذف مفرداتها وكل ما سُجّل عنها من تقدّم، ولا يمكن التراجع.';
const String _activePack = 'الحزمة الحالية';
const String _wordUnit = 'كلمة';
const String _cancel = 'إلغاء';
const String _busy = 'جارٍ التنفيذ…';
const String _nothingHere = 'لا توجد حزم بعد.';
const String _selectedPackNotice = 'تم اختيار الحزمة النشطة.';

/// The settings screen, reached from the More page.
///
/// **The theme choice and the pack management that used to sit in the removed
/// three-dot menu and on the old More page now live here.** The More page is a
/// short hub; everything that changes the app is behind this one pushed route,
/// in two sections:
///
/// 1. `المظهر` — a three-way controlled choice: follow the system, light, dark.
///    The choice is written to SQLite through [AppSettingsController] and
///    repaints the app immediately.
/// 2. `الحزم` — the installed packs (tap a row to make it active; bundled,
///    derived and the user's own dictionary cannot be deleted), the three file
///    actions (import a pack, export a backup, restore a backup) and their
///    result notice.
///
/// **A pushed route, and back pops it normally.** The delete confirmation is a
/// layer inside this screen's own tree; while it is open, back cancels the
/// confirmation rather than dismissing the route beneath it.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.packKey,
    required this.onPackSelected,
  });

  /// The pack the app is scoped to when this screen opens.
  ///
  /// The screen keeps its own copy of the active key for the row marker, so a
  /// selection made here repaints the marker immediately even though the shell
  /// under the pushed route is what actually holds the active pack. Bound by
  /// [didUpdateWidget] if the shell ever rebuilds this route with a new key.
  final String packKey;

  /// Switches the app's active pack.
  final ValueChanged<String> onPackSelected;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// The pack list and the file actions.
  ///
  /// Read from the tree when a test has provided one and created here when
  /// nothing has — the same two-path shape `StatsScreen` uses for its own
  /// controller, so a test can inject a `pickJsonFile` it controls and no file
  /// dialog is ever involved.
  late final PacksController _packs;

  /// True when this state created [_packs] and so owns its lifetime.
  bool _ownsPacks = false;

  /// The active key as this screen draws it. See [SettingsScreen.packKey].
  late String _activePackKey = widget.packKey;

  /// What the open confirmation is asking about, or null when nothing is open.
  _Confirmation? _confirmation;

  /// What just happened, in words: a selection or a deletion.
  ///
  /// The controller's own [PacksController.message] and [PacksController.error]
  /// report the file actions; this line is this screen's own confirmation of an
  /// action that did not go through the file picker.
  String? _notice;

  @override
  void initState() {
    super.initState();
    _packs = _resolvePacks();
    // The active pack can disappear under this screen — a delete, or a backup
    // restore that replaces the whole list — so reconcile the marker (and the
    // shell's active pack, through the callback) whenever the list changes.
    _packs.addListener(_onPacksChanged);
    _packs.load();
  }

  PacksController _resolvePacks() {
    final provided = context.read<PacksController?>();
    if (provided != null) return provided;
    _ownsPacks = true;
    return PacksController(repository: context.read<VocabRepository>());
  }

  @override
  void didUpdateWidget(SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packKey != widget.packKey) {
      _activePackKey = widget.packKey;
    }
  }

  @override
  void dispose() {
    _packs.removeListener(_onPacksChanged);
    // Only what this state made. A controller handed in by a test outlives the
    // widget, and disposing it here would tear down the caller's own fixture.
    if (_ownsPacks) _packs.dispose();
    super.dispose();
  }

  /// Keeps the active pack pointing at a pack that still exists.
  ///
  /// **Only after the list has answered at least once.** Before that the
  /// controller's empty list means "not read yet", and treating it as "no packs"
  /// would clear the shell's valid active key on every visit. A failed read also
  /// leaves [PacksController.hasLoaded] false, so it cannot clobber the marker
  /// either.
  ///
  /// When the active key is gone, the first pack takes over (the same order
  /// `PackDao.listPacks` defines and the shell starts from); when no packs
  /// remain, the key is cleared so the destinations show their empty state
  /// instead of querying a missing pack. Both are reported through
  /// [SettingsScreen.onPackSelected] because the shell, not this pushed route,
  /// owns the app-wide active pack.
  void _onPacksChanged() {
    if (!mounted || !_packs.hasLoaded) return;
    final packs = _packs.packs;
    if (packs.any((pack) => pack.packKey == _activePackKey)) return;
    final fallback = packs.isEmpty ? '' : packs.first.packKey;
    if (fallback == _activePackKey) return;
    setState(() => _activePackKey = fallback);
    widget.onPackSelected(fallback);
  }

  /// Closes the confirmation without acting.
  void _cancel() => setState(() => _confirmation = null);

  /// Closes the confirmation and then deletes the pack it asked about.
  Future<void> _confirmDelete(_Confirmation confirmation) async {
    _cancel();
    final pack = confirmation.pack;
    await _packs.deletePack(pack.packKey);
    if (!mounted) return;
    // The success sentence is only written when the delete actually reported
    // success; a failed delete leaves the controller's own error standing.
    setState(() {
      _notice =
          _packs.error == null ? 'تم حذف «${pack.title}».' : null;
    });
  }

  void _selectPack(String packKey) {
    if (packKey == _activePackKey) return;
    setState(() {
      _activePackKey = packKey;
      _notice = _selectedPackNotice;
    });
    widget.onPackSelected(packKey);
  }

  /// Clears this screen's own notice whenever a file action starts, so a stale
  /// "selected" or "deleted" line does not sit next to a fresh outcome.
  void _beginFileAction() {
    if (_notice != null) setState(() => _notice = null);
  }

  /// Restores a backup from the picker and reloads the theme it carried.
  Future<void> _restore() async {
    _beginFileAction();
    await _packs.restoreFromPicker();
    if (!mounted || _packs.error != null) return;
    // A backup carries the theme too. Reload after a successful restore so the
    // app repaints with the restored theme (or returns to system when the
    // backup carried none) without a restart.
    await context.read<AppSettingsController>().load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final settings = context.watch<AppSettingsController>();

    return PopScope<void>(
      canPop: _confirmation == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_confirmation != null) _cancel();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text(_title),
          // The header sits on the background rather than on a raised surface,
          // matching every other screen in the app.
          backgroundColor:
              isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
          surfaceTintColor: Colors.transparent,
        ),
        body: SafeArea(
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: _packs,
                  builder: (context, _) {
                    final busy = _packs.isBusy;
                    return SingleChildScrollView(
                      padding: const EdgeInsets.all(AppSpacing.m),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          _ThemeSection(settings: settings),
                          const SizedBox(height: AppSpacing.l),
                          const _TranslationBundlesEntry(),
                          const SizedBox(height: AppSpacing.l),
                          _PacksSection(
                            packs: _packs.packs,
                            activePackKey: _activePackKey,
                            busy: busy,
                            onSelected: _selectPack,
                            onDeleteRequested: (pack) => setState(() {
                              _notice = null;
                              _confirmation = _Confirmation.delete(pack);
                            }),
                          ),
                          const SizedBox(height: AppSpacing.l),
                          _BackupSection(
                            busy: busy,
                            message: _packs.message,
                            error: _packs.error,
                            notice: _notice,
                            onImport: () async {
                              _beginFileAction();
                              await _packs.importFromPicker();
                            },
                            onExport: () async {
                              _beginFileAction();
                              await _packs.exportBackup();
                            },
                            onRestore: _restore,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              if (_confirmation != null)
                Positioned.fill(
                  child: _ConfirmLayer(
                    confirmation: _confirmation!,
                    onCancel: _cancel,
                    onConfirm: _confirmDelete,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What an open confirmation is asking about.
@immutable
class _Confirmation {
  const _Confirmation.delete(this.pack)
      : title = _deleteTitle,
        body = _deleteBody,
        confirmLabel = _delete;

  final PackSummary pack;
  final String title;
  final String body;
  final String confirmLabel;
}

/// The theme choice: three segments, one always selected.
///
/// **Not a flip.** A toggle cannot express "go back to following the system",
/// and [ThemeMode.system] is a real option rather than the absence of one. The
/// selected segment is filled with the brand gold and carries its dark ink;
/// the gold is a fill, never text on a light surface.
class _ThemeSection extends StatelessWidget {
  const _ThemeSection({required this.settings});

  final AppSettingsController settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(_appearanceHeading, style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpacing.s),
        AppSurface(
          padding: EdgeInsets.zero,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Row(
            children: <Widget>[
              for (final mode in ThemeMode.values)
                Expanded(
                  child: _ThemeSegment(
                    mode: mode,
                    selected: settings.mode == mode,
                    onTap: () => settings.setMode(mode).ignore(),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One segment of the theme control.
class _ThemeSegment extends StatelessWidget {
  const _ThemeSegment({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final ThemeMode mode;
  final bool selected;
  final VoidCallback onTap;

  String get _label => switch (mode) {
        ThemeMode.system => _themeSystem,
        ThemeMode.light => _themeLight,
        ThemeMode.dark => _themeDark,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colour = selected
        ? AppColors.onGold
        : (isDark ? AppColors.textDark : AppColors.textLight);

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: _label,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xs),
        // The selected fill is painted *under* the ink, and a `Material`
        // above the fill carries the pressed wash over it — a bare `InkWell`
        // directly inside a coloured `AnimatedContainer` paints its ink on
        // the outer surface, underneath the gold, so the press would vanish on
        // the selected segment. The shape clips the wash to the pill.
        child: AnimatedContainer(
          duration: AppDurations.fast,
          height: 44,
          decoration: BoxDecoration(
            color: selected ? AppColors.gold : null,
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Material(
            type: MaterialType.transparency,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey<String>('theme-option-${mode.name}'),
              onTap: onTap,
              customBorder: const StadiumBorder(),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (selected) ...<Widget>[
                        const Icon(
                          Icons.check_circle,
                          size: 16,
                          color: AppColors.onGold,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                      ],
                      Text(
                        _label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colour,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The door to [TranslationBundlesScreen], where the user downloads and
/// removes the offline translation languages.
///
/// It sits above the study packs because it belongs to the translator, not to
/// the vocabulary decks: the Home pill's sheet lists only the bundles installed
/// here and sends the user to this screen for the rest.
class _TranslationBundlesEntry extends StatelessWidget {
  const _TranslationBundlesEntry();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(_translationHeading, style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpacing.s),
        AppSurface(
          padding: EdgeInsets.zero,
          child: InkWell(
            key: const ValueKey<String>('settings-translation-bundles'),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const TranslationBundlesScreen(),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.m),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.translate_rounded,
                    color: AppColors.accentInk(isDark),
                  ),
                  const SizedBox(width: AppSpacing.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _translationHeading,
                          style: theme.textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _translationSubtitle,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: secondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Icon(
                    Icons.chevron_left_rounded,
                    color: secondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The installed packs, the active one marked and an imported one deletable.
class _PacksSection extends StatelessWidget {
  const _PacksSection({
    required this.packs,
    required this.activePackKey,
    required this.busy,
    required this.onSelected,
    required this.onDeleteRequested,
  });

  final List<PackSummary> packs;
  final String activePackKey;
  final bool busy;
  final ValueChanged<String> onSelected;
  final ValueChanged<PackSummary> onDeleteRequested;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.brightness == Brightness.dark
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(_packsHeading, style: theme.textTheme.titleMedium),
            ),
            if (busy)
              Text(
                _busy,
                style: theme.textTheme.bodySmall?.copyWith(color: secondary),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.s),
        if (packs.isEmpty)
          // Not a spinner and not a zero. "No packs yet" and "reading the packs"
          // are different facts, and neither is an empty card.
          Text(
            _nothingHere,
            style: theme.textTheme.bodySmall?.copyWith(color: secondary),
          )
        else
          for (final pack in packs) ...<Widget>[
            _PackRow(
              pack: pack,
              isActive: pack.packKey == activePackKey,
              busy: busy,
              onSelected: onSelected,
              onDeleteRequested: onDeleteRequested,
            ),
            const SizedBox(height: AppSpacing.s),
          ],
      ],
    );
  }
}

/// One pack: its name, its size, its language pair, and whether it is active.
///
/// The `InkWell` fills the whole row apart from the delete button and owns the
/// row's padding, so the pressed wash covers the entire tappable area rather
/// than only the text column inside a padded surface.
class _PackRow extends StatelessWidget {
  const _PackRow({
    required this.pack,
    required this.isActive,
    required this.busy,
    required this.onSelected,
    required this.onDeleteRequested,
  });

  final PackSummary pack;
  final bool isActive;
  final bool busy;
  final ValueChanged<String> onSelected;
  final ValueChanged<PackSummary> onDeleteRequested;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final ink = AppColors.accentInk(isDark);
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final arabic = _writesArabic(pack.title);

    return Semantics(
      container: true,
      button: true,
      selected: isActive,
      label: pack.title,
      child: AppSurface(
        padding: EdgeInsets.zero,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: InkWell(
                onTap: busy ? null : () => onSelected(pack.packKey),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.m),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        pack.title,
                        // A pack's name is free text from a file the user chose,
                        // so its direction is a fact about the file rather than
                        // something this screen can assume. Latin names Inter
                        // explicitly; Arabic keeps the ambient family.
                        textDirection: arabic ? null : TextDirection.ltr,
                        style: arabic
                            ? theme.textTheme.titleMedium
                            : theme.textTheme.titleMedium?.merge(AppText.latin),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '${pack.entryCount} $_wordUnit',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: secondary),
                      ),
                      Text(
                        // A Latin run: two language codes and an arrow, which
                        // an RTL paragraph would reorder.
                        '${pack.sourceLanguage} → ${pack.targetLanguage}',
                        textDirection: TextDirection.ltr,
                        style: AppText.latin.copyWith(
                          fontSize: AppText.caption,
                          color: secondary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      if (isActive)
                        Row(
                          children: <Widget>[
                            Icon(Icons.check_circle, size: 14, color: ink),
                            const SizedBox(width: AppSpacing.xs),
                            Text(
                              _activePack,
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: ink),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            // A bundled pack cannot be deleted: the app seeds it on first
            // launch and re-seeds it on the next start, so a control here would
            // promise a change the next launch silently undoes. The chip says
            // so in words instead of leaving the user to wonder.
            //
            // The derived "My Favourites" pack cannot be deleted either: it has
            // no rows on the device at all, it is computed from the words the
            // user saved. It gets its own chip rather than calling it bundled.
            //
            // The user's own dictionary must not be deletable from here either:
            // its words are the user's own, and the way to empty it is to
            // delete the words themselves, one confirmed deletion at a time.
            if (pack.packKey == myFavouritesPackKey)
              const Padding(
                padding: EdgeInsetsDirectional.only(end: AppSpacing.m),
                child: _FavouritesChip(),
              )
            else if (pack.packKey == customDictionaryPackKey)
              const Padding(
                padding: EdgeInsetsDirectional.only(end: AppSpacing.m),
                child: _CustomChip(),
              )
            else if (pack.isBundled)
              const Padding(
                padding: EdgeInsetsDirectional.only(end: AppSpacing.m),
                child: _BundledChip(),
              )
            else
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  end: AppSpacing.s,
                  start: AppSpacing.xs,
                ),
                child: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: _deleteTooltip,
                  onPressed:
                      busy ? null : () => onDeleteRequested(pack),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether [value] carries an Arabic letter.
///
/// U+0600–U+06FF covers the Arabic block, including the marks a pasted name may
/// carry; U+0750–U+077F and U+08A0–U+08FF (Arabic Supplement and Extended-A)
/// are included so a name in either cannot be mis-read as a Latin one and
/// refaced.
bool _writesArabic(String value) => value.runes.any(
      (rune) => (rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F) ||
          (rune >= 0x08A0 && rune <= 0x08FF),
    );

class _BundledChip extends StatelessWidget {
  const _BundledChip();

  @override
  Widget build(BuildContext context) => const Chip(
        label: Text(_bundledChip),
        elevation: 0,
        visualDensity: VisualDensity.compact,
      );
}

/// The chip on the derived "My Favourites" pack's row.
class _FavouritesChip extends StatelessWidget {
  const _FavouritesChip();

  @override
  Widget build(BuildContext context) => const Chip(
        label: Text(myFavouritesPackChip),
        elevation: 0,
        visualDensity: VisualDensity.compact,
      );
}

/// The chip on the user's own dictionary's row.
class _CustomChip extends StatelessWidget {
  const _CustomChip();

  @override
  Widget build(BuildContext context) => const Chip(
        label: Text(customDictionaryChip),
        elevation: 0,
        visualDensity: VisualDensity.compact,
      );
}

/// Import a pack, export a backup, restore a backup — and say what happened.
class _BackupSection extends StatelessWidget {
  const _BackupSection({
    required this.busy,
    required this.message,
    required this.error,
    required this.notice,
    required this.onImport,
    required this.onExport,
    required this.onRestore,
  });

  final bool busy;
  final String? message;
  final Object? error;
  final String? notice;
  final Future<void> Function() onImport;
  final Future<void> Function() onExport;
  final Future<void> Function() onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(_backupHeading, style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpacing.s),
        // A line, not a spinner: an indeterminate `CircularProgressIndicator`
        // schedules frames forever, so `pumpAndSettle` never returns while one
        // is on screen.
        if (busy) ...<Widget>[
          Text(
            _busy,
            style: theme.textTheme.bodySmall?.copyWith(color: secondary),
          ),
          const SizedBox(height: AppSpacing.s),
        ],
        // `elevation: 0` on both: Material's M3 default of 1 reintroduces the
        // black keyline that `AppSurface` exists to avoid, and neither the
        // theme's `cardTheme` nor `elevatedButtonTheme` covers these two.
        FilledButton.icon(
          onPressed: busy ? null : onImport,
          icon: const Icon(Icons.file_upload_outlined),
          label: const Text(_importPack),
          style: FilledButton.styleFrom(
            elevation: 0,
            shape: const StadiumBorder(),
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        OutlinedButton.icon(
          onPressed: busy ? null : onExport,
          icon: const Icon(Icons.ios_share),
          label: const Text(_exportBackup),
          style: OutlinedButton.styleFrom(
            elevation: 0,
            shape: const StadiumBorder(),
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        OutlinedButton.icon(
          onPressed: busy ? null : onRestore,
          icon: const Icon(Icons.settings_backup_restore),
          label: const Text(_restoreBackup),
          style: OutlinedButton.styleFrom(
            elevation: 0,
            shape: const StadiumBorder(),
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.s),
            child: Text(
              '$error',
              style: theme.textTheme.bodySmall?.copyWith(
                color: isDark ? AppColors.errorDark : AppColors.errorLight,
              ),
            ),
          ),
        // Two lines, kept apart: one says what failed and one says what worked,
        // and collapsing them would mean a success could hide a failure that
        // came before it.
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              message!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: isDark
                    ? AppColors.successDark
                    : AppColors.successLight,
              ),
            ),
          ),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(notice!, style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

/// The two-step delete confirmation.
///
/// Part of this screen's tree, not a route, so the screen underneath stays
/// present and the back button cancels the confirmation instead of popping the
/// route.
class _ConfirmLayer extends StatelessWidget {
  const _ConfirmLayer({
    required this.confirmation,
    required this.onCancel,
    required this.onConfirm,
  });

  final _Confirmation confirmation;
  final VoidCallback onCancel;
  final Future<void> Function(_Confirmation) onConfirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final error = isDark ? AppColors.errorDark : AppColors.errorLight;
    final onError = isDark ? AppColors.backgroundDark : AppColors.surfaceLight;

    return Stack(
      children: <Widget>[
        const ModalBarrier(dismissible: false),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.l),
            child: AppSurface(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(confirmation.title, style: theme.textTheme.titleLarge),
                  const SizedBox(height: AppSpacing.s),
                  Text(confirmation.body, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: AppSpacing.l),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextButton(
                          onPressed: onCancel,
                          child: const Text(_cancel),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => onConfirm(confirmation),
                          style: FilledButton.styleFrom(
                            backgroundColor: error,
                            foregroundColor: onError,
                            shape: const StadiumBorder(),
                          ),
                          child: Text(confirmation.confirmLabel),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
