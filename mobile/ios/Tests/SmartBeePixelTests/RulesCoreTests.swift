import Foundation
import XCTest
@testable import SmartBeePixel

private let rulesKey = "demo0ios01"

private final class RulesStore: Store {
    var map: [String: String] = [:]
    func get(_ key: String) -> String? { return map[key] }
    func put(_ key: String, _ value: String) { map[key] = value }
    func remove(_ key: String) { map[key] = nil }
}

private final class RulesQueue: EventQueue {
    var rows: [QueuedEvent] = []
    private var nextId: Int64 = 1
    func add(ctx: String, payload: String) {
        rows.append(QueuedEvent(id: nextId, ctx: ctx, payload: payload))
        nextId += 1
    }
    func peek(_ limit: Int) -> [QueuedEvent] { return Array(rows.prefix(limit)) }
    func remove(_ ids: [Int64]) { rows.removeAll { ids.contains($0.id) } }
    var count: Int { return rows.count }
    func trim(_ max: Int) { if rows.count > max { rows.removeFirst(rows.count - max) } }
    func clear() { rows.removeAll() }
    func update(_ change: (QueuedEvent) -> (ctx: String, payload: String)?) {
        rows = rows.map { row in
            guard let fresh = change(row) else { return row }
            return QueuedEvent(id: row.id, ctx: fresh.ctx, payload: fresh.payload)
        }
    }
}

private final class RulesTransport: Transport {
    /// Qəbul olunmuş toplular.
    var raw: [String] = []
    var urls: [String] = []
    var status = 200
    /// Qəbul cavabının gövdəsi (`install`, `rev`; PROTOCOL.md 5.6).
    var postBody: String?
    /// Konfiq sorğusunun cavabı: status və (200-də) gövdə.
    var configStatus = 200
    var configBody: String?
    var configCalls = 0

    func post(url: String, json: String) -> HttpResult {
        urls.append(url)
        let accepted = status >= 200 && status <= 299
        if accepted { raw.append(json) }
        return HttpResult(status: status, body: accepted ? postBody : nil)
    }

    func get(url: String, etag: String?) -> HttpResult {
        configCalls += 1
        urls.append(url)
        return HttpResult(status: configStatus, body: configStatus == 200 ? configBody : nil, etag: "W/\"1\"")
    }

    var posts: [[String: Any]] { return raw.compactMap { Util.parseObject($0) } }
    var events: [[String: Any]] { return posts.flatMap { $0["events"] as? [[String: Any]] ?? [] } }
    var names: [String] {
        return events.map { ($0["type"] as? String) == "track" ? ($0["name"] as? String ?? "?") : ($0["type"] as? String ?? "?") }
    }
    /// Bu adla göndərilmiş eventlər.
    func named(_ name: String) -> [[String: Any]] { return events.filter { ($0["name"] as? String) == name } }
}

private final class RulesEnv: Env {
    var time: Int64 = 1_795_590_000_000
    private var counter = 0
    var logs: [String] = []
    var attStatus: String?
    var idfa: String?
    var attNeeded = false
    /// `advertising` çağırışlarının `includeId` dəyərləri.
    var adCalls: [Bool] = []
    /// Apple Search Ads nişanı; susmaya görə yoxdur.
    var adsToken: String?
    var tokenCalls = 0

    func attRequired() -> Bool { return attNeeded }
    func random() -> Double { return 0.0 }
    func advertising(includeId: Bool) -> AdvertisingInfo {
        adCalls.append(includeId)
        return AdvertisingInfo(status: attStatus, idfa: idfa)
    }
    func attributionToken() -> String? {
        tokenCalls += 1
        return adsToken
    }
    func now() -> Int64 { return time }
    func uuid() -> String {
        counter += 1
        let tail = String(counter)
        return "00000000-0000-4000-8000-" + String(repeating: "0", count: 12 - tail.count) + tail
    }
    func log(_ message: String) { logs.append(message) }
    func deviceContext() -> [String: Any] {
        return [
            "locale": "az-AZ", "tz": "Asia/Baku",
            "screen": ["w": 1179, "h": 2556, "density": 3.0],
            "app": ["id": "az.smartbee.demo", "version": "1.2.3", "build": "45"],
            "os": ["name": "iOS", "version": "18.1"],
            "device": ["manufacturer": "Apple", "model": "iPhone16,1", "type": "phone"],
            "ids": ["idfv": "6D92078A-8246-4BA4-AE5B-76104861E7DC"],
            "network": ["type": "wifi"],
        ]
    }
}

