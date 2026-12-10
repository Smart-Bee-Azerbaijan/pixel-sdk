import Foundation
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// Consent state for the two purposes the SDK distinguishes.
public struct SmartBeeConsent: Sendable, Equatable {
    /// When `false` nothing is collected, stored or sent, and the queue and all identifiers are erased.
    public let analytics: Bool
    /// When `false` events are still sent, but no device identifier (IDFA, IDFV) or click id leaves the device and
    /// the server does not forward the events to advertising platforms.
    public let ads: Bool

    /// Creates a consent value.
    public init(analytics: Bool, ads: Bool) {
        self.analytics = analytics
        self.ads = ads
    }
}

/// Options for `SmartBee.initialize(key:options:)`.
public struct SmartBeeOptions: Sendable {
    /// Consent stated by the app at start, or `nil` when the app does not state it. When both this value and a choice
    /// stored by an earlier `SmartBee.setConsent` exist, the more restrictive one wins for each purpose. When neither
    /// exists, the `consent_default` of the key's remote configuration applies.
    public var consent: SmartBeeConsent?
    /// Verbose logging to the console (prefix `[SmartBee]`).
    public var debug: Bool
    /// `false` turns every automatic event off, regardless of the remote configuration.
    public var autoEvents: Bool
    /// Base URL of the collection server; only for tests or a first-party proxy.
    public var endpoint: String
    /// `false` means no device identifier is read or sent: neither the advertising identifier (IDFA), nor the vendor
    /// identifier (IDFV), nor the App Tracking Transparency status. Because the tracking permission is then unknown,
    /// on iOS 14 and later events are also not marked as eligible for advertising platforms.
    /// With `true` (the default) these are read only while advertising consent is given, and sent only when the user
    /// has authorized tracking; the SDK never shows the permission prompt, the app requests it itself.
    public var collectAdvertisingId: Bool
    /// Örtük SDK-nın adı (`react-native`, `flutter`): yalnız örtüklərin daxili mexanizmidir, açıq API deyil.
    var wrapper: String?
    var wrapperVersion: String?

    /// Creates options; every argument has a default.
    public init(
        consent: SmartBeeConsent? = nil,
        debug: Bool = false,
        autoEvents: Bool = true,
        endpoint: String = "https://c.cdnsb.net",
        collectAdvertisingId: Bool = true
    ) {
        self.consent = consent
        self.debug = debug
        self.autoEvents = autoEvents
        self.endpoint = endpoint
        self.collectAdvertisingId = collectAdvertisingId
        self.wrapper = nil
        self.wrapperVersion = nil
    }

    /// Örtüklər və testlər üçün: `wrapper` / `wrapperVersion` ilə.
    init(
        consent: SmartBeeConsent? = nil,
        debug: Bool = false,
        autoEvents: Bool = true,
        endpoint: String = "https://c.cdnsb.net",
        wrapper: String?,
        wrapperVersion: String?,
        collectAdvertisingId: Bool = true
    ) {
        self.consent = consent
        self.debug = debug
        self.autoEvents = autoEvents
        self.endpoint = endpoint
        self.collectAdvertisingId = collectAdvertisingId
        self.wrapper = wrapper
        self.wrapperVersion = wrapperVersion
    }
}

/// Nüvə hazır olana qədər gələn həyat dövrü keçidlərini uzlaşdırır (Android-dəki `Lifecycle.left` qaydası).
///
/// Ön plana keçid nüvə başlayana qədər gözləmə siyahısında qalır. Tətbiq bu arada arxa fona keçibsə həmin keçid
/// köhnəlir: icra olunsaydı AppOpen arxa fonda göndərilər, nüvə özünü ön planda sayar (sessiya bitməz) və
/// qayıdışda ikinci AppOpen gedərdi. İstənilən axından çağırıla bilər.
final class LaunchGate {
    private let lock = NSLock()
    private var epoch = 0

    private func current() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    /// Ön plana keçid çağırışı. İcra olunana qədər `leftBeforeStart` çağırılıbsa heç nə etmir.
    /// `at`: keçidin anı (bildiriş gələn an), AppOpen bu vaxtla yazılır.
    func foreground(at: Int64? = nil) -> (Core) -> Void {
        let issued = current()
        return { core in
            if self.current() == issued { core.onForeground(at: at) }
        }
    }

    /// Tətbiq nüvə başlamamış arxa fona keçdi: əvvəl verilmiş ön plan çağırışları köhnəlir.
    func leftBeforeStart() {
        lock.lock()
        epoch += 1
        lock.unlock()
    }
}

/// Gözləyən təkrar `initialize` çağırışının sərtləşdirən seçimləri. Ardıcıl gələn belə çağırışlar bir yazıda
/// birləşdirilir ki, gözləmə siyahısı böyüməsin.
struct RestrictLimits {
    var analytics: Bool
    var ads: Bool
    var noAdId: Bool
    /// Rədd nişanının nəsil nömrəsi (bax `ConsentTombstone`); nişan yazılmayıbsa nil.
    var token: Int?
    /// Çağıran axında qoyulmuş qadağaları götürən funksiyalar. Açar qadağanın növüdür (0: qadağa yoxdur, 1: analitika,
    /// 2: reklam, 3: hər ikisi), ona görə ən çox dörd funksiya saxlanır.
    var releases: [Int: () -> Void]

    /// Qadağanın növü (`releases` açarı).
    static func slot(denyAnalytics: Bool, denyAds: Bool) -> Int {
        return (denyAnalytics ? 1 : 0) + (denyAds ? 2 : 0)
    }

