import Foundation

/// Konfiqin `rules` siyahısından oxunmuş, normallaşdırılmış bir event qaydası (PROTOCOL.md 8.1).
struct Rule {
    enum Kind: String {
        case drop
        case rename
        case `set`
        case unset
        case move
        case sample
        case emit
    }

    /// `when.prop`-un bir açarı üçün operator (hər açara dəqiq biri).
    enum Test {
        case eq(Any)
        case within([Any])
        case exists(Bool)
        case gt(Double)
        case gte(Double)
        case lt(Double)
        case lte(Double)
        case prefix(String)
    }

    /// `when` şərti. nil üzv verilməyib deməkdir: hər dəyərə uyğun gəlir.
    struct Condition {
        var events: [String]?
        var platforms: [String]?
        var origin: String?
        var props: [String: Test] = [:]
    }

    var id: String
    var type: Kind
    var when = Condition()
    /// `rename`: yeni ad; `move`: hədəf açar.
    var to: String?
    /// `move`: mənbə açar.
    var from: String?
    /// `set` və `emit`: yazılan sabitlər (mətn, ədəd və ya boolean).
    var constants: [String: Any] = [:]
    /// `set`: mövcud parametr əvəz olunmur.
    var keep = false
    /// `unset`: silinən açarlar.
    var keys: [String] = []
    /// `sample`: saxlanan pay (0–1).
    var rate = 1.0
    /// `emit`: törəmə eventin adı və mənbənin parametrlərinin köçürülməsi.
    var name: String?
    var copyProps = false
}

/// Event qaydaları mühərriki (PROTOCOL.md 8.1). Mənbə semantika spec/rules.mjs-dir, ortaq vektorlar spec/vectors/rules.json:
/// hər SDK eyni qaydalardan eyni eventləri çıxarmalıdır. Nüvənin vəziyyətindən asılı deyil (testlər onu birbaşa çağırır).
enum Rules {
    static let maxRules = 200
    static let maxNames = 50
    static let maxPropKeys = 10
    static let maxInValues = 50
    static let maxConstants = 20
    static let maxConstantChars = 256
    static let maxEmits = 10
    /// Cihazdakı qayda həddi (UTF-16 vahidi, `Util.jsonString` ilə). Əsl 4 KB həddini server öz yazılışı ilə tətbiq edir;
    /// buradakı qoruyucu ondan genişdir ki, `JSONSerialization`-ın `\/` kimi fərqli yazılışı serverin qəbul etdiyi qaydanı
    /// ötürməsin.
    static let maxRuleChars = 8192
    static let platforms: Set<String> = ["android", "ios", "web"]
    static let origins: Set<String> = ["code", "auto"]
    /// JavaScript tərəfində prototipi dəyişə bilən açarlar: parametr açarı kimi qəbul edilmir (qayda ötürülür).
    static let forbiddenPropKeys: Set<String> = ["__proto__", "constructor", "prototype"]
    /// JS-in `Number.isSafeInteger` həddi (2^53 − 1): tam ədəd ID yalnız bu həddə qədər oxunur.
    static let maxSafeInteger = 9_007_199_254_740_991.0

    /// Qaydalardan çıxan bir event: mənbə (`ruleId` nil) və ya törəmə (`ruleId` onu yaradan qaydanın ID-si).
    /// `props` boş olanda nil.
    struct Produced {
        var name: String
        var props: [String: Any]?
        var ruleId: String?
    }

    /// `apply`-ın nəticəsi, növbə sırası ilə: mənbə event (atılıbsa nil), sonra törəmə eventlər.
    struct Outcome {
        var source: Produced?
        var emitted: [Produced]
    }

    // MARK: - Oxunma (konfiq)

    /// Siyahı SDK-nın saxladığı kimi: anladığı qaydalar, sıra ilə, ən çox `maxRules`; təkrar ID-nin birincisi qalır.
    /// Siyahı olmayan dəyər (yoxdur, null, obyekt) boş siyahıdır.
    static func parse(_ raw: Any?, sdkVersion: String) -> [Rule] {
        guard let list = raw as? [Any] else { return [] }
        var out: [Rule] = []
        var seen: Set<String> = []
        for item in list.prefix(maxRules) {
            guard let rule = parseRule(item, sdkVersion: sdkVersion) else { continue }
            if seen.contains(rule.id) { continue }
            seen.insert(rule.id)
            out.append(rule)
        }
        return out
    }

