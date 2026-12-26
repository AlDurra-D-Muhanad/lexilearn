import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/translation_bundle.dart';

const List<String> _expectedCodes = <String>[
  'af', 'ar', 'be', 'bg', 'bn', 'ca', 'cs', 'da', 'de', 'el', 'es', 'et',
  'eu', 'fa', 'fi', 'fr', 'gl', 'gu', 'he', 'hi', 'hu', 'id', 'is', 'it',
  'ja', 'kn', 'ko', 'lt', 'lv', 'ml', 'mr', 'ms', 'nb', 'nl', 'no', 'pl',
  'pt', 'ro', 'ru', 'sk', 'sl', 'sq', 'sv', 'ta', 'te', 'th', 'tl', 'tr',
  'ug', 'uk', 'ur', 'vi', 'zh', 'zh_hant',
];

const Map<String, List<Object>> _arabicFileExpectations =
    <String, List<Object>>{
      'ar-en/model.aren.intgemm.alphas.bin': <Object>[
        31561787,
        '7b7af0282dc5f4d8805b9a298c2fa828967e3f09ca10f1942ebeea0b2cfc12fa',
      ],
      'ar-en/lex.50.50.aren.s2t.bin': <Object>[
        4627200,
        '4b45f14dbea40d368093a13563fc1ca48457ee70c1291c82b206f3baff210081',
      ],
      'ar-en/vocab.aren.spm': <Object>[
        860035,
        '51b4ee3f828d10015464523d0b4f5a6c086b0b2a9bde716a581001cf6c260366',
      ],
      'en-ar/model.enar.intgemm.alphas.bin': <Object>[
        31561787,
        'ae659d7045fc2e5d6ba50583586a5d94ee4358d92c019847e37b57a0e627faa8',
      ],
      'en-ar/lex.50.50.enar.s2t.bin': <Object>[
        3139692,
        '2b7194817c5dd9225ca90c0d908cc92e1d6d1f45625781a5feb037ac568d6a61',
      ],
      'en-ar/vocab.enar.spm': <Object>[
        863591,
        '8d93c54aa5e2044c416ec680b5ff9af0227bd698521666e8b1a1ea1b041fbae8',
      ],
    };

final String _hashA = List<String>.filled(64, 'a').join();

Matcher _throwsFormatException() => throwsA(isA<FormatException>());

