import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/ui/translation/translation_bundle_controller.dart';

import '../helpers/test_env.dart';

/// The app owns the translation-bundle controller it runs, including one handed
/// in by the composition root.
///
/// **`main.dart` builds the controller and hands over the only reference.** The
/// controller holds the translator runtime and any download in flight, so the
/// app's teardown must dispose it whichever way it was created.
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

  testWidgets(
      'unmounting the app disposes a translation controller it was handed',
      (tester) async {
    final translation = TranslationBundleController.disabled(
      repository: harness.repository,
    );
    addTearDown(() {
      if (!translation.isClosed) translation.dispose();
    });

    await pumpShell(tester, harness.repository, translation: translation);
    expect(translation.isClosed, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());

    expect(translation.isClosed, isTrue);
  });
}
