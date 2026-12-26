import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:lexilearn/data/translation/translation_bundle_store.dart';
import 'package:lexilearn/domain/translation_bundle.dart';

/// Progress of one bundle download, reported for every received chunk.
class BundleDownloadProgress {
  const BundleDownloadProgress({
    required this.code,
    required this.fileName,
    required this.fileIndex,
    required this.fileCount,
    required this.bytesReceived,
    required this.bytesTotal,
    required this.fraction,
  });

  /// Bundle language code.
  final String code;

  /// Final (decompressed) file name of the current file.
  final String fileName;

  /// Zero-based index of the current file across both directions.
  final int fileIndex;

  /// Total number of files across both directions.
  final int fileCount;

  /// Compressed bytes of the current remote file received so far, including
  /// bytes already on disk before a resumed attempt.
  final int bytesReceived;

  /// Total compressed bytes of the current file, or `null` when the server
  /// did not report a content length.
  final int? bytesTotal;

  /// Overall progress across the whole bundle, `0.0..1.0`.
  final double fraction;
}

/// The status, length and body stream of one fetch.
class BundleFetchResponse {
  const BundleFetchResponse({
    required this.statusCode,
    required this.contentLength,
    required this.stream,
  });

  /// HTTP status code (`200`, `206`, ...).
  final int statusCode;

  /// Length in bytes of [stream] as the server reported it, or `null` when
  /// unknown. For a `206` this is the length of the partial body only.
  final int? contentLength;

  /// Raw response body (still gzip-compressed, never auto-decoded).
  final Stream<List<int>> stream;
}

/// Transport used by [BundleDownloader]. Tests substitute an in-memory fake.
abstract class BundleFetcher {
  /// Starts a `GET` for [url].
  ///
  /// When [rangeStart] is non-null and greater than zero the request must
  /// carry `Range: bytes=<rangeStart>-`.
  Future<BundleFetchResponse> get(String url, {int? rangeStart});

  /// Releases any underlying connections.
  Future<void> close();
}

/// [BundleFetcher] over `dart:io`'s [HttpClient].
///
/// **Raw bytes, not decoded by the HTTP client.** Remote objects are
/// gzip-compressed files served from object storage, and the client could
/// otherwise transparently inflate them when a `Content-Encoding: gzip` header
/// is present. `autoUncompress` is therefore turned off and
/// `Accept-Encoding: identity` is sent, so [BundleFetchResponse.stream]
/// yields exactly the stored `.gz` bytes that the downloader decompresses and
/// verifies itself.
///
/// No total-request timeout is imposed: bundles are tens of megabytes and may
/// legitimately take minutes on a slow connection. Only the connection
/// timeout is bounded.
class HttpBundleFetcher implements BundleFetcher {
  HttpBundleFetcher({
    HttpClient Function()? clientFactory,
    Duration connectionTimeout = const Duration(seconds: 30),
  }) : _client = (clientFactory ?? HttpClient.new)() {
    _client.autoUncompress = false;
    _client.connectionTimeout = connectionTimeout;
  }

  final HttpClient _client;

  @override
  Future<BundleFetchResponse> get(String url, {int? rangeStart}) async {
    final request = await _client.getUrl(Uri.parse(url));
    request.followRedirects = true;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (rangeStart != null && rangeStart > 0) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$rangeStart-');
    }
    final response = await request.close();
    final contentLength = response.contentLength;
    return BundleFetchResponse(
      statusCode: response.statusCode,
      contentLength: contentLength >= 0 ? contentLength : null,
      stream: response,
    );
  }

  @override
  Future<void> close() async {
    _client.close();
  }
}

/// A bundle download failed; [message] says why.
class BundleDownloadException implements Exception {
  const BundleDownloadException(this.message);

  final String message;

  @override
  String toString() => 'BundleDownloadException: $message';
}

/// The download was cancelled through the `isCancelled` callback.
///
/// Partial `.part` files are left in place so a later call can resume.
class BundleDownloadCancelledException implements Exception {
  const BundleDownloadCancelledException([
    this.message = 'Bundle download cancelled',
  ]);

  final String message;