/// SKAdNetwork çağırışlarını qeyd edən saxta (iOS 14+ kimi).
private final class RulesSpy: ConversionCaller {
    var available = true
    var calls: [(fine: Int, coarse: String?, lock: Bool)] = []
    func update(fine: Int, coarse: String?, lockWindow: Bool, log: @escaping (String) -> Void) {
        calls.append((fine: fine, coarse: coarse, lock: lockWindow))
    }
}

/// Razılıq verilmiş, konfiqi keşlənmiş tətbiqin ilk açılışı (`SessionStart` və `AppInstall` avtomatik gedir; testlər adla
/// filtrləyir). `config`: keşdəki konfiq və konfiq sorğusunun cavabı (JSON).
private final class RulesRig {
    let store = RulesStore()
    let queue = RulesQueue()
    let transport = RulesTransport()
    let env = RulesEnv()
    let gate = ConsentGate()
    let spy = RulesSpy()
    let options: SmartBeeOptions

    init(config: String, options: SmartBeeOptions = SmartBeeOptions(consent: SmartBeeConsent(analytics: true, ads: true), debug: true)) {
        self.options = options
        store.map[Core.Keys.binding] = Core.binding(key: rulesKey, endpoint: options.endpoint)
        store.map[Core.Keys.config] = config
        transport.configBody = config
    }

    func core() -> Core {
        let core = Core(key: rulesKey, options: options, store: store, queue: queue, transport: transport, env: env, gate: gate, conversion: spy)
        core.start()
        return core
    }
}

/// Konfiq JSON-u: `rules` siyahısı və əlavə sahələr (`auto`, `blocked_events`, `skan`, `rev`).
private func config(rules: [[String: Any]] = [], extra: [String: Any] = [:]) -> String {
    var object: [String: Any] = ["enabled": true, "rules": rules]
    for (name, value) in extra { object[name] = value }
    return Util.jsonString(object) ?? "{}"
}

private let renameLead: [String: Any] = ["id": "r", "type": "rename", "when": ["event": "Lead"], "to": "Registration"]

/// Event qaydaları nüvədə (PROTOCOL.md 8.1), mənbə açarları (8.2) və `rev` ilə tez yeniləmə (8.3).
final class RulesCoreTests: XCTestCase {
    private func dict(_ value: Any?) -> [String: Any] { return value as? [String: Any] ?? [:] }

    // MARK: - Qaydalar `track`-da (8.1)

    func testRemoteConfigParsesRulesAndRevision() {
        let rules: [[String: Any]] = [["id": "a", "type": "drop"], ["id": "bad", "type": "nope"], ["id": "m", "type": "drop", "min_sdk": "99.0.0"]]
        let parsed = RemoteConfig.parse(config(rules: rules, extra: ["rev": 12]))
        XCTAssertEqual(parsed?.rev, 12)
        XCTAssertEqual(parsed?.rules.map { $0.id }, ["a"])
        XCTAssertEqual(RemoteConfig.parse("{\"enabled\":true}")?.rev, 0)
        XCTAssertEqual(RemoteConfig.parse("{\"enabled\":true}")?.rules.count, 0)
        let odd = RemoteConfig.parse("{\"enabled\":true,\"rules\":\"x\",\"rev\":-1}")
        XCTAssertEqual(odd?.rules.count, 0)
        XCTAssertEqual(odd?.rev, 0)
    }

    func testRenameQueuesTheNewName() {
        let rig = RulesRig(config: config(rules: [renameLead]))
        let core = rig.core()
        core.track("Lead", props: ["a": 1], eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.named("Lead").count, 0)
        let renamed = rig.transport.named("Registration")
        XCTAssertEqual(renamed.count, 1)
        XCTAssertEqual(dict(renamed.first?["props"])["a"] as? Int, 1)
        XCTAssertNil(renamed.first?["origin"])
        XCTAssertNil(renamed.first?["rule_id"])
    }

