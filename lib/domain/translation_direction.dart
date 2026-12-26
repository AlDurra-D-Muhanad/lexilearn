/// Script-based direction hints for the Home translator.
///
/// The user picks a bundle (`AR<==>EN`, `ES<==>EN`, ...) and types text. For
/// every bundle whose own language is written in a script other than Latin
/// (Arabic, Cyrillic, Han, ...) the script of the typed text says which of the
/// two directions can possibly apply. Latin-script bundles have no such hint:
/// English and the bundle's own language share the Latin alphabet, so the
/// direction stays whatever the user chose with the swap button.
library;

/// Broad Unicode writing systems the detector distinguishes.
enum WritingSystem {
  arabic,
  latin,
  cyrillic,
  greek,
  hebrew,
  devanagari,
  bengali,
  gujarati,
  gurmukhi,
  tamil,
  telugu,
  kannada,
  malayalam,
  thai,
  han,
  kana,
  hangul,
  other,
}

/// Every writing system that has at least one letter in [text].
Set<WritingSystem> writingSystemsIn(String text) {
  final systems = <WritingSystem>{};
  for (final rune in text.runes) {
    final system = _systemOfRune(rune);
    if (system != null) systems.add(system);
  }
  return systems;
}

/// The writing system [code]'s language is normally written in, or `null`
/// when the catalog code is unknown.
WritingSystem? languageWritingSystem(String code) {
  switch (code) {
    case 'ar':
    case 'fa':
    case 'ur':
    case 'ug':
      return WritingSystem.arabic;
    case 'he':
      return WritingSystem.hebrew;
    case 'el':
      return WritingSystem.greek;
    case 'be':
    case 'bg':
    case 'kk':
    case 'mk':
    case 'ru':
    case 'sr':
    case 'uk':
      return WritingSystem.cyrillic;
    case 'bn':
      return WritingSystem.bengali;
    case 'gu':
      return WritingSystem.gujarati;
    case 'hi':
    case 'mr':
      return WritingSystem.devanagari;
    case 'kn':
      return WritingSystem.kannada;
    case 'ml':
      return WritingSystem.malayalam;
    case 'pa':
      return WritingSystem.gurmukhi;
    case 'ta':
      return WritingSystem.tamil;
    case 'te':
      return WritingSystem.telugu;
    case 'th':
      return WritingSystem.thai;
    case 'ja':
      return WritingSystem.kana;
    case 'ko':
      return WritingSystem.hangul;
    case 'zh':
    case 'zh_hant':
      return WritingSystem.han;
    case 'af':
    case 'ca':
    case 'cs':
    case 'da':
    case 'de':
    case 'en':
    case 'es':
    case 'et':
    case 'eu':
    case 'fi':
    case 'fr':
    case 'gl':
    case 'hu':
    case 'id':
    case 'is':
    case 'it':
    case 'lt':
    case 'lv':
    case 'ms':
    case 'nb':
    case 'nl':
    case 'no':
    case 'pl':
    case 'pt':
    case 'ro':
    case 'sk':
    case 'sl':
    case 'sq':
    case 'sv':
    case 'tl':
    case 'tr':
    case 'vi':
      return WritingSystem.latin;
    default:
      return null;
  }
}

/// The direction a newly opened Home translator starts in.
///
/// Arabic-first: the app's main audience types Arabic first, so the bundled
/// Arabic bundle starts at «العربية ← الإنجليزية». Every other bundle has no
/// Arabic side and starts from English into the chosen language.
bool defaultToEnglish(String bundleCode) => bundleCode == 'ar';

/// Which direction [text] can be translated in for [bundleCode].
///
/// Returns `true` for bundle-language-to-English, `false` for
/// English-to-bundle-language, and `null` when the script does not decide
/// (empty text, digits only, a Latin-script bundle with Latin text, or text
/// in a third script).
bool? detectToEnglish(String bundleCode, String text) {
  final systems = writingSystemsIn(text);
  if (systems.isEmpty) return null;
  final own = languageWritingSystem(bundleCode);
  if (own == null) return null;
  if (own == WritingSystem.latin) {
    // Latin script alone cannot tell English from Spanish/French/etc.
    return null;
  }
  if (systems.contains(own)) return true;
  // Japanese mixes kana with Han; both mean Japanese text.
  if (own == WritingSystem.kana && systems.contains(WritingSystem.han)) {
    return true;
  }
  if (systems.contains(WritingSystem.latin)) return false;
  return null;
}

