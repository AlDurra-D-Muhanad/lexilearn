package com.lexilearn.lexilearn

import android.annotation.SuppressLint
import android.annotation.TargetApi
import android.app.Activity
import android.content.res.AssetManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.webkit.ConsoleMessage
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream

/**
 * Runs the offline Bergamot translation runtime (`assets/bergamot/...`) inside a
 * hidden 1x1 [WebView] and exposes it to Flutter over the
 * `com.lexilearn/translator` method channel.
 *
 * The WebView believes it is on the virtual origin
 * `https://lexilearn.invalid`. It has no real network path: every request is
 * answered in [WebViewClient.shouldInterceptRequest]:
 *
 *  - `/assets/<rest>`  -> APK asset `flutter_assets/assets/<rest>`
 *    (the runtime itself and the bundled translation models)
 *  - `/models/<lang>/<direction>/<file>` -> app-private file
 *    `<filesDir>/translator/<lang>/<direction>/<file>`
 *    (language bundles downloaded by Flutter)
 *  - anything else, including every other host and scheme -> 404
 *
 * Model bytes never leave the virtual origin, so the engine works with no
 * account and no connection.
 *
 * Threading: all mutable state is confined to the main thread. Public methods
 * may be called from any thread; the JS bridge posts to the main looper.
 * [shouldInterceptRequest] runs on WebView IO threads and only reads immutable
 * fields (application context, assets, filesDir), so it is thread-safe.
 */
class TranslatorWebHost(private val activity: Activity) {

    private val appContext = activity.applicationContext
    private val assets: AssetManager = appContext.assets
    private val filesDir: File = appContext.filesDir
    private val mainHandler = Handler(Looper.getMainLooper())

    /** Current WebView, or null when idle/failed. Guarded by the main thread. */
    private var webView: WebView? = null

    /** True once the page module posted `{"type":"ready"}`. */
    private var ready = false

    /** True while a freshly created WebView is loading the runtime page. */
    private var loading = false

    /** `initialize` callers waiting for the current load to become ready. */
    private val pendingInitResults = mutableListOf<MethodChannel.Result>()
    private var initTimeout: Runnable? = null

    private class PendingTranslation(val result: MethodChannel.Result) {
        var timeout: Runnable? = null
    }

    /** In-flight `translate` calls keyed by their request id. */
    private val pendingTranslations = LinkedHashMap<String, PendingTranslation>()

    // --- Public API ----------------------------------------------------------

    /**
     * Makes sure the runtime page is loaded and its module evaluated.
     * Idempotent once ready; safe to call again after a failure or a renderer
     * crash, which builds a fresh WebView.
     */
    fun initialize(result: MethodChannel.Result) {
        runOnMain { handleInitialize(result) }
    }

    /**
     * Translates one text through the single serialized runtime queue.
     * [args] is the map sent by Dart: `id`, `from`, `to`, `text`, `files`.
     */
    fun translate(args: Map<*, *>, result: MethodChannel.Result) {
        runOnMain { handleTranslate(args, result) }
    }

    /** Tears the WebView down and fails anything still pending. Best effort. */
    fun dispose() {
        runOnMain { handleDispose() }
    }

