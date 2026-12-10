import Foundation

/// SDK-nın bütün məntiqi. UIKit-dən asılı deyil və axın yaratmır:
/// bütün metodlar bir növbədən ardıcıl çağırılmalıdır (bunu `SmartBee` təmin edir).
final class Core {
    static let originCode = "code"
    static let originAuto = "auto"
    /// Uzaq qaydanın törətdiyi event (PROTOCOL.md 5.5, 8.1).
    static let originRule = "rule"
    /// Toplu cavabının `rev`-i ilə tətiklənən konfiq yeniləməsi bundan tez təkrarlanmır (PROTOCOL.md 8.3).
    static let revRefreshMs: Int64 = 60_000
    static let maxEventBytes = 32_000
    static let maxBodyBytes = 450_000
    static let maxBatchesPerFlush = 20
    static let backoffBaseMs: Int64 = 5_000
    static let backoffMaxMs: Int64 = 3_600_000
    /// Ən uzun mümkün gözləmə (1 saat + 20% kənarlaşma); bundan uzaq hədd saatın geri çəkilməsi deməkdir.
    static let maxWaitMs: Int64 = 3_600_000 + 720_000 + 1_000
    /// Söndürülmüş açar bu müddətdən sonra yenidən yoxlanır.
    static let keyOffTtlMs: Int64 = 3_600_000
    /// Saxlanmış kampaniyanın (son toxunuş) ömrü: 90 gün.
    static let campaignTtlMs: Int64 = 90 * 86_400_000
    /// Serverin `ctx` həddi 8 KB-dır; ondan böyük kontekst bütün toplunu rədd etdirərdi.
    static let maxCtxBytes = 7_000
    static let maxUserIdLength = 128
    static let maxScreenNameLength = 128
    /// Ekran adının təmizlənməzdən əvvəlki ən böyük uzunluğu.
    static let maxScreenInputLength = 2048
    /// JSON ədədinin itkisiz saxlaya bildiyi ən böyük tam ədəd (2^53).
    static let maxSeq: Int64 = 9_007_199_254_740_992
    /// Razılıq məlum olana qədər yaddaşda gözləyən eventlərin ən böyük sayı.
    static let maxHeld = 100
    /// Bu müddətdə təkrar ötürülən eyni keçid bir dəfə sayılır.
    static let linkRepeatMs: Int64 = 5_000
    /// `ctx.ids.att` üçün icazəli dəyərlər; reklam məlumatı yalnız `attAuthorized` vəziyyətində göndərilir.
    /// Eyni toplu bu qədər ardıcıl kodsuz `4xx` alandan sonra sətirləri bir-bir göndərilir (bax `Stuck`).
    static let stuckBatchTries = 3
    /// Tək göndərilən event bu qədər kodsuz `4xx` alandan və ya bu müddətdən sonra (hansı tez olsa) atılır.
    static let stuckRowTries = 5
    static let stuckRowMs: Int64 = 3 * 86_400_000
    /// Reklam razılığı geri alınanda yenidən təmizlənən event hissələri.
    static let adFields = ["props", "traits"]
    /// Yaddaş faylı pozulanda saxlanan razılıq dəyəri: yararsızdır, yəni növbəti açılışlarda da «oxunmur» (rədd) sayılır.
    static let consentUnreadable = "??"
    static let attAuthorized = "authorized"
    static let attStatuses: Set<String> = ["authorized", "denied", "restricted", "not_determined"]
    /// Apple Search Ads atribusiya nişanının `AppInstall`-dakı adı və ən böyük uzunluğu (PROTOCOL.md 10.3).
    static let adsTokenProp = "ads_token"
    static let maxAdsTokenLength = 1024
    /// Kollektorun öz klik identifikatoru kampaniyada (PROTOCOL.md 10.2, 10.5): reklam platformalarının klik
    /// ID-lərindən fərqli olaraq reklam razılığı geri alınanda silinmir.
    static let sbClick = "sb_click"
    /// Cavabın `install.method` dəyərinin icazəli dəyərləri (PROTOCOL.md 10.4); başqa dəyərli obyekt nəzərə alınmır.
    static let installMethods: Set<String> = ["referrer", "probabilistic"]
    /// Cavabdan saxlanan ilk toxunuş kampaniyasının ən böyük ölçüsü (JSON, bayt): kontekst həddindən (`maxCtxBytes`)
    /// kiçik qalsın deyə klik ID-ləri yalnız bu həddə qədər əlavə olunur.
    static let maxInstallCampaignBytes = 6_000
    /// SKAdNetwork konversiya sxemi ilk açılışdan bu qədər sonra qiymətləndirilmir: 35 gün, SKAdNetwork 4-ün son
    /// pəncərəsinin sonu (PROTOCOL.md 11.3).
    static let conversionWindowMs: Int64 = 35 * 86_400_000

    enum Keys {
        static let anon = "anon_id"
        static let user = "user_id"
        static let session = "session"
        static let seq = "seq"
        static let consent = "consent"
        static let campaign = "campaign"
        static let campaignAt = "campaign_at"
        static let appVersion = "app_version"
        static let config = "config"
        static let configEtag = "config_etag"
        static let configAt = "config_at"
        static let binding = "binding"
        static let keyOffAt = "key_off_at"
        /// Tanınan kodu olmayan `4xx` ilə ardıcıl rədd olunan toplunun vəziyyəti (bax `Stuck`).
        static let stuck = "stuck"
        /// Quraşdırma atribusiyası (PROTOCOL.md 10.5): serverin verdiyi üsul (`referrer` / `probabilistic`; varlığı
        /// cavabın bu quraşdırma üçün artıq emal olunduğunu göstərir) və tətbiqə hələ verilməmiş təxirə salınmış
        /// dərin keçid (verilən kimi silinir). `reset` və razılığın dəyişməsi bunlara toxunmur: quraşdırma birdir.
        static let installMethod = "install_method"
        static let installLink = "install_link"
        /// SKAdNetwork konversiya dəyəri (PROTOCOL.md 11.3): keçirilmiş son incə dəyər, keçirilmiş ən yüksək kobud pillə
        /// (`ConversionSchema.tiers` indeksi), sxemin sayğacları (JSON: ad → say), «nə isə keçirilib» nişanı,
        /// `lock_after` kilidinin nişanı və ilk açılışın vaxtı (35 günlük pəncərənin başlanğıcı). Quraşdırmaya aiddirlər
        /// və heç kimi tanıtmır: `reset` və razılığın dəyişməsi onlara toxunmur. İlk açılışın vaxtı razılıq qərarı məlum
        /// olan kimi — qərar nə olsa da — yazılır (`install_method` kimi); qalanı diskə yalnız analitika razılığı ilə düşür.
        static let skanFine = "skan_fine"
        static let skanCoarse = "skan_coarse"
        static let skanCounters = "skan_counters"
        static let skanRegistered = "skan_registered"
        static let skanLocked = "skan_locked"
        static let skanFirstAt = "skan_first_at"
    }

    /// Tanınan `error` kodu olmayan `4xx` cavabı ilə ardıcıl rədd olunan toplunun vəziyyəti (yaddaşda `Keys.stuck`
    /// açarında, proses yenidən başlasa da itmir). `key`: növbənin başındakı eventin mətninin hash-i; `fails`: bu
    /// başlıqla ardıcıl rədlərin sayı; `since`: ilk rəddin vaxtı; `solo`: sıfırdan böyükdürsə təcrid rejimidir və hələ
    /// bu qədər sətir bir-bir göndəriləcək.
    ///
    /// Qayda (Android ilə eyni): eyni toplu `stuckBatchTries` dəfə ardıcıl rədd olunursa sətirləri bir-bir göndərilir;
    /// tək göndərilən sətir `stuckRowTries` dəfə və ya `stuckRowMs` ərzində rədd olunursa atılır və qalanlar davam edir.
    /// `5xx`, şəbəkə xətası, `408` və `429` sayılmır: onlar əvvəlki kimi hədsiz, artan fasilə ilə təkrarlanır.
    private struct Stuck {
        var key: String
        var fails: Int
        var since: Int64
        var solo: Int

        var text: String { return "\(key)|\(fails)|\(since)|\(solo)" }

        /// Tanınan kodu olmayan `4xx` (serverin fasilə tələbləri `408` / `429` istisna).
        static func counts(_ status: Int) -> Bool {
            return status >= 400 && status <= 499 && status != 408 && status != 429
        }

        static func parse(_ text: String?) -> Stuck? {
            guard let text = text else { return nil }
            let parts = text.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, let fails = Int(parts[1]), let since = Int64(parts[2]), let solo = Int(parts[3]) else { return nil }
            if fails < 0 || solo < 0 || solo > 100 { return nil }
            return Stuck(key: parts[0], fails: fails, since: since, solo: solo)
        }
    }

    /// Keşin və növbənin aid olduğu açar və ünvan.
    static func binding(key: String, endpoint: String) -> String {
        var base = endpoint
        while base.hasSuffix("/") { base.removeLast() }
        return key + "|" + base
    }

    /// Reklam məlumatının indiki vəziyyəti (bax `adState`).
    private struct AdState {
        /// Toplu reklam platformalarına ötürülə bilər: klik ID-lər və cihaz identifikatorları gedir, `consent.ads` true-dur.
        var eligible: Bool
        /// `ctx.ids.att` üçün ATT vəziyyəti; oxunmayıbsa və ya sistemdə yoxdursa nil.
        var status: String?
        /// Göndərilə bilən IDFA; yoxdursa nil.
        var idfa: String?
    }

    private let key: String
    private let options: SmartBeeOptions
    private let disk: Store
    private let queue: EventQueue
    private let transport: Transport
    private let env: Env
    private let gate: ConsentGate
    private let endpoint: String
    /// Keşlənmiş konfiq, ETag və növbə bu açar və ünvana aiddir; başqası ilə başladılanda atılır.
    private let bound: String

    private(set) var config = RemoteConfig.standard
    /// Razılıq məlum olana və SDK işlək olana qədər yaddaşdakı müvəqqəti qat, sonra birbaşa disk.
    private var store: Store
    private var pending: PendingStore?
    private var analytics = true
    private var ads = true
    /// İstifadəçinin `setConsent` ilə saxlanmış seçimi (`10` kimi iki simvol); yoxdursa nil.
    private var userConsent: String?
    /// Yerli yaddaş pozulub və ya saxlanmış razılıq dəyəri yararsızdır: əvvəlki rədd itmiş ola bilər. Razılıq
    /// `setConsent` və ya `initialize`-in `consent` seçimi ilə yenidən bildirilənə qədər hər iki məqsəd rədd edilmiş
    /// sayılır («heç vaxt bildirilməyib» kimi yox).
    private var consentLost = false
    /// Əvvəlki prosesdə (və ya nüvə başlamamış) çağıran axında yazılmış, hələ icra olunmamış rədd nişanı.
    private let mark: ConsentMark?
    /// Növbədə reklam məlumatı daşıyan sətir ola bilər (bax `scrubQueue`).
    private var adRows = true
    /// Növbədə `ads_token` daşıyan sətir (`AppInstall`) ola bilər: reklam razılığı geri alınanda silinir (bax `scrubQueue`).
    private var tokenRows = true
    /// `initialize`-in `consent` seçimi. Sonrakı `setConsent` onu əvəz edir (yeni açıq seçim daha təzədir).
    private var initConsent: SmartBeeConsent?
    /// Təkrar `initialize` çağırışının qoyduğu məhdudiyyətlər: yalnız sərtləşdirir, növbəti `setConsent`-ə qədər qalır.
    private var restrictAnalytics = false
    private var restrictAds = false
    private var collectAdId: Bool
    /// Bu açar və ünvan üçün konfiq nə vaxtsa alınıb (keşdə var).
    private var haveConfig = false
    /// Server açarı tanımır və ya açar söndürülüb (`unknown_key`). Heç nə göndərilmir və yeni event yığılmır, amma növbə
    /// silinmir; `keyOffTtlMs`-dən sonra konfiq yenidən soruşulur.
    private var keyOff = false
    private var keyOffAt: Int64 = 0
    /// Konfiq heç vaxt alınmayıb və nə tətbiq, nə istifadəçi razılıq bildirməyib: serverin `consent_default` dəyəri
    /// hələ məlum deyil. Bu vəziyyətdə heç nə diskə yazılmır və göndərilmir; eventlər yaddaşda gözləyir.
    private var undecided = false
    private var held: [String] = []
    private var anonId = ""
    private var userId: String?
    private var screenName: String?
    private var foreground = false
    private var inSessionStart = false
    private var failures = 0
    private var nextAttemptAt: Int64 = 0
    private var holdUntil: Int64 = 0
    private var configFailures = 0
    private var configRetryAt: Int64 = 0
    /// Toplu cavabının `rev`-i ilə son tətiklənmiş konfiq yeniləməsinin vaxtı (0: heç olmayıb) və göndəriş bitəndə
    /// yeniləmənin gözlədiyi nişanı (bax `noteRevision`, `flush`).
    private var lastRevRefreshAt: Int64 = 0
    private var revRefresh = false
    private var lastLink: String?
    private var lastLinkAt: Int64 = 0
    private var started = false
    /// «Yeni versiya var» xəbərdarlığı artıq yazılıb (proses boyu bir dəfə yazılır).
    private var updateNoticed = false
    /// Təxirə salınmış dərin keçidin dinləyicisi (`SmartBee.onDeferredDeepLink`); əsas axına keçidi `SmartBee` edir.
    private var linkListener: ((String, String) -> Void)?

