import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/translator/translator_runtime.dart';

/// A small, self-contained catalog for widget and controller tests.
///
/// Three bundles: the bundled Arabic `ar` plus `es` (single vocab) and `fr`
/// (split `srcVocab`+`trgVocab`), so file-list logic and the installed-only
/// picker can both be exercised without touching the shipped catalog or any
/// real model files.
TranslationCatalog buildTestCatalog({
  String version = 'v1',
  List<String> codes = const <String>['ar', 'es', 'fr'],
}) {
  const names = <String, ({String ar, String en})>{
    'ar': (ar: 'العربية', en: 'Arabic'),
    'es': (ar: 'الإسبانية', en: 'Spanish'),
    'fr': (ar: 'الفرنسية', en: 'French'),
  };
  return TranslationCatalog(
    generated: version,
    catalogVersion: version,
    baseUrl: 'https://example.test/models',
    bundledLanguage: 'ar',
    bundles: <TranslationBundleSpec>[
      for (final code in codes)
        testBundle(
          code,
          isBundled: code == 'ar',
          splitVocab: code == 'fr',
          nameAr: names[code]?.ar ?? code,
          nameEn: names[code]?.en ?? code,
        ),
    ],
  );
}

/// One test bundle for [code] with three files per direction.
TranslationBundleSpec testBundle(
  String code, {
  bool isBundled = false,
  bool splitVocab = false,
  String? nameAr,
  String? nameEn,
}) {
  TranslationFileSpec file(String part, String fileName) => TranslationFileSpec(
        part: part,
        remotePath: 'models/test/$fileName.gz',
        fileName: fileName,
      );

  return TranslationBundleSpec(
    code: code,
    nameAr: nameAr ?? 'لغة $code',
    nameEn: nameEn ?? 'Language $code',
    label: '${code.toUpperCase()}<==>EN',
    isBundled: isBundled,
    toEnglish: TranslationDirectionSpec(
      direction: '$code-en',
      from: code,
      to: 'en',
      architecture: 'base-memory',
      releaseStatus: 'Release',
      files: <TranslationFileSpec>[
        file('model', 'model.$code.bin'),
        file('lexicalShortlist', 'lex.$code.bin'),
        file('vocab', 'vocab.$code.spm'),
      ],
    ),
    fromEnglish: TranslationDirectionSpec(
      direction: 'en-$code',
      from: 'en',
      to: code,
      architecture: 'base-memory',
      releaseStatus: 'Release',
      files: <TranslationFileSpec>[
        file('model', 'model.en$code.bin'),
        file('lexicalShortlist', 'lex.en$code.bin'),
        if (splitVocab) ...<TranslationFileSpec>[
          file('srcVocab', 'srcvocab.en$code.spm'),
          file('trgVocab', 'trgvocab.en$code.spm'),
        ] else
          file('vocab', 'vocab.en$code.spm'),
      ],
    ),
  );
}

/// Writes every file of [code]'s bundle into [store] and a matching install
/// manifest. Returns direction -> fileName -> byte length.
Future<Map<String, Map<String, int>>> installTestBundle(
  TranslationBundleStore store,
  TranslationCatalog catalog,
  String code, {
  String? catalogVersion,
}) async {
  final bundle = catalog.byCode(code);
  if (bundle == null) throw StateError('No bundle "$code" in the test catalog');
  final sizes = <String, Map<String, int>>{};
  for (final direction in bundle.directions) {
    final files = <String, int>{};
    for (final file in direction.files) {
      final bytes = utf8.encode('$code/${direction.direction}/${file.fileName}');
      final target = store.modelFile(code, direction.direction, file.fileName);
      await target.parent.create(recursive: true);
      await target.writeAsBytes(bytes, flush: true);
      files[file.fileName] = bytes.length;
    }
    sizes[direction.direction] = files;
  }
  await store.writeInstallManifest(
    InstalledBundleRecord(
      code: code,
      catalogVersion: catalogVersion ?? catalog.catalogVersion,
      bundled: false,
      directionFileSizes: sizes,
    ),
  );
  return sizes;
}

/// A scripted in-memory translator runtime.
///
/// The default translation is `'[$from>$to] $text'`, so tests can assert the
/// direction the controller asked for without hard-coding a human translation.
class FakeTranslatorRuntime implements TranslatorRuntime {
  FakeTranslatorRuntime({
    this.onInitialize,
    this.onTranslate,
    this.onDispose,
  });

  Future<void> Function()? onInitialize;
  Future<String> Function({
    required String from,
    required String to,
    required String text,
    required TranslationModelFiles files,
  })? onTranslate;
  Future<void> Function()? onDispose;

  int initializeCalls = 0;
  int disposeCalls = 0;
  bool disposed = false;

  final List<({String from, String to, String text, TranslationModelFiles files})>
      calls =
      <({String from, String to, String text, TranslationModelFiles files})>[];

  @override
  Future<void> initialize() async {
    initializeCalls++;
    final hook = onInitialize;
    if (hook != null) await hook();
  }

  @override
  Future<String> translate({
    required String from,
    required String to,
    required String text,
    required TranslationModelFiles files,
  }) async {
    calls.add((from: from, to: to, text: text, files: files));
    final hook = onTranslate;
    if (hook != null) {
      return hook(from: from, to: to, text: text, files: files);
    }
    return '[$from>$to] $text';
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    disposed = true;
    final hook = onDispose;
    if (hook != null) await hook();
  }
}

