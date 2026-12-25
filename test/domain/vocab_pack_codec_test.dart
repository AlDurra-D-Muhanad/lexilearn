import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/pack_codec.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';

Map<String, Object?> _entryJson([Map<String, Object?> overrides = const <String, Object?>{}]) =>
    <String, Object?>{
      'id': 'a-1',
      'term': 'A',
      'translations': <Object?>['x'],
      ...overrides,
    };

String _packJson({
  Map<String, Object?> overrides = const <String, Object?>{},
  List<Object?>? entries,
}) =>
    jsonEncode(<String, Object?>{
      'schemaVersion': 1,
      'packId': 'p',
      'title': 'T',
      'sourceLanguage': 'en',
      'targetLanguage': 'ar',
      'entries': entries ?? <Object?>[_entryJson()],
      ...overrides,
    });

void main() {
  group('PackCodec', () {
    test('decodes a well-formed pack', () {
      final json = '''
{
  "schemaVersion": 1,
  "packId": "english_ar_v1",
  "title": "English to Arabic",
  "sourceLanguage": "en",
  "targetLanguage": "ar",
  "entries": [
    {"id": "fever-a1b2c3", "term": "fever", "translations": ["\\u062d\\u0645\\u0649", "\\u0633\\u062e\\u0648\\u0646\\u0629"]}
  ]
}
''';
      final pack = PackCodec.decodePack(json);
      expect(pack.schemaVersion, 1);
      expect(pack.packId, 'english_ar_v1');
      expect(pack.entryCount, 1);
      expect(pack.entries.first.term, 'fever');
      expect(pack.entries.first.translations, hasLength(2));
      expect(pack.entries.first.note, isEmpty);
    });

    test('encode then decode round-trips without loss', () {
      final original = PackCodec.decodePack('''
{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar",
 "entries":[{"id":"a-000001","term":"A","translations":["x"],"note":"n"}]}
''');
      final again = PackCodec.decodePack(PackCodec.encodePack(original));
      expect(again.entries.single, original.entries.single);
      expect(again.packId, original.packId);
    });

    test('rejects text that is not JSON', () {
      expect(() => PackCodec.decodePack('not json at all'),
          throwsA(isA<PackDecodeException>()));
    });

    test('rejects JSON whose root is not an object', () {
      expect(() => PackCodec.decodePack('[1,2,3]'),
          throwsA(isA<PackDecodeException>()));
    });

    test('rejects a missing entries list', () {
      expect(
        () => PackCodec.decodePack(
            '{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar"}'),
        throwsA(isA<PackDecodeException>()),
      );
    });

    test('rejects an unsupported schemaVersion instead of guessing', () {
      expect(
        () => PackCodec.decodePack(
            '{"schemaVersion":99,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar","entries":[]}'),
        throwsA(isA<PackDecodeException>()),
      );
    });

    test('rejects an entry whose translations is not a list of strings', () {
      expect(
        () => PackCodec.decodePack(
            '{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar",'
            '"entries":[{"id":"a-1","term":"A","translations":"x"}]}'),
        throwsA(isA<PackDecodeException>()),
      );
    });

    test('rejects an entry with an empty term', () {
      expect(
        () => PackCodec.decodePack(
            '{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar",'
            '"entries":[{"id":"a-1","term":"   ","translations":["x"]}]}'),
        throwsA(isA<PackDecodeException>()),
      );
    });

    test('rejects two entries sharing the same id', () {
      expect(
        () => PackCodec.decodePack(
            '{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar",'
            '"entries":[{"id":"dup","term":"A","translations":["x"]},{"id":"dup","term":"B","translations":["y"]}]}'),
        throwsA(isA<PackDecodeException>()),
      );
    });

    test('keeps phonetic, part of speech, synonyms, and examples', () {
      final pack = PackCodec.decodePack('''
{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar",
 "entries":[{"id":"s-1","term":"serenity","translations":["الهدوء"],
   "phonetic":"/səˈrenəti/","partOfSpeech":"noun",
   "synonyms":["peace","tranquility"],
   "examples":["The room was filled with serenity."]}]}
''');
      final entry = pack.entries.single;
      expect(entry.phonetic, '/səˈrenəti/');
      expect(entry.partOfSpeech, 'noun');
      expect(entry.synonyms, <String>['peace', 'tranquility']);
      expect(entry.examples, hasLength(1));
    });

    test('a bundled entry with none of that data loads with empty fields', () {
      final pack = PackCodec.decodePack(
          '{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en",'
          '"targetLanguage":"ar","entries":[{"id":"f-1","term":"fever","translations":["حمى"]}]}');
      final entry = pack.entries.single;
      expect(entry.phonetic, isEmpty);
      expect(entry.partOfSpeech, isEmpty);
      expect(entry.synonyms, isEmpty);
      expect(entry.examples, isEmpty);
    });

    test('a rich entry survives encode then decode unchanged', () {
      final pack = PackCodec.decodePack('''
{"schemaVersion":1,"packId":"p","title":"T","sourceLanguage":"en","targetLanguage":"ar",
 "entries":[{"id":"s-1","term":"serenity","translations":["الهدوء"],
   "phonetic":"/x/","partOfSpeech":"noun",
   "synonyms":["peace"],"examples":["e1","e2"]}]}
''');
      final again = PackCodec.decodePack(PackCodec.encodePack(pack));
      expect(again.entries.single, pack.entries.single);
    });
  });

  group('PackCodec strict shapes', () {
    test('rejects an empty entries list', () {
      expect(
        () => PackCodec.decodePack(_packJson(entries: <Object?>[])),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('no entries'))),
      );
    });

    test('rejects an entry with a blank translation', () {
      expect(
        () => PackCodec.decodePack(_packJson(entries: <Object?>[
          _entryJson(<String, Object?>{
            'translations': <Object?>['ok', '   '],
          }),
        ])),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('empty translation'))),
      );
    });

    test('rejects an entry with a non-string translation', () {
      expect(
        () => PackCodec.decodePack(_packJson(entries: <Object?>[
          _entryJson(<String, Object?>{
            'translations': <Object?>[7],
          }),
        ])),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('non-string translation'))),
      );
    });

    test('rejects missing and empty translations', () {
      for (final translations in <Object?>[null, <Object?>[]]) {
        expect(
          () => PackCodec.decodePack(_packJson(entries: <Object?>[
            <String, Object?>{'id': 'a-1', 'term': 'A', 'translations': translations},
          ])),
          throwsA(isA<PackDecodeException>()),
          reason: 'translations: $translations',
        );
      }
    });

    test('schemaVersion must be a whole number, not a string or a fraction',
        () {
      expect(
        () => PackCodec.decodePack(
            _packJson(overrides: <String, Object?>{'schemaVersion': '1'})),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('numeric'))),
      );
      expect(
        () => PackCodec.decodePack(
            _packJson(overrides: <String, Object?>{'schemaVersion': 1.5})),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('whole number'))),
      );
      // A whole number written as a JSON double is still a whole number.
      expect(
        PackCodec.decodePack(
            _packJson(overrides: <String, Object?>{'schemaVersion': 1.0}))
            .schemaVersion,
        1,
      );
    });

    test('rejects a pack over the entry cap before decoding its entries', () {
      final raw = List<Object?>.filled(
          PackCodec.maxEntriesPerPack + 1, <String, Object?>{});
      expect(
        () => PackCodec.decodePack(_packJson(entries: raw)),
        throwsA(isA<PackDecodeException>().having((e) => e.message, 'message',
            contains('${PackCodec.maxEntriesPerPack}'))),
      );
    });

    test('rejects non-string pack fields with a sentence', () {
      final cases = <String, Map<String, Object?>>{
        'packId': <String, Object?>{'packId': 7},
        'blank packId': <String, Object?>{'packId': '   '},
        'title': <String, Object?>{'title': 7},
        'blank title': <String, Object?>{'title': '   '},
        'sourceLanguage': <String, Object?>{'sourceLanguage': 7},
        'targetLanguage': <String, Object?>{'targetLanguage': true},
        'entries non-list': <String, Object?>{'entries': 'not a list'},
      };
      for (final entry in cases.entries) {
        expect(
          () => PackCodec.decodePack(_packJson(overrides: entry.value)),
          throwsA(isA<PackDecodeException>()),
          reason: '${entry.key} must be a PackDecodeException',
        );
      }
    });

    test('rejects non-string entry fields and list items with a sentence', () {
      final cases = <String, Map<String, Object?>>{
        'blank id': <String, Object?>{'id': '  '},
        'non-string id': <String, Object?>{'id': 7},
        'blank term': <String, Object?>{'term': ''},
        'non-string term': <String, Object?>{'term': 7},
        'non-string note': <String, Object?>{'note': 7},
        'non-string phonetic': <String, Object?>{'phonetic': <Object?>[]},
        'non-string partOfSpeech': <String, Object?>{'partOfSpeech': 7},
        'non-list synonyms': <String, Object?>{'synonyms': 'peace'},
        'non-string synonyms item': <String, Object?>{
          'synonyms': <Object?>[7],
        },
        'non-list examples': <String, Object?>{'examples': 'e1'},
        'non-string examples item': <String, Object?>{
          'examples': <Object?>['e1', 7],
        },
      };
      for (final entry in cases.entries) {
        expect(
          () => PackCodec.decodePack(_packJson(entries: <Object?>[
            _entryJson(entry.value),
          ])),
          throwsA(isA<PackDecodeException>()),
          reason: '${entry.key} must be a PackDecodeException',
        );
      }
    });

    test('rejects a non-object entry and an entry with a non-string key', () {
      expect(
        () => PackCodec.decodePack(_packJson(entries: <Object?>['not a map'])),
        throwsA(isA<PackDecodeException>()),
      );
      expect(
        () => PackCodec.packFromDocument(<String, Object?>{
          'schemaVersion': 1,
          'packId': 'p',
          'title': 'T',
          'sourceLanguage': 'en',
          'targetLanguage': 'ar',
          'entries': <Object?>[
            <Object?, Object?>{
              1: 'x',
              'id': 'a-1',
              'term': 'A',
              'translations': <Object?>['x'],
            },
          ],
        }),
        throwsA(isA<PackDecodeException>()),
      );
    });
  });

  group('wholeNumberOrNull', () {
    test('accepts ints and integral doubles', () {
      expect(wholeNumberOrNull(0), 0);
      expect(wholeNumberOrNull(7), 7);
      expect(wholeNumberOrNull(-3), -3);
      expect(wholeNumberOrNull(1.0), 1);
      expect(wholeNumberOrNull(-2.0), -2);
      expect(wholeNumberOrNull(10000.0), 10000);
    });

    test('rejects fractions, non-finite doubles and non-numbers', () {
      for (final value in <Object?>[
        1.5,
        -0.25,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        '1',
        null,
        true,
        <Object?>[1],
      ]) {
        expect(wholeNumberOrNull(value), isNull, reason: 'value: $value');
      }
    });
  });

  group('VocabEntry.fromJson', () {
    test('copies its lists eagerly into unmodifiable lists', () {
      final translations = <String>['x'];
      final synonyms = <String>['y'];
      final examples = <String>['z'];
      final entry = VocabEntry.fromJson(<String, Object?>{
        'id': 'a-1',
        'term': 'A',
        'translations': translations,
        'synonyms': synonyms,
        'examples': examples,
      });
      translations.add('mutated');
      synonyms.add('mutated');
      examples.add('mutated');

      expect(entry.translations, <String>['x']);
      expect(entry.synonyms, <String>['y']);
      expect(entry.examples, <String>['z']);
      expect(() => entry.translations.add('nope'), throwsUnsupportedError);
      expect(() => entry.synonyms.add('nope'), throwsUnsupportedError);
      expect(() => entry.examples.add('nope'), throwsUnsupportedError);
    });

    test('malformed shapes are all PackDecodeException', () {
      final cases = <String, Map<String, Object?>>{
        'missing id': <String, Object?>{'term': 'A', 'translations': <Object?>['x']},
        'missing term': <String, Object?>{'id': 'a-1', 'translations': <Object?>['x']},
        'missing translations': <String, Object?>{'id': 'a-1', 'term': 'A'},
        'translations not a list': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': 'x',
        },
        'empty translations': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>[],
        },
        'non-string translation': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>[7],
        },
        'blank translation': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>[' '],
        },
        'non-string note': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>['x'],
          'note': 7,
        },
        'non-string phonetic': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>['x'],
          'phonetic': 7,
        },
        'non-string partOfSpeech': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>['x'],
          'partOfSpeech': 7,
        },
        'synonyms non-list': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>['x'],
          'synonyms': 'y',
        },
        'synonyms non-string item': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>['x'],
          'synonyms': <Object?>[7],
        },
        'examples non-list': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>['x'],
          'examples': 'z',
        },
        'examples non-string item': <String, Object?>{
          'id': 'a-1',
          'term': 'A',
          'translations': <Object?>['x'],
          'examples': <Object?>[7],
        },
      };
      for (final entry in cases.entries) {
        expect(
          () => VocabEntry.fromJson(entry.value),
          throwsA(isA<PackDecodeException>()),
          reason: '${entry.key} must be a PackDecodeException',
        );
      }
    });
  });

  group('VocabPack.fromJson', () {
    test('rejects malformed and duplicate entries as PackDecodeException', () {
      final base = <String, Object?>{
        'schemaVersion': 1,
        'packId': 'p',
        'title': 'T',
        'sourceLanguage': 'en',
        'targetLanguage': 'ar',
      };
      expect(
        () => VocabPack.fromJson(<String, Object?>{
          ...base,
          'entries': <Object?>[_entryJson(), _entryJson()],
        }),
        throwsA(isA<PackDecodeException>()
            .having((e) => e.message, 'message', contains('Duplicate entry id'))),
      );
      expect(
        () => VocabPack.fromJson(<String, Object?>{...base, 'entries': <Object?>[1]}),
        throwsA(isA<PackDecodeException>()),
      );
      expect(
        () => VocabPack.fromJson(<String, Object?>{
          ...base,
          'entries': <Object?>[
            <Object?, Object?>{
              1: 'x',
              'id': 'a',
              'term': 'A',
              'translations': <Object?>['x'],
            },
          ],
        }),
        throwsA(isA<PackDecodeException>()),
      );
      for (final badVersion in <Object?>[null, '1', 1.5, double.infinity]) {
        expect(
          () => VocabPack.fromJson(<String, Object?>{
            ...base,
            'schemaVersion': badVersion,
            'entries': <Object?>[_entryJson()],
          }),
          throwsA(isA<PackDecodeException>()),
          reason: 'schemaVersion: $badVersion',
        );
      }
    });

    test('copies its entries list into an unmodifiable list', () {
      final entries = <Object?>[_entryJson()];
      final pack = VocabPack.fromJson(<String, Object?>{
        'schemaVersion': 1,
        'packId': 'p',
        'title': 'T',
        'sourceLanguage': 'en',
        'targetLanguage': 'ar',
        'entries': entries,
      });
      entries.clear();
      expect(pack.entries, hasLength(1));
      expect(() => pack.entries.add(pack.entries.first), throwsUnsupportedError);
    });
  });
}
