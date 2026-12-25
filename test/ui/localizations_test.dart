import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/ui/home/home_screen.dart';

import '../helpers/test_env.dart';

/// The framework's own chrome speaks Arabic, not the English fallback.
///
/// **Why this is an app-level test.** Every other widget test mounts a screen
/// under a bare `MaterialApp`, which has no `flutter_localizations` delegates
/// and so answers `MaterialLocalizations` in English. The delegates are
/// installed only by `LexiLearnApp`, which is where the bug was and where the
/// fix lives; a screen-level stand-in cannot see it. The check is that the
/// app's resolved locale is Arabic and that Material's own strings — the back
/// button's tooltip above all, because it is on nearly every pushed screen —
/// come back in Arabic.
void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create();
  });

  tearDown(() => harness.dispose());

  testWidgets('Material\'s own strings and the locale are Arabic',
      (tester) async {
    await pumpShell(tester, harness.repository);

    final context = tester.element(find.byType(HomeScreen));
    expect(Localizations.localeOf(context), const Locale('ar'));

    final material = MaterialLocalizations.of(context);
    expect(material.backButtonTooltip, 'رجوع');
    expect(material.closeButtonTooltip, 'إغلاق');
    expect(material.deleteButtonTooltip, 'حذف');

    expect(WidgetsLocalizations.of(context).textDirection, TextDirection.rtl);
    expect(tester.takeException(), isNull);
  });
}