    /// Sonrakı çağırışı bununla birləşdirir: məhdudiyyətlər toplanır. Eyni növ qadağa artıq saxlanırsa sonrakının
    /// qadağası artıqdır: `redundant`-da qaytarılır və çağıran onu dərhal götürməlidir.
    func merging(_ later: RestrictLimits) -> (limits: RestrictLimits, redundant: [() -> Void]) {
        var merged = RestrictLimits(
            analytics: analytics || later.analytics,
            ads: ads || later.ads,
            noAdId: noAdId || later.noAdId,
            token: token,
            releases: releases
        )
        if let newer = later.token { merged.token = max(token ?? newer, newer) }
        var redundant: [() -> Void] = []
        for (slot, release) in later.releases {
            if merged.releases[slot] == nil {
                merged.releases[slot] = release
            } else {
                redundant.append(release)
            }
        }
        return (limits: merged, redundant: redundant)
    }
}

/// Gözləmə siyahısında ardıcıl gələn iki razılıq çağırışının birləşdirilməsi qaydası (Android ilə eyni).
enum PendingRule {
    /// true: gözləyən çağırış (`last`) bir məqsədi (analitika və ya reklam) rədd edir, yenisi isə onu yenidən verir.
    /// Belə cüt birləşdirilmir, hər ikisi icra olunur: əks halda aradakı silinmə (növbənin və identifikatorların
    /// silinməsi, reklam sahələrinin təmizlənməsi) itərdi.
    static func keepsWithdrawal(lastDenies: Bool, lastDeniesAds: Bool, nextDenies: Bool, nextDeniesAds: Bool) -> Bool {
        return (lastDenies && !nextDenies) || (lastDeniesAds && !nextDeniesAds)
    }
}

/// SDK növbəsi məşğul ikən (məsələn yavaş sorğu zamanı) gözləyən `track` / `screen` çağırışları. Ən çoxu `limit`
/// çağırış gözləyir; yenisi gələndə yer yoxdursa ən KÖHNƏSİ atılır (ən yeni vəziyyət qalır) və sayılır. `identify`,
/// razılıq, `reset`, `flush` və keçid çağırışları bura düşmür və heç vaxt atılmır. Çağırışların icra sırası dəyişmir:
/// hər çağırış SDK növbəsində öz yerində icra olunur, atılmış çağırışın yeri boş keçir.
/// Kilidi yoxdur: yalnız `SmartBee`-nin kilidi altında işlədilir.
final class BusyCalls {
    /// Gözləyən çağırış. `call` nil-dirsə çağırış atılıb və ya artıq götürülüb.
    final class Ticket {
        var call: ((Core) -> Void)?

        init(_ call: @escaping (Core) -> Void) {
            self.call = call
        }
    }

    private let limit: Int
    private var waiting: [Ticket] = []
    private var dropped = 0

    init(limit: Int) {
        self.limit = limit
    }

    /// Hazırda gözləyən çağırışların sayı.
    var count: Int { return waiting.count }

    /// Çağırışı siyahıya əlavə edir; siyahı doludursa ən köhnə gözləyən çağırışı atır.
    func add(_ call: @escaping (Core) -> Void) -> Ticket {
        if waiting.count >= limit, !waiting.isEmpty {
            let oldest = waiting.removeFirst()
            oldest.call = nil
            dropped += 1
        }
        let ticket = Ticket(call)
        waiting.append(ticket)
        return ticket
    }

    /// Çağırışın növbəsi çatdı: onu siyahıdan çıxarır və icra olunmalı funksiyanı qaytarır (atılıbsa nil).
    func take(_ ticket: Ticket) -> ((Core) -> Void)? {
        let call = ticket.call
        ticket.call = nil
        if let index = waiting.firstIndex(where: { $0 === ticket }) { waiting.remove(at: index) }
        return call
    }

    /// Son soruşulandan bəri atılmış çağırışların sayı (sayğac sıfırlanır).
    func takeDropped() -> Int {
        let count = dropped
        dropped = 0
        return count
    }
}

/// Yalnız bir dəfə `true` qaytaran bayraq (istənilən axından).
private final class Once {
    private let lock = NSLock()
    private var used = false

    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}

/// The public API of SmartBee Pixel.
///
/// Every method may be called from any thread, returns immediately and never throws. Calls made before
/// `initialize` are remembered (up to 100; consent changes and `reset` are never dropped) and executed once the SDK
/// has started. While the SDK is busy (for example during a slow request) at most 100 `track` / `screen` calls wait:
/// when more arrive the oldest waiting one is dropped; `identify`, consent changes, `reset`, `flush` and
/// `handleDeepLink` are never dropped. Inside an app extension the SDK does nothing.
public enum SmartBee {
    private static let maxPending = 100
    private static let kindCall = 0
    private static let kindConsent = 1
    private static let kindReset = 2
    private static let kindLifecycle = 3
    private static let kindRestrict = 4
    /// `onDeferredDeepLink` qeydiyyatı: öz növüdür ki, gözləmə siyahısının adi çağırış həddi onu atmasın və həyat dövrü
    /// çağırışları ilə birləşməsin; ardıcıl qeydiyyatlardan sonuncusu qalır.
    private static let kindListener = 5