    /// SKAdNetwork konversiya dəyərinin yadda saxlanan vəziyyəti (PROTOCOL.md 11.3; açarlar `Keys.skan…`).
    private struct ConversionState: Equatable {
        /// Keçirilmiş son incə dəyər (metod aşağı sala bilər, sxem yalnız bundan yuxarı keçirir); heç nə keçirilməyibsə nil.
        var fine: Int?
        /// Keçirilmiş ən yüksək kobud pillə (`ConversionSchema.tiers` indeksi); heç biri keçirilməyibsə nil.
        var coarse: Int?
        /// Sxemin sayğacları: `fine` yazısı olan hər ad üçün sxem alınandan bəri qəbul olunmuş eventlərin sayı.
        var counters: [String: Int] = [:]
        /// Metod və ya sxem nə isə keçirib: tətbiq SKAdNetwork üçün qeydiyyatdan keçib.
        var registered = false
        /// `lock_after` kilidi keçirilib (quraşdırmada ən çox bir dəfə).
        var locked = false
    }
    private var conversion = ConversionState()
    /// Vəziyyət dəyişib, amma analitika razılığı olmadığından (və ya hələ məlum olmadığından) diskə yazılmayıb.
    private var conversionUnsaved = false
    /// Bu quraşdırmada SDK-nın ilk açılışının vaxtı: diskdəki nişan, yoxdursa bu prosesdə `start`-ın anı. Nişan razılıq
    /// qərarı məlum olan kimi yazılır (`persistFirstLaunch`); ona qədər yalnız yaddaşdadır — ilk konfiq cavabına qədər
    /// diskə heç nə yazılmır (PROTOCOL.md 7).
    private var firstSeenAt: Int64 = 0
    /// SKAdNetwork çağırışını edən; testlərdə saxta tətbiq.
    private let caller: ConversionCaller

    /// `gate`: açıq çağırışların çağıran axında dərhal qoyduğu razılıq qadağaları (bax `ConsentGate`).
    /// `mark`: çağıran axında diskə yazılmış, hələ icra olunmamış rədd nişanı (bax `ConsentMark`); `start` onu tətbiq edir.
    /// `conversion`: SKAdNetwork çağırışını edən (PROTOCOL.md 11.3); verilməyibsə sistemin özü (macOS-da heç nə etmir).
    init(
        key: String,
        options: SmartBeeOptions,
        store: Store,
        queue: EventQueue,
        transport: Transport,
        env: Env,
        gate: ConsentGate = ConsentGate(),
        mark: ConsentMark? = nil,
        conversion: ConversionCaller? = nil
    ) {
        self.key = key
        self.mark = mark
        self.caller = conversion ?? (StoreKitConversionCaller() as ConversionCaller)
        self.options = options
        self.disk = store
        self.store = store
        self.queue = queue
        self.transport = transport
        self.env = env
        self.gate = gate
        self.initConsent = options.consent
        self.collectAdId = options.collectAdvertisingId
        var base = options.endpoint
        while base.hasSuffix("/") { base.removeLast() }
        self.endpoint = base
        self.bound = Core.binding(key: key, endpoint: options.endpoint)
    }

    /// Razılıq yoxdursa və ya hələ məlum deyilsə nil.
    var anonymousId: String? { return started && analytics && !undecided ? anonId : nil }

    var flushIntervalMs: Int64 { return config.flushIntervalMs }

    /// Açar server tərəfindən söndürülüb (`unknown_key`): heç nə yığılmır və göndərilmir.
    var paused: Bool { return keyOff }

    private var autoEvents: Bool { return options.autoEvents }

    /// Reklam razılığı var (və çağıran axında geri alınmayıb). İzləmə icazəsindən (ATT) asılı deyil: Apple Search Ads
    /// nişanı (`ads_token`) yalnız buna bağlıdır, cihaz identifikatorları və klik ID-ləri isə `adState().eligible`-ə.
    private var adsConsent: Bool { return ads && !gate.adsDenied }

    /// Reklam identifikatoru (IDFA) və ATT vəziyyəti oxuna bilər: tətbiqin `collectAdvertisingId` seçimi açıqdır və konfiqin
    /// `auto.ads_id` açarı söndürülməyib (PROTOCOL.md 8.2; açar seçimin `false` dəyəri kimi işləyir).
    private var adIdAllowed: Bool { return collectAdId && config.auto("ads_id") }

    private func log(_ message: String) {
        if options.debug { env.log(message) }
    }

    /// Sazlama rejimində bir sətir yazır (`SmartBee`-nin öz xəbərləri üçün).
    func note(_ message: String) {
        log(message)
    }

    /// Konfiqdəki `sdk_latest` bu SDK-nın versiyasından yenidirsə sazlama rejimində bir dəfə xəbər verir.
    /// Davranışa təsir etmir; yararsız və ya olmayan dəyər nəzərə alınmır.
    private func noticeUpdate() {
        if updateNoticed || !options.debug { return }
        guard let latest = config.sdkLatest, Util.isNewer(latest, than: pixelSdkVersion) else { return }
        updateNoticed = true
        log("SmartBee Pixel \(latest) is available (this app uses \(pixelSdkVersion)). Update the dependency to get fixes.")
    }

    // MARK: - Başlanğıc

    func start() {
        rebind()
        let cached = RemoteConfig.parse(disk.get(Keys.config))
        config = cached ?? RemoteConfig.standard
        haveConfig = cached != nil
        conversion = loadConversion()
        // İlk açılışın vaxtı — SKAdNetwork sxeminin 35 günlük pəncərəsinin başlanğıcı (PROTOCOL.md 11.3). Heç kimi tanıtmır
        // (`install_method` kimi quraşdırmanındır) və pəncərə əsl ilk açılışdan sayılmalıdır, razılıq (və onunla AppInstall)
        // sonra gəlsə də: sistemin pəncərələri elə o gün başlayır. Ona görə razılıq qərarı məlum olan kimi — qərar nə olsa
        // da — diskə yazılır (aşağıda və `applyConsent`-də); qərar hələ yoxdursa (ilk konfiq cavabı gözlənir) yaddaşda
        // qalır, çünki o ana qədər diskə heç nə yazılmır. SDK köhnə versiyadan yenilənibsə bu SDK-nın ilk açılışı götürülür
        // (daha erkən an məlum deyil).
        firstSeenAt = conversionFirstLaunch() ?? env.now()
        keyOffAt = disk.get(Keys.keyOffAt).flatMap { Int64($0) } ?? 0
        keyOff = keyOffAt != 0
        if let saved = disk.get(Keys.consent) {
            // Yararsız dəyər razılıq sayılmır və «bildirilməyib» kimi də oxunmur.
            if ConsentMark.consentValues.contains(saved) {
                userConsent = saved
            } else {
                consentLost = true
            }
        } else if disk.corrupt {
            consentLost = true
            // Yaddaş faylı pozulub və boş başlayır: «oxunmur» qeydi saxlanır ki, növbəti açılışda razılıq «heç vaxt
            // bildirilməyib» sayılmasın (Android-dəki `??` kimi). Yalnız yeni `setConsent` onu əvəz edir.
            disk.put(Keys.consent, Core.consentUnreadable)
        }
        if let mark = mark {
            // Nişan saxlanmış dəyərdən təzədir: çağırış edilib, amma nüvə onu diskə yazmağa çatmayıb.
            if let value = mark.consent, ConsentMark.consentValues.contains(value) {
                disk.put(Keys.consent, value)
                userConsent = value
                consentLost = false
            }
            // Analitika rədd edilmişdi: razılıq sonra yenidən verilibsə belə köhnə növbə və identifikatorlar silinir.
            if mark.wipe { wipeStored() }
        }
        if consentLost { log("stored consent is unreadable: both purposes stay denied until setConsent is called") }
        undecided = !haveConfig && !stated()
        resolve()
        if undecided || dormant() {
            let layer = PendingStore(disk)
            pending = layer
            store = layer
        }
        persistFirstLaunch()
        if analytics {
            if let saved = store.get(Keys.anon), Util.isValidId(saved) {
                anonId = saved
            } else {
                anonId = env.uuid()
                store.put(Keys.anon, anonId)
            }
            if let saved = store.get(Keys.user) {
                let cleaned = Util.text(saved, limit: Core.maxUserIdLength)
                userId = cleaned.isEmpty ? nil : cleaned
            }
        } else {
            anonId = env.uuid()
            forget()
        }
        started = true
        if !config.enabled { clearQueue() }
        if !ads || mark?.scrub == true {
            scrubCampaign()
            scrubQueue(withdrawn: true)
        } else if queue.count > 0, analytics, !undecided, !dormant(), !adState().eligible {
            // Əvvəlki işə düşmədən qalan sətirlər: izləmə icazəsi bu arada geri alınıbsa reklam məlumatı diskdə qalmır.
            scrubQueue(withdrawn: !adsConsent)
        }
        noticeUpdate()
        _ = dropDisabledDeferredLink()
        // Keşlənmiş sxemin sayğacları AppInstall-dan əvvəl uyğunlaşdırılır ki, o da (sxemdədirsə) sayılsın; qeydiyyat
        // ondan sonra gəlir (AppInstall özü nə isə keçiribsə artıq lazım deyil).
        conversionSchemaReceived()
        lifecycleVersionEvents()
        registerConversion()
    }

    /// Saxlanmış konfiq və növbə başqa açara və ya ünvana aiddirsə atılır (identifikatorlar və razılıq qalır).
    private func rebind() {
        if disk.get(Keys.binding) == bound { return }
        for name in [Keys.config, Keys.configEtag, Keys.configAt, Keys.keyOffAt] { disk.remove(name) }
        clearQueue()
    }

    /// Konfiq və ya növbə diskə yazılmazdan əvvəl onların hansı açara aid olduğu qeyd olunur.
    private func bind() {
        if disk.get(Keys.binding) != bound { disk.put(Keys.binding, bound) }
    }

    private func clearQueue() {
        if queue.count > 0 { queue.clear() }
        if disk.get(Keys.stuck) != nil { disk.remove(Keys.stuck) }
    }

    /// Növbəni say və bayt həddinə endirir; atılan (ən köhnə) eventlər sazlama rejimində xəbər verilir.
    private func trimQueue() {
        if !options.debug {
            queue.trim(config.maxQueue)
            return
        }
        let before = queue.count
        queue.trim(config.maxQueue)
        let dropped = before - queue.count
        if dropped > 0 { log("queue is full (limit \(config.maxQueue) events / 5 MB), dropped \(dropped) oldest events") }
    }

    /// Razılığı tətbiq (`initialize` seçimi) və ya istifadəçi (`setConsent`) bildiribsə true.
    private func stated() -> Bool {
        return userConsent != nil || initConsent != nil || consentLost
    }

    /// Analitika tətbiq və ya istifadəçi tərəfindən açıq şəkildə rədd edilib: şəbəkəyə çıxılmır.
    private func deniedByHost() -> Bool {
        return restrictAnalytics || (stated() && !analytics)
    }

    /// Açar söndürülüb və ya konfiq SDK-nı söndürüb: event yığılmır və göndərilmir.
    private func dormant() -> Bool {
        return keyOff || !config.enabled
    }

