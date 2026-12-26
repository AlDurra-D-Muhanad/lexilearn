import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'data/vocab_repository.dart';
import 'ui/home_shell.dart';
import 'ui/link/external_link.dart';
import 'ui/settings/app_settings_controller.dart';
import 'ui/theme/app_theme.dart';
import 'ui/translation/translation_bundle_controller.dart';
import 'ui/wallpaper/wallpaper_catalog.dart';

/// The application root.
///
/// Takes an already-built [VocabRepository] rather than opening one itself, so
/// the widget tests can hand it an in-memory database and the composition root
/// in `main.dart` can hand it a real one. Beyond that chrome — the brand's two
/// themes, the app title, the app-wide text direction and the navigator
/// observers — this widget owns the things every screen shares and nothing
/// else owns: **the user's theme choice**, **the translation-bundle controller**
/// and **the seam that hands a link to another app**.
///
/// **The translation controller is optional, and the app works without one.**
/// When none is handed in (tests, mostly), an inert controller is installed
/// that exposes only the bundled Arabic bundle and never touches files, the
/// network or the platform channel. The composition root in `main.dart` builds
/// the real one and hands over the only reference; the app fires its [load]
/// and disposes it on teardown, the same lifecycle the settings controller has.
///
/// **[openUrl] is a seam, not a hook.** The app installs
/// [openWithUrlLauncher] — the real `url_launcher` — and a test hands in a
/// closure that records the `Uri`. That is the same arrangement as
/// `PickJsonFile` in `packs_controller.dart`, one level up: the awkward
/// environment sits behind one named type and nothing below this line knows
/// which implementation it got.
class LexiLearnApp extends StatefulWidget {
  const LexiLearnApp({
    super.key,
    required this.repository,
    this.openUrl,
    this.navigatorObservers,
    this.wallpaperSeed,
    this.translationBundles,
  });

  /// The live translation-bundle controller, or null to install the inert
  /// bundled-only one.
  final TranslationBundleController? translationBundles;

  /// Seeds the rotating photograph. **A seam for `golden_test.dart` only** -
  /// null is the app's own behaviour, and the argument is threaded straight
  /// through to the two screens that draw one. See `HomeShell.wallpaperSeed`.
  final int? wallpaperSeed;

  final VocabRepository repository;

  /// How a link leaves the app. Null means [openWithUrlLauncher].
  final OpenExternalUrl? openUrl;

  /// Observers attached to the root navigator.
  ///
  /// **Added for one test's sake and kept because it is the only way to observe
  /// the root route at all.** "Back from Home must reach the system" is not a
  /// tree state — by then there is no tree, because on a device the process is
  /// gone — so the only evidence available in a widget test is a
  /// `NavigatorObserver` seeing `didPop` for the shell's route. Absent by
  /// default, which is why every screen test is unaffected by it existing.
  final List<NavigatorObserver>? navigatorObservers;

  @override
  State<LexiLearnApp> createState() => _LexiLearnAppState();
}

class _LexiLearnAppState extends State<LexiLearnApp> {
  late final AppSettingsController _settings =
      AppSettingsController(repository: widget.repository);

  /// The translation controller, or the inert bundled-only stand-in.
  ///
  /// **The app owns the controller it runs, including one handed in from
  /// `main.dart`.** Showing the app and tearing it down is one lifecycle:
  /// disposing stops any in-flight download and releases the WebView engine.
  late final TranslationBundleController _translationBundles =
      widget.translationBundles ??
      TranslationBundleController.disabled(repository: widget.repository);

  @override
  void initState() {
    super.initState();
    // The image-cache ceiling, in the one place every run of this app passes
    // through. `Wallpapers` are the only bitmaps this app decodes, so the shared
    // ceiling can be set to exactly three of them. Idempotent, so a test may
    // mount this twenty times.
    configureWallpaperImageCache();
    // Fired and not awaited: the first frame must not wait on the database or
    // on the install manifest, and the mode it starts at is exactly the one
    // this app used before the controller existed.
    _settings.load().ignore();
    _translationBundles.load().ignore();
  }

  @override
  void dispose() {
    _settings.dispose();
    _translationBundles.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final openUrl = widget.openUrl ?? openWithUrlLauncher;

    return MultiProvider(
      providers: <SingleChildWidget>[
        Provider<VocabRepository>.value(value: widget.repository),
        // Both seams are provided **above** `MaterialApp`, not inside it, so a
        // screen can reach them and so `LexiLearnApp` itself can be tested
        // without standing up a navigator first.
        Provider<OpenExternalUrl>.value(value: openUrl),
        // `ChangeNotifierProvider.value`, not `Provider.value`: provider
        // **asserts** against a `Listenable` in a plain `Provider`. `.value`
        // because both controllers are created in [initState] and disposed in
        // [dispose]; the provider must not own them.
        ChangeNotifierProvider<AppSettingsController>.value(value: _settings),
        ChangeNotifierProvider<TranslationBundleController>.value(
          value: _translationBundles,
        ),
      ],
      // `ListenableBuilder` rather than `Consumer` on purpose: the *only* thing
      // that depends on the controller is `themeMode` below, and rebuilding the
      // whole `MaterialApp` on a notification is what lets a mode change repaint
      // every screen at once — which is the point.
      child: ListenableBuilder(
        listenable: _settings,
        builder: (context, child) => MaterialApp(
          title: 'LexiLearn',
          // A development affordance. It would otherwise be baked into the
          // golden reference image and into store screenshots.
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          // **The one line the theme toggle exists for.** Absent before, which
          // resolves to Material's own default of `ThemeMode.system` — so this
          // is value-preserving on a device with nothing stored.
          themeMode: _settings.mode,
          // **Material's own Arabic, not the English fallback.** Without the
          // global delegates every framework-provided string — the back
          // button's tooltip, text-selection menus, the semantics labels
          // Material builds — was the default English, in an app whose own
          // chrome is Arabic end to end.
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const <Locale>[Locale('ar')],
          locale: const Locale('ar'),
          navigatorObservers:
              widget.navigatorObservers ?? const <NavigatorObserver>[],
          // Arabic-first RTL. Set once here rather than per screen, so a route
          // pushed later — the word detail view, a quiz, the about screen —
          // inherits it instead of having to remember. The bottom bar draws
          // from the right because of this line, which is where the brand
          // artwork puts it.
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
          home: HomeShell(
            repository: widget.repository,
            wallpaperSeed: widget.wallpaperSeed,
          ),
        ),
      ),
    );
  }
}
