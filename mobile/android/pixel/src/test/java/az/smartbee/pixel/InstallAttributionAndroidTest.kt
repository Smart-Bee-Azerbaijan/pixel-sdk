package az.smartbee.pixel

import android.app.Application
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.ReferrerDetails
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.BufferedInputStream
import java.io.InputStream
import java.lang.reflect.InvocationTargetException
import java.net.InetAddress
import java.net.ServerSocket
import java.util.Collections
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

private const val SOURCE_KEY = "demo0andr1"
private const val CLICK = "abcd1234efgh5678"
private const val REFERRER = "sb_click=$CLICK&utm_source=newsletter&utm_medium=email&token=s3cr3tT0ken99"
private const val INSTALL_BODY =
    "{\"ok\":true,\"accepted\":1,\"install\":{\"click_id\":\"$CLICK\",\"method\":\"referrer\",\"deep_link\":\"/promo/summer\",\"campaign\":{\"utm_source\":\"newsletter\"}}}"

/**
 * Quraşdırma atribusiyasının Android qatı: Play kitabxanasının refleksiya və `Proxy` ilə çağırılması, oxumanın getdiyi
 * axın, təxirə salınmış dərin keçidin əsas axında çatdırılması. `com.android.installreferrer.api.*` burada test
 * mənbəyindəki əvəzdir.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class InstallAttributionAndroidTest {
    private class Posts : Transport {
        val bodies: MutableList<String> = Collections.synchronizedList(ArrayList<String>())

        /** Verilibsə AppInstall olan toplunun qəbul cavabının gövdəsi. */
        @Volatile
        var installBody: String? = null

        override fun post(url: String, json: String): HttpResult {
            bodies.add(json)
            return HttpResult(200, if (json.contains("\"AppInstall\"")) installBody else "{\"ok\":true}")
        }

        override fun get(url: String, etag: String?): HttpResult = HttpResult(200, "{\"enabled\":true}")

        fun batches(): List<JSONObject> = synchronized(bodies) { bodies.toList() }.map { JSONObject(it) }

        fun events(): List<JSONObject> = batches().flatMap { p ->
            p.getJSONArray("events").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
        }

        fun install(): JSONObject? = events().firstOrNull { it.optString("name") == "AppInstall" }
    }

    private val app: Application get() = ApplicationProvider.getApplicationContext()
    private val transport = Posts()
    private val granted = opts(consent = SmartBeeConsent(analytics = true, ads = true), debug = true)

    @Before
    fun setUp() {
        SmartBee.testShutdown()
        SmartBee.testTransport = { transport }
        SmartBee.testAdIds = { null }
        InstallReferrerClient.reset()
    }

    @After
    fun tearDown() {
        SmartBee.testShutdown()
        InstallReferrerClient.reset()
    }

    /** Əsas axındakı işləri və işçi axını bitirir. */
    private fun settle() {
        shadowOf(Looper.getMainLooper()).idle()
        SmartBee.testAwaitIdle()
    }

    /** Oxuma başqa axında gedir: şərt ödənənə qədər (ən çox 10 s) göndəriş və gözləmə təkrarlanır. */
    private fun <T : Any> await(what: String, condition: () -> T?): T {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            SmartBee.flush()
            settle()
            condition()?.let { return it }
            Thread.sleep(20)
        }
        throw AssertionError("$what gözlənilirdi")
    }

    private fun awaitInstall(): JSONObject = await("AppInstall") { transport.install() }

    // ---- Refleksiya -----------------------------------------------------------------------------

    @Test
    fun playReferrerReadsTheLibraryByReflection() {
        InstallReferrerClient.next = ReferrerDetails(REFERRER, 1_765_000_000L, 1_765_000_100L)
        val info = PlayReferrer(app).read()!!
        assertEquals(REFERRER, info.referrer)
        assertEquals(1_765_000_000L, info.clickAtSec)
        assertEquals(1_765_000_100L, info.installAtSec)
        assertEquals(1, InstallReferrerClient.connections)
        assertEquals(1, InstallReferrerClient.ended)

        // Geri çağırış başqa axından gələndə də (real kitabxana onu əsas axından verir).
        InstallReferrerClient.callbackDelayMs = 50
        assertEquals(REFERRER, PlayReferrer(app).read()!!.referrer)
        assertEquals(2, InstallReferrerClient.ended)
    }

    @Test
    fun playReferrerReturnsNothingWhenPlayAnswersWithAnErrorOrWithoutDetails() {
        // 2 = FEATURE_NOT_SUPPORTED.
        InstallReferrerClient.responseCode = 2
        assertNull(PlayReferrer(app).read())
        assertEquals(1, InstallReferrerClient.ended)

        InstallReferrerClient.responseCode = 0
        InstallReferrerClient.next = null
        assertNull(PlayReferrer(app).read())
        assertEquals(2, InstallReferrerClient.ended)
    }

    @Test
    fun playReferrerGivesUpAfterItsTimeoutAndClosesTheConnection() {
        InstallReferrerClient.callbackDelayMs = -1
        val started = System.nanoTime()
        assertNull(PlayReferrer(app, timeoutMs = 200).read())
        assertTrue(System.nanoTime() - started < TimeUnit.SECONDS.toNanos(5))
        assertEquals(1, InstallReferrerClient.ended)
    }

    @Test
    fun playReferrerFailureSurfacesAsAnExceptionThatTheCoreSwallows() {
        InstallReferrerClient.failDetails = true
        try {
            PlayReferrer(app).read()
            throw AssertionError("istisna gözlənilirdi")
        } catch (e: InvocationTargetException) {
            assertTrue(e.cause is android.os.RemoteException)
        }
        assertEquals(1, InstallReferrerClient.ended)

        SmartBee.init(app, SOURCE_KEY, granted)
        val install = awaitInstall()
        assertFalse(install.has("props"))
        assertNotNull(SmartBee.getAnonymousId())
    }

    // ---- Başdan-başa ----------------------------------------------------------------------------

    @Test
    fun appInstallCarriesThePlayReferrerReadOffTheMainThread() {
        InstallReferrerClient.next = ReferrerDetails(REFERRER, 1_765_000_000L, 1_765_000_100L)
        InstallReferrerClient.callbackDelayMs = 30
        SmartBee.init(app, SOURCE_KEY, granted)
        val props = awaitInstall().getJSONObject("props")
        assertEquals(CLICK, props.getString("click_id"))
        assertEquals("play", props.getString("referrer_source"))
        assertEquals("sb_click=$CLICK&utm_source=newsletter&utm_medium=email", props.getString("referrer"))
        assertEquals(Util.iso(1_765_000_000_000L), props.getString("referrer_click_at"))

        val thread = InstallReferrerClient.lastThread!!
        assertNotSame(Looper.getMainLooper().thread, thread)
        assertNotSame(Thread.currentThread(), thread)
        assertEquals("smartbee-pixel-io", thread.name)
        assertEquals(1, InstallReferrerClient.connections)
        assertEquals(1, InstallReferrerClient.ended)

        val batch = transport.batches().first { it.toString().contains("\"AppInstall\"") }
        val campaign = batch.getJSONObject("ctx").getJSONObject("campaign")
        assertEquals(CLICK, campaign.getString("sb_click"))
        assertEquals("newsletter", campaign.getString("utm_source"))
        for (body in transport.bodies) assertFalse(body.contains("s3cr3t"))
    }

    @Test
    fun deferredDeepLinkReachesTheListenerOnTheMainThreadOnce() {
        transport.installBody = INSTALL_BODY
        val got = Collections.synchronizedList(ArrayList<Triple<String, String, Thread>>())
        SmartBee.onDeferredDeepLink { deepLink, method -> got.add(Triple(deepLink, method, Thread.currentThread())) }
        SmartBee.init(app, SOURCE_KEY, granted)
        awaitInstall()
        await("dərin keçid") { got.firstOrNull() }
        assertEquals(1, got.size)
        assertEquals("/promo/summer", got[0].first)
        assertEquals("referrer", got[0].second)
        assertSame(Looper.getMainLooper().thread, got[0].third)

        // Təkrar qeydiyyat ikinci çağırış vermir.
        SmartBee.onDeferredDeepLink { deepLink, method -> got.add(Triple(deepLink, method, Thread.currentThread())) }
        settle()
        settle()
        assertEquals(1, got.size)
    }

    @Test
    fun listenerRegisteredAfterTheResponseIsCalledAndNullRemovesIt() {
        transport.installBody = INSTALL_BODY
        SmartBee.init(app, SOURCE_KEY, granted)
        awaitInstall()
        settle()

        val got = Collections.synchronizedList(ArrayList<String>())
        // Java forması.
        SmartBee.setDeferredDeepLinkListener(DeferredDeepLinkListener { deepLink, method -> got.add("$deepLink|$method") })
        await("dərin keçid") { got.firstOrNull() }
        assertEquals(listOf("/promo/summer|referrer"), got)

        SmartBee.setDeferredDeepLinkListener(null)
        SmartBee.onDeferredDeepLink { deepLink, method -> got.add("$deepLink|$method") }
        settle()
        settle()
        assertEquals(1, got.size)
    }

    @Test
    fun aListenerRemovedBeforeTheResponseLeavesTheLinkForTheNextOne() {
        transport.installBody = INSTALL_BODY
        SmartBee.onDeferredDeepLink { _, _ -> throw AssertionError("götürülmüş dinləyici çağırılmamalıdır") }
        SmartBee.onDeferredDeepLink(null)
        SmartBee.init(app, SOURCE_KEY, granted)
        awaitInstall()
        settle()

        val got = Collections.synchronizedList(ArrayList<Pair<String, String>>())
        SmartBee.onDeferredDeepLink { deepLink, method -> got.add(deepLink to method) }
        await("dərin keçid") { got.firstOrNull() }
        assertEquals(listOf("/promo/summer" to "referrer"), got)
    }

    @Test
    fun aListenerRemovedWhileTheLinkIsOnItsWayToTheMainThreadIsRestoredForTheNextOne() {
        transport.installBody = INSTALL_BODY
        val first = Collections.synchronizedList(ArrayList<String>())
        SmartBee.onDeferredDeepLink { deepLink, method -> first.add("$deepLink|$method") }
        SmartBee.init(app, SOURCE_KEY, granted)
        // Yalnız işçi axın işlədilir, əsas axın dayandırılmış qalır: AppInstall cavablanıb, nüvə keçidi bazadan silib
        // əsas axına göndərib, amma dinləyici hələ çağırılmayıb. (SDK-nın bazası testdən açılmır: ikinci bağlantı onu kilidləyir.)
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline && transport.install() == null) {
            SmartBee.flush()
            SmartBee.testAwaitIdle()
            Thread.sleep(20)
        }
        assertNotNull("AppInstall göndərilməli idi", transport.install())
        SmartBee.testAwaitIdle()
        assertTrue(first.isEmpty())

        // Dinləyici keçid yolda ikən götürülür; əsas axın indi işləyir: `dispatchDeepLink` dinləyici görmür və keçidi
        // nüvəyə geri qaytarır (`restoreDeferredDeepLink`); bərpa olmasaydı ikinci dinləyici heç nə almazdı.
        SmartBee.onDeferredDeepLink(null)
        settle()
        settle()
        assertTrue(first.isEmpty())

        val second = Collections.synchronizedList(ArrayList<String>())
        SmartBee.onDeferredDeepLink { deepLink, method -> second.add("$deepLink|$method") }
        await("bərpa olunmuş dərin keçid") { second.firstOrNull() }
        assertEquals(listOf("/promo/summer|referrer"), second)
        assertTrue(first.isEmpty())

        // Yenə bir dəfə: üçüncü dinləyici heç nə almır.
        SmartBee.onDeferredDeepLink { deepLink, method -> second.add("$deepLink|$method") }
        settle()
        settle()
        assertEquals(1, second.size)
    }

    // ---- Proxy dinləyicisi və bağlantının bağlanması ------------------------------------------

    @Test
    fun proxyListenerSurvivesDisconnectAndUnknownPrimitiveMethods() {
        InstallReferrerClient.next = ReferrerDetails(REFERRER, 1_765_000_000L, 1_765_000_100L)
        InstallReferrerClient.disconnectFirst = true
        InstallReferrerClient.callFutureMethods = true
        val info = PlayReferrer(app).read()!!
        assertEquals(REFERRER, info.referrer)
        assertEquals(false, InstallReferrerClient.futureBoolean)
        assertEquals(0L, InstallReferrerClient.futureLong)
        assertEquals(1, InstallReferrerClient.ended)
    }

    @Test
    fun startConnectionFailureStillClosesTheConnection() {
        InstallReferrerClient.failStart = true
        try {
            PlayReferrer(app).read()
            throw AssertionError("istisna gözlənilirdi")
        } catch (e: InvocationTargetException) {
            assertTrue(e.cause is SecurityException)
        }
        assertEquals(1, InstallReferrerClient.connections)
        assertEquals(1, InstallReferrerClient.ended)

        // Nüvə istisnanı udur: AppInstall referrer-siz gedir.
        SmartBee.init(app, SOURCE_KEY, granted)
        assertFalse(awaitInstall().has("props"))
    }

    // ---- Nəqliyyat: qəbul cavabının gövdəsi -----------------------------------------------------

    /** Lokal HTTP cavabçısı (bir bağlantı — bir sorğu): `mode` 204 boş gövdə, `big` 64 KB-dan böyük gövdə, `small` `install` gövdəsi. */
    private class MiniServer : Thread("mini-http") {
        private val socket = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        val mode = AtomicReference("204")
        val port: Int get() = socket.localPort

        init {
            isDaemon = true
        }

        override fun run() {
            while (!socket.isClosed) {
                val client = try {
                    socket.accept()
                } catch (e: Exception) {
                    return
                }
                client.use { c ->
                    val input = BufferedInputStream(c.getInputStream())
                    var length = 0
                    while (true) {
                        val line = readLine(input) ?: break
                        if (line.isEmpty()) break
                        if (line.startsWith("Content-Length:", ignoreCase = true)) length = line.substringAfter(':').trim().toInt()
                    }
                    val buffer = ByteArray(8192)
                    var remaining = length
                    while (remaining > 0) {
                        val n = input.read(buffer, 0, minOf(buffer.size, remaining))
                        if (n < 0) break
                        remaining -= n
                    }
                    val body: ByteArray? = when (mode.get()) {
                        "204" -> null
                        "big" -> ("{\"ok\":true,\"install\":{\"method\":\"referrer\",\"deep_link\":\"/x\",\"pad\":\"" + "p".repeat(HttpTransport.MAX_RESPONSE_BYTES) + "\"}}").toByteArray()
                        else -> INSTALL_BODY.toByteArray()
                    }
                    val head = StringBuilder("HTTP/1.1 ").append(if (body == null) "204 No Content" else "200 OK").append("\r\nConnection: close\r\n")
                    if (body != null) head.append("Content-Type: application/json\r\nContent-Length: ").append(body.size).append("\r\n")
                    head.append("\r\n")
                    val out = c.getOutputStream()
                    out.write(head.toString().toByteArray())
                    if (body != null) out.write(body)
                    out.flush()
                }
            }
        }

        private fun readLine(input: InputStream): String? {
            val line = StringBuilder()
            while (true) {
                val b = input.read()
                if (b < 0) return if (line.isEmpty()) null else line.toString()
                if (b == '\n'.code) return line.toString().trimEnd('\r')
                line.append(b.toChar())
            }
        }

        fun close() = socket.close()
    }

    @Test
    fun acceptedResponsesStayAcceptedWhateverTheirBody() {
        val server = MiniServer()
        server.start()
        try {
            val url = "http://127.0.0.1:${server.port}/v1/e"
            val http = HttpTransport(debug = true)

            val empty = http.post(url, "{}")
            assertEquals(204, empty.status)
            assertNull(empty.body)
            assertEquals(HttpResult.ACCEPTED, empty.verdict(1))

            server.mode.set("big")
            val big = http.post(url, "{}")
            assertEquals(200, big.status)
            assertNull("64 KB-dan böyük gövdə oxunmur", big.body)
            assertEquals(HttpResult.ACCEPTED, big.verdict(1))

            server.mode.set("small")
            val small = http.post(url, "{}")
            assertEquals(200, small.status)
            assertEquals(INSTALL_BODY, small.body)
            assertEquals(HttpResult.ACCEPTED, small.verdict(1))
        } finally {
            server.close()
        }
    }
}