    /// Qüvvədə olan razılığı hesablayır. Hər məqsəd üçün ən məhdudlaşdırıcı açıq dəyər qalib gəlir: istifadəçinin
    /// saxlanmış seçimi ilə `initialize`-in `consent` seçimindən biri `false` deyirsə nəticə `false`-dur. Heç biri
    /// yoxdursa konfiqin `consent_default` dəyəri işləyir, o da `consentWhenUnstated`-dən yuxarı qalxa bilmir.
    private func resolve() {
        var a = true
        var d = true
        if consentLost {
            // Saxlanmış razılıq oxunmur: əvvəlki rədd itmiş ola bilər. `initialize`-in `consent` seçimi onu yumşalda
            // bilmir; yalnız yeni `setConsent` razılığı yenidən bildirir (Android ilə eyni qayda).
            a = false
            d = false
        } else if userConsent != nil || initConsent != nil {
            if let user = userConsent {
                a = user.hasPrefix("1")
                d = user.hasSuffix("1")
            }
            if let initial = initConsent {
                a = a && initial.analytics
                d = d && initial.ads
            }
        } else {
            a = consentWhenUnstated && config.consentAnalytics
            d = consentWhenUnstated && config.consentAds
        }
        analytics = a && !restrictAnalytics
        ads = d && !restrictAds
    }

    /// Analitika razılığı yoxdur: növbə, gözləyən eventlər və bütün identifikatorlar silinir.
    private func forget() {
        clearQueue()
        held.removeAll()
        pending = nil
        store = disk
        undecided = false
        wipeStored()
        // Təxirə salınmış dərin keçid quraşdırmaya aiddir və qalır, amma bu yol `scrubCampaign`-dən keçmir: klik ID-ləri
        // ondan da indi çıxır (`store` artıq diskdir). Android ilə eyni qayda.
        scrubDeferredLink()
        userId = nil
        lastLink = nil
    }

    /// Növbəni və diskdəki bütün identifikatorları silir.
    private func wipeStored() {
        clearQueue()
        for name in [Keys.anon, Keys.user, Keys.session, Keys.seq, Keys.campaign, Keys.campaignAt] { disk.remove(name) }
    }

    /// Razılıq müsbət həll olundu: gözləyən yazılar diskə, gözləyən eventlər növbəyə keçir. SDK söndürülübsə
    /// (açar naməlumdur və ya konfiq `enabled: false` deyir) identifikatorlar diskə yazılmır.
    private func settle() {
        if dormant() {
            held.removeAll()
            return
        }
        // Razılıq məlum olmayanda gələn keçidin klik ID-ləri yalnız yaddaşdadır (gözləyən kampaniya və gözləyən
        // `DeepLinkOpen` eventi). Reklama yararlı deyilsə onlar diskə yazılmazdan əvvəl, burada silinir.
        var adsOn = true
        if pending != nil || !held.isEmpty { adsOn = adState().eligible }
        if !adsOn { scrubCampaign() }
        pending?.commit()
        pending = nil
        store = disk
        if !held.isEmpty {
            bind()
            let ctx = context()
            let strip = config.stripParams
            let keepToken = adsConsent
            for payload in held { queue.add(ctx: ctx, payload: adsOn ? payload : Core.cleanedPayload(payload, strip: strip, keepToken: keepToken)) }
            trimQueue()
            held.removeAll()
        }
    }

    /// `analytics` dəyəri dəyişə biləcək hər yerdən sonra çağırılır (razılıq artıq məlumdur).
    private func applyConsent(was: Bool) {
        undecided = false
        persistFirstLaunch()
        if !analytics {
            forget()
            return
        }
        // Razılıq geri alınıb yenidən verilibsə köhnə anonim ID ilə əlaqə qalmamalıdır.
        if !was { anonId = env.uuid() }
        settle()
        store.put(Keys.anon, anonId)
        // Razılıqsız yaddaşda qalmış konversiya vəziyyəti indi diskə yazılır (PROTOCOL.md 11.3).
        if conversionUnsaved { saveConversion() }
        if !ads {
            scrubCampaign()
            scrubQueue(withdrawn: true)
        }
        // Razılıq SDK başlayandan sonra verilibsə AppInstall / AppUpdate indi qiymətləndirilir (yenə bir dəfə).
        lifecycleVersionEvents()
    }

    /// İlk açılışda AppInstall, versiya dəyişəndən sonrakı ilk açılışda AppUpdate.
    private func lifecycleVersionEvents() {
        if !started || !analytics || dormant() { return }
        guard let app = env.deviceContext()["app"] as? [String: Any] else { return }
        let version = app["version"] as? String ?? ""
        let build = app["build"] as? String ?? ""
        let current = version + "|" + build
        let previous = store.get(Keys.appVersion)
        if previous == current { return }
        store.put(Keys.appVersion, current)
        guard autoEvents, config.auto("lifecycle") else { return }
        if let previous = previous {
            let parts = previous.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            track("AppUpdate", props: ["previous_version": parts.first ?? "", "previous_build": parts.count > 1 ? parts[1] : ""], eventId: nil, origin: Core.originAuto)
        } else {
            // İlk açılış: Apple Search Ads atribusiya nişanı (iOS 14.3+, PROTOCOL.md 10.3) `AppInstall` ilə yalnız reklam
            // razılığı olanda gedir; izləmə icazəsindən (ATT) asılı deyil (Apple onu icazəsiz verir, cihaz identifikatoru
            // deyil). Razılıq yoxdursa və ya konfiqin `auto.ads_token` açarı söndürülübsə (PROTOCOL.md 8.2) nişan heç
            // oxunmur. Adı «token» qaydası ilə atılmasın deyə `props` təmizləməsindən sonra əlavə olunur (bax `track`);
            // göndərişə qədər razılıq geri alınsa klik ID-ləri kimi növbədən də silinir (bax `scrubQueue`, `withoutClickIds`).
            var system: [String: Any]?
            if adsConsent, config.auto("ads_token"), let raw = env.attributionToken() {
                let token = Util.text(raw, limit: Core.maxAdsTokenLength)
                if !token.isEmpty { system = [Core.adsTokenProp: token] }
            }
            track("AppInstall", props: nil, eventId: nil, origin: Core.originAuto, system: system)
        }
    }

    // MARK: - Açıq əməliyyatlar

    /// `at`: eventin vaxtı (Unix, ms). Verilməyibsə indiki vaxt götürülür; `SmartBee` onu çağırış anında
    /// qeyd edir ki, növbə yavaş göndərişlə məşğul olanda event gec vaxtla damğalanmasın.
    /// `system`: SDK-nın özünün əlavə etdiyi, `props` təmizləməsindən keçməyən sahələr (`ads_token`); istifadəçinin
    /// eyni adlı açarı əvəz olunur.
    func track(_ name: String?, props: [String: Any?]?, eventId: String?, origin: String = Core.originCode, at: Int64? = nil, system: [String: Any]? = nil) {
        guard started, analytics, !dormant() else { return }
        guard let name = name, Util.isValidName(name) else {
            log("invalid event name")
            return
        }
        // Parametrlər əvvəlcə 6.1 ilə təmizlənir (qadağan açarlar, həssas mətnlər, ünvan dəyərləri) və qaydalar yalnız təmiz
        // parametrləri görür: `move` gizli açarın dəyərini başqa ada daşıya, `when.prop` onu event adına sızdıra bilməz. Klik
        // ID-ləri yalnız toplu reklama yararlı olanda qalır (bax `adState`); vəziyyət bir dəfə oxunur və nəticənin bütün
        // eventlərinə tətbiq olunur.
        let adsOn = adState().eligible
        let cleaned = Util.cleanObject(props, log: log, extra: config.stripParams, ads: adsOn)
        // Event qaydaları (PROTOCOL.md 8.1): ad yoxlanandan və parametrlər təmizlənəndən sonra, `blocked_events` və seçmədən
        // əvvəl. Nəticə növbə sırası ilə: event özü (atılmayıbsa), sonra törəmə eventlər — hamısı eyni `ts` ilə. Qayda yoxdursa
        // event olduğu kimi keçir.
        let outcome = Rules.apply(config.rules, name: name, props: cleaned, origin: origin, anonId: anonId)
        let now = at ?? env.now()
        if let source = outcome.source {
            queueTracked(source, eventId: eventId, origin: origin, at: now, system: system, adsOn: adsOn)
        }
        for emitted in outcome.emitted {
            queueTracked(emitted, eventId: eventId, origin: Core.originRule, at: now, system: nil, adsOn: adsOn)
        }
    }

    /// Qaydalardan çıxmış bir eventi növbəyə qoyur (PROTOCOL.md 8.1): `blocked_events` son ada baxır, konversiya sxemi son
    /// eventi görür, sonra açar üzrə seçmə, qurulma və parametrlərin təkrar 6.1 təmizləməsi — qaydanın yazdığı və ya köçürdüyü
    /// dəyər tətbiqin yazdığı kimi süzülür (təmizləmə idempotentdir: artıq təmiz parametr dəyişmir). `system` (`ads_token`)
    /// yalnız mənbə eventə aiddir. Törəmə eventin `origin`-i `rule`, `rule_id`-si qaydanın ID-sidir, `seq`-i növbətidir; ID-si
    /// tətbiq yararlı `eventId` veribsə və `eventId:rule_id` 64 simvola sığırsa odur (toplu təkrar göndəriləndə server dublikatı
    /// tanısın), yoxsa yenidir.
    private func queueTracked(_ produced: Rules.Produced, eventId: String?, origin: String, at: Int64, system: [String: Any]?, adsOn: Bool) {
        let name = produced.name
        if config.blockedEvents.contains(name) { return }
        // Qəbul olunmuş event (ad yoxlaması, qaydalar, `blocked_events`, analitika razılığı): konversiya sxemi onu seçmədən
        // asılı olmayaraq görür — dəyər bu cihaz haqqındadır, seçmə haqqında yox (PROTOCOL.md 11.3).
        conversionEvent(name)
        if sampledOut() { return }
        var event = base(type: "track", origin: origin, at: at, ruleId: produced.ruleId)
        event["name"] = name
        if let eventId = eventId {
            if !Util.isValidId(eventId) {
                if produced.ruleId == nil { log("invalid eventId, a generated id is used instead") }
            } else if let ruleId = produced.ruleId {
                let derived = eventId + ":" + ruleId
                if Util.isValidId(derived) { event["id"] = derived }
            } else {
                event["id"] = eventId
            }
        }
        var cleaned = Util.cleanObject(Rules.cleanable(produced.props), log: log, extra: config.stripParams, ads: adsOn)
        if let system = system, !system.isEmpty {
            var merged = cleaned ?? [:]
            for (field, value) in system { merged[field] = value }
            cleaned = merged
            if system[Core.adsTokenProp] != nil { tokenRows = true }
        }
        if let cleaned = cleaned { event["props"] = cleaned }
        enqueue(event)
    }

    func identify(_ id: String?, traits: [String: Any?]?, at: Int64? = nil) {
        guard started, analytics, !dormant() else { return }
        // E-poçt ünvanına və ya telefon nömrəsinə oxşayan istifadəçi ID-si açıq göndərilmir və saxlanmır: yerinə
        // normallaşdırılmış dəyərin SHA-256-sı işlədilir (veb tracker və Android ilə eyni qayda, bax `Util.userId`).
        guard let user = Util.userId(id) else {
            log("invalid user id")
            return
        }
        if user != Util.text(id ?? "") { log("user id looks like an e-mail address or a phone number, its sha256 is sent instead") }
        userId = user
        store.put(Keys.user, user)
        if sampledOut() { return }
        var event = base(type: "identify", origin: Core.originCode, at: at)
        event["user_id"] = user
        // E-poçt və telefon cihazı yalnız hash şəklində tərk edir. Açar adı dəqiq `email` / `phone` olmaya bilər
        // (`Email`, `user_email`, `msisdn`): belə açarın açıq dəyəri onsuz da atılır, hash isə itməməlidir.
        // Ünvan dəyərlərindəki klik ID-ləri yalnız toplu reklama yararlı olanda qalır (bax `adState`).
        let adsOn = adState().eligible
        if let cleaned = Util.cleanTraits(traits, log: log, extra: config.stripParams, ads: adsOn) { event["traits"] = cleaned }
        enqueue(event)
    }

