import Foundation
import XCTest
@testable import SmartBeePixel

private let installKey = "demo0ios01"
private let clickId = "a1b2c3d4e5f6g7h8"

private final class InstallStore: Store {
    var map: [String: String] = [:]
    func get(_ key: String) -> String? { return map[key] }
    func put(_ key: String, _ value: String) { map[key] = value }
    func remove(_ key: String) { map[key] = nil }
}

private final class InstallQueue: EventQueue {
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

private final class InstallTransport: Transport {
    /// Qəbul olunmuş toplular.
    var raw: [String] = []
    var status = 200
    /// Qəbul cavabının gövdəsi: serverin `install` obyekti burada verilir (PROTOCOL.md 5.6).
    var postBody: String?

    func post(url: String, json: String) -> HttpResult {
        let accepted = status >= 200 && status <= 299
        if accepted { raw.append(json) }
        return HttpResult(status: status, body: accepted ? postBody : nil)
    }

    func get(url: String, etag: String?) -> HttpResult {
        return HttpResult(status: 200, body: "{\"enabled\":true}", etag: "W/\"1\"")
    }

    var posts: [[String: Any]] { return raw.compactMap { Util.parseObject($0) } }
    var events: [[String: Any]] { return posts.flatMap { $0["events"] as? [[String: Any]] ?? [] } }
    var names: [String] {
        return events.map { ($0["type"] as? String) == "track" ? ($0["name"] as? String ?? "?") : ($0["type"] as? String ?? "?") }
    }
    /// Göndərilmiş `AppInstall` eventi (yoxdursa nil).
    var install: [String: Any]? { return events.first { ($0["name"] as? String) == "AppInstall" } }
}

private final class InstallEnv: Env {
    var time: Int64 = 1_795_590_000_000
    private var counter = 0
    var logs: [String] = []
    var attStatus: String?
    var idfa: String?
    var attNeeded = false
    /// Apple Search Ads nişanı; susmaya görə yoxdur (köhnə iOS, simulyator).
    var adsToken: String?
    var tokenCalls = 0

    func advertising(includeId: Bool) -> AdvertisingInfo {
        return AdvertisingInfo(status: attStatus, idfa: idfa)
    }

    func attRequired() -> Bool { return attNeeded }
    func attributionToken() -> String? {
        tokenCalls += 1
        return adsToken
    }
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
            "ids": ["idfv": "6D92078A-8246-4BA4-AE5B-76104861E7DC"],
        ]
    }
}

/// Razılıq verilmiş, konfiqi keşlənmiş tətbiqin ilk açılışı (saxlanmış `app_version` yoxdur, ona görə `AppInstall` gedir).
/// Susmaya görə iOS 13 kimi: ATT yoxdur, reklam razılığı toplunu reklama yararlı edir.
private final class InstallRig {
    let store = InstallStore()
    let queue = InstallQueue()
    let transport = InstallTransport()
    let env = InstallEnv()
    let gate = ConsentGate()
    var options: SmartBeeOptions

    init(_ options: SmartBeeOptions = SmartBeeOptions(consent: SmartBeeConsent(analytics: true, ads: true), debug: true)) {
        self.options = options
        store.map[Core.Keys.binding] = Core.binding(key: installKey, endpoint: options.endpoint)
        store.map[Core.Keys.config] = "{\"enabled\":true}"
    }

    func core() -> Core {
        let core = Core(key: installKey, options: options, store: store, queue: queue, transport: transport, env: env, gate: gate)
        core.start()
        return core
    }

    /// Diskdəki kampaniya (yoxdursa nil).
    var campaign: [String: Any]? { return store.map[Core.Keys.campaign].flatMap { Util.parseObject($0) } }
}

/// Quraşdırma atribusiyası (PROTOCOL.md 10.3, 10.5; SDK-API.md `onDeferredDeepLink`): Apple Search Ads nişanı `AppInstall`
/// ilə, cavabın `install` obyekti → təxirə salınmış dərin keçid (bir dəfə) və ilk toxunuş kampaniyası (`sb_click` ilə).
final class InstallAttributionTests: XCTestCase {
    private func dict(_ value: Any?) -> [String: Any] { return value as? [String: Any] ?? [:] }

