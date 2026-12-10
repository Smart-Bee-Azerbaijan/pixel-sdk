import Foundation
import XCTest
@testable import SmartBeePixel

private let conversionKey = "demo0ios01"
private let dayMs: Int64 = 86_400_000

private final class ConversionStore: Store {
    var map: [String: String] = [:]
    func get(_ key: String) -> String? { return map[key] }
    func put(_ key: String, _ value: String) { map[key] = value }
    func remove(_ key: String) { map[key] = nil }
    /// Diskdəki `skan_*` açarları (ilk açılışın vaxtı istisna: o, razılıq qərarı məlum olan kimi yazılır).
    var conversionKeys: Set<String> { return Set(map.keys.filter { $0.hasPrefix("skan_") && $0 != Core.Keys.skanFirstAt }) }
}

private final class ConversionQueue: EventQueue {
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

private final class ConversionTransport: Transport {
    var raw: [String] = []
    var postCalls = 0
    var configCalls = 0
    /// Konfiq sorğusunun cavabı (`refreshConfig`).
    var configBody = "{\"enabled\":true}"

    func post(url: String, json: String) -> HttpResult {
        postCalls += 1
        raw.append(json)
        return HttpResult(status: 200)
    }

    func get(url: String, etag: String?) -> HttpResult {
        configCalls += 1
        return HttpResult(status: 200, body: configBody)
    }

    var posts: [[String: Any]] { return raw.compactMap { Util.parseObject($0) } }
    var events: [[String: Any]] { return posts.flatMap { $0["events"] as? [[String: Any]] ?? [] } }
    var names: [String] {
        return events.map { ($0["type"] as? String) == "track" ? ($0["name"] as? String ?? "?") : ($0["type"] as? String ?? "?") }
    }
}

private final class ConversionEnv: Env {
    var time: Int64 = 1_795_590_000_000
    private var counter = 0
    var logs: [String] = []

    func advertising(includeId: Bool) -> AdvertisingInfo { return AdvertisingInfo() }
    func random() -> Double { return 0.0 }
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
        ]
    }
}

/// SKAdNetwork çağırışlarını qeyd edən saxta: StoreKit-siz. Susmaya görə iOS 14+ kimi davranır.
private final class ConversionSpy: ConversionCaller {
    struct Call: Equatable {
        let fine: Int
        let coarse: String?
        let lock: Bool
    }

    var available = true
    var calls: [Call] = []
    /// Verilibsə hər çağırışın tamamlanması bu xəta ilə gəlir (yalnız loqa düşməlidir).
    var failure: String?

    func update(fine: Int, coarse: String?, lockWindow: Bool, log: @escaping (String) -> Void) {
        calls.append(Call(fine: fine, coarse: coarse, lock: lockWindow))
        if let failure = failure { log(failure) }
    }
}

/// Razılıq verilmiş tətbiqin ilk açılışı (saxlanmış `app_version` yoxdur: `AppInstall` qiymətləndirilir). `config`:
/// keşlənmiş konfiq və konfiq sorğusunun cavabı; nil olanda konfiq heç alınmayıb.
private final class ConversionRig {
    let store = ConversionStore()
    let queue = ConversionQueue()
    let transport = ConversionTransport()
    let env = ConversionEnv()
    let gate = ConsentGate()
    let spy = ConversionSpy()
    var options: SmartBeeOptions

    init(
        _ options: SmartBeeOptions = SmartBeeOptions(consent: SmartBeeConsent(analytics: true, ads: true), debug: true),
        config: String? = "{\"enabled\":true}"
    ) {
        self.options = options
        if let config = config {
            store.map[Core.Keys.binding] = Core.binding(key: conversionKey, endpoint: options.endpoint)
            store.map[Core.Keys.config] = config
            transport.configBody = config
        }
    }

    func core() -> Core {
        let core = Core(key: conversionKey, options: options, store: store, queue: queue, transport: transport, env: env, gate: gate, conversion: spy)
        core.start()
        return core
    }

    var fine: String? { return store.map[Core.Keys.skanFine] }
    var coarse: String? { return store.map[Core.Keys.skanCoarse] }
    var registered: Bool { return store.map[Core.Keys.skanRegistered] == "1" }
    var locked: Bool { return store.map[Core.Keys.skanLocked] == "1" }
    /// Diskdəki sayğaclar (yoxdursa boş).
    var counters: [String: Int] {
        guard let saved = store.map[Core.Keys.skanCounters], let object = Util.parseObject(saved) else { return [:] }
        var out: [String: Int] = [:]
        for (name, value) in object { out[name] = (value as? NSNumber)?.intValue }
        return out
    }
}