    func screen(_ name: String?, props: [String: Any?]?, origin: String = Core.originCode, at: Int64? = nil) {
        // Ekran adında e-poçta və telefon nömrəsinə bənzər hissələr gizlədilir (veb tracker-dəki səhifə başlığı kimi).
        // Ad ünvan şəklindədirsə ünvan kimi təmizlənir (konfiqin `strip_params` siyahısı və reklam uyğunluğu ilə).
        let given = Util.text(name ?? "", limit: Core.maxScreenInputLength)
        let cleaned = Util.text(Util.label(given, extra: config.stripParams, ads: adState().eligible), limit: Core.maxScreenNameLength)
        if cleaned.isEmpty { return }
        screenName = cleaned
        if origin == Core.originAuto, !autoEvents || !config.auto("screens") { return }
        track("ScreenView", props: props, eventId: nil, origin: origin, at: at)
    }

    /// İstifadəçinin seçimi əvvəlcə diskə yazılır, sonra yaddaşda qüvvəyə minir. Yazı alınmasa da seçim yaddaşda
    /// tətbiq olunur və yazı sonra təkrarlanır: disk xətası köhnə razılığı geri qaytara bilməz.
    func setConsent(analytics newAnalytics: Bool?, ads newAds: Bool?) {
        guard started else { return }
        let was = analytics
        let value = ((newAnalytics ?? analytics) ? "1" : "0") + ((newAds ?? ads) ? "1" : "0")
        disk.put(Keys.consent, value)
        if disk.unsaved { log("consent could not be saved, it stays in effect in memory and the write is retried") }
        userConsent = value
        consentLost = false
        // Yeni açıq seçim `initialize`-dəki dəyərdən və təkrar `initialize`-in məhdudiyyətlərindən sonra gəlib.
        initConsent = nil
        restrictAnalytics = false
        restrictAds = false
        resolve()
        applyConsent(was: was)
        // Analitika rədd ediləndə konfiq soruşulmurdu: razılıq veriləndə indi alınır.
        refreshConfig()
    }

    /// Təkrar `initialize` çağırışının seçimləri: yalnız sərtləşdirən hissəsi tətbiq olunur (`consent`-in `false` olan
    /// məqsədləri və `collectAdvertisingId = false`); heç nə yumşaldılmır.
    func restrict(consent: SmartBeeConsent?, collectAdvertisingId: Bool) {
        guard started else { return }
        let was = analytics
        if !collectAdvertisingId { collectAdId = false }
        if let consent = consent {
            if !consent.analytics { restrictAnalytics = true }
            if !consent.ads { restrictAds = true }
        }
        resolve()
        if !analytics, was {
            applyConsent(was: was)
        } else if !ads {
            scrubCampaign()
            scrubQueue(withdrawn: true)
        }
    }

    /// `newId`: yeni anonim ID (açıq çağırışda yaradılır ki, `SmartBee.anonymousId` dərhal onu qaytarsın).
    func reset(newId: String? = nil) {
        guard started else { return }
        flush(force: true)
        userId = nil
        screenName = nil
        lastLink = nil
        for name in [Keys.user, Keys.session, Keys.seq, Keys.campaign, Keys.campaignAt] { store.remove(name) }
        if let given = newId, Util.isValidId(given) {
            anonId = given
        } else {
            anonId = env.uuid()
        }
        if analytics { store.put(Keys.anon, anonId) }
    }

    /// Tətbiq ön plana keçdi. `tracked = false`: həyat dövrü izlənmir və arxa fon xəbəri gəlməyəcək,
    /// ona görə sessiya əvvəlki kimi son fəaliyyətdən keçən vaxtla bitir. `at`: keçidin anı.
    /// AppOpen konfiq sorğusundan əvvəl yazılır: yavaş şəbəkə onu gecikdirmir.
    func onForeground(tracked: Bool = true, at: Int64? = nil) {
        guard started else { return }
        if tracked, !foreground {
            // Sessiya tətbiq arxa fonda `session_timeout_s`-dən çox qaldıqda yenilənir (PROTOCOL.md 6).
            let saved = savedSession()
            if !saved.id.isEmpty {
                let away = env.now().subtractingReportingOverflow(saved.last)
                if away.overflow || away.partialValue > config.sessionTimeoutMs { store.remove(Keys.session) }
            }
            foreground = true
        }
        if autoEvents, config.auto("lifecycle") {
            track("AppOpen", props: nil, eventId: nil, origin: Core.originAuto, at: at)
        }
        refreshConfig()
        flush()
    }

    /// Tətbiq arxa fona keçdi: növbə dərhal göndərilir.
    func onBackground() {
        guard started else { return }
        foreground = false
        let saved = savedSession()
        if !saved.id.isEmpty { store.put(Keys.session, "\(saved.id)|\(env.now())") }
        flush(force: true)
    }

    func onDeepLink(_ url: String?, at: Int64? = nil) {
        guard started, let url = url, !url.isEmpty else { return }
        // Uzunluq hər hansı emaldan (təhlil, təmizləmə) əvvəl yoxlanır.
        if url.utf16.count > Util.maxUrlLength {
            log("deep link is longer than \(Util.maxUrlLength) characters, ignored")
            return
        }
        guard analytics, !dormant() else { return }
        guard Util.isLink(url) else {
            log("not a deep link, ignored")
            return
        }
        // Eyni keçid tətbiqə bir neçə sistem metodundan ötürülə bilər: qısa müddətdə təkrarı bir dəfə sayılır.
        let now = env.now()
        if let last = lastLink, last == url, now >= lastLinkAt, now - lastLinkAt < Core.linkRepeatMs { return }
        lastLink = url
        lastLinkAt = now
        // Reklama yararlı deyilsə (razılıq və ya izləmə icazəsi yoxdur) klik ID-ləri nə diskə yazılır, nə göndərilir.
        // Razılıq hələ məlum deyilsə `store` yaddaşdakı qatdır və event yaddaşda gözləyir: diskə nəyin düşəcəyini
        // `settle` həll edir.
        let adsOn = adState().eligible
        if let campaign = Util.campaignOf(url, withClickIds: adsOn, extraStrip: config.stripParams), let json = Util.jsonString(campaign) {
            store.put(Keys.campaign, json)
            store.put(Keys.campaignAt, String(now))
        }
        if autoEvents, config.auto("deeplinks") {
            // Reklama yararlı deyilsə klik ID-ləri ünvanda da qalmır (kontekstin `campaign` hissəsi ilə eyni qayda).
            let shown = Util.cleanUrl(url, extraStrip: config.stripParams, ads: adsOn)
            track("DeepLinkOpen", props: ["url": shown], eventId: nil, origin: Core.originAuto, at: at)
        }
    }

    // MARK: - Quraşdırma atribusiyası (PROTOCOL.md 10.5)

    /// Qəbul olunmuş toplunun cavabındakı `install` obyekti: `method` (yalnız `installMethods`) və `deep_link` bu
    /// quraşdırma üçün bir dəfə saxlanır (keçid ən çox `Util.maxUrlLength` simvol, ünvan qaydaları ilə təmizlənir),
    /// `campaign` saxlanmış (və köhnəlməmiş) kampaniya yoxdursa ilk toxunuş kimi yazılır (`sb_click` ilə; klik ID-ləri
    /// yalnız toplu reklama yararlı olanda). Dinləyici varsa keçid dərhal verilir. Sonrakı (təkrar göndərilmiş toplunun)
    /// cavabları nəzərə alınmır.
    private func handleInstall(_ body: String) {
        if store.get(Keys.installMethod) != nil || !body.contains("\"install\"") { return }
        guard let response = Util.parseObject(body), let install = response["install"] as? [String: Any] else { return }
        guard let method = install["method"] as? String, Core.installMethods.contains(method) else {
            log("install response with an unknown method, ignored")
            return
        }
        store.put(Keys.installMethod, method)
        let state = adState()
        // `auto.deferred_link` söndürülübsə keçid nə saxlanır, nə verilir (PROTOCOL.md 8.2); kampaniya yenə yazılır.
        if config.auto("deferred_link"), let raw = install["deep_link"] as? String, !raw.isEmpty {
            if raw.utf16.count > Util.maxUrlLength {
                log("deferred deep link is longer than \(Util.maxUrlLength) characters, ignored")
            } else {
                let link = Util.cleanUrl(raw, extraStrip: config.stripParams, ads: state.eligible)
                if !link.isEmpty { store.put(Keys.installLink, link) }
            }
        }
        // İlk toxunuş: `campaign(state)` köhnəlmiş və pozulmuş kampaniyanı yox sayır (və silir).
        if campaign(state) == nil,
           let first = Core.installCampaign(install, ads: state.eligible, strip: config.stripParams),
           let json = Util.jsonString(first) {
            store.put(Keys.campaign, json)
            store.put(Keys.campaignAt, String(env.now()))
        }
        log("install attributed to a tracking link (\(method))")
        deliverDeferredLink()
    }

    /// Cavabın `campaign` obyektindən saxlanılası kampaniya: əvvəl UTM adları və `sb_click` (kampaniyada yoxdursa
    /// `click_id`-dən), sonra (`ads` olduqda) klik ID-ləri sabit sırada, JSON ölçüsü `maxInstallCampaignBytes`-i keçənə
    /// qədər. Dəyərlər keçiddəki kampaniya kimi təmizlənir (bax `Util.campaignOf`; ən çox 512 simvol). Sətir olmayan, boş
    /// və `Util.maxUrlLength`-dən uzun dəyərlər və tanınmayan adlar (`utm_id` daxil) atılır.
    private static func installCampaign(_ install: [String: Any], ads: Bool, strip: Set<String>) -> [String: Any]? {
        let given = install["campaign"] as? [String: Any] ?? [:]
        // Sətir olmayan və həddən uzun dəyərlər təmizlənmədən əvvəl atılır: iş həcmi məhduddur.
        func value(_ name: String) -> String? {
            guard let text = given[name] as? String, !text.isEmpty, text.utf16.count <= Util.maxUrlLength else { return nil }
            return text
        }
        var out: [String: Any] = [:]
        for name in given.keys where Util.isUtmName(name) {
            guard let text = value(name) else { continue }
            let cleaned = Util.campaignValue(text, extraStrip: strip, ads: ads, utm: true)
            if !cleaned.isEmpty { out[name] = cleaned }
        }
        var click = value(Core.sbClick) ?? ""
        if !Util.isValidId(click) { click = install["click_id"] as? String ?? "" }
        if Util.isValidId(click) { out[Core.sbClick] = click }
        if ads {
            for name in Util.clickIds {
                guard let text = value(name) else { continue }
                let cleaned = Util.campaignValue(text, extraStrip: strip, ads: true, utm: false)
                if cleaned.isEmpty { continue }
                var next = out
                next[name] = cleaned
                guard let json = Util.jsonString(next), json.utf8.count <= Core.maxInstallCampaignBytes else { break }
                out = next
            }
        }
        return out.isEmpty ? nil : out
    }

    /// Təxirə salınmış dərin keçidin dinləyicisi (`SmartBee.onDeferredDeepLink`); `nil` dinləyicini götürür. Saxlanmış,
    /// hələ verilməmiş keçid varsa dərhal verilir.
    func onDeferredDeepLink(_ listener: ((String, String) -> Void)?) {
        linkListener = listener
        deliverDeferredLink()
    }

    /// Saxlanmış keçidi dinləyiciyə bir dəfə verir: dəyər çağırışdan əvvəl silinir, ona görə heç vaxt iki dəfə verilmir
    /// (`reset`, razılığın dəyişməsi və ya yeni proses onu geri qaytarmır). Toplu bu an reklama yararlı deyilsə (izləmə
    /// icazəsi saxlanandan sonra geri alınıb) klik ID-ləri verilməzdən əvvəl çıxır. SDK növbəsində çağırılır; əsas axına
    /// keçidi `SmartBee` edir. `auto.deferred_link` söndürülübsə dinləyici çağırılmır və saxlanmış keçid silinir (PROTOCOL.md 8.2).
    private func deliverDeferredLink() {
        guard started else { return }
        if dropDisabledDeferredLink() { return }
        guard let listener = linkListener, var link = store.get(Keys.installLink) else { return }
        let method = store.get(Keys.installMethod) ?? ""
        store.remove(Keys.installLink)
        if !adState().eligible { link = Util.stripClickIds(link, extraStrip: config.stripParams) }
        if link.isEmpty { return }
        listener(link, method)
    }

    /// Əsas axındakı çağırış köhnəlmiş dinləyiciyə düşübsə (`SmartBee` keçid silinəndən sonra, çağırışdan əvvəl dinləyicini
    /// dəyişib və ya götürüb) keçid geri qoyulur: yalnız quraşdırmanın cavabı emal olunubsa (`installMethod` var) və başqa
    /// keçid gözləmirsə. `method` müqayisə olunmur, verilişdə saxlanmış üsul işlədilir (Android ilə eyni qayda). Sonra
    /// indiki dinləyiciyə yenidən cəhd olunur.
    func restoreDeferredLink(_ link: String, method: String) {
        guard started, !link.isEmpty, store.get(Keys.installMethod) != nil, store.get(Keys.installLink) == nil else { return }
        store.put(Keys.installLink, link)
        deliverDeferredLink()
    }

