package az.smartbee.pixel

import com.networknt.schema.InputFormat
import com.networknt.schema.JsonSchemaFactory
import com.networknt.schema.SpecVersion
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Qaydaların nüvəyə bağlanması (PROTOCOL.md 8.1), məlumat mənbəyi açarları (8.2) və `rev` ilə tez konfiq yeniləməsi (8.3).
 * Qaydaların öz semantikası RulesVectorsTest-dədir; burada növbəyə düşən eventlərin forması yoxlanır.
 */
class RulesCoreTest {
    private val schema = JsonSchemaFactory.getInstance(SpecVersion.VersionFlag.V202012)
        .getSchema(File(System.getProperty("spec.dir") ?: error("spec.dir is not set"), "schema/batch.v1.schema.json").readText())

    private val granted = opts(consent = SmartBeeConsent(analytics = true, ads = true), debug = true)

    private fun assertValid(batch: JSONObject) {
        val errors = schema.validate(batch.toString(), InputFormat.JSON)
        assertTrue("schema errors: $errors", errors.isEmpty())
    }

    /** Keşlənmiş konfiqi `rules` (və başqa sahələrlə) olan rig. */
    private fun rigWith(config: String, options: SmartBeeOptions = opts(debug = true)): Rig {
        val rig = Rig(options)
        rig.store.put(Core.K_CONFIG, config)
        return rig
    }

    /** Tətbiqin kodundan və qaydalardan gələn eventlər (avtomatik olanlar çıxmaqla). */
    private fun appEvents(rig: Rig): List<JSONObject> = rig.transport.events.filter { it.optString("origin") != Core.ORIGIN_AUTO }

    private fun named(rig: Rig, name: String): JSONObject = rig.transport.events.first { it.optString("name") == name }

    // ---- Qaydalar (8.1) -------------------------------------------------------------------------

