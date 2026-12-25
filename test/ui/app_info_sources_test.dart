import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/dictionary/dictionary_artifact.dart';
import 'package:lexilearn/data/dictionary/dictionary_database.dart';
import 'package:lexilearn/data/dictionary/dictionary_installer.dart';
import 'package:lexilearn/data/dictionary/dictionary_schema.dart';
import 'package:lexilearn/ui/dictionary/attribution_screen.dart';
import 'package:lexilearn/ui/dictionary/dictionary_controller.dart';
import 'package:lexilearn/ui/link/external_link.dart';
import 'package:lexilearn/ui/settings/app_info_screen.dart';
import 'package:lexilearn/ui/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../data/dictionary/dictionary_test_env.dart';
import '../helpers/test_env.dart';

/// The notices the sources row shows when it cannot open the licence page.
const _sourcesInstalling = 'جارٍ تجهيز القاموس… ستظهر المصادر بعد اكتماله.';
const _sourcesUnavailable = 'المصادر تُقرأ من القاموس، ولم يتوفر بعد.';
const _sourcesFailed = 'تعذّر تجهيز القاموس، لذلك لم تتوفر المصادر.';
const _sourcesReadFailed = 'تعذّر قراءة المصادر.';

const _sourcesRow = ValueKey<String>('about-sources-row');

/// The About screen mounts without a [TestHarness] database; the only seam it
/// reads for the sources row is the dictionary controller, which may be null.
Widget _host(DictionaryController? dictionary) => MultiProvider(
      providers: <SingleChildWidget>[
        Provider<OpenExternalUrl>.value(value: (_) async => true),
        if (dictionary != null)
          ChangeNotifierProvider<DictionaryController>.value(value: dictionary),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const AppInfoScreen(),
      ),
    );

Future<void> _tapSources(WidgetTester tester) async {
  final row = find.byKey(_sourcesRow);
  await tester.scrollUntilVisible(
    row,
    160,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pump();
}

/// An installer that fails at once, so `start()` settles in the failed status.
class _FailingInstaller extends DictionaryInstaller {
  @override
  Future<DictionaryInstallOutcome> install({
    required Future<ByteData> Function(String key) load,
    required String targetPath,
    required String assetPath,
    int expectedBytes = dictionaryArtifactBytes,
    void Function(DictionaryInstallProgress progress)? onProgress,
  }) async {
    throw StateError('dictionary install failed');
  }
}

/// An installer that reports progress and never completes.
class _StalledInstaller extends DictionaryInstaller {
  @override
  Future<DictionaryInstallOutcome> install({
    required Future<ByteData> Function(String key) load,
    required String targetPath,
    required String assetPath,
    int expectedBytes = dictionaryArtifactBytes,
    void Function(DictionaryInstallProgress progress)? onProgress,
  }) async {
    onProgress?.call(const DictionaryInstallProgress(
      bytesWritten: 50,
      totalBytes: 100,
    ));
    return Completer<DictionaryInstallOutcome>().future;
  }
}

void main() {
  testWidgets('with no dictionary controller the row says sources are '
      'unavailable instead of hanging', (tester) async {
    await tester.pumpWidget(_host(null));

    await _tapSources(tester);

    expect(find.text(_sourcesUnavailable), findsOneWidget);
    expect(find.byType(AttributionScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an idle controller says sources are unavailable', (tester) async {
    final dictionary = DictionaryController.idle();
    addTearDown(dictionary.dispose);
    await tester.pumpWidget(_host(dictionary));

    await _tapSources(tester);

    expect(find.text(_sourcesUnavailable), findsOneWidget);
    expect(find.byType(AttributionScreen), findsNothing);
  });

  testWidgets('a running copy explains that the sources will follow it',
      (tester) async {
    final dictionary = DictionaryController(
      installer: _StalledInstaller(),
      loadAsset: (_) async => ByteData(0),
      loadMorphology: (_) async => '',
      targetPath: 'unused-sources.db',
      databaseFactory: databaseFactoryFfi,
    );
    addTearDown(dictionary.dispose);
    unawaited(dictionary.start());
    await tester.pump();
    expect(dictionary.isInstalling, isTrue);

    await tester.pumpWidget(_host(dictionary));
    await _tapSources(tester);

    expect(find.text(_sourcesInstalling), findsOneWidget);
    expect(find.text(_sourcesUnavailable), findsNothing);
    expect(find.byType(AttributionScreen), findsNothing);
  });

  testWidgets('a failed install says the dictionary could not be prepared',
      (tester) async {
    final dictionary = DictionaryController(
      installer: _FailingInstaller(),
      loadAsset: (_) async => ByteData(0),
      loadMorphology: (_) async => '',
      targetPath: 'unused-sources.db',
      databaseFactory: databaseFactoryFfi,
    );
    addTearDown(dictionary.dispose);
    await dictionary.start();
    expect(dictionary.status, DictionaryStatus.failed);

    await tester.pumpWidget(_host(dictionary));
    await _tapSources(tester);

    expect(find.text(_sourcesFailed), findsOneWidget);
    expect(find.byType(AttributionScreen), findsNothing);
  });

  testWidgets('a ready engine whose attribution read fails says so instead of '
      'opening an empty page', (tester) async {
    final engine = await tester.runAsync(() async {
      final opened = await openDictionaryEngine(
        factory: databaseFactoryFfi,
        path: File(dictionaryAssetPath).absolute.path,
        morphology: shippedMorphologyTable(),
        singleInstance: false,
      );
      // Closing the engine leaves the controller "ready" with an engine whose
      // meta read throws.
      await opened.close();
      return opened;
    });
    final dictionary = DictionaryController.ready(engine!);
    addTearDown(dictionary.dispose);

    await tester.pumpWidget(_host(dictionary));
    await _tapSources(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();

    expect(find.text(_sourcesReadFailed), findsOneWidget);
    expect(find.byType(AttributionScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
