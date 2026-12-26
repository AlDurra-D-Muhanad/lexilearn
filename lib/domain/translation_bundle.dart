/// The offline translation catalog: bundle, direction and file descriptions.
///
/// Pure Dart, no Flutter imports. The models here are the parsed form of
/// `assets/translation/catalog.json`, which `tool/build_translation_catalog.dart`
/// builds from the Firefox Bergamot `models.json` manifest. The app ships one
/// bidirectional bundle per language (`<lang><==>EN`): two directions,
/// `<lang>-en` and `en-<lang>`, each holding a model, a lexical shortlist and
/// either one vocabulary file or a source/target vocabulary pair.
///
/// **Parsing is defensive.** A catalog read from disk is untrusted input in
/// the sense that a truncated or hand-edited file must fail with a
/// [FormatException] that says which field is wrong, not with a `TypeError`
/// deep inside the UI. Every `fromJson` factory checks the type of every field
/// it reads.
library;

import 'dart:convert';

/// One file of one direction: where it comes from and what it must hash to.
class TranslationFileSpec {
  const TranslationFileSpec({
    required this.part,
    required this.remotePath,
    required this.fileName,
    this.uncompressedSize,
    this.uncompressedHash,
  });

  /// Parses one file spec object from the catalog JSON.
  factory TranslationFileSpec.fromJson(
    Map<String, dynamic> json, {
    String where = 'file',
  }) {
    return TranslationFileSpec(
      part: _requireString(json, 'part', where),
      remotePath: _requireString(json, 'path', where),
      fileName: _requireString(json, 'fileName', where),
      uncompressedSize: _optionalNonNegativeInt(
        json,
        'uncompressedSize',
        where,
      ),
      uncompressedHash: _optionalString(json, 'uncompressedHash', where),
    );
  }

  /// The role in the direction: `model`, `lexicalShortlist`, `vocab`,
  /// `srcVocab` or `trgVocab`.
  final String part;

  /// Path relative to the catalog's `baseUrl`, unchanged from the manifest.
  /// Remote objects are gzip-compressed, so it ends in `.gz`.
  final String remotePath;

  /// Basename of [remotePath] with the trailing `.gz` removed; the name the
  /// decompressed file gets on disk.
  final String fileName;

  /// Uncompressed byte length when known (`model` always; every bundled
  /// Arabic file). `null` when the manifest does not carry it.
  final int? uncompressedSize;

  /// Lowercase hex SHA-256 of the uncompressed bytes when known; `null`
  /// otherwise.
  final String? uncompressedHash;

  bool get isModel => part == 'model';

  bool get isShortlist => part == 'lexicalShortlist';

  bool get isVocab =>
      part == 'vocab' || part == 'srcVocab' || part == 'trgVocab';
}

/// One direction of a bundle: `<lang>-en` (`toEnglish`) or `en-<lang>`.
class TranslationDirectionSpec {
  const TranslationDirectionSpec({
    required this.direction,
    required this.from,
    required this.to,
    required this.architecture,
    required this.releaseStatus,
    required this.files,
  });

  /// Parses one direction object from the catalog JSON.
  factory TranslationDirectionSpec.fromJson(
    Map<String, dynamic> json, {
    String where = 'direction',
  }) {
    final rawFiles = json['files'];
    if (rawFiles is! List) {
      throw FormatException('$where.files must be a list');
    }
    final files = <TranslationFileSpec>[];
    for (var i = 0; i < rawFiles.length; i++) {
      final rawFile = rawFiles[i];
      if (rawFile is! Map<String, dynamic>) {
        throw FormatException('$where.files[$i] must be an object');
      }
      files.add(
        TranslationFileSpec.fromJson(rawFile, where: '$where.files[$i]'),
      );
    }
    return TranslationDirectionSpec(
      direction: _requireString(json, 'direction', where),
      from: _requireString(json, 'from', where),
      to: _requireString(json, 'to', where),
      architecture: _requireString(json, 'architecture', where),
      releaseStatus: _optionalString(json, 'releaseStatus', where),
      files: List<TranslationFileSpec>.unmodifiable(files),
    );
  }

  /// The manifest direction key, e.g. `ar-en`.
  final String direction;

  /// Source language code.
  final String from;

  /// Target language code.
  final String to;

  /// Selected variant architecture, e.g. `base-memory`.
  final String architecture;

  /// Selected variant release status, e.g. `Release` or `Release Android`.
  final String? releaseStatus;

