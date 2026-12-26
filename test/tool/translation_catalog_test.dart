import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/build_translation_catalog.dart' as builder;

final String _hashA = List<String>.filled(64, 'a').join();
final String _hashUpperA = List<String>.filled(64, 'A').join();

List<int> _pattern(int length, int seed) =>
    List<int>.generate(length, (i) => (i * 13 + seed) & 0xff);

String _fileNameFor(String part) => switch (part) {
  'model' => 'model.tst.intgemm.alphas.bin',
  'lexicalShortlist' => 'lex.50.50.tst.s2t.bin',
  'vocab' => 'vocab.tst.spm',
  'srcVocab' => 'srcvocab.tst.spm',
  'trgVocab' => 'trgvocab.tst.spm',
  _ => '$part.tst.bin',
};

const List<String> _splitParts = <String>[
  'trgVocab',
  'model',
  'srcVocab',
  'lexicalShortlist',
];

void main() {
  group('selectVariant', () {
    test('ignores non-stable statuses and returns null when none remain', () {
      expect(builder.stableReleaseStatuses, <String>{'Release', 'Release Android'});
      expect(
        builder.selectVariant('x', <dynamic>[
          _variant(architecture: 'base-memory', releaseStatus: null),
          _variant(architecture: 'base-memory', releaseStatus: 'Nightly'),
          _variant(architecture: 'base-memory', releaseStatus: 'Release Desktop'),
          _variant(architecture: 'base-memory', releaseStatus: 'None'),
          _variant(architecture: 'base-memory', releaseStatus: 'release'),
        ]),
        isNull,
      );
      expect(builder.selectVariant('x', <dynamic>[]), isNull);
    });

    test('prefers base-memory, then base, then tiny', () {
      final tiny = _variant(architecture: 'tiny', releaseStatus: 'Release');
      final base = _variant(architecture: 'base', releaseStatus: 'Release');
      final baseMemory = _variant(architecture: 'base-memory', releaseStatus: 'Release');
      expect(
        builder.selectVariant('x', <dynamic>[tiny, base, baseMemory]),
        same(baseMemory),
      );
      expect(builder.selectVariant('x', <dynamic>[tiny, base]), same(base));
      expect(builder.selectVariant('x', <dynamic>[tiny]), same(tiny));
    });

    test('architecture beats release status within the same choice', () {
      final android = _variant(architecture: 'base-memory', releaseStatus: 'Release Android');
      final baseRelease = _variant(architecture: 'base', releaseStatus: 'Release');
      final tinyRelease = _variant(architecture: 'tiny', releaseStatus: 'Release');
      expect(
        builder.selectVariant('x', <dynamic>[tinyRelease, baseRelease, android]),
        same(android),
      );
    });

    test('prefers Release over Release Android inside one architecture', () {
      final android = _variant(architecture: 'base-memory', releaseStatus: 'Release Android');
      final release = _variant(architecture: 'base-memory', releaseStatus: 'Release');
      expect(builder.selectVariant('x', <dynamic>[android, release]), same(release));
      expect(builder.selectVariant('x', <dynamic>[android]), same(android));
    });

    test('keeps the first variant on ties and validates input shape', () {
      final first = _variant(architecture: 'base-memory', releaseStatus: 'Release', modelSize: 1);
      final second = _variant(architecture: 'base-memory', releaseStatus: 'Release', modelSize: 2);
      expect(builder.selectVariant('x', <dynamic>[first, second]), same(first));
      expect(() => builder.selectVariant('x', 'not a list'), throwsFormatException);
      expect(() => builder.selectVariant('x', <dynamic>['not a map']), throwsFormatException);
      expect(
        () => builder.selectVariant('x', <dynamic>[
          <String, dynamic>{'releaseStatus': 'Release', 'architecture': 7},
        ]),
        throwsFormatException,
      );
    });
  });

  group('helpers', () {
    test('labels and file names', () {
      expect(builder.bundleLabel('ar'), 'AR<==>EN');
      expect(builder.bundleLabel('es'), 'ES<==>EN');
      expect(builder.bundleLabel('zh'), 'ZH<==>EN');
      expect(builder.bundleLabel('zh_hant'), 'ZH-HANT<==>EN');

      expect(
        builder.fileNameFromRemotePath(
          'models/ar-en/retrain/exported/model.aren.intgemm.alphas.bin.gz',
        ),
        'model.aren.intgemm.alphas.bin',
      );
      expect(builder.fileNameFromRemotePath('models/x/lex.50.50.aren.s2t.bin.gz'), 'lex.50.50.aren.s2t.bin');
      expect(builder.fileNameFromRemotePath('a/b.gz.gz'), 'b.gz');
      expect(builder.fileNameFromRemotePath('a/b'), 'b');
    });
  });

  group('buildCatalog', () {
    test('selects stable bidirectional bundles, prefers variants and orders files', () {
      final toModel = _pattern(37, 1);
      final fromModel = _pattern(41, 2);
      final assets = _writeArAssets(toModel: toModel, fromModel: fromModel);
      final manifest = _manifest(_modelsWithAr(toModel, fromModel));

      final catalog = builder.buildCatalog(manifest, bundledAssetsDir: assets.path);

      expect(catalog['generated'], '2026-01-02T03:04:05Z');
      expect(catalog['catalogVersion'], '2026-01-02T03:04:05Z');
      expect(catalog['baseUrl'], 'https://example.test/base/');
      expect(catalog['bundledLanguage'], 'ar');

      final bundles = (catalog['bundles'] as List<dynamic>).cast<Map<String, dynamic>>();
      // fr lacks en-fr stability, de's en-de has no stable variant; zz is not
      // in this manifest. ar is first, the rest alphabetical.
      expect(bundles.map((b) => b['code']).toList(), <String>['ar', 'da', 'es', 'ja']);

      for (final bundle in bundles) {
        final code = bundle['code'] as String;
        expect(bundle['nameAr'], builder.languageNames[code]!.nameAr);
        expect(bundle['nameEn'], builder.languageNames[code]!.nameEn);
        expect(bundle['label'], builder.bundleLabel(code));
        final directions = bundle['directions'] as Map<String, dynamic>;
        expect(directions.keys.toList(), <String>['toEnglish', 'fromEnglish']);
        final toEnglish = directions['toEnglish'] as Map<String, dynamic>;
        final fromEnglish = directions['fromEnglish'] as Map<String, dynamic>;
        expect(toEnglish['direction'], '$code-en');
        expect(toEnglish['from'], code);
        expect(toEnglish['to'], 'en');
        expect(fromEnglish['direction'], 'en-$code');
        expect(fromEnglish['from'], 'en');
        expect(fromEnglish['to'], code);
      }

      // es -> base-memory/Release chosen over base-memory/Release Android,
      // base/Release and tiny/Release; manifest hash is lowercased.
      final esTo = _direction(catalog, 'es', 'toEnglish');
      expect(esTo['architecture'], 'base-memory');
      expect(esTo['releaseStatus'], 'Release');
      final esToFiles = _files(catalog, 'es', 'toEnglish');
      expect(esToFiles.map((f) => f['part']).toList(), <String>['model', 'lexicalShortlist', 'vocab']);
      expect(esToFiles[0]['path'], 'models/test/${_fileNameFor('model')}.gz');
      expect(esToFiles[0]['fileName'], _fileNameFor('model'));
      expect(esToFiles[0]['uncompressedSize'], 1234);
      expect(esToFiles[0]['uncompressedHash'], _hashA);
      for (final file in esToFiles.skip(1)) {
        expect(file['uncompressedSize'], isNull);
        expect(file['uncompressedHash'], isNull);
      }

      // en-es -> base-memory/Release Android beats base/Release Desktop and
      // tiny/Release.
      final esFrom = _direction(catalog, 'es', 'fromEnglish');
      expect(esFrom['architecture'], 'base-memory');
      expect(esFrom['releaseStatus'], 'Release Android');

      // da -> tiny/Release beats tiny/Nightly.
      for (final key in <String>['toEnglish', 'fromEnglish']) {
        expect(_direction(catalog, 'da', key)['architecture'], 'tiny');
        expect(_direction(catalog, 'da', key)['releaseStatus'], 'Release');
      }

      // ja -> split vocabulary in fixed order regardless of manifest order.
      final jaTo = _files(catalog, 'ja', 'toEnglish');
      expect(jaTo.map((f) => f['part']).toList(), <String>['model', 'lexicalShortlist', 'srcVocab', 'trgVocab']);
      expect(jaTo.map((f) => f['fileName']).toList(), <String>[
        'model.tst.intgemm.alphas.bin',
        'lex.50.50.tst.s2t.bin',
        'srcvocab.tst.spm',
        'trgvocab.tst.spm',
      ]);
      expect(_direction(catalog, 'ja', 'toEnglish')['releaseStatus'], 'Release Android');
      expect(_direction(catalog, 'ja', 'fromEnglish')['releaseStatus'], 'Release');
      expect(_files(catalog, 'ja', 'fromEnglish').map((f) => f['part']).toList(), <String>['model', 'lexicalShortlist', 'srcVocab', 'trgVocab']);

      // ar: fixed asset sizes/hashes for ALL six files, even though the
      // manifest only carries them for the model.
      final arTo = _files(catalog, 'ar', 'toEnglish');
      expect(arTo.map((f) => f['part']).toList(), <String>['model', 'lexicalShortlist', 'vocab']);
      expect(arTo[0]['path'], 'models/ar-en/retrain/model.tst.intgemm.alphas.bin.gz');
      expect(arTo[0]['uncompressedSize'], toModel.length);
      expect(arTo[0]['uncompressedHash'], sha256.convert(toModel).toString());
      final lexTo = _pattern(11, 1);
      final vocabTo = _pattern(7, 2);
      expect(arTo[1]['uncompressedSize'], lexTo.length);
      expect(arTo[1]['uncompressedHash'], sha256.convert(lexTo).toString());
      expect(arTo[2]['uncompressedSize'], vocabTo.length);
      expect(arTo[2]['uncompressedHash'], sha256.convert(vocabTo).toString());

      final arFrom = _files(catalog, 'ar', 'fromEnglish');
      expect(arFrom[0]['uncompressedSize'], fromModel.length);
      expect(arFrom[0]['uncompressedHash'], sha256.convert(fromModel).toString());
      final lexFrom = _pattern(13, 3);
      final vocabFrom = _pattern(9, 4);
      expect(arFrom[1]['uncompressedSize'], lexFrom.length);
      expect(arFrom[1]['uncompressedHash'], sha256.convert(lexFrom).toString());
      expect(arFrom[2]['uncompressedSize'], vocabFrom.length);
      expect(arFrom[2]['uncompressedHash'], sha256.convert(vocabFrom).toString());

      // Non-bundled bundles keep exactly the manifest metadata.
      expect(_files(catalog, 'es', 'toEnglish').every((f) => f['part'] == 'model' || (f['uncompressedSize'] == null && f['uncompressedHash'] == null)), isTrue);
    });

    test('is deterministic and encodeCatalog emits pretty UTF-8 JSON with newline', () {
      final toModel = _pattern(37, 1);
      final fromModel = _pattern(41, 2);
      final assets = _writeArAssets(toModel: toModel, fromModel: fromModel);
      final manifest = _manifest(_modelsWithAr(toModel, fromModel));

      final first = builder.encodeCatalog(builder.buildCatalog(manifest, bundledAssetsDir: assets.path));
      final second = builder.encodeCatalog(builder.buildCatalog(manifest, bundledAssetsDir: assets.path));
      expect(first, second);

      expect(first, endsWith('}\n'));
      expect(first, isNot(endsWith('\n\n')));
      expect(first, contains('\n  "generated": '));
      expect(first, contains('\n    {\n      "code": "ar"'));
      expect(first, isNot(contains(r'\u0')), reason: 'non-ASCII must be real UTF-8');
      expect(first, contains(builder.languageNames['ar']!.nameAr));
      expect(first, contains(builder.languageNames['es']!.nameAr));
      expect(first, contains('"label": "AR<==>EN"'));

      final decoded = jsonDecode(first) as Map<String, dynamic>;
      expect(decoded.keys.toList(), <String>[
        'generated',
        'catalogVersion',
        'baseUrl',
        'bundledLanguage',
        'bundles',
      ]);
      final firstBundle = (decoded['bundles'] as List<dynamic>).first as Map<String, dynamic>;
      expect(firstBundle.keys.toList(), <String>['code', 'nameAr', 'nameEn', 'label', 'directions']);
      final toEnglish = (firstBundle['directions'] as Map<String, dynamic>)['toEnglish'] as Map<String, dynamic>;
      expect(toEnglish.keys.toList(), <String>['direction', 'from', 'to', 'architecture', 'releaseStatus', 'files']);
      final modelFile = (toEnglish['files'] as List<dynamic>).first as Map<String, dynamic>;
      expect(modelFile.keys.toList(), <String>['part', 'path', 'fileName', 'uncompressedSize', 'uncompressedHash']);
    });

    test('fails loudly when a selected bundle has no registered name', () {
      final toModel = _pattern(37, 1);
      final fromModel = _pattern(41, 2);
      final assets = _writeArAssets(toModel: toModel, fromModel: fromModel);
      final models = _modelsWithAr(toModel, fromModel);
      models['zz-en'] = <dynamic>[_variant(architecture: 'tiny', releaseStatus: 'Release')];
      models['en-zz'] = <dynamic>[_variant(architecture: 'tiny', releaseStatus: 'Release')];

      expect(
        () => builder.buildCatalog(_manifest(models), bundledAssetsDir: assets.path),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', allOf(contains('zz'), contains('name'))),
        ),
      );
    });

    test('fails loudly when a required or unknown file part is present', () {
      final toModel = _pattern(37, 1);
      final fromModel = _pattern(41, 2);
      final assets = _writeArAssets(toModel: toModel, fromModel: fromModel);

      Map<String, dynamic> catalogWithEsFiles(void Function(Map<String, dynamic> files) mutate) {
        final manifest = _manifest(_modelsWithAr(toModel, fromModel));
        final selected = _selectedVariant(manifest, 'es-en');
        mutate(selected['files'] as Map<String, dynamic>);
        return manifest;
      }

      final cases = <String, void Function(Map<String, dynamic>)>{
        'missing model': (files) => files.remove('model'),
        'missing lexicalShortlist': (files) => files.remove('lexicalShortlist'),
        'missing vocab': (files) => files.remove('vocab'),
        'only srcVocab': (files) {
          files.remove('vocab');
          files['srcVocab'] = <String, dynamic>{'path': 'models/test/srcvocab.tst.spm.gz'};
        },
        'only trgVocab': (files) {
          files.remove('vocab');
          files['trgVocab'] = <String, dynamic>{'path': 'models/test/trgvocab.tst.spm.gz'};
        },
        'both vocab and split vocab': (files) {
          files['srcVocab'] = <String, dynamic>{'path': 'models/test/srcvocab.tst.spm.gz'};
          files['trgVocab'] = <String, dynamic>{'path': 'models/test/trgvocab.tst.spm.gz'};
        },
        'unknown part': (files) => files['dictionary'] = <String, dynamic>{'path': 'models/test/dict.gz'},
        'file spec not object': (files) => files['vocab'] = 'oops',
        'file missing path': (files) => files['vocab'] = <String, dynamic>{},
        'model size wrong type': (files) => (files['model'] as Map<String, dynamic>)['uncompressedSize'] = '123',
        'model size negative': (files) => (files['model'] as Map<String, dynamic>)['uncompressedSize'] = -5,
        'model hash wrong type': (files) => (files['model'] as Map<String, dynamic>)['uncompressedHash'] = 123,
        'model hash empty': (files) => (files['model'] as Map<String, dynamic>)['uncompressedHash'] = '',
      };
      for (final entry in cases.entries) {
        final manifest = catalogWithEsFiles(entry.value);
        expect(
          () => builder.buildCatalog(manifest, bundledAssetsDir: assets.path),
          throwsFormatException,
          reason: entry.key,
        );
      }
    });

    test('validates manifest structure', () {
      final toModel = _pattern(37, 1);
      final fromModel = _pattern(41, 2);
      final assets = _writeArAssets(toModel: toModel, fromModel: fromModel);

      Map<String, dynamic> base() => _manifest(_modelsWithAr(toModel, fromModel));

      final cases = <String, void Function(Map<String, dynamic>)>{
        'missing generated': (m) => m.remove('generated'),
        'generated wrong type': (m) => m['generated'] = 12,
        'missing baseUrl': (m) => m.remove('baseUrl'),
        'empty baseUrl': (m) => m['baseUrl'] = '',
        'missing models': (m) => m.remove('models'),
        'models not object': (m) => m['models'] = <dynamic>[],
        'variants not list': (m) => (m['models'] as Map<String, dynamic>)['es-en'] = <String, dynamic>{},
        'variant not object': (m) => ((m['models'] as Map<String, dynamic>)['es-en'] as List<dynamic>).add('x'),
      };
      for (final entry in cases.entries) {
        final manifest = base();
        entry.value(manifest);
        expect(
          () => builder.buildCatalog(manifest, bundledAssetsDir: assets.path),
          throwsFormatException,
          reason: entry.key,
        );
      }
    });

    test('fails loudly when bundled Arabic assets are missing or disagree', () {
      final toModel = _pattern(37, 1);
      final fromModel = _pattern(41, 2);

      // Empty asset directory -> missing model asset.
      final emptyAssets = Directory.systemTemp.createTempSync('lexilearn_catalog_empty_');
      addTearDown(() async {
        if (await emptyAssets.exists()) await emptyAssets.delete(recursive: true);
      });
      expect(
        () => builder.buildCatalog(
          _manifest(_modelsWithAr(toModel, fromModel)),
          bundledAssetsDir: emptyAssets.path,
        ),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains('Missing bundled asset'))),
      );

      // Assets from different bytes than the manifest model hash -> disagree.
      final mismatched = _writeArAssets(
        toModel: toModel,
        fromModel: _pattern(41, 99),
      );
      expect(
        () => builder.buildCatalog(
          _manifest(_modelsWithAr(toModel, fromModel)),
          bundledAssetsDir: mismatched.path,
        ),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains('disagrees'))),
      );
    });
  });

  group('committed catalog.json invariants', () {
    late Map<String, dynamic> catalog;
    late List<Map<String, dynamic>> bundles;

    setUpAll(() {
      final file = File('assets/translation/catalog.json');
      expect(file.existsSync(), isTrue);
      catalog = jsonDecode(file.readAsStringSync(encoding: utf8)) as Map<String, dynamic>;
      bundles = (catalog['bundles'] as List<dynamic>).cast<Map<String, dynamic>>();
    });

    test('54 bundles, ar first, exact language set, exclusions absent', () {
      expect(catalog.keys.toList(), <String>[
        'generated',
        'catalogVersion',
        'baseUrl',
        'bundledLanguage',
        'bundles',
      ]);
      expect(catalog['generated'], '2026-12-13T00:45:43Z');
      expect(catalog['catalogVersion'], '2026-12-13T00:45:43Z');
      expect(catalog['bundledLanguage'], 'ar');
      expect(catalog['baseUrl'], 'https://storage.googleapis.com/moz-fx-translations-data--303e-prod-translations-data');

      expect(bundles, hasLength(54));
      final codes = bundles.map((b) => b['code'] as String).toList();
      expect(codes.first, 'ar');
      expect(codes.sublist(1), [...codes.sublist(1)]..sort());
      expect(codes.toSet(), builder.languageNames.keys.toSet());
      expect(builder.languageNames, hasLength(54));
      for (final excluded in <String>['az', 'bs', 'hr', 'sr', 'hbs', 'nn', 'en']) {
        expect(codes, isNot(contains(excluded)), reason: excluded);
      }
    });

    test('labels, names, directions and remote paths are well formed', () {
      var totalFiles = 0;
      final splitDirections = <String>[];
      for (final bundle in bundles) {
        final code = bundle['code'] as String;
        expect(bundle['label'], '${code.toUpperCase().replaceAll('_', '-')}<==>EN');
        expect(bundle['nameAr'], isNotEmpty);
        expect(bundle['nameEn'], isNotEmpty);
        final directions = bundle['directions'] as Map<String, dynamic>;
        expect(directions.keys.toList(), <String>['toEnglish', 'fromEnglish']);
        for (final entry in <String, String>{'toEnglish': '$code-en', 'fromEnglish': 'en-$code'}.entries) {
          final direction = directions[entry.key] as Map<String, dynamic>;
          expect(direction['direction'], entry.value, reason: '${bundle['code']}/${entry.key}');
          expect(direction['architecture'], isIn(<String>['base-memory', 'base', 'tiny']));
          expect(direction['releaseStatus'], isIn(<String>['Release', 'Release Android']));
          final files = (direction['files'] as List<dynamic>).cast<Map<String, dynamic>>();
          totalFiles += files.length;
          final parts = files.map((f) => f['part'] as String).toList();
          expect(parts.take(2).toList(), <String>['model', 'lexicalShortlist']);
          final tail = parts.skip(2).toList();
          if (tail.length == 2) {
            expect(tail, <String>['srcVocab', 'trgVocab']);
            splitDirections.add(entry.value);
          } else {
            expect(tail, <String>['vocab']);
          }
          for (final file in files) {
            final remotePath = file['path'] as String;
            final fileName = file['fileName'] as String;
            expect(remotePath, startsWith('models/${entry.value}/'));
            expect(remotePath, endsWith('/$fileName.gz'));
            expect(p.posix.basename(remotePath), '$fileName.gz');
            expect(fileName, isNot(endsWith('.gz')));
            expect(file.containsKey('uncompressedSize'), isTrue);
            expect(file.containsKey('uncompressedHash'), isTrue);
            if (code == 'ar' || file['part'] == 'model') {
              expect(file['uncompressedSize'], isA<int>());
              expect(file['uncompressedSize'], greaterThan(0));
              expect(file['uncompressedHash'], matches(RegExp(r'^[0-9a-f]{64}$')));
            } else {
              expect(file['uncompressedSize'], isNull);
              expect(file['uncompressedHash'], isNull);
            }
          }
        }
      }
      expect(totalFiles, 329);
      expect(splitDirections.toSet(), <String>{'en-ja', 'en-ko', 'en-zh', 'en-zh_hant', 'zh_hant-en'});

      final zh = bundles.firstWhere((b) => b['code'] == 'zh');
      expect(zh['label'], 'ZH<==>EN');
      expect(zh['nameAr'], 'الصينية (المبسطة)');
      final zhTo = (zh['directions'] as Map<String, dynamic>)['toEnglish'] as Map<String, dynamic>;
      final zhFrom = (zh['directions'] as Map<String, dynamic>)['fromEnglish'] as Map<String, dynamic>;
      expect(zhTo['architecture'], 'base-memory');
      expect(zhTo['releaseStatus'], 'Release Android');
      expect(zhFrom['architecture'], 'base-memory');
      expect(zhFrom['releaseStatus'], 'Release');
      expect((zhFrom['files'] as List<dynamic>).map((f) => (f as Map<String, dynamic>)['part']).toList(), <String>['model', 'lexicalShortlist', 'srcVocab', 'trgVocab']);

      final ja = bundles.firstWhere((b) => b['code'] == 'ja');
      expect(((ja['directions'] as Map<String, dynamic>)['toEnglish'] as Map<String, dynamic>)['releaseStatus'], 'Release Android');
      expect(((ja['directions'] as Map<String, dynamic>)['fromEnglish'] as Map<String, dynamic>)['releaseStatus'], 'Release');

      final ko = bundles.firstWhere((b) => b['code'] == 'ko');
      expect(((ko['directions'] as Map<String, dynamic>)['toEnglish'] as Map<String, dynamic>)['releaseStatus'], 'Release Android');
      expect(((ko['directions'] as Map<String, dynamic>)['fromEnglish'] as Map<String, dynamic>)['releaseStatus'], 'Release Android');
      expect(((ko['directions'] as Map<String, dynamic>)['fromEnglish'] as Map<String, dynamic>)['files'] as List<dynamic>, hasLength(4));

      final zhHant = bundles.firstWhere((b) => b['code'] == 'zh_hant');
      expect(zhHant['label'], 'ZH-HANT<==>EN');
      expect(zhHant['nameAr'], 'الصينية (التقليدية)');
    });

    test('committed catalog is reproduced byte-for-byte from the real manifest when available', () {
      final manifestFile = File(builder.defaultManifestPath);
      if (!manifestFile.existsSync()) {
        markTestSkipped('Manifest not present at ${builder.defaultManifestPath}');
        return;
      }
      final manifest = jsonDecode(manifestFile.readAsStringSync(encoding: utf8)) as Map<String, dynamic>;
      final fresh = builder.encodeCatalog(builder.buildCatalog(manifest));
      final committed = File('assets/translation/catalog.json').readAsStringSync(encoding: utf8);
      expect(committed, fresh);
    });
  });
}