    /// Bir xam qayda → normallaşdırılmış qayda; SDK onu ötməlidirsə nil («Validation»): tanınmayan `type`, tanınmayan `when`
    /// üzvü və ya operator, bir açarda iki operator, yararsız və ya çatışmayan üzv, çatılmayan `min_sdk`, `maxRuleChars`-dan
    /// böyük JSON. Ötürülən qayda heç vaxt qismən tətbiq olunmur.
    static func parseRule(_ item: Any, sdkVersion: String) -> Rule? {
        guard let raw = item as? [String: Any] else { return nil }
        guard let json = Util.jsonString(raw), json.utf16.count <= maxRuleChars else { return nil }
        guard let id = ruleId(raw["id"]) else { return nil }
        guard let typeName = raw["type"] as? String, let type = Rule.Kind(rawValue: typeName) else { return nil }
        if let given = raw["min_sdk"] {
            // `^\d{1,9}\.\d{1,9}\.\d{1,9}$` (`Util.semver` hissəni 9 rəqəmlə məhdudlaşdırır).
            guard let minSdk = given as? String, Util.semver(minSdk) != nil else { return nil }
            // SDK-nın öz versiyası köhnədirsə qayda ötürülür (hissələr ədəd kimi müqayisə olunur).
            if Util.isNewer(minSdk, than: sdkVersion) { return nil }
        }
        guard let when = condition(raw["when"]) else { return nil }
        var rule = Rule(id: id, type: type, when: when)
        switch type {
        case .drop:
            break
        case .rename:
            guard let to = raw["to"] as? String, Util.isValidName(to) else { return nil }
            rule.to = to
        case .set:
            guard let props = constants(raw["props"], min: 1) else { return nil }
            if let given = raw["keep"] {
                guard let keep = Util.bool(given) else { return nil }
                rule.keep = keep
            }
            rule.constants = props
        case .unset:
            guard let keys = keyList(raw["props"]) else { return nil }
            rule.keys = keys
        case .move:
            guard let from = raw["from"] as? String, isPropKey(from) else { return nil }
            guard let to = raw["to"] as? String, isPropKey(to) else { return nil }
            rule.from = from
            rule.to = to
        case .sample:
            guard let rate = finite(raw["rate"]), rate >= 0, rate <= 1 else { return nil }
            rule.rate = rate
        case .emit:
            guard let name = raw["name"] as? String, Util.isValidName(name) else { return nil }
            if let given = raw["props"] {
                guard let props = constants(given, min: 0) else { return nil }
                rule.constants = props
            }
            if let given = raw["copy_props"] {
                guard let copy = Util.bool(given) else { return nil }
                rule.copyProps = copy
            }
            rule.name = name
        }
        return rule
    }

    /// `id`: `^[A-Za-z0-9_.:-]{1,64}$` mətn, və ya tam ədəd (onluq mətni ilə oxunur). Başqası nil.
    private static func ruleId(_ raw: Any?) -> String? {
        if let text = raw as? String { return Util.isValidId(text) ? text : nil }
        guard let number = finite(raw), number == number.rounded(), abs(number) <= maxSafeInteger else { return nil }
        return String(Int64(number))
    }

    /// Sonlu ədəd (boolean deyil); başqası nil.
    private static func finite(_ raw: Any?) -> Double? {
        guard let number = Util.double(raw), number.isFinite else { return nil }
        return number
    }

    /// `^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$` və `forbiddenPropKeys`-dən deyil — `set`, `unset`, `move`, `emit.props` və
    /// `when.prop` açarları (`props`-un üst səviyyəsi).
    static func isPropKey(_ key: String) -> Bool {
        if forbiddenPropKeys.contains(key) { return false }
        let bytes = Array(key.utf8)
        guard let first = bytes.first, bytes.count <= 64 else { return false }
        if !(isAlnum(first) || first == 95) { return false }
        for byte in bytes.dropFirst() where !(isAlnum(byte) || byte == 95 || byte == 46 || byte == 45) { return false }
        return true
    }

    private static func isAlnum(_ byte: UInt8) -> Bool {
        return (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57)
    }

    /// Bir ad və ya ən çox `limit` addan ibarət siyahı (hər biri 5.2 şablonunda); başqası nil.
    private static func names(_ value: Any, limit: Int) -> [String]? {
        let list = value as? [Any] ?? [value]
        if list.isEmpty || list.count > limit { return nil }
        var out: [String] = []
        for item in list {
            guard let name = item as? String, Util.isValidName(name) else { return nil }
            out.append(name)
        }
        return out
    }

    /// `set` / `emit`-in `props` obyekti: `min`–`maxConstants` açar, hər biri açar şablonunda və sabit dəyərli.
    private static func constants(_ raw: Any?, min: Int) -> [String: Any]? {
        guard let object = raw as? [String: Any] else { return nil }
        if object.count < min || object.count > maxConstants { return nil }
        for (key, value) in object {
            guard isPropKey(key), isConstant(value) else { return nil }
        }
        return object
    }

    /// Sabit: ən çox `maxConstantChars` simvolluq mətn, sonlu ədəd və ya boolean.
    private static func isConstant(_ value: Any) -> Bool {
        guard let found = scalar(value) else { return false }
        if case .text(let text) = found { return text.utf16.count <= maxConstantChars }
        return true
    }

