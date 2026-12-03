import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GroupCallDisplayAsFlowTests: XCTestCase {
    private final class Calls {
        var pushData: ((Value) -> Void)?
        var pushNow: ((Value) -> Void)?
        var nowRunningHistory: [Bool] = []
        var rtmpCalls: [(event: String, scheduleDate: Value)] = []
        var doneResults: [Value] = []
        var countdownInputs: [Value] = []
        var dataCancellations = 0
        var clock: Double = 1_700_000_000
        var shakes: [String] = []
        var pickedDays: [[Value]] = []
    }

    private static func moment(_ seconds: Double, now: Double) -> Value {
        let ts = Int(seconds)
        let start = ts - ((ts % 86400) + 86400) % 86400
        let inDay = ts - start
        return .record([
            "start": .int(start),
            "title": .string("D\(start)"),
            "today": .bool(start == Int(now) - ((Int(now) % 86400) + 86400) % 86400),
            "hours": .int(inDay / 3600),
            "minutes": .int(inDay % 3600 / 60),
            "seconds": .int(inDay % 60),
            "time": .string("\(inDay / 3600):\(inDay % 3600 / 60)"),
        ])
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.displayas.loom"), encoding: .utf8)
    }

    private func peer(_ id: String, title: String, compactTitle: String? = nil, kind: String = "channel", subscribers: Int? = nil, trust: String = "") -> Value {
        .record([
            "id": .string(id),
            "title": .string(title),
            "compactTitle": .string(compactTitle ?? title),
            "avatar": .string("peer:" + id),
            "kind": .string(kind),
            "subscribers": subscribers.map { .int($0) } ?? .null,
            "trust": .string(trust),
        ])
    }

    private func accountPeer(_ id: String = "10", title: String = "Alice Smith", compactTitle: String = "Alice", trust: String = "") -> Value {
        .record([
            "id": .string(id),
            "title": .string(title),
            "compactTitle": .string(compactTitle),
            "avatar": .string("peer:" + id),
            "trust": .string(trust),
        ])
    }

    private let strings: [String: String] = [
        "DisplayMeAs.Alone": "You will be displayed as your personal account.",
        "DisplayMeAs.Alone.Desc": "You can also create a public channel to participate in video chats as a channel.",
        "DisplayMeAs.Text": "Choose whether you want to be displayed as your personal account or as your channel.",
        "DisplayMeAs.Text.Group": "Choose whether you want to be displayed as your personal account or as your group.",
        "DisplayMeAs.PersonalAccount": "personal account",
        "DisplayMeAs.Scheduled": "Scheduled Video Chat",
        "DisplayMeAs.Scheduled.Desc": "Starts in %@.",
        "DisplayMeAs.ContinueAs": "Continue as %@",
        "VoiceChat.JoinAs.Channel_other": "%d subscribers",
        "VoiceChat.JoinAs.Group_other": "%d participants",
        "Chat.ChannelBadge": "channel",
        "Stats.ShowMore_other": "Show %d More",
        "VoiceOver.Common.Verified": "Verified",
        "VoiceOver.Common.Scam": "Scam",
        "VoiceOver.Common.Fake": "Fake",
    ]

    private func make(_ calls: Calls, canBeScheduled: Bool = false, selected: String = "10", scheduleDate: Int = 1_700_007_200, initialNow: Double = 1_700_000_000) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("calls.displayAs") { _, _, update in
            calls.pushData = update
            return { calls.dataCancellations += 1 }
        }
        libraries.implementAction("calls.startRTMP") { args, _ in
            calls.rtmpCalls.append((args[0].text, args[1]))
        }
        libraries.implement("calls.countdown") { args in
            calls.countdownInputs.append(args[0])
            let s = Int(args[0].asDouble ?? 0)
            return .string("T\(s)")
        }
        libraries.implementSource("time.now") { args, _, update in
            calls.nowRunningHistory.append(args.count > 1 ? args[1].isTruthy : true)
            calls.pushNow = update
            update(.double(initialNow))
            return {}
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.doneResults.append(args.first ?? .null)
        }
        calls.clock = initialNow
        libraries.implement("dateSelector.moment") { args in
            Self.moment(args.first?.asDouble ?? 0, now: calls.clock)
        }
        libraries.implement("dateSelector.now") { _ in
            .double(calls.clock)
        }
        libraries.implementAction("dateSelector.pickDay") { args, _ in
            calls.pickedDays.append(args)
        }
        libraries.implementAction("ui.shakeWhole") { args, _ in
            calls.shakes.append(args.first?.text ?? "")
        }

        let src = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("DisplayMeAs.Modern.Start"))
        XCTAssertEqual(doc.meta["buttonState"], .string("button"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["headerContentInset"], .int(56))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["width"], .int(340))
        XCTAssertEqual(doc.meta["height"], .int(300))
        XCTAssertEqual(doc.meta["analytics"], .string("group_call.display_as"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        XCTAssertEqual(doc.meta["autoFocus"], .bool(false))

        let env = DefaultEnvironment(strings: strings)
        let initial: [String: Value] = [
            "canBeScheduled": .bool(canBeScheduled),
            "selected": .string(selected),
            "scheduleDate": .int(scheduleDate),
        ]
        let runtime = LoomRuntime(document: doc, environment: env, initialState: initial, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func element(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element($0, id: id) }.first
    }

    private func find(_ root: Element, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    private func texts(_ root: Element) -> [String] {
        find(root) { $0.kind == .text }.map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    private func buttonTitle(_ runtime: LoomRuntime) -> String? {
        guard case let .record(fields)? = runtime.value(of: "button") else { return nil }
        return fields["title"]?.asString
    }

    func testConcealRevealSelectionAndJoinButtonTitle() throws {
        let calls = Calls()
        let runtime = try make(calls, canBeScheduled: false, selected: "10")
        XCTAssertTrue(texts(runtime.root).isEmpty, "nothing rendered before ready")

        try XCTUnwrap(calls.pushData)(.record([
            "ready": .bool(true),
            "isGroup": .bool(false),
            "account": accountPeer("10", title: "Alice Smith", compactTitle: "Alice"),
            "peers": .list([
                peer("20", title: "News Channel", compactTitle: "News", kind: "channel", subscribers: 420, trust: "verified"),
                peer("30", title: "Dev Group", compactTitle: "Devs", kind: "group", subscribers: 12),
                peer("40", title: "Private Channel", compactTitle: "Priv", kind: "channel", subscribers: nil),
            ]),
        ]))
        _ = runtime.flush()

        XCTAssertEqual(element(runtime.root, id: "header")?.style.text, strings["DisplayMeAs.Text"])
        XCTAssertEqual(buttonTitle(runtime), "Continue as Alice")
        XCTAssertNotNil(element(runtime.root, id: "self"))
        XCTAssertNotNil(element(runtime.root, id: "peer.20"))
        XCTAssertNil(element(runtime.root, id: "peer.30"))
        XCTAssertNil(element(runtime.root, id: "peer.40"))
        let reveal = try XCTUnwrap(element(runtime.root, id: "reveal"))
        XCTAssertEqual(texts(reveal), ["Show 2 More"])
        XCTAssertEqual(texts(try XCTUnwrap(element(runtime.root, id: "peer.20"))), ["News Channel", "420 subscribers"])

        try tap(runtime, "reveal")
        XCTAssertNil(element(runtime.root, id: "reveal"))
        XCTAssertEqual(texts(try XCTUnwrap(element(runtime.root, id: "peer.30"))), ["Dev Group", "12 participants"])
        XCTAssertEqual(texts(try XCTUnwrap(element(runtime.root, id: "peer.40"))), ["Private Channel", "channel"])

        try tap(runtime, "peer.30")
        XCTAssertEqual(runtime.value(of: "selected"), .string("30"))
        XCTAssertEqual(buttonTitle(runtime), "Continue as Devs")
        XCTAssertEqual(find(runtime.root) { $0.kind == .image && $0.style.image == "icon.peerCheck" }.count, 1)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.doneResults, [.record(["peerId": .string("30"), "scheduleDate": .null])])
    }

    func testAloneGroupAndLoadingStates() throws {
        let calls = Calls()
        let runtime = try make(calls, canBeScheduled: true, selected: "10")

        try XCTUnwrap(calls.pushData)(.record([
            "ready": .bool(true),
            "isGroup": .bool(true),
            "account": accountPeer("10"),
            "peers": .null,
        ]))
        _ = runtime.flush()
        XCTAssertEqual(element(runtime.root, id: "header")?.style.text, strings["DisplayMeAs.Text.Group"])
        XCTAssertNotNil(element(runtime.root, id: "loading"))
        XCTAssertNil(element(runtime.root, id: "alone-desc"))

        try XCTUnwrap(calls.pushData)(.record([
            "ready": .bool(true),
            "isGroup": .bool(true),
            "account": accountPeer("10"),
            "peers": .list([]),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(element(runtime.root, id: "header")?.style.text, strings["DisplayMeAs.Alone"])
        XCTAssertNil(element(runtime.root, id: "loading"))
        XCTAssertNotNil(element(runtime.root, id: "alone-desc"))
        XCTAssertEqual(buttonTitle(runtime), "DisplayMeAs.Modern.Start")
    }

    func testScheduleToggleValidationShakeAndSubmission() throws {
        let calls = Calls()
        let runtime = try make(calls, canBeScheduled: true, selected: "10", scheduleDate: 1_700_007_200, initialNow: 1_700_000_000)
        try XCTUnwrap(calls.pushData)(.record([
            "ready": .bool(true),
            "isGroup": .bool(false),
            "account": accountPeer("10"),
            "peers": .list([peer("20", title: "Channel", subscribers: 5)]),
        ]))
        _ = runtime.flush()

        XCTAssertEqual(calls.nowRunningHistory, [false])
        XCTAssertNil(element(runtime.root, id: "schedule-picker"))
        XCTAssertNil(element(runtime.root, id: "schedule-desc"))
        XCTAssertEqual(buttonTitle(runtime), "DisplayMeAs.Modern.Start")

        try tap(runtime, "schedule")
        XCTAssertEqual(calls.nowRunningHistory, [false, true])
        XCTAssertEqual(buttonTitle(runtime), "DisplayMeAs.Modern.Schedule")
        XCTAssertNotNil(element(runtime.root, id: "schedule-picker"))
        XCTAssertTrue(find(runtime.root) { $0.kind == .media }.isEmpty)
        let day = try XCTUnwrap(element(runtime.root, id: "schedule-day"))
        XCTAssertTrue(texts(day).contains("D1700006400"))
        XCTAssertEqual(element(runtime.root, id: "schedule-desc")?.style.text, "Starts in T7200.")

        let dayTap = try XCTUnwrap(find(day) { $0.style.onTap != nil }.first?.style.onTap ?? day.style.onTap)
        runtime.perform(action: dayTap, on: day)
        XCTAssertEqual(calls.pickedDays, [[.string("scheduleDayPicked"), .string("schedule-day"), .int(1_700_006_400)]])
        XCTAssertTrue(runtime.handle("scheduleDayPicked", [.int(1_699_920_000)]))
        _ = runtime.flush()
        XCTAssertEqual(element(runtime.root, id: "schedule-desc")?.style.text, "Starts in T40.")

        let time = try XCTUnwrap(element(runtime.root, id: "schedule-time"))
        let onChange = try XCTUnwrap(time.style.onChange)
        runtime.perform(action: onChange, on: time, arguments: [.record(["hours": .int(22), "minutes": .int(13), "seconds": .int(30)])])
        _ = runtime.flush()
        XCTAssertEqual(element(runtime.root, id: "schedule-desc")?.style.text, "Starts in T10.")

        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertTrue(calls.doneResults.isEmpty, "<= 10 seconds ahead must shake and refuse submission")
        XCTAssertEqual(calls.shakes, ["schedule-pickers"])

        runtime.perform(action: onChange, on: try XCTUnwrap(element(runtime.root, id: "schedule-time")), arguments: [.record(["hours": .int(22), "minutes": .int(13), "seconds": .int(31)])])
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.doneResults, [.record(["peerId": .string("10"), "scheduleDate": .int(1_700_000_011)])])
    }

    func testScheduleSubmissionUsesTheCurrentClockBetweenTicks() throws {
        let calls = Calls()
        let runtime = try make(calls, canBeScheduled: true, scheduleDate: 1_700_000_011)
        try XCTUnwrap(calls.pushData)(.record(["ready": .bool(true), "isGroup": .bool(false), "account": accountPeer("10"), "peers": .list([])]))
        _ = runtime.flush()
        try tap(runtime, "schedule")
        calls.clock += 1

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.doneResults.isEmpty)
        XCTAssertEqual(calls.shakes, ["schedule-pickers"])
    }

    func testCancelOpensRTMPAndClosesOnlyOnReply() throws {
        let calls = Calls()
        var runtime: LoomRuntime? = try make(calls, canBeScheduled: true, selected: "10", scheduleDate: 1_700_007_200, initialNow: 1_700_000_000)
        try XCTUnwrap(calls.pushData)(.record([
            "ready": .bool(true),
            "isGroup": .bool(false),
            "account": accountPeer("10"),
            "peers": .list([]),
        ]))
        _ = runtime?.flush()

        XCTAssertEqual(runtime?.handle("cancel"), true)
        XCTAssertEqual(calls.rtmpCalls.count, 1)
        XCTAssertEqual(calls.rtmpCalls[0].event, "rtmpOpened")
        XCTAssertEqual(calls.rtmpCalls[0].scheduleDate, .null)
        XCTAssertTrue(calls.doneResults.isEmpty)
        XCTAssertEqual(runtime?.handle("cancel"), true)
        XCTAssertEqual(runtime?.handle("primary"), true)
        XCTAssertEqual(calls.rtmpCalls.count, 1)
        XCTAssertTrue(calls.doneResults.isEmpty)

        XCTAssertEqual(runtime?.handle("rtmpOpened", [.bool(false)]), true)

        try tap(try XCTUnwrap(runtime), "schedule")
        XCTAssertEqual(runtime?.handle("cancel"), true)
        XCTAssertEqual(calls.rtmpCalls.count, 2)
        XCTAssertEqual(calls.rtmpCalls[1].scheduleDate, .int(1_700_007_200))

        XCTAssertEqual(runtime?.handle("rtmpOpened", [.bool(true)]), true)
        XCTAssertEqual(calls.doneResults, [.null])

        XCTAssertEqual(runtime?.handle("primary"), true)
        XCTAssertEqual(calls.doneResults.count, 1)

        runtime = nil
        XCTAssertEqual(calls.dataCancellations, 1)
    }

    func testScheduleDayPickKeepsTheTimeOrMovesPastTodayToTheNextMinute() throws {
        let calls = Calls()
        let runtime = try make(calls, canBeScheduled: true, selected: "10", scheduleDate: 1_700_007_200, initialNow: 1_700_000_000)
        try XCTUnwrap(calls.pushData)(.record(["ready": .bool(true), "isGroup": .bool(false), "account": accountPeer("10"), "peers": .list([])]))
        _ = runtime.flush()
        try tap(runtime, "schedule")

        XCTAssertTrue(runtime.handle("scheduleDayPicked", [.int(1_700_092_800)]))
        _ = runtime.flush()
        XCTAssertEqual(element(runtime.root, id: "schedule-desc")?.style.text, "Starts in T93600.")
        XCTAssertTrue(texts(try XCTUnwrap(element(runtime.root, id: "schedule-day"))).contains("D1700092800"))

        calls.clock = 1_700_006_400 + 23 * 3600
        XCTAssertTrue(runtime.handle("scheduleDayPicked", [.int(1_700_006_400)]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.doneResults, [.record(["peerId": .string("10"), "scheduleDate": .int(1_700_006_400 + 23 * 3600 + 60)])])
    }

    func testScheduleTimePickKeepsTheDay() throws {
        let calls = Calls()
        let runtime = try make(calls, canBeScheduled: true, selected: "10", scheduleDate: 1_700_007_200, initialNow: 1_700_000_000)
        try XCTUnwrap(calls.pushData)(.record(["ready": .bool(true), "isGroup": .bool(false), "account": accountPeer("10"), "peers": .list([])]))
        _ = runtime.flush()
        try tap(runtime, "schedule")
        XCTAssertTrue(runtime.handle("scheduleTimePicked", [.record(["hours": .int(23), "minutes": .int(5), "seconds": .null])]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.doneResults, [.record(["peerId": .string("10"), "scheduleDate": .int(1_700_006_400 + 23 * 3600 + 5 * 60)])])
    }
}