    func testEmitQueuesASecondEventWithRuleOriginSameTsAndNextSeq() {
        let rules: [[String: Any]] = [[
            "id": "big", "type": "emit", "when": ["event": "Purchase", "prop": ["value": ["gte": 100]]],
            "name": "BigPurchase", "copy_props": true, "props": ["tier": "high"],
        ]]
        let rig = RulesRig(config: config(rules: rules))
        let core = rig.core()
        core.track("Purchase", props: ["value": 150, "currency": "AZN"], eventId: "order:1")
        core.flush(force: true)
        XCTAssertEqual(rig.transport.names, ["SessionStart", "AppInstall", "Purchase", "BigPurchase"])
        let source = rig.transport.events[2]
        let emitted = rig.transport.events[3]
        // Tətbiqin `eventId`-si mənbədə; törəmənin ID-si `eventId:rule_id` (təkrar göndərişdə dublikat tanınsın).
        XCTAssertEqual(source["id"] as? String, "order:1")
        XCTAssertNil(source["origin"])
        XCTAssertNil(source["rule_id"])
        XCTAssertEqual(emitted["origin"] as? String, "rule")
        XCTAssertEqual(emitted["rule_id"] as? String, "big")
        XCTAssertEqual(emitted["id"] as? String, "order:1:big")
        XCTAssertTrue(Util.isValidId(emitted["id"] as? String ?? ""))
        XCTAssertEqual(emitted["ts"] as? String, source["ts"] as? String)
        XCTAssertEqual(emitted["seq"] as? Int, (source["seq"] as? Int ?? -5) + 1)
        XCTAssertEqual(emitted["session_id"] as? String, source["session_id"] as? String)
        XCTAssertEqual(emitted["anon_id"] as? String, source["anon_id"] as? String)
        let props = dict(emitted["props"])
        XCTAssertEqual(props["value"] as? Int, 150)
        XCTAssertEqual(props["currency"] as? String, "AZN")
        XCTAssertEqual(props["tier"] as? String, "high")
        XCTAssertNil(dict(source["props"])["tier"])
    }

    func testEmittedEventIdDerivesFromTheCustomEventIdOnlyWhenItFits() {
        let emit: [String: Any] = ["id": "big", "type": "emit", "when": ["event": "Purchase"], "name": "BigPurchase"]
        let rig = RulesRig(config: config(rules: [emit]))
        let core = rig.core()
        // Uzun `eventId`: `eventId:rule_id` 64 simvolu keçir → yeni UUID.
        let long = String(repeating: "a", count: 62)
        core.track("Purchase", props: nil, eventId: long)
        // `eventId` yoxdur: yeni UUID.
        core.track("Purchase", props: nil, eventId: nil)
        // Yararsız `eventId`: hər ikisi yeni UUID.
        core.track("Purchase", props: nil, eventId: "bad id!")
        core.flush(force: true)
        let purchases = rig.transport.named("Purchase")
        let big = rig.transport.named("BigPurchase")
        XCTAssertEqual(purchases.count, 3)
        XCTAssertEqual(big.count, 3)
        XCTAssertEqual(purchases[0]["id"] as? String, long)
        var ids: Set<String> = []
        for event in big {
            let id = event["id"] as? String ?? ""
            XCTAssertTrue(id.hasPrefix("00000000-0000-4000-8000-"), id)
            ids.insert(id)
        }
        for event in purchases.dropFirst() {
            let id = event["id"] as? String ?? ""
            XCTAssertTrue(id.hasPrefix("00000000-0000-4000-8000-"), id)
            ids.insert(id)
        }
        XCTAssertEqual(ids.count, 5, "hər UUID fərqlidir")
        XCTAssertEqual(rig.env.logs.filter { $0.contains("invalid eventId") }.count, 1, "xəbərdarlıq yalnız mənbə üçün bir dəfə")
    }

    func testParametersAreCleanedBeforeRulesAndAgainAfter() {
        // Qaydalar yalnız təmiz parametrləri görür: gizli açar başqa ada daşına, dəyəri event adına sızdırıla bilməz;
        // qaydanın yazdığı sabit də ikinci təmizləmədən keçir.
        let rules: [[String: Any]] = [
            ["id": "mv", "type": "move", "from": "password", "to": "p"],
            ["id": "pin", "type": "emit", "when": ["prop": ["pin": ["eq": "1234"]]], "name": "PinIs1234"],
            ["id": "cp", "type": "emit", "when": ["event": "Lead"], "name": "Copy", "copy_props": true, "props": ["token": "t-1"]],
        ]
        let rig = RulesRig(config: config(rules: rules))
        let core = rig.core()
        core.track("Lead", props: ["password": "hunter2", "pin": "1234", "keep": 1], eventId: nil)
        core.flush(force: true)
        let lead = dict(rig.transport.named("Lead").first?["props"])
        XCTAssertEqual(Array(lead.keys), ["keep"])
        XCTAssertEqual(rig.transport.named("PinIs1234").count, 0)
        let copy = dict(rig.transport.named("Copy").first?["props"])
        XCTAssertEqual(Array(copy.keys), ["keep"])
        XCTAssertFalse(rig.transport.raw.joined().contains("hunter2"))
    }