Map<String, dynamic> _manifest(Map<String, dynamic> models) => <String, dynamic>{
  'generated': '2026-01-02T03:04:05Z',
  'baseUrl': 'https://example.test/base/',
  'models': models,
};

Map<String, dynamic> _variant({
  required String architecture,
  required String? releaseStatus,
  List<String> parts = const <String>['vocab', 'model', 'lexicalShortlist'],
  String? modelHash,
  int modelSize = 1234,
  String pathPrefix = 'models/test',
}) {
  return <String, dynamic>{
    'architecture': architecture,
    'releaseStatus': releaseStatus,
    'files': <String, dynamic>{
      for (final part in parts)
        part: <String, dynamic>{
          'path': '$pathPrefix/${_fileNameFor(part)}.gz',
          if (part == 'model') 'uncompressedSize': modelSize,
          if (part == 'model') 'uncompressedHash': modelHash ?? _hashA,
        },
    },
  };
}

Map<String, dynamic> _arVariant(String direction, List<int> modelBytes) {
  return <String, dynamic>{
    'architecture': 'base-memory',
    'releaseStatus': 'Release',
    'files': <String, dynamic>{
      'vocab': <String, dynamic>{'path': 'models/$direction/retrain/${_fileNameFor('vocab')}.gz'},
      'model': <String, dynamic>{
        'path': 'models/$direction/retrain/${_fileNameFor('model')}.gz',
        'uncompressedSize': modelBytes.length,
        'uncompressedHash': sha256.convert(modelBytes).toString(),
      },
      'lexicalShortlist': <String, dynamic>{
        'path': 'models/$direction/retrain/${_fileNameFor('lexicalShortlist')}.gz',
      },
    },
  };
}

