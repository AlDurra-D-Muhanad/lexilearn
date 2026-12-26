import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/app.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/app_version.dart';
import 'package:lexilearn/ui/settings/app_settings_controller.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/ui/home_shell.dart';
import 'package:lexilearn/ui/link/external_link.dart';
import 'package:lexilearn/ui/settings/app_info_screen.dart';
import 'package:lexilearn/ui/settings/settings_screen.dart';
import 'package:lexilearn/ui/translation/translation_bundles_screen.dart';
import 'package:sqflite/sqflite.dart' show Database;

import '../helpers/test_env.dart';

/// The copy the More, about and settings screens draw, as `lib/ui/` spells it.
const _moreAboutLabel = 'حول التطبيق';
const _settingsTitle = 'الإعدادات';
const _attributionLabel = 'المصادر';
const _translationBundlesTitle = 'حِزم الترجمة';
const _translationBundlesRow =
    ValueKey<String>('settings-translation-bundles');
const _themeSystem = 'حسب النظام';
const _themeLight = 'فاتح';
const _themeDark = 'داكن';
const _telegramLabel = 'تيليغرام';
const _developerName = 'Muhanad';
const _developerLabel = 'المطور';
const _privacyTitle = 'خصوصيتك أولاً';
const _privacyBody =
    'الترجمة تعمل على جهازك دون إنترنت. يُستخدم الإنترنت فقط لتنزيل حزم '
    'اللغات التي تختارها. لا حسابات ولا تتبّع ولا أذونات تخزين، وكل بياناتك '
    'محفوظة على جهازك.';

const _moreAboutRow = ValueKey<String>('more-about-row');
const _moreSettingsRow = ValueKey<String>('more-settings-row');
const _aboutSourcesRow = ValueKey<String>('about-sources-row');
const _aboutTelegramRow = ValueKey<String>('about-telegram-row');

/// The pack the fixtures install.
const _pack = VocabPack(
  schemaVersion: 1,
  packId: 'en_ar',
  title: 'English to Arabic',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'serenity-1', term: 'serenity', translations: <String>['هدوء']),
  ],
);

/// The `Uri` every link test expects to be handed, spelled out here so the
/// assertion is about the *value* and not about the constant it came from.
///
/// `expect(fired, telegramContactUri)` would pass if the constant were edited to
/// anything at all, which is exactly the regression a user would notice: a
/// Telegram entry that opens somebody else's chat is still a green test. So the
/// literal is written here too, and the constant is asserted *against* it.
final Uri _expectedTelegram = Uri.parse('https://t.me/MUHANAD_D');