    /// `initialize` bitənə qədər gözləyən çağırış. `discard`: çağırış icra olunmadan atılırsa onun qoyduğu qadağaları
    /// götürür. `denies` / `deniesAds`: razılıq çağırışı analitikanı / reklamı rədd edir. `persistNow`: icradan sonra
    /// növbə dərhal diskə yazılır.
    /// `limits`: yalnız `kindRestrict` üçün, çağırışın məhdudiyyətləri (ardıcıl çağırışları birləşdirmək üçün).
    private struct Pending {
        let kind: Int
        let denies: Bool
        let deniesAds: Bool
        let persistNow: Bool
        let call: (Core) -> Void
        let discard: (() -> Void)?
        let limits: RestrictLimits?
    }

    private static let queue = DispatchQueue(label: "az.smartbee.pixel", qos: .utility)
    private static let lock = NSLock()
    private static var initialized = false
    private static var core: Core?
    private static var fileQueue: FileQueue?
    private static var fileStore: FileStore?
    /// Razılıq rəddinin çağıran axında diskə yazılan nişanı (bax `ConsentTombstone`). İlk müraciətdə yaradılır.
    private static let tombstone = ConsentTombstone()
    /// Yalnız SDK növbəsində oxunur və yazılır: nüvənin icra etdiyi, amma nişanı hələ silinməmiş ən son nəsil.
    private static var appliedMark: Int?
    private static var pending: [Pending] = []
    /// `pending` içindəki adi çağırışların sayı və limitə görə atılanların sayı.
    private static var pendingCalls = 0
    private static var droppedCalls = 0
    /// SDK növbəsi məşğul ikən gözləyən `track` / `screen` çağırışları (bax `BusyCalls`). Yalnız `lock` altında işlədilir.
    private static let busyCalls = BusyCalls(limit: maxPending)
    private static var cachedAnonymousId: String?
    /// Sıfırdan böyükdürsə anonim ID-ni dəyişən çağırış (reset, razılığın geri alınması) hələ icra olunmayıb.
    private static var idHolds = 0
    /// `onDeferredDeepLink` qeydiyyatlarının nəsil nömrəsi (yalnız `lock` altında): nüvə keçidi silib əsas axına ötürənə
    /// qədər dinləyici dəyişibsə köhnəlmiş çağırış işləmir və keçidi nüvəyə qaytarır (bax `Core.restoreDeferredLink`).
    private static var listenerGeneration = 0
    private static var observers: [NSObjectProtocol] = []
    /// Başlanğıcın parametrləri: yaddaş oxunmayanda başlanğıc təxirə salınır və sonra təkrarlanır. Nüvə başlayandan sonra nil.
    private static var bootArgs: (key: String, options: SmartBeeOptions, env: AppleEnv)?
    /// Yalnız əsas axında oxunur və yazılır: növbəti aktivləşmədə AppOpen göndərilməlidirmi.
    private static var needsOpen = true
    /// Yalnız SDK növbəsində oxunur və yazılır: növbənin gecikdirilmiş yazısı artıq planlaşdırılıb.
    private static var trailingPersist = false
    private static var extensionNoted = false
    private static let launchGate = LaunchGate()
    /// Çağıran axında dərhal qoyulan razılıq qadağaları: nüvə onları hər sorğudan əvvəl yoxlayır.
    private static let consentGate = ConsentGate()
    /// Tətbiq genişlənməsində (app extension) UIApplication yoxdur və SDK işləmir.
    private static let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")

    /// Version of this SDK (semantic versioning), as sent in `sdk.version` of every batch.
    public static let sdkVersion: String = pixelSdkVersion

    /// Starts the SDK. Call it once, normally from `application(_:didFinishLaunchingWithOptions:)`.
    /// (The method is named `initialize` because `init` is a keyword in Swift.)
    ///
    /// A repeated call does not restart the SDK and does not change the key: it is logged, and only the stricter parts
    /// of its options are applied (purposes set to `false` in `consent`, and `collectAdvertisingId = false`).
    /// A call with a malformed key is logged and ignored; `initialize` may then be called again with a valid key.
    ///
    /// - Parameters:
    ///   - key: The project key (`^[a-z0-9]{8,16}$`), the same for iOS, Android and web.
    ///   - options: Start options.
    public static func initialize(key: String, options: SmartBeeOptions = SmartBeeOptions()) {
        if isExtension {
            noteExtension()
            return
        }
        guard Util.isValidKey(key) else {
            NSLog("[SmartBee] invalid source key, SDK is not started")
            return
        }
        lock.lock()
        if initialized {
            lock.unlock()
            // Həmişə yazılır (yalnız sazlama rejimində yox): səssiz atılan seçimlər inteqrasiya xətasıdır.
            NSLog("[SmartBee] initialize was already called: the key and options of the first call stay in effect; only stricter consent and collectAdvertisingId=false from this call are applied")
            restrict(options)
            return
        }
        initialized = true
        lock.unlock()

        // Ekran və cihaz məlumatı (UIKit) yalnız əsas axında oxuna bilər. Əsas axın gözlədilmir
        // (kilidlənmə riski): başqa axından başladılanda bu sahələr bir az sonra əlavə olunur.
        let env = AppleEnv(snapshot: AppleEnv.captureBase())
        let vendorId = options.collectAdvertisingId
        if Thread.isMainThread {
            env.merge(AppleEnv.captureUI(includeVendorId: vendorId))
        } else {
            DispatchQueue.main.async { env.merge(AppleEnv.captureUI(includeVendorId: vendorId)) }
        }
        lock.lock()
        bootArgs = (key: key, options: options, env: env)
        lock.unlock()
        queue.async { boot(key: key, options: options, env: env) }
        observeLifecycle()
    }

