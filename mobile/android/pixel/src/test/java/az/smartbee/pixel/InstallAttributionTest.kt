package az.smartbee.pixel

import com.networknt.schema.InputFormat
import com.networknt.schema.JsonSchemaFactory
import com.networknt.schema.SpecVersion
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

private const val CLICK = "abcd1234efgh5678"

/** Real uzunluqda Google klik ID-si. */
private const val GCLID = "Cj0KCQiAo5u6BhDJARIsAAVoDWtP5hq8sYQ9xk2m"
private const val REFERRER = "sb_click=$CLICK&utm_source=newsletter&utm_medium=email&utm_campaign=summer%20sale&gclid=$GCLID&token=s3cr3tT0ken99"
private const val CLICK_AT = 1_765_000_000L
private const val INSTALL_AT = 1_765_000_100L

/**
 * Quraşdırma atribusiyası (PROTOCOL.md 10): Play install referrer AppInstall-da və ilk toxunuş kampaniyasında, serverin
 * `install` cavabı və təxirə salınmış dərin keçidin bir dəfəlik çatdırılması.
 */
class InstallAttributionTest {
    private val schema = JsonSchemaFactory.getInstance(SpecVersion.VersionFlag.V202012)
        .getSchema(File(System.getProperty("spec.dir") ?: error("spec.dir is not set"), "schema/batch.v1.schema.json").readText())

    private val granted = opts(consent = SmartBeeConsent(analytics = true, ads = true), debug = true)
    private val noAds = opts(consent = SmartBeeConsent(analytics = true, ads = false), debug = true)

    /** Oxuma cəhdlərini sayan saxta mənbə. */
    private class Lookup(var result: () -> ReferrerInfo?) : ReferrerLookup {
        var reads = 0
        override fun read(): ReferrerInfo? {
            reads++
            return result()
        }
    }

    private fun newRig(
        options: SmartBeeOptions = granted,
        fresh: Boolean = false,
        referrer: String? = REFERRER,
        clickAt: Long = CLICK_AT,
        installAt: Long = INSTALL_AT,
    ): Pair<Rig, Lookup> {
        val rig = Rig(options, fresh)
        val lookup = Lookup { ReferrerInfo(referrer, clickAt, installAt) }
        rig.env.referrer = lookup
        return rig to lookup
    }

    private fun assertValid(batch: JSONObject) {
        val errors = schema.validate(batch.toString(), InputFormat.JSON)
        assertTrue("schema errors: $errors", errors.isEmpty())
    }

    private fun namesOf(batch: JSONObject): List<String> =
        batch.getJSONArray("events").let { a -> (0 until a.length()).map { a.getJSONObject(it).optString("name") } }

    private fun installEvent(rig: Rig): JSONObject = rig.transport.events.first { it.optString("name") == "AppInstall" }

    private fun installProps(rig: Rig): JSONObject? = installEvent(rig).optJSONObject("props")

    private fun ctxFor(rig: Rig, name: String): JSONObject = rig.transport.posts.last { namesOf(it).contains(name) }.getJSONObject("ctx")

    private fun storedCampaign(rig: Rig): JSONObject? = rig.store.get(Core.K_CAMPAIGN)?.let { JSONObject(it) }

    private fun JSONObject.asMap(): Map<String, Any?> = keySet().associateWith { opt(it) }

    /** Serverin qəbul cavabı: `install` obyekti ilə (PROTOCOL.md 10.5). */
    private fun installBody(deepLink: Any? = "/promo/summer", method: Any? = "referrer", campaign: JSONObject? = null, clickId: String? = CLICK): String {
        val install = JSONObject()
        clickId?.let { install.put("click_id", it) }
        method?.let { install.put("method", it) }
        deepLink?.let { install.put("deep_link", it) }
        campaign?.let { install.put("campaign", it) }
        return JSONObject().put("ok", true).put("accepted", 1).put("install", install).toString()
    }

    /** AppInstall olan topluya `body`, qalanlara adi `ok` cavabı. */
    private fun respondWithInstall(rig: Rig, body: String) {
        rig.transport.postBody = { batch -> if (namesOf(batch).contains("AppInstall")) body else "{\"ok\":true,\"accepted\":1}" }
    }

    private fun listen(core: Core): MutableList<Pair<String, String>> {
        val got = ArrayList<Pair<String, String>>()
        core.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        return got
    }

    // ---- Referrer: AppInstall xüsusiyyətləri --------------------------------------------------

    @Test
    fun appInstallCarriesTheCleanedReferrerAndTheClickId() {
        val (rig, lookup) = newRig()
        val core = rig.core()
        core.flush(force = true)

        assertEquals(1, lookup.reads)
        assertEquals(listOf("SessionStart", "AppInstall"), rig.transport.names)
        val props = installProps(rig)!!
        assertEquals(setOf("referrer", "referrer_click_at", "referrer_install_at", "referrer_source", "click_id"), props.keySet())
        // Query qaydaları: həssas `token` silinir, utm və (reklam razılığı ilə) gclid olduğu kimi qalır.
        assertEquals("sb_click=$CLICK&utm_source=newsletter&utm_medium=email&utm_campaign=summer%20sale&gclid=$GCLID", props.getString("referrer"))
        assertEquals(CLICK, props.getString("click_id"))
        assertEquals("play", props.getString("referrer_source"))
        assertEquals(Util.iso(CLICK_AT * 1000), props.getString("referrer_click_at"))
        assertEquals(Util.iso(INSTALL_AT * 1000), props.getString("referrer_install_at"))
        assertEquals("auto", installEvent(rig).getString("origin"))
        for (post in rig.transport.posts) assertValid(post)
        assertEquals("1", rig.store.get(Core.K_REFERRER_READ))
        // Xam referrer (sirr parametri ilə) diskə yazılmır.
        for ((k, v) in rig.store.map) assertFalse("$k=$v", v.contains("s3cr3t") || v.contains(REFERRER))
        for (row in rig.queue.rows) assertFalse(row.ctx.contains("s3cr3t"))
    }

    @Test
    fun timestampsAreAbsentWhenTheApiReportsZeroOrNonsense() {
        val (rig, _) = newRig(clickAt = 0, installAt = 0)
        rig.core().flush(force = true)
        val props = installProps(rig)!!
        assertFalse(props.has("referrer_click_at"))
        assertFalse(props.has("referrer_install_at"))
        assertEquals("play", props.getString("referrer_source"))

        val (odd, _) = newRig(clickAt = -5, installAt = Long.MAX_VALUE / 2)
        odd.core().flush(force = true)
        assertFalse(installProps(odd)!!.has("referrer_click_at"))
        assertFalse(installProps(odd)!!.has("referrer_install_at"))
    }

