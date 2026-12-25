import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/domain/backup_codec.dart';
import 'package:lexilearn/domain/dictionary_pack.dart';
import 'package:lexilearn/domain/pack_codec.dart';
import 'package:lexilearn/domain/vocab_entry.dart';
import 'package:lexilearn/domain/vocab_pack.dart';
import 'package:lexilearn/ui/packs/packs_controller.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../helpers/test_env.dart';

/// One bundled-style fixture pack the repository can import under its own key.
const VocabPack _pack = VocabPack(
  schemaVersion: 1,
  packId: 'en_ar',
  title: 'English to Arabic',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'fever-1', term: 'fever', translations: <String>['حمى']),
  ],
);

/// A second pack a test imports, so the list can grow and shrink.
const VocabPack _imported = VocabPack(
  schemaVersion: 1,
  packId: 'imported',
  title: 'Imported',
  sourceLanguage: 'en',
  targetLanguage: 'ar',
  entries: <VocabEntry>[
    VocabEntry(id: 'gale-1', term: 'gale', translations: <String>['عاصفة']),
  ],
);

/// A throwaway directory for one export test, removed afterwards.
Future<Directory> _tempDirectory() async {
  final directory =
      await Directory.systemTemp.createTemp('lexilearn_backup_test_');
  addTearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  return directory;
}