    /// Serverin qəbul cavabı. `deepLink` / `method`: nil → sahə yoxdur; `NSNull()` → JSON `null`.
    private func body(
        deepLink: Any? = "https://shop.az/promo/summer?utm_source=fb&token=Abc123XYZ",
        method: Any? = "referrer",
        campaign: [String: Any]? = ["utm_source": "fb", "utm_campaign": "summer", "sb_click": clickId]
    ) -> String {
        var install: [String: Any] = ["click_id": clickId]
        if let method = method { install["method"] = method }
        if let deepLink = deepLink { install["deep_link"] = deepLink }
        if let campaign = campaign { install["campaign"] = campaign }
        return Util.jsonString(["ok": true, "accepted": 2, "rejected": 0, "duplicates": 0, "install": install]) ?? "{}"
    }

    // MARK: - Apple Search Ads nişanı (10.3)

    func testAdsTokenIsSentWithAppInstallOnceAndCutTo1024() {
        let rig = InstallRig()
        rig.env.adsToken = String(repeating: "t", count: 1100)
        rig.core().flush(force: true)

        XCTAssertEqual(rig.env.tokenCalls, 1)
        XCTAssertEqual(rig.transport.names, ["SessionStart", "AppInstall"])
        let token = dict(rig.transport.install?["props"])[Core.adsTokenProp] as? String
        XCTAssertEqual(token, String(repeating: "t", count: 1024))

        // İkinci açılış: nə AppInstall var, nə nişan oxunur.
        rig.transport.raw.removeAll()
        rig.core().flush(force: true)
        XCTAssertEqual(rig.env.tokenCalls, 1)
        XCTAssertNil(rig.transport.install)
    }

    func testAdsTokenIsAbsentWhenUnavailableAndUserCannotForgeIt() {
        let rig = InstallRig()
        let core = rig.core()
        // Tətbiqin öz `ads_token` parametri adi «token» qaydası ilə atılır: sahə yalnız SDK-nın özündən gələ bilər.
        core.track("Purchase", props: ["ads_token": "forged", "value": 1], eventId: nil)
        core.flush(force: true)

        XCTAssertEqual(rig.env.tokenCalls, 1)
        XCTAssertNotNil(rig.transport.install)
        XCTAssertNil(rig.transport.install?["props"])
        let purchase = rig.transport.events.first { ($0["name"] as? String) == "Purchase" }
        XCTAssertEqual(dict(purchase?["props"])["value"] as? Int, 1)
        XCTAssertNil(dict(purchase?["props"])["ads_token"])
    }