    /// Records an event.
    ///
    /// - Parameters:
    ///   - name: Event name, `^[A-Za-z][A-Za-z0-9_]{0,63}$`; an invalid name drops the event.
    ///   - props: Event parameters (JSON-like values, at most 4 levels deep). Keys that look like personal or secret
    ///     data (e-mail, phone, password, token, card, …) are dropped and e-mail-like text inside string values is masked.
    ///   - eventId: Your own event id for de-duplication with server-side events (for example an order number);
    ///     an invalid id is replaced by a generated UUID.
    public static func track(_ name: String, props: [String: Any]? = nil, eventId: String? = nil) {
        let at = clock()
        // Parametrlər çağıranın axınında kopyalanır: tətbiq eyni (dəyişən) quruluşu sonra dəyişə bilər.
        let copy = Util.snapshot(props)
        post(droppable: true) { core in
            if copy.oversized { core.note("props are too large or self-referential, dropped") }
            core.track(name, props: copy.value, eventId: eventId, at: at)
        }
    }

    /// Identifies the user; later events carry `user_id`.
    ///
    /// A `userId` that looks like an e-mail address or a phone number is never sent or stored in clear: the SHA-256
    /// of its normalised form is used instead. E-mail and phone values in `traits` are sent only as `email_sha256` /
    /// `phone_sha256`.
    public static func identify(_ userId: String, traits: [String: Any]? = nil) {
        let at = clock()
        let copy = Util.snapshot(traits)
        post { core in
            if copy.oversized { core.note("traits are too large or self-referential, dropped") }
            core.identify(userId, traits: copy.value, at: at)
        }
    }

    /// Records a screen view. The screen name is also attached to later events.
    public static func screen(_ name: String, props: [String: Any]? = nil) {
        let at = clock()
        let copy = Util.snapshot(props)
        post(droppable: true) { core in
            if copy.oversized { core.note("props are too large or self-referential, dropped") }
            core.screen(name, props: copy.value, at: at)
        }
    }

    /// Changes the consent and stores it for later launches.
    ///
    /// A withdrawal takes effect immediately, in the calling thread: no further request is sent for a withdrawn
    /// purpose, even if the SDK is busy or has not finished starting. With `analytics = false` the queue and all
    /// identifiers are erased. This call replaces the consent passed to `initialize` for the rest of the process.
    public static func setConsent(analytics: Bool, ads: Bool) {
        // Rədd əvvəlcə çağıran axında diskə yazılır: SDK növbəsi şəbəkə sorğusu ilə məşğul ikən proses ölsə də itmir.
        let value = (analytics ? "1" : "0") + (ads ? "1" : "0")
        let token = recordDenial(denyAnalytics: !analytics, denyAds: !ads, consent: value)
        let release = hold(denyAnalytics: !analytics, denyAds: !ads, holdId: !analytics, newId: nil)
        // Razılıq geri alınanda növbə diskdən də dərhal silinməlidir.
        post(kind: kindConsent, denies: !analytics, deniesAds: !ads, persistNow: true, discard: release) { core in
            core.setConsent(analytics: analytics, ads: ads)
            release()
            applied(token)
        }
    }

    /// Same as `setConsent(analytics:ads:)`.
    public static func setConsent(_ consent: SmartBeeConsent) {
        setConsent(analytics: consent.analytics, ads: consent.ads)
    }

    /// Logout: forgets the user id, the stored campaign and click ids, the screen name and the event counter, and
    /// starts a new anonymous id and session. `anonymousId` returns the new id right after this call.
    public static func reset() {
        let next = UUID().uuidString.lowercased()
        let release = hold(denyAnalytics: false, denyAds: false, holdId: true, newId: next)
        post(kind: kindReset, denies: false, deniesAds: false, persistNow: true, discard: release) { core in
            core.reset(newId: next)
            release()
        }
    }

    /// Sends the queue now instead of waiting for the next periodic flush.
    public static func flush() {
        post { $0.flush(force: true) }
    }

    /// Reports a deep link that opened the app. Call it from `application(_:open:options:)`,
    /// `scene(_:openURLContexts:)` or the universal-link handler; on iOS the SDK cannot observe links itself.
    /// Only `http`, `https` and hierarchical app schemes (`myapp://…`) are accepted; a URL longer than 8192
    /// characters is ignored and the same link reported again within 5 seconds is counted once. Sensitive query
    /// parameters and secret-looking path segments are removed before the URL is recorded.
    public static func handleDeepLink(_ url: URL) {
        let at = clock()
        let text = url.absoluteString
        if text.utf16.count > Util.maxUrlLength {
            // Uzun ünvan saxlanmır və heç bir emaldan keçmir.
            post { $0.note("deep link is longer than \(Util.maxUrlLength) characters, ignored") }
            return
        }
        post { $0.onDeepLink(text, at: at) }
    }

