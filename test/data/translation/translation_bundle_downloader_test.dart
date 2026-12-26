import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/data/translation/translation_bundle_downloader.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/domain/translation_bundle.dart';
import 'package:path/path.dart' as p;

late Directory _root;
late TranslationBundleStore _store;

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('lexilearn_translation_dl_');
    addTearDown(() async {
      if (await _root.exists()) await _root.delete(recursive: true);
    });
    _store = TranslationBundleStore(_root);
  });

  group('BundleDownloader', () {
    test('downloads, verifies and installs both directions of a bundle', () async {
      final fixture = _makeFixture();
      final fetcher = _FakeFetcher(fixture.gz, chunkSize: 8);
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        retryDelay: Duration.zero,
      );
      final events = <BundleDownloadProgress>[];
      final record = await downloader.downloadBundle(
        fixture.bundle,
        fixture.catalog,
        onProgress: events.add,
      );

      // File tree: every file of both directions, decompressed correctly, no
      // temp files left behind.
      for (final entry in fixture.entries) {
        final disk = _store.modelFile('es', entry.direction, entry.fileName);
        expect(disk.existsSync(), isTrue, reason: '${entry.direction}/${entry.fileName}');
        expect(disk.readAsBytesSync(), fixture.raw[entry.url]);
        expect(File('${disk.path}.part').existsSync(), isFalse);
        expect(File('${disk.path}.tmp').existsSync(), isFalse);
      }

      // Record and manifest.
      expect(record.code, 'es');
      expect(record.catalogVersion, 'v1');
      expect(record.bundled, isFalse);
      expect(record.directionFileSizes.keys.toSet(), <String>{'es-en', 'en-es'});
      expect(
        record.directionFileSizes['es-en']!.keys.toList(),
        <String>[
          'model.esen.intgemm.alphas.bin',
          'lex.50.50.esen.s2t.bin',
          'vocab.esen.spm',
        ],
      );
      expect(
        record.directionFileSizes['en-es']!.keys.toList(),
        <String>[
          'model.enes.intgemm.alphas.bin',
          'lex.50.50.enes.s2t.bin',
          'srcvocab.enes.spm',
          'trgvocab.enes.spm',
        ],
      );
      for (final entry in fixture.entries) {
        expect(
          record.directionFileSizes[entry.direction]![entry.fileName],
          entry.rawLength,
          reason: entry.fileName,
        );
      }
      expect(_store.manifestFile('es').existsSync(), isTrue);
      final read = await _store.readRecord('es');
      expect(read, isNotNull);
      expect(read!.directionFileSizes, equals(record.directionFileSizes));
      expect(await _store.installedCodes(fixture.catalog), <String>{'es'});
      expect(fetcher.closed, isFalse, reason: 'downloader must not close the fetcher');

      // Requests: exact URLs in flattened order, no Range on first attempts.
      expect(
        fetcher.requests.map((r) => r.url).toList(),
        fixture.entries.map((e) => e.url).toList(),
      );
      expect(fetcher.requests.every((r) => r.rangeStart == null), isTrue);
      for (final entry in fixture.entries) {
        expect(entry.url, startsWith('https://example.test/root/models/'));
        expect(entry.url, endsWith('/${entry.fileName}.gz'));
      }

      // Progress: one event per 8-byte compressed chunk, monotonic, 1.0 at end.
      final expectedEvents = fixture.entries.fold<int>(
        0,
        (sum, e) => sum + (e.gzLength + 7) ~/ 8,
      );
      expect(events.length, expectedEvents);
      var lastFraction = 0.0;
      for (final event in events) {
        expect(event.code, 'es');
        expect(event.fileCount, 7);
        expect(event.fraction, inInclusiveRange(0.0, 1.0));
        expect(event.fraction, greaterThanOrEqualTo(lastFraction));
        lastFraction = event.fraction;
        final entry = fixture.entries[event.fileIndex];
        expect(event.fileName, entry.fileName);
        expect(event.bytesTotal, entry.gzLength);
        expect(event.bytesReceived, inInclusiveRange(1, entry.gzLength));
      }
      expect(events.last.fraction, 1.0);
      expect(events.last.fileIndex, 6);
      expect(events.last.fileName, 'trgvocab.enes.spm');
      expect(events.last.bytesReceived, fixture.entries.last.gzLength);
      final first = events.first;
      expect(
        first.fraction,
        closeTo(first.bytesReceived / first.bytesTotal! / 7, 1e-12),
      );
    });

    test('resumes a partial .part with Range after a mid-stream failure', () async {
      final fixture = _makeFixture();
      final first = fixture.entries.first;
      final full = fixture.gz[first.url]!;
      final half = full.length ~/ 2;
      final fetcher = _FakeFetcher(fixture.gz, chunkSize: 6);
      fetcher.scripts.add((url, rangeStart) {
        expect(url, first.url);
        expect(rangeStart, isNull);
        return BundleFetchResponse(
          statusCode: 200,
          contentLength: full.length,
          stream: _failAfterChunks(
            full.sublist(0, half),
            Exception('reset by peer'),
            chunkSize: 6,
          ),
        );
      });
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        retryDelay: Duration.zero,
      );
      final events = <BundleDownloadProgress>[];
      final record = await downloader.downloadBundle(
        fixture.bundle,
        fixture.catalog,
        onProgress: events.add,
      );

      expect(fetcher.requests.length, 8, reason: '7 files + 1 retry');
      expect(fetcher.requests[0].rangeStart, isNull);
      expect(fetcher.requests[1].url, first.url);
      expect(fetcher.requests[1].rangeStart, half);
      expect(fetcher.requests.skip(2).every((r) => r.rangeStart == null), isTrue);

      final forFirst = events.where((e) => e.fileIndex == 0).toList();
      expect(forFirst.any((e) => e.bytesReceived == half && e.bytesTotal == full.length), isTrue);
      expect(forFirst.any((e) => e.bytesReceived == half + 6), isTrue);
      var last = 0.0;
      for (final event in events) {
        expect(event.fraction, greaterThanOrEqualTo(last));
        last = event.fraction;
      }
      expect(events.last.fraction, 1.0);

      final disk = _store.modelFile('es', 'es-en', first.fileName);
      expect(disk.readAsBytesSync(), fixture.raw[first.url]);
      expect(File('${disk.path}.part').existsSync(), isFalse);
      expect(record.directionFileSizes[first.direction]![first.fileName], first.rawLength);
      expect(await _store.installedCodes(fixture.catalog), <String>{'es'});
    });

    test('unknown content length still finishes at fraction 1.0 with trailing-slash baseUrl', () async {
      final fixture = _makeFixture(baseUrl: 'https://example.test/root/');
      final fetcher = _FakeFetcher(fixture.gz, chunkSize: 9);
      final first = fixture.entries.first;
      final firstGz = fixture.gz[first.url]!;
      fetcher.scripts.add((url, rangeStart) {
        return BundleFetchResponse(
          statusCode: 200,
          contentLength: null,
          stream: _chunkedBytes(firstGz, chunkSize: 5),
        );
      });
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        retryDelay: Duration.zero,
      );
      final events = <BundleDownloadProgress>[];
      final record = await downloader.downloadBundle(
        fixture.bundle,
        fixture.catalog,
        onProgress: events.add,
      );

      // Trailing slash on baseUrl does not produce a double slash.
      expect(
        fetcher.requests.map((r) => r.url).toList(),
        fixture.entries.map((e) => e.url).toList(),
      );
      expect(fetcher.requests.every((r) => !r.url.contains('root//')), isTrue);
      expect(fetcher.requests.first.url, startsWith('https://example.test/root/models/es-en/'));

      final forFirst = events.where((e) => e.fileIndex == 0).toList();
      final unknownTotal = forFirst.where((e) => e.bytesTotal == null).toList();
      expect(
        unknownTotal.map((e) => e.bytesReceived).toList(),
        <int>[
          for (var n = 5; n < firstGz.length; n += 5) n,
          firstGz.length,
        ],
      );
      expect(unknownTotal.every((e) => e.fraction == 0.0), isTrue);

      // The synthetic completion event reports the end of the first file.
      final completion = forFirst.last;
      expect(completion.bytesTotal, firstGz.length);
      expect(completion.bytesReceived, firstGz.length);
      expect(completion.fraction, closeTo(1 / 7, 1e-12));

      // Later files have known totals; the overall run still ends at 1.0.
      expect(events.where((e) => e.fileIndex == 1 && e.bytesTotal == null), isEmpty);
      expect(events.last.fraction, 1.0);
      expect(events.last.bytesReceived, fixture.entries.last.gzLength);
      expect(record.directionFileSizes[first.direction]![first.fileName], first.rawLength);
    });

    test('corrupt gzip retries from scratch, removes .part and writes no manifest', () async {
      final fixture = _makeFixture();
      final first = fixture.entries.first;
      final validGz = fixture.gz[first.url]!;
      final corruptPayloads = <String, List<int>>{
        'garbage bytes': List<int>.generate(64, (i) => i),
        'truncated gzip': validGz.sublist(0, validGz.length ~/ 2),
      };
      var requestBase = 0;
      for (final payload in corruptPayloads.entries) {
        final fetcher = _FakeFetcher(<String, List<int>>{
          ...fixture.gz,
          first.url: payload.value,
        }, chunkSize: 16);
        final downloader = BundleDownloader(
          store: _store,
          fetcher: fetcher,
          maxAttempts: 2,
          retryDelay: Duration.zero,
        );
        final events = <BundleDownloadProgress>[];
        await expectLater(
          downloader.downloadBundle(
            fixture.bundle,
            fixture.catalog,
            onProgress: events.add,
          ),
          throwsA(
            isA<BundleDownloadException>().having(
              (e) => e.message,
              'message',
              allOf(contains('Failed to download'), contains(first.fileName)),
            ),
          ),
          reason: payload.key,
        );

        final newRequests = fetcher.requests.sublist(0);
        expect(newRequests.length, 2, reason: payload.key);
        expect(
          newRequests.every((r) => r.url == first.url && r.rangeStart == null),
          isTrue,
          reason: '${payload.key}: corrupt data must restart from byte 0',
        );
        requestBase += newRequests.length;

        final disk = _store.modelFile('es', 'es-en', first.fileName);
        expect(disk.existsSync(), isFalse, reason: payload.key);
        expect(File('${disk.path}.part').existsSync(), isFalse, reason: payload.key);
        expect(File('${disk.path}.tmp').existsSync(), isFalse, reason: payload.key);
        expect(_store.manifestFile('es').existsSync(), isFalse, reason: payload.key);
        expect(await _store.installedCodes(fixture.catalog), isEmpty, reason: payload.key);
      }
      expect(requestBase, 4);
      expect(_root.listSync().whereType<File>(), isEmpty);
    });

    test('size or hash mismatch fails verification, cleans temp files and retries from scratch', () async {
      for (final mode in <String>['hash', 'size']) {
        final root = Directory(p.join(_root.path, 'verify_$mode'))..createSync(recursive: true);
        final store = TranslationBundleStore(root);
        final fixture = _makeFixture();
        final first = fixture.entries.first;
        final bundle = _tamperedBundle(
          fixture,
          replacementHash: mode == 'hash'
              ? List<String>.filled(64, '0').join()
              : null,
          replacementSize: mode == 'size'
              ? fixture.raw[first.url]!.length + 1
              : null,
        );
        final catalog = _catalogWith(bundle);
        final fetcher = _FakeFetcher(fixture.gz, chunkSize: 16);
        final downloader = BundleDownloader(
          store: store,
          fetcher: fetcher,
          maxAttempts: 2,
          retryDelay: Duration.zero,
        );
        await expectLater(
          downloader.downloadBundle(bundle, catalog, onProgress: (_) {}),
          throwsA(
            isA<BundleDownloadException>().having(
              (e) => e.message,
              'message',
              allOf(contains('Failed to download'), contains('Verification failed')),
            ),
          ),
          reason: mode,
        );
        expect(fetcher.requests.length, 2, reason: mode);
        expect(
          fetcher.requests.every((r) => r.url == first.url && r.rangeStart == null),
          isTrue,
          reason: mode,
        );
        final disk = store.modelFile('es', 'es-en', first.fileName);
        expect(disk.existsSync(), isFalse, reason: mode);
        expect(File('${disk.path}.part').existsSync(), isFalse, reason: mode);
        expect(File('${disk.path}.tmp').existsSync(), isFalse, reason: mode);
        expect(store.manifestFile('es').existsSync(), isFalse, reason: mode);
        expect(await store.installedCodes(catalog), isEmpty, reason: mode);
      }
    });

    test('cancellation throws, keeps .part for resume and writes no manifest', () async {
      final fixture = _makeFixture();
      final first = fixture.entries.first;
      final fetcher = _FakeFetcher(fixture.gz, chunkSize: 8);
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        retryDelay: Duration.zero,
      );
      final events = <BundleDownloadProgress>[];
      await expectLater(
        downloader.downloadBundle(
          fixture.bundle,
          fixture.catalog,
          onProgress: events.add,
          isCancelled: () => events.length >= 3,
        ),
        throwsA(isA<BundleDownloadCancelledException>()),
      );

      expect(events.length, 3);
      expect(fetcher.requests.length, 1, reason: 'only the first file was attempted');
      final disk = _store.modelFile('es', 'es-en', first.fileName);
      final part = File('${disk.path}.part');
      expect(disk.existsSync(), isFalse);
      expect(part.existsSync(), isTrue);
      expect(part.lengthSync(), 24, reason: '3 chunks of 8 bytes were flushed');
      expect(part.lengthSync(), events.last.bytesReceived);
      expect(File('${disk.path}.tmp').existsSync(), isFalse);
      expect(_store.manifestFile('es').existsSync(), isFalse);
      expect(await _store.installedCodes(fixture.catalog), isEmpty);

      // A later run resumes from the partial file and completes.
      final resumed = <BundleDownloadProgress>[];
      final record = await downloader.downloadBundle(
        fixture.bundle,
        fixture.catalog,
        onProgress: resumed.add,
      );
      expect(fetcher.requests.length, 8);
      expect(fetcher.requests[1].url, first.url);
      expect(fetcher.requests[1].rangeStart, 24);
      expect(resumed.first.bytesReceived, 32);
      expect(resumed.first.bytesTotal, first.gzLength);
      var last = 0.0;
      for (final event in resumed) {
        expect(event.fraction, greaterThanOrEqualTo(last));
        last = event.fraction;
      }
      expect(resumed.last.fraction, 1.0);
      expect(part.existsSync(), isFalse);
      expect(disk.readAsBytesSync(), fixture.raw[first.url]);
      expect(record.directionFileSizes[first.direction]![first.fileName], first.rawLength);
      expect(await _store.installedCodes(fixture.catalog), <String>{'es'});
    });

    test('a 200 response after partial data restarts from zero and cleans stale .tmp', () async {
      final fixture = _makeFixture();
      final first = fixture.entries.first;
      final full = fixture.gz[first.url]!;
      final disk = _store.modelFile('es', 'es-en', first.fileName);
      disk.parent.createSync(recursive: true);
      final part = File('${disk.path}.part')..writeAsBytesSync(List<int>.filled(5, 99));
      final tmp = File('${disk.path}.tmp')..writeAsBytesSync(List<int>.filled(3, 77));

      final fetcher = _FakeFetcher(fixture.gz, chunkSize: 12);
      fetcher.scripts.add((url, rangeStart) {
        expect(rangeStart, 5, reason: 'existing .part size is offered as Range');
        return BundleFetchResponse(
          statusCode: 200,
          contentLength: full.length,
          stream: _chunkedBytes(full, chunkSize: 12),
        );
      });
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        retryDelay: Duration.zero,
      );
      final events = <BundleDownloadProgress>[];
      final record = await downloader.downloadBundle(
        fixture.bundle,
        fixture.catalog,
        onProgress: events.add,
      );

      expect(fetcher.requests.first.rangeStart, 5);
      expect(events.first.bytesReceived, 12, reason: '200 truncates the old .part');
      expect(events.first.bytesTotal, full.length);
      expect(disk.readAsBytesSync(), fixture.raw[first.url]);
      expect(part.existsSync(), isFalse);
      expect(tmp.existsSync(), isFalse);
      expect(record.directionFileSizes['es-en']![first.fileName], first.rawLength);
      expect(await _store.installedCodes(fixture.catalog), <String>{'es'});
    });

    test('transport errors exhaust attempts with BundleDownloadException and no manifest', () async {
      final fixture = _makeFixture();
      final fetcher = _ThrowingFetcher(const SocketException('network unreachable'));
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        maxAttempts: 3,
        retryDelay: Duration.zero,
      );
      final events = <BundleDownloadProgress>[];
      await expectLater(
        downloader.downloadBundle(
          fixture.bundle,
          fixture.catalog,
          onProgress: events.add,
        ),
        throwsA(
          isA<BundleDownloadException>()
              .having(
                (e) => e.message,
                'message',
                contains('Failed to download model.esen.intgemm.alphas.bin'),
              )
              .having((e) => e.message, 'message', contains('network unreachable')),
        ),
      );
      expect(fetcher.urls.length, 3);
      expect(fetcher.urls.toSet(), <String>{fixture.entries.first.url});
      expect(events, isEmpty);
      final disk = _store.modelFile('es', 'es-en', 'model.esen.intgemm.alphas.bin');
      expect(disk.existsSync(), isFalse);
      expect(File('${disk.path}.part').existsSync(), isFalse);
      expect(_store.manifestFile('es').existsSync(), isFalse);
      expect(await _store.installedCodes(fixture.catalog), isEmpty);
    });

    test('repeated stream failures resume .part across attempts and keep it after exhaustion', () async {
      final fixture = _makeFixture();
      final first = fixture.entries.first;
      final full = fixture.gz[first.url]!;
      final fetcher = _FakeFetcher(fixture.gz, chunkSize: 4);
      // Attempt 1: full response (200), 5 bytes, then the stream errors.
      fetcher.scripts.add((url, rangeStart) {
        expect(rangeStart, isNull);
        return BundleFetchResponse(
          statusCode: 200,
          contentLength: full.length,
          stream: _failAfterChunks(
            full.sublist(0, 5),
            Exception('drop 1'),
            chunkSize: 5,
          ),
        );
      });
      // Attempts 2 and 3: resume with 206, deliver 5 more bytes each, then error.
      for (var attempt = 2; attempt <= 3; attempt++) {
        fetcher.scripts.add((url, rangeStart) {
          final offset = rangeStart!;
          return BundleFetchResponse(
            statusCode: 206,
            contentLength: full.length - offset,
            stream: _failAfterChunks(
              full.sublist(offset, offset + 5),
              Exception('drop $attempt'),
              chunkSize: 5,
            ),
          );
        });
      }
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        maxAttempts: 3,
        retryDelay: Duration.zero,
      );
      await expectLater(
        downloader.downloadBundle(fixture.bundle, fixture.catalog, onProgress: (_) {}),
        throwsA(
          isA<BundleDownloadException>()
              .having((e) => e.message, 'message', contains('drop 3')),
        ),
      );

      expect(fetcher.requests.map((r) => r.rangeStart).toList(), <int?>[null, 5, 10]);
      expect(fetcher.requests.map((r) => r.url).toSet(), <String>{first.url});
      final disk = _store.modelFile('es', 'es-en', first.fileName);
      final part = File('${disk.path}.part');
      expect(disk.existsSync(), isFalse);
      expect(part.existsSync(), isTrue, reason: '.part is kept for a later user retry');
      expect(part.lengthSync(), 15);
      expect(part.readAsBytesSync(), full.sublist(0, 15));
      expect(File('${disk.path}.tmp').existsSync(), isFalse);
      expect(_store.manifestFile('es').existsSync(), isFalse);
    });

    test('non-200/206 response throws HTTP status error immediately without retry', () async {
      final fixture = _makeFixture();
      final fetcher = _FakeFetcher(<String, List<int>>{}); // every URL is a 404
      final downloader = BundleDownloader(
        store: _store,
        fetcher: fetcher,
        maxAttempts: 3,
        retryDelay: Duration.zero,
      );
      await expectLater(
        downloader.downloadBundle(fixture.bundle, fixture.catalog, onProgress: (_) {}),
        throwsA(
          isA<BundleDownloadException>().having((e) => e.message, 'message', 'HTTP 404'),
        ),
      );
      expect(fetcher.requests.length, 1);
      final disk = _store.modelFile('es', 'es-en', 'model.esen.intgemm.alphas.bin');
      expect(disk.existsSync(), isFalse);
      expect(File('${disk.path}.part').existsSync(), isFalse);
      expect(_store.manifestFile('es').existsSync(), isFalse);
      expect(await _store.installedCodes(fixture.catalog), isEmpty);
    });
  });

  group('HttpBundleFetcher', () {
    test('disables auto-decompression and sends identity and Range headers', () async {
      final payload = List<int>.generate(500, (i) => (i * 13 + 7) & 0xff);
      final compressed = gzip.encode(payload);
      final seen = <Map<String, String>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        seen.add(<String, String>{
          'path': request.uri.path,
          'accept-encoding': request.headers.value(HttpHeaders.acceptEncodingHeader) ?? '<none>',
          'range': range ?? '<none>',
        });
        request.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        if (range != null && range.startsWith('bytes=') && range.endsWith('-')) {
          final start = int.parse(range.substring('bytes='.length, range.length - 1));
          final rest = compressed.sublist(start);
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.contentLength = rest.length;
          request.response.add(rest);
        } else {
          request.response.headers.contentLength = compressed.length;
          request.response.add(compressed);
        }
        await request.response.close();
      });

      final client = HttpClient();
      final fetcher = HttpBundleFetcher(
        clientFactory: () => client,
        connectionTimeout: const Duration(seconds: 7),
      );
      addTearDown(fetcher.close);
      expect(client.autoUncompress, isFalse);
      expect(client.connectionTimeout, const Duration(seconds: 7));

      final url = 'http://${server.address.address}:${server.port}/models/test.gz';

      final full = await fetcher.get(url);
      expect(full.statusCode, 200);
      expect(full.contentLength, compressed.length);
      final fullBytes = await full.stream.expand((chunk) => chunk).toList();
      expect(fullBytes, compressed, reason: 'raw stored gzip must reach the caller');

      final partial = await fetcher.get(url, rangeStart: 17);
      expect(partial.statusCode, 206);
      expect(partial.contentLength, compressed.length - 17);
      final partialBytes = await partial.stream.expand((chunk) => chunk).toList();
      expect(partialBytes, compressed.sublist(17));

      // rangeStart 0 must not send a Range header.
      final fromZero = await fetcher.get(url, rangeStart: 0);
      expect(fromZero.statusCode, 200);
      expect(fromZero.contentLength, compressed.length);
      await fromZero.stream.drain<void>();

      expect(seen, <Map<String, String>>[
        <String, String>{'path': '/models/test.gz', 'accept-encoding': 'identity', 'range': '<none>'},
        <String, String>{'path': '/models/test.gz', 'accept-encoding': 'identity', 'range': 'bytes=17-'},
        <String, String>{'path': '/models/test.gz', 'accept-encoding': 'identity', 'range': '<none>'},
      ]);

      await fetcher.close();
    });
  });
}