    @Test
    fun clickIdMustBeSixteenLowercaseLettersAndDigits() {
        for (bad in listOf("ABCD1234EFGH5678", "abcd1234efgh567", "abcd1234efgh56789", "abcd-1234-efgh-5")) {
            val (rig, _) = newRig(referrer = "sb_click=$bad&utm_source=x")
            rig.core().flush(force = true)
            val props = installProps(rig)!!
            assertFalse(bad, props.has("click_id"))
            assertEquals("play", props.getString("referrer_source"))
            assertEquals(mapOf("utm_source" to "x"), storedCampaign(rig)!!.asMap())
        }
        assertEquals(CLICK, Util.referrerClickId("utm_source=x&sb_click=$CLICK"))
        assertEquals(CLICK, Util.referrerClickId("sb_click=zzzz0000zzzz0000&sb_click=$CLICK"))
        assertEquals(CLICK, Util.referrerClickId("sb%5Fclick=$CLICK&utm_source=x"))
        assertEquals(CLICK, Util.referrerClickId("sb_click=$CLICK#frag"))
        // Play açmayıbsa (bir bütöv kodlanmış dəyər) cüt yoxdur.
        assertNull(Util.referrerClickId("sb_click%3D$CLICK%26utm_source%3Dx"))
        assertNull(Util.referrerClickId("utm_source=x"))
        assertNull(Util.referrerClickId("sb_click=%ZZ"))
    }

    @Test
    fun cleanReferrerFollowsTheQueryStringRules() {
        assertEquals("sb_click=$CLICK&utm_source=a", Util.cleanReferrer("sb_click=$CLICK&utm_source=a&token=abc12345"))
        assertEquals("sb_click=$CLICK&utm_source=a", Util.cleanReferrer("sb_click=$CLICK&utm_source=a&gclid=$GCLID", ads = false))
        assertEquals("sb_click=$CLICK&utm_source=a&gclid=$GCLID", Util.cleanReferrer("sb_click=$CLICK&utm_source=a&gclid=$GCLID", ads = true))
        assertEquals("utm_source=a", Util.cleanReferrer("utm_source=a&utm_medium=b", extraStrip = setOf("utm_medium")))
        assertEquals("utm_source=google-play&utm_medium=organic", Util.cleanReferrer("utm_source=google-play&utm_medium=organic"))
        assertEquals(Util.MAX_REFERRER, Util.cleanReferrer("utm_content=" + "x".repeat(5000)).length)
        assertEquals("", Util.cleanReferrer("password=hunter2x"))
    }

    @Test
    fun referrerPropIsCappedAt1024CharactersWhileTheClickIdComesFromTheRawString() {
        val long = "utm_source=a&utm_content=" + "x".repeat(3000) + "&sb_click=$CLICK"
        val (rig, _) = newRig(referrer = long)
        rig.core().flush(force = true)
        val props = installProps(rig)!!
        assertEquals(Util.MAX_REFERRER, props.getString("referrer").length)
        assertEquals(CLICK, props.getString("click_id"))
        val stored = storedCampaign(rig)!!
        assertEquals(Util.MAX_CAMPAIGN_VALUE, stored.getString("utm_content").length)
        assertEquals(CLICK, stored.getString("sb_click"))
        for (post in rig.transport.posts) assertValid(post)
    }

    // ---- Referrer: ilk toxunuş kampaniyası ----------------------------------------------------

    @Test
    fun referrerBecomesTheFirstTouchCampaignWithSbClick() {
        val (rig, _) = newRig()
        val core = rig.core()
        core.flush(force = true)

        val stored = storedCampaign(rig)!!
        assertEquals(
            mapOf("utm_source" to "newsletter", "utm_medium" to "email", "utm_campaign" to "summer sale", "gclid" to GCLID, "sb_click" to CLICK),
            stored.asMap(),
        )
        assertEquals(rig.env.time.toString(), rig.store.get(Core.K_CAMPAIGN_AT))
        // AppInstall-ın öz konteksti də kampaniyanı daşıyır.
        val ctx = ctxFor(rig, "AppInstall").getJSONObject("campaign")
        assertEquals(CLICK, ctx.getString("sb_click"))
        assertEquals(GCLID, ctx.getString("gclid"))
        assertEquals("newsletter", ctx.getString("utm_source"))
        // Sonra açılan dərin keçid onu həmişəki kimi əvəz edir (son toxunuş).
        core.onDeepLink("https://shop.az/p?utm_source=push")
        assertEquals(mapOf("utm_source" to "push"), storedCampaign(rig)!!.asMap())
    }

    @Test
    fun anExistingCampaignIsNotReplacedByTheReferrerButAnExpiredOneIs() {
        val (rig, _) = newRig()
        rig.store.put(Core.K_CAMPAIGN, "{\"utm_source\":\"earlier\"}")
        rig.store.put(Core.K_CAMPAIGN_AT, rig.env.time.toString())
        rig.core().flush(force = true)
        assertEquals(mapOf("utm_source" to "earlier"), storedCampaign(rig)!!.asMap())
        // AppInstall yenə referrer-i və click_id-ni daşıyır.
        assertEquals(CLICK, installProps(rig)!!.getString("click_id"))

        val (expired, _) = newRig()
        expired.store.put(Core.K_CAMPAIGN, "{\"utm_source\":\"old\"}")
        expired.store.put(Core.K_CAMPAIGN_AT, (expired.env.time - Core.CAMPAIGN_TTL_MS - 1).toString())
        expired.core().flush(force = true)
        assertEquals("newsletter", storedCampaign(expired)!!.getString("utm_source"))
        assertEquals(CLICK, storedCampaign(expired)!!.getString("sb_click"))
    }

    @Test
    fun sbClickSurvivesTheAdsConsentScrubWhilePlatformClickIdsDoNot() {
        val (rig, _) = newRig()
        val core = rig.core()
        core.track("Early", null, null)
        core.setConsent(true, false)

        val stored = storedCampaign(rig)!!
        assertEquals(mapOf("utm_source" to "newsletter", "utm_medium" to "email", "utm_campaign" to "summer sale", "sb_click" to CLICK), stored.asMap())
        // Növbədəki AppInstall da yerində təmizlənib: referrer-də gclid yoxdur, click_id və sb_click qalır.
        val queued = rig.queue.rows.map { JSONObject(it.payload) }.first { it.optString("name") == "AppInstall" }
        val props = queued.getJSONObject("props")
        assertEquals(CLICK, props.getString("click_id"))
        assertEquals("sb_click=$CLICK&utm_source=newsletter&utm_medium=email&utm_campaign=summer%20sale", props.getString("referrer"))
        assertEquals("play", props.getString("referrer_source"))
        assertEquals(Util.iso(CLICK_AT * 1000), props.getString("referrer_click_at"))
        for (row in rig.queue.rows) assertFalse(row.ctx, row.ctx.contains(GCLID))
        for ((k, v) in rig.store.map) assertFalse("$k=$v", v.contains(GCLID))

        core.flush(force = true)
        for (post in rig.transport.posts) {
            assertFalse(post.toString().contains(GCLID))
            assertValid(post)
        }
        val ctx = ctxFor(rig, "AppInstall").getJSONObject("campaign")
        assertEquals(CLICK, ctx.getString("sb_click"))
        assertFalse(ctx.has("gclid"))
        assertFalse(ctxFor(rig, "AppInstall").getJSONObject("consent").getBoolean("ads"))

        // Analitika rədd ediləndə kampaniya (sb_click ilə birlikdə) silinir.
        core.setConsent(false, false)
        assertNull(rig.store.get(Core.K_CAMPAIGN))
    }