    private fun runOnMain(action: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            action()
        } else {
            mainHandler.post(action)
        }
    }

    // --- Initialize / lifecycle ---------------------------------------------

    private fun handleInitialize(result: MethodChannel.Result) {
        if (ready && webView != null) {
            result.success(null)
            return
        }
        pendingInitResults.add(result)
        if (loading) return
        startRuntime()
    }

    private fun startRuntime() {
        // A stale WebView from an earlier failure must never linger.
        teardownRuntime()
        ready = false
        loading = true

        val view: WebView = try {
            createWebView()
        } catch (t: Throwable) {
            loading = false
            failPendingInit(
                "WEBVIEW_UNAVAILABLE",
                "Could not create the translation WebView: ${describe(t)}",
            )
            return
        }
        webView = view

        val timeout = Runnable {
            if (webView !== view || !loading) return@Runnable
            initTimeout = null
            teardownRuntime()
            failPendingInit(
                "INIT_TIMEOUT",
                "The translation runtime did not become ready in time",
            )
        }
        initTimeout = timeout
        mainHandler.postDelayed(timeout, INIT_TIMEOUT_MS)

        try {
            view.loadUrl(RUNTIME_URL)
        } catch (t: Throwable) {
            teardownRuntime()
            failPendingInit(
                "WEBVIEW_UNAVAILABLE",
                "Could not load the translation runtime: ${describe(t)}",
            )
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun createWebView(): WebView {
        val content = activity.findViewById<ViewGroup>(android.R.id.content)
            ?: throw IllegalStateException("The activity has no content view")

        val view = WebView(activity)
        try {
            WebView.setWebContentsDebuggingEnabled(false)

            // Invisible, inert, and never in the way of Flutter's own view.
            view.setBackgroundColor(0)
            view.alpha = 0f
            view.isClickable = false
            view.isFocusable = false
            view.isFocusableInTouchMode = false
            view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO

            val settings = view.settings
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = false
            settings.databaseEnabled = false
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.loadsImagesAutomatically = false
            settings.cacheMode = WebSettings.LOAD_NO_CACHE
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            settings.javaScriptCanOpenWindowsAutomatically = false
            settings.setSupportMultipleWindows(false)
            settings.mediaPlaybackRequiresUserGesture = true
            settings.setGeolocationEnabled(false)
            settings.builtInZoomControls = false
            settings.displayZoomControls = false
            settings.setSupportZoom(false)

            view.webViewClient = HostWebViewClient()
            view.webChromeClient = HostChromeClient()
            view.addJavascriptInterface(Bridge(), BRIDGE_NAME)

            content.addView(view, ViewGroup.LayoutParams(1, 1))
            return view
        } catch (t: Throwable) {
            try {
                (view.parent as? ViewGroup)?.removeView(view)
            } catch (_: Throwable) {
            }
            try {
                view.destroy()
            } catch (_: Throwable) {
            }
            throw t
        }
    }

    private fun onRuntimeReady() {
        if (ready || webView == null) return
        loading = false
        ready = true
        cancelInitTimeout()
        val waiting = pendingInitResults.toList()
        pendingInitResults.clear()
        for (result in waiting) {
            result.success(null)
        }
    }

    /**
     * Fails the runtime after a load error, fatal page message, or renderer
     * crash. The next `initialize` call builds a fresh WebView.
     */
    private fun failRuntime(initCode: String, message: String) {
        teardownRuntime()
        failPendingInit(initCode, message)
        failAllTranslations("TRANSLATION_FAILED", message)
    }

    private fun teardownRuntime() {
        cancelInitTimeout()
        destroyWebView()
        ready = false
        loading = false
    }

    private fun destroyWebView() {
        val view = webView ?: return
        // Clear the field first so callbacks fired by destroy() are ignored.
        webView = null
        try {
            (view.parent as? ViewGroup)?.removeView(view)
        } catch (_: Throwable) {
        }
        try {
            view.removeJavascriptInterface(BRIDGE_NAME)
        } catch (_: Throwable) {
        }
        try {
            view.stopLoading()
        } catch (_: Throwable) {
        }
        try {
            view.destroy()
        } catch (_: Throwable) {
        }
    }

    private fun cancelInitTimeout() {
        initTimeout?.let { mainHandler.removeCallbacks(it) }
        initTimeout = null
    }

    private fun handleDispose() {
        teardownRuntime()
        failPendingInit("RUNTIME_DISPOSED", "The translation runtime was disposed")
        failAllTranslations("RUNTIME_DISPOSED", "The translation runtime was disposed")
    }

    // --- Translate -----------------------------------------------------------

    private fun handleTranslate(args: Map<*, *>, result: MethodChannel.Result) {
        val request: JSONObject = try {
            parseTranslateRequest(args)
        } catch (e: IllegalArgumentException) {
            result.error("BAD_ARGS", e.message ?: "Invalid translate arguments", null)
            return
        }

        val view = webView
        if (!ready || view == null) {
            result.error("NOT_READY", "The translation runtime is not initialized", null)
            return
        }

        val id = request.getString("id")
        if (pendingTranslations.containsKey(id)) {
            result.error("BAD_ARGS", "A translation with id '$id' is already pending", null)
            return
        }

        val pending = PendingTranslation(result)
        val timeout = Runnable {
            val removed = pendingTranslations.remove(id)
            if (removed != null) {
                removed.timeout = null
                removed.result.error("TRANSLATION_TIMEOUT", "Translation timed out", null)
            }
        }
        pending.timeout = timeout
        pendingTranslations[id] = pending
        mainHandler.postDelayed(timeout, TRANSLATE_TIMEOUT_MS)

        // The page resolves model URLs against its own (virtual) origin.
        // U+2028/U+2029 are escaped so the object literal is valid JS on every
        // WebView version, even if the source text contains them.
        val script = "window.LexiRuntime.translate($request)"
            .replace("\u2028", "\\u2028")
            .replace("\u2029", "\\u2029")
        try {
            view.evaluateJavascript(script, null)
        } catch (t: Throwable) {
            pendingTranslations.remove(id)
            mainHandler.removeCallbacks(timeout)
            result.error(
                "TRANSLATION_FAILED",
                "Could not call the translation runtime: ${describe(t)}",
                null,
            )
        }
    }

    private fun parseTranslateRequest(args: Map<*, *>): JSONObject {
        val id = requireText(args, "id")
        val from = requireText(args, "from")
        val to = requireText(args, "to")
        val text = args["text"] as? String
            ?: throw IllegalArgumentException("translate argument 'text' must be a String")
        val files = args["files"] as? Map<*, *>
            ?: throw IllegalArgumentException("translate argument 'files' must be a Map")
        val model = requireText(files, "model", "files.model")
        val shortlist = requireText(files, "shortlist", "files.shortlist")
        val rawVocabs = files["vocabs"] as? List<*>
            ?: throw IllegalArgumentException("translate argument 'files.vocabs' must be a List")
        if (rawVocabs.isEmpty()) {
            throw IllegalArgumentException("translate argument 'files.vocabs' must not be empty")
        }
        val vocabs = JSONArray()
        for (item in rawVocabs) {
            val url = item as? String
                ?: throw IllegalArgumentException("translate argument 'files.vocabs' must contain only Strings")
            if (url.isBlank()) {
                throw IllegalArgumentException("translate argument 'files.vocabs' must not contain blank URLs")
            }
            vocabs.put(url)
        }
        val filesJson = JSONObject()
            .put("model", model)
            .put("shortlist", shortlist)
            .put("vocabs", vocabs)
        return JSONObject()
            .put("id", id)
            .put("from", from)
            .put("to", to)
            .put("text", text)
            .put("files", filesJson)
    }

    private fun requireText(map: Map<*, *>, key: String, label: String = key): String {
        val value = map[key] as? String
            ?: throw IllegalArgumentException("translate argument '$label' must be a String")
        if (value.isBlank()) {
            throw IllegalArgumentException("translate argument '$label' must not be blank")
        }
        return value
    }

    // --- Messages from the page ---------------------------------------------

    private fun onBridgeMessage(raw: String) {
        if (webView == null) return
        val json = try {
            JSONObject(raw)
        } catch (_: JSONException) {
            Log.w(LOG_TAG, "Ignoring malformed message from the translation runtime")
            return
        }
        when (json.optString("type")) {
            "ready" -> onRuntimeReady()
            "result" -> onTranslationResult(json)
            "fatal" -> {
                val error = json.optString("error").ifBlank { "The translation runtime failed" }
                failRuntime("RUNTIME_FATAL", error)
            }
            else -> Log.w(LOG_TAG, "Ignoring unknown runtime message: ${json.optString("type")}")
        }
    }

    private fun onTranslationResult(json: JSONObject) {
        val id = json.optString("id")
        val pending = pendingTranslations.remove(id) ?: return
        pending.timeout?.let { mainHandler.removeCallbacks(it) }
        pending.timeout = null
        if (json.has("error") && !json.isNull("error")) {
            val message = json.optString("error").ifBlank { "Translation failed" }
            pending.result.error("TRANSLATION_FAILED", message, null)
        } else {
            pending.result.success(json.optString("text"))
        }
    }

    private fun failPendingInit(code: String, message: String) {
        if (pendingInitResults.isEmpty()) return
        val waiting = pendingInitResults.toList()
        pendingInitResults.clear()
        for (result in waiting) {
            result.error(code, message, null)
        }
    }

    private fun failAllTranslations(code: String, message: String) {
        if (pendingTranslations.isEmpty()) return
        val pending = pendingTranslations.values.toList()
        pendingTranslations.clear()
        for (item in pending) {
            item.timeout?.let { mainHandler.removeCallbacks(it) }
            item.timeout = null
            item.result.error(code, message, null)
        }
    }

    /** Injected as `window.LexiHost`. Called on a WebView binder thread. */
    inner class Bridge {
        @JavascriptInterface
        fun postMessage(message: String?) {
            if (message == null) return
            mainHandler.post { onBridgeMessage(message) }
        }
    }

    // --- WebView clients -----------------------------------------------------

    private inner class HostWebViewClient : WebViewClient() {

        /** Runs on a WebView IO thread; must not touch main-thread state. */
        override fun shouldInterceptRequest(
            view: WebView?,
            request: WebResourceRequest?,
        ): WebResourceResponse? {
            return try {
                serveRequest(request)
            } catch (_: Throwable) {
                notFoundResponse()
            }
        }

        /** The runtime page never navigates; block every navigation outright. */
        override fun shouldOverrideUrlLoading(
            view: WebView?,
            request: WebResourceRequest?,
        ): Boolean = true

        override fun onReceivedError(
            view: WebView?,
            request: WebResourceRequest?,
            error: WebResourceError?,
        ) {
            if (view !== webView || request?.isForMainFrame != true) return
            val description = error?.description?.toString()?.takeIf { it.isNotBlank() }
                ?: "load error"
            val code = error?.errorCode
            val message = if (code != null) {
                "The translation runtime failed to load: $description ($code)"
            } else {
                "The translation runtime failed to load: $description"
            }
            // Tear down outside the callback so destroy() never runs re-entrantly.
            mainHandler.post {
                if (view === webView) failRuntime("RUNTIME_FATAL", message)
            }
        }

        override fun onReceivedHttpError(
            view: WebView?,
            request: WebResourceRequest?,
            errorResponse: WebResourceResponse?,
        ) {
            if (view !== webView || request?.isForMainFrame != true) return
            val status = errorResponse?.statusCode ?: return
            if (status < 400) return
            val message = "The translation runtime failed to load (HTTP $status)"
            mainHandler.post {
                if (view === webView) failRuntime("RUNTIME_FATAL", message)
            }
        }

        @TargetApi(Build.VERSION_CODES.O)
        override fun onRenderProcessGone(
            view: WebView?,
            detail: RenderProcessGoneDetail?,
        ): Boolean {
            // A stale view is already torn down; claim the event so the app is
            // not killed by the framework.
            if (view !== webView) return true
            val crashed = detail?.didCrash() == true
            failRuntime(
                "RUNTIME_CRASHED",
                if (crashed) {
                    "The translation runtime crashed"
                } else {
                    "The translation runtime was stopped to reclaim memory"
                },
            )
            // Returning true tells Android the app handled the loss itself.
            return true
        }
    }

    private inner class HostChromeClient : WebChromeClient() {
        override fun onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean {
            if (Log.isLoggable(LOG_TAG, Log.DEBUG)) {
                Log.d(
                    LOG_TAG,
                    "console: ${consoleMessage?.message()} " +
                        "(${consoleMessage?.sourceId()}:${consoleMessage?.lineNumber()})",
                )
            }
            return true
        }
    }

    // --- Virtual origin request serving (IO threads) -------------------------

    private fun serveRequest(request: WebResourceRequest?): WebResourceResponse {
        if (request == null) return notFoundResponse()
        if (request.method != "GET") return notFoundResponse()
        val uri = request.url ?: return notFoundResponse()
        if (!"https".equals(uri.scheme, ignoreCase = true)) return notFoundResponse()
        if (!VIRTUAL_HOST.equals(uri.host, ignoreCase = true)) return notFoundResponse()
        val port = uri.port
        if (port != -1 && port != 443) return notFoundResponse()
        if (uri.userInfo != null) return notFoundResponse()

        // encodedPath keeps percent-escapes intact so they fail the strict
        // segment validation instead of smuggling in slashes or dots.
        val path = uri.encodedPath ?: return notFoundResponse()
        val rawSegments = path.split('/')
        if (rawSegments.isEmpty() || rawSegments[0].isNotEmpty()) return notFoundResponse()
        val segments = rawSegments.subList(1, rawSegments.size)
        if (segments.isEmpty()) return notFoundResponse()
        for (segment in segments) {
            if (segment.isEmpty() || segment == "." || segment == "..") return notFoundResponse()
            if (!SAFE_SEGMENT.matches(segment)) return notFoundResponse()
        }

        return when (segments[0]) {
            "assets" -> {
                if (segments.size < 2) return notFoundResponse()
                val rest = segments.subList(1, segments.size)
                serveAsset(rest.joinToString("/"), rest.last())
            }
            "models" -> {
                if (segments.size != 4) return notFoundResponse()
                val lang = segments[1]
                val direction = segments[2]
                val filename = segments[3]
                if (!LANG_SEGMENT.matches(lang)) return notFoundResponse()
                if (!DIRECTION_SEGMENT.matches(direction)) return notFoundResponse()
                if (!FILE_SEGMENT.matches(filename)) return notFoundResponse()
                servePrivateModel(lang, direction, filename)
            }
            else -> notFoundResponse()
        }
    }

    /** `/assets/<rest>` -> `flutter_assets/assets/<rest>` inside the APK. */
    private fun serveAsset(rest: String, filename: String): WebResourceResponse {
        val assetPath = "flutter_assets/assets/$rest"
        val stream: InputStream = try {
            assets.open(assetPath, AssetManager.ACCESS_STREAMING)
        } catch (_: FileNotFoundException) {
            return notFoundResponse()
        } catch (_: IOException) {
            return notFoundResponse()
        } catch (_: SecurityException) {
            return notFoundResponse()
        }
        val length = assetLengthOrNull(assetPath)
        val (mime, encoding) = mimeTypeFor(filename)
        return try {
            WebResourceResponse(mime, encoding, 200, "OK", responseHeaders(length), stream)
        } catch (_: Throwable) {
            try {
                stream.close()
            } catch (_: Throwable) {
            }
            internalErrorResponse()
        }
    }

    /**
     * `/models/<lang>/<direction>/<filename>` ->
     * `<filesDir>/translator/<lang>/<direction>/<filename>`.
     */
    private fun servePrivateModel(
        lang: String,
        direction: String,
        filename: String,
    ): WebResourceResponse {
        return try {
            val directory = File(File(File(filesDir, "translator"), lang), direction)
            val file = File(directory, filename)
            // Defence in depth: the resolved file must sit directly in the
            // requested language-pair directory (also rejects symlink escapes).
            val canonicalDirectory = directory.canonicalFile
            val canonicalFile = file.canonicalFile
            if (canonicalFile.parentFile != canonicalDirectory) return notFoundResponse()
            if (!canonicalFile.isFile) return notFoundResponse()
            val length = canonicalFile.length()
            val stream = FileInputStream(canonicalFile)
            val (mime, encoding) = mimeTypeFor(filename)
            try {
                WebResourceResponse(mime, encoding, 200, "OK", responseHeaders(length), stream)
            } catch (_: Throwable) {
                try {
                    stream.close()
                } catch (_: Throwable) {
                }
                internalErrorResponse()
            }
        } catch (_: IOException) {
            notFoundResponse()
        } catch (_: SecurityException) {
            notFoundResponse()
        }
    }

    private fun assetLengthOrNull(assetPath: String): Long? {
        return try {
            assets.openFd(assetPath).use { descriptor -> descriptor.length }
        } catch (_: FileNotFoundException) {
            // Compressed assets have no file descriptor; length stays unknown.
            null
        } catch (_: IOException) {
            null
        }
    }

    private fun mimeTypeFor(filename: String): Pair<String, String?> {
        val lower = filename.lowercase()
        return when {
            lower.endsWith(".wasm") -> "application/wasm" to null
            lower.endsWith(".js") || lower.endsWith(".mjs") -> "application/javascript" to "utf-8"
            lower.endsWith(".html") || lower.endsWith(".htm") -> "text/html" to "utf-8"
            lower.endsWith(".json") -> "application/json" to "utf-8"
            lower.endsWith(".spm") || lower.endsWith(".bin") -> "application/octet-stream" to null
            else -> "application/octet-stream" to null
        }
    }

    private fun responseHeaders(length: Long?): MutableMap<String, String> {
        val headers = HashMap<String, String>(2)
        headers["Cache-Control"] = "no-store"
        if (length != null && length >= 0L) {
            headers["Content-Length"] = length.toString()
        }
        return headers
    }

    private fun notFoundResponse(): WebResourceResponse = WebResourceResponse(
        "text/plain",
        "utf-8",
        404,
        "Not Found",
        responseHeaders(0L),
        ByteArrayInputStream(ByteArray(0)),
    )

    private fun internalErrorResponse(): WebResourceResponse = WebResourceResponse(
        "text/plain",
        "utf-8",
        500,
        "Internal Server Error",
        responseHeaders(0L),
        ByteArrayInputStream(ByteArray(0)),
    )

    private fun describe(t: Throwable): String =
        t.message?.takeIf { it.isNotBlank() } ?: t.javaClass.simpleName

    private companion object {
        const val LOG_TAG = "LexiTranslator"
        const val BRIDGE_NAME = "LexiHost"
        const val VIRTUAL_HOST = "lexilearn.invalid"
        const val RUNTIME_URL = "https://$VIRTUAL_HOST/assets/bergamot/index.html"

        /** Native side waits a little longer than Dart's 120s translate timeout. */
        const val INIT_TIMEOUT_MS = 30_000L
        const val TRANSLATE_TIMEOUT_MS = 150_000L

        val SAFE_SEGMENT = Regex("^[A-Za-z0-9._-]+$")
        val LANG_SEGMENT = Regex("^[a-z_]+$")
        val DIRECTION_SEGMENT = Regex("^[a-z]{2,8}-[a-z]{2,8}$")
        val FILE_SEGMENT = Regex("^[A-Za-z0-9._-]+$")
    }
}
