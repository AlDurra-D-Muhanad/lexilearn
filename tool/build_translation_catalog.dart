/// Builds `assets/translation/catalog.json` from the Firefox Bergamot
/// `models.json` manifest.
///
/// Usage:
///   dart run tool/build_translation_catalog.dart [manifestPath] [outputPath]
///
/// `manifestPath` defaults to `C:\Users\user\Desktop\models.json` and
/// `outputPath` defaults to `assets/translation/catalog.json` (relative to the
/// current directory, which is the project root when run from the project).
///
/// ## Selection rule
///
/// The manifest lists single directions (`<from>-<to>`), each with several
/// architecture/release variants. The app ships **one bidirectional bundle per
/// language**: `<lang><==>EN`, holding the two directions `<lang>-en` and
/// `en-<lang>`.
///
/// A language (other than `en`) is included only when:
///
///  * the manifest has **both** directions `<lang>-en` and `en-<lang>`, and
///  * **both** directions have at least one usable stable variant.
///
/// "Stable" means the variant's `releaseStatus` is exactly `Release` or
/// `Release Android`. `None`/`null`, `Nightly` and `Release Desktop` are not
/// stable for the app's purposes and are never selected. With the shipped
/// manifest this selects **54 bundles** and leaves out `az`, `bs`, `hr`, `sr`,
/// `hbs` and `nn`, each of which is missing a stable variant in one direction
/// (or both, for `nn`).
///
/// For each direction the variant is chosen among the stable ones by:
///
///  1. architecture preference: `base-memory`, then `base`, then `tiny`;
///  2. within the same architecture, `Release` before `Release Android`.
///
/// Every file of the selected variant is recorded in a fixed part order:
/// `model`, `lexicalShortlist`, then `vocab`, or `srcVocab` followed by
/// `trgVocab` for the split-vocabulary directions. A selected variant missing
/// a required part - `model`, `lexicalShortlist`, and either `vocab` or both
/// `srcVocab` and `trgVocab` - fails the build.
///
/// ## Bundled Arabic bundle
///
/// Arabic (`ar`) is the one bundle shipped uncompressed inside the APK under
/// `assets/translation/ar/<direction>/<fileName>`. For its six files the
/// builder reads the actual asset bytes and records their real byte size and
/// lowercase hex SHA-256 on every file (the manifest only carries those fields
/// for the `model` part). For the model it also checks that the asset agrees
/// with the manifest's `uncompressedSize` / `uncompressedHash`.
///
/// All other bundles are downloaded on demand. Their file sizes/hashes come
/// from the manifest where present (`model` only) and are `null` otherwise.
/// The output is deterministic: the manifest's `generated` timestamp is reused
/// as both `generated` and `catalogVersion`, bundles are ordered with `ar`
/// first and then alphabetically by code, and no build-time clock is read.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Default manifest path on the build machine.
const String defaultManifestPath = r'C:\Users\user\Desktop\models.json';

/// Default output path, relative to the project root / current directory.
const String defaultOutputPath = 'assets/translation/catalog.json';

/// Directory holding the bundled Arabic uncompressed assets, relative to the
/// project root / current directory.
const String defaultBundledAssetsDir = 'assets/translation/ar';

/// The language whose bundle ships inside the app.
const String bundledLanguage = 'ar';

/// The only `releaseStatus` values that count as stable.
const Set<String> stableReleaseStatuses = <String>{
  'Release',
  'Release Android',
};

/// Fixed part order inside a direction's `files` list.
const List<String> filePartOrder = <String>[
  'model',
  'lexicalShortlist',
  'vocab',
  'srcVocab',
  'trgVocab',
];

/// Lower rank wins. Unknown architectures sort last but remain selectable.
const Map<String, int> architectureRank = <String, int>{
  'base-memory': 0,
  'base': 1,
  'tiny': 2,
};

/// Lower rank wins within the same architecture.
const Map<String, int> releaseStatusRank = <String, int>{
  'Release': 0,
  'Release Android': 1,
};

/// Arabic and English display names for every selectable language.
class LanguageNames {
  const LanguageNames(this.nameAr, this.nameEn);