    /// `auto.deferred_link` söndürülübsə (PROTOCOL.md 8.2) saxlanmış, hələ verilməmiş keçid silinir: açar sonra yenidən
    /// açılsa da verilmir. Başlanğıcda, hər yeni konfiqdə və verilişdən əvvəl çağırılır. Söndürülübsə true.
    private func dropDisabledDeferredLink() -> Bool {
        if config.auto("deferred_link") { return false }
        if store.get(Keys.installLink) != nil { store.remove(Keys.installLink) }
        return true
    }

    /// Reklam razılığı yoxdur: saxlanmış, hələ verilməmiş dərin keçid klik ID-lərsiz yenidən təmizlənir (qalanı dəyişmir,
    /// bax `Util.stripClickIds`); boş qalsa silinir. `scrubCampaign` ilə birlikdə işləyir.
    private func scrubDeferredLink() {
        guard let link = store.get(Keys.installLink) else { return }
        let cleaned = Util.stripClickIds(link, extraStrip: config.stripParams)
        if cleaned == link { return }
        if cleaned.isEmpty {
            store.remove(Keys.installLink)
        } else {
            store.put(Keys.installLink, cleaned)
        }
    }

    // MARK: - SKAdNetwork konversiya dəyəri (PROTOCOL.md 11.3)

    /// `SmartBee.updateConversionValue`: dəyərlər sistemə verildiyi kimi keçirilir (kəsilmir, qaldırılmır, aşağı incə dəyər
    /// rədd edilmir — tətbiq öz sxemini bilir). Analitika və reklam razılığından və ATT-dən asılı deyil: çağırış yalnız
    /// cihazdakı SKAdNetwork-ə çatır, serverə heç nə getmir, event yaranmır. Yararsız `fine` çağırışı ləğv edir, tanınmayan
    /// `coarse` yox sayılır; `lockWindow` yalnız kobud dəyərlə birlikdə keçirilir (çağıran iOS 16.1-dən aşağıda onu
    /// nəzərə almır). Keçirilən son incə dəyər və ən yüksək kobud pillə yadda saxlanır: sxem onlardan aşağı düşmür.
    func updateConversionValue(_ fine: Int, coarse: String?, lockWindow: Bool) {
        guard started else { return }
        guard fine >= 0, fine <= ConversionSchema.maxFine else {
            log("updateConversionValue: fine value \(fine) is outside 0–\(ConversionSchema.maxFine), ignored")
            return
        }
        var tier: String?
        if let given = coarse {
            if ConversionSchema.tiers.contains(given) {
                tier = given
            } else {
                log("updateConversionValue: unknown coarse value \"\(given)\", treated as absent")
            }
        }
        guard caller.available else {
            log("updateConversionValue: SKAdNetwork conversion values need iOS 14 or later, ignored")
            return
        }
        passConversion(fine: fine, coarse: tier, lock: lockWindow, source: "updateConversionValue")
    }

    /// Diskdəki vəziyyət; yararsız dəyər yox sayılır.
    private func loadConversion() -> ConversionState {
        var state = ConversionState()
        if let fine = disk.get(Keys.skanFine).flatMap({ Int($0) }), fine >= 0, fine <= ConversionSchema.maxFine { state.fine = fine }
        if let tier = disk.get(Keys.skanCoarse).flatMap({ Int($0) }), tier >= 0, tier < ConversionSchema.tiers.count { state.coarse = tier }
        if let saved = disk.get(Keys.skanCounters), let object = Util.parseObject(saved) {
            for (name, value) in object {
                guard Util.isValidName(name), let count = Util.int(value), count >= 0, count <= Int64(Int32.max) else { continue }
                state.counters[name] = Int(count)
            }
        }
        state.registered = disk.get(Keys.skanRegistered) != nil
        state.locked = disk.get(Keys.skanLocked) != nil
        return state
    }

    /// Vəziyyəti diskə yazır — yalnız analitika razılığı varsa (və məlumdursa); yoxdursa yaddaşda qalır və razılıq
    /// veriləndə yazılır (`applyConsent`). Birbaşa diskə gedir, gözləyən qata yox: dəyərlər heç kimi tanıtmır və
    /// quraşdırmaya aiddir.
    private func saveConversion() {
        guard analytics, !undecided else {
            conversionUnsaved = true
            return
        }
        conversionUnsaved = false
        writeConversion(Keys.skanFine, conversion.fine.map { String($0) })
        writeConversion(Keys.skanCoarse, conversion.coarse.map { String($0) })
        var counters: String?
        if !conversion.counters.isEmpty {
            var object: [String: Any] = [:]
            for (name, count) in conversion.counters { object[name] = count }
            counters = Util.jsonString(object)
        }
        writeConversion(Keys.skanCounters, counters)
        writeConversion(Keys.skanRegistered, conversion.registered ? "1" : nil)
        writeConversion(Keys.skanLocked, conversion.locked ? "1" : nil)
    }

    /// Dəyər dəyişibsə yazır (nil: silir); dəyişməyibsə diskə toxunmur.
    private func writeConversion(_ key: String, _ value: String?) {
        if disk.get(key) == value { return }
        if let value = value {
            disk.put(key, value)
        } else {
            disk.remove(key)
        }
    }

    /// İlk açılışın diskdəki nişanı (`persistFirstLaunch` yazır); yoxdursa və ya pozulubsa nil.
    private func conversionFirstLaunch() -> Int64? {
        guard let first = disk.get(Keys.skanFirstAt).flatMap({ Int64($0) }), first > 0 else { return nil }
        return first
    }

    /// İlk açılışın vaxtını diskə yazır — razılıq qərarı məlum olandan sonra, qərar nə olsa da: dəyər heç kimi tanıtmır,
    /// quraşdırmanındır və razılıq seçimindən başqa razılıqsız saxlanan tək dəyərdir (PROTOCOL.md 11.3). Qərar hələ
    /// yoxdursa və ya nişan artıq varsa heç nə etmir. Birbaşa diskə gedir, gözləyən qata yox. Nişan sonradan pozulubsa
    /// `start`-da oxunmuş (və ya bu prosesdə görülən ilk) an yenidən yazılır.
    private func persistFirstLaunch() {
        guard !undecided, firstSeenAt > 0, conversionFirstLaunch() == nil else { return }
        disk.put(Keys.skanFirstAt, String(firstSeenAt))
    }

    /// Sxem ilk açılışdan 35 gün sonraya qədər qiymətləndirilir (SKAdNetwork 4-ün son pəncərəsinin sonu; bax `start`).
    /// Saat geri çəkilibsə pəncərə vaxtından əvvəl bağlanmır.
    private func conversionWindowOpen() -> Bool {
        let now = env.now()
        if firstSeenAt <= 0 { firstSeenAt = now }
        persistFirstLaunch()
        let first = conversionFirstLaunch() ?? firstSeenAt
        let age = now.subtractingReportingOverflow(first)
        return !age.overflow && age.partialValue <= Core.conversionWindowMs
    }

    /// Sxem alındı (konfiq cavabı və ya başlanğıcda keş): sayğaclar sxemin `fine` adlarına uyğunlaşdırılır — yeni ad
    /// 0-dan başlayır (ondan əvvəl qəbul olunmuş eventlər sayılmır), sxemdən çıxan adın sayğacı silinir (qayıdanda yenə
    /// 0-dan). `skan` olmayan konfiq adsız sxemdir: bütün sayğaclar silinir. Qalan vəziyyətə (son dəyərlər, qeydiyyat,
    /// kilid) toxunulmur: onlar quraşdırmanındır, sxemin yox. 35 günlük pəncərə bağlanandan sonra sayğaclara heç
    /// toxunulmur (nə yaranır, nə silinir): sxem artıq qiymətləndirilmir. `auto.conversion` söndürülübsə sxem
    /// qiymətləndirilmir (PROTOCOL.md 8.2).
    private func conversionSchemaReceived() {
        guard config.auto("conversion"), caller.available, conversionWindowOpen() else { return }
        var counters: [String: Int] = [:]
        for name in config.skan?.countedNames ?? [] { counters[name] = conversion.counters[name] ?? 0 }
        if counters == conversion.counters { return }
        conversion.counters = counters
        saveConversion()
    }

    /// Sxemli konfiq məlumdur, amma hələ heç nə keçirilməyib (nə sxem, nə metod): tətbiq qeydiyyatdan keçsin, SKAdNetwork 3
    /// taymeri işə düşsün və ilk pəncərə işlənsin deyə kobud dəyərsiz incə `0` bir dəfə keçirilir. Sxemsiz konfiqdə SDK
    /// SKAdNetwork-ü yalnız metod çağırılanda çağırır. `auto.conversion` söndürülübsə SDK özü qeydiyyatdan keçmir
    /// (PROTOCOL.md 8.2).
    private func registerConversion() {
        guard config.auto("conversion"), config.skan != nil, !conversion.registered, caller.available, conversionWindowOpen() else { return }
        passConversion(fine: 0, coarse: nil, lock: false, source: "registration")
    }

    /// Qəbul olunmuş event sxemlə tutuşdurulur («Order of application»): adın sayğacı artır (ad sxemin `fine` yazısındadırsa),
    /// uyğun gələn bütün yazılar oxunur — sayğacı dəqiq `count`-a bərabər olan `fine` yazıları və adın kobud pilləsi — və
    /// ən yüksək incə dəyərlə ən yüksək kobud pillə qalib gəlir. Yalnız yadda saxlanandan yuxarı dəyər keçirilir; heç nəyi
    /// qaldırmayan uyğunluq heç nə keçirmir, ilk `lock_after` uyğunluğu isə indiki dəyərləri `lockWindow: true` ilə keçirir
    /// (quraşdırmada bir dəfə; sonrakı uyğunluqlar adidir). Kilid yalnız kobud dəyərlə keçirilə bilir (Apple-ın üç
    /// arqumentli çağırışı): hələ heç bir pillə yoxdursa uyğunluq kilidi işlətmir və heç nə keçirmir — kilid pillə
    /// yaranandan sonrakı ilk uyğunluğa qalır. Bir event üçün ən çox bir OS çağırışı. `auto.conversion` söndürülübsə heç
    /// nə etmir (PROTOCOL.md 8.2); açıq `updateConversionValue` çağırışı buradan keçmir və işləyir.
    private func conversionEvent(_ name: String) {
        guard config.auto("conversion"), let schema = config.skan, caller.available, conversionWindowOpen() else { return }
        var matched = false
        var fineValue: Int?
        var countersChanged = false
        if schema.countedNames.contains(name) {
            let count = (conversion.counters[name] ?? 0) + 1
            conversion.counters[name] = count
            countersChanged = true
            for entry in schema.fine where entry.event == name && entry.count == count {
                matched = true
                fineValue = max(fineValue ?? -1, entry.value)
            }
        }
        let tier = schema.coarse[name]
        if tier != nil { matched = true }
        var nextFine = conversion.fine
        var raises = false
        if let value = fineValue, value > (conversion.fine ?? -1) {
            nextFine = value
            raises = true
        }
        var nextCoarse = conversion.coarse
        if let tier = tier, tier > (conversion.coarse ?? -1) {
            nextCoarse = tier
            raises = true
        }
        let lock = nextCoarse != nil && matched && !conversion.locked && schema.lockAfter == name
        guard raises || lock else {
            if countersChanged { saveConversion() }
            return
        }
        if lock { conversion.locked = true }
        passConversion(fine: nextFine ?? 0, coarse: nextCoarse.map { ConversionSchema.tiers[$0] }, lock: lock, source: "schema")
    }

    /// Dəyəri sistemə ötürür və vəziyyəti yeniləyir: son incə dəyər, ən yüksək kobud pillə, qeydiyyat. Kilid yalnız kobud
    /// dəyərlə birlikdə ötürülür (Apple-ın üç arqumentli çağırışı); onsuz sistem onu onsuz da nəzərə almazdı.
    private func passConversion(fine: Int, coarse: String?, lock: Bool, source: String) {
        let locking = lock && coarse != nil
        caller.update(fine: fine, coarse: coarse, lockWindow: locking) { [weak self] message in self?.log(message) }
        conversion.fine = fine
        if let tier = coarse, let index = ConversionSchema.tiers.firstIndex(of: tier) {
            conversion.coarse = max(conversion.coarse ?? -1, index)
        }
        conversion.registered = true
        saveConversion()
        var text = "\(source): conversion value \(fine)"
        if let tier = coarse { text += " / \(tier)" }
        if locking { text += ", lock window" }
        log(text + " passed to SKAdNetwork")
    }

