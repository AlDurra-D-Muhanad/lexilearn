package com.lexilearn.lexilearn

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Single activity. In addition to the Flutter UI it hosts the offline
 * translation runtime ([TranslatorWebHost]) and exposes it to Dart over the
 * `com.lexilearn/translator` method channel:
 *
 *  - `initialize` () -> null
 *  - `translate`  ({id, from, to, text, files}) -> translated text
 *  - `dispose`    () -> null
 */
class MainActivity : FlutterActivity() {

    private var translatorHost: TranslatorWebHost? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Reconfiguring the same activity must not leak an earlier WebView.
        translatorHost?.dispose()

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lexilearn/translator")
        val host = TranslatorWebHost(this)
        translatorHost = host

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> host.initialize(result)
                "translate" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.error("BAD_ARGS", "translate expects an argument map", null)
                    } else {
                        host.translate(args, result)
                    }
                }
                "dispose" -> {
                    host.dispose()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        translatorHost?.dispose()
        translatorHost = null
        super.onDestroy()
    }
}
