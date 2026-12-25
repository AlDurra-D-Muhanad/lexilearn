import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/my_favourites_pack.dart';

/// The derived pack's entry ids, as a pure function.
///
/// The ids are what progress and favourites are filed under, so they are
/// pinned as literals rather than compared with the function that made them.
void main() {
  group('myFavouritesEntryId', () {
    test('keeps the existing colon-free ids unchanged', () {
      expect(
        myFavouritesEntryId('english_ar_v1', 'ghost-clusters-4da03e'),
        'myfav:english_ar_v1:ghost-clusters-4da03e',
      );
      expect(
        myFavouritesEntryId('dictionary_en_ar', 'dict:abandon'),
        'myfav:dictionary_en_ar:dict:abandon',
      );
    });

    test('escapes a colon in the pack key so two sources cannot share an id',
        () {
      final colonKey = myFavouritesEntryId('a:b', 'c');
      final colonEntry = myFavouritesEntryId('a', 'b:c');

      expect(colonKey, 'myfav:a%3Ab:c');
      expect(colonEntry, 'myfav:a:b:c');
      expect(colonKey, isNot(colonEntry),
          reason: 'the old join produced `myfav:a:b:c` for both pairs');
    });

    test('escapes percent so the escaping is one-to-one', () {
      expect(myFavouritesEntryId('a%3Ab', 'c'), 'myfav:a%253Ab:c');
      expect(
        myFavouritesEntryId('a%b', 'c'),
        isNot(myFavouritesEntryId('a:b', 'c')),
      );
    });

    test('entry ids may carry colons without making the join ambiguous', () {
      expect(myFavouritesEntryId('a:b', 'x:y'), 'myfav:a%3Ab:x:y');
      expect(myFavouritesEntryId('a', 'b:x:y'), 'myfav:a:b:x:y');
    });
  });
}