    func testDropQueuesNothing() {
        let rig = RulesRig(config: config(rules: [["id": "d", "type": "drop", "when": ["event": "Debug"]]]))
        let core = rig.core()
        let before = rig.queue.count
        core.track("Debug", props: ["x": 1], eventId: nil)
        XCTAssertEqual(rig.queue.count, before)
        core.track("Lead", props: nil, eventId: nil)
        XCTAssertEqual(rig.queue.count, before + 1)
    }

    func testBlockedEventsApplyToTheFinalName() {
        // Köhnə ad bloklanıb, yeni ad yox: event yeni adla gedir.
        let renamed = RulesRig(config: config(rules: [renameLead], extra: ["blocked_events": ["Lead"]]))
        let core = renamed.core()
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(renamed.transport.named("Registration").count, 1)
        XCTAssertEqual(renamed.transport.named("Lead").count, 0)

        // Yeni ad bloklanıb: heç nə növbəyə düşmür.
        let blocked = RulesRig(config: config(rules: [renameLead], extra: ["blocked_events": ["Registration"]]))
        let blockedCore = blocked.core()
        let before = blocked.queue.count
        blockedCore.track("Lead", props: nil, eventId: nil)
        XCTAssertEqual(blocked.queue.count, before)

        // Törəmə event də bloklanır; mənbə qalır.
        let emit: [String: Any] = ["id": "e", "type": "emit", "when": ["event": "Lead"], "name": "Derived"]
        let emitBlocked = RulesRig(config: config(rules: [emit], extra: ["blocked_events": ["Derived"]]))
        let emitCore = emitBlocked.core()
        emitCore.track("Lead", props: nil, eventId: nil)
        emitCore.flush(force: true)
        XCTAssertEqual(emitBlocked.transport.named("Lead").count, 1)
        XCTAssertEqual(emitBlocked.transport.named("Derived").count, 0)
    }

    func testRuleWrittenParametersAreCleanedLikeAppParameters() {
        let rules: [[String: Any]] = [["id": "s", "type": "set", "when": ["event": "Lead"], "props": ["email": "a@b.az", "tier": "gold"]]]
        let rig = RulesRig(config: config(rules: rules))
        let core = rig.core()
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        let props = dict(rig.transport.named("Lead").first?["props"])
        XCTAssertNil(props["email"], "qayda 6.1 təmizləməsini keçə bilmir")
        XCTAssertEqual(props["tier"] as? String, "gold")
        XCTAssertFalse(rig.transport.raw.joined().contains("a@b.az"))
    }

    func testRulesSeeCleanedPropsAndNilIsMissing() {
        // Qaydalar təmizlənmiş parametrləri görür: `email` artıq silinib, şərt onu görmür; nil dəyər olmayan sayılır, amma
        // göndərilən eventdə əvvəlki kimi JSON null olaraq qalır (qaydasız davranışla eyni).
        let rules: [[String: Any]] = [
            ["id": "e", "type": "set", "when": ["prop": ["email": ["exists": true]]], "props": ["marked": true]],
            ["id": "n", "type": "set", "when": ["prop": ["nothing": ["exists": false]]], "props": ["unmarked": true]],
        ]
        let rig = RulesRig(config: config(rules: rules))
        let core = rig.core()
        let props: [String: Any?] = ["email": "a@b.az", "nothing": nil]
        core.track("Lead", props: props, eventId: nil)
        core.flush(force: true)
        let out = dict(rig.transport.named("Lead").first?["props"])
        XCTAssertNil(out["marked"], "qayda silinmiş açarı görmür")
        XCTAssertEqual(out["unmarked"] as? Bool, true)
        XCTAssertNil(out["email"])
        XCTAssertTrue(out["nothing"] is NSNull)
    }