  /// Every part of this direction, in catalog order: model, lexical
  /// shortlist, then vocabulary.
  final List<TranslationFileSpec> files;

  /// The `model` file. Throws [StateError] when the direction has none.
  TranslationFileSpec get model {
    for (final file in files) {
      if (file.part == 'model') return file;
    }
    throw StateError('Direction "$direction" has no model file');
  }

  /// The `lexicalShortlist` file. Throws [StateError] when missing.
  TranslationFileSpec get shortlist {
    for (final file in files) {
      if (file.part == 'lexicalShortlist') return file;
    }
    throw StateError('Direction "$direction" has no lexicalShortlist file');
  }

  /// The vocabulary files in order: `[vocab]`, or `[srcVocab, trgVocab]` for
  /// split-vocabulary directions. Unmodifiable.
  List<TranslationFileSpec> get vocabs {
    final result = <TranslationFileSpec>[];
    for (final part in const <String>['vocab', 'srcVocab', 'trgVocab']) {
      for (final file in files) {
        if (file.part == part) result.add(file);
      }
    }
    return List<TranslationFileSpec>.unmodifiable(result);
  }

  /// Every file of this direction; alias of [files].
  Iterable<TranslationFileSpec> get allFiles => files;
}

/// One bidirectional language bundle: `<lang>-en` plus `en-<lang>`.
class TranslationBundleSpec {
  const TranslationBundleSpec({
    required this.code,
    required this.nameAr,
    required this.nameEn,
    required this.label,
    required this.toEnglish,
    required this.fromEnglish,
    this.isBundled = false,
  });

  /// Parses one bundle object from the catalog JSON.
  ///
  /// [isBundled] is supplied by [TranslationCatalog.fromJson] (`code ==
  /// bundledLanguage`); it is not stored in each bundle object.
  factory TranslationBundleSpec.fromJson(
    Map<String, dynamic> json, {
    required bool isBundled,
    String where = 'bundle',
  }) {
    final code = _requireString(json, 'code', where);
    final rawDirections = json['directions'];
    if (rawDirections is! Map<String, dynamic>) {
      throw FormatException('$where.directions must be an object');
    }
    final rawToEnglish = rawDirections['toEnglish'];
    if (rawToEnglish is! Map<String, dynamic>) {
      throw FormatException('$where.directions.toEnglish must be an object');
    }
    final rawFromEnglish = rawDirections['fromEnglish'];
    if (rawFromEnglish is! Map<String, dynamic>) {
      throw FormatException('$where.directions.fromEnglish must be an object');
    }
    return TranslationBundleSpec(
      code: code,
      nameAr: _requireString(json, 'nameAr', where),
      nameEn: _requireString(json, 'nameEn', where),
      label: _requireString(json, 'label', where),
      isBundled: isBundled,
      toEnglish: TranslationDirectionSpec.fromJson(
        rawToEnglish,
        where: '$where.directions.toEnglish',
      ),
      fromEnglish: TranslationDirectionSpec.fromJson(
        rawFromEnglish,
        where: '$where.directions.fromEnglish',
      ),
    );
  }

  /// Language code as used in the catalog, e.g. `ar`, `zh_hant`.
  final String code;

  /// Arabic display name.
  final String nameAr;

  /// English display name.
  final String nameEn;

  /// Bundle label, e.g. `AR<==>EN`, `ZH-HANT<==>EN`.
  final String label;

  /// Whether this bundle ships inside the app (true only for the catalog's
  /// `bundledLanguage`).
  final bool isBundled;

  /// The direction that translates this language into English.
  final TranslationDirectionSpec toEnglish;

  /// The direction that translates English into this language.
  final TranslationDirectionSpec fromEnglish;

  /// Both directions, in download order: `[toEnglish, fromEnglish]`.
  List<TranslationDirectionSpec> get directions =>
      List<TranslationDirectionSpec>.unmodifiable(
        <TranslationDirectionSpec>[toEnglish, fromEnglish],
      );

  /// [toEnglish] when [toEnglish] is true, otherwise [fromEnglish].
  TranslationDirectionSpec directionFor({required bool toEnglish}) =>
      toEnglish ? this.toEnglish : fromEnglish;
}

/// The parsed `catalog.json`: base URL, version and all bundles.
class TranslationCatalog {
  TranslationCatalog({
    required this.generated,
    required this.catalogVersion,
    required this.baseUrl,
    required this.bundledLanguage,
    required List<TranslationBundleSpec> bundles,
  }) : bundles = List<TranslationBundleSpec>.unmodifiable(bundles),
       _byCode = <String, TranslationBundleSpec>{
         for (final bundle in bundles) bundle.code: bundle,
       };

