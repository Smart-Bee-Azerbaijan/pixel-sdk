package az.smartbee.pixel

import org.json.JSONArray
import org.json.JSONObject

// ---- Event qaydaları (PROTOCOL.md 8.1) -----------------------------------------------------------
//
// Mühərrik təmizdir (nüvədən asılı deyil): konfiqdən oxunan `rules` siyahısı [Rules.parse] ilə normallaşdırılır, hər
// növbəyə qoyulacaq `track` eventi [Rules.apply] ilə keçirilir. Semantika spec/rules.mjs ilə eynidir; ortaq vektorlar
// (spec/vectors/rules.json) RulesVectorsTest-də yoxlanır. Nüvə xüsusiyyətləri qaydalardan ƏVVƏL 6.1 ilə təmizləyir (qayda heç
// vaxt xam dəyər görmür) və nəticəni yenidən təmizləyir (sabitlər və köçürülən dəyərlər də keçir); mühərrik yalnız üst səviyyə
// açarlara baxır, `null` dəyər yox sayılır.

/** `when.prop`-un bir açar üçün operatoru və arqumenti. */
internal class PropTest(val op: String, val arg: Any)

/** Normallaşdırılmış qayda: yalnız SDK-nın tam anladığı qaydalar bu sinfə çevrilir. */
internal class Rule(
    val id: String,
    val type: String,
    /** `when.event`: cari ad bunlardan biri olmalıdır; null — şərt yoxdur. */
    val whenEvent: List<String>?,
    /** `when.platform`: SDK bu platformalardan birində işləməlidir; null — şərt yoxdur. */
    val whenPlatform: List<String>?,
    /** `when.origin`: `code` və ya `auto`; null — şərt yoxdur. */
    val whenOrigin: String?,
    /** `when.prop`: açar → operator; null — şərt yoxdur. */
    val whenProp: Map<String, PropTest>?,
    /** `rename` və `move`: hədəf. */
    val to: String? = null,
    /** `move`: mənbə. */
    val from: String? = null,
    /** `set` və `emit`: yazılan sabitlər (mətn ≤ 256, ədəd və ya boolean). */
    val constants: Map<String, Any>? = null,
    /** `set`: mövcud parametr əvəz olunmur. */
    val keep: Boolean = false,
    /** `unset`: silinən açarlar. */
    val unsetKeys: List<String>? = null,
    /** `sample`: saxlanan pay (0–1). */
    val rate: Double = 0.0,
    /** `emit`: yaradılan eventin adı. */
    val name: String? = null,
    /** `emit`: uyğun gələn eventin xüsusiyyətləri (o andakı halı ilə) köçürülür. */
    val copyProps: Boolean = false,
)

internal object Rules {
    const val TYPE_DROP = "drop"
    const val TYPE_RENAME = "rename"
    const val TYPE_SET = "set"
    const val TYPE_UNSET = "unset"
    const val TYPE_MOVE = "move"
    const val TYPE_SAMPLE = "sample"
    const val TYPE_EMIT = "emit"

    /** Hədlər (spec/rules.mjs LIMITS). */
    const val MAX_RULES = 200
    const val MAX_NAMES = 50
    const val MAX_PROP_KEYS = 10
    const val MAX_IN_VALUES = 50
    const val MAX_CONSTANTS = 20
    const val MAX_CONSTANT_CHARS = 256
    const val MAX_EMITS = 10

    /**
     * Cihazdakı qoruyucu hədd (simvol, `JSONObject.toString()`): serverin əsl 4 KB həddi onun öz serializasiyasına görədir;
     * SDK-nın yoxlaması yalnız qoruyucudur və serverin qəbul etdiyi qaydanı ötürməməlidir, ona görə ikiqatdır.
     */
    const val MAX_RULE_CHARS = 8192

