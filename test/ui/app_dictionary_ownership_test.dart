import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/ui/dictionary/dictionary_controller.dart';

import '../helpers/test_env.dart';

/// The app owns the dictionary controller it runs, including one handed in by
/// the composition root.
///
/// **`main.dart` builds the controller and hands over the only reference.** The
/// app used to dispose only a controller it made itself, so the real one - the
/// one holding the open read-only dictionary database - was never disposed when
/// the app's state went away. The controller now belongs to the app either way,
/// and disposing it closes the dictionary handle.
void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create(packs: const <VocabPack>[
      VocabPack(
        schemaVersion: 1,
        packId: 'en_ar',
        title: 'English to Arabic',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
        entries: <VocabEntry>[
          VocabEntry(id: 'fever-1', term: 'fever', translations: <String>['حمى']),
        ],
      ),
    ]);
  });

  tearDown(() => harness.dispose());

  testWidgets('unmounting the app disposes a dictionary controller it was handed',
      (tester) async {
    final dictionary = DictionaryController.idle();
    addTearDown(dictionary.dispose);

    await pumpShell(tester, harness.repository, dictionary: dictionary);
    expect(dictionary.isClosed, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());

    expect(dictionary.isClosed, isTrue);
  });
}
