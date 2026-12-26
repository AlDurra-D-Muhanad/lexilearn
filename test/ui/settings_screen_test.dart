import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/backup_codec.dart';
import 'package:lexilearn/domain/backup_document.dart';
import 'package:lexilearn/domain/custom_dictionary.dart';
import 'package:lexilearn/domain/pack_codec.dart';
import 'package:lexilearn/domain/quiz_session_result.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/domain/word_progress.dart';
import 'package:lexilearn/ui/more/more_screen.dart';
import 'package:lexilearn/ui/packs/packs_controller.dart';
import 'package:lexilearn/ui/settings/app_settings_controller.dart';
import 'package:lexilearn/ui/settings/settings_screen.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../helpers/test_env.dart';

/// The chrome, as `lib/ui/settings/settings_screen.dart` spells it.
const _title = 'الإعدادات';
const _appearanceHeading = 'المظهر';
const _packsHeading = 'الحزم';
const _backupHeading = 'النسخ الاحتياطي';
const _bundledChip = 'مدمجة';
const _importPack = 'استيراد حزمة';
const _exportBackup = 'تصدير نسخة احتياطية';
const _restoreBackup = 'استعادة نسخة احتياطية';
const _delete = 'حذف';
const _deleteTitle = 'حذف الحزمة؟';
const _activePack = 'الحزمة الحالية';
const _cancel = 'إلغاء';
const _busy = 'جارٍ التنفيذ…';
const _noPacks = 'لا توجد حزم بعد.';

/// The pack the fixtures seed as a bundled pack.
const _bundled = VocabPack(
  schemaVersion: 1,
  packId: 'en_ar',
  title: 'English to Arabic',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'fever-1', term: 'fever', translations: <String>['حمى']),
  ],
);

/// A second pack, imported by a test, with an Arabic name.
///
/// Arabic on purpose: the row picks its text direction from the string's own
/// codepoints, so only a pack named in Arabic proves that half of the rule.
const _imported = VocabPack(
  schemaVersion: 1,
  packId: 'en_ar_2',
  title: 'حزمة مستوردة',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'lantern-1', term: 'lantern', translations: <String>['فانوس']),
  ],
);

/// A third pack, imported by a test to grow the list without touching the
/// active row.
const _third = VocabPack(
  schemaVersion: 1,
  packId: 'en_ar_3',
  title: 'حزمة ثالثة',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'mirror-1', term: 'mirror', translations: <String>['مرآة']),
  ],
);

/// A pack that only exists in a backup fixture, so restoring it removes every
/// pack a test installed beforehand.
const _restored = VocabPack(
  schemaVersion: 1,
  packId: 'restored_pack',
  title: 'حزمة مستعادة',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'r-1', term: 'restored', translations: <String>['مستعاد']),
  ],
);

/// A backup JSON carrying [packs] and [settings].
String _backupJson(
  List<VocabPack> packs, {
  Map<String, String> settings = const <String, String>{},
}) =>
    BackupCodec.encode(BackupDocument(
      exportedAt: DateTime.utc(2026, 10, 14, 12),
      packs: packs,
      progress: const <WordProgress>[],
      sessions: const <QuizSessionResult>[],
      settings: settings,
    ));

/// Everything inside the Settings screen and nothing outside it.
Finder inSettings(String text) =>
    find.descendant(of: find.byType(SettingsScreen), matching: find.text(text));

/// Anything inside the Settings screen carrying [fragment].
Finder inSettingsContaining(String fragment) => find.descendant(
      of: find.byType(SettingsScreen),
      matching: find.textContaining(fragment),
    );

/// A tap, then enough real turns of the event loop for what it triggered.
///
/// **`ensureVisible` first, because the settings page can be long.**
/// `ensureVisible` on the `SingleChildScrollView` works for every row because
/// the page builds all of its children up front.
///
/// **Three turns, not one**, because most actions on this page are two SQLite
/// round trips: the write, then the `load()` behind it. One turn covers one
/// round trip and not reliably two; the bounded loop decides nothing — every
/// assertion after it is what decides pass or fail.
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  for (var turn = 0; turn < 3; turn++) {
    await settleDatabase(tester);
  }
}

/// Confirms the open delete dialog and waits the same way [_tap] does.
Future<void> _confirmDelete(WidgetTester tester) =>
    _tap(tester, find.widgetWithText(FilledButton, _delete));

