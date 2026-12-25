import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/ui/home/home_screen.dart';

import '../helpers/test_env.dart';

const _starterKey = 'starter_pack';
const _starterTitle = 'Starter Pack';
const _importedKey = 'imported_pack';
const _importedTitle = 'Imported Pack';

VocabPack _pack({
  required String packId,
  required String title,
  required String term,
  required String translation,
}) =>
    VocabPack(
      schemaVersion: 1,
      packId: packId,
      title: title,
      sourceLanguage: 'en',
      targetLanguage: 'ar',
      entries: <VocabEntry>[
        VocabEntry(
          id: '$packId-1',
          term: term,
          translations: <String>[translation],
        ),
      ],
    );

final Finder _packPill =
    find.byKey(const ValueKey<String>('home-pack-pill'));

Finder _inPill(String text) =>
    find.descendant(of: _packPill, matching: find.text(text));

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(_packPill);
  await tester.pumpAndSettle();
  await settleDatabase(tester);
  await tester.pumpAndSettle();
}

Future<void> _settleSwitch(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await settleDatabase(tester);
  await tester.pumpAndSettle();
}

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create(packs: <VocabPack>[
      _pack(
        packId: _starterKey,
        title: _starterTitle,
        term: 'alpha',
        translation: 'ألفا',
      ),
      _pack(
        packId: _importedKey,
        title: _importedTitle,
        term: 'beta',
        translation: 'بيتا',
      ),
    ]);
  });

  tearDown(() => harness.dispose());

  testWidgets('tapping the pack name opens the pack list and marks the active pack',
      (tester) async {
    await pumpShell(tester, harness.repository);

    expect(_packPill, findsOneWidget);
    await _openSheet(tester);

    expect(find.text('اختر الحزمة'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('pack-option-$_starterKey')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('pack-option-$_importedKey')),
        findsOneWidget);
    expect(find.text('الحزمة الحالية'), findsOneWidget);
    expect(find.text(_starterTitle), findsWidgets);
    expect(find.text(_importedTitle), findsOneWidget);
  });

  testWidgets('choosing another pack switches the app to it', (tester) async {
    await pumpShell(tester, harness.repository);

    final starterActive = _inPill(_starterTitle).evaluate().isNotEmpty;
    final otherKey = starterActive ? _importedKey : _starterKey;
    final otherTitle = starterActive ? _importedTitle : _starterTitle;

    await _openSheet(tester);
    await tester.tap(find.byKey(ValueKey<String>('pack-option-$otherKey')));
    await _settleSwitch(tester);

    expect(find.text('اختر الحزمة'), findsNothing);
    expect(_inPill(otherTitle), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
  });
}
