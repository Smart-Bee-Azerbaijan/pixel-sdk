import Foundation
import React

/// Forwards JavaScript calls to the native SDK. It holds no logic of its own. An `RCTEventEmitter`, so that the deferred
/// deep link of an install can be sent to JavaScript as an event.
@objc(SmartBeePixel)
final class SmartBeePixelBridge: RCTEventEmitter {
    /// The event that carries the deferred deep link to JavaScript as `{ deepLink, method }` (the same name in src/api.js).
    static let deferredDeepLinkEvent = "SmartBeeDeferredDeepLink"

    // Process-wide on purpose: a JavaScript reload creates a new bridge instance, but must not report the launch link again.
    private static let stateLock = NSLock()
    private static var debugEnabled = false
    private static var lastInitialLink: String?

    // The deferred deep link (spec/PROTOCOL.md 10.5), process-wide: the native SDK hands it out once, so the bridge keeps
    // it until JavaScript can take it. The event needs a subscribed JavaScript listener (`listening`, per instance);
    // otherwise (also after a JavaScript reload) the link waits for getPendingDeferredDeepLink.
    private static var linkWatched = false
    private static var pendingLink: (deepLink: String, method: String)?
    /// The newest bridge instance (a JavaScript reload creates a new one).
    private static weak var current: SmartBeePixelBridge?
    /// JavaScript has subscribed to the event on this instance (`startObserving` / `stopObserving`); read under `stateLock`.
    private var listening = false

    override init() {
        super.init()
        SmartBeePixelBridge.watchDeferredDeepLink(self)
    }

    @objc override static func requiresMainQueueSetup() -> Bool {
        return false
    }

    override func supportedEvents() -> [String]! {
        return [SmartBeePixelBridge.deferredDeepLinkEvent]
    }

    /// `RCTEventEmitter` calls these when the first JavaScript listener subscribes and when the last one leaves.
    override func startObserving() {
        SmartBeePixelBridge.stateLock.lock()
        listening = true
        SmartBeePixelBridge.stateLock.unlock()
    }

    override func stopObserving() {
        SmartBeePixelBridge.stateLock.lock()
        listening = false
        SmartBeePixelBridge.stateLock.unlock()
    }