void main() {
  late TestHarness harness;

  /// True once a test has closed the harness itself to force a read to fail, so
  /// `tearDown` does not close it a second time.
  var closed = false;

  setUp(() async {
    closed = false;
    clearLaunchedLinks();
    harness = await TestHarness.create(packs: const <VocabPack>[_pack]);
  });

  tearDown(() async {
    // Guarded, because one test closes the harness itself to force a read to
    // fail; `tearDown` must not close it a second time.
    if (!closed) await harness.dispose();
  });

  /// Mounts the real app and opens the More destination.
  Future<void> openMore(WidgetTester tester) async {
    await pumpShell(tester, harness.repository);
    await tester.tap(find.byIcon(Icons.apps));
    await tester.pumpAndSettle();
    await settleDatabase(tester);
  }

  /// Mounts the real app and opens the about screen from the More page.
  Future<void> openAbout(WidgetTester tester) async {
    await openMore(tester);
    await tester.tap(find.byKey(_moreAboutRow));
    await tester.pumpAndSettle();
    await settleDatabase(tester);
    expect(find.byType(AppInfoScreen), findsOneWidget);
  }

  /// Mounts the real app and opens the settings screen from the More page.
  Future<void> openSettings(WidgetTester tester) async {
    await openMore(tester);
    await tester.tap(find.byKey(_moreSettingsRow));
    await tester.pumpAndSettle();
    await settleDatabase(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
  }

  /// Scrolls the current screen's list until [finder] is on screen.
  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      160,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }

  group('the removed overflow menu', () {
    testWidgets('no destination carries a three-dot menu any more',
        (tester) async {
      // The user asked for the three-dot control to be removed app-wide and
      // its entries moved into More. A menu that survived on one destination
      // would be a second place to change the app.
      await pumpShell(tester, harness.repository);
      expect(find.byIcon(Icons.more_vert), findsNothing,
          reason: 'Home carries no menu');

      for (final icon in <IconData>[
        Icons.style_outlined,
        Icons.check_box_outlined,
        Icons.apps,
      ]) {
        await tester.tap(barDestinationIcon(icon));
        await tester.pumpAndSettle();
        await settleDatabase(tester);
        expect(find.byIcon(Icons.more_vert), findsNothing,
            reason: 'the destination reached by $icon carries no menu');
      }

      // Nor on the pushed settings and about screens.
      await tester.tap(find.byKey(_moreSettingsRow));
      await tester.pumpAndSettle();
      await settleDatabase(tester);
      expect(find.byIcon(Icons.more_vert), findsNothing,
          reason: 'the settings screen carries no menu');
    });

    testWidgets('the about screen is reached from the More page',
        (tester) async {
      await openAbout(tester);

      // The about screen is a *route*, like every other full screen here, so it
      // has the app's own back arrow rather than being a sheet.
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.text(_moreAboutLabel), findsOneWidget);
    });
  });

  group('the about screen', () {
    testWidgets('sources keep a library of books, not a pair of scales',
        (tester) async {
      // **The user's own words: «تعديل اخير: ايقونة الميزان بجانب كلمة المصادر
      // غير مناسبة ابدلها» — the balance icon beside «المصادر» is not
      // suitable; change it.**
      //
      // A pair of scales reads as *justice*, *weighing* and *balance*, and the
      // row it sits beside is about where the app's translation engine and
      // models came from and who wrote them. **A library of books is what that
      // is**: the collection of sources the screen the row opens lists — the
      // engine's licence, the models' licence and their upstream projects.
      await openAbout(tester);
      await scrollTo(tester, find.byKey(_aboutSourcesRow));

      expect(find.byIcon(Icons.balance_outlined), findsNothing,
          reason: 'the scales are what the user rejected');
      expect(find.byIcon(Icons.library_books_outlined), findsOneWidget,
          reason: 'the sources row carries a library of books');

      // **And the icon is beside the label**, not somewhere else on the page.
      final row = find
          .ancestor(
            of: find.text(_attributionLabel),
            matching: find.byType(Row),
          )
          .first;
      expect(
        find.descendant(
          of: row,
          matching: find.byIcon(Icons.library_books_outlined),
        ),
        findsOneWidget,
        reason: 'the books icon is the one on the sources row',
      );
    });

    testWidgets('names the developer the user gave', (tester) async {
      // Item 4. Asserted as a rendered string, not as a constant: the constant
      // would be right whether or not the row were on screen.
      await openAbout(tester);

      expect(find.text(_developerName), findsOneWidget,
          reason: 'the developer name is on the about screen, not just in a '
              'constant nobody can reach');
      expect(find.text(_developerLabel), findsOneWidget);
    });

    testWidgets('shows the version from AppVersion.version, the Telegram '
        'handle, and the privacy note last', (tester) async {
      // The reference image shows `1.2.2`; the app must show its own version,
      // read from the one constant, never the number from the mock-up.
      await openAbout(tester);

      expect(find.text(AppVersion.version), findsOneWidget);
      expect(find.text('1.2.2'), findsNothing);
      expect(find.text(_telegramLabel), findsOneWidget);
      expect(find.text('MUHANAD_D@'), findsOneWidget);
      expect(find.textContaining('تواصل معي'), findsNothing,
          reason: 'the Telegram row is labelled «تيليغرام» and nothing longer');

      // Privacy is the very last card, below the sources row, and its copy
      // describes the translation product: on-device translation, optional
      // language-pack downloads, no accounts or tracking, no storage permission.
      await scrollTo(tester, find.text(_privacyTitle));
      expect(find.text(_privacyTitle), findsOneWidget);
      expect(find.text(_privacyBody), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(_privacyTitle)).dy,
        greaterThan(tester.getTopLeft(find.byKey(_aboutSourcesRow)).dy),
        reason: 'the sources row sits above the privacy card',
      );
    });

    testWidgets('reaches the same Telegram chat', (tester) async {
      await openAbout(tester);
      await scrollTo(tester, find.byKey(_aboutTelegramRow));

      expect(find.byIcon(Icons.telegram), findsOneWidget,
          reason: 'a Telegram icon, not a generic share glyph');
      await tester.tap(find.byIcon(Icons.telegram));
      await settleDatabase(tester);

      expect(launchedLinks, hasLength(1));
      expect(launchedLinks.single, _expectedTelegram);
    });
  });

  group('the Telegram entry', () {
    testWidgets('carries a Telegram icon and opens the chat',
        (tester) async {
      // Item 5, as the user ruled it: «اضف في قائمة الثلاث نقاط معلومات تواصل معي على
      // تيلغرام» and then, in the later round, «ايضا ازل تواصل معي على تلغرام يكفي
      // وجودها بالداخل مع معلومات التطبيق». So the Telegram row **moved out of the
      // overflow menu and into the app-info screen**, and this test follows it there.
      await openAbout(tester);
      await scrollTo(tester, find.byKey(_aboutTelegramRow));

      // The icon is beside the label, which is what "a Telegram entry with a Telegram
      // icon" means in pixels.
      final row = find.ancestor(
        of: find.text(_telegramLabel),
        matching: find.byType(Row),
      );
      expect(find.descendant(of: row, matching: find.byIcon(Icons.telegram)),
          findsOneWidget,
          reason: 'the Telegram entry carries the Telegram mark');

      await tester.tap(find.text(_telegramLabel));
      await settleDatabase(tester);

      // **The intent that would be fired, shown without a device.** The seam
      // received the `Uri`, and the `Uri` *is* the whole payload of the Android
      // intent — `url_launcher_android`'s `UrlLauncher.java:87-90` does
      // `new Intent(ACTION_VIEW).setData(Uri.parse(url))` and nothing else. So
      // asserting the `Uri` is asserting the intent.
      expect(launchedLinks, hasLength(1));
      final fired = launchedLinks.single;
      expect(fired.scheme, 'https');
      expect(fired.host, 't.me');
      expect(fired.path, '/MUHANAD_D');
      expect(fired, _expectedTelegram);
      expect(fired.query, isEmpty, reason: 'a bare chat link, no tracking');
    });

    test('the constant and the user-visible intent are one string', () {
      // Guards the *other* failure: someone edits the constant and every test
      // above still passes, because they compare against the constant.
      expect(telegramContactUri, _expectedTelegram);
      expect(telegramContactUri.toString(), 'https://t.me/MUHANAD_D');
    });

    test('the manifest declares only the INTERNET permission and nothing else',
        () {
      // `docs/engineering-standards.md` §12: the app is offline except for
      // downloading optional translation bundles. INTERNET is the one
      // permission that needs; no network-state, storage or location
      // permission may creep in through the app manifest or the launcher
      // plugin that opens the Telegram link.
      const appManifest = 'android/app/src/main/AndroidManifest.xml';

      // **The plugin's manifest is found through the resolved package config,
      // not through a path written into the test.** The package config names
      // the version that was actually resolved, so this is a stronger check
      // than the old absolute path was: it cannot drift from the dependency
      // without going red.
      final pluginManifest = _resolvedManifestOf('url_launcher_android');
      expect(pluginManifest, isNotNull,
          reason: 'url_launcher_android must be in the resolved package config; '
              'if it was dropped, the check below would be asserting nothing');

      final appFile = File(appManifest);
      final pluginFile = File(pluginManifest!);
      expect(appFile.existsSync(), isTrue);
      expect(pluginFile.existsSync(), isTrue);

      Iterable<String> permissionsIn(File file) => RegExp(
            r'<uses-permission[^>]*android:name="([^"]+)"',
          ).allMatches(file.readAsStringSync()).map((m) => m.group(1)!);

      final appPermissions = permissionsIn(appFile).toList();
      expect(
        appPermissions,
        <String>['android.permission.INTERNET'],
        reason: 'the app manifest may request INTERNET and no other permission',
      );
      final pluginPermissions = permissionsIn(pluginFile).toList();
      expect(
        pluginPermissions,
        isEmpty,
        reason: 'url_launcher_android must not merge any permission into the '
            'final manifest',
      );
    });
  });

  group('the theme choice', () {
    testWidgets('is a choice of three on the settings screen, not a flip',
        (tester) async {
      // Item 2. A toggle cannot express "go back to following the system", and
      // the user is entitled to that — `ThemeMode.system` is a real option now
      // that the overflow menu is gone and its entries live on Settings.
      await openSettings(tester);

      expect(find.text(_settingsTitle), findsOneWidget);
      for (final label in <String>[_themeSystem, _themeLight, _themeDark]) {
        expect(find.text(label), findsOneWidget,
            reason: '«$label» is offered, not just a flip');
      }
    });

    testWidgets('recolours the app when one is chosen', (tester) async {
      await openSettings(tester);
      expect(_scaffoldBrightness(tester), Brightness.light);

      await tester.tap(find.text(_themeDark));
      await settleDatabase(tester);

      expect(_scaffoldBrightness(tester), Brightness.dark,
          reason: 'choosing «داكن» repaints the app, which is the whole point');
    });

    testWidgets('marks the current choice, and only the current one',
        (tester) async {
      await openSettings(tester);
      expect(_checkedThemeLabels(<String>[_themeSystem, _themeLight, _themeDark]),
          <String>[_themeSystem],
          reason: 'nothing stored means the app follows the system');

      await tester.tap(find.text(_themeDark));
      await settleDatabase(tester);

      expect(
          _checkedThemeLabels(<String>[_themeSystem, _themeLight, _themeDark]),
          <String>[_themeDark]);
    });

    testWidgets('the theme choice survives a restart', (tester) async {
      // **The one that matters, and it is a restart rather than a rebuild.**
      //
      // `:memory:` cannot express this: `TestHarness.create` opens with
      // `singleInstance: false`, so a second harness at the same `:memory:` path
      // is a *different, empty* database — a fresh install, not a restart. So
      // this runs against a file on disk, and a restart means: close the
      // database, build a brand-new `VocabRepository` over the same file, and
      // mount a brand-new `LexiLearnApp`.
      final dir = Directory.systemTemp.createTempSync('lexilearn-restart');
      final path = '${dir.path}/lexilearn.db';
      // **Swallowed, and deliberately.** `TestHarness.dispose` closes the
      // database, but the sqflite FFI side can still hold the file when
      // `tearDown` runs, so `deleteSync` intermittently throws
      // `PathAccessException` — a failure of the *cleanup*, not of the thing
      // under test. The directory lives under the OS temp root and costs
      // nothing if it lives.
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } on FileSystemException {
          // Left behind on purpose rather than failing a green test.
        }
      });

      // `runAsync` for both harnesses: `TestHarness.create` opens a real
      // database and `dispose` closes it, and a `testWidgets` body runs in a
      // fake-async zone where neither completes — it hangs for the full ten
      // minutes with no message. `docs/engineering-standards.md` §5, and the same
      // reason the harness is built in `setUp` everywhere else.
      final before = (await tester.runAsync(
          () => TestHarness.create(packs: const <VocabPack>[_pack], path: path)))!;

      await tester.pumpWidget(
        LexiLearnApp(repository: before.repository),
      );
      await settleDatabase(tester);
      await tester.tap(find.byIcon(Icons.apps));
      await tester.pumpAndSettle();
      await settleDatabase(tester);
      await tester.tap(find.byKey(_moreSettingsRow));
      await tester.pumpAndSettle();
      await settleDatabase(tester);
      await tester.tap(find.text(_themeDark));
      await settleDatabase(tester);
      expect(_scaffoldBrightness(tester), Brightness.dark,
          reason: 'the choice took effect before anything was closed');

      // --- the restart ---
      // Tear the whole tree down and close the file. Nothing from the old
      // session survives: no controller, no repository, no open database.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(before.dispose);

      final after = (await tester.runAsync(() => TestHarness.create(path: path)))!;
      addTearDown(() => tester.runAsync(after.dispose));

      await tester.pumpWidget(LexiLearnApp(repository: after.repository));
      await settleDatabase(tester);

      expect(_scaffoldBrightness(tester), Brightness.dark,
          reason: 'the choice was read back out of SQLite by a different '
              'repository over the same file — not remembered by a widget');
    });

    testWidgets('a fresh install follows the system', (tester) async {
      await pumpShell(tester, harness.repository);
      expect(_scaffoldBrightness(tester), Brightness.light);
      expect(find.text('مرحباً بك!'), findsOneWidget);
    });

    testWidgets('a failed read leaves the controller on the system theme',
        (tester) async {
      // **Scoped to the controller on purpose, and the scope is the finding.**
      //
      // The first version of this test mounted the whole app over a closed
      // database and expected no exception. It got one, and not from the
      // settings read: `HomeShell._loadActivePack` reads the pack list in
      // `initState` and does **not** catch. So the honest statement is the
      // narrow one — `AppSettingsController` never throws — rather than "the app
      // survives an unreadable database", which is false today for a reason that
      // has nothing to do with the theme. Guarding the shell's read is a
      // different task and this is not it.
      //
      // `runAsync` for the close: closing a real database inside a `testWidgets`
      // body hangs for the full ten minutes with no message
      // (`docs/engineering-standards.md` §5) — the same trap `TestHarness.create`
      // is built in `setUp` to avoid.
      final repository = harness.repository;
      final controller = AppSettingsController(repository: repository);
      addTearDown(controller.dispose);
      await tester.runAsync(harness.dispose);
      closed = true;

      await controller.load();

      expect(controller.mode, ThemeMode.system);
      expect(tester.takeException(), isNull);
    });
  });

  group('a theme chosen while the stored read is in flight', () {
    late _GatedSettingsRepository repository;
    late AppSettingsController controller;

    setUp(() {
      repository = _GatedSettingsRepository(harness.database);
      controller = AppSettingsController(repository: repository);
    });

    tearDown(() => controller.dispose());

    test('a stale stored value cannot overwrite the explicit choice',
        () async {
      final load = controller.load();
      expect(repository.reads, hasLength(1));

      await controller.setMode(ThemeMode.dark);
      expect(controller.mode, ThemeMode.dark);

      repository.reads.single.complete('light');
      await load;

      expect(controller.mode, ThemeMode.dark);
      expect(repository.writes, <String>['dark']);
    });

    test('a stale null cannot reset the explicit choice to system', () async {
      final load = controller.load();

      await controller.setMode(ThemeMode.light);
      repository.reads.single.complete(null);
      await load;

      expect(controller.mode, ThemeMode.light);
    });

    test('a load started after the choice still applies', () async {
      await controller.setMode(ThemeMode.dark);

      final load = controller.load();
      repository.reads.single.complete('light');
      await load;

      expect(controller.mode, ThemeMode.light,
          reason: 'a later reload (e.g. after a backup restore) must win');
    });
  });

  group('translation bundles', () {
    testWidgets('the translation bundle manager is reached from Settings',
        (tester) async {
      await openSettings(tester);

      final entry = find.byKey(_translationBundlesRow);
      expect(entry, findsOneWidget);
      await scrollTo(tester, entry);
      expect(entry, findsOneWidget);
      expect(
        find.descendant(of: entry, matching: find.text(_translationBundlesTitle)),
        findsOneWidget,
      );

      await tester.tap(entry);
      await tester.pumpAndSettle();
      await settleDatabase(tester);

      expect(find.byType(TranslationBundlesScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text(_translationBundlesTitle),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('translation-bundle-row-ar')),
        findsOneWidget,
        reason: 'the bundled Arabic bundle is always listed',
      );
      expect(
        find.text('مدمجة مع التطبيق'),
        findsOneWidget,
      );
    });
  });
}