    // MARK: - Eventin qurulması

    private func sampledOut() -> Bool {
        return config.sample < 1.0 && Util.fraction(anonId) >= config.sample
    }

    /// Saxlanmış sessiya: ID və son fəaliyyət vaxtı. Yoxdursa və ya pozulubsa ID boşdur.
    private func savedSession() -> (id: String, last: Int64) {
        let raw = store.get(Keys.session) ?? ""
        guard let sep = raw.lastIndex(of: "|"), sep != raw.startIndex else { return (id: "", last: 0) }
        let id = String(raw[raw.startIndex..<sep])
        let last = Int64(String(raw[raw.index(after: sep)...])) ?? 0
        if Util.isValidId(id), last > 0 { return (id: id, last: last) }
        return (id: "", last: 0)
    }

    /// `now` eventin vaxtıdır, `clock` cihazın indiki vaxtı. Diskdən oxunan dəyər pozulmuş ola bilər,
    /// ona görə fərq daşmaya qarşı yoxlanılır.
    private func session(_ now: Int64, clock: Int64) -> String {
        let saved = savedSession()
        var id = saved.id
        let last = saved.last
        let diff = now.subtractingReportingOverflow(last)
        var elapsed = diff.partialValue
        var stamp = now
        // Çağırış anında qeyd olunmuş vaxt növbədə gözləyərkən sessiyanın son vaxtından geri qala bilər;
        // cihazın saatı geri çəkilməyibsə bu, yeni sessiya demək deyil.
        if !diff.overflow, elapsed < 0, last <= clock {
            elapsed = 0
            stamp = last
        }
        // Ön planda sessiya bitmir; ön plan vəziyyəti məlum deyilsə son fəaliyyətdən keçən vaxta baxılır.
        let expired = !foreground && elapsed > config.sessionTimeoutMs
        let fresh = id.isEmpty || diff.overflow || expired || elapsed < -60_000
        if fresh { id = env.uuid() }
        store.put(Keys.session, "\(id)|\(stamp)")
        if fresh, !inSessionStart, autoEvents {
            inSessionStart = true
            track("SessionStart", props: nil, eventId: nil, origin: Core.originAuto, at: now)
            inSessionStart = false
        }
        return id
    }

    private func nextSeq() -> Int64 {
        var next: Int64 = 0
        if let saved = store.get(Keys.seq).flatMap({ Int64($0) }), saved >= 0, saved < Core.maxSeq {
            next = saved + 1
        }
        store.put(Keys.seq, String(next))
        return next
    }

    /// `ruleId`: eventi törədən qaydanın ID-si (`origin: rule`, PROTOCOL.md 5.5); mənbə eventlər üçün nil.
    private func base(type: String, origin: String, at: Int64?, ruleId: String? = nil) -> [String: Any] {
        let clock = env.now()
        let now = at ?? clock
        let sessionId = session(now, clock: clock)
        var event: [String: Any] = [
            "id": env.uuid(),
            "type": type,
            "ts": Util.iso(now),
            "anon_id": anonId,
            "session_id": sessionId,
            "seq": nextSeq(),
        ]
        if let userId = userId { event["user_id"] = userId }
        if origin != Core.originCode { event["origin"] = origin }
        if let ruleId = ruleId { event["rule_id"] = ruleId }
        if let screenName = screenName { event["screen"] = ["name": screenName] }
        return event
    }

    /// Reklam məlumatının indiki vəziyyəti. Toplu reklama yalnız bunların hamısı ödənəndə yararlıdır:
    /// reklam razılığı var (və çağıran axında geri alınmayıb) və sistem izləməyə icazə verir. iOS / tvOS 14+-da bu,
    /// App Tracking Transparency vəziyyətinin `authorized` olması deməkdir; icazə verilməyibsə, soruşulmayıbsa və ya
    /// vəziyyət oxunmursa toplu yararsızdır. ATT olmayan sistemdə (iOS 13) razılıq kifayətdir.
    ///
    /// `collectAdvertisingId = false` (və ya konfiqin `auto.ads_id` açarı söndürülüb, bax `adIdAllowed`): nə IDFV, nə IDFA,
    /// nə də ATT vəziyyəti oxunur; icazə məlum olmadığından ATT tələb olunan sistemdə toplu reklama yararsız sayılır.
    /// Vəziyyət hər çağırışda sistemdən yenidən oxunur, ona görə köhnə icazə ilə alınmış dəyər saxlanmır.
    private func adState() -> AdState {
        guard ads, !gate.adsDenied else { return AdState(eligible: false, status: nil, idfa: nil) }
        guard adIdAllowed else { return AdState(eligible: !env.attRequired(), status: nil, idfa: nil) }
        let info = env.advertising(includeId: true)
        var status: String?
        var authorized = !env.attRequired()
        if let value = info.status {
            authorized = value == Core.attAuthorized
            if Core.attStatuses.contains(value) { status = value }
        }
        return AdState(eligible: authorized, status: status, idfa: authorized ? Util.advertisingId(info.idfa) : nil)
    }

    /// Kontekstin `ids` hissəsi. Cihaz identifikatorları (IDFV, IDFA) yalnız toplu reklama yararlı olanda və
    /// `collectAdvertisingId` açıq olanda göndərilir. `att` (ATT vəziyyəti) reklam razılığı olanda və oxunanda əlavə
    /// olunur: icazə yoxdursa `ids` yalnız ondan ibarətdir.
    private func identifiers(_ base: Any?, _ state: AdState) -> [String: Any]? {
        var ids: [String: Any] = [:]
        if state.eligible, adIdAllowed {
            ids = base as? [String: Any] ?? [:]
            // Bu iki sahə yalnız aşağıdakı qayda ilə yazılır, cihaz kontekstindən gələn dəyər nəzərə alınmır.
            ids["idfa"] = nil
            ids["att"] = nil
            if let idfa = state.idfa { ids["idfa"] = idfa }
        }
        if let status = state.status { ids["att"] = status }
        return ids.isEmpty ? nil : ids
    }

    private func dropCampaign() {
        store.remove(Keys.campaign)
        store.remove(Keys.campaignAt)
    }

    /// Saxlanmış kampaniya; `campaignTtlMs`-dən köhnədirsə və ya pozulubsa silinir.
    private func campaign(_ state: AdState) -> [String: Any]? {
        guard let saved = store.get(Keys.campaign) else { return nil }
        let storedAt = store.get(Keys.campaignAt).flatMap { Int64($0) } ?? 0
        let age = env.now().subtractingReportingOverflow(storedAt)
        if storedAt <= 0 || age.overflow || age.partialValue > Core.campaignTtlMs {
            dropCampaign()
            return nil
        }
        guard let parsed = Util.parseObject(saved) else {
            dropCampaign()
            return nil
        }
        var out: [String: Any] = [:]
        for (name, value) in parsed {
            guard let string = value as? String else { continue }
            // Saxlanmış dəyər göndərilməzdən əvvəl yenə təmizlənir (veb tracker-in `pickCampaign` funksiyası kimi).
            let cleaned = Util.campaignValue(string, extraStrip: config.stripParams, ads: state.eligible, utm: Util.isUtmName(name))
            if !cleaned.isEmpty { out[name] = cleaned }
        }
        // Reklama yararlı deyilsə klik ID-ləri göndərilmir.
        if !state.eligible { for id in Util.clickIds { out[id] = nil } }
        return out.isEmpty ? nil : out
    }

    /// Reklam razılığı yoxdur: saxlanmış kampaniyadan (və təxirə salınmış dərin keçiddən) klik ID-ləri diskdən də silinir.
    private func scrubCampaign() {
        scrubDeferredLink()
        guard let saved = store.get(Keys.campaign) else { return }
        guard var parsed = Util.parseObject(saved) else {
            dropCampaign()
            return
        }
        var changed = false
        for id in Util.clickIds where parsed[id] != nil {
            parsed[id] = nil
            changed = true
        }
        if !changed { return }
        if parsed.isEmpty {
            dropCampaign()
        } else if let json = Util.jsonString(parsed) {
            store.put(Keys.campaign, json)
        } else {
            dropCampaign()
        }
    }

    private func context() -> String {
        var ctx = Util.clampContext(env.deviceContext())
        // `auto.network` söndürülübsə şəbəkə məlumatı (`ctx.network`) göndərilmir (PROTOCOL.md 8.2).
        if !config.auto("network") { ctx["network"] = nil }
        let state = adState()
        if state.eligible { adRows = true }
        ctx["platform"] = "ios"
        // `consent.ads` serverə toplunun reklam platformalarına ötürülə biləcəyini deyir: razılıq olsa belə
        // izləmə icazəsi (ATT) yoxdursa false göndərilir.
        ctx["consent"] = ["analytics": analytics, "ads": state.eligible]
        if let ids = identifiers(ctx["ids"], state) {
            ctx["ids"] = ids
        } else {
            ctx["ids"] = nil
        }
        if let stored = campaign(state) { ctx["campaign"] = stored }
        var json = Util.jsonString(ctx)
        // Kampaniya xarici keçiddən gəlir: konteksti həddən böyük edirsə atılır, yoxsa sonrakı bütün toplular rədd olunardı.
        if let text = json, text.utf8.count > Core.maxCtxBytes, ctx["campaign"] != nil {
            ctx["campaign"] = nil
            dropCampaign()
            json = Util.jsonString(ctx)
        }
        return json ?? "{\"platform\":\"ios\"}"
    }

    private func enqueue(_ event: [String: Any]) {
        guard let payload = Util.jsonString(event) else {
            log("event is not serializable, dropped")
            return
        }
        if payload.utf8.count > Core.maxEventBytes {
            log("event too large, dropped")
            return
        }
        if undecided {
            held.append(payload)
            if held.count > Core.maxHeld {
                held.removeFirst()
                log("more than \(Core.maxHeld) events are waiting for the consent decision, dropped the oldest")
            }
            return
        }
        bind()
        queue.add(ctx: context(), payload: payload)
        trimQueue()
        if queue.count >= config.maxBatch { flush() }
    }

    // MARK: - Göndərmə

    /// `until` hələ gəlməyibsə true. Saat geri çəkilibsə (hədd ağlasığmaz uzaqdadırsa) köhnə hədd sonsuz gözlətmir.
    private func waiting(_ until: Int64, _ now: Int64) -> Bool {
        return now < until && until &- now <= Core.maxWaitMs
    }

    private func backoff(_ count: Int) -> Int64 {
        let shift = Int64(min(max(count - 1, 0), 20))
        let base = min(Core.backoffBaseMs << shift, Core.backoffMaxMs)
        return Int64(Double(base) * (0.8 + env.random() * 0.4))
    }

    /// Növbəni toplu-toplu göndərir. Uğursuzluqdan sonra artan fasilə gözlənilir;
    /// `force` bu fasiləni nəzərə almır (arxa fona keçid, əl ilə flush), serverin `Retry-After` tələbini isə almır.
    func flush(force: Bool = false) {
        guard started else { return }
        send(force: force)
        // Qəbul cavabının `rev`-i tutulan konfiqdən yenidirsə konfiq göndərişdən dərhal sonra, `ttl_s`-ə baxmadan yenilənir
        // (PROTOCOL.md 8.3; ən çox dəqiqədə bir, bax `noteRevision`). Uğursuz konfiq sorğusunun fasiləsi saxlanır.
        if revRefresh {
            revRefresh = false
            refreshConfig(ignoreTtl: true)
        }
    }

    /// Qəbul cavabındakı `rev` (PROTOCOL.md 5.6, 8.3): tutulan konfiqin versiyasından böyükdürsə göndəriş bitəndə konfiq
    /// yenilənir (`flush`). Dəqiqədə ən çox bir dəfə: server köhnə konfiqi verməyə davam etsə də dövr yaranmır.
    private func noteRevision(_ body: String) {
        guard haveConfig, body.contains("\"rev\""), let response = Util.parseObject(body),
              let rev = Util.int(response["rev"]), rev > config.rev else { return }
        let now = env.now()
        if lastRevRefreshAt != 0 {
            let since = now.subtractingReportingOverflow(lastRevRefreshAt)
            if !since.overflow, since.partialValue >= 0, since.partialValue < Core.revRefreshMs { return }
        }
        lastRevRefreshAt = now
        revRefresh = true
    }