    func testAdsTokenFollowsAdsConsentNotTrackingPermission() {
        // Reklam razılığı var, izləmə icazəsi (ATT) saxlanandan sonra geri alınır: sətir diskdə təmizlənəndə IDFA və klik
        // ID-ləri çıxır, nişan qalır və göndərilir (Apple onu icazəsiz verir, cihaz identifikatoru deyil; PROTOCOL.md 10.3).
        let revoked = InstallRig()
        revoked.env.attNeeded = true
        revoked.env.attStatus = "authorized"
        revoked.env.idfa = "EA7583CD-A667-48BC-B806-42ECB2B48606"
        revoked.env.adsToken = "token-without-att"
        let core = revoked.core()
        core.onDeepLink("https://shop.az/?gclid=GVAL9&utm_source=fb")
        var rows = revoked.queue.rows.map { $0.ctx + $0.payload }.joined()
        XCTAssertTrue(rows.contains("GVAL9"))
        XCTAssertTrue(rows.contains("token-without-att"))

        revoked.env.attStatus = "denied"
        revoked.transport.status = 500
        core.flush(force: true)
        rows = revoked.queue.rows.map { $0.ctx + $0.payload }.joined()
        XCTAssertFalse(rows.contains("GVAL9"))
        XCTAssertFalse(rows.contains("EA7583CD"))
        XCTAssertTrue(rows.contains("token-without-att"))

        revoked.transport.status = 200
        core.flush(force: true)
        XCTAssertEqual(revoked.env.tokenCalls, 1)
        XCTAssertEqual(dict(revoked.transport.install?["props"])[Core.adsTokenProp] as? String, "token-without-att")
        let sent = revoked.transport.raw.joined()
        XCTAssertFalse(sent.contains("GVAL9"))
        XCTAssertFalse(sent.contains("EA7583CD"))
        let ctx = dict(revoked.transport.posts.first?["ctx"])
        XCTAssertEqual(dict(ctx["consent"])["ads"] as? Bool, false)
        XCTAssertNil(dict(ctx["ids"])["idfa"])
        XCTAssertNil(dict(ctx["campaign"])["gclid"])

        // İzləmə icazəsi heç verilməyib, razılıq var: nişan oxunur və gedir.
        let denied = InstallRig()
        denied.env.attNeeded = true
        denied.env.attStatus = "denied"
        denied.env.adsToken = "token-denied-att"
        denied.core().flush(force: true)
        XCTAssertEqual(denied.env.tokenCalls, 1)
        XCTAssertEqual(dict(denied.transport.install?["props"])[Core.adsTokenProp] as? String, "token-denied-att")
        XCTAssertEqual(dict(dict(denied.transport.posts.first?["ctx"])["consent"])["ads"] as? Bool, false)

        // Reklam razılığı heç verilməyib: nişan oxunmur.
        let refused = InstallRig(SmartBeeOptions(consent: SmartBeeConsent(analytics: true, ads: false), debug: true))
        refused.env.adsToken = "token-refused"
        refused.core().flush(force: true)
        XCTAssertEqual(refused.env.tokenCalls, 0)
        XCTAssertNotNil(refused.transport.install)
        XCTAssertNil(refused.transport.install?["props"])

        // Başlanğıcda razılıq var, nişan növbədədir; göndərişdən əvvəl geri alınır: nişan klik ID-ləri kimi diskdəki
        // sətirdən və göndərilən gövdədən çıxır.
        let withdrawn = InstallRig()
        withdrawn.env.adsToken = "token-queued"
        let withdrawnCore = withdrawn.core()
        XCTAssertTrue(withdrawn.queue.rows.map { $0.payload }.joined().contains("token-queued"))
        withdrawnCore.setConsent(analytics: true, ads: false)
        XCTAssertFalse(withdrawn.queue.rows.map { $0.payload }.joined().contains("token-queued"))
        withdrawnCore.flush(force: true)
        let withdrawnCtx = dict(withdrawn.transport.posts.first?["ctx"])
        XCTAssertEqual(dict(withdrawnCtx["consent"])["ads"] as? Bool, false)
        XCTAssertNotNil(withdrawn.transport.install)
        XCTAssertNil(dict(withdrawn.transport.install?["props"])[Core.adsTokenProp])
        XCTAssertFalse(withdrawn.transport.raw.joined().contains("token-queued"))
    }

    func testTokenBoxWaitsForValueAndGivesUp() {
        let ready = TokenBox()
        ready.set("abc")
        XCTAssertEqual(ready.wait(seconds: 1), "abc")
        let failed = TokenBox()
        failed.set(nil)
        XCTAssertNil(failed.wait(seconds: 1))
        let late = TokenBox()
        XCTAssertNil(late.wait(seconds: 0))
    }

    // MARK: - Təxirə salınmış dərin keçid (10.5)

    func testDeferredLinkIsDeliveredOnceToListenerRegisteredBefore() {
        let rig = InstallRig()
        rig.transport.postBody = body()
        let core = rig.core()
        var received: [(String, String)] = []
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        XCTAssertTrue(received.isEmpty)

        core.flush(force: true)
        XCTAssertEqual(received.count, 1)
        // Həssas parametr (`token`) ünvan qaydaları ilə silinir, UTM qalır.
        XCTAssertEqual(received.first?.0, "https://shop.az/promo/summer?utm_source=fb")
        XCTAssertEqual(received.first?.1, "referrer")
        XCTAssertNil(rig.store.map[Core.Keys.installLink])
        XCTAssertEqual(rig.store.map[Core.Keys.installMethod], "referrer")

        // Eyni cavab yenidən gəlsə (təkrar göndərilmiş toplu) və dinləyici yenidən qoyulsa da ikinci dəfə verilmir.
        core.track("Purchase", props: nil, eventId: nil)
        core.flush(force: true)
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        XCTAssertEqual(received.count, 1)
    }

