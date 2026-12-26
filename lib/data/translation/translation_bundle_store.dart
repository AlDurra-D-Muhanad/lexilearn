import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:path/path.dart' as p;

/// What `install.json` says about one downloaded bundle.
///
/// [directionFileSizes] maps each direction (`ar-en`, `en-ar`, ...) to a map
/// of file name -> on-disk byte length. The manifest on disk also carries each
/// file's SHA-256; the record keeps only sizes because that is all
/// [TranslationBundleStore.installedCodes] needs to verify, and the hash is
/// recomputed from the final files when the manifest is written.
class InstalledBundleRecord {
  const InstalledBundleRecord({
    required this.code,
    required this.catalogVersion,
    required this.bundled,
    required this.directionFileSizes,
  });

  /// Bundle language code, e.g. `es`.
  final String code;

  /// Catalog version the bundle was downloaded for.
  final String catalogVersion;

  /// Whether the bundle ships inside the app. Downloaded bundles record
  /// `false`; the bundled bundle has no manifest on disk.
  final bool bundled;

  /// Direction -> file name -> byte length of the final decompressed file.
  final Map<String, Map<String, int>> directionFileSizes;
}

/// File-system layer for translation bundles, rooted at [rootDir].
///
/// Layout under the root:
///
/// ```text
/// <root>/<code>/<direction>/<fileName>   final decompressed files
/// <root>/<code>/<direction>/<fileName>.part   compressed download in progress
/// <root>/<code>/<direction>/<fileName>.tmp    decompressed output awaiting rename
/// <root>/<code>/install.json             manifest of a downloaded bundle
/// ```
///
/// The store never touches the network and never decompresses. The downloader
/// drives `.part`/`.tmp`; the store owns paths, manifests, verification and
/// deletion. Every code, direction and file name that becomes a path segment
/// is checked to be a simple name so a malformed catalog or record cannot
/// escape [rootDir].
class TranslationBundleStore {
  TranslationBundleStore(this.rootDir);

  /// Directory that holds one subdirectory per installed bundle.
  final Directory rootDir;

  /// Name of the per-bundle install manifest.
  static const String manifestFileName = 'install.json';

  /// Name of the temporary file a manifest is written to before renaming.
  static const String _manifestTempFileName = '$manifestFileName.tmp';

  /// Directory of bundle [code]: `<root>/<code>`.
  Directory bundleDir(String code) {
    _validateSegment(code, 'code');
    return Directory(p.join(rootDir.path, code));
  }

  /// Directory of one direction: `<root>/<code>/<direction>`.
  Directory directionDir(String code, String direction) {
    _validateSegment(code, 'code');
    _validateSegment(direction, 'direction');
    return Directory(p.join(rootDir.path, code, direction));
  }

  /// File `<root>/<code>/<direction>/<fileName>` (used for every part, not
  /// only the model).
  File modelFile(String code, String direction, String fileName) {
    _validateSegment(code, 'code');
    _validateSegment(direction, 'direction');
    _validateSegment(fileName, 'fileName');
    return File(p.join(rootDir.path, code, direction, fileName));
  }

  /// Manifest file of bundle [code]: `<root>/<code>/install.json`.
  File manifestFile(String code) {
    _validateSegment(code, 'code');
    return File(p.join(rootDir.path, code, manifestFileName));
  }

  /// Codes of the bundles from [catalog] that are currently installed.
  ///
  /// The bundled language counts as installed whenever it is present in
  /// [catalog]: its files live inside the APK, not under [rootDir], so no
  /// manifest is required or consulted.
  ///
  /// Every other bundle counts only when its manifest exists, is well formed,
  /// names the same [InstalledBundleRecord.code], matches
  /// [TranslationCatalog.catalogVersion], and every file of both directions
  /// exists on disk with exactly the recorded byte length. A manifest alone is
  /// never trusted. Any I/O or parse problem means "not installed" for that
  /// bundle and never hides the others.
  Future<Set<String>> installedCodes(TranslationCatalog catalog) async {
    final installed = <String>{};
    for (final bundle in catalog.bundles) {
      if (bundle.code == catalog.bundledLanguage) {
        installed.add(bundle.code);
        continue;
      }
      try {
        final record = await readRecord(bundle.code);
        if (record == null) continue;
        if (record.code != bundle.code) continue;
        if (record.catalogVersion != catalog.catalogVersion) continue;
        if (!await _matchesBundle(record, bundle)) continue;
        installed.add(bundle.code);
      } catch (_) {
        // Unreadable or vanished files mean this bundle is not installed.
      }
    }
    return installed;
  }