    func testRulesApplyToAutomaticEventsButNotToIdentify() {
        let rules: [[String: Any]] = [["id": "a", "type": "set", "when": ["origin": "auto"], "props": ["automatic": true]]]
        let rig = RulesRig(config: config(rules: rules))
        let core = rig.core()
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(dict(rig.transport.named("AppInstall").first?["props"])["automatic"] as? Bool, true)
        XCTAssertEqual(dict(rig.transport.named("SessionStart").first?["props"])["automatic"] as? Bool, true)
        XCTAssertNil(rig.transport.named("Lead").first?["props"])

        // Hər şeyi atan qayda: avtomatik eventlər də atılır, `identify` qaydalardan keçmir.
        let all = RulesRig(config: config(rules: [["id": "d", "type": "drop"]]))
        let allCore = all.core()
        XCTAssertEqual(all.queue.count, 0)
        allCore.identify("user-1", traits: nil)
        XCTAssertEqual(all.queue.count, 1)
        allCore.flush(force: true)
        XCTAssertEqual(all.transport.names, ["identify"])
    }

    func testConversionSchemaCountsTheFinalEvents() {
        let skan: [String: Any] = ["fine": [["event": "Registration", "value": 7], ["event": "Derived", "value": 9]]]
        let emit: [String: Any] = ["id": "e", "type": "emit", "when": ["event": "Registration"], "name": "Derived"]
        let rig = RulesRig(config: config(rules: [renameLead, emit], extra: ["skan": skan]))
        let core = rig.core()
        // Başlanğıc: sxemli konfiq → qeydiyyat (incə 0).
        XCTAssertEqual(rig.spy.calls.count, 1)
        XCTAssertEqual(rig.spy.calls.first?.fine, 0)
        core.track("Lead", props: nil, eventId: nil)
        // Mənbə (Registration → 7), sonra törəmə (Derived → 9); «Lead» sxemdə yoxdur.
        XCTAssertEqual(rig.spy.calls.count, 3)
        XCTAssertEqual(rig.spy.calls[1].fine, 7)
        XCTAssertEqual(rig.spy.calls[2].fine, 9)
    }

    // MARK: - Mənbə açarları (8.2)

    func testAdsTokenSwitchOffSkipsTheAttributionToken() {
        let off = RulesRig(config: config(extra: ["auto": ["ads_token": false]]))
        off.env.adsToken = "token-off"
        off.core().flush(force: true)
        XCTAssertEqual(off.env.tokenCalls, 0)
        XCTAssertEqual(off.transport.named("AppInstall").count, 1)
        XCTAssertNil(off.transport.named("AppInstall").first?["props"])

        let on = RulesRig(config: config(extra: ["auto": ["ads_token": true]]))
        on.env.adsToken = "token-on"
        on.core().flush(force: true)
        XCTAssertEqual(on.env.tokenCalls, 1)
        XCTAssertEqual(dict(on.transport.named("AppInstall").first?["props"])[Core.adsTokenProp] as? String, "token-on")

        let absent = RulesRig(config: config())
        absent.env.adsToken = "token-absent"
        absent.core().flush(force: true)
        XCTAssertEqual(absent.env.tokenCalls, 1)
        XCTAssertEqual(dict(absent.transport.named("AppInstall").first?["props"])[Core.adsTokenProp] as? String, "token-absent")
    }