void main() {
  group('shipped catalog.json', () {
    late String source;
    late TranslationCatalog catalog;

    setUpAll(() {
      final file = File('assets/translation/catalog.json');
      expect(file.existsSync(), isTrue, reason: 'catalog.json must be built');
      source = file.readAsStringSync();
      catalog = TranslationCatalog.fromJsonString(source);
    });

    test('has 54 bundles, ar first and bundled, the rest sorted', () {
      expect(catalog.generated, '2026-12-13T00:45:43Z');
      expect(catalog.catalogVersion, '2026-12-13T00:45:43Z');
      expect(
        catalog.baseUrl,
        'https://storage.googleapis.com/'
        'moz-fx-translations-data--303e-prod-translations-data',
      );
      expect(catalog.bundledLanguage, 'ar');
      expect(catalog.bundles.length, 54);
      expect(catalog.totalFiles, 329);

      final sortedRest = _expectedCodes.where((c) => c != 'ar').toList()..sort();
      expect(
        catalog.bundles.map((b) => b.code).toList(),
        <String>['ar', ...sortedRest],
      );

      expect(catalog.bundles.first.isBundled, isTrue);
      expect(catalog.bundles.skip(1).where((b) => b.isBundled), isEmpty);
      expect(catalog.bundled.code, 'ar');
      expect(catalog.bundled.isBundled, isTrue);
      expect(catalog.byCode('ar')!.isBundled, isTrue);
      expect(catalog.byCode('es')!.isBundled, isFalse);
      expect(catalog.byCode('en'), isNull);
      expect(catalog.byCode('unknown'), isNull);
    });

    test('excludes languages missing a stable direction', () {
      for (final code in <String>['az', 'bs', 'hr', 'sr', 'hbs', 'nn']) {
        expect(catalog.byCode(code), isNull, reason: '$code must be excluded');
      }
    });

    test('labels and names are populated', () {
      expect(catalog.byCode('ar')!.label, 'AR<==>EN');
      expect(catalog.byCode('es')!.label, 'ES<==>EN');
      expect(catalog.byCode('zh_hant')!.label, 'ZH-HANT<==>EN');
      expect(catalog.byCode('zh')!.label, 'ZH<==>EN');

      expect(catalog.byCode('ar')!.nameAr, 'العربية');
      expect(catalog.byCode('ar')!.nameEn, 'Arabic');
      expect(catalog.byCode('es')!.nameAr, 'الإسبانية');
      expect(catalog.byCode('es')!.nameEn, 'Spanish');
      expect(catalog.byCode('zh')!.nameAr, 'الصينية (المبسطة)');
      expect(catalog.byCode('zh_hant')!.nameAr, 'الصينية (التقليدية)');
      expect(catalog.byCode('nb')!.nameAr, 'النرويجية (بوكمول)');
      expect(catalog.byCode('no')!.nameAr, 'النرويجية');

      for (final bundle in catalog.bundles) {
        expect(bundle.nameAr.trim(), isNotEmpty, reason: bundle.code);
        expect(bundle.nameEn.trim(), isNotEmpty, reason: bundle.code);
        expect(bundle.label, endsWith('<==>EN'));
      }
    });

    test('selected variants follow the stable preference rules', () {
      void expectVariant(
        String code,
        String architecture,
        String releaseStatus, {
        bool toEnglish = true,
      }) {
        final direction = catalog.byCode(code)!.directionFor(
          toEnglish: toEnglish,
        );
        expect(
          direction.architecture,
          architecture,
          reason: '$code/${direction.direction} architecture',
        );
        expect(
          direction.releaseStatus,
          releaseStatus,
          reason: '$code/${direction.direction} releaseStatus',
        );
      }

      // base-memory / Release both ways.
      expectVariant('ar', 'base-memory', 'Release');
      expectVariant('ar', 'base-memory', 'Release', toEnglish: false);
      expectVariant('es', 'base-memory', 'Release');
      expectVariant('es', 'base-memory', 'Release', toEnglish: false);

      // zh-en is Release Android; en-zh is Release.
      expectVariant('zh', 'base-memory', 'Release Android');
      expectVariant('zh', 'base-memory', 'Release', toEnglish: false);

      // ja-en is Release Android; en-ja is Release.
      expectVariant('ja', 'base-memory', 'Release Android');
      expectVariant('ja', 'base-memory', 'Release', toEnglish: false);

      // ko-en (and en-ko) are Release Android.
      expectVariant('ko', 'base-memory', 'Release Android');
      expectVariant('ko', 'base-memory', 'Release Android', toEnglish: false);

      // tiny-only languages.
      expectVariant('da', 'tiny', 'Release');
      expectVariant('da', 'tiny', 'Release', toEnglish: false);

      for (final bundle in catalog.bundles) {
        for (final direction in bundle.directions) {
          expect(
            direction.architecture,
            isIn(<String>['base-memory', 'base', 'tiny']),
            reason: direction.direction,
          );
          expect(
            direction.releaseStatus,
            isIn(<String>['Release', 'Release Android']),
            reason: direction.direction,
          );
        }
      }
    });

    test('every direction has model, shortlist and vocab files in order', () {
      var fourFileDirections = 0;
      for (final bundle in catalog.bundles) {
        expect(bundle.directions, hasLength(2));
        expect(identical(bundle.directionFor(toEnglish: true), bundle.toEnglish), isTrue);
        expect(identical(bundle.directionFor(toEnglish: false), bundle.fromEnglish), isTrue);

        for (final direction in bundle.directions) {
          final isToEnglish = identical(direction, bundle.toEnglish);
          expect(
            direction.direction,
            isToEnglish ? '${bundle.code}-en' : 'en-${bundle.code}',
          );
          expect(direction.from, isToEnglish ? bundle.code : 'en');
          expect(direction.to, isToEnglish ? 'en' : bundle.code);

          final parts = direction.files.map((f) => f.part).toList();
          expect(parts.take(2).toList(), <String>['model', 'lexicalShortlist']);
          final tail = parts.skip(2).toList();
          final bool isSplit;
          if (tail.length == 1 && tail.single == 'vocab') {
            isSplit = false;
          } else {
            expect(tail, <String>['srcVocab', 'trgVocab'], reason: direction.direction);
            isSplit = true;
            fourFileDirections++;
          }

          expect(direction.allFiles.toList(), direction.files);
          expect(direction.model.part, 'model');
          expect(direction.model.isModel, isTrue);
          expect(direction.model.isShortlist, isFalse);
          expect(direction.model.isVocab, isFalse);
          expect(direction.shortlist.part, 'lexicalShortlist');
          expect(direction.shortlist.isShortlist, isTrue);
          expect(direction.shortlist.isModel, isFalse);
          expect(direction.shortlist.isVocab, isFalse);

          final vocabs = direction.vocabs;
          if (isSplit) {
            expect(vocabs.map((f) => f.part).toList(), <String>['srcVocab', 'trgVocab']);
          } else {
            expect(vocabs.map((f) => f.part).toList(), <String>['vocab']);
          }
          expect(vocabs.every((f) => f.isVocab), isTrue);

          for (final file in direction.files) {
            expect(file.remotePath, endsWith('.gz'));
            expect(file.fileName, isNot(endsWith('.gz')));
            final segments = file.remotePath.split('/');
            expect(segments.last, '${file.fileName}.gz');
          }
        }
      }
      expect(fourFileDirections, 5);

      // Split vocabularies are exactly the known directions.
      expect(
        catalog.byCode('ja')!.fromEnglish.files.map((f) => f.fileName).toList(),
        <String>[
          'model.enja.intgemm.alphas.bin',
          'lex.50.50.enja.s2t.bin',
          'srcvocab.enja.spm',
          'trgvocab.enja.spm',
        ],
      );
      expect(catalog.byCode('zh_hant')!.toEnglish.vocabs, hasLength(2));
      expect(catalog.byCode('zh_hant')!.fromEnglish.vocabs, hasLength(2));
    });

    test('size and hash metadata is present where expected', () {
      final hex64 = RegExp(r'^[0-9a-f]{64}$');
      for (final bundle in catalog.bundles) {
        for (final direction in bundle.directions) {
          for (final file in direction.files) {
            if (bundle.code == 'ar') {
              expect(file.uncompressedSize, isNotNull, reason: '${direction.direction}/${file.part}');
              expect(file.uncompressedHash, matches(hex64), reason: '${direction.direction}/${file.part}');
            } else if (file.isModel) {
              expect(file.uncompressedSize, greaterThan(0), reason: direction.direction);
              expect(file.uncompressedHash, matches(hex64), reason: direction.direction);
            } else {
              expect(file.uncompressedSize, isNull, reason: '${direction.direction}/${file.part}');
              expect(file.uncompressedHash, isNull, reason: '${direction.direction}/${file.part}');
            }
          }
        }
      }
    });

    test('bundled Arabic assets match catalog sizes and sha256 hashes', () {
      final ar = catalog.bundled;
      final specs = <String, TranslationFileSpec>{
        for (final direction in ar.directions)
          for (final file in direction.files)
            '${direction.direction}/${file.fileName}': file,
      };
      expect(specs.keys.toSet(), _arabicFileExpectations.keys.toSet());

      for (final entry in _arabicFileExpectations.entries) {
        final spec = specs[entry.key]!;
        final expectedSize = entry.value[0] as int;
        final expectedHash = entry.value[1] as String;

        expect(spec.uncompressedSize, expectedSize, reason: entry.key);
        expect(spec.uncompressedHash, expectedHash, reason: entry.key);

        final asset = File('assets/translation/ar/${entry.key}');
        expect(asset.existsSync(), isTrue, reason: asset.path);
        final bytes = asset.readAsBytesSync();
        expect(bytes.length, expectedSize, reason: asset.path);
        expect(bytes.length, spec.uncompressedSize, reason: asset.path);
        final actualHash = sha256.convert(bytes).toString();
        expect(actualHash, expectedHash, reason: asset.path);
        expect(actualHash, spec.uncompressedHash, reason: asset.path);
      }
    });

    test('remoteUrl joins baseUrl and remotePath', () {
      final es = catalog.byCode('es')!.toEnglish.model;
      expect(
        catalog.remoteUrl(es),
        'https://storage.googleapis.com/'
        'moz-fx-translations-data--303e-prod-translations-data/'
        '${es.remotePath}',
      );
      expect(catalog.remoteUrl(es), isNot(contains('//models/')));

      final trailingSlash = TranslationCatalog(
        generated: 'g',
        catalogVersion: 'v',
        baseUrl: 'https://example.test/bundles/',
        bundledLanguage: 'ar',
        bundles: const <TranslationBundleSpec>[],
      );
      expect(
        trailingSlash.remoteUrl(
          const TranslationFileSpec(
            part: 'model',
            remotePath: 'models/x/model.bin.gz',
            fileName: 'model.bin',
          ),
        ),
        'https://example.test/bundles/models/x/model.bin.gz',
      );
    });
  });

  group('model classes', () {
    test('file spec helpers', () {
      const model = TranslationFileSpec(
        part: 'model',
        remotePath: 'models/m.gz',
        fileName: 'm',
        uncompressedSize: 12,
        uncompressedHash: 'abc',
      );
      expect(model.isModel, isTrue);
      expect(model.isShortlist, isFalse);
      expect(model.isVocab, isFalse);

      const shortlist = TranslationFileSpec(
        part: 'lexicalShortlist',
        remotePath: 'models/l.gz',
        fileName: 'l',
      );
      expect(shortlist.isShortlist, isTrue);
      expect(shortlist.isModel, isFalse);
      expect(shortlist.isVocab, isFalse);
      expect(shortlist.uncompressedSize, isNull);
      expect(shortlist.uncompressedHash, isNull);

      for (final part in <String>['vocab', 'srcVocab', 'trgVocab']) {
        final spec = TranslationFileSpec(
          part: part,
          remotePath: 'models/v.gz',
          fileName: 'v',
        );
        expect(spec.isVocab, isTrue, reason: part);
        expect(spec.isModel, isFalse, reason: part);
        expect(spec.isShortlist, isFalse, reason: part);
      }
    });

    test('direction getters, missing-part errors and vocabs ordering', () {
      const direction = TranslationDirectionSpec(
        direction: 'xx-en',
        from: 'xx',
        to: 'en',
        architecture: 'tiny',
        releaseStatus: 'Release',
        files: <TranslationFileSpec>[],
      );
      expect(direction.allFiles, isEmpty);
      expect(direction.vocabs, isEmpty);
      expect(() => direction.model, throwsStateError);
      expect(() => direction.shortlist, throwsStateError);

      const split = TranslationDirectionSpec(
        direction: 'en-xx',
        from: 'en',
        to: 'xx',
        architecture: 'tiny',
        releaseStatus: null,
        files: <TranslationFileSpec>[
          TranslationFileSpec(part: 'model', remotePath: 'm.gz', fileName: 'm'),
          TranslationFileSpec(part: 'lexicalShortlist', remotePath: 'l.gz', fileName: 'l'),
          TranslationFileSpec(part: 'trgVocab', remotePath: 't.gz', fileName: 't'),
          TranslationFileSpec(part: 'srcVocab', remotePath: 's.gz', fileName: 's'),
        ],
      );
      expect(split.vocabs.map((f) => f.part).toList(), <String>['srcVocab', 'trgVocab']);
      expect(split.vocabs.map((f) => f.fileName).toList(), <String>['s', 't']);
      expect(
        () => split.vocabs.add(split.model),
        throwsUnsupportedError,
      );

      // Parsed direction lists are unmodifiable.
      final parsed = TranslationDirectionSpec.fromJson(<String, dynamic>{
        'direction': 'xx-en',
        'from': 'xx',
        'to': 'en',
        'architecture': 'tiny',
        'releaseStatus': 'Release',
        'files': <dynamic>[
          <String, dynamic>{
            'part': 'model',
            'path': 'models/xx/model.gz',
            'fileName': 'model',
            'uncompressedSize': 5,
            'uncompressedHash': _hashA,
          },
          <String, dynamic>{
            'part': 'lexicalShortlist',
            'path': 'models/xx/lex.gz',
            'fileName': 'lex',
            'uncompressedSize': null,
            'uncompressedHash': null,
          },
          <String, dynamic>{
            'part': 'vocab',
            'path': 'models/xx/vocab.gz',
            'fileName': 'vocab',
            'uncompressedSize': null,
            'uncompressedHash': null,
          },
        ],
      });
      expect(parsed.model.fileName, 'model');
      expect(() => parsed.files.add(parsed.model), throwsUnsupportedError);
    });

    test('bundle directions and bundled lookup when bundled bundle is absent', () {
      final catalog = TranslationCatalog(
        generated: 'g',
        catalogVersion: 'v',
        baseUrl: 'https://example.test',
        bundledLanguage: 'ar',
        bundles: <TranslationBundleSpec>[_bundleJsonToSpec('es')],
      );
      expect(catalog.bundles, hasLength(1));
      expect(catalog.byCode('es')!.isBundled, isFalse);
      expect(() => catalog.bundled, throwsStateError);
      expect(
        () => catalog.bundles.add(catalog.bundles.first),
        throwsUnsupportedError,
      );
      expect(catalog.totalFiles, 6);
    });

    test('unmodifiable bundles from parsed catalogs', () {
      final catalog = TranslationCatalog.fromJson(_validCatalogJson());
      expect(catalog.byCode('ar')!.isBundled, isTrue);
      expect(catalog.byCode('es')!.isBundled, isFalse);
      expect(() => catalog.bundles.add(catalog.bundles.first), throwsUnsupportedError);
      expect(() => catalog.byCode('es')!.toEnglish.files.clear(), throwsUnsupportedError);
      expect(() => catalog.byCode('es')!.directions.add(catalog.byCode('es')!.toEnglish), throwsUnsupportedError);
    });
  });

  group('defensive parsing', () {
    test('valid minimal catalog parses with bundledLanguage-driven isBundled', () {
      final json = _validCatalogJson();
      final catalog = TranslationCatalog.fromJson(json);
      expect(catalog.generated, '2026-01-01T00:00:00Z');
      expect(catalog.catalogVersion, '2026-01-01T00:00:00Z');
      expect(catalog.baseUrl, 'https://example.test/root');
      expect(catalog.bundledLanguage, 'ar');
      expect(catalog.bundles.map((b) => b.code).toList(), <String>['ar', 'es']);
      expect(catalog.bundled.code, 'ar');
      expect(catalog.byCode('es')!.toEnglish.architecture, 'base-memory');
      expect(catalog.byCode('es')!.toEnglish.releaseStatus, 'Release');
      expect(catalog.totalFiles, 12);
      expect(
        catalog.remoteUrl(catalog.byCode('es')!.toEnglish.model),
        'https://example.test/root/models/es-en/model_file.gz',
      );

      // Missing releaseStatus is allowed (nullable) ...
      final nullable = _validCatalogJson();
      _direction(nullable, 'es', 'toEnglish').remove('releaseStatus');
      // ... and missing optional file metadata is allowed.
      final file = (_direction(nullable, 'es', 'toEnglish')['files'] as List<dynamic>).first as Map<String, dynamic>;
      file.remove('uncompressedSize');
      file.remove('uncompressedHash');
      final parsed = TranslationCatalog.fromJson(nullable);
      expect(parsed.byCode('es')!.toEnglish.releaseStatus, isNull);
      expect(parsed.byCode('es')!.toEnglish.model.uncompressedSize, isNull);
      expect(parsed.byCode('es')!.toEnglish.model.uncompressedHash, isNull);
    });

    test('rejects malformed JSON text and non-object roots', () {
      expect(() => TranslationCatalog.fromJsonString('not json'), _throwsFormatException());
      expect(() => TranslationCatalog.fromJsonString(''), _throwsFormatException());
      expect(() => TranslationCatalog.fromJsonString('[]'), _throwsFormatException());
      expect(() => TranslationCatalog.fromJsonString('"text"'), _throwsFormatException());
      expect(() => TranslationCatalog.fromJsonString('null'), _throwsFormatException());
    });

    test('rejects missing or mistyped top-level fields', () {
      final cases = <String, void Function(Map<String, dynamic>)>{
        'missing generated': (j) => j.remove('generated'),
        'generated not string': (j) => j['generated'] = 12,
        'empty generated': (j) => j['generated'] = '',
        'missing catalogVersion': (j) => j.remove('catalogVersion'),
        'catalogVersion null': (j) => j['catalogVersion'] = null,
        'missing baseUrl': (j) => j.remove('baseUrl'),
        'baseUrl not string': (j) => j['baseUrl'] = 5,
        'missing bundledLanguage': (j) => j.remove('bundledLanguage'),
        'bundledLanguage not string': (j) => j['bundledLanguage'] = true,
        'missing bundles': (j) => j.remove('bundles'),
        'bundles not list': (j) => j['bundles'] = <String, dynamic>{},
        'bundle not object': (j) => j['bundles'] = <dynamic>[
          ...(j['bundles'] as List<dynamic>),
          'oops',
        ],
      };
      for (final entry in cases.entries) {
        final json = _validCatalogJson();
        entry.value(json);
        expect(
          () => TranslationCatalog.fromJson(json),
          _throwsFormatException(),
          reason: entry.key,
        );
      }
    });

    test('rejects malformed bundle, direction and file entries', () {
      final bundleCases = <String, void Function(Map<String, dynamic>)>{
        'missing code': (b) => b.remove('code'),
        'empty code': (b) => b['code'] = '',
        'code not string': (b) => b['code'] = 7,
        'missing nameAr': (b) => b.remove('nameAr'),
        'nameAr not string': (b) => b['nameAr'] = <String>[],
        'missing nameEn': (b) => b.remove('nameEn'),
        'missing label': (b) => b.remove('label'),
        'missing directions': (b) => b.remove('directions'),
        'directions not object': (b) => b['directions'] = <dynamic>[],
        'missing toEnglish': (b) => (b['directions'] as Map<String, dynamic>).remove('toEnglish'),
        'missing fromEnglish': (b) => (b['directions'] as Map<String, dynamic>).remove('fromEnglish'),
        'toEnglish not object': (b) => (b['directions'] as Map<String, dynamic>)['toEnglish'] = 'x',
      };
      for (final entry in bundleCases.entries) {
        final json = _validCatalogJson();
        entry.value((json['bundles'] as List<dynamic>).first as Map<String, dynamic>);
        expect(
          () => TranslationCatalog.fromJson(json),
          _throwsFormatException(),
          reason: entry.key,
        );
      }

      final directionCases = <String, void Function(Map<String, dynamic>)>{
        'missing direction': (d) => d.remove('direction'),
        'missing from': (d) => d.remove('from'),
        'missing to': (d) => d.remove('to'),
        'missing architecture': (d) => d.remove('architecture'),
        'empty architecture': (d) => d['architecture'] = '',
        'releaseStatus wrong type': (d) => d['releaseStatus'] = 1,
        'releaseStatus empty string': (d) => d['releaseStatus'] = '',
        'missing files': (d) => d.remove('files'),
        'files not list': (d) => d['files'] = <String, dynamic>{},
        'file not object': (d) => d['files'] = <dynamic>[
          ...(d['files'] as List<dynamic>),
          3,
        ],
      };
      for (final entry in directionCases.entries) {
        final json = _validCatalogJson();
        entry.value(_direction(json, 'ar', 'toEnglish'));
        expect(
          () => TranslationCatalog.fromJson(json),
          _throwsFormatException(),
          reason: entry.key,
        );
      }

      final fileCases = <String, void Function(Map<String, dynamic>)>{
        'missing part': (f) => f.remove('part'),
        'missing path': (f) => f.remove('path'),
        'missing fileName': (f) => f.remove('fileName'),
        'empty fileName': (f) => f['fileName'] = '',
        'size wrong type': (f) => f['uncompressedSize'] = '10',
        'size negative': (f) => f['uncompressedSize'] = -1,
        'size double': (f) => f['uncompressedSize'] = 1.5,
        'hash wrong type': (f) => f['uncompressedHash'] = 12,
        'hash empty': (f) => f['uncompressedHash'] = '',
      };
      for (final entry in fileCases.entries) {
        final json = _validCatalogJson();
        final files = _direction(json, 'ar', 'toEnglish')['files'] as List<dynamic>;
        entry.value(files.first as Map<String, dynamic>);
        expect(
          () => TranslationCatalog.fromJson(json),
          _throwsFormatException(),
          reason: entry.key,
        );
      }
    });

    test('rejects duplicate bundle codes', () {
      final json = _validCatalogJson();
      final bundles = json['bundles'] as List<dynamic>;
      bundles.add(deepCopyMap(bundles[1] as Map<String, dynamic>));
      expect(() => TranslationCatalog.fromJson(json), _throwsFormatException());
    });
  });
}