    private static func isDebug() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return debugEnabled
    }

    /// `URL(string:)` rejects text with spaces or non-ASCII characters; such a link is percent-encoded and tried again.
    private static func parseLink(_ text: String) -> URL? {
        if let url = URL(string: text) { return url }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "#%")
        if let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed), let url = URL(string: encoded) {
            return url
        }
        return nil
    }

    /// A JavaScript boolean only: a number (`1`) also arrives as an `NSNumber` and `as? Bool` would accept it.
    private static func strictBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// The integer value of a JavaScript number, or -1 (an invalid conversion value) when it is a boolean or not a whole number.
    private static func wholeNumber(_ number: NSNumber) -> Int {
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return -1 }
        let value = number.doubleValue
        guard value.isFinite, value == value.rounded(), abs(value) <= 1_000_000 else { return -1 }
        return Int(value)
    }

    private static func forward(_ text: String) {
        if text.isEmpty { return }
        if let url = parseLink(text) {
            SmartBee.handleDeepLink(url)
        } else if isDebug() {
            NSLog("[SmartBee] React Native bridge: the deep link is not a valid URL, ignored")
        }
    }

    /// Remembers the newest bridge instance and registers with the SDK once per process.
    private static func watchDeferredDeepLink(_ bridge: SmartBeePixelBridge) {
        stateLock.lock()
        current = bridge
        let register = !linkWatched
        linkWatched = true
        stateLock.unlock()
        // Before SmartBee.initialize the registration waits in the SDK; the SDK calls back at most once per install, on the main thread.
        if register {
            SmartBee.onDeferredDeepLink { deepLink, method in
                SmartBeePixelBridge.deliverDeferredDeepLink(deepLink, method: method)
            }
        }
    }

    /// Sends the event when JavaScript is subscribed; otherwise the link waits for `getPendingDeferredDeepLink`.
    private static func deliverDeferredDeepLink(_ deepLink: String, method: String) {
        stateLock.lock()
        let target: SmartBeePixelBridge? = current?.listening == true ? current : nil
        if target == nil { pendingLink = (deepLink, method) }
        stateLock.unlock()
        target?.sendEvent(withName: SmartBeePixelBridge.deferredDeepLinkEvent, body: ["deepLink": deepLink, "method": method])
    }

    @objc(start:options:)
    func start(_ key: String, options: NSDictionary?) {
        var config = SmartBeeOptions()
        // Consent fails closed: a purpose that is missing or not a boolean (the number 1 included) is treated as
        // denied, and so is a `consent` value that is present but is not an object. Only an absent or null `consent`
        // means "not stated".
        if let raw = options?["consent"], !(raw is NSNull) {
            if let consent = raw as? [String: Any] {
                let analytics = SmartBeePixelBridge.strictBool(consent["analytics"]) ?? false
                let ads = SmartBeePixelBridge.strictBool(consent["ads"]) ?? false
                config.consent = SmartBeeConsent(analytics: analytics, ads: ads)
            } else {
                config.consent = SmartBeeConsent(analytics: false, ads: false)
            }
        }
        if let debug = options?["debug"] as? Bool { config.debug = debug }
        if let autoEvents = options?["autoEvents"] as? Bool { config.autoEvents = autoEvents }
        if let endpoint = options?["endpoint"] as? String, !endpoint.isEmpty { config.endpoint = endpoint }
        if let collect = options?["collectAdvertisingId"] as? Bool { config.collectAdvertisingId = collect }
        config.wrapper = "react-native"
        config.wrapperVersion = options?["wrapperVersion"] as? String
        SmartBeePixelBridge.stateLock.lock()
        SmartBeePixelBridge.debugEnabled = config.debug
        SmartBeePixelBridge.stateLock.unlock()
        SmartBee.initialize(key: key, options: config)
    }

    @objc(track:props:eventId:)
    func track(_ name: String, props: NSDictionary?, eventId: String?) {
        SmartBee.track(name, props: props as? [String: Any], eventId: eventId)
    }

    @objc(identify:traits:)
    func identify(_ userId: String, traits: NSDictionary?) {
        SmartBee.identify(userId, traits: traits as? [String: Any])
    }

    @objc(screen:props:)
    func screen(_ name: String, props: NSDictionary?) {
        SmartBee.screen(name, props: props as? [String: Any])
    }

    @objc(setConsent:ads:)
    func setConsent(_ analytics: Bool, ads: Bool) {
        SmartBee.setConsent(SmartBeeConsent(analytics: analytics, ads: ads))
    }

    @objc func reset() {
        SmartBee.reset()
    }

    @objc func flush() {
        SmartBee.flush()
    }

    /// A link delivered to the running app (the `url` event of Linking) or reported by the app itself.
    @objc(handleDeepLink:)
    func handleDeepLink(_ url: String) {
        SmartBeePixelBridge.forward(url)
    }

    /// The launch link (`Linking.getInitialURL()`). JavaScript asks for it again after every reload and the answer
    /// stays the same for as long as the process lives: the same launch link is reported once per process.
    @objc(handleInitialLink:)
    func handleInitialLink(_ url: String) {
        SmartBeePixelBridge.stateLock.lock()
        let repeated = SmartBeePixelBridge.lastInitialLink == url
        if !repeated { SmartBeePixelBridge.lastInitialLink = url }
        SmartBeePixelBridge.stateLock.unlock()
        if !repeated { SmartBeePixelBridge.forward(url) }
    }

    /// The SKAdNetwork conversion value (spec 11.3): forwarded to the native SDK as it is. JavaScript sends `fine` as a
    /// number; a value that is not a whole number becomes an out-of-range one, so the SDK's own rule (0–63, otherwise
    /// nothing) decides.
    @objc(updateConversionValue:coarse:lockWindow:)
    func updateConversionValue(_ fine: NSNumber, coarse: String?, lockWindow: Bool) {
        SmartBee.updateConversionValue(SmartBeePixelBridge.wholeNumber(fine), coarse: coarse, lockWindow: lockWindow)
    }

    @objc(getAnonymousId:rejecter:)
    func getAnonymousId(_ resolve: RCTPromiseResolveBlock, rejecter reject: RCTPromiseRejectBlock) {
        resolve(SmartBee.anonymousId)
    }

    /// The deferred deep link that the native SDK delivered while no JavaScript listener was subscribed (before the
    /// first `onDeferredDeepLink` call, or before a JavaScript reload): `{ deepLink, method }`, answered once, else null.
    /// JavaScript subscribes first and asks right after, on the same module queue, so nothing falls between the two.
    @objc(getPendingDeferredDeepLink:rejecter:)
    func getPendingDeferredDeepLink(_ resolve: RCTPromiseResolveBlock, rejecter reject: RCTPromiseRejectBlock) {
        SmartBeePixelBridge.stateLock.lock()
        let link = SmartBeePixelBridge.pendingLink
        SmartBeePixelBridge.pendingLink = nil
        SmartBeePixelBridge.stateLock.unlock()
        if let link = link {
            resolve(["deepLink": link.deepLink, "method": link.method])
        } else {
            resolve(nil)
        }
    }
}
