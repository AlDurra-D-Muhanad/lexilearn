import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:lexilearn/domain/translation_direction.dart';

void main() {
  group('defaultToEnglish', () {
    test('the bundled Arabic bundle starts Arabic to English', () {
      expect(defaultToEnglish('ar'), isTrue);
    });

    test('every other bundle starts English into its own language', () {
      for (final code in <String>['es', 'fr', 'de', 'zh_hant', 'ja', 'ko', 'ru']) {
        expect(defaultToEnglish(code), isFalse, reason: code);
      }
    });
  });

  group('languageWritingSystem', () {
    test('maps the catalog languages to their scripts', () {
      const expected = <String, WritingSystem>{
        'ar': WritingSystem.arabic,
        'fa': WritingSystem.arabic,
        'ur': WritingSystem.arabic,
        'ug': WritingSystem.arabic,
        'he': WritingSystem.hebrew,
        'el': WritingSystem.greek,
        'be': WritingSystem.cyrillic,
        'bg': WritingSystem.cyrillic,
        'kk': WritingSystem.cyrillic,
        'mk': WritingSystem.cyrillic,
        'ru': WritingSystem.cyrillic,
        'sr': WritingSystem.cyrillic,
        'uk': WritingSystem.cyrillic,
        'bn': WritingSystem.bengali,
        'gu': WritingSystem.gujarati,
        'hi': WritingSystem.devanagari,
        'mr': WritingSystem.devanagari,
        'kn': WritingSystem.kannada,
        'ml': WritingSystem.malayalam,
        'pa': WritingSystem.gurmukhi,
        'ta': WritingSystem.tamil,
        'te': WritingSystem.telugu,
        'th': WritingSystem.thai,
        'ja': WritingSystem.kana,
        'ko': WritingSystem.hangul,
        'zh': WritingSystem.han,
        'zh_hant': WritingSystem.han,
        'en': WritingSystem.latin,
        'es': WritingSystem.latin,
        'fr': WritingSystem.latin,
        'de': WritingSystem.latin,
        'pt': WritingSystem.latin,
        'tr': WritingSystem.latin,
        'vi': WritingSystem.latin,
      };
      for (final entry in expected.entries) {
        expect(languageWritingSystem(entry.key), entry.value,
            reason: entry.key);
      }
    });

    test('unknown codes have no writing system', () {
      expect(languageWritingSystem(''), isNull);
      expect(languageWritingSystem('zz'), isNull);
      expect(languageWritingSystem('AR'), isNull,
          reason: 'codes are matched exactly, as the catalog spells them');
    });

    test('every shipped catalog language resolves to a real script', () {
      final json = jsonDecode(
        File('assets/translation/catalog.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final catalog = TranslationCatalog.fromJson(json);
      expect(catalog.bundles, isNotEmpty);
      for (final bundle in catalog.bundles) {
        final system = languageWritingSystem(bundle.code);
        expect(system, isNotNull, reason: bundle.code);
        expect(system, isNot(WritingSystem.other), reason: bundle.code);
      }
    });
  });

  group('writingSystemsIn', () {
    test('collects every script present as a set', () {
      expect(
        writingSystemsIn('Hello مرحبا Привет'),
        <WritingSystem>{
          WritingSystem.latin,
          WritingSystem.arabic,
          WritingSystem.cyrillic,
        },
      );
    });

    test('ignores digits, punctuation, whitespace and emoji', () {
      expect(writingSystemsIn(''), isEmpty);
      expect(writingSystemsIn('123 456 789 !?.,'), isEmpty);
      expect(writingSystemsIn('😀🎉'), isEmpty);
    });

    test('recognises accented Latin, kana, Han and Hangul', () {
      expect(writingSystemsIn('café résumé'), <WritingSystem>{WritingSystem.latin});
      expect(writingSystemsIn('こんにちは'), <WritingSystem>{WritingSystem.kana});
      expect(writingSystemsIn('日本語'), <WritingSystem>{WritingSystem.han});
      expect(writingSystemsIn('日本語の'), <WritingSystem>{
        WritingSystem.han,
        WritingSystem.kana,
      });
      expect(writingSystemsIn('안녕하세요'), <WritingSystem>{WritingSystem.hangul});
    });
  });

  group('detectToEnglish for non-Latin bundles', () {
    test('Arabic bundle: Arabic is to-English, English is from-English', () {
      expect(detectToEnglish('ar', 'مرحبا'), isTrue);
      expect(detectToEnglish('ar', 'Hello'), isFalse);
      expect(detectToEnglish('ar', 'Hello مرحبا'), isTrue,
          reason: 'any Arabic letter wins over Latin');
      expect(detectToEnglish('ar', '123'), isNull);
      expect(detectToEnglish('ar', ''), isNull);
      expect(detectToEnglish('ar', 'Привет'), isNull,
          reason: 'a third script decides nothing');
    });

    test('Arabic-script siblings behave like Arabic', () {
      expect(detectToEnglish('fa', 'سلام'), isTrue);
      expect(detectToEnglish('ur', 'سلام'), isTrue);
      expect(detectToEnglish('ug', 'سالام'), isTrue);
      expect(detectToEnglish('fa', 'Hello'), isFalse);
    });

    test('Chinese, Japanese and Korean', () {
      expect(detectToEnglish('zh', '你好'), isTrue);
      expect(detectToEnglish('zh_hant', '你好'), isTrue);
      expect(detectToEnglish('zh', 'Hello'), isFalse);
      expect(detectToEnglish('ja', 'こんにちは'), isTrue);
      expect(detectToEnglish('ja', '日本語'), isTrue,
          reason: 'Japanese written in Han alone is still Japanese');
      expect(detectToEnglish('ja', 'Hello'), isFalse);
      expect(detectToEnglish('ja', '안녕'), isNull);
      expect(detectToEnglish('ko', '안녕하세요'), isTrue);
      expect(detectToEnglish('ko', 'Hello'), isFalse);
      expect(detectToEnglish('ko', '日本'), isNull,
          reason: 'Han alone cannot be Korean or English');
    });

    test('Cyrillic, Greek, Hebrew, Indic and Thai bundles', () {
      const cases = <(String, String, String)>[
        ('ru', 'привет', 'Hello'),
        ('uk', 'привіт', 'Hello'),
        ('el', 'γειά', 'Hello'),
        ('he', 'שלום', 'Hello'),
        ('hi', 'नमस्ते', 'Hello'),
        ('mr', 'नमस्कार', 'Hello'),
        ('bn', 'বাংলা', 'Hello'),
        ('gu', 'ગુજરાતી', 'Hello'),
        ('pa', 'ਪੰਜਾਬੀ', 'Hello'),
        ('ta', 'தமிழ்', 'Hello'),
        ('te', 'తెలుగు', 'Hello'),
        ('kn', 'ಕನ್ನಡ', 'Hello'),
        ('ml', 'മലയാളം', 'Hello'),
        ('th', 'ไทย', 'Hello'),
      ];
      for (final (code, own, english) in cases) {
        expect(detectToEnglish(code, own), isTrue, reason: code);
        expect(detectToEnglish(code, english), isFalse, reason: code);
        expect(detectToEnglish(code, '12345'), isNull, reason: code);
      }
    });

    test('a third script returns null for a non-Latin bundle', () {
      expect(detectToEnglish('ru', 'مرحبا'), isNull);
      expect(detectToEnglish('ar', 'γειά'), isNull);
      expect(detectToEnglish('hi', 'שלום'), isNull);
    });
  });

  group('detectToEnglish for Latin-script bundles', () {
    test('Latin text never decides a direction', () {
      for (final code in <String>['es', 'fr', 'de', 'en', 'tr', 'vi', 'pt']) {
        expect(detectToEnglish(code, 'hola'), isNull, reason: code);
        expect(detectToEnglish(code, 'Hello'), isNull, reason: code);
        expect(detectToEnglish(code, 'مرحبا'), isNull, reason: code);
        expect(detectToEnglish(code, '123'), isNull, reason: code);
      }
    });

    test('an unknown code never decides a direction', () {
      expect(detectToEnglish('zz', 'مرحبا'), isNull);
      expect(detectToEnglish('', 'Hello'), isNull);
    });
  });
}