/// `skan` daşıyan konfiq. Susmaya görə spec-in nümunəsi (PROTOCOL.md 11.3).
private func schemaConfig(
    fine: [[String: Any]] = [["event": "SignUp", "value": 5], ["event": "Purchase", "value": 20], ["event": "Purchase", "count": 3, "value": 40]],
    coarse: [String: Any]? = ["low": ["SignUp"], "medium": ["AddToCart"], "high": ["Purchase"]],
    lockAfter: String? = "Purchase",
    extra: [String: Any] = [:]
) -> String {
    var skan: [String: Any] = ["fine": fine]
    if let coarse = coarse { skan["coarse"] = coarse }
    if let lockAfter = lockAfter { skan["lock_after"] = lockAfter }
    var object: [String: Any] = ["enabled": true, "skan": skan]
    for (name, value) in extra { object[name] = value }
    return Util.jsonString(object) ?? "{}"
}

private let registration = ConversionSpy.Call(fine: 0, coarse: nil, lock: false)

/// SKAdNetwork konversiya dəyəri (PROTOCOL.md 11.3; SDK-API.md `updateConversionValue`): metod, serverin `skan` sxemi,
/// sayğaclar, qeydiyyat, kilid, 35 günlük pəncərə, yaddaş. Heç nə şəbəkəyə çıxmır.
final class ConversionValueTests: XCTestCase {
    private func track(_ core: Core, _ name: String) {
        core.track(name, props: nil, eventId: nil)
    }

    // MARK: - Metod

    func testPublicApiHasTheDocumentedSignature() {
        // Yalnız imza yoxlanır (çağırış statik növbəyə düşərdi): `fine`, `coarse?`, `lockWindow`.
        let api: (Int, String?, Bool) -> Void = SmartBee.updateConversionValue
        _ = api
    }