    func testListenerRegisteredAfterResponseIsCalledImmediately() {
        let rig = InstallRig()
        rig.transport.postBody = body(deepLink: "/promo/summer", method: "probabilistic")
        let core = rig.core()
        core.flush(force: true)
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], "/promo/summer")

        var received: [(String, String)] = []
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, "/promo/summer")
        XCTAssertEqual(received.first?.1, "probabilistic")
        XCTAssertNil(rig.store.map[Core.Keys.installLink])

        var second = 0
        core.onDeferredDeepLink { _, _ in second += 1 }
        XCTAssertEqual(second, 0)
    }

    func testNilRemovesTheListener() {
        let rig = InstallRig()
        rig.transport.postBody = body()
        let core = rig.core()
        var calls = 0
        core.onDeferredDeepLink { _, _ in calls += 1 }
        core.onDeferredDeepLink(nil)
        core.flush(force: true)
        XCTAssertEqual(calls, 0)
        // Keçid gözləyir: sonrakı dinləyici onu alır.
        XCTAssertNotNil(rig.store.map[Core.Keys.installLink])
        core.onDeferredDeepLink { _, _ in calls += 1 }
        XCTAssertEqual(calls, 1)
    }

    func testPendingLinkSurvivesRestartAndDeliveredLinkDoesNot() {
        let rig = InstallRig()
        rig.transport.postBody = body()
        rig.core().flush(force: true)
        XCTAssertNotNil(rig.store.map[Core.Keys.installLink])

        // Yeni proses: gözləyən keçid dinləyiciyə verilir.
        var calls = 0
        let second = rig.core()
        second.onDeferredDeepLink { _, _ in calls += 1 }
        XCTAssertEqual(calls, 1)

        // Üçüncü proses, `reset` və razılığın yenidən verilməsi: verilmiş keçid geri qayıtmır.
        let third = rig.core()
        third.onDeferredDeepLink { _, _ in calls += 1 }
        third.reset()
        third.onDeferredDeepLink { _, _ in calls += 1 }
        third.setConsent(analytics: false, ads: false)
        third.setConsent(analytics: true, ads: true)
        third.onDeferredDeepLink { _, _ in calls += 1 }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(rig.store.map[Core.Keys.installMethod], "referrer")
    }

    func testInvalidDeepLinkIsIgnoredButInstallIsStillRecorded() {
        // 8192-dən uzun keçid.
        let long = InstallRig()
        long.transport.postBody = body(deepLink: "https://shop.az/" + String(repeating: "a", count: Util.maxUrlLength))
        let core = long.core()
        var calls = 0
        core.onDeferredDeepLink { _, _ in calls += 1 }
        core.flush(force: true)
        XCTAssertEqual(calls, 0)
        XCTAssertNil(long.store.map[Core.Keys.installLink])
        XCTAssertEqual(long.store.map[Core.Keys.installMethod], "referrer")
        XCTAssertEqual(long.campaign?[Core.sbClick] as? String, clickId)
        XCTAssertTrue(long.env.logs.contains { $0.contains("deferred deep link is longer") })

        // JSON `null` və sətir olmayan dəyər.
        for value in [NSNull(), 42] as [Any] {
            let rig = InstallRig()
            rig.transport.postBody = body(deepLink: value)
            let core = rig.core()
            core.onDeferredDeepLink { _, _ in calls += 1 }
            core.flush(force: true)
            XCTAssertEqual(calls, 0)
            XCTAssertNil(rig.store.map[Core.Keys.installLink])
            XCTAssertEqual(rig.store.map[Core.Keys.installMethod], "referrer")
        }
    }

    func testMalformedInstallObjectIsIgnored() {
        // Üsulu olmayan və ya tanınmayan üsullu obyekt heç nəyi saxlamır (sonrakı düzgün cavab hələ emal oluna bilər);
        // obyekt olmayan dəyər də.
        let bodies = [body(method: nil), body(method: "none"), body(method: "Referrer"), body(method: 1),
                      "{\"ok\":true,\"install\":\"x\"}", "{\"ok\":true}", "not json"]
        for text in bodies {
            let rig = InstallRig()
            rig.transport.postBody = text
            let core = rig.core()
            var calls = 0
            core.onDeferredDeepLink { _, _ in calls += 1 }
            core.flush(force: true)
            XCTAssertEqual(calls, 0, text)
            XCTAssertNil(rig.store.map[Core.Keys.installMethod], text)
            XCTAssertNil(rig.store.map[Core.Keys.installLink], text)
            XCTAssertNil(rig.campaign, text)
        }
    }

    // MARK: - İlk toxunuş kampaniyası və `sb_click`

    func testServerCampaignIsFirstTouchAndSbClickSurvivesConsentScrub() {
        let rig = InstallRig()
        rig.transport.postBody = body(campaign: ["utm_source": "fb", "gclid": "GVAL9", "sb_click": clickId, "token": "x"])
        let core = rig.core()
        core.flush(force: true)

        let stored = rig.campaign
        XCTAssertEqual(stored?["utm_source"] as? String, "fb")
        XCTAssertEqual(stored?["gclid"] as? String, "GVAL9")
        XCTAssertEqual(stored?[Core.sbClick] as? String, clickId)
        XCTAssertNil(stored?["token"])
        XCTAssertNotNil(rig.store.map[Core.Keys.campaignAt])

        // Sonrakı toplunun konteksti kampaniyanı `sb_click` ilə daşıyır.
        rig.transport.raw.removeAll()
        core.track("Purchase", props: nil, eventId: nil)
        core.flush(force: true)
        var ctx = dict(rig.transport.posts.last?["ctx"])
        XCTAssertEqual(dict(ctx["campaign"])["gclid"] as? String, "GVAL9")
        XCTAssertEqual(dict(ctx["campaign"])[Core.sbClick] as? String, clickId)

        // Reklam razılığı geri alınır: klik ID-ləri diskdən silinir, `sb_click` və UTM qalır (10.2).
        core.setConsent(analytics: true, ads: false)
        let scrubbed = rig.campaign
        XCTAssertNil(scrubbed?["gclid"])
        XCTAssertEqual(scrubbed?["utm_source"] as? String, "fb")
        XCTAssertEqual(scrubbed?[Core.sbClick] as? String, clickId)

        rig.transport.raw.removeAll()
        core.track("Lead", props: nil, eventId: nil)
        core.flush(force: true)
        ctx = dict(rig.transport.posts.last?["ctx"])
        XCTAssertEqual(dict(ctx["consent"])["ads"] as? Bool, false)
        XCTAssertNil(dict(ctx["campaign"])["gclid"])
        XCTAssertEqual(dict(ctx["campaign"])["utm_source"] as? String, "fb")
        XCTAssertEqual(dict(ctx["campaign"])[Core.sbClick] as? String, clickId)
        XCTAssertFalse(rig.transport.raw.joined().contains("GVAL9"))
    }

    func testServerCampaignDoesNotReplaceAStoredCampaign() {
        let rig = InstallRig()
        rig.transport.postBody = body()
        let core = rig.core()
        core.onDeepLink("https://shop.az/?utm_source=ig")
        core.flush(force: true)

        XCTAssertEqual(rig.campaign?["utm_source"] as? String, "ig")
        XCTAssertNil(rig.campaign?[Core.sbClick])
        // Keçid yenə verilir: kampaniya qaydası keçidə təsir etmir.
        var calls = 0
        core.onDeferredDeepLink { _, _ in calls += 1 }
        XCTAssertEqual(calls, 1)
    }

    func testClickIdsOfServerCampaignNeedAdvertisingEligibility() {
        // iOS 14+, izləmə icazəsi yoxdur: platforma klik ID-si nə diskə yazılır, nə göndərilir; `sb_click` `click_id`-dən gəlir.
        let rig = InstallRig()
        rig.env.attNeeded = true
        rig.env.attStatus = "not_determined"
        rig.transport.postBody = body(campaign: ["utm_source": "fb", "gclid": "GVAL9"])
        let core = rig.core()
        core.flush(force: true)

        let stored = rig.campaign
        XCTAssertEqual(stored?["utm_source"] as? String, "fb")
        XCTAssertNil(stored?["gclid"])
        XCTAssertEqual(stored?[Core.sbClick] as? String, clickId)

        rig.transport.raw.removeAll()
        core.track("Purchase", props: nil, eventId: nil)
        core.flush(force: true)
        let ctx = dict(rig.transport.posts.last?["ctx"])
        XCTAssertEqual(dict(ctx["campaign"])[Core.sbClick] as? String, clickId)
        XCTAssertFalse(rig.transport.raw.joined().contains("GVAL9"))
    }

    func testServerCampaignValuesAreBoundedAndUnknownMembersDropped() {
        let rig = InstallRig()
        var campaign: [String: Any] = [
            "utm_source": String(repeating: "s", count: 600),
            "utm_id": "ignored",
            "utm_medium": 5,
            "utm_term": "",
            "gclid": String(repeating: "g", count: Util.maxUrlLength + 1),
            "sb_click": clickId,
        ]
        for name in Util.clickIds where name != "gclid" { campaign[name] = String(repeating: "c", count: 600) }
        rig.transport.postBody = body(campaign: campaign)
        rig.core().flush(force: true)

        guard let stored = rig.campaign else { return XCTFail("campaign not stored") }
        XCTAssertEqual((stored["utm_source"] as? String)?.count, 512)
        XCTAssertNil(stored["utm_id"])
        XCTAssertNil(stored["utm_medium"])
        XCTAssertNil(stored["utm_term"])
        XCTAssertNil(stored["gclid"])
        XCTAssertEqual(stored[Core.sbClick] as? String, clickId)
        // Klik ID-ləri sabit sırada, JSON 6 KB-ı keçənə qədər: siyahının ilki (`fbclid`) var, sonuncusu (`gad_source`) yoxdur.
        XCTAssertEqual((stored["fbclid"] as? String)?.count, 512)
        XCTAssertNil(stored["gad_source"])
        let json = Util.jsonString(stored) ?? ""
        XCTAssertLessThanOrEqual(json.utf8.count, Core.maxInstallCampaignBytes)
        XCTAssertGreaterThan(json.utf8.count, Core.maxInstallCampaignBytes - 600)
    }

    func testFirstTouchIgnoresAnExpiredStoredCampaign() {
        let rig = InstallRig()
        rig.transport.postBody = body()
        let core = rig.core()
        // Köhnəlmiş kampaniya nüvə başlayandan sonra diskdə peyda olur (kontekst artıq qurulub): cavab onu yox sayır.
        rig.store.map[Core.Keys.campaign] = "{\"utm_source\":\"old\"}"
        rig.store.map[Core.Keys.campaignAt] = String(rig.env.time - Core.campaignTtlMs - 1)
        core.flush(force: true)
        XCTAssertEqual(rig.campaign?["utm_source"] as? String, "fb")
        XCTAssertEqual(rig.campaign?[Core.sbClick] as? String, clickId)
    }

    // MARK: - Saxlanmış keçid və razılıq

    func testDeferredLinkLosesClickIdsWhenAdsConsentIsWithdrawn() {
        let rig = InstallRig()
        rig.transport.postBody = body(deepLink: "https://shop.az/promo?gclid=GVAL9&utm_source=fb")
        let core = rig.core()
        core.flush(force: true)
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], "https://shop.az/promo?gclid=GVAL9&utm_source=fb")

        core.setConsent(analytics: true, ads: false)
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], "https://shop.az/promo?utm_source=fb")
        var received: [(String, String)] = []
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, "https://shop.az/promo?utm_source=fb")
        XCTAssertEqual(received.first?.1, "referrer")
    }

    func testDeferredLinkIsStoredWithoutClickIdsWhenNotEligible() {
        // iOS 14+, izləmə icazəsi soruşulmayıb: keçid saxlananda da klik ID-siz təmizlənir (`DeepLinkOpen` ünvanı kimi).
        let rig = InstallRig()
        rig.env.attNeeded = true
        rig.env.attStatus = "not_determined"
        rig.transport.postBody = body(deepLink: "https://shop.az/promo?fbclid=FVAL9&utm_campaign=summer")
        let core = rig.core()
        var received: [(String, String)] = []
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        core.flush(force: true)
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, "https://shop.az/promo?utm_campaign=summer")
        XCTAssertFalse(rig.store.map.values.joined().contains("FVAL9"))
    }

    func testDeliveryStripsClickIdsWhenTrackingPermissionIsRevoked() {
        let rig = InstallRig()
        rig.env.attNeeded = true
        rig.env.attStatus = "authorized"
        rig.env.idfa = "EA7583CD-A667-48BC-B806-42ECB2B48606"
        rig.transport.postBody = body(deepLink: "https://shop.az/promo?gclid=GVAL9&utm_source=fb")
        let core = rig.core()
        core.flush(force: true)
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], "https://shop.az/promo?gclid=GVAL9&utm_source=fb")

        // İcazə sonradan geri alınır (razılıq qalır): verilən keçiddə klik ID-si yoxdur.
        rig.env.attStatus = "denied"
        var received: [(String, String)] = []
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, "https://shop.az/promo?utm_source=fb")
        XCTAssertNil(rig.store.map[Core.Keys.installLink])
    }

    func testRestoreDeferredLinkPutsBackOnlyAnUndeliveredInstallLink() {
        let rig = InstallRig()
        rig.transport.postBody = body()
        let core = rig.core()
        var received: [(String, String)] = []
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        core.flush(force: true)
        XCTAssertEqual(received.count, 1)
        let delivered = received[0].0

        // Dinləyici əsas axındakı çağırışdan əvvəl götürülüb: keçid geri qoyulur və növbəti dinləyicini gözləyir.
        core.onDeferredDeepLink(nil)
        core.restoreDeferredLink(delivered, method: "referrer")
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], delivered)
        // Gözləyən keçid varkən təkrar qaytarma (üsul fərqli olsa da) onu əvəz etmir.
        core.restoreDeferredLink("https://other.az/", method: "referrer")
        core.restoreDeferredLink("https://other.az/", method: "probabilistic")
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], delivered)
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received[1].0, delivered)
        XCTAssertEqual(received[1].1, "referrer")
        XCTAssertNil(rig.store.map[Core.Keys.installLink])

        // Verildikdən sonra boş keçidlə qaytarma heç nə etmir. Üsul müqayisə olunmur (Android ilə eyni): saxlanmış üsul
        // varsa keçid qaytarılır və verilişdə saxlanmış üsul işlədilir.
        core.restoreDeferredLink("", method: "referrer")
        XCTAssertEqual(received.count, 2)
        core.restoreDeferredLink(delivered, method: "probabilistic")
        XCTAssertEqual(received.count, 3)
        XCTAssertEqual(received[2].0, delivered)
        XCTAssertEqual(received[2].1, "referrer")
        XCTAssertNil(rig.store.map[Core.Keys.installLink])
        // Cavabı olmayan quraşdırmada (saxlanmış üsul yoxdur) qaytarma heç nə etmir.
        let fresh = InstallRig()
        let other = fresh.core()
        other.onDeferredDeepLink { link, method in received.append((link, method)) }
        other.restoreDeferredLink(delivered, method: "referrer")
        XCTAssertEqual(received.count, 3)
        XCTAssertNil(fresh.store.map[Core.Keys.installLink])
    }

    func testDeferredLinkLosesClickIdsWhenAnalyticsConsentIsWithdrawn() {
        // Analitika rədd ediləndə yol `forget` / `wipeStored`-dan keçir (`scrubCampaign` çağırılmır): keçid qalır, klik
        // ID-ləri diskdən yenə çıxır; razılıq yenidən veriləndə keçid təmiz verilir.
        let rig = InstallRig()
        rig.transport.postBody = body(deepLink: "https://shop.az/promo?gclid=G1&utm_source=fb")
        let core = rig.core()
        core.flush(force: true)
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], "https://shop.az/promo?gclid=G1&utm_source=fb")

        core.setConsent(analytics: false, ads: false)
        XCTAssertEqual(rig.store.map[Core.Keys.installLink], "https://shop.az/promo?utm_source=fb")
        XCTAssertEqual(rig.store.map[Core.Keys.installMethod], "referrer")
        XCTAssertNil(rig.store.map[Core.Keys.campaign])

        core.setConsent(analytics: true, ads: true)
        var received: [(String, String)] = []
        core.onDeferredDeepLink { link, method in received.append((link, method)) }
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, "https://shop.az/promo?utm_source=fb")
        XCTAssertEqual(received.first?.1, "referrer")
    }
}