    /// `flush`-un göndəriş dövrü (bax orada).
    private func send(force: Bool) {
        if disk.unsaved { disk.retrySave() }
        let now = env.now()
        if undecided || keyOff {
            // Razılıq məlum deyil və ya açar söndürülüb: əvvəlcə konfiq alınmalıdır (öz fasilələri ilə).
            refreshConfig()
            if undecided || keyOff { return }
        }
        if !analytics || !config.enabled {
            clearQueue()
            return
        }
        if gate.analyticsDenied { return }
        if waiting(holdUntil, now) { return }
        if !force, waiting(nextAttemptAt, now) { return }
        var limit = config.maxBatch
        var rounds = 0
        var stuck = Stuck.parse(disk.get(Keys.stuck))
        while rounds < Core.maxBatchesPerFlush {
            rounds += 1
            // Razılıq bu arada (başqa axında) geri alına bilər: hər sorğudan əvvəl yoxlanır.
            if gate.analyticsDenied { return }
            // Reklam vəziyyəti (razılıq və izləmə icazəsi) hər toplu üçün yenidən oxunur: reklam razılığı göndəriş
            // ortasında geri alınıbsa qalan toplular reklam məlumatsız gedir.
            let state = adState()
            var rewritten: [String: String] = [:]
            // Reklama yararlı deyilsə reklam məlumatı növbədəki sətirlərdən də (diskdən) silinir.
            if !state.eligible { scrubQueue(withdrawn: !adsConsent) }
            // Təcrid rejimi (bax `Stuck`): sətirlər bir-bir göndərilir.
            var take = limit
            if let known = stuck, known.solo > 0 { take = 1 }
            let rows = queue.peek(take)
            guard let first = rows.first else {
                if stuck != nil { disk.remove(Keys.stuck) }
                return
            }
            // Eyni kontekstli ardıcıl eventlər bir topluya düşür (PROTOCOL.md 5.3).
            // Müqayisə göndərilən kontekstlə aparılır: reklam razılığı geri alınıbsa yalnız reklam sahələri ilə
            // fərqlənən sətirlər eyni topluya düşür.
            let ctx = outgoing(first.ctx, cache: &rewritten, state: state)
            var batch: [QueuedEvent] = []
            var bytes = ctx.utf8.count + 256
            for row in rows {
                if outgoing(row.ctx, cache: &rewritten, state: state) != ctx { break }
                if !batch.isEmpty, bytes + row.payload.utf8.count > Core.maxBodyBytes { break }
                batch.append(row)
                bytes += row.payload.utf8.count + 1
            }
            let built = body(ctx: ctx, batch: batch)
            if !built.bad.isEmpty {
                // Pozulmuş sətirlər: təkrar cəhdin mənası yoxdur. Yalnız onlar silinir, toplunun qalanı göndərilir.
                log("dropped \(built.bad.count) corrupt queue rows")
                queue.remove(built.bad)
            }
            guard let json = built.json else { continue }
            // Toplu qurularkən razılıq geri alına bilər: sorğudan dərhal əvvəl yenidən yoxlanır.
            if gate.analyticsDenied { return }
            // Reklam razılığı toplu qurulandan sonra geri alınıbsa bu gövdə göndərilmir, yenisi qurulur.
            if state.eligible, gate.adsDenied { continue }
            let result = transport.post(url: endpoint + "/v1/e", json: json)
            switch result.verdict(events: built.sent.count) {
            case .retry:
                failures += 1
                let wait: Int64
                if let retryAfter = result.retryAfterSec {
                    // Serverin tələbi 0–20% müsbət kənarlaşma ilə: bütün cihazlar eyni saniyədə qayıtmasın.
                    wait = Int64(Double(min(max(retryAfter, 1), 3600) * 1000) * (1.0 + env.random() * 0.2))
                    holdUntil = now &+ wait
                } else {
                    wait = backoff(failures)
                }
                nextAttemptAt = now &+ wait
                log("send failed (\(result.status)), retry in \(wait)ms")
                if !Stuck.counts(result.status) {
                    // 5xx / şəbəkə xətası / 408 / 429: toplunun özü ilə bağlı deyil, ardıcıl 4xx sayğacı sıfırlanır.
                    if let known = stuck, known.solo == 0 { disk.remove(Keys.stuck) }
                    return
                }
                // Tanınan kodu olmayan 4xx (WAF, proksi): eyni toplu ardıcıl rədd olunursa növbə əbədi bağlanmamalıdır.
                guard let head = batch.first else { return }
                let headKey = String(Util.sha256(head.payload).prefix(16))
                var solo = 0
                if let saved = stuck { solo = saved.solo }
                var known = Stuck(key: headKey, fails: 0, since: now, solo: solo)
                if let saved = stuck, saved.key == headKey, now >= saved.since { known = saved }
                let fails = known.fails + 1
                if solo == 0, fails >= Core.stuckBatchTries {
                    // Toplu təcrid olunur: onun sətirləri bir-bir göndərilir (413-dəki bölmə yolu kimi).
                    let isolated = Stuck(key: headKey, fails: 0, since: known.since, solo: built.sent.count)
                    stuck = isolated
                    disk.put(Keys.stuck, isolated.text)
                    log("the same batch was rejected \(fails) times with \(result.status) and no known error code: its \(built.sent.count) events are now sent one by one")
                    if built.sent.count > 1 { continue }
                    return
                }
                let age = now.subtractingReportingOverflow(known.since)
                let expired = age.overflow || age.partialValue >= Core.stuckRowMs
                if solo > 0, fails >= Core.stuckRowTries || expired {
                    // Tək event də rədd olunur: atılır, qalan sətirlər davam edir.
                    log("event rejected \(fails) times with \(result.status) and no known error code, dropped: " + Core.eventLabel(head.payload))
                    queue.remove(built.sent)
                    if solo > 1 {
                        let next = Stuck(key: "", fails: 0, since: now, solo: solo - 1)
                        stuck = next
                        disk.put(Keys.stuck, next.text)
                    } else {
                        stuck = nil
                        disk.remove(Keys.stuck)
                    }
                    failures = 0
                    nextAttemptAt = 0
                    continue
                }
                let updated = Stuck(key: headKey, fails: fails, since: known.since, solo: solo)
                stuck = updated
                disk.put(Keys.stuck, updated.text)
                return
            case .split:
                // Toplu server üçün böyükdür: hamısını atmaq əvəzinə yarısı ilə yenidən cəhd olunur.
                limit = max(1, built.sent.count / 2)
                log("batch too large (413), retrying with \(limit) events")
                continue
            case .keyOff:
                log("batch rejected (\(result.status) unknown_key), dropped \(built.sent.count) events")
                queue.remove(built.sent)
                keyDisabled(now)
                return
            case .drop:
                let code = result.error ?? ""
                log("batch rejected (\(result.status) \(code)), dropped \(built.sent.count) events")
            case .accepted:
                // Server toplunun `AppInstall`-ını klikə bağlayıbsa cavab `install` obyekti daşıyır (PROTOCOL.md 5.6, 10.5);
                // `rev` konfiqin indiki versiyasıdır (8.3).
                if let body = result.body {
                    handleInstall(body)
                    noteRevision(body)
                }
            }
            // Qəbul olundu və ya qəti rədd edildi: təkrar göndərilmir.
            failures = 0
            nextAttemptAt = 0
            holdUntil = 0
            queue.remove(built.sent)
            if let known = stuck {
                // Təcrid olunmuş toplunun növbəti sətri; hamısı bitibsə adi göndərişə qayıdılır.
                if known.solo > 1 {
                    let next = Stuck(key: "", fails: 0, since: now, solo: known.solo - 1)
                    stuck = next
                    disk.put(Keys.stuck, next.text)
                } else {
                    stuck = nil
                    disk.remove(Keys.stuck)
                }
            }
        }
    }

    /// Sazlama loqu üçün eventin qısa təsviri (ad və ya tip, ID).
    private static func eventLabel(_ payload: String) -> String {
        guard let event = Util.parseObject(payload) else { return "unreadable event" }
        var label = event["type"] as? String ?? ""
        if let name = event["name"] as? String { label = name }
        let id = event["id"] as? String ?? ""
        return label + " " + id
    }

    /// Növbədəki sətirin göndərilən konteksti. Kontekst event növbəyə düşəndə qurulur; toplu indi reklama yararlı
    /// deyilsə (reklam razılığı və ya izləmə icazəsi sonradan geri alınıb) sətir cihaz identifikatorlarsız (IDFA, IDFV),
    /// klik ID-lərsiz (UTM qalır) və `consent.ads = false` ilə gedir: server eventi reklam platformalarına yalnız
    /// `consent.ads` true olanda ötürür. Əks istiqamət yoxdur: yararsız yaranmış sətir sonradan da `ads: false` ilə
    /// gedir. Reklam məlumatı növbədəki sətirdən də silinir (bax `scrubQueue`); buradakı təmizləmə ikinci müdafiə
    /// xəttidir. `cache` bir toplu daxilində eyni konteksti təkrar çevirməmək üçündür.
    private func outgoing(_ ctx: String, cache: inout [String: String], state: AdState) -> String {
        if let known = cache[ctx] { return known }
        var out = ctx
        if state.eligible {
            out = withoutStaleIds(ctx, state)
        } else if let object = Util.parseObject(ctx) {
            // Pozulmuş sətir olduğu kimi qalır: `body` də onu oxuya bilməyəcək və sətir növbədən silinəcək.
            out = Util.jsonString(withoutAds(object, status: state.status)) ?? "{\"platform\":\"ios\"}"
        }
        cache[ctx] = out
        return out
    }

    /// Kontekstdən reklam məlumatını çıxarır: cihaz identifikatorları (IDFA, IDFV) və klik ID-ləri silinir (UTM qalır),
    /// `consent.ads` false olur. `status` verilibsə `ids` yalnız ATT vəziyyətindən ibarət qalır.
    private func withoutAds(_ context: [String: Any], status: String?) -> [String: Any] {
        var object = context
        if let status = status {
            object["ids"] = ["att": status]
        } else {
            object["ids"] = nil
        }
        var consent: [String: Any] = object["consent"] as? [String: Any] ?? ["analytics": analytics]
        consent["ads"] = false
        object["consent"] = consent
        if var campaign = object["campaign"] as? [String: Any] {
            for id in Util.clickIds { campaign[id] = nil }
            if campaign.isEmpty {
                object["campaign"] = nil
            } else {
                object["campaign"] = campaign
            }
        }
        return object
    }

    /// Kontekst reklam məlumatı daşıyır: `ids`, `consent.ads = true` və ya kampaniyada klik ID-si.
    private static func carriesAds(_ context: [String: Any]) -> Bool {
        if context["ids"] != nil { return true }
        let consent = context["consent"] as? [String: Any]
        if (consent?["ads"] as? Bool) != false { return true }
        if let campaign = context["campaign"] as? [String: Any] {
            for id in Util.clickIds where campaign[id] != nil { return true }
        }
        return false
    }

    /// Reklam razılığı və ya izləmə icazəsi yoxdur: reklam məlumatı növbədəki sətirlərdən (diskdən) silinir, göndəriş
    /// anını gözləmir. Kontekstdən cihaz identifikatorları və klik ID-ləri çıxarılır, `consent.ads` false olur;
    /// hər eventin `props` və `traits` hissəsi və ekran adı (`screen.name`) reklam razılığı olmadan yenidən təmizlənir
    /// (ünvan dəyərlərindən klik ID-ləri silinir; veb tracker-in `scrubEvents` funksiyası kimi). Əks istiqamət yoxdur:
    /// razılıq sonra yenidən verilsə də bu sətirlər `ads: false` ilə gedir. Növbəyə reklama yararlı sətir düşməyibsə
    /// növbəyə toxunulmur. Cari ekran adı da (sonrakı eventlərə yazılır) klik ID-siz qalır.
    /// `withdrawn`: reklam razılığı geri alınıb (yalnız izləmə icazəsi itməyib) — onda `AppInstall`-ın `ads_token`-i də
    /// silinir; icazə itəndə nişan qalır, klik ID-ləri və identifikatorlar yenə çıxır (PROTOCOL.md 10.3).
    private func scrubQueue(withdrawn: Bool) {
        if let name = screenName {
            let cleaned = Core.withoutClickIds(name: name, strip: config.stripParams)
            screenName = cleaned.isEmpty ? nil : cleaned
        }
        // İcazə itəndə təmizlənmiş sətirlərdə nişan qala bilər: sonrakı razılıq rəddi onları yenidən keçir.
        let tokens = withdrawn && tokenRows
        if !adRows && !tokens { return }
        adRows = false
        if tokens { tokenRows = false }
        if queue.count == 0 { return }
        let strip = config.stripParams
        let keepToken = !withdrawn
        var cache: [String: String] = [:]
        queue.update { row in
            var ctx = row.ctx
            if let known = cache[row.ctx] {
                ctx = known
            } else {
                if let object = Util.parseObject(row.ctx), Core.carriesAds(object),
                   let cleaned = Util.jsonString(self.withoutAds(object, status: nil)) {
                    ctx = cleaned
                }
                cache[row.ctx] = ctx
            }
            let payload = Core.cleanedPayload(row.payload, strip: strip, keepToken: keepToken)
            if ctx == row.ctx, payload == row.payload { return nil }
            return (ctx: ctx, payload: payload)
        }
    }