Map<String, dynamic> _modelsWithAr(List<int> toModel, List<int> fromModel) {
  return <String, dynamic>{
    'ar-en': <dynamic>[
      _variant(architecture: 'base', releaseStatus: null, modelSize: 999),
      _arVariant('ar-en', toModel),
    ],
    'en-ar': <dynamic>[
      _variant(architecture: 'base', releaseStatus: null, modelSize: 999),
      _arVariant('en-ar', fromModel),
    ],
    'es-en': <dynamic>[
      _variant(architecture: 'tiny', releaseStatus: 'Release'),
      _variant(architecture: 'base', releaseStatus: 'Release Desktop'),
      _variant(architecture: 'base', releaseStatus: 'Release'),
      _variant(architecture: 'base-memory', releaseStatus: 'Release Android'),
      _variant(architecture: 'base-memory', releaseStatus: 'Release', modelHash: _hashUpperA),
    ],
    'en-es': <dynamic>[
      _variant(architecture: 'base', releaseStatus: 'Release Desktop'),
      _variant(architecture: 'base-memory', releaseStatus: 'Release Android'),
      _variant(architecture: 'base-memory', releaseStatus: null),
      _variant(architecture: 'tiny', releaseStatus: 'Release'),
    ],
    // fr: only the to-English direction is stable -> excluded.
    'fr-en': <dynamic>[_variant(architecture: 'base-memory', releaseStatus: 'Release')],
    'en-fr': <dynamic>[
      _variant(architecture: 'base-memory', releaseStatus: 'Nightly'),
      _variant(architecture: 'base-memory', releaseStatus: null),
    ],
    // de: both directions exist but en-de has no stable variant -> excluded.
    'de-en': <dynamic>[_variant(architecture: 'base-memory', releaseStatus: 'Release')],
    'en-de': <dynamic>[
      _variant(architecture: 'base-memory', releaseStatus: 'Release Desktop'),
      _variant(architecture: 'tiny', releaseStatus: 'Nightly'),
    ],
    // da: tiny-only, stable tiny wins over Nightly.
    'da-en': <dynamic>[
      _variant(architecture: 'tiny', releaseStatus: 'Nightly'),
      _variant(architecture: 'tiny', releaseStatus: 'Release'),
    ],
    'en-da': <dynamic>[_variant(architecture: 'tiny', releaseStatus: 'Release')],
    // ja: split vocabulary scheme (srcVocab + trgVocab).
    'ja-en': <dynamic>[
      _variant(architecture: 'base-memory', releaseStatus: 'Release Android', parts: _splitParts),
    ],
    'en-ja': <dynamic>[
      _variant(architecture: 'base-memory', releaseStatus: 'Release', parts: _splitParts),
    ],
  };
}