/// A [BundleDownloader] whose completion, progress and failure are scripted
/// by the test, so a widget test can hold a download open, cancel it or fail
/// it without depending on file-system timing.
///
/// It still reads real install state through [store] when the controller
/// re-checks [TranslationBundleStore.installedCodes]; pre-install files with
/// [installTestBundle] before invoking the downloader when success is wanted.
class ScriptedBundleDownloader extends BundleDownloader {
  // The named `store` stays explicit because the explicit super() call also
  // supplies the no-op fetcher and the zero retry delay.
  // ignore: use_super_parameters
  ScriptedBundleDownloader({required TranslationBundleStore store})
      : super(
          store: store,
          fetcher: MemoryBundleFetcher(),
          maxAttempts: 1,
          retryDelay: Duration.zero,
        );

  /// Bundle codes passed to [downloadBundle], in order.
  final List<String> started = <String>[];

  /// Test hook run for each download. Call `report(fraction)` to emit
  /// progress; throw a [BundleDownloadException] or
  /// [BundleDownloadCancelledException] to fail; return normally to succeed.
  Future<void> Function(
    String code,
    void Function(double fraction) report,
    bool Function()? isCancelled,
  )? onDownload;

  @override
  Future<InstalledBundleRecord> downloadBundle(
    TranslationBundleSpec bundle,
    TranslationCatalog catalog, {
    required void Function(BundleDownloadProgress progress) onProgress,
    bool Function()? isCancelled,
  }) async {
    started.add(bundle.code);
    void report(double fraction) {
      final clamped = fraction.clamp(0.0, 1.0);
      onProgress(
        BundleDownloadProgress(
          code: bundle.code,
          fileName: 'model.${bundle.code}.bin',
          fileIndex: 0,
          fileCount: bundle.toEnglish.files.length +
              bundle.fromEnglish.files.length,
          bytesReceived: (clamped * 100).round(),
          bytesTotal: 100,
          fraction: clamped.toDouble(),
        ),
      );
    }

    final hook = onDownload;
    if (hook != null) await hook(bundle.code, report, isCancelled);
    return InstalledBundleRecord(
      code: bundle.code,
      catalogVersion: catalog.catalogVersion,
      bundled: false,
      directionFileSizes: const <String, Map<String, int>>{},
    );
  }
}

/// A [BundleFetcher] that serves gzip bodies from memory and records every
/// request. Unknown URLs answer `404`.
class MemoryBundleFetcher implements BundleFetcher {
  MemoryBundleFetcher();

  /// url -> raw `.gz` bytes.
  final Map<String, List<int>> bodies = <String, List<int>>{};

  /// url -> HTTP status to answer instead of `200`.
  final Map<String, int> statusOverrides = <String, int>{};

  /// Optional gate awaited before answering a request.
  Future<void> Function(String url, int? rangeStart)? onRequest;

  final List<({String url, int? rangeStart})> requests =
      <({String url, int? rangeStart})>[];

  bool closed = false;

  /// Registers a gzip body for every file of [catalog] (optionally only [codes]).
  void serveCatalog(TranslationCatalog catalog, {List<String>? codes}) {
    for (final bundle in catalog.bundles) {
      if (codes != null && !codes.contains(bundle.code)) continue;
      for (final direction in bundle.directions) {
        for (final file in direction.files) {
          bodies[catalog.remoteUrl(file)] = gzip.encode(
            utf8.encode('served:${bundle.code}/${direction.direction}/${file.fileName}'),
          );
        }
      }
    }
  }

  @override
  Future<BundleFetchResponse> get(String url, {int? rangeStart}) async {
    requests.add((url: url, rangeStart: rangeStart));
    final gate = onRequest;
    if (gate != null) await gate(url, rangeStart);
    final override = statusOverrides[url];
    if (override != null) {
      return BundleFetchResponse(
        statusCode: override,
        contentLength: 0,
        stream: const Stream<List<int>>.empty(),
      );
    }
    final body = bodies[url];
    if (body == null) {
      return BundleFetchResponse(
        statusCode: 404,
        contentLength: 0,
        stream: const Stream<List<int>>.empty(),
      );
    }
    final start = rangeStart ?? 0;
    if (start < 0 || start > body.length) {
      return BundleFetchResponse(
        statusCode: 416,
        contentLength: 0,
        stream: const Stream<List<int>>.empty(),
      );
    }
    if (start > 0) {
      final slice = body.sublist(start);
      return BundleFetchResponse(
        statusCode: 206,
        contentLength: slice.length,
        stream: Stream<List<int>>.value(slice),
      );
    }
    return BundleFetchResponse(
      statusCode: 200,
      contentLength: body.length,
      stream: Stream<List<int>>.value(body),
    );
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

/// Creates a unique temp root for a [TranslationBundleStore], deleted on test
/// teardown.
Directory createTempBundleRoot([String prefix = 'lexilearn_translation_']) {
  final root = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() async {
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {
      // Best effort; the OS temp cleaner handles stragglers.
    }
  });
  return root;
}
