import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class NetworkUsageStatsFlowTests: XCTestCase {
    private func document(libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom")
        let file = directory.appendingPathComponent("settings.network_usage.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: trust,
                                                modules: LoomScreenBuild.moduleFiles(root: directory))
        return try Document(data: document.encoded())
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func texts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let row = elements(runtime, { $0.style.id == id }).first else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func images(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let row = elements(runtime, { $0.style.id == id }).first else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .image { out.append(e.style.image) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static func stats(_ counts: [(String, Int, Int)], since: String = "") -> Value {
        let items: [Value] = counts.map { id, sent, received in
            .record(["id": .string(id), "incoming": .int(received), "outgoing": .int(sent)])
        }
        return .record(["ready": .bool(true), "since": .string(since), "items": .list(items)])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var confirm: (() -> Void)?
        var value: Value = .null
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("networkUsage.stats") { [unowned self] _, _, update in
                self.push = update
                if self.value != .null { update(self.value) }
                return { self.push = nil }
            }
            libraries.implementAction("networkUsage.reset") { [unowned self] _, _ in
                self.calls.append("reset")
            }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + (args[1] == .null ? "nil" : args[1].text) + " " + args[2].text + " " + args[3].text + (args.count > 4 && args[4].isTruthy ? " destructive" : ""))
                self.confirm = { call.send(args[0].text, []) }
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try document(libraries: h.libraries)
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertNil(doc.meta["ready"], "The Network Usage page opens while statistics are pending")
        let runtime = LoomRuntime(document: doc, initialState: [:], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func pie(_ runtime: LoomRuntime) -> [LoomRecord] {
        guard let chart = elements(runtime, { $0.kind == .pieChart }).first, let list = chart.style.steps.asList else { return [] }
        return list.compactMap { if case let .record(r) = $0 { return r } else { return nil } }
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try document(libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testPageContentRemainsEmptyUntilStatsArrive() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), [])
        XCTAssertTrue(pie(runtime).isEmpty)
        h.push?(Self.stats([("messages", 1, 2)]))
        XCTAssertEqual(ids(runtime), ["messages", "reset"])
        XCTAssertEqual(pie(runtime).first?["count"]?.asInt, 3)
    }

    func testCategoriesSortedByUsageWithTheChartAndTheSinceLine() throws {
        let h = Harness()
        h.value = Self.stats([("messages", 100, 200), ("photos", 1000, 3000), ("videos", 0, 0), ("audio", 50, 50), ("files", 0, 0)], since: "Sat, 21 Nov 2026 10:00")
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["photos", "messages", "audio", "videos", "files", "reset"], "legacy sorts by bytes, ties keep the category order")
        XCTAssertEqual(texts(runtime, "photos"), ["NetworkUsage.Title.Images", "4 KB"])
        XCTAssertEqual(images(runtime, "photos"), ["icon.networkUsage.photos", "icon.networkUsage.chevronDown"])
        XCTAssertEqual(texts(runtime, "reset"), ["NetworkUsage.Reset"])
        let slices = pie(runtime)
        XCTAssertEqual(slices.map { $0["id"]?.text ?? "" }, ["photos", "messages", "audio", "videos", "files"])
        XCTAssertEqual(slices.map { $0["count"]?.asInt ?? -1 }, [4000, 300, 100, 1, 1], "empty categories keep a 1-byte slice as legacy")
        XCTAssertEqual(slices.map { $0["color"]?.text ?? "" }, ["chartLightBlue", "orange", "pink", "chartBlue", "chartGreen"])
        XCTAssertEqual(slices[0]["particle"]?.text, "icon.networkUsage.particle.photos")
        let badge = (slices[0]["badge"]?.asList ?? []).map { span -> String in
            guard case let .record(r) = span else { return "" }
            return (r["text"]?.text ?? "") + "|" + (r["weight"]?.text ?? "") + "|" + (r["color"]?.text ?? "")
        }
        XCTAssertEqual(badge, ["90.91%|medium|", "  ||", "NetworkUsage.Title.Images||", "  ||", "4 KB|bold|chartLightBlue"])
        XCTAssertEqual(slices[3]["badge"], .null, "no badge for an empty category")
        let all = elements(runtime, { $0.kind == .text }).map { $0.style.text }
        XCTAssertTrue(all.contains("NetworkUsage.NetworkUsage"))
        XCTAssertTrue(all.contains("NetworkUsage.NetworkUsageSince"))
        XCTAssertTrue(all.contains("NetworkUsage.Section.Info"))
        XCTAssertEqual(runtime.value(of: "revealed"), .list([]))
    }

    func testClickingACategoryRevealsSentAndReceived() throws {
        let h = Harness()
        h.value = Self.stats([("messages", 100, 200), ("photos", 1000, 3000), ("videos", 0, 0), ("audio", 50, 50), ("files", 0, 0)])
        let runtime = try runtime(h)
        try tap(runtime, "messages")
        XCTAssertEqual(ids(runtime), ["photos", "messages", "messages.sent", "messages.received", "audio", "videos", "files", "reset"])
        XCTAssertEqual(images(runtime, "messages").last, "icon.networkUsage.chevronUp")
        XCTAssertEqual(texts(runtime, "messages.sent"), ["NetworkUsage.BytesSent", "100 B"])
        XCTAssertEqual(texts(runtime, "messages.received"), ["NetworkUsage.BytesReceived", "200 B"])
        XCTAssertEqual(images(runtime, "messages.sent"), ["icon.networkUsage.sent"])
        XCTAssertEqual(images(runtime, "messages.received"), ["icon.networkUsage.received"])
        try tap(runtime, "files")
        XCTAssertEqual(ids(runtime).suffix(4), ["files", "files.sent", "files.received", "reset"])
        try tap(runtime, "messages")
        XCTAssertEqual(ids(runtime), ["photos", "messages", "audio", "videos", "files", "files.sent", "files.received", "reset"])
        try tap(runtime, "files.sent")
        XCTAssertEqual(ids(runtime).count, 8, "detail rows do nothing")
        XCTAssertEqual(runtime.value(of: "revealed"), .list([.string("files")]))
        XCTAssertEqual(h.calls, [])
    }

    func testResetAsksThenResetsAndShowsTheClearedState() throws {
        let h = Harness()
        h.value = Self.stats([("messages", 100, 200), ("photos", 0, 0), ("videos", 0, 0), ("audio", 0, 0), ("files", 0, 0)])
        let runtime = try runtime(h)
        try tap(runtime, "reset")
        XCTAssertEqual(h.calls, ["confirm nil NetworkUsage.ResetConfirm.Info NetworkUsage.ResetConfirm.Ok"])
        XCTAssertFalse(pie(runtime).isEmpty)
        h.confirm = nil
        XCTAssertFalse(h.calls.contains("reset"))
        try tap(runtime, "messages")
        try tap(runtime, "reset")
        try XCTUnwrap(h.confirm)()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(h.calls, [
            "confirm nil NetworkUsage.ResetConfirm.Info NetworkUsage.ResetConfirm.Ok",
            "confirm nil NetworkUsage.ResetConfirm.Info NetworkUsage.ResetConfirm.Ok",
            "reset",
        ])
        h.push?(Self.stats([("messages", 0, 0), ("photos", 0, 0), ("videos", 0, 0), ("audio", 0, 0), ("files", 0, 0)], since: "Sat, 21 Nov 2026 10:00"))
        XCTAssertTrue(pie(runtime).isEmpty)
        XCTAssertEqual(elements(runtime, { $0.kind == .image && $0.style.image.hasPrefix("icon.networkUsage.cleared") }).map { $0.style.image }, ["icon.networkUsage.clearedCircle", "icon.networkUsage.clearedCheck"])
        let all = elements(runtime, { $0.kind == .text }).map { $0.style.text }
        XCTAssertTrue(all.contains("NetworkUsage.NetworkUsage.Reset"))
        XCTAssertEqual(ids(runtime), ["messages", "messages.sent", "messages.received", "photos", "videos", "audio", "files", "reset"])
        XCTAssertEqual(runtime.value(of: "revealed"), .list([.string("messages")]))
    }
}