WritingSystem? _systemOfRune(int rune) {
  // Arabic, Arabic Supplement, Arabic Extended-A/B, Arabic Presentation Forms.
  if ((rune >= 0x0600 && rune <= 0x06FF) ||
      (rune >= 0x0750 && rune <= 0x077F) ||
      (rune >= 0x0870 && rune <= 0x089F) ||
      (rune >= 0x08A0 && rune <= 0x08FF) ||
      (rune >= 0xFB50 && rune <= 0xFDFF) ||
      (rune >= 0xFE70 && rune <= 0xFEFF)) {
    return WritingSystem.arabic;
  }
  if (_isLatinLetter(rune)) return WritingSystem.latin;
  // Cyrillic and Supplement.
  if ((rune >= 0x0400 && rune <= 0x052F) ||
      (rune >= 0x2DE0 && rune <= 0x2DFF) ||
      (rune >= 0xA640 && rune <= 0xA69F)) {
    return WritingSystem.cyrillic;
  }
  if ((rune >= 0x0370 && rune <= 0x03FF) ||
      (rune >= 0x1F00 && rune <= 0x1FFF)) {
    return WritingSystem.greek;
  }
  if (rune >= 0x0590 && rune <= 0x05FF) return WritingSystem.hebrew;
  if ((rune >= 0x0900 && rune <= 0x097F) ||
      (rune >= 0xA8E0 && rune <= 0xA8FF)) {
    return WritingSystem.devanagari;
  }
  if (rune >= 0x0980 && rune <= 0x09FF) return WritingSystem.bengali;
  if (rune >= 0x0A80 && rune <= 0x0AFF) return WritingSystem.gujarati;
  if (rune >= 0x0A00 && rune <= 0x0A7F) return WritingSystem.gurmukhi;
  if (rune >= 0x0B80 && rune <= 0x0BFF) return WritingSystem.tamil;
  if (rune >= 0x0C00 && rune <= 0x0C7F) return WritingSystem.telugu;
  if (rune >= 0x0C80 && rune <= 0x0CFF) return WritingSystem.kannada;
  if (rune >= 0x0D00 && rune <= 0x0D7F) return WritingSystem.malayalam;
  if (rune >= 0x0E00 && rune <= 0x0E7F) return WritingSystem.thai;
  // Han (CJK Unified Ideographs, Extension A, Compatibility Ideographs).
  if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
      (rune >= 0x3400 && rune <= 0x4DBF) ||
      (rune >= 0xF900 && rune <= 0xFAFF)) {
    return WritingSystem.han;
  }
  // Hiragana and Katakana.
  if ((rune >= 0x3040 && rune <= 0x309F) ||
      (rune >= 0x30A0 && rune <= 0x30FF) ||
      (rune >= 0x31F0 && rune <= 0x31FF)) {
    return WritingSystem.kana;
  }
  // Hangul syllables and Jamo.
  if ((rune >= 0xAC00 && rune <= 0xD7AF) ||
      (rune >= 0x1100 && rune <= 0x11FF) ||
      (rune >= 0x3130 && rune <= 0x318F)) {
    return WritingSystem.hangul;
  }
  if (_isOtherLetter(rune)) return WritingSystem.other;
  return null;
}

bool _isLatinLetter(int rune) {
  if ((rune >= 0x0041 && rune <= 0x005A) ||
      (rune >= 0x0061 && rune <= 0x007A)) {
    return true;
  }
  // Latin-1 Supplement letters (excluding × and ÷).
  if (rune >= 0x00C0 && rune <= 0x00FF && rune != 0x00D7 && rune != 0x00F7) {
    return true;
  }
  // Latin Extended-A/B, Extended Additional, Extended-C/D/E.
  return (rune >= 0x0100 && rune <= 0x024F) ||
      (rune >= 0x1E00 && rune <= 0x1EFF) ||
      (rune >= 0x2C60 && rune <= 0x2C7F) ||
      (rune >= 0xA720 && rune <= 0xA7FF) ||
      (rune >= 0xAB30 && rune <= 0xAB6F);
}

/// Whether [rune] is a letter outside the scripts above (Georgian, Armenian,
/// Ethiopic, ...). Combining marks and punctuation are deliberately excluded.
bool _isOtherLetter(int rune) {
  final isLetter = (rune >= 0x0530 && rune <= 0x058F) ||
      (rune >= 0x10A0 && rune <= 0x10FF) ||
      (rune >= 0x1200 && rune <= 0x137F) ||
      (rune >= 0x13A0 && rune <= 0x13FF) ||
      (rune >= 0x1680 && rune <= 0x169F) ||
      (rune >= 0x1780 && rune <= 0x17FF) ||
      (rune >= 0x1820 && rune <= 0x18AF) ||
      (rune >= 0x1E00 && rune <= 0x1EFF) ||
      (rune >= 0x2D30 && rune <= 0x2D7F) ||
      (rune >= 0xA000 && rune <= 0xA4CF);
  return isLetter;
}