    private val TYPES = setOf(TYPE_DROP, TYPE_RENAME, TYPE_SET, TYPE_UNSET, TYPE_MOVE, TYPE_SAMPLE, TYPE_EMIT)
    private val PLATFORMS = setOf("android", "ios", "web")
    private val ORIGINS = setOf(Core.ORIGIN_CODE, Core.ORIGIN_AUTO)
    private val OPERATORS = setOf("eq", "in", "exists", "gt", "gte", "lt", "lte", "prefix")
    private val COMPARISONS = setOf("gt", "gte", "lt", "lte")
    private val PROP_KEY_RE = Regex("^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$")
    private val RULE_ID_RE = Regex("^[A-Za-z0-9_.:-]{1,64}$")
    private val SEMVER_RE = Regex("^\\d{1,9}\\.\\d{1,9}\\.\\d{1,9}$")

    /** JavaScript tərəfində prototipə toxunan açarlar: `set` / `unset` / `move` / `when.prop` açarı ola bilməz (qayda ötürülür). */
    private val BAD_KEYS = setOf("__proto__", "constructor", "prototype")

    /** JSON ədədinin itkisiz saxladığı ən böyük tam ədəd (2^53): `id` tam ədəd kimi verilibsə bu hədd daxilində olmalıdır. */
    private const val MAX_SAFE_INTEGER = 9_007_199_254_740_991.0

    /** Qaydaların bir event üçün nəticəsi: eventin özü (atılıbsa null) və yaradılan eventlər, növbə sırası ilə. */
    internal class Outcome(val source: Source?, val emitted: List<Emitted>)

    /** Qaydalardan keçmiş mənbə event: son adı və xüsusiyyətləri (boşdursa null). */
    internal class Source(val name: String, val props: MutableMap<String, Any?>?)

    /** `emit` qaydasının yaratdığı event: `origin: rule`, `rule_id` — qaydanın id-si. */
    internal class Emitted(val name: String, val props: MutableMap<String, Any?>?, val ruleId: String)

    // ---- Oxunma --------------------------------------------------------------------------------

    /**
     * Konfiqin `rules` siyahısı → SDK-nın saxladığı qaydalar: anlaşılanlar, sıra ilə, ən çoxu [MAX_RULES]; təkrar id-nin
     * birincisi qalır. Tam anlaşılmayan qayda (naməlum `type`, naməlum `when` üzvü və ya operator, bir açarda iki
     * operator, yararsız və ya çatışmayan üzv, `sdkVersion`-dan yeni və ya oxunmayan `min_sdk`, [MAX_RULE_CHARS]-dən uzun JSON)
     * bütünlüklə ötürülür.
     */
    fun parse(array: JSONArray?, sdkVersion: String): List<Rule> {
        if (array == null) return emptyList()
        val out = ArrayList<Rule>()
        val seen = HashSet<String>()
        for (i in 0 until minOf(array.length(), MAX_RULES)) {
            val rule = parseRule(array.opt(i) as? JSONObject ?: continue, sdkVersion) ?: continue
            if (!seen.add(rule.id)) continue
            out.add(rule)
        }
        return out
    }