    func testDeferredLinkSwitchOffIgnoresTheResponseLink() {
        let install: [String: Any] = ["click_id": "a1b2c3d4e5f6g7h8", "method": "referrer", "deep_link": "/promo/summer", "campaign": ["utm_source": "fb"]]
        let body = Util.jsonString(["ok": true, "accepted": 2, "rejected": 0, "duplicates": 0, "install": install]) ?? "{}"

        let off = RulesRig(config: config(extra: ["auto": ["deferred_link": false]]))
        off.transport.postBody = body
        let offCore = off.core()
        var received = 0
        offCore.onDeferredDeepLink { _, _ in received += 1 }
        offCore.flush(force: true)
        XCTAssertEqual(received, 0)
        XCTAssertNil(off.store.map[Core.Keys.installLink])
        // Cavabın qalanı yenə emal olunur: üsul və ilk toxunuş kampaniyası saxlanır.
        XCTAssertEqual(off.store.map[Core.Keys.installMethod], "referrer")
        XCTAssertNotNil(off.store.map[Core.Keys.campaign])
        offCore.onDeferredDeepLink { _, _ in received += 1 }
        XCTAssertEqual(received, 0)

        let on = RulesRig(config: config())
        on.transport.postBody = body
        let onCore = on.core()
        var links: [String] = []
        onCore.onDeferredDeepLink { link, _ in links.append(link) }
        onCore.flush(force: true)
        XCTAssertEqual(links, ["/promo/summer"])

        // Açar söndürülübsə əvvəl saxlanmış (hələ verilməmiş) keçid də silinir: açar sonra yenidən açılsa da verilmir.
        let stale = RulesRig(config: config(extra: ["auto": ["deferred_link": false]]))
        stale.store.map[Core.Keys.installMethod] = "referrer"
        stale.store.map[Core.Keys.installLink] = "/old"
        let staleCore = stale.core()
        XCTAssertNil(stale.store.map[Core.Keys.installLink])
        var late = 0
        staleCore.onDeferredDeepLink { _, _ in late += 1 }
        XCTAssertEqual(late, 0)
        stale.transport.configBody = config()
        staleCore.refreshConfig()
        XCTAssertTrue(staleCore.config.auto("deferred_link"))
        XCTAssertEqual(late, 0)
        XCTAssertNil(stale.store.map[Core.Keys.installLink])
    }

    func testConversionSwitchOffStopsSchemaAndRegistrationButNotTheMethod() {
        let skan: [String: Any] = ["fine": [["event": "Lead", "value": 7]]]
        let off = RulesRig(config: config(extra: ["skan": skan, "auto": ["conversion": false]]))
        let core = off.core()
        XCTAssertEqual(off.spy.calls.count, 0, "SDK özü qeydiyyatdan keçmir")
        core.track("Lead", props: nil, eventId: nil)
        XCTAssertEqual(off.spy.calls.count, 0, "sxem qiymətləndirilmir")
        XCTAssertNil(off.store.map[Core.Keys.skanCounters])
        core.updateConversionValue(5, coarse: "medium", lockWindow: false)
        XCTAssertEqual(off.spy.calls.count, 1)
        XCTAssertEqual(off.spy.calls.first?.fine, 5)
        XCTAssertEqual(off.spy.calls.first?.coarse, "medium")

        let on = RulesRig(config: config(extra: ["skan": skan]))
        let onCore = on.core()
        XCTAssertEqual(on.spy.calls.count, 1)
        onCore.track("Lead", props: nil, eventId: nil)
        XCTAssertEqual(on.spy.calls.count, 2)
        XCTAssertEqual(on.spy.calls.last?.fine, 7)
    }

    func testAdsIdSwitchOffNeverReadsTheAdvertisingIdentifier() {
        let idfa = "EA7583CD-A667-48BC-B806-42ECB2B48606"
        let off = RulesRig(config: config(extra: ["auto": ["ads_id": false]]))
        off.env.attNeeded = true
        off.env.attStatus = "authorized"
        off.env.idfa = idfa
        let core = off.core()
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertTrue(off.env.adCalls.isEmpty, "açar sönülüdürsə sistemdən heç nə oxunmur")
        let ctx = dict(off.transport.posts.last?["ctx"])
        XCTAssertNil(ctx["ids"])
        XCTAssertEqual(dict(ctx["consent"])["ads"] as? Bool, false)
        XCTAssertFalse(off.transport.raw.joined().contains(idfa))

        let on = RulesRig(config: config())
        on.env.attNeeded = true
        on.env.attStatus = "authorized"
        on.env.idfa = idfa
        let onCore = on.core()
        onCore.track("Lead", props: nil, eventId: nil)
        onCore.flush(force: true)
        XCTAssertFalse(on.env.adCalls.isEmpty)
        let onCtx = dict(on.transport.posts.last?["ctx"])
        XCTAssertEqual(dict(onCtx["ids"])["idfa"] as? String, idfa)
        XCTAssertEqual(dict(onCtx["consent"])["ads"] as? Bool, true)
    }

    func testNetworkSwitchOffDropsNetworkFromContext() {
        let off = RulesRig(config: config(extra: ["auto": ["network": false]]))
        let core = off.core()
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertNil(dict(off.transport.posts.last?["ctx"])["network"])

        let on = RulesRig(config: config())
        let onCore = on.core()
        onCore.track("Lead", props: nil, eventId: nil)
        onCore.flush(force: true)
        XCTAssertEqual(dict(dict(on.transport.posts.last?["ctx"])["network"])["type"] as? String, "wifi")
    }