  /// Reads `<root>/<code>/install.json`, or `null` when it is missing,
  /// unreadable, or malformed in any way.
  ///
  /// The returned record always has `bundled: false` and unmodifiable maps.
  Future<InstalledBundleRecord?> readRecord(String code) async {
    try {
      _validateSegment(code, 'code');
      final file = manifestFile(code);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString(encoding: utf8));
      return _parseRecord(decoded, expectedCode: code);
    } catch (_) {
      return null;
    }
  }

  /// Writes [record] to `<root>/<code>/install.json`.
  ///
  /// The SHA-256 of every referenced final file is computed now (streamed in
  /// chunks) and stored beside its byte length; the files' actual lengths must
  /// equal the sizes [record] carries, otherwise a [StateError] is thrown and
  /// nothing is written. The manifest is written to `install.json.tmp` in the
  /// same directory and then renamed over `install.json`.
  ///
  /// Only downloaded bundles have manifests, so a record with `bundled: true`
  /// is rejected with an [ArgumentError].
  Future<void> writeInstallManifest(InstalledBundleRecord record) async {
    _validateSegment(record.code, 'code');
    if (record.bundled) {
      throw ArgumentError.value(
        true,
        'record.bundled',
        'The bundled bundle ships in the app and has no install manifest',
      );
    }
    if (record.directionFileSizes.isEmpty) {
      throw ArgumentError.value(
        record.directionFileSizes,
        'record.directionFileSizes',
        'Must name at least one direction',
      );
    }

    final directionsJson = <String, dynamic>{};
    for (final directionEntry in record.directionFileSizes.entries) {
      final direction = directionEntry.key;
      _validateSegment(direction, 'direction');
      if (directionEntry.value.isEmpty) {
        throw ArgumentError.value(
          directionEntry.value,
          'record.directionFileSizes["$direction"]',
          'Must name at least one file',
        );
      }
      final filesJson = <String, dynamic>{};
      for (final fileEntry in directionEntry.value.entries) {
        final fileName = fileEntry.key;
        final recordedBytes = fileEntry.value;
        if (recordedBytes < 0) {
          throw ArgumentError.value(
            recordedBytes,
            'record.directionFileSizes["$direction"]["$fileName"]',
            'Must be a non-negative byte count',
          );
        }
        final file = modelFile(record.code, direction, fileName);
        final digest = await _hashAndMeasure(file);
        if (digest.bytes != recordedBytes) {
          throw StateError(
            'Size mismatch for ${file.path}: recorded $recordedBytes bytes, '
            'file has ${digest.bytes}',
          );
        }
        filesJson[fileName] = <String, dynamic>{
          'bytes': digest.bytes,
          'sha256': digest.sha256,
        };
      }
      directionsJson[direction] = filesJson;
    }

    final manifest = <String, dynamic>{
      'catalogVersion': record.catalogVersion,
      'code': record.code,
      'directions': directionsJson,
    };
    final target = manifestFile(record.code);
    final parent = target.parent;
    await parent.create(recursive: true);
    final temp = File(p.join(parent.path, _manifestTempFileName));
    await temp.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
      encoding: utf8,
      flush: true,
    );
    try {
      await temp.rename(target.path);
    } catch (_) {
      // A leftover temp file must not survive a failed rename.
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // Best effort only.
      }
      rethrow;
    }
  }

  /// Deletes `<root>/<code>` recursively; a missing directory is fine.
  Future<void> deleteBundle(String code) async {
    final dir = bundleDir(code);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Deletes [rootDir] recursively; a missing directory is fine. For tests and
  /// account-style resets.
  Future<void> deleteAll() async {
    if (await rootDir.exists()) {
      await rootDir.delete(recursive: true);
    }
  }

  Future<bool> _matchesBundle(
    InstalledBundleRecord record,
    TranslationBundleSpec bundle,
  ) async {
    for (final direction in bundle.directions) {
      final sizes = record.directionFileSizes[direction.direction];
      if (sizes == null) return false;
      for (final file in direction.files) {
        final expectedBytes = sizes[file.fileName];
        if (expectedBytes == null) return false;
        final diskFile = modelFile(
          bundle.code,
          direction.direction,
          file.fileName,
        );
        if (!await diskFile.exists()) return false;
        if (await diskFile.length() != expectedBytes) return false;
      }
    }
    return true;
  }
}