    /// Registers the listener for the deferred deep link of a tracking-link install (PROTOCOL.md, section 10.5).
    ///
    /// When the server attributes the first launch of this app to a click on a tracking link, the listener receives
    /// the link's deep link (as configured on the link: `myapp://promo/summer`, `/promo/summer`, `https://…`) and the
    /// attribution method: `referrer` (deterministic) or `probabilistic` (a match by IP address and device within
    /// 24 hours, which can be wrong). It is called at most once per install, on the main thread. A listener registered
    /// after the server has answered is called immediately; the value is deleted after delivery and is never delivered
    /// twice, not after a restart, `reset()` or a consent change either. Passing `nil` removes the listener. The SDK
    /// does not open the link.
    public static func onDeferredDeepLink(_ listener: ((String, String) -> Void)?) {
        lock.lock()
        listenerGeneration += 1
        let generation = listenerGeneration
        lock.unlock()
        var wrapped: ((String, String) -> Void)?
        if let call = listener {
            // Dinləyici həmişə əsas axında çağırılır; nüvə onu SDK növbəsindən çağırır. Bu arada tətbiq dinləyicini
            // dəyişibsə (və ya götürübsə) köhnə dinləyici işləmir: keçid nüvəyə qaytarılır və indiki dinləyiciyə verilir.
            wrapped = { link, method in
                DispatchQueue.main.async {
                    lock.lock()
                    let current = listenerGeneration == generation
                    lock.unlock()
                    if current {
                        call(link, method)
                    } else {
                        post(kind: kindListener) { $0.restoreDeferredLink(link, method: method) }
                    }
                }
            }
        }
        // Öz növü ilə: `initialize`-dən əvvəl çağırılanda adi çağırışların həddi onu atmır (bax `addPending`).
        post(kind: kindListener) { $0.onDeferredDeepLink(wrapped) }
    }

    /// Sets the SKAdNetwork conversion value of this install (PROTOCOL.md, section 11.3).
    ///
    /// `fine` is an integer 0–63; any other value makes the call do nothing (debug log). `coarse` is `"low"`,
    /// `"medium"` or `"high"`, or `nil`; any other value counts as absent (debug log). `lockWindow` is applied on
    /// iOS 16.1 and later and only together with a coarse value; in every other case it is ignored. The values are
    /// passed to the OS as given: nothing is clamped and a lower fine value is not refused.
    ///
    /// Depending on the iOS version the SDK calls `updatePostbackConversionValue(_:coarseValue:lockWindow:completionHandler:)`
    /// (16.1+; the two-argument form when `coarse` is `nil`), `updatePostbackConversionValue(_:completionHandler:)`
    /// (15.4–16.0) or `updateConversionValue(_:)` (14.0–15.3); it does nothing below iOS 14 and on tvOS, watchOS,
    /// visionOS and macOS without Catalyst. The first call, by this method or by the key's `skan` schema, registers the
    /// app for SKAdNetwork attribution. The call does not depend on consent or on the ATT status: it reaches the OS
    /// only, sends nothing to the server and creates no event. It runs on the SDK's queue and returns nothing; a call
    /// made before `initialize` waits like other calls. The last fine value and the highest coarse tier are remembered
    /// so that the configuration's schema never goes below them.
    public static func updateConversionValue(_ fine: Int, coarse: String? = nil, lockWindow: Bool = false) {
        post { $0.updateConversionValue(fine, coarse: coarse, lockWindow: lockWindow) }
    }

    /// The current anonymous id, or `nil` when the SDK has not started, analytics consent is missing or not known yet.
    /// After `reset()` the new id is returned immediately; after consent is withdrawn `nil` is returned immediately
    /// and the id created by a later grant becomes available asynchronously.
    public static var anonymousId: String? {
        lock.lock()
        defer { lock.unlock() }
        return cachedAnonymousId
    }

    // MARK: - Daxili