/// Writes to the database from inside a `testWidgets` body, before mounting.
Future<T?> _seed<T>(WidgetTester tester, Future<T> Function() read) =>
    tester.runAsync(read);

/// Mounts `SettingsScreen` the way the app does — brand theme, RTL direction —
/// with an injected `PacksController` so no file dialog is ever involved.
Future<void> _pumpSettings(
  WidgetTester tester,
  VocabRepository repository, {
  String packKey = 'en_ar',
  PickJsonFile? pickJsonFile,
  Brightness brightness = Brightness.light,
  PacksController? controller,
  AppSettingsController? settings,
  ValueChanged<String>? onPackSelected,
}) async {
  final packs = controller ??
      PacksController(
        repository: repository,
        pickJsonFile: pickJsonFile ?? () async => null,
      );
  if (controller == null) addTearDown(packs.dispose);
  await tester.pumpWidget(
    _SettingsApp(
      repository: repository,
      packs: packs,
      packKey: packKey,
      brightness: brightness,
      settings: settings ?? createAppSettings(repository),
      onPackSelected: onPackSelected,
    ),
  );
  await settleDatabase(tester);
}

class _SettingsApp extends StatefulWidget {
  const _SettingsApp({
    required this.repository,
    required this.packs,
    required this.packKey,
    required this.brightness,
    required this.settings,
    this.onPackSelected,
  });

  final VocabRepository repository;
  final PacksController packs;
  final String packKey;
  final Brightness brightness;
  final AppSettingsController settings;

  /// Optional observer for a row tap, beside the stand-in's own active-pack
  /// update. The real `HomeShell` does both: it records the choice and hands
  /// the new key down, which is what draws the row's «الحزمة الحالية» marker.
  final ValueChanged<String>? onPackSelected;

  @override
  State<_SettingsApp> createState() => _SettingsAppState();
}

class _SettingsAppState extends State<_SettingsApp> {
  late String _packKey = widget.packKey;