    func testMethodPassesValuesAsGivenAndRemembersThem() {
        let rig = ConversionRig()
        let core = rig.core()
        // Sxemsiz konfiq: metod çağırılana qədər SKAdNetwork-ə toxunulmur.
        XCTAssertTrue(rig.spy.calls.isEmpty)

        core.updateConversionValue(20, coarse: "high", lockWindow: true)
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 20, coarse: "high", lock: true)])
        XCTAssertEqual(rig.fine, "20")
        XCTAssertEqual(rig.coarse, "2")
        XCTAssertTrue(rig.registered)

        // Aşağı dəyər rədd edilmir (son incə dəyər 5 olur); kobud dəyərsiz kilid keçirilmir.
        core.updateConversionValue(5, coarse: nil, lockWindow: true)
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 5, coarse: nil, lock: false))
        XCTAssertEqual(rig.fine, "5")
        XCTAssertEqual(rig.coarse, "2")

        // Aşağı kobud pillə verildiyi kimi keçir, yadda saxlanan ən yüksək pillə qalır.
        core.updateConversionValue(10, coarse: "low", lockWindow: false)
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 10, coarse: "low", lock: false))
        XCTAssertEqual(rig.fine, "10")
        XCTAssertEqual(rig.coarse, "2")
        // Kilid nişanı sxemindir: metodun kilidi onu qoymur.
        XCTAssertFalse(rig.locked)

        // Sistemin tamamlanma xətası yalnız sazlama loquna düşür.
        rig.spy.failure = "SKAdNetwork did not accept the conversion value: test"
        core.updateConversionValue(11, coarse: nil, lockWindow: false)
        XCTAssertEqual(rig.spy.calls.count, 4)
        XCTAssertTrue(rig.env.logs.contains { $0.hasSuffix(": test") })
        XCTAssertEqual(rig.env.logs.filter { $0.contains("passed to SKAdNetwork") }.count, 4)
    }

    func testInvalidFineIsIgnoredAndUnknownCoarseCountsAsAbsent() {
        let rig = ConversionRig()
        let core = rig.core()
        core.updateConversionValue(-1, coarse: nil, lockWindow: false)
        core.updateConversionValue(64, coarse: "high", lockWindow: true)
        XCTAssertTrue(rig.spy.calls.isEmpty)
        XCTAssertNil(rig.fine)
        XCTAssertFalse(rig.registered)
        XCTAssertEqual(rig.env.logs.filter { $0.contains("outside 0–63") }.count, 2)

        core.updateConversionValue(63, coarse: "HIGH", lockWindow: true)
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 63, coarse: nil, lock: false)])
        XCTAssertTrue(rig.env.logs.contains { $0.contains("unknown coarse value") })
        XCTAssertNil(rig.coarse)
        XCTAssertEqual(rig.fine, "63")
    }

    func testNothingHappensWhereSKAdNetworkIsUnavailable() {
        // iOS 13 (və macOS, tvOS …): nə metod, nə sxem, nə qeydiyyat; diskdə heç nə.
        let rig = ConversionRig(config: schemaConfig())
        rig.spy.available = false
        let core = rig.core()
        core.updateConversionValue(20, coarse: "high", lockWindow: false)
        track(core, "Purchase")
        XCTAssertTrue(rig.spy.calls.isEmpty)
        XCTAssertTrue(rig.store.conversionKeys.isEmpty)
        XCTAssertTrue(rig.env.logs.contains { $0.contains("need iOS 14") })

        #if !os(iOS)
        // Sistemin öz tətbiqi testlərin işlədiyi macOS-da əlçatan deyil və heç nə etmir (StoreKit işlədilmir).
        let system = StoreKitConversionCaller()
        XCTAssertFalse(system.available)
        system.update(fine: 1, coarse: "low", lockWindow: true) { _ in XCTFail("nothing is called off iOS") }
        #endif
    }

    // MARK: - Qeydiyyat

    func testSchemaRegistersWithFineZeroOnce() {
        let rig = ConversionRig(config: schemaConfig())
        rig.core()
        XCTAssertEqual(rig.spy.calls, [registration])
        XCTAssertTrue(rig.registered)
        XCTAssertEqual(rig.fine, "0")
        XCTAssertNil(rig.coarse)
        // Sayğaclar sxemin `fine` adları üçün 0-dan yaranıb.
        XCTAssertEqual(rig.counters, ["SignUp": 0, "Purchase": 0])

        // Yeni proses: qeydiyyat təkrarlanmır.
        rig.core()
        XCTAssertEqual(rig.spy.calls, [registration])

        // Sxemsiz konfiq: SKAdNetwork heç çağırılmır, diskdə heç nə yoxdur.
        let plain = ConversionRig()
        track(plain.core(), "Purchase")
        XCTAssertTrue(plain.spy.calls.isEmpty)
        XCTAssertTrue(plain.store.conversionKeys.isEmpty)
    }

    func testRegistrationIsSkippedWhenSomethingWasAlreadyPassed() {
        let rig = ConversionRig()
        let core = rig.core()
        core.updateConversionValue(7, coarse: nil, lockWindow: false)
        // Sxem sonra gəlir: artıq nə isə keçirilib, 0 keçirilmir; sayğaclar yeni sxemlə yaranır.
        rig.transport.configBody = schemaConfig()
        core.refreshConfig(force: true)
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 7, coarse: nil, lock: false)])
        XCTAssertEqual(rig.counters, ["SignUp": 0, "Purchase": 0])
        XCTAssertEqual(rig.transport.configCalls, 1)
        XCTAssertEqual(rig.transport.postCalls, 0)
    }

    func testSchemaArrivingLaterRegistersOnce() {
        // Sxemsiz başlanğıc, heç nə keçirilməyib; sxem konfiq cavabı ilə gəlir: 0-la qeydiyyat, bir dəfə.
        let rig = ConversionRig()
        let core = rig.core()
        XCTAssertTrue(rig.spy.calls.isEmpty)
        rig.transport.configBody = schemaConfig()
        core.refreshConfig(force: true)
        XCTAssertEqual(rig.spy.calls, [registration])
        XCTAssertTrue(rig.registered)
        XCTAssertEqual(rig.fine, "0")
        // Eyni sxem yenidən, sonra yeni proses: təkrar qeydiyyat yoxdur.
        core.refreshConfig(force: true)
        rig.core()
        XCTAssertEqual(rig.spy.calls, [registration])
    }

    // MARK: - Sxem

    func testSchemaRaisesFineAndCoarseAndNeverLowersThem() {
        let rig = ConversionRig(config: schemaConfig())
        let core = rig.core()
        rig.spy.calls.removeAll()

        track(core, "SignUp")
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 5, coarse: "low", lock: false)])
        // Yalnız kobud pillə qalxır: incə dəyər olduğu kimi (5) keçir.
        track(core, "AddToCart")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 5, coarse: "medium", lock: false))
        // İkinci SignUp: `count: 1` yazısı artıq uyğun deyil, `low` < `medium` — heç nə keçirilmir.
        track(core, "SignUp")
        XCTAssertEqual(rig.spy.calls.count, 2)
        // İlk Purchase: 20 / high, `lock_after` kilidi ilə.
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 20, coarse: "high", lock: true))
        // İkinci Purchase: sayğac 2, yazı yoxdur, pillə artıq high, kilid keçirilib — heç nə.
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 3)
        // Üçüncü Purchase: `count: 3` → 40, kilidsiz.
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 40, coarse: "high", lock: false))
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 4)

        XCTAssertEqual(rig.counters, ["SignUp": 2, "Purchase": 4])
        XCTAssertEqual(rig.fine, "40")
        XCTAssertEqual(rig.coarse, "2")
        XCTAssertTrue(rig.locked)
    }

    func testCountedEntryFiresOnlyWhenTheCounterEqualsItsCount() {
        let rig = ConversionRig(config: schemaConfig(fine: [["event": "Purchase", "count": 3, "value": 40]], coarse: nil, lockAfter: nil))
        let core = rig.core()
        rig.spy.calls.removeAll()
        track(core, "Purchase")
        track(core, "Purchase")
        XCTAssertTrue(rig.spy.calls.isEmpty)
        XCTAssertEqual(rig.counters, ["Purchase": 2])
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 40, coarse: nil, lock: false)])
        track(core, "Purchase")
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 1)
        XCTAssertEqual(rig.counters, ["Purchase": 5])

        // Sayğac artıq 5-dir: sonradan əlavə olunan `count: 3` yazısı işə düşmür (heç vaxt), `count: 6` düşür.
        rig.transport.configBody = schemaConfig(
            fine: [["event": "Purchase", "count": 3, "value": 40], ["event": "Purchase", "count": 6, "value": 50]],
            coarse: nil, lockAfter: nil
        )
        core.refreshConfig(force: true)
        XCTAssertEqual(rig.counters, ["Purchase": 5])
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 50, coarse: nil, lock: false))
        XCTAssertEqual(rig.spy.calls.count, 2)
    }

    func testSchemaChangeDeletesCountersOfNamesThatLeftAndRestartsThemAtZero() {
        let rig = ConversionRig(config: schemaConfig(fine: [["event": "Purchase", "count": 3, "value": 40]], coarse: nil, lockAfter: nil))
        let core = rig.core()
        track(core, "Purchase")
        track(core, "Purchase")
        XCTAssertEqual(rig.counters, ["Purchase": 2])

        // Purchase sxemdən çıxır, SignUp gəlir: Purchase-in sayğacı silinir, SignUp 0-dan başlayır.
        rig.transport.configBody = schemaConfig(fine: [["event": "SignUp", "value": 5]], coarse: nil, lockAfter: nil)
        core.refreshConfig(force: true)
        XCTAssertEqual(rig.counters, ["SignUp": 0])
        track(core, "Purchase")
        XCTAssertEqual(rig.counters, ["SignUp": 0])

        // Purchase qayıdır: yenə 0-dan; üçüncüdə işə düşür.
        rig.transport.configBody = schemaConfig(fine: [["event": "Purchase", "count": 3, "value": 40]], coarse: nil, lockAfter: nil)
        core.refreshConfig(force: true)
        XCTAssertEqual(rig.counters, ["Purchase": 0])
        rig.spy.calls.removeAll()
        track(core, "Purchase")
        track(core, "Purchase")
        XCTAssertTrue(rig.spy.calls.isEmpty)
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 40, coarse: nil, lock: false)])

        // Sxemsiz konfiq bütün sayğacları silir; son dəyərlər və qeydiyyat qalır.
        rig.transport.configBody = "{\"enabled\":true}"
        core.refreshConfig(force: true)
        XCTAssertNil(rig.store.map[Core.Keys.skanCounters])
        XCTAssertEqual(rig.fine, "40")
        XCTAssertTrue(rig.registered)
    }

    func testLockIsPassedAtMostOncePerInstallation() {
        let rig = ConversionRig(config: schemaConfig(
            fine: [["event": "Purchase", "value": 20], ["event": "Purchase", "count": 2, "value": 30]],
            coarse: ["high": ["Purchase"]], lockAfter: "Purchase"
        ))
        let core = rig.core()
        rig.spy.calls.removeAll()
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 20, coarse: "high", lock: true))
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 30, coarse: "high", lock: false))
        XCTAssertTrue(rig.locked)

        // Yeni proses və yeni sxem: kilid nişanı qalır, sayğac davam edir (ad sxemdə qalıb).
        let second = rig.core()
        rig.transport.configBody = schemaConfig(fine: [["event": "Purchase", "count": 3, "value": 50]], coarse: ["high": ["Purchase"]], lockAfter: "Purchase")
        second.refreshConfig(force: true)
        track(second, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 50, coarse: "high", lock: false))
        XCTAssertEqual(rig.spy.calls.filter { $0.lock }.count, 1)

        // Kobud pilləsiz sxem: kilid keçirilə bilmir (Apple-ın kilidi kobud dəyər tələb edir) — uyğunluq kilidi işlətmir,
        // qaldırmayan uyğunluq heç nə keçirmir; pillə yaranandan sonrakı ilk uyğunluq kilidləyir.
        let bare = ConversionRig(config: schemaConfig(fine: [["event": "Purchase", "value": 20]], coarse: nil, lockAfter: "Purchase"))
        let bareCore = bare.core()
        bare.spy.calls.removeAll()
        track(bareCore, "Purchase")
        XCTAssertEqual(bare.spy.calls, [ConversionSpy.Call(fine: 20, coarse: nil, lock: false)])
        XCTAssertFalse(bare.locked)
        track(bareCore, "Purchase")
        XCTAssertEqual(bare.spy.calls.count, 1)
        XCTAssertFalse(bare.locked)
        bare.transport.configBody = schemaConfig(fine: [["event": "Purchase", "value": 20]], coarse: ["medium": ["Purchase"]], lockAfter: "Purchase")
        bareCore.refreshConfig(force: true)
        track(bareCore, "Purchase")
        XCTAssertEqual(bare.spy.calls.last, ConversionSpy.Call(fine: 20, coarse: "medium", lock: true))
        XCTAssertEqual(bare.spy.calls.count, 2)
        XCTAssertTrue(bare.locked)
    }

    func testLockAfterNamingAnUnmatchedEventDoesNothing() {
        // `lock_after` nə `fine`, nə `coarse`-da olan adı göstərir: uyğunluq yoxdur, kilid də, çağırış da yoxdur.
        let rig = ConversionRig(config: schemaConfig(fine: [["event": "Purchase", "value": 20]], coarse: ["high": ["Purchase"]], lockAfter: "Refund"))
        let core = rig.core()
        rig.spy.calls.removeAll()
        track(core, "Refund")
        track(core, "Refund")
        XCTAssertTrue(rig.spy.calls.isEmpty)
        XCTAssertFalse(rig.locked)
        XCTAssertEqual(rig.counters, ["Purchase": 0])
        // Uyğun gələn başqa ad kilidləmir.
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 20, coarse: "high", lock: false)])
        XCTAssertFalse(rig.locked)
    }

    func testAppInstallIsCountedWhenTheCachedSchemaNamesIt() {
        // Keşlənmiş sxemin sayğacları AppInstall-dan əvvəl yaranır: AppInstall (3 / low) keçirilir, SessionStart (1) onu
        // qaldırmır, 0-la qeydiyyat artıq lazım deyil.
        let rig = ConversionRig(config: schemaConfig(
            fine: [["event": "AppInstall", "value": 3], ["event": "SessionStart", "value": 1]],
            coarse: ["low": ["AppInstall"]], lockAfter: nil
        ))
        rig.core()
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 3, coarse: "low", lock: false)])
        XCTAssertEqual(rig.counters, ["AppInstall": 1, "SessionStart": 1])
        XCTAssertTrue(rig.registered)
        // İkinci açılış: AppInstall yoxdur, sayğac dəyişmir, qeydiyyat təkrarlanmır.
        rig.core()
        XCTAssertEqual(rig.spy.calls.count, 1)
        XCTAssertEqual(rig.counters["AppInstall"], 1)
    }

    func testHighestMatchingEntryWinsWithOneCallPerEvent() {
        let rig = ConversionRig(config: schemaConfig(
            fine: [["event": "Purchase", "value": 10], ["event": "Purchase", "value": 30], ["event": "Purchase", "value": 25]],
            coarse: ["low": ["Purchase"], "high": ["Purchase"]], lockAfter: nil
        ))
        let core = rig.core()
        rig.spy.calls.removeAll()
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 30, coarse: "high", lock: false)])
        XCTAssertEqual(rig.counters, ["Purchase": 1])
    }

    func testSchemaNeverGoesBelowValuesPassedByTheMethod() {
        let rig = ConversionRig(config: schemaConfig())
        let core = rig.core()
        core.updateConversionValue(50, coarse: "high", lockWindow: false)
        rig.spy.calls.removeAll()

        // 5 / low yadda saxlanandan aşağıdır: heç nə keçirilmir, sayğac yenə artır.
        track(core, "SignUp")
        XCTAssertTrue(rig.spy.calls.isEmpty)
        XCTAssertEqual(rig.counters["SignUp"], 1)
        // 20 < 50, high = high: yalnız ilk `lock_after` uyğunluğu indiki dəyərləri kilidlə keçirir.
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 50, coarse: "high", lock: true)])

        // Metod aşağı salır (son dəyər 1); sxem yeni son dəyərdən yuxarı qalxa bilir, pillə isə high qalır.
        core.updateConversionValue(1, coarse: nil, lockWindow: false)
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 2)
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 40, coarse: "high", lock: false))
        XCTAssertEqual(rig.coarse, "2")
    }

    func testSchemaSeesAcceptedEventsOnlyButRegardlessOfSampling() {
        // Reklam razılığı yoxdur, SignUp bloklanıb, seçmə 0 (hər event toplunun kənarında qalır).
        let rig = ConversionRig(
            SmartBeeOptions(consent: SmartBeeConsent(analytics: true, ads: false), debug: true),
            config: schemaConfig(extra: ["blocked_events": ["SignUp"], "sample": 0])
        )
        let core = rig.core()
        rig.spy.calls.removeAll()
        track(core, "SignUp")
        track(core, "bad name")
        XCTAssertTrue(rig.spy.calls.isEmpty)
        XCTAssertEqual(rig.counters, ["SignUp": 0, "Purchase": 0])
        // Seçmədən kənarda qalan, amma qəbul olunmuş event sxemi işə salır; reklam razılığı lazım deyil.
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls, [ConversionSpy.Call(fine: 20, coarse: "high", lock: true)])
        XCTAssertEqual(rig.counters, ["SignUp": 0, "Purchase": 1])
        XCTAssertEqual(rig.queue.count, 0)
        // Ekran da ScreenView eventidir.
        rig.transport.configBody = schemaConfig(fine: [["event": "ScreenView", "value": 60]], coarse: nil, lockAfter: nil)
        core.refreshConfig(force: true)
        core.screen("Checkout", props: nil)
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 60, coarse: "high", lock: false))
    }

    func testSchemaStopsThirtyFiveDaysAfterTheFirstLaunch() {
        let rig = ConversionRig(config: schemaConfig())
        let core = rig.core()
        XCTAssertEqual(rig.store.map[Core.Keys.skanFirstAt], String(rig.env.time))
        track(core, "SignUp")
        // Düz 35 gün: pəncərə hələ açıqdır.
        rig.env.time += 35 * dayMs
        track(core, "AddToCart")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 5, coarse: "medium", lock: false))
        // Bir millisaniyə sonra: sxem qiymətləndirilmir, sayğaclar donur.
        rig.env.time += 1
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 3)
        XCTAssertEqual(rig.counters, ["SignUp": 1, "Purchase": 0])
        // Metod pəncərədən asılı deyil.
        core.updateConversionValue(9, coarse: nil, lockWindow: false)
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 9, coarse: nil, lock: false))
        // Pəncərə bağlanandan sonra alınan sxem sayğaclara toxunmur (nə yaradır, nə silir).
        rig.transport.configBody = schemaConfig(fine: [["event": "Refund", "value": 1]], coarse: nil, lockAfter: nil)
        core.refreshConfig(force: true)
        XCTAssertEqual(rig.counters, ["SignUp": 1, "Purchase": 0])

        // Vaxtı keçmiş quraşdırmada nə qeydiyyat olur, nə sayğac yaranır.
        let late = ConversionRig(config: schemaConfig())
        late.store.map[Core.Keys.skanFirstAt] = String(late.env.time - 36 * dayMs)
        late.store.map[Core.Keys.appVersion] = "1.2.3|45"
        track(late.core(), "Purchase")
        XCTAssertTrue(late.spy.calls.isEmpty)
        XCTAssertFalse(late.registered)
        XCTAssertTrue(late.store.conversionKeys.isEmpty)

        // Köhnə SDK-dan yenilənmiş quraşdırma (nişan yoxdur, `app_version` var): nişan bu SDK-nın ilk açılışında yazılır.
        let upgraded = ConversionRig(config: schemaConfig())
        upgraded.store.map[Core.Keys.appVersion] = "1.2.3|45"
        upgraded.core()
        XCTAssertEqual(upgraded.store.map[Core.Keys.skanFirstAt], String(upgraded.env.time))
        XCTAssertEqual(upgraded.spy.calls, [registration])
    }

    func testWindowStartsAtTheRealFirstLaunchEvenWhenConsentComesLater() {
        // Razılıqsız ilk açılış: yalnız ilk açılışın vaxtı diskə düşür (heç kimi tanıtmır), qalan vəziyyət yaddaşdadır.
        let rig = ConversionRig(SmartBeeOptions(consent: SmartBeeConsent(analytics: false, ads: false), debug: true), config: schemaConfig())
        let start = rig.env.time
        rig.core()
        XCTAssertEqual(rig.store.map[Core.Keys.skanFirstAt], String(start))
        XCTAssertTrue(rig.store.conversionKeys.isEmpty)

        // 10 gün sonra razılıq: AppInstall indi qiymətləndirilir, amma pəncərə əsl ilk açılışdan sayılır.
        rig.env.time = start + 10 * dayMs
        let consenting = rig.core()
        consenting.setConsent(analytics: true, ads: true)
        XCTAssertEqual(rig.store.map[Core.Keys.skanFirstAt], String(start))
        XCTAssertNotNil(rig.store.map[Core.Keys.appVersion])
        track(consenting, "SignUp")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 5, coarse: "low", lock: false))

        // 36-cı gün: razılıq günündən sayılsaydı pəncərə açıq olardı; əsl ilk açılışdan sayılır və bağlıdır.
        rig.env.time = start + 36 * dayMs
        let later = rig.core()
        track(later, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 5, coarse: "low", lock: false))
        XCTAssertEqual(rig.counters["Purchase"], 0)
    }

    // MARK: - Yaddaş

    func testStateSurvivesRestartResetAndConsentChanges() {
        let rig = ConversionRig(config: schemaConfig())
        let core = rig.core()
        track(core, "SignUp")
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 3)
        let expected = ["SignUp": 1, "Purchase": 1]

        core.reset(newId: nil)
        XCTAssertNil(rig.store.map[Core.Keys.user])
        XCTAssertEqual(rig.fine, "20")
        XCTAssertEqual(rig.coarse, "2")
        XCTAssertEqual(rig.counters, expected)
        XCTAssertTrue(rig.registered)
        XCTAssertTrue(rig.locked)

        // Analitika geri alınır: identifikatorlar silinir, konversiya vəziyyəti qalır (quraşdırmanındır, heç kimi tanıtmır).
        core.setConsent(analytics: false, ads: false)
        XCTAssertNil(rig.store.map[Core.Keys.anon])
        XCTAssertEqual(rig.fine, "20")
        XCTAssertEqual(rig.counters, expected)
        XCTAssertTrue(rig.locked)
        core.setConsent(analytics: true, ads: true)
        XCTAssertEqual(rig.counters, expected)
        XCTAssertEqual(rig.spy.calls.count, 3)

        // Yeni proses: qeydiyyat və kilid təkrarlanmır, sayğac davam edir.
        let second = rig.core()
        XCTAssertEqual(rig.spy.calls.count, 3)
        track(second, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 3)
        track(second, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 40, coarse: "high", lock: false))
        XCTAssertEqual(rig.counters, ["SignUp": 1, "Purchase": 3])

        // Pozulmuş saxlanmış dəyərlər yox sayılır.
        rig.store.map[Core.Keys.skanFine] = "99"
        rig.store.map[Core.Keys.skanCoarse] = "7"
        rig.store.map[Core.Keys.skanCounters] = "not json"
        let third = rig.core()
        XCTAssertEqual(rig.counters, ["SignUp": 0, "Purchase": 0])
        third.updateConversionValue(2, coarse: nil, lockWindow: false)
        XCTAssertEqual(rig.fine, "2")
        XCTAssertNil(rig.coarse)
    }

    func testWithoutAnalyticsConsentValuesStayInMemoryUntilConsentIsGranted() {
        let rig = ConversionRig(SmartBeeOptions(consent: SmartBeeConsent(analytics: false, ads: false), debug: true), config: schemaConfig())
        let core = rig.core()
        // Qeydiyyat razılıqsız da olur (yalnız cihazdakı SKAdNetwork-ə çatır), amma ilk açılışın vaxtından başqa diskə
        // heç nə yazılmır.
        XCTAssertEqual(rig.spy.calls, [registration])
        core.updateConversionValue(12, coarse: "medium", lockWindow: false)
        XCTAssertEqual(rig.spy.calls.count, 2)
        XCTAssertTrue(rig.store.conversionKeys.isEmpty)
        XCTAssertEqual(rig.store.map[Core.Keys.skanFirstAt], String(rig.env.time))
        // Sxem razılıqsız event görmür.
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.count, 2)

        // Razılıq verildi: yaddaşdakı vəziyyət diskə yazılır; sxem indi eventləri görür (reklam razılığı lazım deyil).
        core.setConsent(analytics: true, ads: false)
        XCTAssertEqual(rig.fine, "12")
        XCTAssertEqual(rig.coarse, "1")
        XCTAssertTrue(rig.registered)
        XCTAssertEqual(rig.counters, ["SignUp": 0, "Purchase": 0])
        track(core, "Purchase")
        XCTAssertEqual(rig.spy.calls.last, ConversionSpy.Call(fine: 20, coarse: "high", lock: true))
        XCTAssertEqual(rig.transport.postCalls, 0)
    }

    // MARK: - Şəbəkə

    func testNothingIsSentForConversionValues() {
        // `lock_after`-siz sxem: aşağıdakı Purchase heç nəyi qaldırmır və kilid də keçirmir, yəni OS çağırışı yoxdur.
        let rig = ConversionRig(SmartBeeOptions(consent: SmartBeeConsent(analytics: true, ads: true), debug: true, autoEvents: false), config: schemaConfig(lockAfter: nil))
        let core = rig.core()
        core.updateConversionValue(33, coarse: "high", lockWindow: true)
        core.flush(force: true)
        XCTAssertEqual(rig.spy.calls.count, 2)
        XCTAssertEqual(rig.transport.postCalls, 0)
        XCTAssertEqual(rig.queue.count, 0)

        // Sxem uyğunluğu da event yaratmır; göndərilən topluda konversiya dəyərinin izi yoxdur.
        core.track("Purchase", props: ["value": 1], eventId: nil)
        core.flush(force: true)
        XCTAssertEqual(rig.transport.postCalls, 1)
        XCTAssertEqual(rig.transport.names, ["Purchase"])
        let sent = rig.transport.raw.joined()
        XCTAssertFalse(sent.contains("skan"))
        XCTAssertFalse(sent.contains("conversion"))
        XCTAssertFalse(sent.contains("coarse"))
        XCTAssertEqual(rig.spy.calls.count, 2)
    }

    // MARK: - OS çağırışının marşrutu

    func testConversionRouteFollowsTheIosVersionTable() {
        // PROTOCOL.md 11.3-ün cədvəli: 14-dən aşağı heç nə; 14.0–15.3 köhnə; 15.4–16.0 iki arqumentli; 16.1+ kobud dəyərlə
        // üç arqumentli, kobud dəyərsiz (və ya tanınmayan dəyərlə) yenə iki arqumentli.
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 13, minor: 7, coarse: "high"), .unavailable)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 13, minor: 0, coarse: nil), .unavailable)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 12, minor: 4, coarse: nil), .unavailable)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 14, minor: 0, coarse: nil), .legacy)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 14, minor: 0, coarse: "high"), .legacy)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 15, minor: 3, coarse: "high"), .legacy)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 15, minor: 4, coarse: nil), .postback)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 15, minor: 4, coarse: "high"), .postback)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 16, minor: 0, coarse: "high"), .postback)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 16, minor: 1, coarse: nil), .postback)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 16, minor: 1, coarse: "HIGH"), .postback)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 16, minor: 1, coarse: "low"), .postbackCoarse)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 16, minor: 1, coarse: "medium"), .postbackCoarse)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 16, minor: 1, coarse: "high"), .postbackCoarse)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 17, minor: 0, coarse: "high"), .postbackCoarse)
        XCTAssertEqual(ConversionRoute.resolve(iosMajor: 18, minor: 2, coarse: nil), .postback)
    }

    // MARK: - Konfiqin təhlili

    func testSchemaParsingDropsInvalidMembers() {
        XCTAssertNil(RemoteConfig.parse("{\"enabled\":true}")?.skan)
        XCTAssertNil(RemoteConfig.parse("{\"enabled\":true,\"skan\":\"x\"}")?.skan)
        XCTAssertNil(RemoteConfig.parse("{\"enabled\":true,\"skan\":[1]}")?.skan)
        // Boş obyekt də sxemdir (qeydiyyat üçün kifayətdir).
        XCTAssertEqual(RemoteConfig.parse("{\"enabled\":true,\"skan\":{}}")?.skan, ConversionSchema())

        let json = """
        {"enabled":true,"skan":{"fine":[{"event":"SignUp","value":5},{"event":"bad name","value":5},{"event":"Purchase","value":64},\
        {"event":"Purchase","value":-1},{"event":"Purchase","value":20,"count":0},{"event":"Purchase","value":20,"count":101},\
        {"event":"Purchase","value":20,"count":"3"},{"event":"Purchase","value":20,"count":3},{"value":1},{"event":"NoValue"},"text"],\
        "coarse":{"low":["SignUp","Purchase"],"high":["Purchase","9x",7],"ultra":["SignUp"],"medium":"AddToCart"},"lock_after":"bad name","other":1}}
        """
        let schema = RemoteConfig.parse(json)?.skan
        XCTAssertEqual(schema?.fine, [
            ConversionSchema.Entry(event: "SignUp", value: 5, count: 1),
            ConversionSchema.Entry(event: "Purchase", value: 20, count: 3),
        ])
        XCTAssertEqual(schema?.coarse, ["SignUp": 0, "Purchase": 2])
        XCTAssertNil(schema?.lockAfter)
        XCTAssertEqual(schema?.countedNames, ["SignUp", "Purchase"])

        // 64-dən çox yazı: ilk 64-ü oxunur.
        let many = (0..<70).map { ["event": "E\($0)", "value": 1] as [String: Any] }
        let big = RemoteConfig.parse(schemaConfig(fine: many, coarse: ["low": (0..<70).map { "C\($0)" }], lockAfter: "Purchase"))?.skan
        XCTAssertEqual(big?.fine.count, 64)
        XCTAssertEqual(big?.coarse.count, 64)
        XCTAssertEqual(big?.lockAfter, "Purchase")
    }
}