/// A repository whose theme read is held open until the test completes it, and
/// whose writes are recorded so the choice can be asserted to have persisted.
class _GatedSettingsRepository extends VocabRepository {
  _GatedSettingsRepository(Database database) : super(database: database);

  final List<Completer<String?>> reads = <Completer<String?>>[];
  final List<String> writes = <String>[];

  @override
  Future<String?> setting(String key) {
    final completer = Completer<String?>();
    reads.add(completer);
    return completer.future;
  }

  @override
  Future<void> setSetting(String key, String value) async {
    writes.add(value);
  }
}

/// The brightness the app is actually rendering in.
///
/// Read off the **shell's** theme rather than off `AppSettingsController`,
/// because the controller is the *intent* and this is the *result*: a test that
/// only read the controller would pass while the app stayed light. The shell is
/// above every destination, so this is the one widget whose theme is the whole
/// app's.
Brightness _scaffoldBrightness(WidgetTester tester) => Theme.of(
      // `skipOffstage: false` because Settings is a pushed route: the shell is
      // still mounted beneath it, but the finder would ignore off-stage routes.
      tester.element(find.byType(HomeShell, skipOffstage: false)),
    ).brightness;

/// Whether the theme option carrying [label] is drawn with a tick beside it.
///
/// Scoped to the option's **nearest** `Row` ancestor rather than to the screen,
/// so a tick on one option cannot be counted for another. The tick is what the
/// user actually sees, so it is what is asked about: an option that is built
/// but not marked is not "chosen".
bool _isChecked(String label) => find
    .descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
      matching: find.byIcon(Icons.check_circle),
    )
    .evaluate()
    .isNotEmpty;

