import Foundation
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ScreenEquivalenceTests: XCTestCase {
    private let source = """
    import ui
    import aiAccess

    state submitted = false

    Screen {
        Text(l10n("test.title")).id("caption").color(.accent)
        Button { Text("First") }.onTap {
            if !submitted { submitted = true; aiAccess.open("first", "one") }
        }.id("first")
        Button { Text("Second") }.onTap {
            if !submitted { submitted = true; aiAccess.open("second", "two") }
        }.id("second")
        if submitted { Image("completed").id("completed") }
    }
    """

    private func render(_ source: String, example: ScreenExample = ScreenExample(name: "default"), theme: LoomTheme = .light) throws -> [String: Any] {
        try ScreenSnapshot(source: source).render(example, theme: theme,
            environment: DefaultEnvironment(strings: ["test.title": "Localized title"]), size: CGSize(width: 320, height: 480))
    }

    private func child(_ id: String, in node: [String: Any]) -> [String: Any]? {
        if node["id"] as? String == id { return node }
        for item in node["children"] as? [[String: Any]] ?? [] {
            if let found = child(id, in: item) { return found }
        }
        return nil
    }

    func testEachTapStartsFreshAndRecordsTypedArgumentsAndItsChangedTree() throws {
        let snapshot = try render(source)
        let interactions = try XCTUnwrap(snapshot["interactions"] as? [String: [String: Any]])
        XCTAssertEqual(Set(interactions.keys), ["tap first", "tap second"])
        for (id, value) in [("first", "one"), ("second", "two")] {
            let tap = try XCTUnwrap(interactions["tap " + id])
            let calls = try XCTUnwrap(tap["calls"] as? [[String: Any]])
            XCTAssertEqual(calls.compactMap { $0["name"] as? String }, ["aiAccess.open"])
            XCTAssertEqual(calls[0]["args"] as? [String], [id, value])
            let after = try XCTUnwrap(tap["tree"] as? [String: Any])
            XCTAssertEqual(child("completed", in: after)?["image"] as? String, "completed")
        }
        let tree = try XCTUnwrap(snapshot["tree"] as? [String: Any])
        XCTAssertNil(child("completed", in: tree))
        let caption = try XCTUnwrap(child("caption", in: tree))
        XCTAssertEqual(caption["text"] as? String, "Localized title")
        XCTAssertGreaterThan(try XCTUnwrap(caption["frame"] as? [Int])[2], 0)
        let color = try XCTUnwrap(caption["foreground"] as? [String: Any])
        XCTAssertEqual(color["token"] as? String, "accent")
        let dark = try XCTUnwrap(render(source, theme: .dark)["tree"] as? [String: Any])
        let darkColor = try XCTUnwrap(child("caption", in: dark)?["foreground"] as? [String: Any])
        XCTAssertNotEqual(color["rgba"] as? [Int], darkColor["rgba"] as? [Int])
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]),
                       try JSONSerialization.data(withJSONObject: render(source), options: [.sortedKeys]))
    }

    func testMissingOrAmbiguousTapCoverageAndUnknownStateFail() {
        for invalid in [source.replacingOccurrences(of: ".id(\"first\")", with: ""),
                        source.replacingOccurrences(of: ".id(\"second\")", with: ".id(\"first\")")] {
            XCTAssertThrowsError(try render(invalid))
        }
        XCTAssertThrowsError(try render(source, example: ScreenExample(name: "typo", state: ["submited": false])))
    }

    func testSegmentTapsUseDistinctLabelsWithinTheNamedGroup() throws {
        let source = """
        SegmentBar(titles: ["Short", "Long"], selected: 0, width: 280, id: "length").id("options")
        """
        let example = ScreenExample(name: "segments", labeledTapParents: ["options"])
        let interactions = try XCTUnwrap(render(source, example: example)["interactions"] as? [String: Any])
        XCTAssertEqual(Set(interactions.keys), ["tap options/Short", "tap options/Long"])
        XCTAssertThrowsError(try render(source.replacingOccurrences(of: "Long", with: "Short"), example: example))
    }

    func testSourceMustHaveAFixtureAndRootTapIsCovered() throws {
        let document = """
        import frozenAccount
        import ui
        state text = "" from frozenAccount.deadline()
        Button { Text(text) }.onTap { ui.done(text) }.id("root")
        """
        XCTAssertThrowsError(try render(document))
        let example = ScreenExample(name: "ready", functions: ["frozenAccount.deadline": "deadline"])
        let result = try render(document, example: example)
        let interactions = try XCTUnwrap(result["interactions"] as? [String: [String: Any]])
        let calls = try XCTUnwrap(interactions["tap root"]?["calls"] as? [[String: Any]])
        XCTAssertEqual(calls.first?["args"] as? [String], ["deadline"])
    }

    func testAwaitedRepliesAreIncludedInTheTapTrace() throws {
        let source = """
        import ui
        Button { Text("Confirm") }.onTap {
            let accepted = await ui.confirm("Title", "Question")
            ui.done(accepted)
        }.id("confirm")
        """
        let example = ScreenExample(name: "accept", functions: ["ui.confirm": .bool(true)])
        let result = try render(source, example: example)
        let interactions = try XCTUnwrap(result["interactions"] as? [String: [String: Any]])
        let calls = try XCTUnwrap(interactions["tap confirm"]?["calls"] as? [[String: Any]])
        XCTAssertEqual(calls.compactMap { $0["name"] as? String }, ["ui.confirm", "ui.done"])
        XCTAssertEqual(calls.last?["args"] as? [Bool], [true])
    }

    func testMovingDatePresentationUsesTheSameModelLocaleAndTimeZone() throws {
        final class Environment: LoomEnvironment {
            var loomLocale = Locale(identifier: "en")
            var loomTimeZone = TimeZone(secondsFromGMT: 0)!
            func localized(_ key: String) -> String { key }
        }
        let old = try ScreenSnapshot(source: """
        import frozenAccount
        state caption = "" from frozenAccount.deadline()
        Text(caption).id("date")
        """)
        let new = try ScreenSnapshot(source: """
        state timestamp = 0
        Text(formatDate(timestamp, "medium")).id("date")
        """)
        let environment = Environment()
        let size = CGSize(width: 320, height: 480)
        for locale in ["en", "ru"] {
            environment.loomLocale = Locale(identifier: locale)
            for (date, zone) in FixtureDomain.product(FixtureDomain.yearBoundary, FixtureDomain.timeZones) {
                environment.loomTimeZone = try XCTUnwrap(TimeZone(identifier: zone))
                let legacy = ScreenExample(name: "date") { context in
                    let formatter = DateFormatter()
                    formatter.locale = context.environment.loomLocale
                    formatter.timeZone = context.environment.loomTimeZone
                    formatter.dateStyle = .medium
                    let library = LoomLibraries([LoomTelegramLibraries.frozenAccount])
                    library.implementSource("frozenAccount.deadline") { _, _, update in
                        update(.string(formatter.string(from: date)))
                        return {}
                    }
                    return library
                }
                let raw = ScreenExample(name: "date", state: ["timestamp": .int(Int(date.timeIntervalSince1970))])
                let before = try old.render(legacy, theme: .light, environment: environment, size: size)
                let after = try new.render(raw, theme: .light, environment: environment, size: size)
                XCTAssertEqual(before as NSDictionary, after as NSDictionary, "\(locale) \(zone) \(date)")
            }
        }
    }

    func testModelDomains() throws {
        enum Mode: CaseIterable { case loading, ready, failed }
        XCTAssertEqual(FixtureDomain.cases(Mode.self), [.loading, .ready, .failed])
        XCTAssertEqual(FixtureDomain.lists(first: 1, others: [2, 3]).map(\.count), [0, 1, 3])
        XCTAssertEqual(FixtureDomain.pluralCounts, [0, 1, 2, 5, 21])
        XCTAssertTrue(FixtureDomain.strings.contains { $0.count > 250 })
        XCTAssertTrue(FixtureDomain.strings.contains { $0.unicodeScalars.contains { (0x600...0x6FF).contains($0.value) } })
        let pairs = FixtureDomain.product(FixtureDomain.yearBoundary, FixtureDomain.timeZones)
        var years: [String: Set<Int>] = [:]
        for (date, zone) in pairs {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            years[zone, default: []].insert(calendar.component(.year, from: date))
        }
        XCTAssertEqual(years, ["UTC": [2024, 2025], "America/Los_Angeles": [2024, 2025]])
    }
}