  final String nameAr;
  final String nameEn;
}

/// The 54 languages that have a stable bidirectional bundle.
const Map<String, LanguageNames> languageNames = <String, LanguageNames>{
  'af': LanguageNames('الأفريقانية', 'Afrikaans'),
  'ar': LanguageNames('العربية', 'Arabic'),
  'be': LanguageNames('البيلاروسية', 'Belarusian'),
  'bg': LanguageNames('البلغارية', 'Bulgarian'),
  'bn': LanguageNames('البنغالية', 'Bengali'),
  'ca': LanguageNames('الكتالونية', 'Catalan'),
  'cs': LanguageNames('التشيكية', 'Czech'),
  'da': LanguageNames('الدنماركية', 'Danish'),
  'de': LanguageNames('الألمانية', 'German'),
  'el': LanguageNames('اليونانية', 'Greek'),
  'es': LanguageNames('الإسبانية', 'Spanish'),
  'et': LanguageNames('الإستونية', 'Estonian'),
  'eu': LanguageNames('الباسكية', 'Basque'),
  'fa': LanguageNames('الفارسية', 'Persian'),
  'fi': LanguageNames('الفنلندية', 'Finnish'),
  'fr': LanguageNames('الفرنسية', 'French'),
  'gl': LanguageNames('الغاليسية', 'Galician'),
  'gu': LanguageNames('الغوجاراتية', 'Gujarati'),
  'he': LanguageNames('العبرية', 'Hebrew'),
  'hi': LanguageNames('الهندية', 'Hindi'),
  'hu': LanguageNames('المجرية', 'Hungarian'),
  'id': LanguageNames('الإندونيسية', 'Indonesian'),
  'is': LanguageNames('الآيسلندية', 'Icelandic'),
  'it': LanguageNames('الإيطالية', 'Italian'),
  'ja': LanguageNames('اليابانية', 'Japanese'),
  'kn': LanguageNames('الكانادية', 'Kannada'),
  'ko': LanguageNames('الكورية', 'Korean'),
  'lt': LanguageNames('الليتوانية', 'Lithuanian'),
  'lv': LanguageNames('اللاتفية', 'Latvian'),
  'ml': LanguageNames('الماليالامية', 'Malayalam'),
  'mr': LanguageNames('الماراثية', 'Marathi'),
  'ms': LanguageNames('الملايوية', 'Malay'),
  'nb': LanguageNames('النرويجية (بوكمول)', 'Norwegian Bokmål'),
  'nl': LanguageNames('الهولندية', 'Dutch'),
  'no': LanguageNames('النرويجية', 'Norwegian'),
  'pl': LanguageNames('البولندية', 'Polish'),
  'pt': LanguageNames('البرتغالية', 'Portuguese'),
  'ro': LanguageNames('الرومانية', 'Romanian'),
  'ru': LanguageNames('الروسية', 'Russian'),
  'sk': LanguageNames('السلوفاكية', 'Slovak'),
  'sl': LanguageNames('السلوفينية', 'Slovenian'),
  'sq': LanguageNames('الألبانية', 'Albanian'),
  'sv': LanguageNames('السويدية', 'Swedish'),
  'ta': LanguageNames('التاميلية', 'Tamil'),
  'te': LanguageNames('التيلوغوية', 'Telugu'),
  'th': LanguageNames('التايلاندية', 'Thai'),
  'tl': LanguageNames('التاغالوغية', 'Tagalog'),
  'tr': LanguageNames('التركية', 'Turkish'),
  'ug': LanguageNames('الأويغورية', 'Uyghur'),
  'uk': LanguageNames('الأوكرانية', 'Ukrainian'),
  'ur': LanguageNames('الأردية', 'Urdu'),
  'vi': LanguageNames('الفيتنامية', 'Vietnamese'),
  'zh': LanguageNames('الصينية (المبسطة)', 'Chinese (Simplified)'),
  'zh_hant': LanguageNames('الصينية (التقليدية)', 'Chinese (Traditional)'),
};

/// `AR<==>EN`, `ZH-HANT<==>EN`, ...
String bundleLabel(String code) =>
    '${code.toUpperCase().replaceAll('_', '-')}<==>EN';