    /** Bir xam qayda → normallaşdırılmış qayda; SDK onu ötürməlidirsə null (PROTOCOL.md 8.1 «Validation»). */
    private fun parseRule(raw: JSONObject, sdkVersion: String): Rule? {
        if (raw.toString().length > MAX_RULE_CHARS) return null
        val id = ruleId(raw.opt("id")) ?: return null
        val type = raw.opt("type") as? String ?: return null
        if (type !in TYPES) return null
        if (raw.has("min_sdk")) {
            // Yalnız oxuna bilən `x.y.z` (hər hissə 1–9 rəqəm); oxunmayan dəyər (SDK-nın öz versiyası da) qaydanı tətbiq etmir, ötürür.
            val min = raw.opt("min_sdk") as? String ?: return null
            if (!SEMVER_RE.matches(min)) return null
            val need = Util.version(min) ?: return null
            val have = Util.version(sdkVersion) ?: return null
            if (olderThan(have, need)) return null
        }
        val c = if (raw.has("when")) condition(raw.opt("when")) ?: return null else Condition(null, null, null, null)
        fun rule(
            to: String? = null,
            from: String? = null,
            constants: Map<String, Any>? = null,
            keep: Boolean = false,
            unsetKeys: List<String>? = null,
            rate: Double = 0.0,
            name: String? = null,
            copyProps: Boolean = false,
        ): Rule = Rule(id, type, c.event, c.platform, c.origin, c.prop, to, from, constants, keep, unsetKeys, rate, name, copyProps)
        return when (type) {
            TYPE_DROP -> rule()
            TYPE_RENAME -> rule(to = eventName(raw.opt("to")) ?: return null)
            TYPE_SET -> {
                val props = constants(raw.opt("props"), 1) ?: return null
                val keep = raw.opt("keep")
                if (keep != null && keep !is Boolean) return null
                rule(constants = props, keep = keep == true)
            }
            TYPE_UNSET -> rule(unsetKeys = keyList(raw.opt("props")) ?: return null)
            TYPE_MOVE -> {
                val from = propKey(raw.opt("from")) ?: return null
                val to = propKey(raw.opt("to")) ?: return null
                rule(from = from, to = to)
            }
            TYPE_SAMPLE -> {
                val rate = number(raw.opt("rate")) ?: return null
                if (rate < 0.0 || rate > 1.0) return null
                rule(rate = rate)
            }
            TYPE_EMIT -> {
                val name = eventName(raw.opt("name")) ?: return null
                val props = if (raw.has("props")) constants(raw.opt("props"), 0) ?: return null else emptyMap()
                val copy = raw.opt("copy_props")
                if (copy != null && copy !is Boolean) return null
                rule(name = name, constants = props, copyProps = copy == true)
            }
            else -> null
        }
    }

    /** Oxunmuş `when`: hər üzv null ola bilər (şərt verilməyib). */
    private class Condition(val event: List<String>?, val platform: List<String>?, val origin: String?, val prop: Map<String, PropTest>?)

    /** `when` obyekti → şərt; anlaşılmayan üzv və ya yararsız dəyər üçün null. */
    private fun condition(value: Any?): Condition? {
        val w = value as? JSONObject ?: return null
        var event: List<String>? = null
        var platform: List<String>? = null
        var origin: String? = null
        var prop: Map<String, PropTest>? = null
        for (member in w.keys()) {
            val v = w.opt(member)
            when (member) {
                "event" -> event = names(v, MAX_NAMES) ?: return null
                "platform" -> {
                    val list = list(v)
                    if (list.isEmpty() || !list.all { it is String && it in PLATFORMS }) return null
                    platform = list.map { it as String }
                }
                "origin" -> origin = (v as? String)?.takeIf { it in ORIGINS } ?: return null
                "prop" -> prop = propTests(v) ?: return null
                else -> return null
            }
        }
        return Condition(event, platform, origin, prop)
    }

    /** `when.prop`: 1–[MAX_PROP_KEYS] açar, hər birində düz bir tanınan operator; başqa hal null. */
    private fun propTests(value: Any?): Map<String, PropTest>? {
        val o = value as? JSONObject ?: return null
        if (o.length() == 0 || o.length() > MAX_PROP_KEYS) return null
        val out = LinkedHashMap<String, PropTest>()
        for (key in o.keys()) {
            if (!validKey(key)) return null
            val test = o.opt(key) as? JSONObject ?: return null
            if (test.length() != 1) return null
            val op = test.keys().next()
            if (op !in OPERATORS) return null
            val arg = test.opt(op)
            val valid = when (op) {
                "eq" -> isScalar(arg)
                "in" -> arg is JSONArray && arg.length() in 1..MAX_IN_VALUES && (0 until arg.length()).all { isScalar(arg.opt(it)) }
                "exists" -> arg is Boolean
                "prefix" -> arg is String
                else -> op in COMPARISONS && isNumber(arg)
            }
            if (!valid) return null
            out[key] = PropTest(op, if (arg is JSONArray) (0 until arg.length()).map { arg.opt(it)!! } else arg!!)
        }
        return out
    }

    /**
     * `id`: nümunəyə uyğun mətn və ya təhlükəsiz tam ədəd (onluq mətni); başqa hal null. JSON kitabxanası ədədi Integer,
     * Long, Double və ya BigDecimal kimi verə bilər: hamısı dəyərinə görə yoxlanır (7.0 → "7", 7.5 → yararsız).
     */
    private fun ruleId(value: Any?): String? = when (value) {
        is String -> value.takeIf { RULE_ID_RE.matches(it) }
        is Number -> value.toDouble().takeIf { it.isFinite() && it == Math.floor(it) && Math.abs(it) <= MAX_SAFE_INTEGER }?.toLong()?.toString()
        else -> null
    }

