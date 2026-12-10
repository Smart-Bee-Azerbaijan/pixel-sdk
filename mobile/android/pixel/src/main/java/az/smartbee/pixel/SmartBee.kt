@file:JvmName("SmartBeeOptionsKt")

package az.smartbee.pixel

import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.net.TrafficStats
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import java.util.Collections
import java.util.UUID
import java.util.WeakHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Consent state for the two purposes the SDK distinguishes.
 *
 * @property analytics when `false` nothing is collected, stored or sent, and the queue and all identifiers are erased
 * @property ads when `false` events are still sent, but no advertising identifier (GAID) or click id leaves the device
 * and the server does not forward the events to advertising platforms
 */
public class SmartBeeConsent(public val analytics: Boolean, public val ads: Boolean) {
    override fun equals(other: Any?): Boolean = other is SmartBeeConsent && other.analytics == analytics && other.ads == ads

    override fun hashCode(): Int = (if (analytics) 2 else 0) + (if (ads) 1 else 0)

    override fun toString(): String = "SmartBeeConsent(analytics=$analytics, ads=$ads)"
}

/**
 * Options for [SmartBee.init]. Instances are immutable; create them with [Builder] (Java and Kotlin) or with the
 * [smartBeeOptions] function (Kotlin).
 *
 * ```
 * SmartBeeOptions options = new SmartBeeOptions.Builder()
 *     .consent(true, false)
 *     .debug(BuildConfig.DEBUG)
 *     .build();
 * ```
 *
 * @property consent consent stated by the app at start, or `null` when the app does not state it. When both this value
 * and a choice stored by an earlier [SmartBee.setConsent] exist, the more restrictive one wins for each purpose.
 * When neither exists, the `consent_default` of the key's remote configuration applies.
 * @property debug verbose logging to Logcat (tag `SmartBee`)
 * @property autoEvents `false` turns every automatic event off, regardless of the remote configuration
 * @property endpoint base URL of the collection server; only for tests or a first-party proxy
 * @property collectAdvertisingId `false` means the Google advertising id (GAID) is never read or sent
 */
public class SmartBeeOptions private constructor(
    public val consent: SmartBeeConsent?,
    public val debug: Boolean,
    public val autoEvents: Boolean,
    public val endpoint: String,
    public val collectAdvertisingId: Boolean,
    /** Örtük SDK-nın adı (`react-native`, `flutter`): yalnız örtüklərin daxili mexanizmidir, açıq API deyil. */
    @get:JvmSynthetic internal val wrapper: String?,
    @get:JvmSynthetic internal val wrapperVersion: String?,
) {
    /** Fluent builder of [SmartBeeOptions]. Every setter returns the builder itself; unset options keep their defaults. */
    public class Builder {
        private var consent: SmartBeeConsent? = null
        private var debug = false
        private var autoEvents = true
        private var endpoint: String? = null
        private var collectAdvertisingId = true
        private var wrapper: String? = null
        private var wrapperVersion: String? = null

        /** Consent stated by the app at start; `null` (the default) leaves it to the stored choice or the remote configuration. */
        public fun consent(value: SmartBeeConsent?): Builder {
            consent = value
            return this
        }

        /** Shorthand for `consent(SmartBeeConsent(analytics, ads))`. */
        public fun consent(analytics: Boolean, ads: Boolean): Builder {
            consent = SmartBeeConsent(analytics, ads)
            return this
        }

        /** Verbose logging to Logcat (tag `SmartBee`). Default `false`. */
        public fun debug(value: Boolean): Builder {
            debug = value
            return this
        }

        /** `false` turns every automatic event off. Default `true`. */
        public fun autoEvents(value: Boolean): Builder {
            autoEvents = value
            return this
        }

        /** Base URL of the collection server; `null` or an empty string selects the default (`https://c.cdnsb.net`). */
        public fun endpoint(value: String?): Builder {
            endpoint = value
            return this
        }

        /** `false` means the Google advertising id (GAID) is never read or sent. Default `true`. */
        public fun collectAdvertisingId(value: Boolean): Builder {
            collectAdvertisingId = value
            return this
        }

        /** Yalnız örtüklər (React Native, Flutter) üçün: toplunun `sdk.wrapper` / `sdk.wrapper_version` sahələri. */
        @JvmSynthetic
        internal fun wrapper(name: String?, version: String?): Builder {
            wrapper = name
            wrapperVersion = version
            return this
        }

        /** Creates the immutable options object. The builder can be reused afterwards. */
        public fun build(): SmartBeeOptions = SmartBeeOptions(
            consent,
            debug,
            autoEvents,
            endpoint?.takeIf { it.isNotEmpty() } ?: DEFAULT_ENDPOINT,
            collectAdvertisingId,
            Util.wrapperName(wrapper),
            Util.wrapperVersion(wrapperVersion),
        )
    }
}

/**
 * Kotlin shorthand for [SmartBeeOptions.Builder]:
 *
 * ```
 * SmartBee.init(this, "KEY", smartBeeOptions { consent(analytics = true, ads = false); debug(true) })
 * ```
 */
