import 'dart:convert';

import 'vocab_entry.dart';
import 'vocab_pack.dart';

/// Thrown for every malformed-document case. The UI shows `message` verbatim,
/// so messages must be written for a person, not for a log file.
class PackDecodeException implements Exception {
  const PackDecodeException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PackCodec {
  const PackCodec._();

  /// The largest number of entries one pack file may carry.
  ///
  /// The shipped starter set has a few hundred entries and the dictionary is
  /// not imported through this codec at all. A bound keeps a hand-edited or
  /// hostile file from asking the app to allocate an unbounded list of entries
  /// while it is being decoded.
  static const int maxEntriesPerPack = 10000;

  static Map<String, Object?> decodeDocument(String jsonText) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } on FormatException catch (error) {
      throw PackDecodeException('This file is not valid JSON: ${error.message}');
    }
    if (decoded is! Map) {
      throw const PackDecodeException(
          'Expected a JSON object at the top level of the file.');
    }
    final document = <String, Object?>{};
    for (final entry in decoded.entries) {
      final key = entry.key;
      if (key is! String) {
        throw const PackDecodeException(
            'Expected a JSON object with string keys at the top level of the file.');
      }
      document[key] = entry.value;
    }
    return document;
  }

  static VocabPack decodePack(String jsonText) => packFromDocument(decodeDocument(jsonText));

  static VocabPack packFromDocument(Map<String, Object?> document) {
    if (document.containsKey('kind')) {
      throw const PackDecodeException(
          'This is a backup file, not a vocabulary pack. Use "Restore backup" instead.');
    }
    final version = _requireInt(document, 'schemaVersion');
    if (version != VocabPack.currentSchemaVersion) {
      throw PackDecodeException(
          'Unsupported pack version $version. This app reads version '
          '${VocabPack.currentSchemaVersion}.');
    }
    final rawEntries = _requireList(document, 'entries');
    if (rawEntries.isEmpty) {
      throw const PackDecodeException(
          'The pack has no entries. A vocabulary pack must contain at least one word.');
    }
    if (rawEntries.length > maxEntriesPerPack) {
      throw PackDecodeException(
          'The pack has more than $maxEntriesPerPack entries, which is more '
          'than this app accepts.');
    }
    final seenIds = <String>{};
    final entries = <VocabEntry>[];
    for (var index = 0; index < rawEntries.length; index++) {
      final raw = rawEntries[index];
      if (raw is! Map) {
        throw PackDecodeException('Entry #${index + 1} is not an object.');
      }
      final json = _stringKeyedMap(raw, 'Entry #${index + 1}');
      final entry = VocabEntry.fromJson(_validateEntry(json, index));
      if (!seenIds.add(entry.id)) {
        throw PackDecodeException(
            'Duplicate entry id "${entry.id}" at position ${index + 1}.');
      }
      entries.add(entry);
    }
    final sourceLanguage = document['sourceLanguage'];
    if (sourceLanguage != null && sourceLanguage is! String) {
      throw const PackDecodeException(
          'The file has a non-string "sourceLanguage".');
    }
    final targetLanguage = document['targetLanguage'];
    if (targetLanguage != null && targetLanguage is! String) {
      throw const PackDecodeException(
          'The file has a non-string "targetLanguage".');
    }
    return VocabPack(
      schemaVersion: version,
      packId: _requireNonEmptyString(document, 'packId'),
      title: _requireNonEmptyString(document, 'title'),
      sourceLanguage: sourceLanguage is String ? sourceLanguage : 'en',
      targetLanguage: targetLanguage is String ? targetLanguage : 'ar',
      entries: entries,
    );
  }

  /// Copies a decoded map into a string-keyed map without a lazy cast.
  static Map<String, Object?> stringKeyedMap(Object? raw, String at) {
    if (raw is! Map) {
      throw PackDecodeException('$at is not an object.');
    }
    return _stringKeyedMap(raw, at);
  }

  static Map<String, Object?> _stringKeyedMap(Map<dynamic, dynamic> raw, String at) {
    final map = <String, Object?>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) {
        throw PackDecodeException('$at has a non-string key.');
      }
      map[key] = entry.value;
    }
    return map;
  }

  static String encodePack(VocabPack pack) =>
      const JsonEncoder.withIndent('  ').convert(pack.toJson());

  static Map<String, Object?> _validateEntry(Map<String, Object?> json, int index) {
    final at = 'Entry #${index + 1}';
    final id = json['id'];
    if (id is! String || id.trim().isEmpty) {
      throw PackDecodeException('$at is missing a non-empty "id".');
    }
    final term = json['term'];
    if (term is! String || term.trim().isEmpty) {
      throw PackDecodeException('$at is missing a non-empty "term".');
    }
    final translations = json['translations'];
    if (translations is! List || translations.isEmpty) {
      throw PackDecodeException('$at must have a non-empty "translations" list.');
    }
    for (final translation in translations) {
      if (translation is! String) {
        throw PackDecodeException('$at has a non-string translation.');
      }
      if (translation.trim().isEmpty) {
        throw PackDecodeException('$at has an empty translation.');
      }
    }
    final note = json['note'];
    if (note != null && note is! String) {
      throw PackDecodeException('$at has a non-string "note".');
    }
    for (final key in <String>['phonetic', 'partOfSpeech']) {
      final value = json[key];
      if (value != null && value is! String) {
        throw PackDecodeException('$at has a non-string "$key".');
      }
    }
    for (final key in <String>['synonyms', 'examples']) {
      final value = json[key];
      if (value == null) continue;
      if (value is! List) {
        throw PackDecodeException('$at has a non-list "$key".');
      }
      for (final item in value) {
        if (item is! String) {
          throw PackDecodeException('$at has a non-string item in "$key".');
        }
      }
    }
    return json;
  }

  static String _requireNonEmptyString(Map<String, Object?> document, String key) {
    final value = document[key];
    if (value is! String || value.trim().isEmpty) {
      throw PackDecodeException('The file is missing a non-empty "$key".');
    }
    return value;
  }

  static int _requireInt(Map<String, Object?> document, String key) {
    final value = document[key];
    if (value is! num) {
      throw PackDecodeException('The file is missing a numeric "$key".');
    }
    final whole = wholeNumberOrNull(value);
    if (whole == null) {
      throw PackDecodeException('The file\'s "$key" must be a whole number.');
    }
    return whole;
  }

  static List<dynamic> _requireList(Map<String, Object?> document, String key) {
    final value = document[key];
    if (value is! List) {
      throw PackDecodeException('The file is missing a "$key" list.');
    }
    return value;
  }
}

/// Returns [value] as an [int] when it is a JSON whole number.
///
/// JSON has one number type, so a value such as `1.0` decodes as a [double]
/// even when it was written as a count or a version. Integral doubles are
/// accepted; fractional, non-finite and non-numeric values are rejected rather
/// than silently truncated by `num.toInt()`.
int? wholeNumberOrNull(Object? value) {
  if (value is int) return value;
  if (value is double) {
    if (!value.isFinite || value != value.truncateToDouble()) return null;
    return value.toInt();
  }
  return null;
}