void main() {
  late TestHarness harness;

  setUp(() async {
    harness = await TestHarness.create(packs: <VocabPack>[_pack]);
  });

  tearDown(() => harness.dispose());

  group('exportBackup', () {
    test('writes one fixed file, cleans old backups, and reports success',
        () async {
      final directory = await _tempDirectory();
      final legacyJson = File(p.join(
        directory.path,
        'lexilearn-backup-2026-01-01T00-00-00.json',
      ))..writeAsStringSync('{}');
      final legacyTmp = File(p.join(
        directory.path,
        'lexilearn-backup-2025-12-31T23-59-59.json.tmp',
      ))..writeAsStringSync('stale');
      final staleTemp =
          File(p.join(directory.path, 'lexilearn-backup.json.tmp'))
            ..writeAsStringSync('stale');
      final unrelated = File(p.join(directory.path, 'notes.json'))
        ..writeAsStringSync('keep me');

      final shared = <ShareParams>[];
      final controller = PacksController(
        repository: harness.repository,
        backupDirectory: () async => directory,
        shareBackup: (params) async {
          shared.add(params);
          return const ShareResult('ok', ShareResultStatus.success);
        },
      );
      addTearDown(controller.dispose);

      final path = await controller.exportBackup();

      expect(path, p.join(directory.path, 'lexilearn-backup.json'));
      expect(controller.error, isNull);
      expect(controller.message,
          'تم إنشاء النسخة الاحتياطية lexilearn-backup.json.');
      expect(controller.isBusy, isFalse);
      expect(shared, hasLength(1));
      expect(shared.single.files!.single.path, path);
      expect(shared.single.files!.single.mimeType, 'application/json');
      expect(legacyJson.existsSync(), isFalse,
          reason: 'a timestamped backup from an older build is not left behind');
      expect(legacyTmp.existsSync(), isFalse);
      expect(staleTemp.existsSync(), isFalse);
      expect(unrelated.existsSync(), isTrue,
          reason: 'cleanup only touches backup files, never other documents');

      final written = BackupCodec.decode(
          await File(p.join(directory.path, 'lexilearn-backup.json')).readAsString());
      expect(written.packs.map((pack) => pack.packId), <String>['en_ar']);

      // A second export overwrites the same file instead of accumulating.
      final again = await controller.exportBackup();
      expect(again, path);
      final names = directory
          .listSync()
          .whereType<File>()
          .map((file) => p.basename(file.path))
          .toList()
        ..sort();
      expect(names, <String>['lexilearn-backup.json', 'notes.json']);
    });

    test('a dismissed share sheet is reported as cancelled, not success',
        () async {
      final directory = await _tempDirectory();
      final controller = PacksController(
        repository: harness.repository,
        backupDirectory: () async => directory,
        shareBackup: (_) async =>
            const ShareResult('', ShareResultStatus.dismissed),
      );
      addTearDown(controller.dispose);

      final path = await controller.exportBackup();

      expect(path, isNull);
      expect(controller.error, 'تم إلغاء مشاركة النسخة الاحتياطية.');
      expect(controller.message, isNull,
          reason: 'a cancelled share must not be announced as a backup');
      expect(controller.isBusy, isFalse);
      expect(File(p.join(directory.path, 'lexilearn-backup.json')).existsSync(),
          isFalse,
          reason: 'the file the user never received is removed');
    });

    test('an unavailable share result is a device failure and removes the file',
        () async {
      final directory = await _tempDirectory();
      final controller = PacksController(
        repository: harness.repository,
        backupDirectory: () async => directory,
        shareBackup: (_) async => ShareResult.unavailable,
      );
      addTearDown(controller.dispose);

      final path = await controller.exportBackup();

      expect(path, isNull);
      expect(controller.error, 'تعذّر إنشاء النسخة الاحتياطية على هذا الجهاز.');
      expect(controller.message, isNull);
      expect(controller.isBusy, isFalse);
      expect(File(p.join(directory.path, 'lexilearn-backup.json')).existsSync(),
          isFalse);
    });

    test('a share that throws removes the file and reports the device failure',
        () async {
      final directory = await _tempDirectory();
      final controller = PacksController(
        repository: harness.repository,
        backupDirectory: () async => directory,
        shareBackup: (_) async => throw Exception('no share target'),
      );
      addTearDown(controller.dispose);

      final path = await controller.exportBackup();

      expect(path, isNull);
      expect(controller.error, 'تعذّر إنشاء النسخة الاحتياطية على هذا الجهاز.');
      expect(controller.message, isNull);
      expect(controller.isBusy, isFalse);
      expect(File(p.join(directory.path, 'lexilearn-backup.json')).existsSync(),
          isFalse);
    });

    test('a failed write leaves the previous backup intact and cleans its temp',
        () async {
      final directory = await _tempDirectory();
      final previous = File(p.join(directory.path, 'lexilearn-backup.json'))
        ..writeAsStringSync('{"previous":true}');
      // A directory where the temp file must go makes the write fail.
      final blocker =
          Directory(p.join(directory.path, 'lexilearn-backup.json.tmp'))
            ..createSync();

      final controller = PacksController(
        repository: harness.repository,
        backupDirectory: () async => directory,
        shareBackup: (_) async =>
            const ShareResult('ok', ShareResultStatus.success),
      );
      addTearDown(controller.dispose);

      final path = await controller.exportBackup();

      expect(path, isNull);
      expect(controller.error, 'تعذّر إنشاء النسخة الاحتياطية على هذا الجهاز.');
      expect(controller.message, isNull);
      expect(controller.isBusy, isFalse);
      expect(previous.readAsStringSync(), '{"previous":true}',
          reason: 'a failed export must not truncate the earlier backup');
      expect(blocker.existsSync(), isTrue);
    });

    test('a missing platform provider maps to the device-failure sentence',
        () async {
      final controller = PacksController(
        repository: harness.repository,
        backupDirectory: () async => throw MissingPluginException(),
        shareBackup: (_) async =>
            const ShareResult('ok', ShareResultStatus.success),
      );
      addTearDown(controller.dispose);

      final path = await controller.exportBackup();

      expect(path, isNull);
      expect(controller.error, 'تعذّر إنشاء النسخة الاحتياطية على هذا الجهاز.');
      expect(controller.isBusy, isFalse);
    });
  });

  group('the picker', () {
    test('asks for a custom .json filter and reports invalid UTF-8 as a sentence',
        () async {
      FileType? seenType;
      List<String>? seenExtensions;
      final controller = PacksController(
        repository: harness.repository,
        pickJsonBytes: ({
          required FileType type,
          required List<String>? allowedExtensions,
        }) async {
          seenType = type;
          seenExtensions = allowedExtensions;
          // Not UTF-8: a continuation byte after a leading byte with no trail.
          return <int>[0xC3, 0x28];
        },
      );
      addTearDown(controller.dispose);
      await controller.load();

      await controller.importFromPicker();

      expect(seenType, FileType.custom);
      expect(seenExtensions, <String>['json']);
      expect(
        controller.error,
        'This file is not valid UTF-8 text. Choose a JSON file saved with '
        'UTF-8 encoding.',
      );
      expect(controller.message, isNull);
      expect(controller.isBusy, isFalse);
      expect(controller.packs.map((pack) => pack.packKey), <String>['en_ar'],
          reason: 'an undecodable pick never changes the pack list');
    });

    test('a cancelled pick says nothing was chosen', () async {
      final controller = PacksController(
        repository: harness.repository,
        pickJsonBytes: ({
          required FileType type,
          required List<String>? allowedExtensions,
        }) async =>
            null,
      );
      addTearDown(controller.dispose);

      await controller.importFromPicker();

      expect(controller.error, isNull);
      expect(controller.message, 'لم تختر ملفاً.');
      expect(controller.isBusy, isFalse);
    });

    test('valid UTF-8 bytes are imported like the string seam', () async {
      final controller = PacksController(
        repository: harness.repository,
        pickJsonBytes: ({
          required FileType type,
          required List<String>? allowedExtensions,
        }) async =>
            utf8.encode(PackCodec.encodePack(_imported)),
      );
      addTearDown(controller.dispose);

      await controller.importFromPicker();

      expect(controller.error, isNull);
      expect(controller.message, 'تم استيراد «Imported» — 1 كلمة.');
      expect(controller.packs.map((pack) => pack.packKey),
          containsAll(<String>['en_ar', 'imported']));
      expect(controller.hasLoaded, isTrue);
    });
  });

  group('the guards', () {
    test('load() clears a stale error once the read succeeds', () async {
      final controller = PacksController(
        repository: harness.repository,
        pickJsonFile: () async => '{ not json',
      );
      addTearDown(controller.dispose);

      await controller.importFromPicker();
      expect(controller.error, isNotNull);
      expect(controller.message, isNull);

      await controller.load();

      expect(controller.error, isNull,
          reason: 'a later successful read clears the previous failure');
      expect(controller.packs.map((pack) => pack.packKey), <String>['en_ar']);
      expect(controller.hasLoaded, isTrue);
    });

    test('a successful import reloads the list inside the guard', () async {
      var next = '{ not json';
      final controller = PacksController(
        repository: harness.repository,
        pickJsonFile: () async => next,
      );
      addTearDown(controller.dispose);

      await controller.importFromPicker();
      expect(controller.error, isNotNull);

      next = PackCodec.encodePack(_imported);
      await controller.importFromPicker();

      expect(controller.error, isNull);
      expect(controller.message, 'تم استيراد «Imported» — 1 كلمة.');
      expect(controller.packs.map((pack) => pack.packKey),
          <String>['en_ar', 'imported']);
      expect(controller.hasLoaded, isTrue);
      expect(controller.isBusy, isFalse);
    });

    test('restore refreshes the list inside the guard and reports the count',
        () async {
      await harness.repository.importPack(PackCodec.encodePack(_imported));
      final backup = await harness.repository.exportBackupJson();
      await harness.repository.deletePack('imported');

      final controller = PacksController(
        repository: harness.repository,
        pickJsonFile: () async => backup,
      );
      addTearDown(controller.dispose);

      await controller.restoreFromPicker();

      expect(controller.error, isNull);
      expect(controller.message, 'تمت الاستعادة — 2 حزمة.');
      expect(controller.packs.map((pack) => pack.packKey),
          containsAll(<String>['en_ar', 'imported']));
      expect(controller.hasLoaded, isTrue);
      expect(controller.isBusy, isFalse);
    });

    test('deletePack refreshes the list inside the guard', () async {
      await harness.repository.importPack(PackCodec.encodePack(_imported));
      final controller = PacksController(repository: harness.repository);
      addTearDown(controller.dispose);

      await controller.deletePack('imported');

      expect(controller.error, isNull);
      expect(controller.message, 'تم حذف الحزمة.');
      expect(controller.packs.map((pack) => pack.packKey), <String>['en_ar']);
      expect(controller.hasLoaded, isTrue);
    });

    test('a refused delete keeps the repository sentence as the error',
        () async {
      final controller = PacksController(repository: harness.repository);
      addTearDown(controller.dispose);

      await controller.deletePack(starterPackKey);

      expect(controller.message, isNull);
      expect(controller.error,
          'The starter set is bundled with the app and cannot be deleted.');
      expect(controller.isBusy, isFalse);
    });

    test('an expected platform or repository exception gets a sentence',
        () async {
      Future<Object?> errorFrom(Object thrown) async {
        final controller = PacksController(
          repository: harness.repository,
          pickJsonFile: () async => throw thrown,
        );
        addTearDown(controller.dispose);
        await controller.importFromPicker();
        expect(controller.message, isNull);
        expect(controller.isBusy, isFalse);
        return controller.error;
      }

      expect(await errorFrom(FileSystemException('unreadable')),
          'تعذّر قراءة الملف.');
      expect(await errorFrom(MissingPluginException()),
          'هذه الميزة غير متاحة على هذا الجهاز.');
      expect(await errorFrom(Exception('boom')), 'حدث خطأ غير متوقع.');
    });

    test('a programming Error is not swallowed into a sentence', () async {
      final controller = PacksController(
        repository: harness.repository,
        pickJsonFile: () async => throw StateError('bug'),
      );
      addTearDown(controller.dispose);

      await expectLater(controller.importFromPicker(), throwsStateError);
      expect(controller.error, isNull,
          reason: 'an Error is a bug, not a user-facing failure');
      expect(controller.isBusy, isFalse);
    });
  });
}