public fun smartBeeOptions(block: (SmartBeeOptions.Builder.() -> Unit)?): SmartBeeOptions {
    val builder = SmartBeeOptions.Builder()
    // Java-dan `SmartBeeOptionsKt.smartBeeOptions(null)` çağırışı istisna atmır: susmaya görə seçimlər qayıdır.
    block?.invoke(builder)
    return builder.build()
}

/**
 * Receives the deferred deep link of an install that the server attributed to a tracking-link click (Java-friendly form of
 * [SmartBee.onDeferredDeepLink]; see `spec/PROTOCOL.md` section 10.5).
 */
public fun interface DeferredDeepLinkListener {
    /**
     * Called once per install, on the main thread. The SDK does not open the link.
     *
     * @param deepLink the link of the tracking link (a path such as `/promo/summer`, an `https://` URL or an app-scheme
     * link), cleaned by the common URL rules
     * @param method how the install was matched to the click: `referrer` (deterministic, from the Play install referrer)
     * or `probabilistic` (IP, device and time window; it can be wrong)
     */
    public fun onDeferredDeepLink(deepLink: String, method: String)
}

/**
 * The public API of SmartBee Pixel.
 *
 * Every method may be called from any thread, returns immediately and never throws; a call from Java with a `null`
 * argument is ignored. Calls made before [init] are remembered (up to 100; consent changes and [reset] are never
 * dropped) and executed once the SDK has started. While the SDK is busy (for example during a slow request) at most
 * 100 [track] / [screen] calls wait: when more arrive the oldest waiting one is dropped; [identify], consent changes,
 * [reset], [flush] and [handleDeepLink] are never dropped.
 * In a multi-process app the SDK works in the main process only.
 */
public object SmartBee {
    private const val TAG = "SmartBee"
    private const val MAX_PENDING = 100

    /** Son Activity dayanandan sonra arxa fon sayılmaq üçün gözləmə: ekranlar arası keçid arxa fon deyil. */
    private const val BACKGROUND_DELAY_MS = 700L

    /** `handleDeepLink`-dən sonra bu müddətdə Activity-dən oxunan eyni ünvan təkrar sayılmır. */
    private const val MANUAL_LINK_WINDOW_MS = 5_000L

    /** İşçi axının şəbəkə trafiki bu teqlə qeyd olunur (StrictMode-un teqsiz soket xəbərdarlığı çıxmasın). */
    private const val TRAFFIC_TAG = 0x5342

    private const val KIND_CALL = 0
    private const val KIND_CONSENT = 1
    private const val KIND_RESET = 2
    private const val KIND_LIFECYCLE = 3
    private const val KIND_RESTRICT = 4
    private const val KIND_LISTENER = 5

    /**
     * `init` bitənə qədər gözləyən çağırış. `discard`: çağırış icra olunmadan atılırsa onun qoyduğu qadağaları götürür.
     * `denies` / `deniesAds`: razılıq çağırışı analitikanı / reklamı rədd edir.
     */
    private class Pending(val kind: Int, val denies: Boolean, val deniesAds: Boolean, val call: (Core) -> Unit, val discard: (() -> Unit)?)

    private val lock = Any()
    private var executor: ScheduledExecutorService? = null
    private var core: Core? = null
    private var lifecycle: Lifecycle? = null
    private val pending = ArrayList<Pending>()

    /** `pending` içindəki adi çağırışların sayı və limitə görə atılanların sayı. */
    private var pendingCalls = 0
    private var droppedCalls = 0

    /** Əsas olmayan prosesdə SDK işləmir və çağırışlar yığılmır. */
    private var disabled = false

    /** Çağıran axında dərhal qoyulan razılıq qadağaları: nüvə onları hər sorğudan əvvəl yoxlayır. */
    private val gate = ConsentGate()

    /** Çağıran axında diskə yazılan imtina nişanı: proses işçi axın razılığı bazaya yazmamış ölsə də imtina itmir. */
    private val tombstone = ConsentTombstone()

    /**
     * İşçi axının icra etməli olduğu çağırış. `droppable`: `track` / `screen` — növbə dolanda ən köhnəsi atılır;
     * qalanlar (`identify`, razılıq, `reset`, `flush`, keçid, həyat dövrü) heç vaxt atılmır.
     */
    private class Job(val droppable: Boolean, val call: (Core) -> Unit, val discard: (() -> Unit)?)

    /**
     * İşçi axın məşğul ikən (yavaş sorğu) gözləyən çağırışlar, gəliş sırası ilə. İçindəki `droppable` çağırışların sayı
     * ən çox [MAX_PENDING]-dir. Yalnız `jobLock` altında oxunur və yazılır.
     */
    private val jobLock = Any()
    private val jobs = java.util.ArrayDeque<Job>()
    private var jobsDroppable = 0

    /** İşçi axında [drain] artıq planlaşdırılıb və ya işləyir. */
    private var draining = false
    private val backlogDropped = AtomicInteger()

    private val idLock = Any()

    /** Sıfırdan böyükdürsə anonim ID-ni dəyişən çağırış (reset, razılığın geri alınması) hələ icra olunmayıb. */
    private var idHolds = 0