/// Writes the six bundled Arabic fixture files under `ar-en/` and `en-ar/`.
Directory _writeArAssets({
  required List<int> toModel,
  required List<int> fromModel,
}) {
  final dir = Directory.systemTemp.createTempSync('lexilearn_catalog_assets_');
  addTearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });
  final files = <String, List<int>>{
    'ar-en/${_fileNameFor('model')}': toModel,
    'ar-en/${_fileNameFor('lexicalShortlist')}': _pattern(11, 1),
    'ar-en/${_fileNameFor('vocab')}': _pattern(7, 2),
    'en-ar/${_fileNameFor('model')}': fromModel,
    'en-ar/${_fileNameFor('lexicalShortlist')}': _pattern(13, 3),
    'en-ar/${_fileNameFor('vocab')}': _pattern(9, 4),
  };
  for (final entry in files.entries) {
    final file = File(p.joinAll(<String>[dir.path, ...entry.key.split('/')]));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(entry.value);
  }
  return dir;
}

Map<String, dynamic> _selectedVariant(Map<String, dynamic> manifest, String direction) {
  final models = manifest['models'] as Map<String, dynamic>;
  final variants = models[direction] as List<dynamic>;
  return variants.last as Map<String, dynamic>;
}

Map<String, dynamic> _bundle(Map<String, dynamic> catalog, String code) {
  return (catalog['bundles'] as List<dynamic>)
      .cast<Map<String, dynamic>>()
      .firstWhere((b) => b['code'] == code);
}

Map<String, dynamic> _direction(Map<String, dynamic> catalog, String code, String key) {
  final directions = _bundle(catalog, code)['directions'] as Map<String, dynamic>;
  return directions[key] as Map<String, dynamic>;
}

List<Map<String, dynamic>> _files(Map<String, dynamic> catalog, String code, String key) {
  return (_direction(catalog, code, key)['files'] as List<dynamic>)
      .cast<Map<String, dynamic>>();
}
