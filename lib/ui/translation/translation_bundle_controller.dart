import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/data/vocab_repository.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/ui/translator/translator_runtime.dart';

/// Settings key that remembers which translation bundle the user picked.
const String translationBundleSettingKey = 'translation_bundle';

/// What the Home translator shows for its last request.
enum TranslationStatus { idle, translating, done, failed }

/// Owns the installed translation bundles, the active one, downloads and the
/// on-device translator state.
///
/// The study packs have their own controllers; this one is only about
/// translation: the catalog, which languages are installed on disk, which one
/// is active, download/delete operations and the last translation request.
class TranslationBundleController extends ChangeNotifier {
  TranslationBundleController({
    required this.catalog,
    required TranslationBundleStore store,
    required BundleDownloader downloader,
    required VocabRepository repository,
    TranslatorRuntime? runtime,
  })  :
        // Named parameters keep their public names; the fields stay private.
        // ignore: prefer_initializing_formals
        _store = store,
        // ignore: prefer_initializing_formals
        _downloader = downloader,
        // ignore: prefer_initializing_formals
        _repository = repository,
        _runtime = runtime ?? MethodChannelTranslatorRuntime(),
        _enabled = true {
    _installed = _bundledInstalled(catalog);
    _activeCode = _defaultActiveCode();
  }

  /// A no-op controller for tests and stand-ins that do not exercise
  /// translation. It exposes only the bundled Arabic bundle and never touches
  /// files, settings or the network.
  factory TranslationBundleController.disabled({
    required VocabRepository repository,
  }) {
    final controller = TranslationBundleController._disabled(repository);
    controller._installed =
        controller._bundledInstalled(controller.catalog);
    controller._activeCode = controller._defaultActiveCode();
    controller._loaded = true;
    return controller;
  }

  TranslationBundleController._disabled(this._repository)
      : catalog = _fallbackCatalog,
        _store = null,
        _downloader = null,
        _runtime = null,
        _enabled = false,
        _loaded = true;

  /// The parsed `assets/translation/catalog.json`.
  final TranslationCatalog catalog;

  final TranslationBundleStore? _store;
  final BundleDownloader? _downloader;
  final VocabRepository _repository;
  final TranslatorRuntime? _runtime;
  final bool _enabled;

  Set<String> _installed = <String>{};
  final Map<String, BundleDownloadProgress> _progress =
      <String, BundleDownloadProgress>{};
  final Map<String, String> _errors = <String, String>{};
  final Set<String> _cancelled = <String>{};
  String _activeCode = '';
  bool _loaded = false;
  bool _disposed = false;

  /// The bundles this controller offers. The full catalog when enabled; only
  /// the bundled bundle for the no-op stand-in.
  List<TranslationBundleSpec> get bundles =>
      _enabled ? catalog.bundles : <TranslationBundleSpec>[activeBundle];

  /// The bundles currently installed on this device, catalog order.
  List<TranslationBundleSpec> get installedBundles => <TranslationBundleSpec>[
        for (final bundle in bundles)
          if (_installed.contains(bundle.code)) bundle,
      ];

  /// Whether [load] has finished reading the install state.
  bool get loaded => _loaded;

  /// Language code of the active bundle.
  String get activeCode => _activeCode;

  /// The active bundle. Never null: the catalog always has at least the
  /// bundled bundle or the fallback Arabic one.
  TranslationBundleSpec get activeBundle =>
      catalog.byCode(_activeCode) ?? _bundledBundle;

  /// The bundled Arabic bundle.
  TranslationBundleSpec get _bundledBundle =>
      catalog.byCode(catalog.bundledLanguage) ?? catalog.bundles.first;

  Set<String> _bundledInstalled(TranslationCatalog catalog) => <String>{
        if (catalog.byCode(catalog.bundledLanguage) != null)
          catalog.bundledLanguage else if (catalog.bundles.isNotEmpty)
          catalog.bundles.first.code,
      };

  String _defaultActiveCode() => _bundledBundle.code;

  String _fallbackInstalled() {
    for (final bundle in bundles) {
      if (_installed.contains(bundle.code)) return bundle.code;
    }
    return _bundledBundle.code;
  }

  /// Whether [dispose] has run. Mirrors the lifecycle a widget test checks when
  /// the app tears down a controller it was handed.
  bool get isClosed => _disposed;

  bool isInstalled(String code) => _installed.contains(code);

  bool isDownloading(String code) => _progress.containsKey(code);

  /// Overall progress (`0.0..1.0`) of the download in flight for [code].
  double progressOf(String code) => _progress[code]?.fraction ?? 0;

  /// Human-readable diagnostic for the last failed download of [code], if
  /// any. The management screen translates it to an Arabic sentence.
  String? errorFor(String code) => _errors[code];