    /// `unset`-in `props` siyahısı: 1–`maxConstants` açar.
    private static func keyList(_ raw: Any?) -> [String]? {
        guard let list = raw as? [Any], list.count >= 1, list.count <= maxConstants else { return nil }
        var out: [String] = []
        for item in list {
            guard let key = item as? String, isPropKey(key) else { return nil }
            out.append(key)
        }
        return out
    }

    /// `when` şərti; anlaşılmayanda nil. Yoxdursa boş şərt (hər eventə uyğun gəlir); obyekt olmayan dəyər anlaşılmır.
    private static func condition(_ raw: Any?) -> Rule.Condition? {
        var out = Rule.Condition()
        guard let given = raw else { return out }
        guard let when = given as? [String: Any] else { return nil }
        for (member, value) in when {
            switch member {
            case "event":
                guard let list = names(value, limit: maxNames) else { return nil }
                out.events = list
            case "platform":
                let list = value as? [Any] ?? [value]
                if list.isEmpty { return nil }
                var platforms: [String] = []
                for item in list {
                    guard let platform = item as? String, Rules.platforms.contains(platform) else { return nil }
                    platforms.append(platform)
                }
                out.platforms = platforms
            case "origin":
                guard let origin = value as? String, Rules.origins.contains(origin) else { return nil }
                out.origin = origin
            case "prop":
                guard let object = value as? [String: Any], !object.isEmpty, object.count <= maxPropKeys else { return nil }
                var tests: [String: Rule.Test] = [:]
                for (key, spec) in object {
                    guard isPropKey(key), let test = parseTest(spec) else { return nil }
                    tests[key] = test
                }
                out.props = tests
            default:
                // Tanınmayan üzv: qayda bütöv ötürülür (yeni SDK onu tanıya bilər).
                return nil
            }
        }
        return out
    }

    /// Bir açarın operatoru: dəqiq bir üzvlü obyekt, üzv tanınan operator, arqumenti ona uyğun.
    private static func parseTest(_ raw: Any) -> Rule.Test? {
        guard let object = raw as? [String: Any], object.count == 1, let op = object.keys.first, let arg = object[op] else { return nil }
        switch op {
        case "eq":
            guard scalar(arg) != nil else { return nil }
            return .eq(arg)
        case "in":
            guard let list = arg as? [Any], list.count >= 1, list.count <= maxInValues else { return nil }
            for item in list where scalar(item) == nil { return nil }
            return .within(list)
        case "exists":
            guard let flag = Util.bool(arg) else { return nil }
            return .exists(flag)
        case "gt":
            guard let number = finite(arg) else { return nil }
            return .gt(number)
        case "gte":
            guard let number = finite(arg) else { return nil }
            return .gte(number)
        case "lt":
            guard let number = finite(arg) else { return nil }
            return .lt(number)
        case "lte":
            guard let number = finite(arg) else { return nil }
            return .lte(number)
        case "prefix":
            guard let text = arg as? String else { return nil }
            return .prefix(text)
        default:
            return nil
        }
    }

    // MARK: - Tətbiq (event)

    /// Mühərrikin nəticəsi (və ya `Util.cleanObject`-in çıxışı) yenidən `Util.cleanObject` girişi kimi.
    static func cleanable(_ props: [String: Any]?) -> [String: Any?]? {
        guard let props = props else { return nil }
        let promoted: [String: Any?] = props
        return promoted
    }