    /** Event adı (PROTOCOL.md 5.2) və ya null. */
    private fun eventName(value: Any?): String? = (value as? String)?.takeIf { Util.NAME_RE.matches(it) }

    private fun propKey(value: Any?): String? = (value as? String)?.takeIf { validKey(it) }

    /** Xüsusiyyət açarı (PROTOCOL.md 8.1 nümunəsi) və prototip açarı deyil. */
    private fun validKey(key: String): Boolean = PROP_KEY_RE.matches(key) && key !in BAD_KEYS

    /** `a` versiyası `b`-dən köhnədir (hər ikisi [Util.version] ilə oxunmuş üç ədəd). */
    private fun olderThan(a: List<Int>, b: List<Int>): Boolean {
        for (i in 0 until 3) if (a[i] != b[i]) return a[i] < b[i]
        return false
    }

    /** Tək dəyər və ya siyahı → siyahı. */
    private fun list(value: Any?): List<Any?> = if (value is JSONArray) (0 until value.length()).map { value.opt(it) } else listOf(value)

    /** Ad və ya adların siyahısı (1–`limit`), hamısı yararlı; başqa hal null. */
    private fun names(value: Any?, limit: Int): List<String>? {
        val list = list(value)
        if (list.isEmpty() || list.size > limit) return null
        return list.map { eventName(it) ?: return null }
    }

    /** Sabitlər obyekti (`min`–[MAX_CONSTANTS] açar; mətn ≤ [MAX_CONSTANT_CHARS], ədəd və ya boolean) və ya null. */
    private fun constants(value: Any?, min: Int): Map<String, Any>? {
        val o = value as? JSONObject ?: return null
        if (o.length() < min || o.length() > MAX_CONSTANTS) return null
        val out = LinkedHashMap<String, Any>()
        for (key in o.keys()) {
            if (!validKey(key)) return null
            val v = o.opt(key)
            if (!isConstant(v)) return null
            out[key] = v!!
        }
        return out
    }

    /** Açarların siyahısı (1–[MAX_CONSTANTS], hamısı yararlı) və ya null. */
    private fun keyList(value: Any?): List<String>? {
        val a = value as? JSONArray ?: return null
        if (a.length() < 1 || a.length() > MAX_CONSTANTS) return null
        return (0 until a.length()).map { propKey(a.opt(it)) ?: return null }
    }

    private fun isNumber(v: Any?): Boolean = v is Number && v.toDouble().isFinite()
    private fun isScalar(v: Any?): Boolean = v is String || v is Boolean || isNumber(v)
    private fun isConstant(v: Any?): Boolean = (v is String && v.length <= MAX_CONSTANT_CHARS) || v is Boolean || isNumber(v)
    private fun number(v: Any?): Double? = if (isNumber(v)) (v as Number).toDouble() else null

    // ---- Tətbiq --------------------------------------------------------------------------------

