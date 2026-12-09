// A minimal stand-in for React Native's iOS module. It exists only to type-check the bridge file in CI:
// the Swift syntax and the calls into the native SDK are checked without building a full React Native app.
// It does not guarantee compatibility with the real React module.

import Foundation

public typealias RCTPromiseResolveBlock = (Any?) -> Void
public typealias RCTPromiseRejectBlock = (String?, String?, Error?) -> Void

/// The base class of a module that sends events to JavaScript; the bridge overrides the members below.
/// In the real module the class is Objective-C and `requiresMainQueueSetup` comes from the `RCTBridgeModule` protocol.
open class RCTEventEmitter: NSObject {
    public override init() {
        super.init()
    }

    open class func requiresMainQueueSetup() -> Bool {
        return false
    }

    open func supportedEvents() -> [String]! {
        return nil
    }

    open func startObserving() {}

    open func stopObserving() {}

    public func sendEvent(withName name: String!, body: Any!) {}
}