    @Volatile
    private var anonymousId: String? = null

    /** Tətbiq arxa fondadırsa vaxtaşırı göndəriş bazaya və şəbəkəyə toxunmur (batareya). */
    @Volatile
    private var inForeground = true

    /** Tətbiqin `handleDeepLink` ilə özü ötürdüyü son ünvan: eyni ünvan Activity-dən ikinci dəfə oxunmur. */
    @Volatile
    private var manualLink: String? = null

    @Volatile
    private var manualLinkAt = 0L

    /** Yalnız testlər üçün (refleksiya ilə dəyişdirilir): saxta nəqliyyat. Açıq və ya daxili API deyil. */
    private var transportFactory: (Boolean) -> Transport = { HttpTransport(it) }

    /** Yalnız testlər üçün (refleksiya ilə dəyişdirilir): saxta reklam ID-si mənbəyi. */
    private var adIdFactory: (Context) -> AdIdLookup? = { PlayAdId(it) }

    /** Yalnız testlər üçün (refleksiya ilə dəyişdirilir): saxta install referrer mənbəyi. */
    private var referrerFactory: (Context) -> ReferrerLookup? = { PlayReferrer(it) }

    /** Tətbiqin təxirə salınmış dərin keçid dinləyicisi; keçid əsas axına çatanda o andakı dinləyici çağırılır. */
    @Volatile
    private var deepLinkListener: DeferredDeepLinkListener? = null

    /** Version of this SDK (semantic versioning), as sent in `sdk.version` of every batch. */
    @JvmStatic
    public val sdkVersion: String
        get() = SDK_VERSION

    /**
     * Starts the SDK. Call it once, normally from `Application.onCreate`.
     *
     * A repeated call does not restart the SDK and does not change the key: it is logged, and only the stricter parts of
     * its options are applied (purposes set to `false` in `consent`, and `collectAdvertisingId = false`). If the first
     * start failed (for example the key is malformed) `init` may be called again.
     *
     * @param context any context; the application context is used
     * @param key the project key (`^[a-z0-9]{8,16}$`), the same for Android, iOS and web
     * @param options start options; `null` selects the defaults
     */
    @JvmStatic
    @JvmOverloads
    public fun init(context: Context?, key: String?, options: SmartBeeOptions? = null) {
        try {
            if (context == null || key == null) {
                Log.w(TAG, "init: context and key are required, SDK is disabled")
                return
            }
            val opts = options ?: SmartBeeOptions.Builder().build()
            var again = false
            synchronized(lock) {
                if (disabled) return
                if (executor != null) {
                    again = true
                } else {
                    if (!Util.KEY_RE.matches(key)) {
                        Log.w(TAG, "invalid source key, SDK is disabled")
                        return
                    }
                    val app = context.applicationContext ?: context
                    if (!Processes.isMain(app)) {
                        disabled = true
                        for (entry in pending) entry.discard?.invoke()
                        pending.clear()
                        pendingCalls = 0
                        Log.w(TAG, "not the main process, SDK is disabled here")
                        return
                    }
                    val exec = Executors.newSingleThreadScheduledExecutor { runnable ->
                        Thread({
                            // Teqsiz soket StrictMode-un `detectUntaggedSockets` qaydasını pozur (penaltyDeath tətbiqi öldürər).
                            try {
                                TrafficStats.setThreadStatsTag(TRAFFIC_TAG)
                            } catch (t: Throwable) {
                                // Teq qoyulmasa da SDK işləyir.
                            }
                            runnable.run()
                        }, "smartbee-pixel").apply { isDaemon = true; priority = Thread.MIN_PRIORITY + 1 }
                    }
                    // SDK gec başladıla bilər (məsələn React Native / Flutter-dən): tətbiq artıq ön plandadırsa
                    // onActivityStarted bir daha gəlməyəcək, ona görə vəziyyət indi oxunur.
                    val foreground = isForeground()
                    val application = app as? Application
                    // Həyat dövrü izlənə bilmirsə (Application deyil) vaxtaşırı göndəriş həmişə işləyir.
                    inForeground = foreground || application == null
                    val callbacks = application?.let { Lifecycle(it, foreground, opts.wrapper != null) }
                    callbacks?.attach()
                    lifecycle = callbacks
                    executor = exec
                    // Nişanın yeri indi məlumdur. Diskə yalnız `init`-dən əvvəl razılıq geri alınıbsa toxunulur.
                    tombstone.attach(ConsentFile(app))
                    val at = System.currentTimeMillis()
                    exec.execute { boot(exec, app, key, opts, foreground, callbacks, at) }
                }
            }
            if (again) {
                // Həmişə yazılır (yalnız sazlama rejimində yox): səssiz atılan seçimlər inteqrasiya xətasıdır.
                Log.w(TAG, "init was already called: the key and options of the first call stay in effect; only stricter consent and collectAdvertisingId=false from this call are applied")
                restrict(opts)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "init failed", t)
        }
    }