    /**
     * Qaydaları növbəyə qoyulacaq bir eventə tətbiq edir. `props` — 6.1 təmizliyindən əvvəlki xam xüsusiyyətlər (dəyişdirilmir,
     * nüsxə üzərində işlənir); `origin` — `code` və ya `auto`; `anonId` — `sample` üçün; `platform` — `when.platform` üçün.
     * Nəticə növbə sırası ilə: eventin özü (atılmayıbsa), sonra yaradılanlar (ən çoxu [MAX_EMITS]). Yaradılan eventlərə
     * qaydalar tətbiq olunmur (kaskad yoxdur).
     */
    fun apply(rules: List<Rule>, name: String, props: Map<String, Any?>?, origin: String, anonId: String, platform: String = "android"): Outcome {
        var current = name
        var bag: MutableMap<String, Any?>? = props?.let { LinkedHashMap(it) }
        val emitted = ArrayList<Emitted>()
        var dropped = false
        for (rule in rules) {
            if (!matches(rule, current, bag, origin, platform)) continue
            when (rule.type) {
                TYPE_DROP -> dropped = true
                TYPE_RENAME -> current = rule.to!!
                TYPE_SET -> {
                    // Xüsusiyyəti olmayan eventdə obyekt yaradılır.
                    var target = bag
                    if (target == null) {
                        target = LinkedHashMap()
                        bag = target
                    }
                    for ((key, value) in rule.constants!!) {
                        if (rule.keep && present(target, key)) continue
                        target[key] = value
                    }
                }
                TYPE_UNSET -> bag?.let { b -> for (key in rule.unsetKeys!!) b.remove(key) }
                // `from == to` heç nə etmir (açar silinmir).
                TYPE_MOVE -> bag?.let { b ->
                    if (rule.from != rule.to && present(b, rule.from!!)) {
                        b[rule.to!!] = b[rule.from]
                        b.remove(rule.from)
                    }
                }
                // Eyni quraşdırmada sabit qərar: anon_id və qaydanın id-si ilə FNV-1a (açar səviyyəli `sample` kimi, PROTOCOL.md 8).
                TYPE_SAMPLE -> if (!(Util.fraction(anonId + "|" + rule.id) < rule.rate)) dropped = true
                TYPE_EMIT -> if (emitted.size < MAX_EMITS) {
                    val out = LinkedHashMap<String, Any?>()
                    if (rule.copyProps) bag?.let { out.putAll(it) }
                    for ((key, value) in rule.constants!!) out[key] = value
                    emitted.add(Emitted(rule.name!!, if (out.isEmpty()) null else out, rule.id))
                }
            }
            // İlk `drop` (və ya atan `sample`) eventin işlənməsini bitirir: əvvəlki `emit`-lər qalır.
            if (dropped) break
        }
        val source = if (dropped) null else Source(current, bag?.takeIf { it.isNotEmpty() })
        return Outcome(source, emitted)
    }

    /** `when`-in hər verilən üzvü doğru olmalıdır. */
    private fun matches(rule: Rule, name: String, props: Map<String, Any?>?, origin: String, platform: String): Boolean {
        if (rule.whenEvent != null && name !in rule.whenEvent) return false
        if (rule.whenPlatform != null && platform !in rule.whenPlatform) return false
        if (rule.whenOrigin != null && rule.whenOrigin != origin) return false
        if (rule.whenProp != null) {
            for ((key, test) in rule.whenProp) {
                val has = props != null && present(props, key)
                if (!holds(test, has, if (has) props!![key] else null)) return false
            }
        }
        return true
    }

    /** Açar var və dəyəri `null` deyil (JSON `null` da yox sayılır). */
    private fun present(props: Map<String, Any?>, key: String): Boolean {
        val v = props[key] ?: return false
        return v !== JSONObject.NULL
    }

    private fun holds(test: PropTest, present: Boolean, value: Any?): Boolean = when (test.op) {
        "exists" -> present == test.arg
        "eq" -> present && equal(value, test.arg)
        "in" -> present && (test.arg as List<*>).any { equal(value, it) }
        "gt" -> present && isNumber(value) && (value as Number).toDouble() > (test.arg as Number).toDouble()
        "gte" -> present && isNumber(value) && (value as Number).toDouble() >= (test.arg as Number).toDouble()
        "lt" -> present && isNumber(value) && (value as Number).toDouble() < (test.arg as Number).toDouble()
        "lte" -> present && isNumber(value) && (value as Number).toDouble() <= (test.arg as Number).toDouble()
        "prefix" -> present && value is String && value.startsWith(test.arg as String)
        else -> false
    }

    /** `eq`: mətn və boolean dəqiq, ədədlər ədəd kimi (1 == 1.0); ədəd heç vaxt mətnə bərabər deyil. */
    private fun equal(value: Any?, expected: Any?): Boolean = when {
        isNumber(value) && isNumber(expected) -> (value as Number).toDouble() == (expected as Number).toDouble()
        value is String && expected is String -> value == expected
        value is Boolean && expected is Boolean -> value == expected
        else -> false
    }
}