    /// Eventin vaxtı çağıranın axınında qeyd olunur: növbə yavaş şəbəkə sorğusu ilə məşğul ola bilər.
    private static func clock() -> Int64 {
        return Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// Tətbiq genişlənməsində SDK işləmir; bu barədə bir dəfə yazılır.
    private static func noteExtension() {
        lock.lock()
        let first = !extensionNoted
        extensionNoted = true
        lock.unlock()
        if first { NSLog("[SmartBee] app extensions are not supported, SDK does nothing here") }
    }

    /// Çağıran axında dərhal: razılıq qadağalarını qoyur və (`holdId`) keşlənmiş anonim ID-ni dəyişir. Qaytarılan
    /// funksiya çağırış nüvədə icra olunandan (və ya atılandan) sonra qadağaları götürür; yalnız bir dəfə işləyir.
    private static func hold(denyAnalytics: Bool, denyAds: Bool, holdId: Bool, newId: String?) -> () -> Void {
        consentGate.hold(denyAnalytics: denyAnalytics, denyAds: denyAds)
        if holdId {
            lock.lock()
            idHolds += 1
            // Razılıq yoxdursa (və ya SDK başlamayıbsa) ID onsuz da görünmür.
            if newId != nil, cachedAnonymousId != nil {
                cachedAnonymousId = newId
            } else {
                cachedAnonymousId = nil
            }
            lock.unlock()
        }
        let once = Once()
        return {
            if !once.take() { return }
            consentGate.release(denyAnalytics: denyAnalytics, denyAds: denyAds)
            if holdId {
                lock.lock()
                if idHolds > 0 { idHolds -= 1 }
                lock.unlock()
            }
        }
    }

    /// Rəddi çağıran axında diskə yazır (bax `ConsentTombstone`) və nişanın nəsil nömrəsini qaytarır.
    /// Tətbiq genişlənməsində SDK işləmir və heç nə yazılmır.
    private static func recordDenial(denyAnalytics: Bool, denyAds: Bool, consent: String?) -> Int? {
        if isExtension { return nil }
        return tombstone.record(denyAnalytics: denyAnalytics, denyAds: denyAds, consent: consent)
    }

    /// Nüvə `token` nəslinin çağırışını icra etdi. Yalnız SDK növbəsində çağırılır.
    private static func applied(_ token: Int?) {
        guard let token = token else { return }
        appliedMark = max(appliedMark ?? token, token)
    }

    /// İcra olunmuş rəddin nişanını silir, amma yalnız nəticə diskdədirsə: razılıq yaddaş faylına, təmizlənmiş növbə
    /// öz faylına yazılıb. Alınmasa nişan qalır və sonrakı çağırışda yenidən cəhd olunur. Yalnız SDK növbəsində çağırılır.
    private static func settleMark() {
        guard let token = appliedMark else { return }
        lock.lock()
        let store = fileStore
        let events = fileQueue
        lock.unlock()
        if let store = store, store.unsaved { return }
        if let events = events, !events.persist() { return }
        tombstone.settle(token)
        appliedMark = nil
    }

    /// Təkrar `initialize`-in sərtləşdirən seçimləri (bax `Core.restrict`).
    private static func restrict(_ options: SmartBeeOptions) {
        let consent = options.consent
        let collect = options.collectAdvertisingId
        if consent == nil, collect { return }
        let denyAnalytics = consent.map { !$0.analytics } ?? false
        let denyAds = consent.map { !$0.ads } ?? false
        // Rədd əvvəlcə çağıran axında diskə yazılır (razılıq dəyəri dəyişmir: bu məhdudiyyət saxlanmır).
        let token = recordDenial(denyAnalytics: denyAnalytics, denyAds: denyAds, consent: nil)
        let release = hold(denyAnalytics: denyAnalytics, denyAds: denyAds, holdId: denyAnalytics, newId: nil)
        let slot = RestrictLimits.slot(denyAnalytics: denyAnalytics, denyAds: denyAds)
        let limits = RestrictLimits(analytics: denyAnalytics, ads: denyAds, noAdId: !collect, token: token, releases: [slot: release])
        let entry = restrictEntry(limits)
        post(kind: kindRestrict, denies: denyAnalytics, deniesAds: denyAds, persistNow: true, discard: entry.discard, limits: limits, entry.call)
    }

    /// Məhdudiyyətlərdən gözləmə siyahısının yazısını qurur: icra olunanda (və ya atılanda) bütün qadağaları götürür.
    private static func restrictEntry(_ limits: RestrictLimits) -> Pending {
        let releases = Array(limits.releases.values)
        let done: () -> Void = {
            for item in releases { item() }
        }
        var consent: SmartBeeConsent?
        if limits.analytics || limits.ads {
            consent = SmartBeeConsent(analytics: !limits.analytics, ads: !limits.ads)
        }
        let chosen = consent
        let collect = !limits.noAdId
        let token = limits.token
        let call: (Core) -> Void = { core in
            core.restrict(consent: chosen, collectAdvertisingId: collect)
            done()
            applied(token)
        }
        return Pending(kind: kindRestrict, denies: limits.analytics, deniesAds: limits.ads, persistNow: true, call: call, discard: done, limits: limits)
    }

    /// Nüvəni yaradır və başladır. Yalnız SDK növbəsində çağırılır.
    ///
    /// Yaddaş faylları mövcuddur, amma oxunmursa (cihaz yenidən başlayıb, kilidi hələ açılmayıb) nüvə
    /// yaradılmır və heç nə yazılmır: əks halda SDK özünü ilk dəfə quraşdırılmış sayar və saxlanmış
    /// razılığın, anonim ID-nin və növbənin üstündən yazardı. Çağırışlar gözləmə siyahısında qalır,
    /// başlanğıc isə fayllar əlçatan olanda və ya tətbiq aktivləşəndə təkrar yoxlanılır.
    private static func boot(key: String, options: SmartBeeOptions, env: AppleEnv) {
        lock.lock()
        let ready = core != nil
        lock.unlock()
        if ready { return }

        let store = FileStore()
        let events = FileQueue()
        // Rədd nişanı da oxunmalıdır: oxunmursa içində icra olunmamış rədd ola bilər.
        tombstone.reload()
        if store.unreadable || events.unreadable || tombstone.unreadable {
            if options.debug { NSLog("[SmartBee] storage is not readable yet, start is postponed") }
            return
        }
        // Çağıran axında yazılmış, amma nüvədə icra olunmamış rədd (əvvəlki proses ölüb və ya nüvə hələ başlamamışdı):
        // nüvə onu heç nə göndərilməzdən əvvəl tətbiq edir.
        let saved = tombstone.current()
        let created = Core(
            key: key,
            options: options,
            store: store,
            queue: events,
            transport: URLSessionTransport(debug: options.debug),
            env: env,
            gate: consentGate,
            mark: saved.mark,
            conversion: StoreKitConversionCaller()
        )
        created.start()
        if saved.mark != nil { applied(saved.generation) }
        events.persist()
        lock.lock()
        core = created
        fileQueue = events
        fileStore = store
        bootArgs = nil
        let queued = pending
        let dropped = droppedCalls
        pending.removeAll()
        pendingCalls = 0
        droppedCalls = 0
        lock.unlock()
        if dropped > 0 { created.note("\(dropped) calls made before initialize were dropped (limit \(maxPending))") }
        for entry in queued { entry.call(created) }
        setAnonymousId(created.anonymousId)
        events.persist()
        settleMark()
        schedule(created, events, store)
        // Konfiq sorğusu uzun çəkə bilər, ona görə nüvə dərc olunandan və növbə diskə yazılandan sonra göndərilir.
        queue.async {
            created.refreshConfig()
            setAnonymousId(created.anonymousId)
            events.persist()
        }
    }

    /// Təxirə salınmış başlanğıcı yenidən yoxlayır.
    private static func retryBoot() {
        lock.lock()
        let saved = bootArgs
        lock.unlock()
        guard let args = saved else { return }
        queue.async { boot(key: args.key, options: args.options, env: args.env) }
    }

    /// Arxa fondan qayıdışda (və ilk açılışda) bir dəfə AppOpen göndərir. Yalnız əsas axında çağırılır.
    private static func openIfNeeded() {
        if !needsOpen { return }
        needsOpen = false
        // AppOpen-in vaxtı bildirişin gəldiyi andır, nüvənin onu emal etdiyi an yox.
        post(kind: kindLifecycle, launchGate.foreground(at: clock()))
    }

    /// Nüvənin anonim ID-sini açıq keşə yazır; ID-ni dəyişən çağırış hələ gözləyirsə keşə toxunmur.
    private static func setAnonymousId(_ value: String?) {
        lock.lock()
        if idHolds == 0 { cachedAnonymousId = value }
        lock.unlock()
    }

    /// Gözləmə siyahısına əlavə edir. Yalnız `lock` altında çağırılır. Atılan çağırışların `discard` funksiyalarını
    /// qaytarır: onlar kilid buraxılandan sonra çağırılmalıdır (özləri də eyni kilidi götürür).
    private static func addPending(_ entry: Pending) -> [() -> Void] {
        var discards: [() -> Void] = []
        if entry.kind == kindCall {
            // Adi çağırışlar məhdud sayda saxlanır; atılanlar sayılır və başlanğıcda sazlama loquna yazılır.
            if pendingCalls >= maxPending {
                droppedCalls += 1
                return discards
            }
            pendingCalls += 1
            pending.append(entry)
            return discards
        }
        if entry.kind == kindRestrict, let fresh = entry.limits {
            // Təkrar `initialize` çağırışları heç vaxt atılmır, amma siyahı da böyüməməlidir: ardıcıl gələnlər bir
            // yazıda birləşdirilir (məhdudiyyətlər toplanır). Siyahı dolubsa yeni çağırış sonuncu belə yazı ilə
            // birləşdirilib sona keçirilir: bu, yalnız sərtləşdirə bilər.
            var index: Int?
            if let last = pending.last, last.kind == kindRestrict {
                index = pending.count - 1
            } else if pending.count - pendingCalls >= maxPending {
                index = pending.lastIndex(where: { $0.kind == kindRestrict })
            }
            if let index = index, let old = pending[index].limits {
                let merged = old.merging(fresh)
                pending.remove(at: index)
                pending.append(restrictEntry(merged.limits))
                discards.append(contentsOf: merged.redundant)
                return discards
            }
            pending.append(entry)
            return discards
        }
        // Razılıq, reset və həyat dövrü çağırışları heç vaxt atılmır. Siyahı böyüməsin deyə ardıcıl gələn eyni növ
        // çağırışlardan yalnız sonuncusu qalır; razılığı (analitika və ya reklam) geri alan çağırış onu yenidən verən
        // çağırışla əvəz olunmur (aradakı silinmə itməsin).
        if let last = pending.last, last.kind == entry.kind, entry.kind != kindRestrict,
           !PendingRule.keepsWithdrawal(lastDenies: last.denies, lastDeniesAds: last.deniesAds, nextDenies: entry.denies, nextDeniesAds: entry.deniesAds) {
            pending[pending.count - 1] = entry
            if let discard = last.discard { discards.append(discard) }
            return discards
        }
        if pending.count - pendingCalls >= maxPending, entry.kind != kindRestrict {
            if let index = pending.lastIndex(where: { $0.kind == entry.kind }) {
                let old = pending.remove(at: index)
                if let discard = old.discard { discards.append(discard) }
            }
        }
        pending.append(entry)
        return discards
    }

    private static func post(
        kind: Int = 0,
        denies: Bool = false,
        deniesAds: Bool = false,
        persistNow: Bool = false,
        discard: (() -> Void)? = nil,
        limits: RestrictLimits? = nil,
        droppable: Bool = false,
        _ call: @escaping (Core) -> Void
    ) {
        if isExtension {
            discard?()
            return
        }
        lock.lock()
        guard let current = core else {
            // initialize hələ bitməyib: çağırış yadda saxlanır.
            let entry = Pending(kind: kind, denies: denies, deniesAds: deniesAds, persistNow: persistNow, call: call, discard: discard, limits: limits)
            let discards = addPending(entry)
            lock.unlock()
            for item in discards { item() }
            return
        }
        let events = fileQueue
        // SDK növbəsi yavaş sorğuda ilişibsə gözləyən `track` / `screen` çağırışları hədsiz yığılmamalıdır: ən çoxu
        // `maxPending` gözləyir və dolanda ən köhnəsi atılır. Qalan çağırışlar heç vaxt atılmır; sıra dəyişmir.
        var ticket: BusyCalls.Ticket?
        var direct: ((Core) -> Void)?
        if droppable {
            ticket = busyCalls.add(call)
        } else {
            direct = call
        }
        let waiting = ticket
        let plain = direct
        lock.unlock()
        queue.async {
            var work = plain
            lock.lock()
            if let waiting = waiting { work = busyCalls.take(waiting) }
            let dropped = busyCalls.takeDropped()
            lock.unlock()
            if dropped > 0 {
                current.note("\(dropped) track / screen calls made while the SDK was busy were dropped, oldest first (limit \(maxPending))")
            }
            // Atılmış çağırış: yeri boş keçir.
            guard let run = work else { return }
            run(current)
            setAnonymousId(current.anonymousId)
            guard let events = events else { return }
            if persistNow {
                events.persist()
                // Razılıq çağırışı icra olundu və nəticə diskdədir: çağıran axında yazılmış rədd nişanı silinir.
                settleMark()
            } else {
                persistLater(events)
            }
        }
    }

    /// Növbəni diskə yazır; son yazıdan 2 saniyə keçməyibsə yazını 2 saniyə sonraya planlaşdırır ki, event başqa
    /// SDK çağırışı olmasa da ən çox ~2 saniyəyə diskdə olsun. Yalnız SDK növbəsində çağırılır.
    private static func persistLater(_ events: FileQueue) {
        if events.persistSoon() { return }
        if trailingPersist { return }
        trailingPersist = true
        queue.asyncAfter(deadline: .now() + .seconds(2)) {
            trailingPersist = false
            events.persist()
        }
    }

    private static func schedule(_ core: Core, _ events: FileQueue, _ store: FileStore) {
        // Konfiq dəyişə bilər, ona görə növbəti fasilə hər dəfə yenidən oxunur.
        let interval = DispatchTimeInterval.milliseconds(Int(core.flushIntervalMs))
        queue.asyncAfter(deadline: .now() + interval) {
            store.retrySave()
            core.flush()
            events.persist()
            settleMark()
            schedule(core, events, store)
        }
    }

    #if canImport(UIKit) && !os(watchOS)
    /// `UIApplication.shared` tətbiq genişlənmələrində əlçatan deyil və onlar üçün yığılan kodda
    /// kompilyasiya xətası verir, ona görə obyekt icra vaxtı axtarılır. Genişlənmədə nil qaytarır.
    private static func application() -> UIApplication? {
        if isExtension { return nil }
        let selector = NSSelectorFromString("sharedApplication")
        guard UIApplication.responds(to: selector) else { return nil }
        return UIApplication.perform(selector)?.takeUnretainedValue() as? UIApplication
    }
    #endif

    private static func observeLifecycle() {
        #if canImport(UIKit) && !os(watchOS)
        // Genişlənmədə tətbiqin həyat dövrü bildirişləri gəlmir və arxa fon tapşırığı istənilə bilmir.
        if isExtension { return }
        let center = NotificationCenter.default
        let active = center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            retryBoot()
            // İdarə mərkəzi, icazə pəncərəsi və s. tətbiqi yalnız müvəqqəti qeyri-aktiv edir: bu, yeni açılış deyil.
            openIfNeeded()
        }
        let unlocked = center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: nil) { _ in
            retryBoot()
        }
        let terminating = center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            // Tətbiq bağlanır: növbə dərhal, çağıran (əsas) axında diskə yazılır. SDK növbəsi gözlənilmir
            // (o, şəbəkə sorğusu ilə məşğul ola bilər); `FileQueue` öz kilidi ilə qorunur.
            lock.lock()
            let events = fileQueue
            lock.unlock()
            events?.persist()
        }
        let background = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            needsOpen = true
            // Növbənin göndərilməsi və diskə yazılması üçün sistemdən qısa əlavə vaxt istənilir.
            let app = application()
            var task = UIBackgroundTaskIdentifier.invalid
            let finish = {
                if task != .invalid {
                    app?.endBackgroundTask(task)
                    task = .invalid
                }
            }
            if let app = app {
                task = app.beginBackgroundTask(withName: "az.smartbee.pixel.flush") {
                    // Vaxt bitdi: sistem bu çağırışdan qayıdan kimi tətbiqi dayandırır, ona görə tapşırıq
                    // burada, sinxron bitirilir (çağırış əsas axında gəlir).
                    finish()
                }
            }
            lock.lock()
            let current = core
            let events = fileQueue
            lock.unlock()
            if current == nil {
                // Nüvə hələ başlamayıb (Android ilə eyni qayda): gözləyən ön plan keçidi köhnəlir, arxa fona keçid isə
                // gözləmə siyahısına düşür və nüvə başlayanda icra olunur (sessiyanın vaxtı yazılır, növbə göndərilir).
                launchGate.leftBeforeStart()
                post(kind: kindLifecycle, persistNow: true) { $0.onBackground() }
            }
            queue.async {
                // Göndəriş uzun çəkə bilər: əvvəlcə növbə diskə yazılır ki, sistem tətbiqi dayandırsa da itməsin.
                events?.persist()
                current?.onBackground()
                events?.persist()
                DispatchQueue.main.async { finish() }
            }
        }
        lock.lock()
        observers = [active, unlocked, terminating, background]
        lock.unlock()
        // SDK gec başladıla bilər (məsələn React Native / Flutter-dən): tətbiq artıq aktivdirsə
        // didBecomeActive bir daha gəlməyəcək, ona görə vəziyyət indi oxunur (yalnız əsas axında).
        DispatchQueue.main.async {
            if let app = application(), app.applicationState == .active {
                openIfNeeded()
            }
        }
        #endif
    }
}