    /**
     * Records an event.
     *
     * @param name event name, `^[A-Za-z][A-Za-z0-9_]{0,63}$`; an invalid name drops the event
     * @param props event parameters (JSON-like values, at most 4 levels deep). Keys that look like personal or secret
     * data (e-mail, phone, password, token, card, …) are dropped and e-mail-like text inside string values is masked
     * @param eventId your own event id for de-duplication with server-side events (for example an order number);
     * an invalid id is replaced by a generated UUID
     */
    @JvmStatic
    @JvmOverloads
    public fun track(name: String?, props: Map<String, Any?>? = null, eventId: String? = null) {
        val at = System.currentTimeMillis()
        val copy = snapshot(props)
        post(droppable = true) { it.track(name, copy, eventId, at = at) }
    }

    /**
     * Identifies the user; later events carry `user_id`.
     *
     * A `userId` that looks like an e-mail address or a phone number is never sent or stored in clear: the SHA-256 of
     * its normalised form is used instead. E-mail and phone values in `traits` are sent only as `email_sha256` /
     * `phone_sha256`.
     */
    @JvmStatic
    @JvmOverloads
    public fun identify(userId: String?, traits: Map<String, Any?>? = null) {
        val at = System.currentTimeMillis()
        val copy = snapshot(traits)
        post { it.identify(userId, copy, at) }
    }

    /**
     * Records a screen view. The screen name is also attached to later events, and automatic screen names
     * (Activity class names) stop once this method has been called.
     */
    @JvmStatic
    @JvmOverloads
    public fun screen(name: String?, props: Map<String, Any?>? = null) {
        val at = System.currentTimeMillis()
        val copy = snapshot(props)
        post(droppable = true) { it.screen(name, copy, at = at) }
    }

    /**
     * Changes the consent and stores it for later launches.
     *
     * A withdrawal takes effect immediately, in the calling thread: no further request is sent for a withdrawn purpose,
     * even if the SDK is busy or has not finished starting. It is also recorded on disk right away (a file of a few
     * bytes, written in the calling thread), so it survives the death of the process before the SDK has stored it:
     * on the next launch the old queue is erased before anything is sent. With `analytics = false` the queue and all
     * identifiers are erased; with `ads = false` click ids and advertising fields are removed from the stored campaign
     * and from the events still waiting in the queue. This call replaces the consent passed to [init] for the rest of
     * the process.
     */
    @JvmStatic
    public fun setConsent(analytics: Boolean, ads: Boolean) {
        val value = (if (analytics) "1" else "0") + (if (ads) "1" else "0")
        val finish = hold(denyAnalytics = !analytics, denyAds = !ads, holdId = !analytics, newId = null, consent = value, mark = true)
        post(KIND_CONSENT, !analytics, !ads, { finish(null) }) {
            var done = false
            try {
                it.setConsent(analytics, ads)
                done = true
            } finally {
                finish(if (done) it else null)
            }
        }
    }

    /** Same as [setConsent] with two flags; a `null` argument is ignored. */
    @JvmStatic
    public fun setConsent(consent: SmartBeeConsent?) {
        if (consent == null) return
        setConsent(consent.analytics, consent.ads)
    }

    /**
     * Logout: forgets the user id, the stored campaign and click ids, the screen name and the event counter, and starts
     * a new anonymous id and session. [getAnonymousId] returns the new id right after this call.
     */
    @JvmStatic
    public fun reset() {
        val next = try {
            UUID.randomUUID().toString()
        } catch (t: Throwable) {
            null
        }
        val finish = hold(denyAnalytics = false, denyAds = false, holdId = true, newId = next)
        post(KIND_RESET, discard = { finish(null) }) {
            try {
                it.reset(next)
            } finally {
                finish(it)
            }
        }
    }

    /** Sends the queue now instead of waiting for the next periodic flush. */
    @JvmStatic
    public fun flush() {
        post { it.flush(force = true) }
    }

    /**
     * Reports a deep link that opened the app. A link that arrives with a new Activity is read automatically; call this
     * from `onNewIntent` (`SmartBee.handleDeepLink(intent.dataString)`) and for the launch link when the SDK is started
     * after the Activity was created. Only `http`, `https` and hierarchical app schemes (`myapp://…`) are accepted;
     * a URL longer than 8192 characters is ignored. Sensitive query parameters and secret-looking path segments are
     * removed before the URL is recorded.
     */
    @JvmStatic
    public fun handleDeepLink(url: String?) {
        if (url.isNullOrEmpty()) return
        val at = System.currentTimeMillis()
        if (url.length > Util.MAX_URL_LENGTH) {
            // Uzun ünvan saxlanmır və heç bir emaldan keçmir.
            post { it.note("deep link is longer than ${Util.MAX_URL_LENGTH} characters, ignored") }
            return
        }
        manualLink = url
        manualLinkAt = SystemClock.elapsedRealtime()
        post { it.onDeepLink(url, auto = false, at = at) }
    }