/// Encodes [catalog] as pretty UTF-8-friendly JSON with a trailing newline.
///
/// `JsonEncoder` leaves non-ASCII characters (the Arabic names) unescaped, so
/// they land in the file as real UTF-8.
String encodeCatalog(Map<String, dynamic> catalog) =>
    '${const JsonEncoder.withIndent('  ').convert(catalog)}\n';

/// Picks the preferred stable variant of one direction, or `null` when the
/// list has no stable variant.
///
/// Stable means `releaseStatus` is `Release` or `Release Android`. Preference
/// order is `base-memory` > `base` > `tiny`, then `Release` > `Release Android`
/// inside the same architecture. Ties keep the variant listed first.
Map<String, dynamic>? selectVariant(String direction, Object? rawVariants) {
  if (rawVariants is! List) {
    throw FormatException('$direction: variants must be a list');
  }
  Map<String, dynamic>? best;
  var bestArch = 1 << 30;
  var bestStatus = 1 << 30;
  for (final raw in rawVariants) {
    if (raw is! Map<String, dynamic>) {
      throw FormatException('$direction: variant must be an object');
    }
    final status = raw['releaseStatus'];
    if (status is! String || !stableReleaseStatuses.contains(status)) continue;
    final architecture = raw['architecture'];
    if (architecture is! String || architecture.isEmpty) {
      throw FormatException('$direction: architecture must be a string');
    }
    final archRank = architectureRank[architecture] ?? 99;
    final statusRank = releaseStatusRank[status] ?? 99;
    if (archRank < bestArch ||
        (archRank == bestArch && statusRank < bestStatus)) {
      best = raw;
      bestArch = archRank;
      bestStatus = statusRank;
    }
  }
  return best;
}

/// File name of a manifest path: basename with a trailing `.gz` removed.
String fileNameFromRemotePath(String path) {
  var base = p.posix.basename(path);
  if (base.endsWith('.gz')) base = base.substring(0, base.length - 3);
  return base;
}

/// Builds the catalog object from a decoded `models.json` manifest.
///
/// [bundledAssetsDir] points at the bundled `ar` asset directory (the one
/// holding `ar-en/` and `en-ar/`); [bundledLang] is the language treated as
/// bundled. Both are injectable for tests.
///
/// Throws [FormatException] on a malformed manifest and [StateError] when a
/// selected bundle lacks names, a required part, or a bundled asset file.
Map<String, dynamic> buildCatalog(
  Map<String, dynamic> manifest, {
  String bundledAssetsDir = defaultBundledAssetsDir,
  String bundledLang = bundledLanguage,
}) {
  final generated = manifest['generated'];
  if (generated is! String || generated.isEmpty) {
    throw const FormatException('manifest.generated must be a non-empty string');
  }
  final baseUrl = manifest['baseUrl'];
  if (baseUrl is! String || baseUrl.isEmpty) {
    throw const FormatException('manifest.baseUrl must be a non-empty string');
  }
  final rawModels = manifest['models'];
  if (rawModels is! Map<String, dynamic>) {
    throw const FormatException('manifest.models must be an object');
  }

  // Candidate languages: every `<lang>` that has `<lang>-en` in the manifest,
  // never `en` itself.
  final candidates = <String>[];
  for (final key in rawModels.keys) {
    if (!key.endsWith('-en')) continue;
    final lang = key.substring(0, key.length - 3);
    if (lang.isEmpty || lang == 'en') continue;
    if (!candidates.contains(lang)) candidates.add(lang);
  }
  candidates.sort();

  final selected = <({String code, Map<String, dynamic> toEnglish, Map<String, dynamic> fromEnglish})>[];
  for (final code in candidates) {
    final toEnglishKey = '$code-en';
    final fromEnglishKey = 'en-$code';
    if (!rawModels.containsKey(fromEnglishKey)) continue;
    final toEnglish = selectVariant(toEnglishKey, rawModels[toEnglishKey]);
    if (toEnglish == null) continue;
    final fromEnglish = selectVariant(fromEnglishKey, rawModels[fromEnglishKey]);
    if (fromEnglish == null) continue;
    selected.add((
      code: code,
      toEnglish: toEnglish,
      fromEnglish: fromEnglish,
    ));
  }

  // `ar` first, the rest alphabetically by code.
  selected.sort((a, b) {
    if (a.code == b.code) return 0;
    if (a.code == bundledLang) return -1;
    if (b.code == bundledLang) return 1;
    return a.code.compareTo(b.code);
  });

  final bundles = <Map<String, dynamic>>[];
  for (final entry in selected) {
    final code = entry.code;
    final names = languageNames[code];
    if (names == null) {
      throw StateError('No Arabic/English name registered for bundle "$code"');
    }
    final isBundled = code == bundledLang;
    final toEnglishKey = '$code-en';
    final fromEnglishKey = 'en-$code';
    bundles.add(<String, dynamic>{
      'code': code,
      'nameAr': names.nameAr,
      'nameEn': names.nameEn,
      'label': bundleLabel(code),
      'directions': <String, dynamic>{
        'toEnglish': _buildDirection(
          direction: toEnglishKey,
          from: code,
          to: 'en',
          variant: entry.toEnglish,
          bundledDirectionDir: isBundled
              ? p.join(bundledAssetsDir, toEnglishKey)
              : null,
        ),
        'fromEnglish': _buildDirection(
          direction: fromEnglishKey,
          from: 'en',
          to: code,
          variant: entry.fromEnglish,
          bundledDirectionDir: isBundled
              ? p.join(bundledAssetsDir, fromEnglishKey)
              : null,
        ),
      },
    });
  }

  return <String, dynamic>{
    'generated': generated,
    'catalogVersion': generated,
    'baseUrl': baseUrl,
    'bundledLanguage': bundledLang,
    'bundles': bundles,
  };
}

