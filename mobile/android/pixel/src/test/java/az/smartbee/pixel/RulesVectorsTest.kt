package az.smartbee.pixel

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Event qaydalarının ortaq vektorları (spec/vectors/rules.json, PROTOCOL.md 8.1): hər SDK eyni qaydalardan eyni eventləri
 * çıxarmalıdır. Hər hal `Rules.parse` + `Rules.apply` ilə işlədilir, nəticə faylın yazdığı formaya gətirilir (`props` yoxdursa
 * sahə yoxdur, `origin` yalnız `code`-dan fərqlidirsə, `rule_id` yalnız yaradılan eventlərdə) və `expected` ilə tutuşdurulur.
 */
class RulesVectorsTest {
    private val specDir = File(System.getProperty("spec.dir") ?: error("spec.dir is not set"))

    @Test
    fun everyVectorIsReproduced() {
        val doc = JSONObject(File(specDir, "vectors/rules.json").readText())
        val cases = doc.getJSONArray("cases")
        assertTrue("ən azı 25 hal gözlənilir, var: ${cases.length()}", cases.length() >= 25)
        val failures = ArrayList<String>()
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val event = c.getJSONObject("event")
            // Faylın susmaya görə dəyərləri: sdk 1.2.0, platform ios, anon_id "anon", origin code.
            val rules = Rules.parse(c.getJSONArray("rules"), c.optString("sdk", "1.2.0"))
            val origin = event.optString("origin", Core.ORIGIN_CODE)
            val props = event.optJSONObject("props")?.let { o -> o.keySet().associateWith { o.opt(it) } }
            val outcome = Rules.apply(rules, event.getString("name"), props, origin, c.optString("anon_id", "anon"), c.optString("platform", "ios"))
            val got = JSONArray()
            outcome.source?.let { got.put(normal(it.name, it.props, origin, null)) }
            for (e in outcome.emitted) got.put(normal(e.name, e.props, Core.ORIGIN_RULE, e.ruleId))
            val expected = canonical(c.getJSONArray("expected"))
            val actual = canonical(got)
            if (expected != actual) failures.add("${c.getString("name")}\n    expected: $expected\n    got:      $actual")
        }
        assertTrue("uyğun gəlməyən hallar (${failures.size}):\n" + failures.joinToString("\n"), failures.isEmpty())
    }

    @Test
    fun fractionMatchesTheReferenceImplementation() {
        // spec/test/rules.test.js: FNV-1a, açar səviyyəli `sample` ilə eyni dəyərlər.
        assertEquals(0x811c9dc5L.toDouble() / 4294967296.0, Util.fraction(""), 0.0)
        assertTrue(Util.fraction("anon-0|half") < 0.5)
        assertTrue(Util.fraction("anon-3|half") >= 0.5)
    }

    @Test
    fun minSdkComparisonIsNumericPerPart() {
        val rules = JSONArray()
            .put(JSONObject().put("id", "ten").put("type", "drop").put("min_sdk", "1.10.0"))
            .put(JSONObject().put("id", "two").put("type", "drop").put("min_sdk", "1.2.0"))
        assertEquals(listOf("two"), Rules.parse(rules, "1.2.0").map { it.id })
        assertEquals(listOf("ten", "two"), Rules.parse(rules, "1.10.0").map { it.id })
        assertEquals(emptyList<String>(), Rules.parse(rules, "1.1.9").map { it.id })
    }

    /** Vektorların yazdığı forma: ad, varsa props, `code`-dan fərqli origin, varsa rule_id. */
    private fun normal(name: String, props: Map<String, Any?>?, origin: String, ruleId: String?): JSONObject {
        val o = JSONObject().put("name", name)
        if (props != null) o.put("props", JSONObject(props))
        if (origin != Core.ORIGIN_CODE) o.put("origin", origin)
        if (ruleId != null) o.put("rule_id", ruleId)
        return o
    }

    /**
     * Açarları sıralanmış, ədədləri vahid yazılışlı JSON mətni: JSON kitabxanası ədədi Integer və ya BigDecimal kimi verə
     * bilər (150 və 150.0 eyni dəyərdir), obyektin açar sırası isə müqayisə üçün əhəmiyyətsizdir.
     */
    private fun canonical(value: Any?): String = when {
        value == null || value === JSONObject.NULL -> "null"
        value is JSONObject -> value.keySet().sorted().joinToString(",", "{", "}") { JSONObject.quote(it) + ":" + canonical(value.opt(it)) }
        value is Map<*, *> -> value.keys.map { it.toString() }.sorted().joinToString(",", "{", "}") { JSONObject.quote(it) + ":" + canonical(value[it]) }
        value is JSONArray -> (0 until value.length()).joinToString(",", "[", "]") { canonical(value.opt(it)) }
        value is List<*> -> value.joinToString(",", "[", "]") { canonical(it) }
        value is String -> JSONObject.quote(value)
        value is Boolean -> value.toString()
        value is Number -> {
            val d = value.toDouble()
            if (d.isFinite() && d == Math.floor(d) && Math.abs(d) < 1e15) d.toLong().toString() else d.toString()
        }
        else -> JSONObject.quote(value.toString())
    }
}