    /**
     * Registers the listener that receives the deferred deep link of a tracking-link install (`spec/PROTOCOL.md` 10.5).
     * When the first launch's `AppInstall` is matched by the server to a click on a tracking link, the link's deep link is
     * handed to the app here: `listener(deepLink, method)`, once per install, on the main thread. A listener registered
     * after the server answered (for example after a restart) is called right away; the value is deleted after delivery
     * and is never delivered twice, also across restarts and after [reset]. `null` removes the listener. The SDK does not
     * open the link; `method` is `referrer` (deterministic) or `probabilistic` (a guess by IP, device and time window).
     * From Java use [setDeferredDeepLinkListener].
     */
    @JvmStatic
    public fun onDeferredDeepLink(listener: ((deepLink: String, method: String) -> Unit)?) {
        setDeferredDeepLinkListener(listener?.let { call -> DeferredDeepLinkListener { deepLink, method -> call(deepLink, method) } })
    }

    /** Same as [onDeferredDeepLink] with a [DeferredDeepLinkListener] (Java); `null` removes the listener. */
    @JvmStatic
    public fun setDeferredDeepLinkListener(listener: DeferredDeepLinkListener?) {
        deepLinkListener = listener
        // Nüvəyə yalnız «dinləyici var / yoxdur» çatır: çağırış əsas axında o andakı dinləyiciyə gedir (bax [dispatchDeepLink]).
        val sink: ((String, String) -> Unit)? = if (listener == null) null else ::dispatchDeepLink
        post(KIND_LISTENER) { it.setDeferredDeepLinkListener(sink) }
    }

    /**
     * The SKAdNetwork conversion value of this install (`spec/PROTOCOL.md` 11.3): `fine` 0–63, `coarse` `"low"`, `"medium"`,
     * `"high"` or `null`, `lockWindow` `false` by default. SKAdNetwork is Apple's install-attribution framework and has no
     * Android counterpart, so here the method does nothing: it returns at once, creates no event, sends nothing, does not
     * enter the queue of calls made before [init] and does not check its arguments. It exists so that code shared with the
     * iOS SDK and the wrappers compiles and runs unchanged. From Java the overloads `updateConversionValue(fine)` and
     * `updateConversionValue(fine, coarse)` exist as well.
     */
    @JvmStatic
    @JvmOverloads
    @Suppress("UNUSED_PARAMETER")
    public fun updateConversionValue(fine: Int, coarse: String? = null, lockWindow: Boolean = false) {
        // Yalnız iOS (SKAdNetwork): Android-də nüvəyə çağırış getmir, hadisə yaranmır, jurnala da yazılmır.
    }

    /**
     * The current anonymous id, or `null` when the SDK has not started, analytics consent is missing or not known yet.
     * After [reset] the new id is returned immediately; after consent is withdrawn `null` is returned immediately and
     * the id created by a later grant becomes available asynchronously.
     */
    @JvmStatic
    public fun getAnonymousId(): String? = anonymousId

    // ---- Daxili -------------------------------------------------------------------------------