// ---------------------------------------------------------------------------
// Fixtures and fakes
// ---------------------------------------------------------------------------

class _Entry {
  const _Entry({
    required this.direction,
    required this.part,
    required this.fileName,
    required this.url,
    required this.rawLength,
    required this.gzLength,
  });

  final String direction;
  final String part;
  final String fileName;
  final String url;
  final int rawLength;
  final int gzLength;
}

class _Fixture {
  _Fixture({
    required this.bundle,
    required this.catalog,
    required this.raw,
    required this.gz,
    required this.entries,
  });

  final TranslationBundleSpec bundle;
  final TranslationCatalog catalog;

  /// URL -> uncompressed bytes.
  final Map<String, List<int>> raw;

  /// URL -> gzip-compressed bytes (what the server stores).
  final Map<String, List<int>> gz;

  /// Files in download order: toEnglish files, then fromEnglish files.
  final List<_Entry> entries;
}

List<int> _bytes(int length, int seed) =>
    List<int>.generate(length, (i) => (i * 37 + seed * 11 + 3) & 0xff);

_Fixture _makeFixture({
  String baseUrl = 'https://example.test/root',
  String version = 'v1',
}) {
  final raw = <String, List<int>>{};
  final gz = <String, List<int>>{};
  final entries = <_Entry>[];
  var seed = 1;

  TranslationFileSpec makeFile(String direction, String part, String fileName) {
    final isModel = part == 'model';
    final remotePath = 'models/$direction/retrain/$fileName.gz';
    final url = baseUrl.endsWith('/') ? '$baseUrl$remotePath' : '$baseUrl/$remotePath';
    final rawBytes = _bytes(isModel ? 70 + seed * 9 : 15 + seed * 4, seed);
    seed++;
    final gzBytes = gzip.encode(rawBytes);
    raw[url] = rawBytes;
    gz[url] = gzBytes;
    entries.add(
      _Entry(
        direction: direction,
        part: part,
        fileName: fileName,
        url: url,
        rawLength: rawBytes.length,
        gzLength: gzBytes.length,
      ),
    );
    return TranslationFileSpec(
      part: part,
      remotePath: remotePath,
      fileName: fileName,
      uncompressedSize: isModel ? rawBytes.length : null,
      uncompressedHash: isModel ? sha256.convert(rawBytes).toString() : null,
    );
  }

  final bundle = TranslationBundleSpec(
    code: 'es',
    nameAr: 'الإسبانية',
    nameEn: 'Spanish',
    label: 'ES<==>EN',
    toEnglish: TranslationDirectionSpec(
      direction: 'es-en',
      from: 'es',
      to: 'en',
      architecture: 'base-memory',
      releaseStatus: 'Release',
      files: <TranslationFileSpec>[
        makeFile('es-en', 'model', 'model.esen.intgemm.alphas.bin'),
        makeFile('es-en', 'lexicalShortlist', 'lex.50.50.esen.s2t.bin'),
        makeFile('es-en', 'vocab', 'vocab.esen.spm'),
      ],
    ),
    fromEnglish: TranslationDirectionSpec(
      direction: 'en-es',
      from: 'en',
      to: 'es',
      architecture: 'base-memory',
      releaseStatus: 'Release',
      files: <TranslationFileSpec>[
        makeFile('en-es', 'model', 'model.enes.intgemm.alphas.bin'),
        makeFile('en-es', 'lexicalShortlist', 'lex.50.50.enes.s2t.bin'),
        makeFile('en-es', 'srcVocab', 'srcvocab.enes.spm'),
        makeFile('en-es', 'trgVocab', 'trgvocab.enes.spm'),
      ],
    ),
  );

  return _Fixture(
    bundle: bundle,
    catalog: _catalogWith(bundle, baseUrl: baseUrl, version: version),
    raw: raw,
    gz: gz,
    entries: entries,
  );
}

