import 'dart:io';

import 'package:lexilearn/domain/pack_codec.dart';

/// Runs the composition root's start-up and turns every failure into one
/// readable sentence for the fatal screen.
///
/// **The catch-all is the point.** A missing platform channel, a database open
/// that fails, a malformed preference - any error escaping start-up used to
/// leave the launch with a blank window and no sentence on screen. The two
/// specific catches exist only because those failures deserve a more precise
/// sentence; everything else lands on [onFatal] as well.
///
/// [start] and [onFatal] are parameters rather than fixed calls so a unit test
/// can prove every branch without a platform, a file system, or `runApp`.
Future<void> runAppStartup({
  required Future<void> Function() start,
  required void Function(String message) onFatal,
}) async {
  try {
    await start();
  } on PackDecodeException catch (error) {
    onFatal('The bundled vocabulary file is broken: ${error.message}');
  } on FileSystemException catch (error) {
    onFatal('Could not open local storage: ${error.message}');
  } catch (error) {
    // **Everything else too.** A platform channel that is missing, a database
    // open that fails, a malformed preference - any error escaping here used
    // to leave the launch with a blank window and no sentence on screen. The
    // app is already themed by the time `_fatal` runs, so every launch failure
    // lands on the same readable screen.
    onFatal('Could not start the app: $error');
  }
}