    private inline fun safe(block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            Log.w(TAG, "internal error", t)
        }
    }

    /**
     * Əsas axında (nüvə [Env.main] ilə göndərir): keçid o andakı dinləyiciyə verilir. Tətbiq dinləyicini keçid yolda ikən
     * götürübsə keçid itmir — nüvəyə geri qaytarılır və növbəti dinləyici alır (yenə bir dəfə).
     */
    private fun dispatchDeepLink(deepLink: String, method: String) {
        val listener = deepLinkListener
        if (listener != null) {
            listener.onDeferredDeepLink(deepLink, method)
        } else {
            post(KIND_LISTENER) { it.restoreDeferredDeepLink(deepLink, method) }
        }
    }

    /** Xəritə çağıran axında (məhdud ölçüdə) kopyalanır; kopyalama alınmırsa event parametrsiz gedir. */
    private fun snapshot(map: Map<String, Any?>?): Map<String, Any?>? = try {
        Util.snapshot(map)
    } catch (t: Throwable) {
        null
    }

    /**
     * Çağıran axında dərhal: razılıq qadağalarını qoyur, (`mark`) imtinanı diskdəki nişana yazır və (`holdId`)
     * keşlənmiş anonim ID-ni dəyişir. Qaytarılan funksiya çağırış nüvədə icra olunandan (nüvə ilə) və ya atılandan /
     * uğursuz olandan (null ilə) sonra qadağaları götürür; yalnız bir dəfə işləyir. Nişan yalnız nüvə çağırışı icra
     * edib razılığı bazaya yazandan sonra silinir.
     *
     * @param consent `setConsent`-in dəyəri (`10` kimi); təkrar `init`-in məhdudiyyəti üçün null
     */
    private fun hold(
        denyAnalytics: Boolean,
        denyAds: Boolean,
        holdId: Boolean,
        newId: String?,
        consent: String? = null,
        mark: Boolean = false,
    ): (Core?) -> Unit {
        gate.hold(denyAnalytics, denyAds)
        val marked = mark && try {
            tombstone.record(consent, erase = denyAnalytics, scrub = denyAds)
        } catch (t: Throwable) {
            false
        }
        if (holdId) {
            synchronized(idLock) {
                idHolds++
                // Razılıq yoxdursa (və ya SDK başlamayıbsa) ID onsuz da görünmür.
                anonymousId = if (newId != null && anonymousId != null) newId else null
            }
        }
        val done = AtomicBoolean()
        return { executed ->
            if (done.compareAndSet(false, true)) {
                gate.release(denyAnalytics, denyAds)
                if (holdId) synchronized(idLock) { idHolds-- }
                if (marked) tombstone.done(executed != null && executed.consentSaved)
            }
        }
    }

    /** Nüvənin anonim ID-sini açıq keşə yazır; ID-ni dəyişən çağırış hələ gözləyirsə keşə toxunmur. */
    private fun publishId(core: Core) {
        synchronized(idLock) {
            if (idHolds == 0) anonymousId = core.anonymousId
        }
    }

    /** Təkrar `init`-in sərtləşdirən seçimləri (bax [Core.restrict]). */
    private fun restrict(options: SmartBeeOptions) {
        val consent = options.consent
        if (consent == null && options.collectAdvertisingId) return
        val denyAnalytics = consent != null && !consent.analytics
        val denyAds = consent != null && !consent.ads
        // Məhdudiyyət özü saxlanmır (tətbiq onu hər açılışda `init` ilə bildirir), amma onun tələb etdiyi silinmə
        // nişana yazılır: proses ölsə köhnə növbə növbəti açılışda göndərilmir.
        val finish = hold(denyAnalytics, denyAds, holdId = denyAnalytics, newId = null, mark = denyAnalytics || denyAds)
        post(KIND_RESTRICT, denyAnalytics, denyAds, { finish(null) }) {
            var done = false
            try {
                it.restrict(consent, options.collectAdvertisingId)
                done = true
            } finally {
                finish(if (done) it else null)
            }
        }
    }

    /** İşçi axında: baza açılır, nüvə qurulur, gözləyən çağırışlar icra olunur, yalnız sonra şəbəkəyə çıxılır. */
    private fun boot(exec: ScheduledExecutorService, app: Context, key: String, options: SmartBeeOptions, foreground: Boolean, callbacks: Lifecycle?, at: Long) {
        var database: PixelDatabase? = null
        val created = try {
            database = PixelDatabase(app, tombstone)
            Core(key, options, SqliteStore(database), SqliteQueue(database), transportFactory(options.debug), AndroidEnv(app, exec, adIdFactory(app), referrerFactory(app)), gate, tombstone)
                .also { it.start() }
        } catch (t: Throwable) {
            Log.w(TAG, "init failed", t)
            safe { database?.close() }
            // Başlanğıc alınmadı: SDK ölü qalmır, tətbiq `init`-i yenidən çağıra bilər.
            synchronized(lock) {
                if (executor === exec) {
                    executor = null
                    core = null
                    if (lifecycle === callbacks) lifecycle = null
                }
            }
            safe { callbacks?.detach() }
            exec.shutdown()
            return
        }
        publishId(created)
        var dropped = 0
        val queued = synchronized(lock) {
            core = created
            dropped = droppedCalls
            droppedCalls = 0
            pendingCalls = 0
            ArrayList(pending).also { pending.clear() }
        }
        if (dropped > 0) safe { created.note("$dropped calls made before init were dropped (limit $MAX_PENDING)") }
        for (entry in queued) safe { entry.call(created) }
        publishId(created)
        safe {
            // Tətbiq bu arada arxa fona keçibsə AppOpen göndərilmir.
            if (foreground && callbacks?.left != true) created.onForeground(tracked = callbacks != null, at = at) else created.refreshConfig()
            publishId(created)
        }
        safe { schedule(exec, created) }
    }

    /** Gözləmə siyahısına əlavə edir. Yalnız `lock` altında çağırılır. */
    private fun addPending(entry: Pending) {
        if (entry.kind == KIND_CALL) {
            // Adi çağırışlar məhdud sayda saxlanır; atılanlar sayılır və başlanğıcda sazlama loquna yazılır.
            if (pendingCalls >= MAX_PENDING) {
                droppedCalls++
                return
            }
            pendingCalls++
            pending.add(entry)
            return
        }
        // Razılıq, reset və həyat dövrü çağırışları heç vaxt atılmır. Siyahı böyüməsin deyə ardıcıl gələn eyni növ
        // çağırışlardan yalnız sonuncusu qalır; razılığı (analitika və ya reklam) geri alan çağırış onu yenidən verən
        // çağırışla əvəz olunmur (aradakı silinmə itməsin).
        val last = pending.lastOrNull()
        val keepsWithdrawal = last != null && ((last.denies && !entry.denies) || (last.deniesAds && !entry.deniesAds))
        if (last != null && last.kind == entry.kind && entry.kind != KIND_RESTRICT && !keepsWithdrawal) {
            pending[pending.size - 1] = entry
            last.discard?.invoke()
            return
        }
        if (pending.size - pendingCalls >= MAX_PENDING && entry.kind != KIND_RESTRICT) {
            val index = pending.indexOfLast { it.kind == entry.kind }
            if (index >= 0) pending.removeAt(index).discard?.invoke()
        }
        pending.add(entry)
    }

    private fun post(
        kind: Int = KIND_CALL,
        denies: Boolean = false,
        deniesAds: Boolean = false,
        discard: (() -> Unit)? = null,
        droppable: Boolean = false,
        call: (Core) -> Unit,
    ) {
        try {
            val exec: ScheduledExecutorService?
            synchronized(lock) {
                if (disabled) {
                    discard?.invoke()
                    return
                }
                if (core == null) {
                    // init hələ bitməyib: çağırış yadda saxlanır.
                    addPending(Pending(kind, denies, deniesAds, call, discard))
                    return
                }
                exec = executor
            }
            if (exec == null) {
                discard?.invoke()
                return
            }
            // İşçi axın yavaş sorğuda ilişibsə onun növbəsi hədsiz böyüməməlidir: `track` / `screen` çağırışlarından ən
            // çoxu [MAX_PENDING] gözləyir və dolanda ən KÖHNƏSİ atılır (ən yeni vəziyyət qalır). `identify`, razılıq,
            // `reset`, `flush`, keçid və həyat dövrü çağırışları heç vaxt atılmır; sıra dəyişmir.
            var start = false
            synchronized(jobLock) {
                if (droppable) {
                    if (jobsDroppable >= MAX_PENDING) {
                        val iterator = jobs.iterator()
                        while (iterator.hasNext()) {
                            if (iterator.next().droppable) {
                                iterator.remove()
                                break
                            }
                        }
                        backlogDropped.incrementAndGet()
                    } else {
                        jobsDroppable++
                    }
                }
                jobs.addLast(Job(droppable, call, discard))
                if (!draining) {
                    draining = true
                    start = true
                }
            }
            if (start) {
                try {
                    exec.execute { drain() }
                } catch (t: Throwable) {
                    // İşçi axın bağlanıb: gözləyən çağırışlar icra olunmayacaq, qoyduqları qadağalar götürülür.
                    val lost = synchronized(jobLock) {
                        draining = false
                        jobsDroppable = 0
                        ArrayList(jobs).also { jobs.clear() }
                    }
                    for (job in lost) safe { job.discard?.invoke() }
                    Log.w(TAG, "call failed", t)
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "call failed", t)
            safe { discard?.invoke() }
        }
    }

    /** İşçi axında: gözləyən çağırışları gəliş sırası ilə, növbə boşalana qədər icra edir. */
    private fun drain() {
        try {
            while (true) {
                val job = synchronized(jobLock) {
                    val next = jobs.pollFirst()
                    if (next == null) draining = false else if (next.droppable) jobsDroppable--
                    next
                } ?: return
                safe {
                    core?.let {
                        val dropped = backlogDropped.getAndSet(0)
                        if (dropped > 0) it.note("$dropped track / screen calls made while the SDK was busy were dropped, oldest first (limit $MAX_PENDING)")
                        job.call(it)
                        publishId(it)
                    }
                }
            }
        } catch (t: Throwable) {
            synchronized(jobLock) { draining = false }
            throw t
        }
    }

    private fun schedule(exec: ScheduledExecutorService, core: Core) {
        val interval = core.flushIntervalMs
        exec.schedule({
            if (inForeground) safe { core.flush() }
            // Konfiq dəyişə bilər, ona görə növbəti fasilə hər dəfə yenidən oxunur.
            safe { schedule(exec, core) }
        }, interval, TimeUnit.MILLISECONDS)
    }

    /** Proses hazırda ön plandadırsa true. */
    private fun isForeground(): Boolean = try {
        val info = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(info)
        info.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    } catch (t: Throwable) {
        false
    }

    /** Yalnız testlər üçün (refleksiya ilə çağırılır): işçi axındakı bütün gözləyən işlər bitənə qədər gözləyir. */
    @Suppress("unused")
    private fun awaitIdle() {
        val exec = synchronized(lock) { executor } ?: return
        try {
            exec.submit {}.get(10, TimeUnit.SECONDS)
        } catch (t: Throwable) {
            // Başlanğıc alınmayıbsa axın artıq bağlanıb.
        }
    }

    /** Yalnız testlər üçün (refleksiya ilə çağırılır): SDK-nı başlamamış vəziyyətə qaytarır. */
    @Suppress("unused")
    private fun shutdown() {
        awaitIdle()
        synchronized(lock) {
            executor?.shutdownNow()
            executor = null
            core = null
            lifecycle?.detach()
            lifecycle = null
            pending.clear()
            pendingCalls = 0
            droppedCalls = 0
            disabled = false
        }
        gate.clear()
        tombstone.reset()
        synchronized(jobLock) {
            jobs.clear()
            jobsDroppable = 0
            draining = false
        }
        backlogDropped.set(0)
        synchronized(idLock) {
            idHolds = 0
            anonymousId = null
        }
        inForeground = true
        manualLink = null
        deepLinkListener = null
        transportFactory = { HttpTransport(it) }
        adIdFactory = { PlayAdId(it) }
        referrerFactory = { PlayReferrer(it) }
    }

    private class Lifecycle(
        private val application: Application,
        private var foreground: Boolean,
        private val wrapper: Boolean,
    ) : Application.ActivityLifecycleCallbacks {
        private val handler = Handler(Looper.getMainLooper())

        /**
         * Hazırda görünən (started) Activity-lər. SDK gec başladılıbsa əvvəldən görünən Activity ilk
         * `onResume` / `onPause` çağırışında buraya düşür, ona görə sayğac heç vaxt yanlış başlamır.
         */
        private val started: MutableSet<Activity> = Collections.newSetFromMap(WeakHashMap<Activity, Boolean>())

        /** Hər Activity-nin artıq nəzərə alınmış keçidi (yoxdursa boş mətn). */
        private val links = WeakHashMap<Activity, String>()

        /** Arxa fona keçid ən azı bir dəfə təsdiqlənibsə true. */
        @Volatile
        var left = false
            private set

        private val toBackground = Runnable {
            guard {
                if (started.isEmpty() && foreground) {
                    foreground = false
                    inForeground = false
                    left = true
                    post(KIND_LIFECYCLE) { it.onBackground() }
                }
            }
        }

        /** Həyat dövrü çağırışları tətbiqin əsas axınında gəlir: SDK-nın heç bir xətası oraya ötürülmür. */
        private inline fun guard(block: () -> Unit) {
            try {
                block()
            } catch (t: Throwable) {
                try {
                    Log.w(TAG, "lifecycle callback failed", t)
                } catch (ignored: Throwable) {
                    // Log da alınmırsa susulur.
                }
            }
        }

        fun attach() = application.registerActivityLifecycleCallbacks(this)

        fun detach() {
            application.unregisterActivityLifecycleCallbacks(this)
            handler.removeCallbacks(toBackground)
        }

        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = guard {
            // Fırlanma və ya sistemin bərpası: intent köhnədir, keçid artıq sayılıb.
            if (savedInstanceState != null) baseline(activity)
        }

        override fun onActivityStarted(activity: Activity) = guard {
            handler.removeCallbacks(toBackground)
            started.add(activity)
            inForeground = true
            if (!foreground) {
                foreground = true
                val at = System.currentTimeMillis()
                post(KIND_LIFECYCLE) { it.onForeground(at = at) }
            }
            deepLink(activity)
        }

        override fun onActivityResumed(activity: Activity) = guard {
            started.add(activity)
            baseline(activity)
            if (!wrapper) {
                val name = activity.javaClass.simpleName
                val at = System.currentTimeMillis()
                post(droppable = true) { it.screen(name, null, Core.ORIGIN_AUTO, at) }
            }
        }

        override fun onActivityPaused(activity: Activity) = guard {
            started.add(activity)
            baseline(activity)
        }

        override fun onActivityStopped(activity: Activity) = guard {
            started.remove(activity)
            baseline(activity)
            // Fırlanmada Activity dərhal yenidən yaranır: bu, arxa fona keçid deyil.
            if (!activity.isChangingConfigurations && started.isEmpty()) {
                handler.removeCallbacks(toBackground)
                handler.postDelayed(toBackground, BACKGROUND_DELAY_MS)
            }
        }

        /**
         * Activity-nin intent-indəki keçid. «Son tətbiqlər» siyahısından açılan Activity köhnə intent-i yenidən alır
         * (`FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY`): bu, yeni keçid deyil.
         */
        private fun link(activity: Activity): String = try {
            val intent = activity.intent
            if (intent == null || intent.action != Intent.ACTION_VIEW || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) {
                ""
            } else {
                intent.dataString.orEmpty()
            }
        } catch (t: Throwable) {
            ""
        }

        /** SDK-nın yaranmasını görmədiyi Activity-nin hazırkı intent-i yeni keçid sayılmır. */
        private fun baseline(activity: Activity) {
            if (wrapper || links.containsKey(activity)) return
            links[activity] = link(activity).take(Util.MAX_URL_LENGTH + 1)
        }

        /**
         * Keçid yalnız yeni yaranmış Activity-nin ilk `onStart`-ında və ya tətbiq `setIntent` ilə intent-i
         * dəyişəndən sonra sayılır. Örtüklərdə (React Native, Flutter) keçidi örtük özü ötürür.
         */
        private fun deepLink(activity: Activity) {
            if (wrapper) return
            // Həddən uzun ünvanın yalnız başlanğıcı (müqayisə üçün) saxlanır; özü heç bir emaldan keçmir.
            val url = link(activity).take(Util.MAX_URL_LENGTH + 1)
            val changed = links[activity] != url
            links[activity] = url
            if (!changed || url.isEmpty()) return
            if (url.length > Util.MAX_URL_LENGTH) {
                post { it.note("deep link is longer than ${Util.MAX_URL_LENGTH} characters, ignored") }
                return
            }
            if (url == manualLink && SystemClock.elapsedRealtime() - manualLinkAt < MANUAL_LINK_WINDOW_MS) {
                manualLink = null
                return
            }
            val at = System.currentTimeMillis()
            post { it.onDeepLink(url, auto = true, at = at) }
        }

        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
        override fun onActivityDestroyed(activity: Activity) {}
    }
}
