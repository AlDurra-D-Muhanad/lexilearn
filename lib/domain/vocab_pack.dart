// ignore: depend_on_referenced_packages
import 'package:meta/meta.dart';

import 'pack_codec.dart';
import 'vocab_entry.dart';

/// A named, self-contained collection of entries plus enough metadata to render
/// it without any other context.
@immutable
class VocabPack {
  const VocabPack({
    required this.schemaVersion,
    required this.packId,
    required this.title,
    required this.sourceLanguage,
    required this.targetLanguage,
    required this.entries,
  });

  /// Bump only when the on-disk shape changes, and handle the old version in
  /// `PackCodec`. This is what makes future backup files loadable.
  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String packId;
  final String title;
  final String sourceLanguage;
  final String targetLanguage;
  final List<VocabEntry> entries;

  int get entryCount => entries.length;
  bool get isEmpty => entries.isEmpty;
  bool get isNotEmpty => entries.isNotEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': schemaVersion,
        'packId': packId,
        'title': title,
        'sourceLanguage': sourceLanguage,
        'targetLanguage': targetLanguage,
        'entries': <Map<String, Object?>>[
          for (final entry in entries) entry.toJson(),
        ],
      };

  /// Parses a pack from decoded JSON.
  ///
  /// Every malformed shape becomes a [PackDecodeException]: no raw casts, no
  /// lazy list views, no silent acceptance of empty packs, duplicate entry ids
  /// or an unbounded entry list. Whether [schemaVersion] is a version this
  /// build accepts is [PackCodec]'s decision; this method only requires a
  /// whole number.
  static VocabPack fromJson(Map<String, Object?> json) {
    final rawVersion = json['schemaVersion'];
    if (rawVersion is! num) {
      throw const PackDecodeException(
          'A pack is missing a numeric "schemaVersion".');
    }
    final version = wholeNumberOrNull(rawVersion);
    if (version == null) {
      throw const PackDecodeException(
          'A pack\'s "schemaVersion" must be a whole number.');
    }
    final packId = _requiredString(json, 'packId');
    final title = _requiredString(json, 'title');
    final sourceLanguage = _optionalLanguage(json, 'sourceLanguage', 'en');
    final targetLanguage = _optionalLanguage(json, 'targetLanguage', 'ar');
    final rawEntries = json['entries'];
    if (rawEntries is! List) {
      throw const PackDecodeException('A pack is missing an "entries" list.');
    }
    if (rawEntries.isEmpty) {
      throw const PackDecodeException(
          'A pack must contain at least one entry.');
    }
    if (rawEntries.length > PackCodec.maxEntriesPerPack) {
      throw PackDecodeException(
          'A pack has more than ${PackCodec.maxEntriesPerPack} entries, which '
          'is more than this app accepts.');
    }
    final entries = <VocabEntry>[];
    final seenIds = <String>{};
    for (var index = 0; index < rawEntries.length; index++) {
      final entryJson = PackCodec.stringKeyedMap(
          rawEntries[index], 'Entry #${index + 1} in the pack');
      final entry = VocabEntry.fromJson(entryJson);
      if (!seenIds.add(entry.id)) {
        throw PackDecodeException(
            'Duplicate entry id "${entry.id}" at position ${index + 1}.');
      }
      entries.add(entry);
    }
    return VocabPack(
      schemaVersion: version,
      packId: packId,
      title: title,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
      entries: List<VocabEntry>.unmodifiable(entries),
    );
  }

  static String _requiredString(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! String || value.trim().isEmpty) {
      throw PackDecodeException('A pack is missing a non-empty "$key".');
    }
    return value;
  }

  static String _optionalLanguage(
    Map<String, Object?> json,
    String key,
    String fallback,
  ) {
    final value = json[key];
    if (value == null) return fallback;
    if (value is! String) {
      throw PackDecodeException('A pack has a non-string "$key".');
    }
    return value;
  }
}