  /// Parses a decoded catalog JSON object.
  ///
  /// Throws [FormatException] on any missing or mistyped field, or on
  /// duplicate bundle codes. `isBundled` is set on each bundle iff its code
  /// equals `bundledLanguage`. The bundled bundle is not required to be
  /// present here; [bundled] reports its absence with a [StateError].
  factory TranslationCatalog.fromJson(Map<String, dynamic> json) {
    const where = 'catalog';
    final bundledLanguage = _requireString(json, 'bundledLanguage', where);
    final rawBundles = json['bundles'];
    if (rawBundles is! List) {
      throw const FormatException('catalog.bundles must be a list');
    }
    final bundles = <TranslationBundleSpec>[];
    final seen = <String>{};
    for (var i = 0; i < rawBundles.length; i++) {
      final rawBundle = rawBundles[i];
      if (rawBundle is! Map<String, dynamic>) {
        throw FormatException('catalog.bundles[$i] must be an object');
      }
      final bundle = TranslationBundleSpec.fromJson(
        rawBundle,
        isBundled: false,
        where: 'catalog.bundles[$i]',
      );
      if (!seen.add(bundle.code)) {
        throw FormatException(
          'catalog.bundles[$i]: duplicate bundle code "${bundle.code}"',
        );
      }
      bundles.add(
        bundle.code == bundledLanguage
            ? TranslationBundleSpec(
                code: bundle.code,
                nameAr: bundle.nameAr,
                nameEn: bundle.nameEn,
                label: bundle.label,
                toEnglish: bundle.toEnglish,
                fromEnglish: bundle.fromEnglish,
                isBundled: true,
              )
            : bundle,
      );
    }
    return TranslationCatalog(
      generated: _requireString(json, 'generated', where),
      catalogVersion: _requireString(json, 'catalogVersion', where),
      baseUrl: _requireString(json, 'baseUrl', where),
      bundledLanguage: bundledLanguage,
      bundles: bundles,
    );
  }

  /// Parses a catalog JSON string. Throws [FormatException] on malformed JSON
  /// or a missing/mistyped field.
  factory TranslationCatalog.fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('Invalid translation catalog JSON: ${error.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Translation catalog root must be an object');
    }
    return TranslationCatalog.fromJson(decoded);
  }

  /// Timestamp the manifest was generated at.
  final String generated;

  /// Version compared against installed bundle manifests; equals [generated].
  final String catalogVersion;

  /// Storage root the remote `.gz` paths are relative to.
  final String baseUrl;

  /// Code of the bundle shipped in the app (Arabic).
  final String bundledLanguage;

  /// Every bundle, `ar` first then alphabetically by code. Unmodifiable.
  final List<TranslationBundleSpec> bundles;

  final Map<String, TranslationBundleSpec> _byCode;

  /// The bundle with [code], or `null` when the catalog has no such bundle.
  TranslationBundleSpec? byCode(String code) => _byCode[code];

  /// The bundled bundle ([bundledLanguage]). Throws [StateError] when the
  /// catalog does not contain it.
  TranslationBundleSpec get bundled {
    final bundle = _byCode[bundledLanguage];
    if (bundle == null) {
      throw StateError(
        'Bundled language "$bundledLanguage" is not in the catalog',
      );
    }
    return bundle;
  }

  /// Total file specs across both directions of every bundle.
  int get totalFiles {
    var total = 0;
    for (final bundle in bundles) {
      total += bundle.toEnglish.files.length + bundle.fromEnglish.files.length;
    }
    return total;
  }

  /// Full download URL of [file]: [baseUrl] joined with its remote path.
  String remoteUrl(TranslationFileSpec file) => baseUrl.endsWith('/')
      ? baseUrl + file.remotePath
      : '$baseUrl/${file.remotePath}';
}

String _requireString(Map<String, dynamic> json, String key, String where) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('$where.$key must be a non-empty string');
  }
  return value;
}

String? _optionalString(Map<String, dynamic> json, String key, String where) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String || value.isEmpty) {
    throw FormatException('$where.$key must be a non-empty string or null');
  }
  return value;
}

int? _optionalNonNegativeInt(
  Map<String, dynamic> json,
  String key,
  String where,
) {
  final value = json[key];
  if (value == null) return null;
  if (value is! int || value < 0) {
    throw FormatException('$where.$key must be a non-negative integer or null');
  }
  return value;
}