    // MARK: - `rev` ilə tez yeniləmə (8.3)

    func testBatchResponseRevisionTriggersOneConfigRefreshPerMinute() {
        // Keşdəki konfiq rev 3; server (köhnə keş) rev 3 verməyə davam edir, toplu cavabı rev 5 deyir.
        let rig = RulesRig(config: config(extra: ["rev": 3]))
        rig.transport.postBody = "{\"ok\":true,\"accepted\":1,\"rejected\":0,\"duplicates\":0,\"rev\":5}"
        let core = rig.core()
        XCTAssertEqual(core.config.rev, 3)
        XCTAssertEqual(rig.transport.configCalls, 0)
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 1)
        XCTAssertEqual(rig.transport.urls.last, "https://c.cdnsb.net/v1/\(rulesKey)/config?sdk=ios&v=\(pixelSdkVersion)")

        // Bir dəqiqə içində ikinci cavab: yenidən soruşulmur (dövr yoxdur).
        rig.env.time += 30_000
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 1)

        // Dəqiqə bitdi: yenə bir dəfə.
        rig.env.time += 30_000
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 2)

        // Konfiq çatdı (rev 5): cavabın rev-i artıq böyük deyil, sorğu olmur.
        rig.transport.configBody = config(extra: ["rev": 5])
        rig.env.time += 60_000
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 3)
        XCTAssertEqual(core.config.rev, 5)
        rig.env.time += 60_000
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 3)
    }

    func testRevisionRefreshIgnoresTtlButHonoursTheConfigFailureBackoff() {
        let rig = RulesRig(config: config(extra: ["rev": 3]))
        rig.transport.postBody = "{\"ok\":true,\"accepted\":1,\"rejected\":0,\"duplicates\":0,\"rev\":5}"
        rig.transport.configStatus = 500
        let core = rig.core()
        // Adi yeniləmə uğursuz: fasilə başlayır (ilk uğursuzluqdan sonra 4 s; `random` 0).
        core.refreshConfig()
        XCTAssertEqual(rig.transport.configCalls, 1)
        // Fasilə bitməmiş `rev` ilə tətiklənən yeniləmə sorğu göndərmir (konfiq ünvanı işləmirsə hər dəqiqə sorğu yoxdur).
        rig.env.time += 1_000
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 1)
        // Fasilə də, dəqiqəlik hədd də bitdi: sorğu gedir (yenə uğursuz).
        rig.env.time += 60_000
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 2)
        // Server düzəldi və fasilə (ikinci uğursuzluqdan sonra 8 s) bitib: sorğu `ttl_s`-ə baxmadan gedir.
        rig.transport.configStatus = 200
        rig.env.time += 60_000
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.configCalls, 3)
        XCTAssertEqual(core.config.rev, 3, "keşdəki konfiq (rev 3) yenidən alındı")
    }

    func testRevisionNotNewerOrAbsentDoesNotRefresh() {
        let same = RulesRig(config: config(extra: ["rev": 5]))
        same.transport.postBody = "{\"ok\":true,\"accepted\":1,\"rejected\":0,\"duplicates\":0,\"rev\":5}"
        let sameCore = same.core()
        sameCore.track("Lead", props: nil, eventId: nil)
        sameCore.flush(force: true)
        XCTAssertEqual(same.transport.configCalls, 0)

        let older = RulesRig(config: config(extra: ["rev": 5]))
        older.transport.postBody = "{\"ok\":true,\"accepted\":1,\"rejected\":0,\"duplicates\":0,\"rev\":4}"
        let olderCore = older.core()
        olderCore.track("Lead", props: nil, eventId: nil)
        olderCore.flush(force: true)
        XCTAssertEqual(older.transport.configCalls, 0)

        let plain = RulesRig(config: config())
        plain.transport.postBody = "{\"ok\":true,\"accepted\":1,\"rejected\":0,\"duplicates\":0}"
        let plainCore = plain.core()
        plainCore.track("Lead", props: nil, eventId: nil)
        plainCore.flush(force: true)
        XCTAssertEqual(plain.transport.configCalls, 0)
    }
}