InstalledBundleRecord _parseRecord(Object? decoded, {required String expectedCode}) {
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Install manifest root must be an object');
  }
  final code = decoded['code'];
  if (code is! String || code != expectedCode) {
    throw const FormatException('Install manifest code does not match');
  }
  final catalogVersion = decoded['catalogVersion'];
  if (catalogVersion is! String || catalogVersion.isEmpty) {
    throw const FormatException('Install manifest catalogVersion is missing');
  }
  final rawDirections = decoded['directions'];
  if (rawDirections is! Map<String, dynamic>) {
    throw const FormatException('Install manifest directions must be an object');
  }
  final directionFileSizes = <String, Map<String, int>>{};
  for (final directionEntry in rawDirections.entries) {
    final direction = directionEntry.key;
    _validateSegment(direction, 'direction');
    final rawFiles = directionEntry.value;
    if (rawFiles is! Map<String, dynamic>) {
      throw FormatException('Manifest direction "$direction" must be an object');
    }
    final files = <String, int>{};
    for (final fileEntry in rawFiles.entries) {
      final fileName = fileEntry.key;
      _validateSegment(fileName, 'fileName');
      final rawSpec = fileEntry.value;
      if (rawSpec is! Map<String, dynamic>) {
        throw FormatException('Manifest entry $direction/$fileName must be an object');
      }
      final bytes = rawSpec['bytes'];
      if (bytes is! int || bytes < 0) {
        throw FormatException('Manifest entry $direction/$fileName has invalid bytes');
      }
      final hash = rawSpec['sha256'];
      if (hash is! String || !_sha256Pattern.hasMatch(hash)) {
        throw FormatException('Manifest entry $direction/$fileName has invalid sha256');
      }
      files[fileName] = bytes;
    }
    directionFileSizes[direction] = Map<String, int>.unmodifiable(files);
  }
  return InstalledBundleRecord(
    code: code,
    catalogVersion: catalogVersion,
    bundled: false,
    directionFileSizes: Map<String, Map<String, int>>.unmodifiable(
      directionFileSizes,
    ),
  );
}

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

final RegExp _forbiddenSegmentCharacters = RegExp(r'[\\/:*?"<>|\x00-\x1f]');

void _validateSegment(String value, String name) {
  if (value.isEmpty ||
      value == '.' ||
      value == '..' ||
      _forbiddenSegmentCharacters.hasMatch(value)) {
    throw ArgumentError.value(value, name, 'Must be a simple path segment');
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value {
    final digest = _value;
    if (digest == null) {
      throw StateError('SHA-256 conversion produced no digest');
    }
    return digest;
  }

  @override
  void add(Digest data) {
    _value = data;
  }

  @override
  void close() {}
}

Future<({int bytes, String sha256})> _hashAndMeasure(File file) async {
  final digestSink = _DigestSink();
  final hashSink = sha256.startChunkedConversion(digestSink);
  var bytes = 0;
  await for (final chunk in file.openRead()) {
    bytes += chunk.length;
    hashSink.add(chunk);
  }
  hashSink.close();
  return (bytes: bytes, sha256: digestSink.value.toString());
}