    @Test
    fun withoutAdsConsentPlatformClickIdsNeverReachTheReferrerPropOrDisk() {
        val (rig, _) = newRig(noAds)
        rig.core().flush(force = true)
        val props = installProps(rig)!!
        assertEquals("sb_click=$CLICK&utm_source=newsletter&utm_medium=email&utm_campaign=summer%20sale", props.getString("referrer"))
        assertEquals(CLICK, props.getString("click_id"))
        assertEquals(setOf("utm_source", "utm_medium", "utm_campaign", "sb_click"), storedCampaign(rig)!!.keySet())
        for ((k, v) in rig.store.map) assertFalse("$k=$v", v.contains(GCLID))
        for (body in rig.transport.bodies) assertFalse(body.contains(GCLID))
        for (post in rig.transport.posts) assertValid(post)
    }

    @Test
    fun oversizedReferrerCampaignIsDroppedByTheContextLimit() {
        // sb_click əvvəldə: xam sətir 8192 simvoldan uzundur və kəsilir, click_id isə xam sətirdən oxunur.
        val referrer = "sb_click=$CLICK&" + (Util.CAMPAIGN + Util.CLICK_IDS).joinToString("&") { it + "=" + "😀".repeat(256) }
        val (rig, _) = newRig(referrer = referrer)
        val core = rig.core()
        assertTrue(rig.env.logs.toString(), rig.env.logs.any { it.contains("campaign too large") })
        assertNull(rig.store.get(Core.K_CAMPAIGN))
        assertTrue(rig.queue.rows.isNotEmpty())
        for (row in rig.queue.rows) assertTrue(Util.utf8Size(row.ctx) <= Core.MAX_CTX_BYTES)
        core.flush(force = true)
        for (post in rig.transport.posts) {
            assertFalse(post.getJSONObject("ctx").has("campaign"))
            assertTrue(Util.utf8Size(post.getJSONObject("ctx").toString()) <= Core.MAX_CTX_BYTES)
            assertValid(post)
        }
        assertEquals(CLICK, installProps(rig)!!.getString("click_id"))
        // 1024-ə kəsilir; surroqat cütü ortadan bölünmür (bir vahid az ola bilər).
        assertTrue(installProps(rig)!!.getString("referrer").length in (Util.MAX_REFERRER - 1)..Util.MAX_REFERRER)
    }

    // ---- 5 saniyə həddi, kitabxana yoxdur, bir dəfə oxuma ------------------------------------

    @Test
    fun appInstallWaitsForTheReferrerAndCarriesItWhenItArrives() {
        val (rig, lookup) = newRig()
        rig.env.deferOffload = true
        val core = rig.core()
        core.onForeground()
        core.flush(force = true)

        // Oxuma davam edir: AppInstall hələ yazılmayıb, versiya da qeyd olunmayıb; hədd planlaşdırılıb.
        assertTrue(rig.transport.names.contains("AppOpen"))
        assertFalse(rig.transport.names.contains("AppInstall"))
        assertNull(rig.store.get(Core.K_APP_VERSION))
        assertEquals(listOf(Core.REFERRER_WAIT_MS), rig.env.scheduled.map { it.first })
        assertEquals(1, rig.env.offloaded.size)

        rig.env.runOffloaded()
        assertEquals(1, lookup.reads)
        assertNotNull(rig.store.get(Core.K_APP_VERSION))
        core.flush(force = true)
        assertEquals(1, rig.transport.names.count { it == "AppInstall" })
        assertEquals(CLICK, installProps(rig)!!.getString("click_id"))
        assertEquals(CLICK, ctxFor(rig, "AppInstall").getJSONObject("campaign").getString("sb_click"))

        // Hədd sonra dolsa da heç nə dəyişmir.
        for ((_, work) in rig.env.scheduled) work()
        core.onForeground()
        core.flush(force = true)
        assertEquals(1, rig.transport.names.count { it == "AppInstall" })
        assertEquals(1, lookup.reads)
    }

    @Test
    fun appInstallGoesWithoutTheReferrerWhenTheCapIsReached() {
        val (rig, _) = newRig()
        rig.env.deferOffload = true
        val core = rig.core()
        val (delay, timeout) = rig.env.scheduled.single()
        assertEquals(Core.REFERRER_WAIT_MS, delay)
        rig.env.time += delay
        timeout()
        assertTrue(rig.env.logs.toString(), rig.env.logs.any { it.contains("did not arrive") })
        core.flush(force = true)
        assertFalse(installEvent(rig).has("props"))
        assertNull(rig.store.get(Core.K_CAMPAIGN))
        assertNull(rig.store.get(Core.K_REFERRER_READ))

        // Gec gələn nəticə: ikinci AppInstall yoxdur, kampaniya ilk toxunuş kimi saxlanır, nişan yazılır.
        rig.env.runOffloaded()
        core.flush(force = true)
        assertEquals(1, rig.transport.names.count { it == "AppInstall" })
        assertEquals(CLICK, storedCampaign(rig)!!.getString("sb_click"))
        assertEquals("1", rig.store.get(Core.K_REFERRER_READ))
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(CLICK, ctxFor(rig, "Lead").getJSONObject("campaign").getString("sb_click"))
    }

    @Test
    fun withoutTheLibraryAppInstallIsSentAtOnceWithoutReferrerProps() {
        val rig = Rig(granted)
        rig.core().flush(force = true)
        assertEquals(listOf("SessionStart", "AppInstall"), rig.transport.names)
        assertFalse(installEvent(rig).has("props"))
        assertTrue(rig.env.scheduled.isEmpty())
        assertNull(rig.store.get(Core.K_REFERRER_READ))
        assertNull(rig.store.get(Core.K_CAMPAIGN))
    }

