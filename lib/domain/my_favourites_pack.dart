/// The user's own pack: every word they have starred, in any installed pack.
///
/// **DERIVED, never stored.** There is no row for it in `packs`, no rows for it
/// in `entries`, and no rows for it in `favorites`: its contents are computed
/// from the favourites table every time the pack list is read, so it cannot
/// drift from the favourites, and it cannot be deleted or imported.
///
/// The specification is `docs/my-favourites-pack.md`; the user's own words are
/// «حزمة مفضلتي يجب ان تكون مستقلة تزداد كلماتها و تنقص كلما اضاف
/// المستخدم كلمة الى المفضلة او ازال كلمة اي اي بكل بساطة هي حزمة جديدة
/// يتم ملؤها و تفريغها من قبل المستخدم عبر اضافة كلمة او ازالة كلمة من اي
/// من الحزمتين المدمجتين حاليا».
///
/// **Every live pack's words live in the app database** (`packs`, `entries`):
/// the starter set, the user's custom dictionary and imported packs. The
/// retired full dictionary used to live in a separate read-only file with its
/// own engine, so its old rows are a different case and are skipped now.
///
/// `favorites` is keyed on `(pack_key, entry_id)`, so a favourite is resolved
/// against whichever stored pack owns it — `lib/data/vocab_repository.dart` →
/// `myFavourites`.
library;

/// The pack key of the derived pack.
///
/// **Reserved, and reserved by rule.** No stored pack may claim it: the import
/// path refuses a pack whose id is this one, and a backup that carries such a
/// pack is refused before the restore opens its transaction. The key is not a
/// secret — it is in the database — it is a *namespace*, and a namespace that a
/// stored pack could claim would not be one.
///
/// It is deliberately **not** the starter set's key, and it is deliberately
/// **not** the retired dictionary's legacy key (`dictionary_en_ar`): that key
/// belonged to the full dictionary, which is gone, and is kept reserved only
/// so its leftovers are ignored and files claiming it are refused.
const String myFavouritesPackKey = 'my_favourites';

/// The title of the derived pack, as the pack list shows it.
///
/// **The user's own word, verbatim: «مفضلتي».**
///
/// The stored packs are named for what they are, and this one is named for
/// what it is to the person reading it: *my favourites*. It is the only pack
/// in the app whose contents are the user's own curation rather than a
/// dataset, and the name says so.
const String myFavouritesPackTitle = 'مفضلتي';

/// The prefix every entry id of the derived pack carries.
///
/// **The namespaced composite, and why it is a namespace rather than a hash.**
/// A pack's entries are keyed by id everywhere — progress rows, the quiz, the
/// flashcard deck — and the id has to be:
///
/// * **unique**, because two packs may hold the same English word and the
///   two are different entries in two different sources;
/// * **stable**, because the same favourite must produce the same id on every
///   derivation, so the progress recorded against it survives a rebuild;
/// * **honest**, because reading the id tells you which pack the word came
///   from — which is what the user asked for: a favourite in *any* pack
///   shows up here.
///
/// It must **not** be a re-hash of the word. A hash would be stable too, but it
/// would hide the source, and it could collide with a real pack's ids in
/// `favorites` and `progress`, where the key is `(pack_key, entry_id)` and
/// `pack_key` would be this pack's own key.
const String myFavouritesEntryPrefix = 'myfav:';

/// The id a favourite carries inside the derived pack.
///
/// **The source pack's key, then the source entry's own id.** A starter-pack
/// favourite is `myfav:english_ar_v1:ghost-clusters-4da03e`; a custom
/// dictionary favourite is `myfav:my_dictionary:<entry id>`, with the source's
/// own id kept whole so the origin is readable in both. Favourites left under
/// the retired dictionary's legacy key `dictionary_en_ar` are skipped, never
/// derived.
///
/// **The join is unambiguous when a pack key itself contains a colon.** The
/// source entry id is allowed to contain colons (a hand-written pack's ids may,
/// and the retired dictionary's `dict:` ids did), so splitting on the first
/// colon works only while the pack key has none. A pack key that contains `:`
/// or `%` is percent-encoded (`%` -> `%25`, `:` -> `%3A`); the encoded pack key
/// never contains a colon, so the first colon still ends it and the entry id
/// follows verbatim. Keys that contain neither character — including
/// `english_ar_v1` and `my_dictionary` — keep the exact string they always
/// had, so existing favourites and the pinned literals above do not move.
///
/// The repository still never parses this id back — it **recomputes** it from
/// the favourites table, which is the only place the answer can be got right.
/// See `VocabRepository.myFavourites`.
String myFavouritesEntryId(String sourcePackKey, String sourceEntryId) =>
    '$myFavouritesEntryPrefix${_encodeSourcePackKey(sourcePackKey)}:$sourceEntryId';

/// Escapes the two characters that would make the derived id ambiguous.
///
/// `%` is escaped first so decoding is one-to-one; with both `%` and `:`
/// escaped, the result contains no colon, which is what keeps the separator
/// visible even when the source pack key is something like `a:b`.
String _encodeSourcePackKey(String packKey) {
  if (!packKey.contains(':') && !packKey.contains('%')) return packKey;
  return packKey.replaceAll('%', '%25').replaceAll(':', '%3A');
}

/// The chip the pack list shows on the derived pack's row.
///
/// **Not «مدمجة», and the reason is the user's own words.** The starter set is
/// the integrated pack; the derived pack is «حزمة جديدة يتم ملؤها و تفريغها
/// من قبل المستخدم». Calling it "bundled" would say it is another dataset
/// shipped with the app, which is the opposite of what it is: the words in it
/// are the user's own curation.
const String myFavouritesPackChip = 'من المفضلة';