TranslationCatalog _catalogWith(
  TranslationBundleSpec bundle, {
  String baseUrl = 'https://example.test/root',
  String version = 'v1',
}) {
  return TranslationCatalog(
    generated: version,
    catalogVersion: version,
    baseUrl: baseUrl,
    bundledLanguage: 'ar',
    bundles: <TranslationBundleSpec>[bundle],
  );
}

TranslationBundleSpec _tamperedBundle(
  _Fixture fixture, {
  String? replacementHash,
  int? replacementSize,
}) {
  TranslationDirectionSpec tamperModel(TranslationDirectionSpec direction) {
    return TranslationDirectionSpec(
      direction: direction.direction,
      from: direction.from,
      to: direction.to,
      architecture: direction.architecture,
      releaseStatus: direction.releaseStatus,
      files: <TranslationFileSpec>[
        for (final file in direction.files)
          if (file.isModel)
            TranslationFileSpec(
              part: file.part,
              remotePath: file.remotePath,
              fileName: file.fileName,
              uncompressedSize: replacementSize ?? file.uncompressedSize,
              uncompressedHash: replacementHash ?? file.uncompressedHash,
            )
          else
            file,
      ],
    );
  }

  final bundle = fixture.bundle;
  return TranslationBundleSpec(
    code: bundle.code,
    nameAr: bundle.nameAr,
    nameEn: bundle.nameEn,
    label: bundle.label,
    toEnglish: tamperModel(bundle.toEnglish),
    fromEnglish: tamperModel(bundle.fromEnglish),
  );
}

