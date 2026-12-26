import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:lexilearn/app.dart';
import 'package:lexilearn/data/database.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/design/design_tokens.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/startup.dart';
import 'package:lexilearn/ui/theme/app_surface.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';
import 'package:lexilearn/ui/translator/translator_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;

/// The composition root. The only place that knows about the asset bundle, the
/// documents directory, and SQLite all at once.
///
/// `LexiLearnApp` takes a ready repository and translation controller so this
/// stays testable; the wiring that a widget test cannot exercise — opening the
/// database at the app's documents path, seeding the bundled pack, purging the
/// legacy dictionary row, reading the translation catalog and building the
/// bundle store/downloader/runtime — lives here and nowhere else.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await runAppStartup(start: _startApp, onFatal: _fatal);
}

/// Opens the app's database, seeds the bundled pack, builds the translation
/// bundle controller and shows the app.
///
/// Every failure is mapped by [runAppStartup] to the fatal screen; this function
/// itself only wires the real dependencies together.
Future<void> _startApp() async {
  const bundledPackAsset = 'assets/packs/english_ar_v1.json';
  const catalogAsset = 'assets/translation/catalog.json';
  final documents = await getApplicationDocumentsDirectory();
  final database = await openAppDatabase(
    factory: databaseFactory,
    path: p.join(documents.path, 'lexilearn.db'),
  );
  final repository = VocabRepository(database: database);
  // Safe on every start: seeding decodes first and returns false when the
  // pack is already installed, so a corrupt asset cannot overwrite anything
  // and a good one cannot duplicate anything.
  await repository.seedBundledPack(await rootBundle.loadString(bundledPackAsset));
  // The removed on-device dictionary left a pack row (and possibly favourites,
  // progress and sessions pointing at it). Purge it once at start-up so no
  // screen can resolve it and a backup never carries it.
  await repository.purgeLegacyDictionary();

  // The catalog lists every language bundle, the bundled Arabic one included.
  final catalog = TranslationCatalog.fromJsonString(
    await rootBundle.loadString(catalogAsset),
  );
  // `getApplicationSupportDirectory()` is Android's `Context.getFilesDir()` —
  // the directory `TranslatorWebHost` serves `/models/...` from, under
  // `<filesDir>/translator/<lang>/<direction>/<file>`.
  final support = await getApplicationSupportDirectory();
  final store = TranslationBundleStore(
    Directory(p.join(support.path, 'translator')),
  );
  final bundles = TranslationBundleController(
    catalog: catalog,
    store: store,
    downloader: BundleDownloader(store: store, fetcher: HttpBundleFetcher()),
    repository: repository,
    runtime: MethodChannelTranslatorRuntime(),
  );
  runApp(LexiLearnApp(repository: repository, translationBundles: bundles));
}

/// The screen shown when the app cannot start.
///
/// A person reads this, so it is a sentence and not a stack trace, inside the
/// brand's own surface rather than Flutter's red error page — the app is
/// already themed, and a launch failure should not read as a crash.
void _fatal(String message) {
  // The theme is built here rather than read from a `BuildContext` because this
  // subtree is handed straight to `runApp` — there is no ancestor to read from.
  final theme = AppTheme.light();
  runApp(
    MaterialApp(
      title: 'LexiLearn',
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.l),
              child: AppSurface(
                padding: const EdgeInsets.all(AppSpacing.l),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.error_outline,
                      size: 40,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(height: AppSpacing.m),
                    Text(
                      'تعذّر بدء التطبيق',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.s),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: AppColors.textSecondaryLight),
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