Map<String, dynamic> _buildDirection({
  required String direction,
  required String from,
  required String to,
  required Map<String, dynamic> variant,
  required String? bundledDirectionDir,
}) {
  final architecture = variant['architecture'];
  if (architecture is! String || architecture.isEmpty) {
    throw FormatException('$direction: selected variant has no architecture');
  }
  final releaseStatus = variant['releaseStatus'];
  if (releaseStatus is! String || !stableReleaseStatuses.contains(releaseStatus)) {
    throw FormatException('$direction: selected variant is not stable');
  }
  final rawFiles = variant['files'];
  if (rawFiles is! Map<String, dynamic>) {
    throw FormatException('$direction: variant.files must be an object');
  }

  // Validate the part set: model + lexicalShortlist + exactly one vocabulary
  // scheme, and no unrecognised parts (every entry must be recorded).
  for (final part in rawFiles.keys) {
    if (!filePartOrder.contains(part)) {
      throw FormatException('$direction: unknown file part "$part"');
    }
  }
  if (!rawFiles.containsKey('model')) {
    throw FormatException('$direction: missing required part "model"');
  }
  if (!rawFiles.containsKey('lexicalShortlist')) {
    throw FormatException('$direction: missing required part "lexicalShortlist"');
  }
  final hasVocab = rawFiles.containsKey('vocab');
  final hasSrcVocab = rawFiles.containsKey('srcVocab');
  final hasTrgVocab = rawFiles.containsKey('trgVocab');
  if (hasVocab && (hasSrcVocab || hasTrgVocab)) {
    throw FormatException(
      '$direction: has both "vocab" and split "srcVocab"/"trgVocab" parts',
    );
  }
  if (!hasVocab && !(hasSrcVocab && hasTrgVocab)) {
    throw FormatException(
      '$direction: missing required part "vocab" (or both "srcVocab" and "trgVocab")',
    );
  }

  final files = <Map<String, dynamic>>[];
  for (final part in filePartOrder) {
    if (!rawFiles.containsKey(part)) continue;
    files.add(_buildFileSpec(
      direction: direction,
      part: part,
      rawSpec: rawFiles[part],
      bundledDirectionDir: bundledDirectionDir,
    ));
  }

  return <String, dynamic>{
    'direction': direction,
    'from': from,
    'to': to,
    'architecture': architecture,
    'releaseStatus': releaseStatus,
    'files': files,
  };
}

