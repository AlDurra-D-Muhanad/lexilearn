import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:path/path.dart' as p;

late Directory _root;
late TranslationBundleStore _store;

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('lexilearn_translation_store_');
    addTearDown(() async {
      if (await _root.exists()) await _root.delete(recursive: true);
    });
    _store = TranslationBundleStore(_root);
  });

  group('paths', () {
    test('are rooted at rootDir with the documented layout', () {
      expect(TranslationBundleStore.manifestFileName, 'install.json');
      expect(_store.rootDir.path, _root.path);
      expect(_store.bundleDir('es').path, p.join(_root.path, 'es'));
      expect(_store.directionDir('es', 'es-en').path, p.join(_root.path, 'es', 'es-en'));
      expect(
        _store.modelFile('es', 'es-en', 'model.esen.bin').path,
        p.join(_root.path, 'es', 'es-en', 'model.esen.bin'),
      );
      expect(_store.manifestFile('es').path, p.join(_root.path, 'es', 'install.json'));
    });

    test('reject path separators and traversal segments', () {
      expect(() => _store.bundleDir(''), throwsArgumentError);
      expect(() => _store.bundleDir('.'), throwsArgumentError);
      expect(() => _store.bundleDir('..'), throwsArgumentError);
      expect(() => _store.bundleDir('a/b'), throwsArgumentError);
      expect(() => _store.bundleDir(r'a\b'), throwsArgumentError);
      expect(() => _store.bundleDir('C:evil'), throwsArgumentError);
      expect(() => _store.bundleDir('a b'), isNot(throwsArgumentError));
      expect(() => _store.directionDir('es', ''), throwsArgumentError);
      expect(() => _store.directionDir('es', '../es-en'), throwsArgumentError);
      expect(() => _store.directionDir('es', r'es-en\..'), throwsArgumentError);
      expect(() => _store.modelFile('es', 'es-en', ''), throwsArgumentError);
      expect(() => _store.modelFile('es', 'es-en', '..'), throwsArgumentError);
      expect(() => _store.modelFile('es', 'es-en', 'sub/file'), throwsArgumentError);
      expect(() => _store.modelFile('es', 'es-en', r'sub\file'), throwsArgumentError);
      expect(() => _store.modelFile('../es', 'es-en', 'x'), throwsArgumentError);
      expect(() => _store.manifestFile('a/b'), throwsArgumentError);
      expect(() => _store.manifestFile('.'), throwsArgumentError);
    });
  });

  group('installedCodes', () {
    test('empty directory installs only the bundled language, if in catalog', () async {
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});
      expect(await _store.manifestFile('ar').exists(), isFalse);
      expect(await _store.readRecord('ar'), isNull);

      // Bundled detection is catalog.bundledLanguage membership, not disk
      // state: a stray manifest under ar/ changes nothing.
      await _store.bundleDir('ar').create(recursive: true);
      await _store.manifestFile('ar').writeAsString('garbage');
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      // No bundle with the bundled language in the catalog -> nothing.
      final withoutAr = TranslationCatalog(
        generated: 'v1',
        catalogVersion: 'v1',
        baseUrl: 'https://example.test',
        bundledLanguage: 'ar',
        bundles: <TranslationBundleSpec>[_bundle('es')],
      );
      expect(await _store.installedCodes(withoutAr), isEmpty);

      // deleteAll removes disk state but the bundled bundle remains installed.
      await _store.deleteAll();
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});
    });

    test('writeInstallManifest, readRecord and installedCodes round-trip', () async {
      final es = _bundle('es');
      final contents = _writeBundleFiles(es, seed: 1);
      final record = _recordFor(es, contents);
      expect(await _store.readRecord('es'), isNull);
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      await _store.writeInstallManifest(record);

      final manifest = _store.manifestFile('es');
      expect(await manifest.exists(), isTrue);
      expect(await File('${manifest.path}.tmp').exists(), isFalse);

      final raw = jsonDecode(await manifest.readAsString()) as Map<String, dynamic>;
      expect(raw.keys.toSet(), <String>{'catalogVersion', 'code', 'directions'});
      expect(raw['catalogVersion'], 'v1');
      expect(raw['code'], 'es');
      final dirs = raw['directions'] as Map<String, dynamic>;
      expect(dirs.keys.toSet(), <String>{'es-en', 'en-es'});
      for (final direction in es.directions) {
        final files = dirs[direction.direction] as Map<String, dynamic>;
        expect(
          files.keys.toSet(),
          direction.files.map((f) => f.fileName).toSet(),
          reason: direction.direction,
        );
        for (final file in direction.files) {
          final entry = files[file.fileName] as Map<String, dynamic>;
          final bytes = contents[direction.direction]![file.fileName]!;
          expect(entry.keys.toSet(), <String>{'bytes', 'sha256'});
          expect(entry['bytes'], bytes.length, reason: file.fileName);
          expect(entry['sha256'], sha256.convert(bytes).toString(), reason: file.fileName);
        }
      }

      final read = await _store.readRecord('es');
      expect(read, isNotNull);
      expect(read!.code, 'es');
      expect(read.catalogVersion, 'v1');
      expect(read.bundled, isFalse);
      expect(read.directionFileSizes, equals(record.directionFileSizes));
      expect(() => read.directionFileSizes['es-en']!['x'] = 1, throwsUnsupportedError);
      expect(() => read.directionFileSizes['new'] = <String, int>{}, throwsUnsupportedError);

      expect(await _store.installedCodes(_catalog()), <String>{'ar', 'es'});

      // A newer catalog version invalidates the old install.
      expect(await _store.installedCodes(_catalog(version: 'v2')), <String>{'ar'});
    });

    test('verifies every file on disk against the recorded byte length', () async {
      final es = _bundle('es');
      final contents = _writeBundleFiles(es, seed: 2);
      await _store.writeInstallManifest(_recordFor(es, contents));
      expect(await _store.installedCodes(_catalog()), <String>{'ar', 'es'});

      // Truncated file -> not installed.
      final model = _store.modelFile('es', 'en-es', 'model.enes.bin');
      final original = model.readAsBytesSync();
      model.writeAsBytesSync(original.sublist(0, original.length - 1));
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      // Longer than recorded -> not installed.
      model.writeAsBytesSync(<int>[...original, 0]);
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      // Restored -> installed again.
      model.writeAsBytesSync(original);
      expect(await _store.installedCodes(_catalog()), <String>{'ar', 'es'});

      // Missing a non-model file -> not installed.
      final vocab = _store.modelFile('es', 'es-en', 'vocab.es.spm');
      await vocab.delete();
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      // A record that omits a direction never counts as installed.
      vocab.writeAsBytesSync(contents['es-en']!['vocab.es.spm']!);
      final missingDirection = _validManifestJson(es, contents);
      (missingDirection['directions'] as Map<String, dynamic>).remove('en-es');
      await _writeManifestJson('es', missingDirection);
      expect(await _store.readRecord('es'), isNotNull);
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      // A record that omits one file of a direction never counts either.
      final missingFile = _validManifestJson(es, contents);
      final esEn =
          (missingFile['directions'] as Map<String, dynamic>)['es-en']
              as Map<String, dynamic>;
      esEn.remove('lex.es.bin');
      await _writeManifestJson('es', missingFile);
      expect(await _store.readRecord('es'), isNotNull);
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});
    });

    test('missing, corrupt or mismatched manifests are ignored', () async {
      final es = _bundle('es');
      final contents = _writeBundleFiles(es, seed: 3);
      await _store.writeInstallManifest(_recordFor(es, contents));
      expect(await _store.installedCodes(_catalog()), <String>{'ar', 'es'});

      // Corrupt JSON.
      await _store.manifestFile('es').writeAsString('{not json');
      expect(await _store.readRecord('es'), isNull);
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      // Valid JSON, wrong shape.
      await _store.manifestFile('es').writeAsString('[]');
      expect(await _store.readRecord('es'), isNull);

      await _store.manifestFile('es').writeAsString('{}');
      expect(await _store.readRecord('es'), isNull);

      // Record names a different bundle code.
      final wrongCode = _validManifestJson(es, contents);
      wrongCode['code'] = 'fr';
      await _writeManifestJson('es', wrongCode);
      expect(await _store.readRecord('es'), isNull);
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      // Manifest version disagrees with the catalog.
      final wrongVersion = _validManifestJson(es, contents);
      wrongVersion['catalogVersion'] = 'v0';
      await _writeManifestJson('es', wrongVersion);
      final stale = await _store.readRecord('es');
      expect(stale, isNotNull);
      expect(stale!.catalogVersion, 'v0');
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});
      expect(await _store.installedCodes(_catalog(version: 'v0')), <String>{'ar', 'es'});

      // Bad sha256 in an entry -> whole manifest rejected.
      for (final badHash in <Object?>[
        'xyz',
        'A',
        123,
        null,
        '',
        List<String>.filled(64, 'g').join(),
        List<String>.filled(64, 'A').join(),
      ]) {
        final json = _validManifestJson(es, contents);
        _entry(json, 'es-en', 'model.es.bin')['sha256'] = badHash;
        await _writeManifestJson('es', json);
        expect(await _store.readRecord('es'), isNull, reason: 'sha256=$badHash');
      }

      // Bad bytes value -> whole manifest rejected.
      for (final badBytes in <Object?>[-1, '10', 1.5, null]) {
        final json = _validManifestJson(es, contents);
        _entry(json, 'es-en', 'model.es.bin')['bytes'] = badBytes;
        await _writeManifestJson('es', json);
        expect(await _store.readRecord('es'), isNull, reason: 'bytes=$badBytes');
      }

      // Malformed directions / traversal names -> rejected.
      final noDirections = _validManifestJson(es, contents);
      noDirections['directions'] = <String>[];
      await _writeManifestJson('es', noDirections);
      expect(await _store.readRecord('es'), isNull);

      final badDirection = _validManifestJson(es, contents);
      (badDirection['directions'] as Map<String, dynamic>)['../es-en'] = <dynamic>[];
      await _writeManifestJson('es', badDirection);
      expect(await _store.readRecord('es'), isNull);
    });
  });

  group('writeInstallManifest validation', () {
    test('rejects bundled records and bad arguments', () async {
      final es = _bundle('es');
      final contents = _writeBundleFiles(es, seed: 4);
      final valid = _recordFor(es, contents);

      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: valid.code,
          catalogVersion: valid.catalogVersion,
          bundled: true,
          directionFileSizes: valid.directionFileSizes,
        )),
        throwsArgumentError,
      );
      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: valid.code,
          catalogVersion: valid.catalogVersion,
          bundled: false,
          directionFileSizes: const <String, Map<String, int>>{},
        )),
        throwsArgumentError,
      );
      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: valid.code,
          catalogVersion: valid.catalogVersion,
          bundled: false,
          directionFileSizes: <String, Map<String, int>>{'es-en': <String, int>{}},
        )),
        throwsArgumentError,
      );
      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: valid.code,
          catalogVersion: valid.catalogVersion,
          bundled: false,
          directionFileSizes: <String, Map<String, int>>{
            'es-en': <String, int>{'model.es.bin': -1},
          },
        )),
        throwsArgumentError,
      );
      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: '..',
          catalogVersion: 'v1',
          bundled: false,
          directionFileSizes: valid.directionFileSizes,
        )),
        throwsArgumentError,
      );
      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: 'es',
          catalogVersion: 'v1',
          bundled: false,
          directionFileSizes: <String, Map<String, int>>{
            '../es-en': <String, int>{'model.es.bin': 1},
          },
        )),
        throwsArgumentError,
      );
      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: 'es',
          catalogVersion: 'v1',
          bundled: false,
          directionFileSizes: <String, Map<String, int>>{
            'es-en': <String, int>{'../model.es.bin': 1},
          },
        )),
        throwsArgumentError,
      );
      expect(await _store.manifestFile('es').exists(), isFalse);
    });

    test('verifies recorded sizes against the actual files', () async {
      final es = _bundle('es');
      final contents = _writeBundleFiles(es, seed: 5);
      final valid = _recordFor(es, contents);

      // One byte too many -> StateError, nothing written (not even .tmp).
      final wrongSizes = <String, Map<String, int>>{
        for (final d in valid.directionFileSizes.entries)
          d.key: Map<String, int>.of(d.value),
      };
      wrongSizes['es-en']!['model.es.bin'] =
          wrongSizes['es-en']!['model.es.bin']! + 1;
      await expectLater(
        _store.writeInstallManifest(InstalledBundleRecord(
          code: 'es',
          catalogVersion: 'v1',
          bundled: false,
          directionFileSizes: wrongSizes,
        )),
        throwsStateError,
      );
      expect(await _store.manifestFile('es').exists(), isFalse);
      expect(await File('${_store.manifestFile('es').path}.tmp').exists(), isFalse);

      // Missing final file -> file-system error, no manifest.
      final vocab = _store.modelFile('es', 'es-en', 'vocab.es.spm');
      final saved = vocab.readAsBytesSync();
      await vocab.delete();
      await expectLater(
        _store.writeInstallManifest(valid),
        throwsA(isA<FileSystemException>()),
      );
      expect(await _store.manifestFile('es').exists(), isFalse);
      vocab.writeAsBytesSync(saved);

      // Valid again.
      await _store.writeInstallManifest(valid);
      expect(await _store.manifestFile('es').exists(), isTrue);
    });

    test('overwrites an existing manifest with fresh hashes and sizes', () async {
      final es = _bundle('es');
      final contents = _writeBundleFiles(es, seed: 6);
      await _store.writeInstallManifest(_recordFor(es, contents));

      final model = _store.modelFile('es', 'es-en', 'model.es.bin');
      final newBytes = <int>[9, 8, 7, 6, 5, 4, 3, 2, 1];
      await model.writeAsBytes(newBytes, flush: true);
      final updatedContents = <String, Map<String, List<int>>>{
        for (final d in contents.entries) d.key: Map<String, List<int>>.of(d.value),
      };
      updatedContents['es-en']!['model.es.bin'] = newBytes;
      final updated = _recordFor(es, updatedContents);
      await _store.writeInstallManifest(updated);

      final read = await _store.readRecord('es');
      expect(read, isNotNull);
      expect(read!.directionFileSizes, equals(updated.directionFileSizes));
      expect(read.directionFileSizes['es-en']!['model.es.bin'], newBytes.length);
      final raw = await _readManifestJson('es');
      expect(
        _entry(raw, 'es-en', 'model.es.bin')['sha256'],
        sha256.convert(newBytes).toString(),
      );
      expect(await _store.installedCodes(_catalog()), <String>{'ar', 'es'});
      expect(await File('${_store.manifestFile('es').path}.tmp').exists(), isFalse);
    });
  });

  group('deletion', () {
    test('deleteBundle removes one bundle and tolerates missing ones', () async {
      final es = _bundle('es');
      final fr = _bundle('fr', splitVocab: true);
      await _store.writeInstallManifest(_recordFor(es, _writeBundleFiles(es, seed: 7)));
      await _store.writeInstallManifest(_recordFor(fr, _writeBundleFiles(fr, seed: 8)));
      expect(await _store.installedCodes(_catalog(codes: ['ar', 'es', 'fr'])), <String>{'ar', 'es', 'fr'});

      await _store.deleteBundle('es');
      expect(await _store.bundleDir('es').exists(), isFalse);
      expect(await _store.manifestFile('es').exists(), isFalse);
      expect(await _store.readRecord('es'), isNull);
      expect(await _store.installedCodes(_catalog(codes: ['ar', 'es', 'fr'])), <String>{'ar', 'fr'});

      // Missing directories are fine.
      await _store.deleteBundle('es');
      await _store.deleteBundle('never-installed');

      await expectLater(_store.deleteBundle('../escape'), throwsArgumentError);
    });

    test('deleteAll removes the root and tolerates a missing root', () async {
      final es = _bundle('es');
      await _store.writeInstallManifest(_recordFor(es, _writeBundleFiles(es, seed: 9)));
      expect(await _root.exists(), isTrue);

      await _store.deleteAll();
      expect(await _root.exists(), isFalse);
      expect(await _store.readRecord('es'), isNull);
      expect(await _store.installedCodes(_catalog()), <String>{'ar'});

      await _store.deleteAll();
      expect(await _root.exists(), isFalse);
    });
  });
}