Stream<List<int>> _chunkedBytes(List<int> bytes, {required int chunkSize}) async* {
  for (var start = 0; start < bytes.length; start += chunkSize) {
    final end = start + chunkSize < bytes.length ? start + chunkSize : bytes.length;
    yield bytes.sublist(start, end);
  }
}

Stream<List<int>> _failAfterChunks(
  List<int> bytes,
  Object error, {
  required int chunkSize,
}) async* {
  yield* _chunkedBytes(bytes, chunkSize: chunkSize);
  throw error;
}

typedef _Script = BundleFetchResponse Function(String url, int? rangeStart);

/// In-memory server: serves gzip bytes by URL, supports `Range` with `206`,
/// and lets a test pre-script individual responses.
class _FakeFetcher implements BundleFetcher {
  _FakeFetcher(this.files, {this.chunkSize = 8});

  final Map<String, List<int>> files;
  final int chunkSize;
  final List<({String url, int? rangeStart})> requests =
      <({String url, int? rangeStart})>[];
  final List<_Script> scripts = <_Script>[];
  bool closed = false;

  @override
  Future<BundleFetchResponse> get(String url, {int? rangeStart}) async {
    requests.add((url: url, rangeStart: rangeStart));
    if (scripts.isNotEmpty) {
      return scripts.removeAt(0)(url, rangeStart);
    }
    final bytes = files[url];
    if (bytes == null) {
      return const BundleFetchResponse(
        statusCode: 404,
        contentLength: 0,
        stream: Stream<List<int>>.empty(),
      );
    }
    if (rangeStart != null && rangeStart > 0) {
      if (rangeStart >= bytes.length) {
        return const BundleFetchResponse(
          statusCode: 416,
          contentLength: 0,
          stream: Stream<List<int>>.empty(),
        );
      }
      final rest = bytes.sublist(rangeStart);
      return BundleFetchResponse(
        statusCode: 206,
        contentLength: rest.length,
        stream: _chunkedBytes(rest, chunkSize: chunkSize),
      );
    }
    return BundleFetchResponse(
      statusCode: 200,
      contentLength: bytes.length,
      stream: _chunkedBytes(bytes, chunkSize: chunkSize),
    );
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _ThrowingFetcher implements BundleFetcher {
  _ThrowingFetcher(this.error);

  final Object error;
  final List<String> urls = <String>[];

  @override
  Future<BundleFetchResponse> get(String url, {int? rangeStart}) async {
    urls.add(url);
    throw error;
  }

  @override
  Future<void> close() async {}
}