Map<String, dynamic> _buildFileSpec({
  required String direction,
  required String part,
  required Object? rawSpec,
  required String? bundledDirectionDir,
}) {
  if (rawSpec is! Map<String, dynamic>) {
    throw FormatException('$direction.$part must be an object');
  }
  final path = rawSpec['path'];
  if (path is! String || path.isEmpty) {
    throw FormatException('$direction.$part.path must be a non-empty string');
  }
  final fileName = fileNameFromRemotePath(path);
  if (fileName.isEmpty) {
    throw FormatException('$direction.$part: empty file name from "$path"');
  }

  int? size;
  String? hash;
  if (bundledDirectionDir != null) {
    // Bundled bundle: measure the real asset file for every part.
    final asset = File(p.join(bundledDirectionDir, fileName));
    if (!asset.existsSync()) {
      throw StateError(
        'Missing bundled asset for $direction/$part: ${asset.path}',
      );
    }
    final bytes = asset.readAsBytesSync();
    size = bytes.length;
    hash = sha256.convert(bytes).toString();
    if (part == 'model') {
      final manifestSize = rawSpec['uncompressedSize'];
      final manifestHash = rawSpec['uncompressedHash'];
      if (manifestSize is int && manifestSize != size) {
        throw StateError(
          'Bundled $direction model size $size disagrees with manifest $manifestSize',
        );
      }
      if (manifestHash is String && manifestHash.toLowerCase() != hash) {
        throw StateError(
          'Bundled $direction model sha256 $hash disagrees with manifest $manifestHash',
        );
      }
    }
  } else {
    final rawSize = rawSpec['uncompressedSize'];
    if (rawSize != null) {
      if (rawSize is! int || rawSize < 0) {
        throw FormatException(
          '$direction.$part.uncompressedSize must be a non-negative integer',
        );
      }
      size = rawSize;
    }
    final rawHash = rawSpec['uncompressedHash'];
    if (rawHash != null) {
      if (rawHash is! String || rawHash.isEmpty) {
        throw FormatException(
          '$direction.$part.uncompressedHash must be a non-empty string',
        );
      }
      hash = rawHash.toLowerCase();
    }
  }

  return <String, dynamic>{
    'part': part,
    'path': path,
    'fileName': fileName,
    'uncompressedSize': size,
    'uncompressedHash': hash,
  };
}

Map<String, dynamic> _readManifest(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw FormatException('Manifest not found: $path');
  }
  final decoded = jsonDecode(file.readAsStringSync(encoding: utf8));
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Manifest root must be a JSON object');
  }
  return decoded;
}

void main(List<String> args) {
  try {
    if (args.length > 2) {
      stderr.writeln(
        'Usage: dart run tool/build_translation_catalog.dart [manifestPath] [outputPath]',
      );
      exitCode = 64;
      return;
    }
    final manifestPath = args.isNotEmpty ? args[0] : defaultManifestPath;
    final outputPath = args.length > 1 ? args[1] : defaultOutputPath;

    final catalog = buildCatalog(_readManifest(manifestPath));
    final outputFile = File(outputPath);
    outputFile.parent.createSync(recursive: true);
    outputFile.writeAsStringSync(
      encodeCatalog(catalog),
      encoding: utf8,
      flush: true,
    );

    final bundles = catalog['bundles']! as List<Map<String, dynamic>>;
    var modelBytes = 0;
    for (final bundle in bundles) {
      final directions = bundle['directions']! as Map<String, dynamic>;
      for (final key in const <String>['toEnglish', 'fromEnglish']) {
        final direction = directions[key]! as Map<String, dynamic>;
        final files = direction['files']! as List<Map<String, dynamic>>;
        for (final file in files) {
          if (file['part'] == 'model') {
            modelBytes += (file['uncompressedSize'] as int?) ?? 0;
          }
        }
      }
    }
    stdout.writeln('Bundles: ${bundles.length}');
    stdout.writeln('Total model bytes: $modelBytes');
    stdout.writeln('Output: ${outputFile.path}');
  } catch (error) {
    stderr.writeln('Failed to build translation catalog: $error');
    exitCode = 1;
  }
}