    @Test
    fun renameRuleChangesTheQueuedName() {
        val rig = rigWith("""{"enabled":true,"rules":[{"id":"r","type":"rename","when":{"event":"Purchase"},"to":"Order"}]}""")
        val core = rig.core()
        core.track("Purchase", mapOf("value" to 150), null)
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(listOf("Order", "Lead"), appEvents(rig).map { it.getString("name") })
        val order = named(rig, "Order")
        assertEquals(150L, order.getJSONObject("props").getLong("value"))
        assertFalse("mənbə eventin origin-i dəyişmir", order.has("origin"))
        assertFalse(order.has("rule_id"))
        rig.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun emitQueuesASecondEventWithOriginRuleAndRuleId() {
        val rig = rigWith(
            """{"enabled":true,"rules":[{"id":"big","type":"emit","when":{"event":"Purchase","prop":{"value":{"gte":100}}},
               "name":"BigPurchase","copy_props":true,"props":{"tier":"high"}}]}""",
        )
        val core = rig.core()
        core.screen("Checkout", null)
        core.identify("user-7", null)
        core.track("Purchase", mapOf("value" to 150, "currency" to "AZN"), "order:A-1")
        core.track("Purchase", mapOf("value" to 5), null)
        core.flush(force = true)

        val events = appEvents(rig).filter { it.getString("type") == "track" }
        assertEquals(listOf("ScreenView", "Purchase", "BigPurchase", "Purchase"), events.map { it.getString("name") })
        val source = events[1]
        val emitted = events[2]
        // Yalnız mənbə event tətbiqin eventId-sini daşıyır; yaradılanın öz, yeni id-si var.
        assertEquals("order:A-1", source.getString("id"))
        assertNotEquals("order:A-1", emitted.getString("id"))
        assertFalse(source.has("origin"))
        assertEquals(Core.ORIGIN_RULE, emitted.getString("origin"))
        assertEquals("big", emitted.getString("rule_id"))
        assertFalse(source.has("rule_id"))
        // Eyni ts, sessiya, istifadəçi və ekran; növbəti seq.
        assertEquals(source.getString("ts"), emitted.getString("ts"))
        assertEquals(source.getString("session_id"), emitted.getString("session_id"))
        assertEquals(source.getString("user_id"), emitted.getString("user_id"))
        assertEquals("Checkout", emitted.getJSONObject("screen").getString("name"))
        assertEquals(source.getLong("seq") + 1, emitted.getLong("seq"))
        // Köçürülmüş xüsusiyyətlər və sabit.
        val props = emitted.getJSONObject("props")
        assertEquals(150L, props.getLong("value"))
        assertEquals("AZN", props.getString("currency"))
        assertEquals("high", props.getString("tier"))
        assertEquals(setOf("value", "currency"), source.getJSONObject("props").keySet())
        rig.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun dropRuleQueuesNothing() {
        val rig = rigWith("""{"enabled":true,"rules":[{"id":"d","type":"drop","when":{"event":"Debug"}}]}""")
        val core = rig.core()
        core.flush(force = true)
        val seq = rig.store.get(Core.K_SEQ)
        core.track("Debug", mapOf("x" to 1), null)
        assertEquals(0, rig.queue.size())
        assertEquals("atılan event seq almır", seq, rig.store.get(Core.K_SEQ))
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(listOf("Lead"), appEvents(rig).map { it.getString("name") })
    }

    @Test
    fun blockedEventsApplyToTheFinalName() {
        // Son ad bloklanır: Purchase → Order, Order bloklu → heç nə getmir.
        val blockedTarget = rigWith("""{"enabled":true,"blocked_events":["Order"],"rules":[{"id":"r","type":"rename","when":{"event":"Purchase"},"to":"Order"}]}""")
        val a = blockedTarget.core()
        a.track("Purchase", null, null)
        a.flush(force = true)
        assertEquals(emptyList<String>(), appEvents(blockedTarget).map { it.getString("name") })

        // Köhnə ad bloklu, amma qayda adı dəyişir: Order gedir (PROTOCOL.md 8.1 — blocked_events son ada baxır).
        val blockedSource = rigWith("""{"enabled":true,"blocked_events":["Purchase"],"rules":[{"id":"r","type":"rename","when":{"event":"Purchase"},"to":"Order"}]}""")
        val b = blockedSource.core()
        b.track("Purchase", null, null)
        b.flush(force = true)
        assertEquals(listOf("Order"), appEvents(blockedSource).map { it.getString("name") })

        // Yaradılan event də öz adı ilə bloklanır; mənbə gedir.
        val blockedEmit = rigWith("""{"enabled":true,"blocked_events":["Copy"],"rules":[{"id":"e","type":"emit","name":"Copy"}]}""")
        val c = blockedEmit.core()
        c.track("Lead", null, null)
        c.flush(force = true)
        assertEquals(listOf("Lead"), appEvents(blockedEmit).map { it.getString("name") })
    }

    @Test
    fun setRuleCannotBypassTheCleaningOfPersonalData() {
        val rig = rigWith(
            """{"enabled":true,"rules":[
               {"id":"s","type":"set","props":{"email":"ali@example.com","tier":"gold","card":"4111111111111111"}},
               {"id":"e","type":"emit","when":{"event":"Lead"},"name":"LeadCopy","copy_props":true}]}""",
        )
        val core = rig.core()
        core.track("Lead", mapOf("phone" to "+994501234567", "plan" to "pro"), null)
        core.flush(force = true)
        val lead = named(rig, "Lead")
        val copy = named(rig, "LeadCopy")
        // Qaydanın yazdığı `email` / `card` və tətbiqin `phone` açarları 6.1 təmizliyi ilə eyni qayda ilə silinir.
        assertEquals(setOf("tier", "plan"), lead.getJSONObject("props").keySet())
        assertEquals(setOf("tier", "plan"), copy.getJSONObject("props").keySet())
        for (body in rig.transport.bodies) {
            assertFalse(body, body.contains("ali@example.com") || body.contains("4111111111111111") || body.contains("994501234567"))
        }
        rig.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun rulesNeverSeeRawValuesOfForbiddenKeys() {
        // Təmizlik qaydalardan əvvəl: `move` qadağan açarın dəyərini başqa ada daşıya bilmir, `when.prop` onu event adına sızdıra
        // bilmir; təmizlənmiş dəyərlər (keep → 1) isə qaydalara görünür.
        val rig = rigWith(
            """{"enabled":true,"rules":[
               {"id":"m","type":"move","from":"password","to":"p"},
               {"id":"e","type":"emit","when":{"prop":{"pin":{"eq":"1234"}}},"name":"PinIs1234"},
               {"id":"x","type":"emit","when":{"prop":{"pin":{"exists":true}}},"name":"HasPin"},
               {"id":"k","type":"emit","when":{"prop":{"keep":{"eq":1}}},"name":"KeepSeen"}]}""",
        )
        val core = rig.core()
        core.track("Login", mapOf("password" to "hunter2", "pin" to "1234", "keep" to 1), null)
        core.flush(force = true)
        assertEquals(listOf("Login", "KeepSeen"), appEvents(rig).map { it.getString("name") })
        assertEquals(setOf("keep"), named(rig, "Login").getJSONObject("props").keySet())
        for (body in rig.transport.bodies) assertFalse(body, body.contains("hunter2") || body.contains("\"p\"") || body.contains("PinIs1234"))
        rig.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun emittedEventIdDerivesFromTheCustomEventId() {
        val rig = rigWith("""{"enabled":true,"rules":[{"id":"big","type":"emit","when":{"event":"Purchase"},"name":"BigPurchase"}]}""")
        val core = rig.core()
        val fits = "y".repeat(60) // 60 + ":big" = 64
        val tooLong = "x".repeat(61) // 65 > 64
        core.track("Purchase", null, "order:A-1")
        core.track("Purchase", null, fits)
        core.track("Purchase", null, tooLong)
        core.track("Purchase", null, null)
        core.track("Purchase", null, "bad id!")
        core.flush(force = true)
        val events = appEvents(rig)
        assertEquals(10, events.size)
        assertEquals("order:A-1", events[0].getString("id"))
        assertEquals("order:A-1:big", events[1].getString("id"))
        assertEquals(fits, events[2].getString("id"))
        assertEquals("$fits:big", events[3].getString("id"))
        assertEquals(tooLong, events[4].getString("id"))
        assertTrue(events[5].getString("id"), events[5].getString("id").startsWith("00000000-0000-4000-8000-"))
        // Tətbiq id verməyibsə və ya yararsız veribsə hər iki event yeni UUID alır (fərqli).
        for (i in listOf(6, 7, 8, 9)) assertTrue(events[i].getString("id").startsWith("00000000-0000-4000-8000-"))
        assertNotEquals(events[6].getString("id"), events[7].getString("id"))
        assertEquals(10, events.map { it.getString("id") }.toSet().size)
        rig.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun unparsableMinSdkSkipsTheRule() {
        val rules = org.json.JSONArray(
            """[{"id":"a","type":"drop","min_sdk":"1.2.0000000000"},{"id":"b","type":"drop","min_sdk":"1.2.0"},
                {"id":"c","type":"drop","min_sdk":"01.2.0"},{"id":"d","type":"drop"},{"id":"e","type":"drop","min_sdk":"1.2"}]""",
        )
        assertEquals(listOf("b", "c", "d"), Rules.parse(rules, "1.2.0").map { it.id })
        // SDK-nın öz versiyası oxunmursa `min_sdk` olan hər qayda ötürülür.
        assertEquals(listOf("d"), Rules.parse(rules, "dev").map { it.id })
    }

    @Test
    fun ruleSizeGuardIsEightKilobytes() {
        fun rule(id: String, values: Int) = JSONObject().put("id", id).put("type", "drop")
            .put("when", JSONObject().put("prop", JSONObject().put("k", JSONObject().put("in", org.json.JSONArray((0 until values).map { "v".repeat(200) + it })))))
        val mid = rule("mid", 25)
        val big = rule("big", 45)
        // Serverin 4 KB həddini keçən, amma 8 KB-a sığan qayda cihazda ötürülmür (hədd serverin öz serializasiyasına görədir).
        assertTrue(mid.toString().length.toString(), mid.toString().length in 4097..Rules.MAX_RULE_CHARS)
        assertTrue(big.toString().length > Rules.MAX_RULE_CHARS)
        assertEquals(listOf("mid"), Rules.parse(org.json.JSONArray().put(mid).put(big), "1.2.0").map { it.id })
    }

    @Test
    fun prototypeKeysAreRejectedInEveryKeyPosition() {
        for (bad in listOf("__proto__", "constructor", "prototype")) {
            val rules = org.json.JSONArray()
                .put(JSONObject().put("id", "s").put("type", "set").put("props", JSONObject().put(bad, 1)))
                .put(JSONObject().put("id", "u").put("type", "unset").put("props", org.json.JSONArray().put(bad)))
                .put(JSONObject().put("id", "m1").put("type", "move").put("from", bad).put("to", "x"))
                .put(JSONObject().put("id", "m2").put("type", "move").put("from", "x").put("to", bad))
                .put(JSONObject().put("id", "w").put("type", "drop").put("when", JSONObject().put("prop", JSONObject().put(bad, JSONObject().put("exists", true)))))
                .put(JSONObject().put("id", "e").put("type", "emit").put("name", "E").put("props", JSONObject().put(bad, 1)))
                .put(JSONObject().put("id", "ok").put("type", "set").put("props", JSONObject().put("proto", 1)))
            assertEquals(bad, listOf("ok"), Rules.parse(rules, "1.2.0").map { it.id })
        }
    }

    @Test
    fun moveOntoItselfIsANoOp() {
        val rules = Rules.parse(org.json.JSONArray("""[{"id":"m","type":"move","from":"a","to":"a"}]"""), "1.2.0")
        assertEquals(1, rules.size)
        val out = Rules.apply(rules, "Lead", mapOf("a" to 1, "b" to 2), Core.ORIGIN_CODE, "anon")
        assertEquals(mapOf("a" to 1, "b" to 2), out.source!!.props)
    }

    @Test
    fun systemPropertiesStayOnTheSourceEventOnly() {
        // AppInstall-ın referrer sahələri sistem xüsusiyyətləridir: qaydaların gördüyü xüsusiyyətlərə daxil deyil, ona görə
        // `copy_props` ilə yaradılan eventə düşmür.
        val rig = rigWith(
            """{"enabled":true,"rules":[{"id":"i","type":"emit","when":{"event":"AppInstall"},"name":"InstallCopy","copy_props":true}]}""",
            granted,
        )
        rig.env.referrer = ReferrerLookup { ReferrerInfo("utm_source=newsletter&utm_medium=email", 1_765_000_000L, 1_765_000_100L) }
        rig.core().flush(force = true)
        val install = named(rig, "AppInstall")
        assertEquals("play", install.getJSONObject("props").getString("referrer_source"))
        val copy = named(rig, "InstallCopy")
        assertEquals(Core.ORIGIN_RULE, copy.getString("origin"))
        assertEquals("i", copy.getString("rule_id"))
        assertFalse("sistem xüsusiyyətləri yalnız mənbədə", copy.has("props"))
        assertEquals(install.getString("ts"), copy.getString("ts"))
        rig.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun rulesSeeAutomaticEventsByOrigin() {
        val rig = rigWith("""{"enabled":true,"rules":[{"id":"a","type":"set","when":{"origin":"auto"},"props":{"automatic":true}}]}""")
        val core = rig.core()
        core.track("Lead", null, null)
        core.flush(force = true)
        assertTrue(named(rig, "SessionStart").getJSONObject("props").getBoolean("automatic"))
        assertTrue(named(rig, "AppInstall").getJSONObject("props").getBoolean("automatic"))
        assertFalse(named(rig, "Lead").has("props"))
        rig.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun identifyIsNotTouchedByRules() {
        val rig = rigWith("""{"enabled":true,"rules":[{"id":"d","type":"drop"}]}""")
        val core = rig.core()
        core.identify("user-1", mapOf("plan" to "pro"))
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(listOf("identify"), appEvents(rig).map { it.getString("type") })
    }

    @Test
    fun invalidRulesInTheConfigAreSkippedAndTheRestApply() {
        val rig = rigWith("""{"enabled":true,"rules":[{"id":"bad","type":"uppercase"},{"id":"x","type":"set","props":{"nested":{"a":1}}},{"id":"ok","type":"set","props":{"k":"v"}}]}""")
        val core = rig.core()
        assertEquals(listOf("ok"), core.config.rules.map { it.id })
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals("v", named(rig, "Lead").getJSONObject("props").getString("k"))
    }

    @Test
    fun ruleWithMinSdkNewerThanThisSdkIsSkipped() {
        val newer = SDK_VERSION.split('.').let { "${it[0]}.${it[1].toInt() + 1}.0" }
        val rig = rigWith("""{"enabled":true,"rules":[{"id":"future","type":"drop","min_sdk":"$newer"},{"id":"now","type":"set","min_sdk":"$SDK_VERSION","props":{"k":1}}]}""")
        assertEquals(listOf("now"), rig.core().config.rules.map { it.id })
    }

    // ---- Məlumat mənbəyi açarları (8.2) ---------------------------------------------------------

    private class CountingReferrer(private val result: ReferrerInfo?) : ReferrerLookup {
        var reads = 0
        override fun read(): ReferrerInfo? {
            reads++
            return result
        }
    }

    private class CountingAdId(private val result: AdInfo?) : AdIdLookup {
        var reads = 0
        override fun read(): AdInfo? {
            reads++
            return result
        }
    }

    @Test
    fun installReferrerSwitchOffSkipsTheReadAndTheInstallGoesWithoutReferrer() {
        val off = rigWith("""{"enabled":true,"auto":{"install_referrer":false}}""", granted)
        val offLookup = CountingReferrer(ReferrerInfo("sb_click=abcd1234efgh5678&utm_source=newsletter", 1_765_000_000L, 1_765_000_100L))
        off.env.referrer = offLookup
        off.core().flush(force = true)
        assertEquals(0, offLookup.reads)
        val install = named(off, "AppInstall")
        assertFalse("referrer xüsusiyyətləri yoxdur", install.has("props"))
        assertNull("referrer kampaniyası saxlanmır", off.store.get(Core.K_CAMPAIGN))
        assertNull(off.store.get(Core.K_REFERRER_READ))
        assertFalse(off.transport.posts.last().getJSONObject("ctx").has("campaign"))

        // Açar verilməyibsə (və ya true) referrer bu günkü kimi oxunur.
        for (config in listOf("""{"enabled":true}""", """{"enabled":true,"auto":{"install_referrer":true}}""")) {
            val on = rigWith(config, granted)
            val onLookup = CountingReferrer(ReferrerInfo("sb_click=abcd1234efgh5678&utm_source=newsletter", 1_765_000_000L, 1_765_000_100L))
            on.env.referrer = onLookup
            on.core().flush(force = true)
            assertEquals(1, onLookup.reads)
            assertEquals("play", named(on, "AppInstall").getJSONObject("props").getString("referrer_source"))
            assertEquals("newsletter", JSONObject(on.store.get(Core.K_CAMPAIGN)!!).getString("utm_source"))
        }
    }

    @Test
    fun deferredLinkSwitchOffIgnoresTheDeepLinkButKeepsTheMethod() {
        val body = """{"ok":true,"accepted":1,"install":{"click_id":"abcd1234efgh5678","method":"referrer","deep_link":"/promo/summer","campaign":{"utm_source":"fb"}}}"""
        val off = rigWith("""{"enabled":true,"auto":{"deferred_link":false}}""", granted)
        off.transport.postBody = { body }
        val offCore = off.core()
        val got = ArrayList<Pair<String, String>>()
        offCore.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        offCore.flush(force = true)
        assertEquals(emptyList<Pair<String, String>>(), got)
        assertNull("keçid saxlanmır", off.store.get(Core.K_DEEP_LINK))
        assertEquals("üsul və kampaniya yenə işlənir", "referrer", off.store.get(Core.K_INSTALL_METHOD))
        assertEquals("fb", JSONObject(off.store.get(Core.K_CAMPAIGN)!!).getString("utm_source"))
        // Dinləyici sonradan qoyulsa da çağırılmır.
        offCore.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        assertEquals(emptyList<Pair<String, String>>(), got)

        val on = rigWith("""{"enabled":true}""", granted)
        on.transport.postBody = { body }
        val onCore = on.core()
        val delivered = ArrayList<Pair<String, String>>()
        onCore.setDeferredDeepLinkListener { url, method -> delivered.add(url to method) }
        onCore.flush(force = true)
        assertEquals(listOf("/promo/summer" to "referrer"), delivered)
    }

    @Test
    fun deferredLinkSwitchOffRemovesAStoredLink() {
        val rig = rigWith("""{"enabled":true,"auto":{"deferred_link":false}}""", granted)
        rig.store.put(Core.K_DEEP_LINK, """{"url":"/promo/summer","method":"referrer"}""")
        val core = rig.core()
        val got = ArrayList<Pair<String, String>>()
        core.setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        assertEquals(emptyList<Pair<String, String>>(), got)
        assertNull("gözləyən keçid silinir", rig.store.get(Core.K_DEEP_LINK))
        // Açar yenidən açılsa da keçid çatdırılmır.
        rig.store.put(Core.K_CONFIG, """{"enabled":true}""")
        rig.core().setDeferredDeepLinkListener { url, method -> got.add(url to method) }
        assertEquals(emptyList<Pair<String, String>>(), got)
    }

    @Test
    fun autoSwitchesMustBeRealBooleansAndRevIsNeverNegative() {
        val c = RemoteConfig.parse("""{"enabled":true,"rev":-5,"auto":{"screens":"false","lifecycle":0,"network":false,"ads_id":null}}""")!!
        assertEquals(0L, c.rev)
        assertTrue("mətn \"false\" açar deyil", c.auto("screens"))
        assertTrue(c.auto("lifecycle"))
        assertFalse(c.auto("network"))
        assertTrue(c.auto("ads_id"))
        assertEquals(mapOf("network" to false), c.auto)
        assertEquals(12L, RemoteConfig.parse("""{"rev":12.9}""")!!.rev)
        assertEquals(0L, RemoteConfig.parse("""{"rev":"12"}""")!!.rev)
    }

    @Test
    fun adsIdSwitchOffNeverReadsTheAdvertisingId() {
        val gaid = "38400000-8cf0-11bd-b23e-10b96e40000d"
        val off = rigWith("""{"enabled":true,"auto":{"ads_id":false}}""", granted)
        val offLookup = CountingAdId(AdInfo(gaid, false))
        off.env.adLookup = offLookup
        val offCore = off.core()
        offCore.refreshAdId()
        offCore.onForeground()
        offCore.track("Lead", null, null)
        offCore.flush(force = true)
        assertEquals(0, offLookup.reads)
        for (body in off.transport.bodies) assertFalse(body, body.contains(gaid) || body.contains("gaid"))

        val on = rigWith("""{"enabled":true,"auto":{"ads_id":true}}""", granted)
        val onLookup = CountingAdId(AdInfo(gaid, false))
        on.env.adLookup = onLookup
        val onCore = on.core()
        onCore.refreshAdId()
        onCore.track("Lead", null, null)
        onCore.flush(force = true)
        assertTrue(onLookup.reads >= 1)
        assertEquals(gaid, on.transport.posts.last().getJSONObject("ctx").getJSONObject("ids").getString("gaid"))
    }

    @Test
    fun networkSwitchOffDropsNetworkFromTheContext() {
        fun withNetwork(rig: Rig) {
            val base = FakeEnv().deviceContext()
            rig.env.context = { JSONObject(base.toString()).put("network", JSONObject().put("type", "wifi").put("metered", false)) }
        }
        val off = rigWith("""{"enabled":true,"auto":{"network":false}}""")
        withNetwork(off)
        off.core().flush(force = true)
        assertFalse(off.transport.posts.last().getJSONObject("ctx").has("network"))
        for (row in off.queue.rows) assertFalse(row.ctx.contains("network"))

        val on = rigWith("""{"enabled":true}""")
        withNetwork(on)
        on.core().flush(force = true)
        assertEquals("wifi", on.transport.posts.last().getJSONObject("ctx").getJSONObject("network").getString("type"))
        on.transport.posts.forEach { assertValid(it) }
    }

    @Test
    fun unknownSwitchesAreIgnored() {
        val rig = rigWith("""{"enabled":true,"auto":{"ads_token":false,"conversion":false,"weekday":false}}""")
        val core = rig.core()
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(listOf("Lead"), appEvents(rig).map { it.getString("name") })
    }

    // ---- `rev` ilə tez yeniləmə (8.3) ----------------------------------------------------------

    private fun revRig(cachedRev: Long, responseRev: Long, servedRev: Long): Rig {
        val rig = rigWith("""{"enabled":true,"rev":$cachedRev}""")
        rig.store.put(Core.K_CONFIG_AT, rig.env.time.toString())
        rig.transport.postBody = { """{"ok":true,"accepted":1,"rejected":0,"duplicates":0,"rev":$responseRev}""" }
        rig.transport.configBody = """{"v":1,"key":"$KEY","rev":$servedRev,"enabled":true}"""
        return rig
    }

    @Test
    fun newerRevInTheBatchResponseRefreshesTheConfigOnceAMinute() {
        val rig = revRig(cachedRev = 3, responseRev = 5, servedRev = 5)
        val core = rig.core()
        assertEquals(3L, core.config.rev)
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(1, rig.transport.configCalls)
        assertEquals(5L, core.config.rev)
        assertTrue(rig.transport.urls.last(), rig.transport.urls.last().endsWith("/v1/$KEY/config?sdk=android&v=$SDK_VERSION"))

        // Server konfiqdən böyük rev qaytarmaqda davam edir: bir dəqiqə ərzində ikinci yeniləmə yoxdur (döngə olmur).
        rig.transport.postBody = { """{"ok":true,"accepted":1,"rejected":0,"duplicates":0,"rev":7}""" }
        rig.env.time += 10_000
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(1, rig.transport.configCalls)

        rig.env.time += Core.REV_REFRESH_MIN_MS
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(2, rig.transport.configCalls)
    }

    @Test
    fun revTriggeredRefreshHonoursTheFailureBackoff() {
        val rig = revRig(cachedRev = 3, responseRev = 5, servedRev = 5)
        rig.transport.configStatus = 500
        val core = rig.core()
        // Konfiq ünvanı yıxılıb: 5 ardıcıl uğursuzluq → növbəti cəhd 5 s × 2^4 × 0.8 = 64 s sonra (randomValue 0).
        for (i in 0 until 5) core.refreshConfig(force = true)
        assertEquals(5, rig.transport.configCalls)
        val start = rig.env.time

        // rev ilə tətiklənən yeniləmə `ttl_s`-ə baxmır, amma uğursuzluq fasiləsini gözləyir: sorğu getmir.
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(5, rig.transport.configCalls)

        // 60 s: rev fasiləsi bitib, uğursuzluq fasiləsi (64 s) hələ yox.
        rig.env.time = start + Core.REV_REFRESH_MIN_MS + 1
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(5, rig.transport.configCalls)

        // Hər iki fasilə bitib: yeniləmə gedir və alınır.
        rig.env.time = start + 2 * Core.REV_REFRESH_MIN_MS + 2
        rig.transport.configStatus = 200
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(6, rig.transport.configCalls)
        assertEquals(5L, core.config.rev)
    }

    @Test
    fun equalOrOlderRevDoesNotRefresh() {
        for (responseRev in listOf(3L, 2L, 0L)) {
            val rig = revRig(cachedRev = 3, responseRev = responseRev, servedRev = 3)
            val core = rig.core()
            core.track("Lead", null, null)
            core.flush(force = true)
            assertEquals("rev $responseRev", 0, rig.transport.configCalls)
        }
        // `rev` olmayan və ya yararsız gövdə heç nə etmir.
        val rig = revRig(cachedRev = 3, responseRev = 3, servedRev = 3)
        rig.transport.postBody = { """{"ok":true,"accepted":1,"rev":"9"}""" }
        val core = rig.core()
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(0, rig.transport.configCalls)
    }

    @Test
    fun revIsIgnoredWhenNoConfigHasBeenReceivedYet() {
        // Konfiq heç alınmayıb (razılıq tətbiqdən bildirilib, gözləmə yoxdur): adi yol qalır, cavabın rev-i yeniləmə tətiklimir.
        val rig = Rig(granted, fresh = true)
        rig.transport.postBody = { """{"ok":true,"accepted":1,"rev":5}""" }
        rig.transport.configBody = """{"v":1,"key":"$KEY","rev":5,"enabled":true}"""
        val core = rig.core()
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(1, rig.transport.posts.size)
        assertEquals(0, rig.transport.configCalls)
    }

    @Test
    fun newRulesArriveWithTheRevTriggeredRefresh() {
        val rig = revRig(cachedRev = 1, responseRev = 2, servedRev = 2)
        rig.transport.configBody = """{"v":1,"key":"$KEY","rev":2,"enabled":true,"rules":[{"id":"r","type":"rename","when":{"event":"Lead"},"to":"Prospect"}]}"""
        val core = rig.core()
        core.track("Lead", null, null)
        core.flush(force = true)
        core.track("Lead", null, null)
        core.flush(force = true)
        assertEquals(listOf("Lead", "Prospect"), appEvents(rig).map { it.getString("name") })
    }
}