    @Test
    fun referrerFailuresAndEmptyAnswersAreSwallowed() {
        val failing = Rig(granted)
        failing.env.referrer = ReferrerLookup { throw IllegalStateException("Play is down") }
        failing.core().flush(force = true)
        assertEquals(listOf("SessionStart", "AppInstall"), failing.transport.names)
        assertFalse(installEvent(failing).has("props"))
        assertEquals("1", failing.store.get(Core.K_REFERRER_READ))

        val empty = Rig(granted)
        empty.env.referrer = ReferrerLookup { ReferrerInfo("", 0, 0) }
        empty.core().flush(force = true)
        assertFalse(installEvent(empty).has("props"))

        val nothing = Rig(granted)
        nothing.env.referrer = ReferrerLookup { null }
        nothing.core().flush(force = true)
        assertFalse(installEvent(nothing).has("props"))
        assertNull(nothing.store.get(Core.K_CAMPAIGN))
    }

    @Test
    fun referrerIsReadOncePerInstall() {
        val (rig, lookup) = newRig()
        rig.core().flush(force = true)
        assertEquals(1, lookup.reads)

        // Yenidən başlama: nə oxuma, nə AppInstall.
        rig.transport.posts.clear()
        rig.core().flush(force = true)
        assertEquals(1, lookup.reads)
        assertFalse(rig.transport.names.contains("AppInstall"))

        // Nişan var, amma AppInstall yazılmayıb (nadir hal): yenidən oxunmur, AppInstall referrer-siz gedir.
        val (other, otherLookup) = newRig()
        other.store.put(Core.K_REFERRER_READ, "1")
        other.core().flush(force = true)
        assertEquals(0, otherLookup.reads)
        assertFalse(installEvent(other).has("props"))

        // Köhnə istifadəçi (SDK yeniləmə ilə gəlib): nə AppInstall, nə oxuma.
        val (old, oldLookup) = newRig()
        old.env.firstInstall = false
        old.core().flush(force = true)
        assertEquals(0, oldLookup.reads)
        assertFalse(old.transport.names.contains("AppInstall"))

        // Avtomatik eventlər söndürülüb: oxunmur.
        val (off, offLookup) = newRig(opts(consent = SmartBeeConsent(true, true), autoEvents = false))
        off.core().flush(force = true)
        assertEquals(0, offLookup.reads)
    }

    @Test
    fun processDeathDuringTheWaitDoesNotLoseAppInstall() {
        val (rig, _) = newRig()
        rig.env.deferOffload = true
        rig.core().flush(force = true)
        assertFalse(rig.transport.names.contains("AppInstall"))
        assertNull(rig.store.get(Core.K_APP_VERSION))

        // Proses öldü: eyni yaddaş, yeni nüvə; oxuma indi dərhal cavab verir.
        rig.env.deferOffload = false
        rig.env.offloaded.clear()
        rig.core().flush(force = true)
        assertEquals(1, rig.transport.names.count { it == "AppInstall" })
        assertEquals(CLICK, installProps(rig)!!.getString("click_id"))
    }

    @Test
    fun firstLaunchWithUndecidedConsentSendsTheReferrerAfterTheDecision() {
        val (rig, lookup) = newRig(opts(debug = true), fresh = true)
        rig.transport.configBody = "{\"enabled\":true,\"consent_default\":{\"analytics\":true,\"ads\":true}}"
        val core = rig.core()
        assertEquals(1, lookup.reads)
        // Razılıq məlum deyil: diskə heç nə yazılmır, heç nə göndərilmir.
        assertTrue(rig.store.map.toString(), rig.store.map.isEmpty())
        assertTrue(rig.transport.posts.isEmpty())

        core.flush(force = true)
        assertTrue(rig.transport.names.contains("AppInstall"))
        assertEquals(CLICK, installProps(rig)!!.getString("click_id"))
        assertEquals(CLICK, storedCampaign(rig)!!.getString("sb_click"))
        assertEquals("1", rig.store.get(Core.K_REFERRER_READ))
        for (post in rig.transport.posts) assertValid(post)
    }

    @Test
    fun consentWithdrawnDuringTheWaitWritesNothingAndTheLaterGrantSendsAppInstall() {
        val (rig, _) = newRig()
        rig.env.deferOffload = true
        val core = rig.core()
        core.setConsent(false, false)
        // Referrer analitika rədd edilmiş halda gəlir: nə kampaniya, nə nişan, nə event.
        rig.env.runOffloaded()
        assertNull(rig.store.get(Core.K_CAMPAIGN))
        assertNull(rig.store.get(Core.K_REFERRER_READ))
        assertFalse(rig.store.map.values.any { it.contains(CLICK) })
        core.flush(force = true)
        assertFalse(rig.transport.names.contains("AppInstall"))

        core.setConsent(true, true)
        core.flush(force = true)
        assertEquals(1, rig.transport.names.count { it == "AppInstall" })
        assertEquals(CLICK, installProps(rig)!!.getString("click_id"))
        assertEquals(CLICK, storedCampaign(rig)!!.getString("sb_click"))
        assertEquals(CLICK, ctxFor(rig, "AppInstall").getJSONObject("campaign").getString("sb_click"))
    }

    // ---- Serverin `install` cavabı və təxirə salınmış dərin keçid -----------------------------

