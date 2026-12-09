import XCTest
@testable import SmartBeePixel

/// Spec 5.4 (SDK 1.1+): şəbəkə, paylama kanalı, brend, emulyator; clamp yeni sahələri saxlayır və kəsir.
final class ContextFieldsTests: XCTestCase {
    func testBaseContextCarriesDistributionBrandAndEmulatorFlag() {
        let ctx = AppleEnv.captureBase()
        let app = ctx["app"] as? [String: Any]
        XCTAssertEqual(app?["debuggable"] as? Bool, AppleEnv.isDebugBuild)
        XCTAssertTrue(["appstore", "testflight", "debug", "simulator", "unknown"].contains(app?["distribution"] as? String ?? ""))
        let device = ctx["device"] as? [String: Any]
        XCTAssertEqual(device?["brand"] as? String, "Apple")
        XCTAssertEqual(device?["emulator"] as? Bool, AppleEnv.isSimulator)
    }

    func testNetworkContextIsWellFormed() {
        let env = AppleEnv(snapshot: AppleEnv.captureBase())
        // Monitor ilk yolu asinxron verir: dərhal oxunanda «unknown» da ola bilər.
        let ctx = env.deviceContext()
        let network = ctx["network"] as? [String: Any]
        XCTAssertNotNil(network)
        XCTAssertTrue(["wifi", "cellular", "ethernet", "other", "none", "unknown"].contains(network?["type"] as? String ?? ""))
        if let metered = network?["metered"] { XCTAssertNotNil(metered as? Bool) }
    }

    func testClampKeepsAndTrimsNewFields() {
        var ctx = AppleEnv.captureBase()
        ctx["network"] = ["type": String(repeating: "x", count: 40), "carrier": String(repeating: "c", count: 100), "metered": true, "sim_country": "az"]
        var app = ctx["app"] as? [String: Any] ?? [:]
        app["installer"] = String(repeating: "i", count: 300)
        ctx["app"] = app
        let clamped = Util.clampContext(ctx)
        let network = clamped["network"] as? [String: Any]
        XCTAssertEqual((network?["type"] as? String)?.count, 16)
        XCTAssertEqual((network?["carrier"] as? String)?.count, 64)
        XCTAssertEqual(network?["metered"] as? Bool, true)
        XCTAssertEqual(network?["sim_country"] as? String, "az")
        XCTAssertEqual(((clamped["app"] as? [String: Any])?["installer"] as? String)?.count, 255)
        XCTAssertEqual((clamped["device"] as? [String: Any])?["brand"] as? String, "Apple")
    }
}
