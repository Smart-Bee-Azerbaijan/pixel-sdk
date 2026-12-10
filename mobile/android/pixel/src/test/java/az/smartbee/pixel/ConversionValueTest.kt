package az.smartbee.pixel

import android.app.Application
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.lang.reflect.Modifier
import java.util.Collections
import java.util.concurrent.TimeUnit

private const val SOURCE = "demo0andr1"

/**
 * `SmartBee.updateConversionValue` (spec 11.3): SKAdNetwork yalnız iOS-dadır — Android-də metod mövcuddur və heç nə etmir:
 * hadisə yaratmır, şəbəkəyə çıxmır, `init`-dən əvvəlki növbəni tutmur və yanlış dəyərləri də istisnasız qəbul edir.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ConversionValueTest {
    private class Posts : Transport {
        val bodies: MutableList<String> = Collections.synchronizedList(ArrayList<String>())

        override fun post(url: String, json: String): HttpResult {
            bodies.add(json)
            return HttpResult(200)
        }

        override fun get(url: String, etag: String?): HttpResult = HttpResult(200, "{\"enabled\":true}")

        /** Göndərilən hadisələrin adları (avtomatik olanlar tipi ilə). */
        fun names(): List<String> = synchronized(bodies) { bodies.toList() }
            .flatMap { body -> JSONObject(body).getJSONArray("events").let { a -> (0 until a.length()).map { a.getJSONObject(it) } } }
            .map { if (it.getString("type") == "track") it.getString("name") else it.getString("type") }
    }

    private val app: Application get() = ApplicationProvider.getApplicationContext()
    private val transport = Posts()

    @Before
    fun setUp() {
        SmartBee.testShutdown()
        SmartBee.testTransport = { transport }
        SmartBee.testAdIds = { null }
    }

    @After
    fun tearDown() {
        SmartBee.testShutdown()
    }

    private fun settle() {
        shadowOf(Looper.getMainLooper()).idleFor(2_000, TimeUnit.MILLISECONDS)
        SmartBee.testAwaitIdle()
    }

    @Test
    fun doesNothingAcceptsAnyValueAndSendsNothing() {
        // init-dən əvvəl, gözləyən çağırış limitindən (100) çox: no-op növbəyə düşmür, sonrakı track itmir.
        repeat(150) { SmartBee.updateConversionValue(it) }
        SmartBee.updateConversionValue(20)
        SmartBee.updateConversionValue(20, "high")
        SmartBee.updateConversionValue(20, "high", true)
        SmartBee.updateConversionValue(-1, "bogus", true)
        SmartBee.updateConversionValue(Int.MAX_VALUE, "", lockWindow = false)
        SmartBee.updateConversionValue(Int.MIN_VALUE, null, lockWindow = true)
        SmartBee.track("Lead")

        // Avtomatik hadisələr söndürülüb: göndərilən yeganə şey yuxarıdakı track olmalıdır.
        SmartBee.init(app, SOURCE, opts(consent = SmartBeeConsent(analytics = true, ads = true), autoEvents = false, debug = true))
        SmartBee.updateConversionValue(63, "low")
        SmartBee.updateConversionValue(0)
        settle()
        SmartBee.flush()
        SmartBee.testAwaitIdle()

        assertNotNull(SmartBee.getAnonymousId())
        assertEquals(listOf("Lead"), transport.names())
    }

    /** Java-dan: `@JvmStatic` + `@JvmOverloads` — üç statik forma, hamısı `void`, null `coarse` ilə də istisnasız. */
    @Test
    fun hasStaticJavaOverloads() {
        val cls = SmartBee::class.java
        val one = cls.getMethod("updateConversionValue", Int::class.java)
        val two = cls.getMethod("updateConversionValue", Int::class.java, String::class.java)
        val three = cls.getMethod("updateConversionValue", Int::class.java, String::class.java, Boolean::class.java)
        for (method in listOf(one, two, three)) {
            assertTrue(method.toString(), Modifier.isStatic(method.modifiers))
            assertEquals(Void.TYPE, method.returnType)
        }
        one.invoke(null, 20)
        two.invoke(null, 20, null)
        three.invoke(null, 20, null, true)
        three.invoke(null, -5, "bogus", false)
    }
}