  @override
  void didUpdateWidget(_SettingsApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packKey != widget.packKey) _packKey = widget.packKey;
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: <SingleChildWidget>[
        Provider<VocabRepository>.value(value: widget.repository),
        ChangeNotifierProvider<PacksController>.value(value: widget.packs),
        ...appSeamProviders(settings: widget.settings),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: widget.brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light,
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: SettingsScreen(
          packKey: _packKey,
          onPackSelected: (key) {
            setState(() => _packKey = key);
            widget.onPackSelected?.call(key);
          },
        ),
      ),
    );
  }
}

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create();
    await harness.repository.seedBundledPack(PackCodec.encodePack(_bundled));
  });

  tearDown(() async {
    await harness.dispose();
  });

  Future<void> installImportedPack(WidgetTester tester) => _seed(
        tester,
        () => harness.repository
            .importPack(PackCodec.encodePack(_imported)),
      );

  group('the page itself', () {
    testWidgets('lays out appearance, packs and backup in that order',
        (tester) async {
      await _pumpSettings(tester, harness.repository);

      expect(inSettings(_title), findsOneWidget);
      final appearance = tester.getTopLeft(inSettings(_appearanceHeading)).dy;
      final packs = tester.getTopLeft(inSettings(_packsHeading)).dy;
      final backup = tester.getTopLeft(inSettings(_backupHeading)).dy;

      expect(appearance, lessThan(packs));
      expect(packs, lessThan(backup));
    });

    testWidgets('names the active pack once and marks it, with its chip',
        (tester) async {
      await _pumpSettings(tester, harness.repository);

      expect(inSettings('English to Arabic'), findsOneWidget,
          reason: 'the pack is named by its own row and by nothing else');
      expect(inSettings('en_ar'), findsNothing,
          reason: 'a pack key is an identifier and must not reach the user');
      expect(inSettings(_activePack), findsOneWidget);
      expect(inSettings(_bundledChip), findsOneWidget);
    });

    testWidgets('every card is an AppSurface and nothing is a bare Card',
        (tester) async {
      await _pumpSettings(tester, harness.repository);

      expect(
        find.descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(AppSurface)),
        findsNWidgets(3),
        reason: 'the theme selector, the translation bundles entry and the '
            'single pack row',
      );
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('shows no spinner while it reads, because a spinner never settles',
        (tester) async {
      final packs = PacksController(
        repository: harness.repository,
        pickJsonFile: () async => null,
      );
      addTearDown(packs.dispose);
      await tester.pumpWidget(
        _SettingsApp(
          repository: harness.repository,
          packs: packs,
          packKey: 'en_ar',
          brightness: Brightness.light,
          settings: createAppSettings(harness.repository),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);

      // Settle after the assertions: the read fired from `initState` is still
      // in flight and the binding reports an outstanding timer if the body ends
      // without it.
      await settleDatabase(tester);
      expect(inSettings(_title), findsOneWidget);
    });

    testWidgets('no button or chip on this page paints an elevation shadow',
        (tester) async {
      // The resolved style and the built `Material`, not just the source text:
      // a Material default of 1 is what the test rasteriser strokes as an
      // opaque black keyline. See the old More screen test for the same two
      // layers — this is the same rule carried to the screen that now owns the
      // file actions.
      await _pumpSettings(tester, harness.repository);

      const resting = <WidgetState>{};
      const hovering = <WidgetState>{WidgetState.hovered};
      const pressed = <WidgetState>{WidgetState.pressed};

      Future<void> expectNoElevation(Finder finder, String what) async {
        final button = tester.widget<ButtonStyleButton>(finder);
        final material = tester.widget<Material>(
          find.descendant(of: finder, matching: find.byType(Material)).first,
        );
        for (final entry in <String, Set<WidgetState>>{
          'resting': resting,
          'hovered': hovering,
          'pressed': pressed,
        }.entries) {
          expect(
            button.style?.elevation?.resolve(entry.value),
            0.0,
            reason: '$what declares an elevation in its ${entry.key} state',
          );
        }
        expect(material.elevation, 0.0,
            reason: '$what paints a Material at elevation '
                '${material.elevation}, which is a keyline');
      }

      await expectNoElevation(
        find.widgetWithText(FilledButton, _importPack),
        'the import button',
      );
      await expectNoElevation(
        find.widgetWithText(OutlinedButton, _exportBackup),
        'the export button',
      );
      await expectNoElevation(
        find.widgetWithText(OutlinedButton, _restoreBackup),
        'the restore button',
      );

      final chip = tester.widget<Chip>(
        find.ancestor(of: inSettings(_bundledChip), matching: find.byType(Chip))
            .first,
      );
      expect(chip.elevation, 0.0, reason: 'the bundled chip rests raised');

      expect(tester.takeException(), isNull);
    });

    testWidgets('backup actions take accent ink, not raw gold on light',
        (tester) async {
      // The theme's default outlined label is `colorScheme.primary`, which is
      // the brand gold; on the light page that rendered as 1.95 : 1 text.
      for (final brightness in Brightness.values) {
        await _pumpSettings(tester, harness.repository,
            brightness: brightness);
        final isDark = brightness == Brightness.dark;
        for (final label in <String>[_exportBackup, _restoreBackup]) {
          final finder = find.text(label);
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          final colour =
              DefaultTextStyle.of(tester.element(finder)).style.color;
          expect(colour, AppColors.accentInk(isDark),
              reason: '«$label» in $brightness');
          if (!isDark) {
            expect(colour, isNot(AppColors.gold),
                reason: 'gold is never ink on a light surface');
          }
        }
      }
    });

    testWidgets('the dark theme reaches the dark tokens', (tester) async {
      await _pumpSettings(tester, harness.repository,
          brightness: Brightness.dark);

      final selected = tester.widget<Text>(inSettings('حسب النظام'));
      expect(selected.style?.color, AppColors.onGold,
          reason: 'the selected segment is gold fill with its dark ink');

      final active = tester.widget<Text>(inSettings(_activePack));
      expect(active.style?.color, AppColors.accentInk(true));
      expect(tester.takeException(), isNull);
    });
  });

  group('the packs list', () {
    testWidgets('marks the bundled pack undeletable and says so', (tester) async {
      await _pumpSettings(tester, harness.repository);

      expect(inSettings(_bundledChip), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsNothing,
          reason: 'a bundled pack is re-seeded on the next launch');
    });

    testWidgets('shows an imported pack in its own script and offers a delete',
        (tester) async {
      await installImportedPack(tester);
      await _pumpSettings(tester, harness.repository);

      expect(inSettings('حزمة مستوردة'), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      // The active pack is named **once**, by its own row, and the key is not
      // named at all: `en_ar` is an identifier, not a name.
      expect(inSettings('English to Arabic'), findsOneWidget,
          reason: 'the pack is named by its own row and by nothing else');
      expect(inSettings('en_ar'), findsNothing,
          reason: 'a pack key is an identifier and must not reach the user');
      expect(inSettings('en_ar_2'), findsNothing);
      // Arabic keeps the ambient family and the app's direction; a Latin title
      // names Inter and asks for LTR.
      expect(tester.widget<Text>(inSettings('حزمة مستوردة')).textDirection, isNull);
      final latin = inSettings('English to Arabic');
      expect(
        tester.widget<Text>(latin.first).textDirection,
        TextDirection.ltr,
        reason: 'the pack\'s own row',
      );
    });

    testWidgets('the user\'s own dictionary is marked «كلماتك» and has no '
        'delete, while an imported pack still does', (tester) async {
      // **Seeded through the repository, because that is what puts the pack on
      // the device.** `packs()` hides the custom dictionary while it is empty,
      // so a fixture that never called `addCustomWord` would assert nothing.
      await _seed(
        tester,
        () => harness.repository.addCustomWord(
          term: 'serendipity',
          meaning: 'حظ سعيد',
        ),
      );
      await installImportedPack(tester);

      String? chosen;
      await _pumpSettings(
        tester,
        harness.repository,
        onPackSelected: (key) => chosen = key,
      );

      // The row is the stored pack the user's words live in, named with the
      // same string as the Home tile and the landing screen.
      expect(inSettings(customDictionaryTitle), findsOneWidget);
      final customRow = find.ancestor(
        of: inSettings(customDictionaryTitle),
        matching: find.byType(AppSurface),
      );
      expect(customRow, findsOneWidget);
      expect(
        find.descendant(of: customRow, matching: find.byType(Chip)),
        findsOneWidget,
      );
      expect(
        find.descendant(
            of: customRow, matching: find.text(customDictionaryChip)),
        findsOneWidget,
      );
      expect(
        find.descendant(
            of: customRow, matching: find.byIcon(Icons.delete_outline)),
        findsNothing,
        reason: 'the user\'s words are deleted one by one, not as a pack',
      );

      // The imported pack in the same list still offers its delete control, so
      // this is a rule about the custom key rather than a control that has
      // disappeared from the screen.
      final importedRow = find.ancestor(
        of: inSettings('حزمة مستوردة'),
        matching: find.byType(AppSurface),
      );
      expect(importedRow, findsOneWidget);
      expect(
        find.descendant(
            of: importedRow, matching: find.byIcon(Icons.delete_outline)),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.delete_outline), findsOneWidget,
          reason: 'only the imported pack may be deleted from this screen');

      // Selecting it is what makes it the active pack. The stand-in mirrors
      // `HomeShell`: it records the key and hands it back down, which is what
      // moves the «الحزمة الحالية» marker into this row.
      await _tap(tester, inSettings(customDictionaryTitle));
      expect(chosen, customDictionaryPackKey);
      expect(
        find.descendant(of: customRow, matching: find.text(_activePack)),
        findsOneWidget,
      );
    });

    testWidgets('says so in words when there is no pack at all', (tester) async {
      await _seed(tester, () => harness.repository.deletePack('en_ar'));

      await _pumpSettings(tester, harness.repository);

      expect(inSettings(_noPacks), findsOneWidget);
      expect(inSettings(_bundledChip), findsNothing);
    });

    testWidgets('tapping a row reports it, and never the row already active',
        (tester) async {
      await installImportedPack(tester);
      String? chosen;
      await _pumpSettings(
        tester,
        harness.repository,
        onPackSelected: (key) => chosen = key,
      );

      // The row already active reports nothing: it is where the app already is.
      await _tap(tester, inSettings('English to Arabic'));
      expect(chosen, isNull, reason: 'the active pack did not change');

      await _tap(tester, inSettings('حزمة مستوردة'));
      expect(chosen, 'en_ar_2');

      // Picking the active row again is still a no-op rather than a second
      // report of the same key.
      chosen = null;
      await _tap(tester, inSettings('حزمة مستوردة'));
      expect(chosen, isNull, reason: 're-picking the active row reported it');
    });
  });

  group('importing and restoring', () {
    testWidgets('a malformed file says so in words and imports nothing',
        (tester) async {
      await _pumpSettings(
        tester,
        harness.repository,
        pickJsonFile: () async => '{ this is not json',
      );

      await _tap(tester, find.widgetWithText(FilledButton, _importPack));

      // The codec's own sentence, matched on its opening words: the full text
      // ends in a `FormatException` message whose wording is the SDK's.
      expect(inSettingsContaining('This file is not valid JSON'), findsOneWidget);
      expect(inSettings('English to Arabic'), findsOneWidget,
          reason: 'the active pack is named once, not twice');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a valid file is imported and listed', (tester) async {
      await _pumpSettings(
        tester,
        harness.repository,
        pickJsonFile: () async => PackCodec.encodePack(_imported),
      );

      await _tap(tester, find.widgetWithText(FilledButton, _importPack));

      expect(inSettings('حزمة مستوردة'), findsOneWidget);
      expect(inSettingsContaining('تم استيراد'), findsOneWidget);
    });

    testWidgets('backing out of the dialog says nothing was chosen',
        (tester) async {
      await _pumpSettings(tester, harness.repository,
          pickJsonFile: () async => null);

      await _tap(tester, find.widgetWithText(FilledButton, _importPack));

      expect(inSettings('لم تختر ملفاً.'), findsOneWidget);
    });

    testWidgets('importing a backup through the pack action names the other one',
        (tester) async {
      // Both file kinds are `.json`, so a user has no way to tell them apart
      // before handing one over. Each action must refuse the other's shape with
      // a sentence that says what to do instead.
      await _pumpSettings(
        tester,
        harness.repository,
        pickJsonFile: () async => await harness.repository.exportBackupJson(),
      );

      await _tap(tester, find.widgetWithText(FilledButton, _importPack));

      expect(inSettingsContaining('Restore backup'), findsOneWidget);
      expect(inSettings('حزمة مستوردة'), findsNothing,
          reason: 'a backup is not a pack, so importing it imported nothing');
    });

    testWidgets('a backup file is restored through the restore action',
        (tester) async {
      await installImportedPack(tester);
      final backup =
          await _seed(tester, () => harness.repository.exportBackupJson());
      // Drop the imported pack so the restore has something to put back.
      await _seed(tester, () => harness.repository.deletePack('en_ar_2'));

      await _pumpSettings(
        tester,
        harness.repository,
        pickJsonFile: () async => backup,
      );

      await _tap(tester, find.widgetWithText(OutlinedButton, _restoreBackup));

      expect(inSettings('حزمة مستوردة'), findsOneWidget);
      expect(inSettingsContaining('تمت الاستعادة'), findsOneWidget);
    });

    testWidgets('restoring a pack through the restore action names the other one',
        (tester) async {
      await _pumpSettings(
        tester,
        harness.repository,
        pickJsonFile: () async => PackCodec.encodePack(_imported),
      );

      await _tap(tester, find.widgetWithText(OutlinedButton, _restoreBackup));

      expect(inSettingsContaining('vocabulary pack'), findsOneWidget);
      expect(inSettings('حزمة مستوردة'), findsNothing,
          reason: 'the file was refused, so nothing was imported');
    });

    testWidgets('exporting on a device with no file provider says so and recovers',
        (tester) async {
      // `path_provider` has no implementation under `flutter_test`, so the
      // documents directory cannot be reached here. The missing plugin is
      // injected rather than left to the host: on a Linux desktop host
      // `path_provider_linux` is a Dart plugin and can resolve a real
      // Documents directory, after which the export's real file I/O never
      // settles inside `testWidgets`' fake-async zone (it failed CI on
      // 2026-12-26 while passing on Windows). What this pins is the behaviour:
      // the controller stays alive, `isBusy` returns to false, and the user
      // reads a sentence rather than a stack trace.
      final controller = PacksController(
        repository: harness.repository,
        backupDirectory: () async => throw MissingPluginException(),
      );
      addTearDown(controller.dispose);
      await _pumpSettings(tester, harness.repository, controller: controller);

      await _tap(tester, find.widgetWithText(OutlinedButton, _exportBackup));

      expect(inSettings('تعذّر إنشاء النسخة الاحتياطية على هذا الجهاز.'),
          findsOneWidget);
      expect(controller.isBusy, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('every file action is disabled while one is in flight',
        (tester) async {
      // A second tap during a pick would open two dialogs; the busy flag is what
      // stops it, and this asserts the buttons actually honour it.
      final gate = Completer<String?>();
      final controller = PacksController(
        repository: harness.repository,
        pickJsonFile: () => gate.future,
      );
      addTearDown(controller.dispose);
      await _pumpSettings(tester, harness.repository, controller: controller);

      final import = find.widgetWithText(FilledButton, _importPack);
      await tester.ensureVisible(import);
      await tester.pumpAndSettle();
      await tester.tap(import);
      await tester.pump();
      expect(inSettings(_busy), findsWidgets);
      expect(
        tester.widget<FilledButton>(import).onPressed,
        isNull,
        reason: 'import stayed live while a pick was open',
      );
      expect(
        tester
            .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, _exportBackup))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, _restoreBackup))
            .onPressed,
        isNull,
      );

      gate.complete(null);
      await settleDatabase(tester);
      expect(
        tester.widget<FilledButton>(import).onPressed,
        isNotNull,
        reason: 'the button stayed dead after the pick finished',
      );
    });
  });

  group('deleting a pack', () {
    testWidgets('asks first, and cancelling changes nothing', (tester) async {
      await installImportedPack(tester);
      await _pumpSettings(tester, harness.repository);

      await _tap(tester, find.byIcon(Icons.delete_outline));
      expect(inSettings(_deleteTitle), findsOneWidget);

      await _tap(tester, find.widgetWithText(TextButton, _cancel));
      expect(inSettings(_deleteTitle), findsNothing);
      expect(inSettings('حزمة مستوردة'), findsOneWidget);
    });

    testWidgets('confirming removes the pack and says which one',
        (tester) async {
      await installImportedPack(tester);
      await _pumpSettings(tester, harness.repository);

      await _tap(tester, find.byIcon(Icons.delete_outline));
      await _confirmDelete(tester);

      expect(inSettings(_deleteTitle), findsNothing);
      expect(inSettings('حزمة مستوردة'), findsNothing);
      // Two lines, matched separately and not by their shared opening words:
      // the controller's generic confirmation and this screen's, which names
      // the pack.
      expect(inSettings('تم حذف الحزمة.'), findsOneWidget);
      expect(inSettings('تم حذف «حزمة مستوردة».'), findsOneWidget);

      final packs = await readOutsideFakeAsync(
          tester, () => harness.repository.packs());
      expect(packs.map((p) => p.packKey), <String>['en_ar']);
    });

    testWidgets(
        'the system back cancels the confirmation rather than leaving the screen',
        (tester) async {
      // Mounted through the real shell and pushed route rather than the
      // stand-in app: the screen is now a route over More, and back on an open
      // confirmation must dismiss the confirmation, not pop Settings to More.
      await installImportedPack(tester);
      await pumpShell(tester, harness.repository);
      await tester.tap(find.byIcon(Icons.apps));
      await tester.pumpAndSettle();
      await settleDatabase(tester);
      expect(find.byType(MoreScreen), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('more-settings-row')));
      await tester.pumpAndSettle();
      await settleDatabase(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);

      await _tap(tester, find.byIcon(Icons.delete_outline));
      expect(inSettings(_deleteTitle), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byType(SettingsScreen), findsOneWidget,
          reason: 'the route did not pop; back did not leave Settings');
      expect(inSettings(_deleteTitle), findsNothing,
          reason: 'back dismissed the confirmation rather than being swallowed');
      expect(inSettings('حزمة مستوردة'), findsOneWidget,
          reason: 'and it deleted nothing');
    });
  });

  group('keeping the active pack valid', () {
    Finder rowOf(String title) =>
        find.ancestor(of: inSettings(title), matching: find.byType(AppSurface));

    testWidgets('deleting the active pack falls back to the first installed pack',
        (tester) async {
      await installImportedPack(tester);
      final chosen = <String>[];
      await _pumpSettings(
        tester,
        harness.repository,
        packKey: 'en_ar_2',
        onPackSelected: chosen.add,
      );

      expect(
        find.descendant(
            of: rowOf('حزمة مستوردة'), matching: find.text(_activePack)),
        findsOneWidget,
        reason: 'the stand-in starts scoped to the imported pack',
      );

      await _tap(tester, find.byIcon(Icons.delete_outline));
      await _confirmDelete(tester);

      expect(inSettings('حزمة مستوردة'), findsNothing);
      expect(chosen, <String>['en_ar'],
          reason: 'the shell must be told the active key changed');
      expect(
        find.descendant(
            of: rowOf('English to Arabic'), matching: find.text(_activePack)),
        findsOneWidget,
        reason: 'the marker moved with the shell\'s active key',
      );
    });

    testWidgets('restoring a backup without the active pack selects one it has',
        (tester) async {
      await installImportedPack(tester);
      final chosen = <String>[];
      await _pumpSettings(
        tester,
        harness.repository,
        packKey: 'en_ar_2',
        pickJsonFile: () async => _backupJson(const <VocabPack>[_restored]),
        onPackSelected: chosen.add,
      );

      await _tap(tester, find.widgetWithText(OutlinedButton, _restoreBackup));

      expect(inSettings('حزمة مستوردة'), findsNothing);
      expect(inSettings('حزمة مستعادة'), findsOneWidget);
      expect(chosen, <String>['restored_pack'],
          reason: 'the restored device\'s active key must name a real pack');
      expect(
        find.descendant(
            of: rowOf('حزمة مستعادة'), matching: find.text(_activePack)),
        findsOneWidget,
      );
    });

    testWidgets('a reload that keeps the active pack does not report a change',
        (tester) async {
      await installImportedPack(tester);
      final chosen = <String>[];
      await _pumpSettings(
        tester,
        harness.repository,
        packKey: 'en_ar_2',
        pickJsonFile: () async => PackCodec.encodePack(_third),
        onPackSelected: chosen.add,
      );

      await _tap(tester, find.widgetWithText(FilledButton, _importPack));

      expect(inSettings('حزمة ثالثة'), findsOneWidget);
      expect(chosen, isEmpty,
          reason: 'the active pack is still installed, so nothing changed');
      expect(
        find.descendant(
            of: rowOf('حزمة مستوردة'), matching: find.text(_activePack)),
        findsOneWidget,
      );
    });

    testWidgets('deleting the last pack clears the active key and says so',
        (tester) async {
      await _seed(tester, () => harness.repository.deletePack('en_ar'));
      await installImportedPack(tester);
      final chosen = <String>[];
      await _pumpSettings(
        tester,
        harness.repository,
        packKey: 'en_ar_2',
        onPackSelected: chosen.add,
      );

      await _tap(tester, find.byIcon(Icons.delete_outline));
      await _confirmDelete(tester);

      expect(inSettings('حزمة مستوردة'), findsNothing);
      expect(chosen, <String>[''],
          reason: 'with no packs left the shell is scoped to nothing');
      expect(inSettings(_noPacks), findsOneWidget);
    });
  });

  group('restoring the theme', () {
    testWidgets('a restored backup reloads the theme it carried',
        (tester) async {
      await _seed(tester, () async {
        await harness.repository.setSetting(themeModeSettingKey, 'light');
      });
      final settings = createAppSettings(harness.repository);
      await _pumpSettings(
        tester,
        harness.repository,
        settings: settings,
        pickJsonFile: () async => _backupJson(
          const <VocabPack>[_bundled],
          settings: const <String, String>{themeModeSettingKey: 'dark'},
        ),
      );
      expect(settings.mode, ThemeMode.light,
          reason: 'the controller read the device\'s stored theme');

      await _tap(tester, find.widgetWithText(OutlinedButton, _restoreBackup));

      expect(inSettingsContaining('تمت الاستعادة'), findsOneWidget);
      expect(settings.mode, ThemeMode.dark,
          reason: 'the app repaints with the restored theme without a restart');
      expect(
        await readOutsideFakeAsync(
            tester, () => harness.repository.setting(themeModeSettingKey)),
        'dark',
      );
    });

    testWidgets('a backup with no theme returns the app to system',
        (tester) async {
      await _seed(tester, () async {
        await harness.repository.setSetting(themeModeSettingKey, 'dark');
      });
      final settings = createAppSettings(harness.repository);
      await _pumpSettings(
        tester,
        harness.repository,
        settings: settings,
        pickJsonFile: () async => _backupJson(const <VocabPack>[_bundled]),
      );
      expect(settings.mode, ThemeMode.dark);

      await _tap(tester, find.widgetWithText(OutlinedButton, _restoreBackup));

      expect(settings.mode, ThemeMode.system,
          reason: 'no stored theme means follow the system again');
      expect(
        await readOutsideFakeAsync(
            tester, () => harness.repository.setting(themeModeSettingKey)),
        isNull,
      );
    });
  });
}
