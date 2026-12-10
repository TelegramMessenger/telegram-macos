import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class StoryStealthModeFlowTests: XCTestCase {
    private enum Call: Equatable {
        case subscribeStatus
        case cancelStatus
        case subscribeClock(Bool)
        case cancelClock(Bool)
        case openPremium
        case done([Value])
    }

    private final class Sources {
        var calls: [Call] = []
        var timestamp = 100
        var pushStatus: ((Value) -> Void)?
        var pushClock: ((Value) -> Void)?
    }

    private func makeRuntime() throws -> (LoomRuntime, Sources) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let url = packages.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.stealthmode.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let sources = Sources()
        libraries.implementSource("storyStealthMode.status") { args, _, update in
            XCTAssertEqual(args, [])
            sources.calls.append(.subscribeStatus)
            sources.pushStatus = update
            return {
                sources.calls.append(.cancelStatus)
                sources.pushStatus = nil
            }
        }
        libraries.implementSource("time.now") { args, _, update in
            let running = args.last?.isTruthy == true
            XCTAssertEqual(args, [.int(300), .bool(running)])
            sources.calls.append(.subscribeClock(running))
            if running { sources.pushClock = update }
            update(.int(sources.timestamp))
            return {
                sources.calls.append(.cancelClock(running))
                sources.pushClock = nil
            }
        }
        libraries.implementAction("storyStealthMode.openPremium") { args, _ in
            XCTAssertEqual(args, [])
            sources.calls.append(.openPremium)
        }
        libraries.implementAction("ui.done") { args, _ in sources.calls.append(.done(args)) }

        let binary = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded()
        XCTAssertEqual(binary, try LoomScreenBuild.binary(at: url.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        let document = try Document(data: binary)
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("stories.stealth_mode"))
        XCTAssertEqual(document.meta["width"], .int(380))
        XCTAssertEqual(document.meta["ready"], .string("status"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertNil(document.meta["returnKey"])
        let environment = DefaultEnvironment(strings: [
            "Story.StealthMode.Button.Available": "Available in %@",
            "Timer.Days_other": "%d days",
            "Timer.Weeks_other": "%d weeks",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, sources)
    }

    private func updateStatus(_ sources: Sources, _ runtime: LoomRuntime, isPremium: Bool, cooldownUntil: Int? = nil) throws -> Value {
        let status: Value = .record(["peerPremium": .bool(isPremium), "accountPremium": .bool(!isPremium), "cooldownUntil": cooldownUntil.map(Value.int) ?? .null, "timeDifference": .double(0)])
        try XCTUnwrap(sources.pushStatus)(status)
        _ = runtime.flush()
        return status
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let result = element(id, in: child) { return result }
        }
        return nil
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let view = try XCTUnwrap(element(id, in: runtime.root))
        runtime.perform(action: try XCTUnwrap(view.style.onTap), on: view)
    }

    private func verifyButton(_ runtime: LoomRuntime, title: String, enabled: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let button = try XCTUnwrap(element("stealthAction", in: runtime.root), file: file, line: line)
        XCTAssertEqual(button.style.disabled, !enabled, file: file, line: line)
        XCTAssertEqual(button.children.first(where: { $0.kind == .text })?.style.text, title, file: file, line: line)
    }

    func testPremiumOfferKeepsTheModalOpenAndLivePremiumEnablesOnce() throws {
        let (runtime, sources) = try makeRuntime()
        XCTAssertNil(element("stealthAction", in: runtime.root))
        XCTAssertTrue(runtime.handle("primary"))

        _ = try updateStatus(sources, runtime, isPremium: false, cooldownUntil: 300)
        try verifyButton(runtime, title: "Story.StealthMode.Button.Unlock", enabled: true)
        XCTAssertEqual(element("explanation", in: runtime.root)?.style.text, "Story.StealthMode.Info.Subscribe")
        try tap("stealthAction", in: runtime)
        XCTAssertEqual(sources.calls, [.subscribeStatus, .subscribeClock(false), .openPremium])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(false))

        let finalStatus = try updateStatus(sources, runtime, isPremium: true)
        try verifyButton(runtime, title: "Story.StealthMode.Button.Enable", enabled: true)
        XCTAssertEqual(element("explanation", in: runtime.root)?.style.text, "Story.StealthMode.Info.Text")
        try tap("stealthAction", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        try tap("dismiss", in: runtime)
        XCTAssertEqual(runtime.value(of: "status"), finalStatus)
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertEqual(sources.calls, [.subscribeStatus, .subscribeClock(false), .openPremium, .done([.bool(true)])])
    }

    func testCooldownCountsDownAndReleasesTheClockAtExpiration() throws {
        let (runtime, sources) = try makeRuntime()
        let status = try updateStatus(sources, runtime, isPremium: true, cooldownUntil: 165)
        try verifyButton(runtime, title: "Available in 00:01:05", enabled: false)
        try tap("stealthAction", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(sources.calls, [.subscribeStatus, .subscribeClock(false), .cancelClock(false), .subscribeClock(true)])

        sources.timestamp = 164
        try XCTUnwrap(sources.pushClock)(.int(164))
        _ = runtime.flush()
        try verifyButton(runtime, title: "Available in 00:00:01", enabled: false)

        sources.timestamp = 165
        try XCTUnwrap(sources.pushClock)(.int(165))
        _ = runtime.flush()
        try verifyButton(runtime, title: "Story.StealthMode.Button.Enable", enabled: true)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(runtime.value(of: "status"), status)
        XCTAssertEqual(runtime.value(of: "timestamp"), .int(165))
        XCTAssertEqual(runtime.value(of: "clockRunning"), .bool(false))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertEqual(sources.calls, [.subscribeStatus, .subscribeClock(false), .cancelClock(false), .subscribeClock(true),
                                       .cancelClock(true), .subscribeClock(false), .done([.bool(true)])])
    }

    func testCloseCancelsWithoutEnablingAndUsesTheHostsDefaultEscape() throws {
        let (runtime, sources) = try makeRuntime()
        _ = try updateStatus(sources, runtime, isPremium: true, cooldownUntil: 500)
        XCTAssertFalse(runtime.handle("close"))
        try tap("dismiss", in: runtime)
        try tap("dismiss", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertEqual(runtime.value(of: "clockRunning"), .bool(false))
        runtime.stopSources()
        XCTAssertEqual(sources.calls, [.subscribeStatus, .subscribeClock(false), .cancelClock(false), .subscribeClock(true),
                                       .done([]), .cancelClock(true), .subscribeClock(false), .cancelStatus, .cancelClock(false)])
    }

    func testCooldownUsesTheLegacyClockAndLongDurationFormats() throws {
        let (runtime, sources) = try makeRuntime()
        let examples = [
            (3601, "01:00:01"),
            (86400, "24:00:00"),
            (86401, "2 days"),
            (604801, "2 weeks"),
        ]
        for (remaining, title) in examples {
            _ = try updateStatus(sources, runtime, isPremium: true, cooldownUntil: sources.timestamp + remaining)
            try verifyButton(runtime, title: "Available in " + title, enabled: false)
        }
        _ = try updateStatus(sources, runtime, isPremium: true, cooldownUntil: 99)
        try verifyButton(runtime, title: "Story.StealthMode.Button.Enable", enabled: true)
        XCTAssertEqual(runtime.value(of: "timestamp"), .int(100))
        XCTAssertEqual(runtime.value(of: "clockRunning"), .bool(false))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(false))
        XCTAssertEqual(sources.calls, [.subscribeStatus, .subscribeClock(false), .cancelClock(false), .subscribeClock(true),
                                       .cancelClock(true), .subscribeClock(false)])
    }
}
