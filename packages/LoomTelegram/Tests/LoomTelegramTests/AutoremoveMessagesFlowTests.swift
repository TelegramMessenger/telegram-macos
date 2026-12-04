import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AutoremoveMessagesFlowTests: XCTestCase {
    private final class Calls {
        var chat: ((Value) -> Void)?
        var writes: [Value] = []
        var confirmations: [[Value]] = []
        var options: [[Value]] = []
        var clears: [[Value]] = []
        var notices: [Value] = []
        var results: [Value] = []

        func publish(timeout: Int = 0, timer: Bool = true, clear: Bool = true, everyone: Bool = false, kind: String = "user") {
            chat?(.record([
                "ready": .bool(true),
                "timeout": .int(timeout),
                "canSetTimer": .bool(timer),
                "canClearHistory": .bool(clear),
                "canClearForEveryone": .bool(everyone),
                "kind": .string(kind),
                "title": .string("Ada"),
            ]))
        }
    }

    private func screen(onlyDelete: Bool = false) throws -> (LoomRuntime, Calls) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.chatautodelete.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementSource("autoremove.chat") { _, _, update in
            calls.chat = update
            return { calls.chat = nil }
        }
        libraries.implementAction("autoremove.saveTimer") { args, _ in
            XCTAssertEqual(args.first, .string("saved"))
            calls.writes.append(args[1])
        }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("ui.confirmOption") { args, _ in calls.options.append(args) }
        libraries.implementAction("autoremove.clearHistory") { args, _ in calls.clears.append(args) }
        libraries.implementAction("ui.info") { args, _ in calls.notices.append(args[0]) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["analytics"], .string("chat.auto_delete"))
        let runtime = LoomRuntime(document: doc, initialState: ["onlyDelete": .bool(onlyDelete)], libraries: libraries, trust: .app)
        runtime.activateSources()
        return (runtime, calls)
    }

    private func row(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func select(_ index: Int, in runtime: LoomRuntime) throws {
        let slider = try XCTUnwrap(row("timeout", in: runtime))
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [.int(index)])
    }

    private func tapClear(in runtime: LoomRuntime) throws {
        let clear = try XCTUnwrap(row("clear", in: runtime))
        runtime.perform(action: try XCTUnwrap(clear.style.onTap), on: clear)
    }

    func testDeleteOnlyShowsTheSortedCustomTimerAndKeepsTheDraft() throws {
        let (runtime, calls) = try screen(onlyDelete: true)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.writes.isEmpty)
        XCTAssertTrue(calls.results.isEmpty)

        calls.publish(timeout: 172800)
        XCTAssertNil(row("clear", in: runtime))
        let slider = try XCTUnwrap(row("timeout", in: runtime))
        XCTAssertEqual(slider.style.stepCount, 5)
        XCTAssertEqual(slider.style.value, 2)
        XCTAssertEqual(slider.style.steps.asList?.map(\.text), ["AutoremoveMessages.Never", "Timer.Days_other", "Timer.Days_other", "Timer.Weeks_other", "Timer.Months_other"])

        try select(3, in: runtime)
        calls.publish(timeout: 86400)
        XCTAssertEqual(runtime.value(of: "pickedTimeout"), .int(604800))
        XCTAssertEqual(row("timeout", in: runtime)?.style.value, 2)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.writes, [.int(604800)])
        XCTAssertTrue(calls.results.isEmpty)

        XCTAssertTrue(runtime.handle("saved", [.string("saved")]))
        XCTAssertEqual(calls.results, [.null])
        XCTAssertEqual(runtime.value(of: "pendingTimeout"), .null)
    }

    func testAnUnchangedTimerOrUnavailableTimerOnlyCloses() throws {
        for (seconds, timer) in [(0, true), (86400, true), (86400, false)] {
            let (runtime, calls) = try screen()
            calls.publish(timeout: seconds, timer: timer, clear: false)
            XCTAssertNil(row("clear", in: runtime))
            XCTAssertEqual(row("timeout", in: runtime) != nil, timer)
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertTrue(calls.writes.isEmpty)
            XCTAssertEqual(calls.results, [.null])
        }
    }

    func testTimerCanBeDisabledAndRetriedAfterFailureOrCancellation() throws {
        let (runtime, calls) = try screen()
        calls.publish(timeout: 86400)
        try select(0, in: runtime)
        for result in ["failed", "cancelled", "saved"] {
            XCTAssertTrue(runtime.handle("primary"))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "pendingTimeout"), .int(0))
            XCTAssertTrue(runtime.handle("saved", [.string(result)]))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "pendingTimeout"), .null)
        }
        XCTAssertEqual(calls.writes, [.int(0), .int(0), .int(0)])
        XCTAssertEqual(calls.notices, [.string("UnknownError")])
        XCTAssertEqual(calls.results, [.null])
    }

    func testClearUsesTheCheckboxAndWaitsForLockdown() throws {
        let (runtime, calls) = try screen()
        calls.publish(everyone: true)
        try tapClear(in: runtime)
        XCTAssertEqual(calls.options, [[.string("confirmed"), .string("peerInfo.Confirm.ClearHistory.UserBothSides"), .string("PeerInfo.Confirm.Clear"), .string("Chat.Message.DeleteForMeAndPerson")]])
        XCTAssertTrue(calls.clears.isEmpty)
        XCTAssertTrue(runtime.handle("confirmed", [.bool(true)]))
        XCTAssertEqual(calls.clears, [[.string("cleared"), .bool(true), .string("PeerInfo.Confirm.Clear")]])
        XCTAssertEqual(runtime.value(of: "clearing"), .bool(true))
        try tapClear(in: runtime)
        XCTAssertEqual(calls.options.count, 1)
        XCTAssertTrue(runtime.handle("cleared", [.bool(false)]))
        XCTAssertEqual(runtime.value(of: "clearing"), .bool(false))
        XCTAssertTrue(calls.results.isEmpty)

        try tapClear(in: runtime)
        XCTAssertTrue(runtime.handle("confirmed", [.bool(false)]))
        XCTAssertEqual(calls.clears.last?[1], .bool(false))
        XCTAssertTrue(runtime.handle("cleared", [.bool(true)]))
        XCTAssertEqual(calls.results, [.null])
    }

    func testClearUsesTheMatchingWarningForEveryOtherChatKind() throws {
        for (kind, key) in [("saved", "SavedMesssages"), ("secret", "UserBothSides"), ("user", "User"), ("group", "Group")] {
            let (runtime, calls) = try screen()
            calls.publish(timer: kind != "saved", kind: kind)
            try tapClear(in: runtime)
            XCTAssertEqual(calls.confirmations, [[.string("confirmed"), .null, .string("peerInfo.Confirm.ClearHistory.\(key)"), .string("PeerInfo.Confirm.Clear")]])
            XCTAssertTrue(calls.options.isEmpty)
            XCTAssertTrue(runtime.handle("confirmed"))
            XCTAssertEqual(calls.clears.last?[1], .bool(false))
            XCTAssertTrue(runtime.handle("cleared", [.bool(true)]))
            XCTAssertEqual(calls.results, [.null])
        }
    }

    func testGlobalAutoremoveDisplaysTimersSelectionAndRunsActions() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.autoremove.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var current: ((Value) -> Void)?
        var timers: ((Value) -> Void)?
        var selected: [Value] = []
        var menus: [[Value]] = []
        var commits: [Value] = []
        var applied = 0
        var backs = 0
        libraries.implementSource("globalAutoremove.current") { _, _, update in
            current = update
            return { current = nil }
        }
        libraries.implementSource("globalAutoremove.timers") { _, _, update in
            timers = update
            return { timers = nil }
        }
        libraries.implement("globalAutoremove.title") { args in .string(args.first == .int(86400) ? "1 day" : "") }
        libraries.implement("globalAutoremove.customTimers") { _ in .list([.record(["title": .string("2 days"), "id": .string("172800")])]) }
        libraries.implementAction("globalAutoremove.select") { args, _ in selected.append(args[0]) }
        libraries.implementAction("globalAutoremove.applyToExisting") { _, _ in applied += 1 }
        libraries.implementAction("globalAutoremove.commit") { args, _ in commits.append(args[0]) }
        libraries.implementAction("ui.menu") { args, _ in menus.append(args) }
        libraries.implementAction("navigate.back") { _, _ in backs += 1 }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.privacy.auto_delete"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        timers?(.list([
            .record(["value": .int(0), "title": .string("")]),
            .record(["value": .int(86400), "title": .string("1 day")]),
            .record(["value": .int(604800), "title": .string("1 week")]),
        ]))
        current?(.int(0))
        _ = runtime.flush()
        func allElements(_ e: Element) -> [Element] { [e] + e.children.flatMap(allElements) }

        let offElements = allElements(runtime.root)
        let offTexts = offElements.compactMap { $0.kind == .text ? $0.style.text : nil }
        XCTAssertTrue(offTexts.contains("GlobalTimer.Block.Header"))
        XCTAssertTrue(offTexts.contains("GlobalTimer.Off"))
        XCTAssertTrue(offTexts.contains("1 day"))
        XCTAssertTrue(offTexts.contains("1 week"))
        XCTAssertTrue(offTexts.contains("GlobalTimer.SetCustomTime"))
        XCTAssertTrue(offTexts.contains("GlobalTimer.Block.Info"))
        XCTAssertFalse(offTexts.contains("GlobalTimer.Block.Enabled.Info"))
        XCTAssertTrue(offElements.contains { $0.kind == .media && $0.style.image == "lottie:global_autoremove" })
        XCTAssertEqual(offElements.filter { $0.style.accessibilityRole == "radioButton" && $0.style.accessibilityValue == .bool(true) }.count, 1)

        let dayRow = try XCTUnwrap(row("86400", in: runtime))
        runtime.perform(action: try XCTUnwrap(dayRow.style.onTap), on: dayRow)
        XCTAssertEqual(selected, [.string("86400")])
        let customRow = try XCTUnwrap(offElements.first { $0.style.onTap != nil && allElements($0).contains { $0.kind == .text && $0.style.text == "GlobalTimer.SetCustomTime" } })
        runtime.perform(action: try XCTUnwrap(customRow.style.onTap), on: customRow)
        XCTAssertEqual(menus.count, 1)
        XCTAssertEqual(menus[0][0], .string("customPicked"))
        XCTAssertTrue(runtime.handle("customPicked", [.string("172800")]))
        XCTAssertEqual(selected.last, .string("172800"))

        current?(.int(86400))
        _ = runtime.flush()
        let onTexts = allElements(runtime.root).compactMap { $0.kind == .text ? $0.style.text : nil }
        XCTAssertTrue(onTexts.contains("GlobalTimer.Block.Enabled.Info"))
        XCTAssertFalse(onTexts.contains("GlobalTimer.Block.Info"))

        XCTAssertTrue(runtime.handle("link", [.string("apply")]))
        XCTAssertEqual(applied, 1)
        XCTAssertTrue(runtime.handle("back"))
        XCTAssertEqual(commits, [.bool(false)])
        XCTAssertEqual(backs, 1)
    }
}
