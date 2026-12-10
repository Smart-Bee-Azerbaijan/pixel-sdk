package az.smartbee.pixel.flutter

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import az.smartbee.pixel.SmartBee
import az.smartbee.pixel.SmartBeeConsent
import az.smartbee.pixel.SmartBeeOptions
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Forwards Dart calls to the native SDK. It holds no logic of its own. */
class SmartBeePixelPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var context: Context? = null

    /** The `debug` option of the last `start` call. */
    @Volatile
    private var debug = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "az.smartbee/pixel").also {
            it.setMethodCallHandler(this)
            // The deferred deep link is taken from the native SDK as soon as the plugin exists and kept until Dart takes
            // it (see "getPendingDeferredDeepLink" below). A failure here must not break the plugin: only that link is lost.
            try {
                watchDeferredDeepLink(it)
            } catch (ignored: Throwable) {
                // Best effort.
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.let {
            it.setMethodCallHandler(null)
            forgetChannel(it)
        }
        channel = null
        context = null
    }

    @Suppress("UNCHECKED_CAST")
    private fun MethodCall.map(key: String): Map<String, Any?>? = argument<Any?>(key) as? Map<String, Any?>

    private fun MethodCall.text(key: String): String? = argument<Any?>(key) as? String

    private fun MethodCall.bool(key: String, fallback: Boolean): Boolean = argument<Any?>(key) as? Boolean ?: fallback

    /** A Dart `int` (an `Integer` or a `Long` on this side) as an `Int`, or -1 (an invalid conversion value) for anything else. */
    private fun MethodCall.wholeNumber(key: String): Int = when (val value = argument<Any?>(key)) {
        is Int -> value
        is Long -> if (value in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong()) value.toInt() else -1
        else -> -1
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                // Answers `true` when the native SDK was asked to start, `false` when the call could not be made.
                "start" -> {
                    val app = context
                    val key = call.text("key")
                    if (app != null && key != null) {
                        debug = call.bool("debug", false)
                        // Consent fails closed: a purpose that is missing or not a boolean is treated as denied, and so
                        // is a `consent` value that is present but is not a map (a string, a number, a boolean, a list).
                        // Only an absent or null `consent` means "not stated".
                        val rawConsent = call.argument<Any?>("consent")
                        val consent: SmartBeeConsent? = when (rawConsent) {
                            null -> null
                            is Map<*, *> -> SmartBeeConsent(rawConsent["analytics"] as? Boolean ?: false, rawConsent["ads"] as? Boolean ?: false)
                            else -> SmartBeeConsent(false, false)
                        }
                        SmartBee.init(
                            app,
                            key,
                            SmartBeeOptions.Builder()
                                .consent(consent)
                                .debug(debug)
                                .autoEvents(call.bool("autoEvents", true))
                                .endpoint(call.text("endpoint"))
                                .wrapper("flutter", call.text("wrapperVersion"))
                                .collectAdvertisingId(call.bool("collectAdvertisingId", true))
                                .build(),
                        )
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "track" -> {
                    call.text("name")?.let { SmartBee.track(it, call.map("props"), call.text("eventId")) }
                    result.success(null)
                }
                "identify" -> {
                    call.text("userId")?.let { SmartBee.identify(it, call.map("traits")) }
                    result.success(null)
                }
                "screen" -> {
                    call.text("name")?.let { SmartBee.screen(it, call.map("props")) }
                    result.success(null)
                }
                // Consent fails closed here too: a missing purpose is treated as denied.
                "setConsent" -> {
                    SmartBee.setConsent(SmartBeeConsent(call.bool("analytics", false), call.bool("ads", false)))
                    result.success(null)
                }
                "reset" -> {
                    SmartBee.reset()
                    result.success(null)
                }
                "flush" -> {
                    SmartBee.flush()
                    result.success(null)
                }
                // In a wrapper the native SDK does not read the Activity intent: the Dart side forwards the link.
                "handleDeepLink" -> {
                    SmartBee.handleDeepLink(call.text("url"))
                    result.success(null)
                }
                // The SKAdNetwork conversion value (spec 11.3). SKAdNetwork exists on iOS only: the native SDK's method
                // exists here and does nothing.
                "updateConversionValue" -> {
                    SmartBee.updateConversionValue(call.wholeNumber("fine"), call.text("coarse"), call.bool("lockWindow", false))
                    result.success(null)
                }
                "getAnonymousId" -> result.success(SmartBee.getAnonymousId())
                // The deferred deep link that arrived while Dart was not listening (before the first
                // `onDeferredDeepLink` call, or before a hot restart): `{deepLink, method}`, answered once, else null.
                // From this call on a new link is forwarded to Dart as a method call (see [deliverDeferredDeepLink]).
                "getPendingDeferredDeepLink" -> {
                    val link = synchronized(linkLock) {
                        dartListening = true
                        pendingLink.also { pendingLink = null }
                    }
                    result.success(link?.let { linkMap(it.first, it.second) })
                }
                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            // A bridge failure must never crash the app: it is swallowed and, in debug mode, logged.
            if (debug) {
                try {
                    Log.w("SmartBee", "Flutter plugin: ${call.method} failed", t)
                } catch (ignored: Throwable) {
                    // Logging is best effort.
                }
            }
            try {
                result.success(if (call.method == "start") false else null)
            } catch (ignored: Throwable) {
                // The result was already sent.
            }
        }
    }

    private companion object {
        /** The Dart-side method that receives the deferred deep link as `{deepLink, method}` (see lib/smartbee_pixel.dart). */
        private const val DEFERRED_DEEP_LINK_METHOD = "onDeferredDeepLink"

        // The deferred deep link (spec/PROTOCOL.md 10.5), process-wide: the native SDK hands it out once, so the plugin
        // keeps it until Dart can take it. Dart announces itself with `getPendingDeferredDeepLink`; from then on a link
        // is forwarded as a method call, and waits again when Dart does not answer `true` (after a hot restart, say).
        private val linkLock = Any()
        private var linkWatched = false
        private var pendingLink: Pair<String, String>? = null
        private var dartListening = false

        /** The channel of the engine attached last; the forwarded call goes there. */
        private var linkChannel: MethodChannel? = null
        private val mainHandler = Handler(Looper.getMainLooper())

        private fun linkMap(deepLink: String, method: String): Map<String, String> = mapOf("deepLink" to deepLink, "method" to method)

        /** Remembers the channel and registers with the SDK once per process. */
        private fun watchDeferredDeepLink(channel: MethodChannel) {
            val register = synchronized(linkLock) {
                linkChannel = channel
                dartListening = false
                if (linkWatched) {
                    false
                } else {
                    linkWatched = true
                    true
                }
            }
            // Before SmartBee.init the registration waits in the SDK; the SDK calls back at most once per install, on the main thread.
            if (register) SmartBee.onDeferredDeepLink { deepLink, method -> deliverDeferredDeepLink(deepLink, method) }
        }

        private fun forgetChannel(channel: MethodChannel) {
            synchronized(linkLock) {
                if (linkChannel === channel) {
                    linkChannel = null
                    dartListening = false
                }
            }
        }

        /**
         * Forwards the link to Dart once Dart has asked for a pending one; otherwise, and when Dart does not answer
         * `true`, the link waits for the next `getPendingDeferredDeepLink`. Runs on the main thread (platform channels need it).
         */
        private fun deliverDeferredDeepLink(deepLink: String, method: String) {
            if (Looper.myLooper() != Looper.getMainLooper()) {
                mainHandler.post { deliverDeferredDeepLink(deepLink, method) }
                return
            }
            val channel: MethodChannel? = synchronized(linkLock) { if (dartListening) linkChannel else null }
            if (channel == null) {
                synchronized(linkLock) { pendingLink = Pair(deepLink, method) }
                return
            }
            fun keep() {
                synchronized(linkLock) {
                    pendingLink = Pair(deepLink, method)
                    dartListening = false
                }
            }
            try {
                channel.invokeMethod(DEFERRED_DEEP_LINK_METHOD, linkMap(deepLink, method), object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (result != true) keep()
                    }

                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                        keep()
                    }

                    override fun notImplemented() {
                        keep()
                    }
                })
            } catch (t: Throwable) {
                keep()
            }
        }
    }
}
