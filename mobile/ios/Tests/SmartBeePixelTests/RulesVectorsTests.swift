import Foundation
import XCTest
@testable import SmartBeePixel

/// Event qaydalarının ortaq vektorları (spec/vectors/rules.json; mənbə semantika spec/rules.mjs, PROTOCOL.md 8.1). Android
/// eyni faylı işlədir: hər SDK eyni qaydalardan eyni eventləri çıxarmalıdır. Uyğun gəlməyən hər vektor adı, gözlənilən və
/// alınan dəyəri ilə birlikdə xəta mətnində sadalanır. Faylın susmaya görə dəyərləri: sdk 1.2.0, platform ios,
/// anon_id "anon", event.origin code. Fayl `SanitizeVectors.cases` ilə repo-dan oxunur.
final class RulesVectorsTests: XCTestCase {
    /// Nəticə eventləri vektorun `expected` yazılışında: `props` yoxdursa yazılmır, `origin` yalnız `code`-dan fərqlidirsə,
    /// `rule_id` yalnız törəmə eventdə.
    private func normalised(_ outcome: Rules.Outcome, origin: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        if let source = outcome.source {
            var event: [String: Any] = ["name": source.name]
            if let props = source.props { event["props"] = props }
            if origin != "code" { event["origin"] = origin }
            out.append(event)
        }
        for emitted in outcome.emitted {
            var event: [String: Any] = ["name": emitted.name, "origin": "rule"]
            if let props = emitted.props { event["props"] = props }
            if let ruleId = emitted.ruleId { event["rule_id"] = ruleId }
            out.append(event)
        }
        return out
    }

    func testRulesProduceExactlyTheSharedVectors() {
        let cases = SanitizeVectors.cases("rules.json")
        XCTAssertGreaterThanOrEqual(cases.count, 25, "rules.json: at least 25 cases expected at \(SanitizeVectors.directory.path)")
        var failed: [String] = []
        for item in cases {
            let sdk = item["sdk"] as? String ?? "1.2.0"
            let platform = item["platform"] as? String ?? "ios"
            let anonId = item["anon_id"] as? String ?? "anon"
            let event = item["event"] as? [String: Any] ?? [:]
            let name = event["name"] as? String ?? ""
            let props = event["props"] as? [String: Any]
            let origin = event["origin"] as? String ?? "code"
            let rules = Rules.parse(item["rules"], sdkVersion: sdk)
            let outcome = Rules.apply(rules, name: name, props: props, origin: origin, anonId: anonId, platform: platform)
            if let difference = SanitizeVectors.difference(item, normalised(outcome, origin: origin)) { failed.append(difference) }
        }
        XCTAssertTrue(
            failed.isEmpty,
            "rules.json: \(failed.count) of \(cases.count) vectors differ from spec/rules.mjs:\n" + failed.joined(separator: "\n")
        )
    }

    /// Qaydalar SDK 1.2.0 kimi oxunur.
    private func parsed(_ rules: [[String: Any]]) -> [Rule] {
        return Rules.parse(rules, sdkVersion: "1.2.0")
    }

    /// Mühərrikin vektorlarda olmayan kənar halları (Android ilə eyni olmalıdır).
    func testEngineEdgeCases() {
        // Tam ədəd ID onluq mətnlə oxunur; kəsr, boolean və null ID qaydanı ötürür.
        XCTAssertEqual(parsed([["id": 7, "type": "drop"]]).map { $0.id }, ["7"])
        XCTAssertEqual(parsed([["id": 7.5, "type": "drop"]]).count, 0)
        XCTAssertEqual(parsed([["id": true, "type": "drop"]]).count, 0)
        XCTAssertEqual(parsed([["id": NSNull(), "type": "drop"]]).count, 0)
        // `when: null` obyekt deyil: ötürülür; `when` yoxdur: hər eventə uyğun.
        XCTAssertEqual(parsed([["id": "a", "type": "drop", "when": NSNull()]]).count, 0)
        XCTAssertEqual(parsed([["id": "a", "type": "drop"]]).count, 1)
        // Siyahı olmayan `rules` boş siyahıdır; 200-dən çox qaydanın artığı atılır.
        XCTAssertEqual(Rules.parse("x", sdkVersion: "1.2.0").count, 0)
        XCTAssertEqual(Rules.parse(nil, sdkVersion: "1.2.0").count, 0)
        var many: [[String: Any]] = []
        for index in 0..<205 { many.append(["id": "r\(index)", "type": "drop"]) }
        XCTAssertEqual(parsed(many).count, 200)
        // 4 KB-dan böyük qayda ötürülür.
        let big: [String: Any] = ["id": "big", "type": "set", "props": ["s": String(repeating: "x", count: 200)], "note": String(repeating: "y", count: 4000)]
        XCTAssertEqual(parsed([big]).count, 0)

        // `null` parametr olmayan sayılır: `exists: false` ödənir, `keep` onu əvəz edir, `move` onu daşımır, `eq` ödənmir.
        let rules = parsed([
            ["id": "e", "type": "set", "when": ["prop": ["a": ["exists": false]]], "props": ["missing": true]],
            ["id": "k", "type": "set", "keep": true, "props": ["a": 1]],
            ["id": "m", "type": "move", "from": "b", "to": "c"],
            ["id": "q", "type": "set", "when": ["prop": ["b": ["eq": 0]]], "props": ["wrong": true]],
        ])
        XCTAssertEqual(rules.count, 4)
        let outcome = Rules.apply(rules, name: "Lead", props: ["a": NSNull(), "b": NSNull()], origin: "code", anonId: "anon")
        let props = outcome.source?.props ?? [:]
        XCTAssertEqual(props["missing"] as? Bool, true)
        XCTAssertEqual(props["a"] as? Int, 1)
        XCTAssertTrue(props["b"] is NSNull)
        XCTAssertNil(props["c"])
        XCTAssertNil(props["wrong"])
        XCTAssertEqual(outcome.emitted.count, 0)

        // Boolean ədəd deyil: `eq: 1` `true`-ya, `eq: true` `1`-ə uyğun gəlmir; `gt` boolean-ı müqayisə etmir.
        let typed = parsed([
            ["id": "n", "type": "set", "when": ["prop": ["flag": ["eq": 1]]], "props": ["num": true]],
            ["id": "b", "type": "set", "when": ["prop": ["one": ["eq": true]]], "props": ["bool": true]],
            ["id": "g", "type": "set", "when": ["prop": ["flag": ["gt": 0]]], "props": ["gt": true]],
            ["id": "ok", "type": "set", "when": ["prop": ["flag": ["eq": true], "one": ["eq": 1.0]]], "props": ["exact": true]],
        ])
        let typedProps = Rules.apply(typed, name: "Lead", props: ["flag": true, "one": 1], origin: "code", anonId: "anon").source?.props ?? [:]
        XCTAssertNil(typedProps["num"])
        XCTAssertNil(typedProps["bool"])
        XCTAssertNil(typedProps["gt"])
        XCTAssertEqual(typedProps["exact"] as? Bool, true)
    }
}
