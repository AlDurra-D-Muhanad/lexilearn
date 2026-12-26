/// The pack key of the retired bundled dictionary.
///
/// **Kept only for the migration path.** Up to version 2.1.0 the app shipped a
/// 26 MB read-only English→Arabic dictionary as a pack row under this key.
/// The dictionary has been replaced by on-device Bergamot translation
/// (`assets/translation/` and `lib/data/translation/`), and the row is purged
/// on startup by `VocabRepository.purgeLegacyDictionary`.
///
/// The constant survives so three places can recognise the legacy data rather
/// than trip over it:
///
/// * the startup purge, which removes the old row and its saved words;
/// * the backup codec, which drops legacy rows from an old backup instead of
///   refusing a file the user saved with the previous release; and
/// * the reserved-key check, which keeps a pack file from claiming it.
///
/// Nothing in the UI reads it, and the dictionary engine it used to address is
/// gone.
const String legacyDictionaryPackKey = 'dictionary_en_ar';