    @Test
    fun installResponseDeliversTheDeepLinkToAListenerRegisteredBefore() {
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody())
        val core = rig.core()
        val got = listen(core)
        assertTrue(got.isEmpty())
        core.flush(force = true)
        assertEquals(listOf("/promo/summer" to "referrer"), got)
        assertEquals("referrer", rig.store.get(Core.K_INSTALL_METHOD))
        assertNull(rig.store.get(Core.K_DEEP_LINK))
        assertTrue(rig.env.logs.any { it.contains("install attributed") })
    }

    @Test
    fun aListenerRegisteredAfterTheResponseIsCalledImmediatelyWithTheCleanedLink() {
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody(deepLink = "https://shop.az/promo/summer?token=abc123XYZ789&utm_source=sb", method = "probabilistic"))
        val core = rig.core()
        core.flush(force = true)
        val pending = JSONObject(rig.store.get(Core.K_DEEP_LINK)!!)
        assertEquals("https://shop.az/promo/summer?utm_source=sb", pending.getString("url"))
        assertEquals("probabilistic", pending.getString("method"))
        assertEquals("probabilistic", rig.store.get(Core.K_INSTALL_METHOD))

        val got = listen(core)
        assertEquals(listOf("https://shop.az/promo/summer?utm_source=sb" to "probabilistic"), got)
        assertNull(rig.store.get(Core.K_DEEP_LINK))
    }

    @Test
    fun theDeepLinkIsDeliveredExactlyOnce() {
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody())
        val core = rig.core()
        val got = listen(core)
        core.flush(force = true)
        assertEquals(1, got.size)

        // Təkrar qeydiyyat, təkrar `install` cavabı (AppInstall yenidən göndərilib), reset: ikinci çağırış yoxdur.
        core.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        rig.transport.postBody = { installBody(deepLink = "/other", method = "probabilistic") }
        core.track("Lead", null, null)
        core.flush(force = true)
        core.reset()
        core.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        assertEquals(1, got.size)
        assertEquals("referrer", rig.store.get(Core.K_INSTALL_METHOD))
        assertNull(rig.store.get(Core.K_DEEP_LINK))

        // Yenidən başlama (eyni yaddaş): yenə yox.
        val again = rig.core()
        again.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        again.flush(force = true)
        assertEquals(1, got.size)
    }

    @Test
    fun aPendingLinkSurvivesARestartAndIsDeliveredOnce() {
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody())
        rig.core().flush(force = true)
        assertNotNull(rig.store.get(Core.K_DEEP_LINK))

        val got = listen(rig.core())
        assertEquals(listOf("/promo/summer" to "referrer"), got)
        assertNull(rig.store.get(Core.K_DEEP_LINK))

        listen(rig.core())
        assertEquals(1, got.size)
    }

    @Test
    fun theStoredLinkIsClearedBeforeTheListenerRunsOnTheMainThread() {
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody())
        rig.env.deferMain = true
        val core = rig.core()
        val got = listen(core)
        core.flush(force = true)
        assertTrue(got.isEmpty())
        assertNull(rig.store.get(Core.K_DEEP_LINK))
        assertEquals(1, rig.env.mainWork.size)
        rig.env.runMain()
        assertEquals(listOf("/promo/summer" to "referrer"), got)
    }

    @Test
    fun nullRemovesTheListenerAndARestoredLinkWaitsForTheNextOne() {
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody())
        val core = rig.core()
        val got = listen(core)
        core.setDeferredDeepLinkListener(null)
        core.flush(force = true)
        assertTrue(got.isEmpty())
        assertNotNull(rig.store.get(Core.K_DEEP_LINK))

        // Dinləyici keçid yolda ikən götürülüb: SmartBee dəyəri geri qaytarır, növbəti dinləyici alır.
        var delivered = 0
        core.setDeferredDeepLinkListener { _, _ -> delivered++ }
        assertEquals(1, delivered)
        assertNull(rig.store.get(Core.K_DEEP_LINK))
        core.setDeferredDeepLinkListener(null)
        core.restoreDeferredDeepLink("/promo/summer", "referrer")
        assertNotNull(rig.store.get(Core.K_DEEP_LINK))
        core.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        assertEquals(listOf("/promo/summer" to "referrer"), got)
        assertNull(rig.store.get(Core.K_DEEP_LINK))

        // Cavabı işlənməmiş quraşdırmada bərpa yoxdur.
        val other = Rig(granted)
        val otherCore = other.core()
        otherCore.restoreDeferredDeepLink("/x", "referrer")
        assertNull(other.store.get(Core.K_DEEP_LINK))
    }

    @Test
    fun invalidDeepLinkIsIgnoredWhileMethodAndCampaignAreKept() {
        val cases = listOf<Any?>(null, "", 123, JSONObject.NULL, "https://x.az/" + "a".repeat(Util.MAX_URL_LENGTH))
        for (bad in cases) {
            val (rig, _) = newRig(referrer = null)
            respondWithInstall(rig, installBody(deepLink = bad, campaign = JSONObject().put("utm_source", "link")))
            val core = rig.core()
            val got = listen(core)
            core.flush(force = true)
            assertTrue("$bad", got.isEmpty())
            assertNull("$bad", rig.store.get(Core.K_DEEP_LINK))
            assertEquals("referrer", rig.store.get(Core.K_INSTALL_METHOD))
            assertEquals(mapOf("utm_source" to "link", "sb_click" to CLICK), storedCampaign(rig)!!.asMap())
        }
    }

    @Test
    fun installWithoutAKnownMethodIsIgnoredEntirely() {
        for (bad in listOf<Any?>(null, "", 7, JSONObject.NULL, "none", "Referrer", "REFERRER", "referrer ", "skan", "m".repeat(32))) {
            val (rig, _) = newRig(referrer = null)
            respondWithInstall(rig, installBody(method = bad, campaign = JSONObject().put("utm_source", "link")))
            val core = rig.core()
            val got = listen(core)
            core.flush(force = true)
            assertTrue("$bad", got.isEmpty())
            assertNull("$bad", rig.store.get(Core.K_DEEP_LINK))
            assertNull("$bad", rig.store.get(Core.K_INSTALL_METHOD))
            assertNull("$bad", rig.store.get(Core.K_CAMPAIGN))
            assertTrue(rig.env.logs.any { it.contains("without a known method") })
        }
        // Tanınan iki üsul qəbul olunur və dinləyiciyə olduğu kimi çatır.
        for (method in Core.METHODS) {
            val (rig, _) = newRig(referrer = null)
            respondWithInstall(rig, installBody(method = method))
            val core = rig.core()
            val got = listen(core)
            core.flush(force = true)
            assertEquals(listOf("/promo/summer" to method), got)
            assertEquals(method, rig.store.get(Core.K_INSTALL_METHOD))
        }
        assertEquals(setOf("referrer", "probabilistic"), Core.METHODS)
    }

    @Test
    fun storedDeferredLinkLosesPlatformClickIdsWhenAdsConsentIsWithdrawn() {
        val link = "https://shop.az/p?gclid=G1&utm_source=x&fbclid=F1"
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody(deepLink = link))
        val core = rig.core()
        core.flush(force = true)
        assertEquals(link, JSONObject(rig.store.get(Core.K_DEEP_LINK)!!).getString("url"))

        core.setConsent(true, false)
        val scrubbed = JSONObject(rig.store.get(Core.K_DEEP_LINK)!!)
        assertEquals("https://shop.az/p?utm_source=x", scrubbed.getString("url"))
        assertEquals("referrer", scrubbed.getString("method"))
        for ((k, v) in rig.store.map) assertFalse("$k=$v", v.contains("G1") || v.contains("F1"))
        assertEquals(listOf("https://shop.az/p?utm_source=x" to "referrer"), listen(core))

        // Yenidən başlama: razılıq əvvəlki prosesdə geri alınıb, keçid başlanğıcda təmizlənir.
        val (later, _) = newRig()
        respondWithInstall(later, installBody(deepLink = link))
        later.core().flush(force = true)
        later.store.put(Core.K_CONSENT, "10")
        val restarted = later.core()
        assertEquals("https://shop.az/p?utm_source=x", JSONObject(later.store.get(Core.K_DEEP_LINK)!!).getString("url"))
        assertEquals(listOf("https://shop.az/p?utm_source=x" to "referrer"), listen(restarted))

        // Yalnız klik ID-lərindən ibarət keçid boş qalır və silinir; `method` nişanı qalır.
        val (only, _) = newRig()
        respondWithInstall(only, installBody(deepLink = "?gclid=G1"))
        val onlyCore = only.core()
        onlyCore.flush(force = true)
        assertNotNull(only.store.get(Core.K_DEEP_LINK))
        onlyCore.setConsent(true, false)
        assertNull(only.store.get(Core.K_DEEP_LINK))
        assertEquals("referrer", only.store.get(Core.K_INSTALL_METHOD))
        assertTrue(listen(onlyCore).isEmpty())

        // İkinci müdafiə xətti: imtina çağıran axında qoyulub, nüvə hələ icra etməyib — çatdırılan keçid klik ID-sizdir.
        val (gated, _) = newRig()
        respondWithInstall(gated, installBody(deepLink = link))
        val gatedCore = gated.core()
        gatedCore.flush(force = true)
        gated.gate.hold(denyAnalytics = false, denyAds = true)
        assertEquals(listOf("https://shop.az/p?utm_source=x" to "referrer"), listen(gatedCore))
    }

    @Test
    fun appInstallReferrerLosesPlatformClickIdsButKeepsTheRestWhenAdsConsentIsWithdrawn() {
        // Tək cütlük referrer (ümumi mətn evristikası onu query saymazdı): açıq query təmizləməsi onu boşaldır və atır.
        val (rig, _) = newRig(referrer = "gclid=G1", clickAt = CLICK_AT, installAt = 0)
        val core = rig.core()
        var props = rig.queue.rows.map { JSONObject(it.payload) }.first { it.optString("name") == "AppInstall" }.getJSONObject("props")
        assertEquals("gclid=G1", props.getString("referrer"))
        assertFalse(props.has("click_id"))

        core.setConsent(true, false)
        props = rig.queue.rows.map { JSONObject(it.payload) }.first { it.optString("name") == "AppInstall" }.getJSONObject("props")
        assertFalse(props.has("referrer"))
        assertEquals("play", props.getString("referrer_source"))
        assertEquals(Util.iso(CLICK_AT * 1000), props.getString("referrer_click_at"))
        assertFalse(props.has("referrer_install_at"))
        assertNull(rig.store.get(Core.K_CAMPAIGN))
        core.flush(force = true)
        for (body in rig.transport.bodies) assertFalse(body, body.contains("G1"))
        for (post in rig.transport.posts) assertValid(post)

        // Göndəriş anında: imtina çağıran axında qoyulub (gate), sətir diskdə hələ təmizlənməyib — gedən event yenə təmizdir.
        val (gated, _) = newRig()
        val gatedCore = gated.core()
        gated.gate.hold(denyAnalytics = false, denyAds = true)
        gatedCore.flush(force = true)
        val sent = installProps(gated)!!
        assertEquals("sb_click=$CLICK&utm_source=newsletter&utm_medium=email&utm_campaign=summer%20sale", sent.getString("referrer"))
        assertEquals(CLICK, sent.getString("click_id"))
        assertEquals("play", sent.getString("referrer_source"))
        assertFalse(ctxFor(gated, "AppInstall").getJSONObject("consent").getBoolean("ads"))
        for (body in gated.transport.bodies) assertFalse(body, body.contains(GCLID))
    }

    @Test
    fun serverCampaignValuesAreBoundedWithUtmAndSbClickFirst() {
        val campaign = JSONObject()
            .put("utm_source", "x".repeat(Util.MAX_URL_LENGTH + 1))
            .put("utm_medium", "email")
            .put("sb_click", "own:click_2")
        for (name in Util.CLICK_IDS) campaign.put(name, "😀".repeat(300))
        val (rig, _) = newRig(referrer = null)
        respondWithInstall(rig, installBody(campaign = campaign))
        val core = rig.core()
        core.flush(force = true)

        val stored = storedCampaign(rig)!!
        assertFalse("ünvan həddindən uzun dəyər təmizlənmədən atılır", stored.has("utm_source"))
        assertEquals("email", stored.getString("utm_medium"))
        assertEquals("own:click_2", stored.getString("sb_click"))
        val clickIds = Util.CLICK_IDS.filter { stored.has(it) }
        assertTrue("bir neçə klik ID-si sığır: $clickIds", clickIds.isNotEmpty() && clickIds.size < Util.CLICK_IDS.size)
        for (name in clickIds) assertEquals(Util.MAX_CAMPAIGN_VALUE, stored.getString(name).length)
        assertTrue(Util.utf8Size(stored.toString()) <= Core.MAX_RESPONSE_CAMPAIGN_BYTES)

        // Saxlanan kampaniya kontekst həddinə sığır və sonrakı eventlərlə gedir.
        core.track("Lead", null, null)
        core.flush(force = true)
        val ctx = ctxFor(rig, "Lead")
        assertEquals("own:click_2", ctx.getJSONObject("campaign").getString("sb_click"))
        assertTrue(Util.utf8Size(ctx.toString()) <= Core.MAX_CTX_BYTES)
        for (post in rig.transport.posts) assertValid(post)
    }

    @Test
    fun responseCampaignIsFirstTouchWithSbClickFromTheCampaignOrTheClickId() {
        // Reklam razılığı var: klik ID-ləri qalır, `sb_click` yoxdursa `click_id` götürülür, tanınmayan ad atılır.
        val (rig, _) = newRig(referrer = null)
        respondWithInstall(rig, installBody(campaign = JSONObject().put("utm_source", "promo").put("gclid", "G1").put("token", "x").put("utm_medium", "")))
        rig.core().flush(force = true)
        assertEquals(mapOf("utm_source" to "promo", "gclid" to "G1", "sb_click" to CLICK), storedCampaign(rig)!!.asMap())
        assertEquals(rig.env.time.toString(), rig.store.get(Core.K_CAMPAIGN_AT))

        // Kampaniyanın öz `sb_click`-i üstündür; event ID şablonu ilə yoxlanır.
        val (own, _) = newRig(referrer = null)
        respondWithInstall(own, installBody(campaign = JSONObject().put("sb_click", "own:click_1")))
        own.core().flush(force = true)
        assertEquals(mapOf("sb_click" to "own:click_1"), storedCampaign(own)!!.asMap())

        val (badId, _) = newRig(referrer = null)
        respondWithInstall(badId, installBody(campaign = JSONObject().put("utm_source", "p").put("sb_click", "bad click"), clickId = "also bad"))
        badId.core().flush(force = true)
        assertEquals(mapOf("utm_source" to "p"), storedCampaign(badId)!!.asMap())

        // Reklam razılığı yoxdur: klik ID-ləri atılır, `sb_click` qalır.
        val (plain, _) = newRig(noAds, referrer = null)
        respondWithInstall(plain, installBody(campaign = JSONObject().put("utm_source", "promo").put("gclid", "G1")))
        plain.core().flush(force = true)
        assertEquals(mapOf("utm_source" to "promo", "sb_click" to CLICK), storedCampaign(plain)!!.asMap())
        for ((k, v) in plain.store.map) assertFalse("$k=$v", v.contains("G1"))

        // Referrer-dən gələn kampaniya artıq var: cavabınkı onu əvəz etmir.
        val (withRef, _) = newRig()
        respondWithInstall(withRef, installBody(campaign = JSONObject().put("utm_source", "server")))
        withRef.core().flush(force = true)
        assertEquals("newsletter", storedCampaign(withRef)!!.getString("utm_source"))

        // Heç bir kampaniya yoxdur, click_id də yoxdur: heç nə yazılmır.
        val (none, _) = newRig(referrer = null)
        respondWithInstall(none, installBody(clickId = null))
        none.core().flush(force = true)
        assertNull(none.store.get(Core.K_CAMPAIGN))
    }

    @Test
    fun resetAndConsentWipesKeepTheInstallKeys() {
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody())
        val core = rig.core()
        core.flush(force = true)
        core.reset()
        assertNotNull(rig.store.get(Core.K_DEEP_LINK))
        assertEquals("referrer", rig.store.get(Core.K_INSTALL_METHOD))
        core.setConsent(false, false)
        assertNotNull(rig.store.get(Core.K_DEEP_LINK))
        assertEquals("referrer", rig.store.get(Core.K_INSTALL_METHOD))
        assertNull(rig.store.get(Core.K_CAMPAIGN))
        core.setConsent(true, true)
        val got = listen(core)
        assertEquals(listOf("/promo/summer" to "referrer"), got)
        core.reset()
        core.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        assertEquals(1, got.size)
        assertEquals("referrer", rig.store.get(Core.K_INSTALL_METHOD))
    }

    @Test
    fun oversizedOrUnrelatedResponseBodiesAreIgnored() {
        val (rig, _) = newRig()
        rig.transport.postBody = {
            "{\"ok\":true,\"install\":{\"method\":\"referrer\",\"deep_link\":\"/x\",\"pad\":\"" + "p".repeat(Core.MAX_RESPONSE_CHARS) + "\"}}"
        }
        val core = rig.core()
        val got = listen(core)
        core.flush(force = true)
        assertTrue(got.isEmpty())
        assertNull(rig.store.get(Core.K_INSTALL_METHOD))

        for (body in listOf("{\"ok\":true,\"accepted\":2}", "not json", "{\"install\":\"x\"}", "{\"install\":[1]}", "")) {
            rig.transport.postBody = { body }
            core.track("Lead", null, null)
            core.flush(force = true)
        }
        assertTrue(got.isEmpty())
        assertNull(rig.store.get(Core.K_INSTALL_METHOD))
        assertNull(rig.store.get(Core.K_DEEP_LINK))
        // Rədd cavabının gövdəsindəki `install` nəzərə alınmır.
        rig.transport.status = 400
        rig.transport.postError = installBody()
        core.track("Lead", null, null)
        core.flush(force = true)
        assertTrue(got.isEmpty())
        assertNull(rig.store.get(Core.K_INSTALL_METHOD))
    }

    @Test
    fun systemPropsBypassTheUserPropCleanerAndCannotBeForged() {
        val rig = Rig(granted)
        val core = rig.core()
        core.track("Lead", mapOf("click_id" to "forged", "referrer" to "forged", "note" to "n"), null, system = mapOf("click_id" to CLICK, "referrer" to "sb_click=$CLICK"))
        core.flush(force = true)
        val props = rig.transport.events.last { it.optString("name") == "Lead" }.getJSONObject("props")
        assertEquals(CLICK, props.getString("click_id"))
        assertEquals("sb_click=$CLICK", props.getString("referrer"))
        assertEquals("n", props.getString("note"))

        // Beş ad istifadəçi xüsusiyyətlərinin təmizləyicisindən də keçir (həssas ad deyil, dəyər dəyişmir).
        val cleaned = Util.cleanObject(
            mapOf(
                "referrer" to "sb_click=$CLICK&utm_source=a",
                "click_id" to CLICK,
                "referrer_click_at" to Util.iso(CLICK_AT * 1000),
                "referrer_install_at" to Util.iso(INSTALL_AT * 1000),
                "referrer_source" to "play",
            ),
        )!!
        assertEquals(setOf("referrer", "click_id", "referrer_click_at", "referrer_install_at", "referrer_source"), cleaned.keySet())
        assertEquals(CLICK, cleaned.getString("click_id"))
        assertEquals("sb_click=$CLICK&utm_source=a", cleaned.getString("referrer"))
        assertEquals(Util.iso(CLICK_AT * 1000), cleaned.getString("referrer_click_at"))
    }

    // ---- Audit düzəlişləri -------------------------------------------------------------------

    @Test
    fun withdrawingAnalyticsAlsoScrubsTheStoredDeferredLink() {
        // `setConsent(false, false)` `forget` yolundan keçir (`adsOff` çağırılmır): keçid yenə klik ID-lərsiz qalmalıdır.
        val (rig, _) = newRig()
        respondWithInstall(rig, installBody(deepLink = "/p?gclid=G1&utm_source=x"))
        val core = rig.core()
        core.flush(force = true)
        assertTrue(rig.store.get(Core.K_DEEP_LINK)!!.contains("G1"))
        core.setConsent(false, false)
        val kept = rig.store.get(Core.K_DEEP_LINK)
        assertNotNull(kept)
        assertFalse(kept, kept!!.contains("G1"))
        assertEquals("/p?utm_source=x", JSONObject(kept).getString("url"))
        assertEquals("referrer", rig.store.get(Core.K_INSTALL_METHOD))

        // Yalnız klik ID-sindən ibarət keçid silinir.
        val (only, _) = newRig()
        respondWithInstall(only, installBody(deepLink = "?gclid=G1"))
        val onlyCore = only.core()
        onlyCore.flush(force = true)
        onlyCore.setConsent(false, false)
        assertNull(only.store.get(Core.K_DEEP_LINK))
        for ((k, v) in only.store.map) assertFalse("$k=$v", v.contains("G1"))

        // Təkrar `init`-in sərtləşdirməsi (analitika rədd) də eyni yoldan keçir.
        val (tight, _) = newRig()
        respondWithInstall(tight, installBody(deepLink = "/p?fbclid=F1&utm_source=x"))
        val tightCore = tight.core()
        tightCore.flush(force = true)
        tightCore.restrict(SmartBeeConsent(analytics = false, ads = false), collectAdvertisingId = true)
        assertFalse(tight.store.get(Core.K_DEEP_LINK)!!.contains("F1"))

        // Analitika əvvəlki prosesdə rədd edilib: başlanğıcdakı `forget` də təmizləyir.
        val (next, _) = newRig()
        respondWithInstall(next, installBody(deepLink = "/p?gclid=G1&utm_source=x"))
        next.core().flush(force = true)
        next.store.put(Core.K_CONSENT, "00")
        next.core()
        assertEquals("/p?utm_source=x", JSONObject(next.store.get(Core.K_DEEP_LINK)!!).getString("url"))
    }

    @Test
    fun organicPlayReferrerIsNotStoredAsTheFirstTouchCampaign() {
        for (organic in listOf("utm_source=google-play&utm_medium=organic", "utm_source=google-play&utm_medium=Organic&utm_campaign=x")) {
            val (rig, _) = newRig(referrer = organic)
            respondWithInstall(rig, installBody(campaign = JSONObject().put("utm_source", "newsletter").put("utm_medium", "email")))
            val core = rig.core()
            // AppInstall-ın özü referrer-i olduğu kimi daşıyır, kampaniya isə saxlanmır.
            assertNull(organic, rig.store.get(Core.K_CAMPAIGN))
            core.flush(force = true)
            val props = installProps(rig)!!
            assertEquals(organic, props.getString("referrer"))
            assertEquals("play", props.getString("referrer_source"))
            assertFalse(ctxFor(rig, "AppInstall").has("campaign"))
            // Serverin `install.campaign` cavabı indi ilk toxunuş olur.
            assertEquals(mapOf("utm_source" to "newsletter", "utm_medium" to "email", "sb_click" to CLICK), storedCampaign(rig)!!.asMap())
        }

        // `sb_click` və ya reklam klik ID-si olan referrer üzvi deyil, `utm_medium` nə olursa olsun.
        val (clicked, _) = newRig(referrer = "utm_source=google-play&utm_medium=organic&sb_click=$CLICK")
        clicked.core().flush(force = true)
        assertEquals(mapOf("utm_source" to "google-play", "utm_medium" to "organic", "sb_click" to CLICK), storedCampaign(clicked)!!.asMap())

        val (paid, _) = newRig(noAds, referrer = "utm_source=google-play&utm_medium=organic&gclid=G1")
        paid.core().flush(force = true)
        // Reklam razılığı yoxdur: gclid diskə düşmür, amma referrer üzvi sayılmır və utm saxlanır.
        assertEquals(mapOf("utm_source" to "google-play", "utm_medium" to "organic"), storedCampaign(paid)!!.asMap())

        // Başqa `utm_medium` dəyəri adi kampaniyadır.
        val (email, _) = newRig(referrer = "utm_source=newsletter&utm_medium=email")
        email.core().flush(force = true)
        assertEquals(mapOf("utm_source" to "newsletter", "utm_medium" to "email"), storedCampaign(email)!!.asMap())

        // Yalnız Play-in öz işarəsi üzvidir: başqa mənbənin `organic` mediumu saxlanır (§10.2).
        val (partner, _) = newRig(referrer = "utm_source=partner&utm_medium=organic")
        partner.core().flush(force = true)
        assertEquals(mapOf("utm_source" to "partner", "utm_medium" to "organic"), storedCampaign(partner)!!.asMap())

        // Gec gələn üzvi nəticə də saxlanmır.
        val (late, _) = newRig(referrer = "utm_source=google-play&utm_medium=organic")
        late.env.deferOffload = true
        val lateCore = late.core()
        late.env.scheduled.single().second()
        lateCore.flush(force = true)
        late.env.runOffloaded()
        assertNull(late.store.get(Core.K_CAMPAIGN))
    }

    @Test
    fun nestingBombInTheResponseBodyDoesNotBreakTheFlushBookkeeping() {
        val (rig, _) = newRig()
        rig.transport.postBody = { "{\"install\":" + "[".repeat(20_000) }
        val core = rig.core()
        val got = listen(core)
        core.flush(force = true)
        // Toplu qəbul olunub və növbədən silinib; heç nə saxlanmayıb; növbəti göndəriş adi qaydada gedir.
        assertEquals(0, rig.queue.size())
        assertTrue(rig.transport.names.contains("AppInstall"))
        assertTrue(got.isEmpty())
        assertNull(rig.store.get(Core.K_INSTALL_METHOD))
        assertNull(rig.store.get(Core.K_DEEP_LINK))
        rig.transport.postBody = { installBody() }
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(0, rig.queue.size())
        assertTrue(rig.transport.names.contains("Lead"))
        // AppInstall-ı daşımayan toplunun cavabı da işlənir (server AppInstall-ı sonradan uyğunlaşdıra bilər).
        assertEquals(listOf("/promo/summer" to "referrer"), got)
    }

    @Test
    fun referrerReadFlagIsNotPersistedWhileTheKeyIsDisabled() {
        val (rig, lookup) = newRig()
        rig.env.deferOffload = true
        val core = rig.core()
        // Gözləmə ərzində açar söndürülür (`unknown_key`): referrer gəlir, amma nə nişan, nə AppInstall yazılır.
        rig.transport.configStatus = 404
        rig.transport.configError = "{\"ok\":false,\"error\":\"unknown_key\"}"
        core.refreshConfig(force = true)
        assertTrue(core.paused)
        rig.env.runOffloaded()
        assertEquals(1, lookup.reads)
        assertNull(rig.store.get(Core.K_REFERRER_READ))
        assertNull(rig.store.get(Core.K_APP_VERSION))

        // Açar yenidən tanınır: AppInstall yaddaşdakı referrer ilə gedir, nişan indi yazılır.
        rig.transport.configStatus = 200
        rig.transport.configBody = "{\"enabled\":true}"
        rig.env.time += Core.KEY_OFF_TTL_MS + 1
        core.refreshConfig()
        assertFalse(core.paused)
        core.flush(force = true)
        assertEquals(1, rig.transport.names.count { it == "AppInstall" })
        assertEquals(CLICK, installProps(rig)!!.getString("click_id"))
        assertEquals(1, lookup.reads)
        assertNotNull(rig.store.get(Core.K_APP_VERSION))
    }

    @Test
    fun appSuppliedReferrerPropIsCleanedByTheGeneralRulesOnly() {
        val rig = Rig(granted)
        val core = rig.core()
        // Ümumi qaydalar: e-poçt gizlədilir, açar qalır. Sistem AppInstall-ının query təmizləməsi (açarı atardı) tətbiq olunmur.
        core.track("Lead", mapOf("referrer" to "email=a@b.az", "referrer_source" to "friend"), null)
        core.setConsent(true, false)
        val lead = rig.queue.rows.map { JSONObject(it.payload) }.first { it.optString("name") == "Lead" }
        assertEquals("email=[redacted]", lead.getJSONObject("props").getString("referrer"))
        assertEquals("friend", lead.getJSONObject("props").getString("referrer_source"))
        core.flush(force = true)
        for (post in rig.transport.posts) assertValid(post)
    }
}
