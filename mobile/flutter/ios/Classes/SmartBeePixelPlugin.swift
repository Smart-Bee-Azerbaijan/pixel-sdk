import Flutter
import Foundation

/// Forwards Dart calls to the native SDK. It holds no logic of its own.
public class SmartBeePixelPlugin: NSObject, FlutterPlugin {
    /// The `debug` option of the last `start` call. Method calls arrive on the main thread.
    private var debug = false

    /// The Dart-side method that receives the deferred deep link as `{deepLink, method}` (see lib/smartbee_pixel.dart).
    private static let deferredDeepLinkMethod = "onDeferredDeepLink"

    // The deferred deep link (spec/PROTOCOL.md 10.5), process-wide: the native SDK hands it out once, so the plugin keeps
    // it until Dart can take it. Dart announces itself with `getPendingDeferredDeepLink`; from then on a link is
    // forwarded as a method call, and waits again when Dart does not answer `true` (after a hot restart, say).
    private static let linkLock = NSLock()
    private static var linkWatched = false
    private static var pendingLink: (deepLink: String, method: String)?
    private static var dartListening = false
    /// The channel of the engine registered last; the forwarded call goes there.
    private static var linkChannel: FlutterMethodChannel?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "az.smartbee/pixel", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(SmartBeePixelPlugin(), channel: channel)
        // The deferred deep link is taken from the native SDK as soon as the plugin exists and kept until Dart takes it
        // (see "getPendingDeferredDeepLink" below).
        watchDeferredDeepLink(channel)
    }

    /// Remembers the channel and registers with the SDK once per process.
    private static func watchDeferredDeepLink(_ channel: FlutterMethodChannel) {
        linkLock.lock()
        linkChannel = channel
        dartListening = false
        let register = !linkWatched
        linkWatched = true
        linkLock.unlock()
        // Before SmartBee.initialize the registration waits in the SDK; the SDK calls back at most once per install, on the main thread.
        if register {
            SmartBee.onDeferredDeepLink { deepLink, method in
                SmartBeePixelPlugin.deliverDeferredDeepLink(deepLink, method: method)
            }
        }
    }

    /// Forwards the link to Dart once Dart has asked for a pending one; otherwise, and when Dart does not answer `true`,
    /// the link waits for the next `getPendingDeferredDeepLink`. Runs on the main thread (platform channels need it).
    private static func deliverDeferredDeepLink(_ deepLink: String, method: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { SmartBeePixelPlugin.deliverDeferredDeepLink(deepLink, method: method) }
            return
        }
        linkLock.lock()
        let channel = dartListening ? linkChannel : nil
        if channel == nil { pendingLink = (deepLink, method) }
        linkLock.unlock()
        guard let target = channel else { return }
        target.invokeMethod(SmartBeePixelPlugin.deferredDeepLinkMethod, arguments: ["deepLink": deepLink, "method": method]) { reply in
            if (reply as? Bool) == true { return }
            SmartBeePixelPlugin.linkLock.lock()
            SmartBeePixelPlugin.pendingLink = (deepLink, method)
            SmartBeePixelPlugin.dartListening = false
            SmartBeePixelPlugin.linkLock.unlock()
        }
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

    /// A Dart `bool` only: a number (`1`) also arrives as an `NSNumber` and `as? Bool` would accept it.
    private static func strictBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// The integer value of a Dart number, or -1 (an invalid conversion value) when it is a boolean or not a whole number.
    private static func wholeNumber(_ number: NSNumber) -> Int {
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return -1 }
        let value = number.doubleValue
        guard value.isFinite, value == value.rounded(), abs(value) <= 1_000_000 else { return -1 }
        return Int(value)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        // Answers `true` when the native SDK was asked to start, `false` when the call could not be made.
        case "start":
            if let key = args["key"] as? String {
                var options = SmartBeeOptions()
                // Consent fails closed: a purpose that is missing or not a boolean (the number 1 included) is treated
                // as denied, and so is a `consent` value that is present but is not a map. Only an absent or null
                // `consent` means "not stated".
                if let raw = args["consent"], !(raw is NSNull) {
                    if let consent = raw as? [String: Any] {
                        let analytics = SmartBeePixelPlugin.strictBool(consent["analytics"]) ?? false
                        let ads = SmartBeePixelPlugin.strictBool(consent["ads"]) ?? false
                        options.consent = SmartBeeConsent(analytics: analytics, ads: ads)
                    } else {
                        options.consent = SmartBeeConsent(analytics: false, ads: false)
                    }
                }
                if let debug = args["debug"] as? Bool { options.debug = debug }
                if let autoEvents = args["autoEvents"] as? Bool { options.autoEvents = autoEvents }
                if let endpoint = args["endpoint"] as? String, !endpoint.isEmpty { options.endpoint = endpoint }
                if let collect = args["collectAdvertisingId"] as? Bool { options.collectAdvertisingId = collect }
                options.wrapper = "flutter"
                options.wrapperVersion = args["wrapperVersion"] as? String
                debug = options.debug
                SmartBee.initialize(key: key, options: options)
                result(true)
            } else {
                result(false)
            }
        case "track":
            if let name = args["name"] as? String {
                SmartBee.track(name, props: args["props"] as? [String: Any], eventId: args["eventId"] as? String)
            }
            result(nil)
        case "identify":
            if let userId = args["userId"] as? String {
                SmartBee.identify(userId, traits: args["traits"] as? [String: Any])
            }
            result(nil)
        case "screen":
            if let name = args["name"] as? String {
                SmartBee.screen(name, props: args["props"] as? [String: Any])
            }
            result(nil)
        // Consent fails closed here too: a missing purpose is treated as denied.
        case "setConsent":
            let analytics = SmartBeePixelPlugin.strictBool(args["analytics"]) ?? false
            let ads = SmartBeePixelPlugin.strictBool(args["ads"]) ?? false
            SmartBee.setConsent(SmartBeeConsent(analytics: analytics, ads: ads))
            result(nil)
        case "reset":
            SmartBee.reset()
            result(nil)
        case "flush":
            SmartBee.flush()
            result(nil)
        case "handleDeepLink":
            if let text = args["url"] as? String, !text.isEmpty {
                if let url = SmartBeePixelPlugin.parseLink(text) {
                    SmartBee.handleDeepLink(url)
                } else if debug {
                    NSLog("[SmartBee] Flutter plugin: the deep link is not a valid URL, ignored")
                }
            }
            result(nil)
        // The SKAdNetwork conversion value (spec 11.3): forwarded to the native SDK as it is; a `fine` that is not a
        // whole number becomes an out-of-range one, so the SDK's own rule (0–63, otherwise nothing) decides.
        case "updateConversionValue":
            let fine = (args["fine"] as? NSNumber).map(SmartBeePixelPlugin.wholeNumber) ?? -1
            SmartBee.updateConversionValue(fine, coarse: args["coarse"] as? String, lockWindow: SmartBeePixelPlugin.strictBool(args["lockWindow"]) ?? false)
            result(nil)
        case "getAnonymousId":
            result(SmartBee.anonymousId)
        // The deferred deep link that arrived while Dart was not listening (before the first `onDeferredDeepLink` call,
        // or before a hot restart): `{deepLink, method}`, answered once, else nil. From this call on a new link is
        // forwarded to Dart as a method call (see `deliverDeferredDeepLink`).
        case "getPendingDeferredDeepLink":
            SmartBeePixelPlugin.linkLock.lock()
            SmartBeePixelPlugin.dartListening = true
            let link = SmartBeePixelPlugin.pendingLink
            SmartBeePixelPlugin.pendingLink = nil
            SmartBeePixelPlugin.linkLock.unlock()
            if let link = link {
                result(["deepLink": link.deepLink, "method": link.method])
            } else {
                result(nil)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}