/// The theme options currently ticked, in the order the screen draws them.
List<String> _checkedThemeLabels(List<String> labels) =>
    <String>[for (final label in labels) if (_isChecked(label)) label];

/// The `AndroidManifest.xml` of a resolved package, found through the package
/// config rather than through a path written into the test.
///
/// The package config names the version that was **actually resolved**, so this
/// cannot drift away from the dependency without going red. It is also
/// portable, so the same assertion runs on every platform the project builds
/// on.
///
/// Returns null when the package is not in the config at all -- the caller
/// asserts on that, because a check that quietly resolves to nothing is the
/// failure this function exists to prevent.
String? _resolvedManifestOf(String packageName) {
  final config = File('.dart_tool/package_config.json');
  if (!config.existsSync()) return null;
  final Object? decoded = jsonDecode(config.readAsStringSync());
  if (decoded is! Map) return null;
  final Object? packages = decoded['packages'];
  if (packages is! List) return null;

  for (final Object? entry in packages) {
    if (entry is! Map) continue;
    if (entry['name'] != packageName) continue;
    final Object? root = entry['rootUri'];
    if (root is! String) return null;

    // `rootUri` is normally an absolute `file:` URI; when it is relative it is
    // relative to the config file itself.
    var rootUri = Uri.parse(root);
    if (!rootUri.hasScheme) {
      rootUri = config.uri.resolveUri(rootUri);
    }
    final manifest = Directory.fromUri(rootUri)
        .uri
        .resolve('android/src/main/AndroidManifest.xml');
    return manifest.toFilePath();
  }
  return null;
}
