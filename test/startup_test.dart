import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/pack_codec.dart';
import 'package:lexilearn/startup.dart';

/// Start-up failures and the one screen they have to reach.
///
/// **No launch failure may escape to a blank window.** These tests drive
/// `runAppStartup` with a start-up that throws each kind of error and check the
/// sentence handed to the fatal screen. `onFatal` is the seam: the real
/// `_fatal` calls `runApp`, which these unit tests do not need.
void main() {
  test('an unexpected error reaches the fatal screen', () async {
    final messages = <String>[];
    await runAppStartup(
      start: () async => throw StateError('no platform channel'),
      onFatal: messages.add,
    );
    expect(messages, <String>[
      'Could not start the app: Bad state: no platform channel',
    ]);
  });

  test('a broken bundled pack keeps its own sentence', () async {
    final messages = <String>[];
    await runAppStartup(
      start: () async => throw const PackDecodeException('missing entries'),
      onFatal: messages.add,
    );
    expect(messages, <String>[
      'The bundled vocabulary file is broken: missing entries',
    ]);
  });

  test('a file system failure keeps its own sentence', () async {
    final messages = <String>[];
    await runAppStartup(
      start: () async => throw const FileSystemException(
        'Could not read',
        '/data/lexilearn.db',
      ),
      onFatal: messages.add,
    );
    expect(messages, <String>['Could not open local storage: Could not read']);
  });

  test('a thrown object that is not an Exception is still caught', () async {
    final messages = <String>[];
    await runAppStartup(
      start: () async => throw 'plain failure',
      onFatal: messages.add,
    );
    expect(messages, <String>['Could not start the app: plain failure']);
  });

  test('a start that succeeds reports nothing', () async {
    final messages = <String>[];
    await runAppStartup(start: () async {}, onFatal: messages.add);
    expect(messages, isEmpty);
  });
}