  @override
  String toString() => 'BundleDownloadCancelledException: $message';
}

/// Downloads, decompresses, verifies and installs translation bundles.
///
/// Files are processed in a fixed order - `toEnglish` files, then
/// `fromEnglish` files, each in catalog order. Every file is downloaded as
/// compressed `.part`, resumed across retries with HTTP `Range` when a partial
/// `.part` already exists, decompressed to `.tmp` while SHA-256 is computed,
/// checked against the catalog's optional `uncompressedSize` /
/// `uncompressedHash`, and only then renamed to its final name. The install
/// manifest is written last, so an interrupted download never looks installed.
class BundleDownloader {
  BundleDownloader({
    required this.store,
    required this.fetcher,
    this.maxAttempts = 3,
    this.retryDelay = const Duration(seconds: 2),
  }) {
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'Must be at least 1');
    }
    if (retryDelay.isNegative) {
      throw ArgumentError.value(retryDelay, 'retryDelay', 'Must not be negative');
    }
  }

  final TranslationBundleStore store;
  final BundleFetcher fetcher;

  /// How many attempts each file gets (first try plus retries).
  final int maxAttempts;

  /// Wait between attempts. Zero means no wait.
  final Duration retryDelay;

  /// Downloads every file of [bundle], verifies it, writes the install
  /// manifest and returns the resulting [InstalledBundleRecord].
  ///
  /// [catalog] supplies the base URL and the `catalogVersion` recorded in the
  /// manifest. [onProgress] is invoked for every received chunk, and once more
  /// at the end of a file when no chunk reached that file's completion
  /// fraction (for example when the server sent no content length). When
  /// [isCancelled] returns true the download stops with a
  /// [BundleDownloadCancelledException], keeping `.part` files for a later
  /// resume and writing no manifest.
  ///
  /// Throws [BundleDownloadException] on a non-200/206 response or when a
  /// file still fails after [maxAttempts] attempts. A corrupt gzip body or a
  /// size/hash mismatch discards the `.part` file and retries from scratch;
  /// network/stream errors keep `.part` and resume.
  Future<InstalledBundleRecord> downloadBundle(
    TranslationBundleSpec bundle,
    TranslationCatalog catalog, {
    required void Function(BundleDownloadProgress progress) onProgress,
    bool Function()? isCancelled,
  }) async {
    final directions = bundle.directions;
    final totalFiles = directions.fold<int>(
      0,
      (total, direction) => total + direction.files.length,
    );
    if (totalFiles == 0) {
      throw BundleDownloadException('Bundle ${bundle.code} has no files');
    }

    final directionFileSizes = <String, Map<String, int>>{
      for (final direction in directions) direction.direction: <String, int>{},
    };

    var fileIndex = 0;
    for (final direction in directions) {
      for (final file in direction.files) {
        if (isCancelled?.call() == true) {
          throw const BundleDownloadCancelledException();
        }
        final bytes = await _fetchFile(
          bundle: bundle,
          catalog: catalog,
          direction: direction,
          file: file,
          fileIndex: fileIndex,
          fileCount: totalFiles,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        directionFileSizes[direction.direction]![file.fileName] = bytes;
        fileIndex++;
      }
    }

    if (isCancelled?.call() == true) {
      throw const BundleDownloadCancelledException();
    }
    final record = InstalledBundleRecord(
      code: bundle.code,
      catalogVersion: catalog.catalogVersion,
      bundled: false,
      directionFileSizes: directionFileSizes,
    );
    await store.writeInstallManifest(record);
    return record;
  }

  Future<int> _fetchFile({
    required TranslationBundleSpec bundle,
    required TranslationCatalog catalog,
    required TranslationDirectionSpec direction,
    required TranslationFileSpec file,
    required int fileIndex,
    required int fileCount,
    required void Function(BundleDownloadProgress progress) onProgress,
    required bool Function()? isCancelled,
  }) async {
    final directory = store.directionDir(bundle.code, direction.direction);
    await directory.create(recursive: true);
    final finalFile = store.modelFile(
      bundle.code,
      direction.direction,
      file.fileName,
    );
    final partFile = File('${finalFile.path}.part');
    final tmpFile = File('${finalFile.path}.tmp');
    // Leftover from an interrupted decompression of an earlier run.
    await _deleteIfExists(tmpFile);

    final url = catalog.remoteUrl(file);
    Object? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (isCancelled?.call() == true) {
        throw const BundleDownloadCancelledException();
      }
      if (attempt > 1) {
        if (retryDelay > Duration.zero) {
          await Future<void>.delayed(retryDelay);
          if (isCancelled?.call() == true) {
            throw const BundleDownloadCancelledException();
          }
        }
      }
      try {
        final received = await _downloadAttempt(
          url: url,
          bundle: bundle,
          file: file,
          partFile: partFile,
          fileIndex: fileIndex,
          fileCount: fileCount,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        final bytes = await _decompressAndVerify(
          file: file,
          partFile: partFile,
          tmpFile: tmpFile,
          finalFile: finalFile,
        );
        // Normally the last chunk already reported the end of this file; if
        // the total was unknown (or the body was empty) report it now so the
        // final fraction is always 1.0.
        final completedFraction = (fileIndex + 1) / fileCount;
        if (!received.emittedAny || received.lastFraction < completedFraction) {
          onProgress(
            BundleDownloadProgress(
              code: bundle.code,
              fileName: file.fileName,
              fileIndex: fileIndex,
              fileCount: fileCount,
              bytesReceived: received.bytesReceived,
              bytesTotal: received.bytesReceived > 0
                  ? received.bytesReceived
                  : null,
              fraction: completedFraction,
            ),
          );
        }
        return bytes;
      } on BundleDownloadCancelledException {
        // Keep .part for a later resume; never retry a cancellation.
        rethrow;
      } on _CorruptDownloadException catch (error) {
        // Corrupt gzip or size/hash mismatch: .part and .tmp are already
        // gone, so the next attempt starts from scratch.
        lastError = error;
        continue;
      } on BundleDownloadException {
        // A non-200/206 response will not improve by asking again.
        rethrow;
      } catch (error) {
        // Network, stream or disk error: keep .part so the next attempt can
        // resume from what is already on disk.
        lastError = error;
        continue;
      }
    }
    throw BundleDownloadException(
      'Failed to download ${file.fileName}: $lastError',
    );
  }

  /// One HTTP attempt for [file]. Returns what was received so the caller can
  /// emit a completion progress event if needed.
  Future<({int bytesReceived, double lastFraction, bool emittedAny})>
  _downloadAttempt({
    required String url,
    required TranslationBundleSpec bundle,
    required TranslationFileSpec file,
    required File partFile,
    required int fileIndex,
    required int fileCount,
    required void Function(BundleDownloadProgress progress) onProgress,
    required bool Function()? isCancelled,
  }) async {
    final partExists = await partFile.exists();
    final partLength = partExists ? await partFile.length() : 0;
    final response = await fetcher.get(
      url,
      rangeStart: partLength > 0 ? partLength : null,
    );
    final int offset;
    final bool append;
    if (response.statusCode == 200) {
      // Server sent the whole file (no resume, or it ignored the Range).
      append = false;
      offset = 0;
    } else if (response.statusCode == 206) {
      // Partial content starts at the byte after the existing .part.
      append = true;
      offset = partLength;
    } else {
      // The body will not be read; cancel it so the connection can go away.
      try {
        await response.stream.listen(null).cancel();
      } catch (_) {
        // Best effort only.
      }
      throw BundleDownloadException('HTTP ${response.statusCode}');
    }
    if (isCancelled?.call() == true) {
      try {
        await response.stream.listen(null).cancel();
      } catch (_) {
        // Best effort only.
      }
      throw const BundleDownloadCancelledException();
    }

    final contentLength = response.contentLength;
    final bytesTotal = contentLength == null ? null : offset + contentLength;
    var received = offset;
    var emittedAny = false;
    var lastFraction = fileIndex / fileCount;

    final sink = partFile.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        final fraction = _overallFraction(
          fileIndex,
          fileCount,
          received,
          bytesTotal,
        );
        emittedAny = true;
        lastFraction = fraction;
        onProgress(
          BundleDownloadProgress(
            code: bundle.code,
            fileName: file.fileName,
            fileIndex: fileIndex,
            fileCount: fileCount,
            bytesReceived: received,
            bytesTotal: bytesTotal,
            fraction: fraction,
          ),
        );
        if (isCancelled?.call() == true) {
          throw const BundleDownloadCancelledException();
        }
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      // Closing flushes chunks already handed to the sink, which keeps the
      // .part length consistent for a resumed attempt. Errors here are
      // secondary to the original failure.
      try {
        await sink.close();
      } catch (_) {
        // Ignore.
      }
      rethrow;
    }
    return (
      bytesReceived: received,
      lastFraction: lastFraction,
      emittedAny: emittedAny,
    );
  }

  /// Streams `.part` through gzip into `.tmp` while hashing, verifies the
  /// optional size/hash, deletes `.part`, and renames `.tmp` to [finalFile].
  /// Returns the uncompressed byte count.
  Future<int> _decompressAndVerify({
    required TranslationFileSpec file,
    required File partFile,
    required File tmpFile,
    required File finalFile,
  }) async {
    await _deleteIfExists(tmpFile);
    final digestSink = _DigestSink();
    final hashSink = sha256.startChunkedConversion(digestSink);
    IOSink? sink;
    var bytes = 0;
    try {
      sink = tmpFile.openWrite();
      await for (final chunk in partFile.openRead().transform(gzip.decoder)) {
        bytes += chunk.length;
        hashSink.add(chunk);
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      hashSink.close();
    } on FormatException catch (error) {
      await _closeQuietly(sink);
      await _deleteIfExists(tmpFile);
      // Drop the corrupt compressed bytes so the retry starts from zero.
      await _deleteIfExists(partFile);
      throw _CorruptDownloadException(
        'Corrupt gzip data in ${file.fileName}: ${error.message}',
      );
    } catch (_) {
      await _closeQuietly(sink);
      await _deleteIfExists(tmpFile);
      rethrow;
    }

    final actualHash = digestSink.value.toString();
    final expectedSize = file.uncompressedSize;
    final expectedHash = file.uncompressedHash?.toLowerCase();
    final sizeMismatch = expectedSize != null && expectedSize != bytes;
    final hashMismatch = expectedHash != null && expectedHash != actualHash;
    if (sizeMismatch || hashMismatch) {
      await _deleteIfExists(tmpFile);
      await _deleteIfExists(partFile);
      final problems = <String>[
        if (sizeMismatch) 'size $bytes != expected $expectedSize',
        if (hashMismatch) 'sha256 $actualHash != expected $expectedHash',
      ];
      throw _CorruptDownloadException(
        'Verification failed for ${file.fileName}: ${problems.join(', ')}',
      );
    }

    if (await finalFile.exists()) await finalFile.delete();
    await tmpFile.rename(finalFile.path);
    await _deleteIfExists(partFile);
    return bytes;
  }
}

double _overallFraction(
  int fileIndex,
  int fileCount,
  int bytesReceived,
  int? bytesTotal,
) {
  var withinFile = 0.0;
  if (bytesTotal != null && bytesTotal > 0) {
    withinFile = (bytesReceived / bytesTotal).clamp(0.0, 1.0).toDouble();
  }
  final overall = (fileIndex + withinFile) / fileCount;
  return overall.clamp(0.0, 1.0).toDouble();
}

Future<void> _deleteIfExists(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Already gone; nothing to clean up.
  }
}

Future<void> _closeQuietly(IOSink? sink) async {
  if (sink == null) return;
  try {
    await sink.close();
  } catch (_) {
    // Ignore cleanup errors.
  }
}

/// Internal marker for a corrupt download (bad gzip or failed verification).
class _CorruptDownloadException implements Exception {
  const _CorruptDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value {
    final digest = _value;
    if (digest == null) {
      throw StateError('SHA-256 conversion produced no digest');
    }
    return digest;
  }

  @override
  void add(Digest data) {
    _value = data;
  }

  @override
  void close() {}
}