    /// Toplu reklama yararlıdır, amma sətirin daşıdığı identifikatorlar artıq göndərilə bilməz: `collectAdvertisingId`
    /// söndürülübsə `ids` bütöv çıxarılır; sistem IDFA-nı artıq vermirsə `ids.idfa` çıxarılır və `ids.att` indiki
    /// vəziyyəti göstərir. `ids`-siz kontekst olduğu kimi qaytarılır. Əks istiqamət yoxdur (sətirə identifikator
    /// sonradan əlavə olunmur).
    private func withoutStaleIds(_ ctx: String, _ state: AdState) -> String {
        guard ctx.contains("\"ids\""), var object = Util.parseObject(ctx), var ids = object["ids"] as? [String: Any] else {
            return ctx
        }
        if !adIdAllowed {
            object["ids"] = nil
            return Util.jsonString(object) ?? "{\"platform\":\"ios\"}"
        }
        if ids["idfa"] == nil || state.idfa != nil { return ctx }
        ids["idfa"] = nil
        ids["att"] = nil
        if let status = state.status { ids["att"] = status }
        if ids.isEmpty {
            object["ids"] = nil
        } else {
            object["ids"] = ids
        }
        return Util.jsonString(object) ?? "{\"platform\":\"ios\"}"
    }

    /// Eventin `props` və `traits` hissəsini və ekran adını (`screen.name`) reklam razılığı olmadan yenidən təmizləyir (veb
    /// tracker-in `scrubEvents` funksiyası kimi; vebdə ekran adının qarşılığı səhifə başlığıdır): ünvan dəyərlərindən
    /// (`DeepLinkOpen`-in `url`-i, tətbiqin öz verdiyi `link`, `landing`, ünvan şəklində ekran adı …) klik ID-ləri silinir,
    /// UTM və başqa parametrlər qalır. Artıq təmizlənmiş dəyər dəyişmir.
    /// `keepToken`: reklam razılığı hələ var (toplu yalnız izləmə icazəsinə görə yararsızdır) — `AppInstall`-ın `ads_token`-i
    /// qalır; razılıq geri alınıbsa (`false`) o da klik ID-ləri kimi silinir (PROTOCOL.md 10.3).
    private static func withoutClickIds(_ event: [String: Any], strip: Set<String>, keepToken: Bool) -> [String: Any] {
        var out = event
        for field in Core.adFields {
            guard let value = event[field] as? [String: Any] else { continue }
            let input: [String: Any?] = value
            var cleaned = Util.cleanObject(input, extra: strip, ads: false)
            // Nişanın adı «token» qaydasına düşür, ona görə razılıq varsa təmizləmədən sonra geri qoyulur. İstifadəçinin
            // eyni adlı açarı növbəyə heç düşmür (`track` onu təmizləmədə atır): sahə yalnız SDK-nın özündən gələ bilər.
            if keepToken, field == "props", let token = value[Core.adsTokenProp] as? String {
                var kept = cleaned ?? [:]
                kept[Core.adsTokenProp] = token
                cleaned = kept
            }
            if let cleaned = cleaned {
                out[field] = cleaned
            } else {
                out[field] = nil
            }
        }
        if var screen = event["screen"] as? [String: Any], let name = screen["name"] as? String {
            let cleaned = Core.withoutClickIds(name: name, strip: strip)
            if cleaned != name {
                if cleaned.isEmpty {
                    out["screen"] = nil
                } else {
                    screen["name"] = cleaned
                    out["screen"] = screen
                }
            }
        }
        return out
    }

    /// Ekran adı reklam razılığı olmadan yenidən təmizlənir (bax `Util.label`); nəticə boş ola bilər.
    private static func withoutClickIds(name: String, strip: Set<String>) -> String {
        return Util.text(Util.label(name, extra: strip, ads: false), limit: Core.maxScreenNameLength)
    }

    /// Saxlanan (və ya saxlanacaq) eventin mətni üçün eyni təmizləmə. Dəyişiklik yoxdursa (və ya mətn oxunmursa) mətn
    /// olduğu kimi qayıdır.
    private static func cleanedPayload(_ payload: String, strip: Set<String>, keepToken: Bool) -> String {
        guard payload.contains("\"props\"") || payload.contains("\"traits\"") || payload.contains("\"screen\""),
              let event = Util.parseObject(payload) else { return payload }
        let cleaned = Core.withoutClickIds(event, strip: strip, keepToken: keepToken)
        // `jsonString` açarları sıralayır: eyni məzmun eyni mətni verir.
        guard let before = Util.jsonString(event), let after = Util.jsonString(cleaned) else { return payload }
        return before == after ? payload : after
    }

    /// Qurulmuş toplu: `json` nil-dirsə göndəriləsi sətir yoxdur. `bad` pozulmuş sətirlər, `sent` topluya düşənlərdir.
    private struct Built {
        var json: String?
        var bad: [Int64]
        var sent: [Int64]
    }

    /// `ctx` artıq `outgoing`-dən keçmiş kontekstdir. Kontekstdə reklam razılığı yoxdursa (razılıqsız yaranmış və ya
    /// razılığı sonradan geri alınmış sətirlər) eventlərin `props` / `traits` ünvanları da klik ID-lərsiz gedir.
    /// Oxunmayan sətir ayrıca qeyd olunur: bir pozulmuş sətir bütün toplunu itirmir.
    private func body(ctx: String, batch: [QueuedEvent]) -> Built {
        guard let ctxObject = Util.parseObject(ctx) else {
            return Built(json: nil, bad: batch.map { $0.id }, sent: [])
        }
        let consent = ctxObject["consent"] as? [String: Any]
        let adsOn = (consent?["ads"] as? Bool) == true
        var events: [[String: Any]] = []
        var bad: [Int64] = []
        var sent: [Int64] = []
        for row in batch {
            guard let event = Util.parseObject(row.payload) else {
                bad.append(row.id)
                continue
            }
            events.append(adsOn ? event : Core.withoutClickIds(event, strip: config.stripParams, keepToken: adsConsent))
            sent.append(row.id)
        }
        if sent.isEmpty { return Built(json: nil, bad: bad, sent: sent) }
        var sdk: [String: Any] = ["name": "ios", "version": pixelSdkVersion]
        // Yararsız örtük adı sxemi pozardı: göndərilmir.
        if let wrapper = Util.wrapperName(options.wrapper) {
            sdk["wrapper"] = wrapper
            if let wrapperVersion = Util.wrapperVersion(options.wrapperVersion) { sdk["wrapper_version"] = wrapperVersion }
        }
        let json = Util.jsonString([
            "v": 1,
            "key": key,
            "sent_at": Util.iso(env.now()),
            "sdk": sdk,
            "ctx": ctxObject,
            "events": events,
        ])
        guard let text = json else {
            // Toplu JSON-a çevrilmir: sətirlər pozulmuş sayılır.
            return Built(json: nil, bad: bad + sent, sent: [])
        }
        return Built(json: text, bad: bad, sent: sent)
    }

    // MARK: - Konfiq

    /// Server açarı tanımır (`unknown_key`): SDK dayanır, növbə və keşlənmiş konfiq qalır, sonra yenidən yoxlanır.
    private func keyDisabled(_ now: Int64) {
        keyOff = true
        keyOffAt = now
        held.removeAll()
        bind()
        disk.put(Keys.keyOffAt, String(now))
        log("the key is unknown or disabled (unknown_key): nothing is sent, the queue is kept, next check in \(Core.keyOffTtlMs / 60_000) min")
    }

    /// Konfiq köhnəlibsə serverdən yeniləyir. `force`: nə `ttl_s`-ə, nə uğursuz sorğunun fasiləsinə baxılır. `ignoreTtl`:
    /// yalnız `ttl_s`-ə baxılmır, fasilə (`configRetryAt`) saxlanır — toplu cavabının `rev`-i ilə tətiklənən yeniləmə
    /// (PROTOCOL.md 8.3): konfiq ünvanı işləmirsə hər cihazdan hər dəqiqə yeni sorğu gəlmir.
    func refreshConfig(force: Bool = false, ignoreTtl: Bool = false) {
        guard started else { return }
        // Analitika açıq şəkildə rədd edilibsə şəbəkəyə çıxılmır (IP və açar serverə getmir).
        if gate.analyticsDenied || deniedByHost() { return }
        let now = env.now()
        if !force {
            if waiting(configRetryAt, now) { return }
            if keyOff {
                let off = now.subtractingReportingOverflow(keyOffAt)
                if !off.overflow, off.partialValue >= 0, off.partialValue < Core.keyOffTtlMs { return }
            } else if !ignoreTtl {
                let fetchedAt = disk.get(Keys.configAt).flatMap { Int64($0) } ?? 0
                let age = now.subtractingReportingOverflow(fetchedAt)
                if haveConfig, fetchedAt != 0, !age.overflow, age.partialValue >= 0, age.partialValue < config.ttlMs { return }
            }
        }
        // Sorğu SDK-nın platformasını və versiyasını daşıyır (PROTOCOL.md 8.3); server bu gün onları nəzərə almır.
        let url = endpoint + "/v1/" + key + "/config?sdk=ios&v=" + pixelSdkVersion
        let result = transport.get(url: url, etag: haveConfig ? disk.get(Keys.configEtag) : nil)
        if result.status == 200, let body = result.body, let parsed = RemoteConfig.parse(body) {
            config = parsed
            bind()
            disk.put(Keys.config, body)
            if let etag = result.etag { disk.put(Keys.configEtag, etag) } else { disk.remove(Keys.configEtag) }
            disk.put(Keys.configAt, String(now))
            haveConfig = true
            _ = dropDisabledDeferredLink()
            // Yeni sxem alındı: sayğaclar dərhal uyğunlaşdırılır (bundan sonra qəbul olunan eventlər sayılır).
            conversionSchemaReceived()
        } else if result.status == 304, haveConfig {
            disk.put(Keys.configAt, String(now))
        } else if result.status == 404, result.error == HttpResult.errorUnknownKey {
            // Yalnız serverin öz açıq cavabı açarı söndürür; başqa hər 404 / 4xx / 5xx müvəqqətidir (PROTOCOL.md 5.6).
            configFailures = 0
            configRetryAt = 0
            keyDisabled(now)
            return
        } else {
            // Cavab alınmadı: keşlənmiş konfiq qüvvədə qalır, növbəti cəhd artan fasilə ilə.
            configFailures += 1
            configRetryAt = now &+ backoff(configFailures)
            return
        }
        configFailures = 0
        configRetryAt = 0
        if keyOff {
            keyOff = false
            keyOffAt = 0
            disk.remove(Keys.keyOffAt)
        }
        noticeUpdate()
        // Yeni konfiqin `consent_default` dəyəri: tətbiq razılıq verməyibsə və istifadəçi seçim etməyibsə
        // dərhal qüvvəyə minir (Android ilə eyni qayda). Açıq bildirilmiş razılığa konfiq toxunmur.
        let was = analytics
        resolve()
        applyConsent(was: was)
        if !config.enabled { clearQueue() }
        // Sxemli konfiq məlumdur: hələ heç nə keçirilməyibsə tətbiq SKAdNetwork üçün qeydiyyatdan keçir (razılıqdan asılı
        // deyil; AppInstall yuxarıda nə isə keçiribsə artıq lazım deyil).
        registerConversion()
    }
}