  void dismissError(String code) {
    if (_errors.remove(code) == null) return;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Reads installed bundles and the remembered active bundle from disk.
  ///
  /// Safe to call more than once. Failure leaves the bundled bundle active and
  /// still marks the controller loaded.
  Future<void> load() async {
    if (!_enabled || _disposed) return;
    try {
      final installed = await _store!.installedCodes(catalog);
      String? stored;
      try {
        stored = await _repository.setting(translationBundleSettingKey);
      } catch (_) {
        stored = null;
      }
      if (_disposed) return;
      _installed = installed;
      if (stored != null &&
          _installed.contains(stored) &&
          catalog.byCode(stored) != null) {
        _activeCode = stored;
      } else {
        _activeCode = _fallbackInstalled();
      }
      _loaded = true;
      _notify();
    } catch (_) {
      if (_disposed) return;
      _loaded = true;
      _notify();
    }
  }

  /// Makes [code] the active bundle. Only installed bundles can be selected.
  Future<bool> selectBundle(String code) async {
    if (!_enabled || _disposed || !_installed.contains(code)) return false;
    if (catalog.byCode(code) == null) return false;
    if (_activeCode == code) return true;
    _activeCode = code;
    _clearTranslationState(markTranslating: false);
    _notify();
    try {
      await _repository.setSetting(translationBundleSettingKey, code);
    } catch (_) {
      // The choice stays active for this session even if persisting failed.
    }
    return true;
  }

  /// Downloads every file of [code]'s bidirectional bundle and installs it.
  Future<void> downloadBundle(String code) async {
    if (!_enabled || _disposed) return;
    final bundle = catalog.byCode(code);
    if (bundle == null) return;
    if (_installed.contains(code) || _progress.containsKey(code)) return;
    final fileCount =
        bundle.toEnglish.files.length + bundle.fromEnglish.files.length;
    _cancelled.remove(code);
    _errors.remove(code);
    _progress[code] = BundleDownloadProgress(
      code: code,
      fileName: '',
      fileIndex: 0,
      fileCount: fileCount,
      bytesReceived: 0,
      bytesTotal: null,
      fraction: 0,
    );
    _notify();
    try {
      await _downloader!.downloadBundle(
        bundle,
        catalog,
        onProgress: (progress) {
          if (_disposed || !_progress.containsKey(code)) return;
          _progress[code] = progress;
          _notify();
        },
        isCancelled: () => _disposed || _cancelled.contains(code),
      );
      final installed = await _store!.installedCodes(catalog);
      if (_disposed) return;
      _installed = installed;
      _progress.remove(code);
      _cancelled.remove(code);
      if (!installed.contains(code)) {
        _errors[code] = 'The downloaded files failed verification';
      }
      _notify();
    } on BundleDownloadCancelledException {
      if (_disposed) return;
      _progress.remove(code);
      _cancelled.remove(code);
      _notify();
    } on BundleDownloadException catch (error) {
      if (_disposed) return;
      _progress.remove(code);
      _cancelled.remove(code);
      _errors[code] = error.message;
      _notify();
    } catch (_) {
      if (_disposed) return;
      _progress.remove(code);
      _cancelled.remove(code);
      _errors[code] = 'Download failed';
      _notify();
    }
  }

  /// Stops the download in flight for [code], keeping `.part` files so a later
  /// download resumes.
  void cancelDownload(String code) {
    if (_disposed || !_progress.containsKey(code)) return;
    _cancelled.add(code);
  }

  /// Deletes a downloaded bundle. The bundled bundle cannot be deleted.
  ///
  /// When the deleted bundle was active, the active language falls back to an
  /// installed bundle (the bundled Arabic one when present) and that choice is
  /// persisted.
  Future<void> deleteBundle(String code) async {
    if (!_enabled || _disposed) return;
    final bundle = catalog.byCode(code);
    if (bundle == null || bundle.code == catalog.bundledLanguage) return;
    if (_progress.containsKey(code)) return;
    await _store!.deleteBundle(code);
    final installed = await _store.installedCodes(catalog);
    if (_disposed) return;
    _installed = installed;
    _errors.remove(code);
    if (!_installed.contains(_activeCode)) {
      _activeCode = _fallbackInstalled();
      _clearTranslationState(markTranslating: false);
      try {
        await _repository.setSetting(translationBundleSettingKey, _activeCode);
      } catch (_) {
        // Fallback stays active for this session.
      }
    }
    _notify();
  }

  /// The model files the WebView host serves for one direction of [bundle].
  TranslationModelFiles modelFilesFor(
    TranslationBundleSpec bundle,
    TranslationDirectionSpec direction,
  ) {
    final base = bundle.isBundled
        ? '/assets/translation/${bundle.code}'
        : '/models/${bundle.code}';
    final prefix = '$base/${direction.direction}';
    return TranslationModelFiles(
      model: '$prefix/${direction.model.fileName}',
      shortlist: '$prefix/${direction.shortlist.fileName}',
      vocabs: <String>[
        for (final vocab in direction.vocabs) '$prefix/${vocab.fileName}',
      ],
    );
  }

  // --- translation state -----------------------------------------------------

  TranslationStatus _status = TranslationStatus.idle;
  String _sourceText = '';
  String _translatedText = '';
  bool _translatedToEnglish = false;
  String? _translationError;
  int _requestSerial = 0;

  TranslationStatus get status => _status;
  bool get isTranslating => _status == TranslationStatus.translating;
  String get sourceText => _sourceText;
  String get translatedText => _translatedText;
  bool get translatedToEnglish => _translatedToEnglish;
  String? get translationError => _translationError;

  void _clearTranslationState({bool markTranslating = false}) {
    _requestSerial++;
    _status = TranslationStatus.idle;
    _sourceText = '';
    _translatedText = '';
    _translationError = null;
    if (markTranslating) _status = TranslationStatus.translating;
  }

  /// Drops the current result/error and invalidates any request in flight.
  void clearTranslation() {
    if (_disposed) return;
    if (_status == TranslationStatus.idle &&
        _sourceText.isEmpty &&
        _translatedText.isEmpty &&
        _translationError == null) {
      return;
    }
    _clearTranslationState();
    _notify();
  }

  /// Translates [text] with the active bundle, [toEnglish] picking the
  /// direction. The result is exposed through [status] and the getters above.
  Future<void> translate(String text, {required bool toEnglish}) async {
    if (_disposed) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      clearTranslation();
      return;
    }
    if (!_enabled) {
      _requestSerial++;
      _sourceText = trimmed;
      _translatedText = '';
      _translationError = 'الترجمة غير متاحة في هذه النسخة.';
      _status = TranslationStatus.failed;
      _notify();
      return;
    }
    if (!_installed.contains(_activeCode)) {
      _requestSerial++;
      _sourceText = trimmed;
      _translatedText = '';
      _translationError = 'الحزمة النشطة غير مثبتة. اختر حزمة أخرى.';
      _status = TranslationStatus.failed;
      _notify();
      return;
    }
    final serial = ++_requestSerial;
    final bundle = activeBundle;
    final direction = bundle.directionFor(toEnglish: toEnglish);
    _status = TranslationStatus.translating;
    _sourceText = trimmed;
    _translatedText = '';
    _translationError = null;
    _notify();
    try {
      final runtime = _runtime!;
      await runtime.initialize();
      if (_disposed || serial != _requestSerial) return;
      final translated = await runtime.translate(
        from: direction.from,
        to: direction.to,
        text: trimmed,
        files: modelFilesFor(bundle, direction),
      );
      if (_disposed || serial != _requestSerial) return;
      _translatedText = translated;
      _translatedToEnglish = toEnglish;
      _status = TranslationStatus.done;
      _notify();
    } on TranslatorRuntimeException catch (error) {
      if (_disposed || serial != _requestSerial) return;
      _translatedText = '';
      _translationError = arabicRuntimeError(error);
      _status = TranslationStatus.failed;
      _notify();
    } catch (_) {
      if (_disposed || serial != _requestSerial) return;
      _translatedText = '';
      _translationError = 'تعذّر إكمال الترجمة. حاول مرة أخرى.';
      _status = TranslationStatus.failed;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _requestSerial++;
    final runtime = _runtime;
    if (runtime != null) {
      unawaited(runtime.dispose().catchError((Object _) {}));
    }
    super.dispose();
  }
}

/// Maps a technical runtime failure to the sentence the translator shows.
String arabicRuntimeError(TranslatorRuntimeException error) {
  final message = error.message.toLowerCase();
  if (message.contains('timed out') || message.contains('timeout')) {
    return 'انتهت مهلة الترجمة. حاول مرة أخرى.';
  }
  if (message.contains('not available') || message.contains('missing')) {
    return 'الترجمة غير متاحة على هذا الجهاز.';
  }
  if (message.contains('model') ||
      message.contains('vocab') ||
      message.contains('file')) {
    return 'تعذّر تجهيز ملفات الترجمة. أعد تنزيل الحزمة.';
  }
  return 'تعذّر إكمال الترجمة. حاول مرة أخرى.';
}

/// A minimal Arabic-only catalog used by [TranslationBundleController.disabled]
/// so stand-ins can build Home without loading `assets/translation/catalog.json`.
final TranslationCatalog _fallbackCatalog = () {
  const direction = TranslationDirectionSpec(
    direction: 'ar-en',
    from: 'ar',
    to: 'en',
    architecture: '',
    releaseStatus: null,
    files: <TranslationFileSpec>[],
  );
  const reverse = TranslationDirectionSpec(
    direction: 'en-ar',
    from: 'en',
    to: 'ar',
    architecture: '',
    releaseStatus: null,
    files: <TranslationFileSpec>[],
  );
  return TranslationCatalog(
    generated: '',
    catalogVersion: '',
    baseUrl: '',
    bundledLanguage: 'ar',
    bundles: const <TranslationBundleSpec>[
      TranslationBundleSpec(
        code: 'ar',
        nameAr: 'العربية',
        nameEn: 'Arabic',
        label: 'AR<==>EN',
        isBundled: true,
        toEnglish: direction,
        fromEnglish: reverse,
      ),
    ],
  );
}();