    /// Növbəyə düşməyə hazırlanan bir `track` eventi üzərində qaydaları sıra ilə işlədir. `props`: 6.1 ilə artıq təmizlənmiş
    /// parametrlər (yalnız üst səviyyə baxılır; JSON `null` dəyər olmayan parametr sayılır) — nüvə nəticəni yenidən təmizləyir,
    /// qaydanın yazdığı dəyər tətbiqin yazdığı kimi süzülür; `origin`: `code` və ya `auto`; `anonId`: `sample` üçün.
    /// Nəticə növbə sırası ilə: event özü (atılmayıbsa), sonra törəmə eventlər (ən çox `maxEmits`). Törəmə eventlər
    /// qaydalardan keçmir (kaskad yoxdur); ilk `drop` (və ya atan `sample`) emalı bitirir, əvvəlki törəmələr qalır.
    static func apply(_ rules: [Rule], name: String, props: [String: Any]?, origin: String, anonId: String, platform: String = "ios") -> Outcome {
        var name = name
        var props = props
        var emitted: [Produced] = []
        var dropped = false
        for rule in rules {
            if !matches(rule, name: name, props: props, origin: origin, platform: platform) { continue }
            switch rule.type {
            case .drop:
                dropped = true
            case .rename:
                if let to = rule.to { name = to }
            case .set:
                var next = props ?? [:]
                for (key, value) in rule.constants {
                    if rule.keep, present(next, key) { continue }
                    next[key] = value
                }
                props = next
            case .unset:
                if var next = props {
                    for key in rule.keys { next[key] = nil }
                    props = next
                }
            case .move:
                // Eyni açara daşıma heç nə etmir (açar silinmir).
                if var next = props, let from = rule.from, let to = rule.to, from != to, present(next, from) {
                    next[to] = next[from]
                    next[from] = nil
                    props = next
                }
            case .sample:
                // Açar üzrə seçmə ilə eyni funksiya (FNV-1a), mətn `anon_id|id` (PROTOCOL.md 8.1).
                if !(Util.fraction(anonId + "|" + rule.id) < rule.rate) { dropped = true }
            case .emit:
                if emitted.count < maxEmits {
                    var out: [String: Any] = [:]
                    if rule.copyProps, let current = props { out = current }
                    for (key, value) in rule.constants { out[key] = value }
                    emitted.append(Produced(name: rule.name ?? name, props: out.isEmpty ? nil : out, ruleId: rule.id))
                }
            }
            if dropped { break }
        }
        var source: Produced?
        if !dropped {
            var remaining = props
            if let current = remaining, current.isEmpty { remaining = nil }
            source = Produced(name: name, props: remaining, ruleId: nil)
        }
        return Outcome(source: source, emitted: emitted)
    }

    /// Parametr var: açar mövcuddur və dəyəri JSON `null` deyil.
    private static func present(_ props: [String: Any], _ key: String) -> Bool {
        guard let value = props[key] else { return false }
        return !(value is NSNull)
    }

    /// `when`-in verilmiş hər üzvü ödənməlidir.
    private static func matches(_ rule: Rule, name: String, props: [String: Any]?, origin: String, platform: String) -> Bool {
        let when = rule.when
        if let events = when.events, !events.contains(name) { return false }
        if let platforms = when.platforms, !platforms.contains(platform) { return false }
        if let wanted = when.origin, wanted != origin { return false }
        for (key, test) in when.props {
            var value: Any?
            if let current = props, let found = current[key], !(found is NSNull) { value = found }
            if !holds(test, value) { return false }
        }
        return true
    }

    /// Operator parametr üçün ödənir. `value` nil: parametr yoxdur (və ya `null`) — yalnız `exists: false` ödənir.
    private static func holds(_ test: Rule.Test, _ value: Any?) -> Bool {
        switch test {
        case .exists(let wanted):
            return (value != nil) == wanted
        case .eq(let expected):
            guard let value = value else { return false }
            return equal(value, expected)
        case .within(let list):
            guard let value = value else { return false }
            for item in list where equal(value, item) { return true }
            return false
        case .gt(let bound):
            guard let number = numeric(value) else { return false }
            return number > bound
        case .gte(let bound):
            guard let number = numeric(value) else { return false }
            return number >= bound
        case .lt(let bound):
            guard let number = numeric(value) else { return false }
            return number < bound
        case .lte(let bound):
            guard let number = numeric(value) else { return false }
            return number <= bound
        case .prefix(let prefix):
            guard let value = value, let text = value as? String else { return false }
            return Array(text.utf16).starts(with: Array(prefix.utf16))
        }
    }

    /// Skalyar dəyər: mətn, sonlu ədəd və ya boolean. Obyekt, siyahı, `null` və başqa növlər üçün nil.
    private enum Scalar {
        case text(String)
        case number(Double)
        case flag(Bool)
    }

    private static func scalar(_ value: Any) -> Scalar? {
        if let text = value as? String { return .text(text) }
        if let number = value as? NSNumber {
            if Util.isBool(number) { return .flag(number.boolValue) }
            let double = number.doubleValue
            return double.isFinite ? .number(double) : nil
        }
        return nil
    }

    /// Parametrin ədəd dəyəri (mətn çevrilmir, boolean ədəd deyil); yoxdursa nil.
    private static func numeric(_ value: Any?) -> Double? {
        guard let value = value, let found = scalar(value) else { return nil }
        if case .number(let number) = found { return number }
        return nil
    }

    /// `eq`: mətn və boolean dəqiq (mətn UTF-16 vahidləri ilə, JS `===` kimi), ədəd ədəd kimi (1 == 1.0); ədəd heç vaxt
    /// mətnə və ya boolean-a bərabər deyil.
    private static func equal(_ value: Any, _ expected: Any) -> Bool {
        guard let a = scalar(value), let b = scalar(expected) else { return false }
        switch (a, b) {
        case (.text(let x), .text(let y)):
            return Array(x.utf16) == Array(y.utf16)
        case (.number(let x), .number(let y)):
            return x == y
        case (.flag(let x), .flag(let y)):
            return x == y
        default:
            return false
        }
    }
}