TranslationBundleSpec _bundle(String code, {bool isBundled = false, bool splitVocab = false}) {
  TranslationFileSpec file(String part, String fileName) => TranslationFileSpec(
    part: part,
    remotePath: 'models/test/$fileName.gz',
    fileName: fileName,
  );

  return TranslationBundleSpec(
    code: code,
    nameAr: 'لغة',
    nameEn: 'Language',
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

TranslationCatalog _catalog({
  String version = 'v1',
  List<String> codes = const <String>['ar', 'es'],
}) {
  return TranslationCatalog(
    generated: version,
    catalogVersion: version,
    baseUrl: 'https://example.test',
    bundledLanguage: 'ar',
    bundles: <TranslationBundleSpec>[
      for (final code in codes)
        code == 'ar'
            ? _bundle('ar', isBundled: true)
            : _bundle(code, splitVocab: code == 'fr'),
    ],
  );
}

Map<String, Map<String, List<int>>> _writeBundleFiles(
  TranslationBundleSpec bundle, {
  required int seed,
}) {
  final contents = <String, Map<String, List<int>>>{};
  var n = seed;
  for (final direction in bundle.directions) {
    final files = <String, List<int>>{};
    for (final file in direction.files) {
      final bytes = List<int>.generate(
        40 + (n * 17) % 90,
        (i) => (i * 31 + n * 7 + seed) & 0xff,
      );
      final target = _store.modelFile(
        bundle.code,
        direction.direction,
        file.fileName,
      );
      target.parent.createSync(recursive: true);
      target.writeAsBytesSync(bytes, flush: true);
      files[file.fileName] = bytes;
      n++;
    }
    contents[direction.direction] = files;
  }
  return contents;
}

InstalledBundleRecord _recordFor(
  TranslationBundleSpec bundle,
  Map<String, Map<String, List<int>>> contents, {
  String version = 'v1',
}) {
  return InstalledBundleRecord(
    code: bundle.code,
    catalogVersion: version,
    bundled: false,
    directionFileSizes: <String, Map<String, int>>{
      for (final direction in contents.entries)
        direction.key: <String, int>{
          for (final file in direction.value.entries)
            file.key: file.value.length,
        },
    },
  );
}

Map<String, dynamic> _validManifestJson(
  TranslationBundleSpec bundle,
  Map<String, Map<String, List<int>>> contents,
) {
  return <String, dynamic>{
    'catalogVersion': 'v1',
    'code': bundle.code,
    'directions': <String, dynamic>{
      for (final direction in contents.entries)
        direction.key: <String, dynamic>{
          for (final file in direction.value.entries)
            file.key: <String, dynamic>{
              'bytes': file.value.length,
              'sha256': sha256.convert(file.value).toString(),
            },
        },
    },
  };
}

Future<Map<String, dynamic>> _readManifestJson(String code) async {
  return jsonDecode(await _store.manifestFile(code).readAsString())
      as Map<String, dynamic>;
}

Future<void> _writeManifestJson(String code, Map<String, dynamic> json) async {
  await _store.manifestFile(code).writeAsString(jsonEncode(json), flush: true);
}

Map<String, dynamic> _entry(
  Map<String, dynamic> manifest,
  String direction,
  String fileName,
) {
  final directions = manifest['directions'] as Map<String, dynamic>;
  final files = directions[direction] as Map<String, dynamic>;
  return files[fileName] as Map<String, dynamic>;
}