const String _hash = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

Map<String, dynamic> _directionJson(
  String direction,
  String from,
  String to, {
  List<String> parts = const <String>['model', 'lexicalShortlist', 'vocab'],
}) {
  return <String, dynamic>{
    'direction': direction,
    'from': from,
    'to': to,
    'architecture': 'base-memory',
    'releaseStatus': 'Release',
    'files': <Map<String, dynamic>>[
      for (final part in parts)
        <String, dynamic>{
          'part': part,
          'path': 'models/$direction/${part}_file.gz',
          'fileName': '${part}_file',
          'uncompressedSize': part == 'model' ? 42 : null,
          'uncompressedHash': part == 'model' ? _hash : null,
        },
    ],
  };
}

Map<String, dynamic> _bundleJson(String code) {
  return <String, dynamic>{
    'code': code,
    'nameAr': 'لغة',
    'nameEn': 'Language',
    'label': '${code.toUpperCase()}<==>EN',
    'directions': <String, dynamic>{
      'toEnglish': _directionJson('$code-en', code, 'en'),
      'fromEnglish': _directionJson('en-$code', 'en', code),
    },
  };
}

Map<String, dynamic> _validCatalogJson() {
  return <String, dynamic>{
    'generated': '2026-01-01T00:00:00Z',
    'catalogVersion': '2026-01-01T00:00:00Z',
    'baseUrl': 'https://example.test/root',
    'bundledLanguage': 'ar',
    'bundles': <Map<String, dynamic>>[_bundleJson('ar'), _bundleJson('es')],
  };
}

Map<String, dynamic> _direction(
  Map<String, dynamic> catalogJson,
  String code,
  String key,
) {
  for (final raw in catalogJson['bundles'] as List<dynamic>) {
    final bundle = raw as Map<String, dynamic>;
    if (bundle['code'] == code) {
      return (bundle['directions'] as Map<String, dynamic>)[key]
          as Map<String, dynamic>;
    }
  }
  throw StateError('No bundle $code');
}

Map<String, dynamic> deepCopyMap(Map<String, dynamic> source) =>
    jsonDecode(jsonEncode(source)) as Map<String, dynamic>;

TranslationBundleSpec _bundleJsonToSpec(String code) {
  final bundle = _bundleJson(code);
  return TranslationBundleSpec.fromJson(bundle, isBundled: false);
}
