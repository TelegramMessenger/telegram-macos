import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AffiliateProgramFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "watches the target peer (engine Peer.Peer(peerId)); the header shows only once the peer exists, the stats table and the button show regardless",
        "header: bot avatar, chevron, target peer avatar with the affiliate badge, the Join title, and the subtitle with the bot name, commission permille / 10 with one decimal and the duration (months under 12, years from 12, Lifetime for no limit) in medium bold",
        "stats: the monthly users row only when the bot reports a subscriber count (formatted number); the daily revenue row with the revenue title cut before the value and trimmed of ':#*' and spaces, the revenue and the star animation",
        "Join calls connectStarRefBot(peerId, botId) behind the modal progress and passes the connected program (url, revenue, participants, commission, duration) to joined",
        "a successful join shows the Connected toast and closes the modal",
        "the close button closes the modal without joining",
        "the terms link in the footer opens the link",
        "the peer subscription is disposed when the screen closes",
        "not copied (legacy bug): legacy showed the Connected toast and closed before the request answered and dropped errors; Loom waits, shows UnknownError on failure, re-enables Join on failure or cancel and ignores a second tap while joining",
    ]

    private final class Flow {
        var calls: [String] = []
        var publish: ((Value) -> Void)?
        var joinEvent: String?
        var doneResults: [[Value]] = []
    }

    private func runtime(_ flow: Flow) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AffiliateUI/Sources/AffiliateUI/Loom/affiliate.program.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("affiliateProgram.programPreview") { args, _, update in
            XCTAssertTrue(args.isEmpty)
            flow.calls.append("subscribe")
            flow.publish = update
            return {
                flow.calls.append("unsubscribe")
                flow.publish = nil
            }
        }
        libraries.implementAction("affiliateProgram.join") { args, _ in
            flow.joinEvent = args.first?.asString
            flow.calls.append("join:\(args.first?.text ?? "")")
        }
        libraries.implementAction("ui.toast") { args, _ in
            flow.calls.append("toast:\(args.first?.text ?? "")")
        }
        libraries.implementAction("ui.info") { args, _ in
            flow.calls.append("info:\(args.first?.text ?? "")")
        }
        libraries.implementAction("ui.done") { args, _ in
            flow.doneResults.append(args)
            flow.calls.append("done:\(args.first?.text ?? "")")
        }
        libraries.implementAction("navigate.link") { args, _ in
            flow.calls.append("link:\(args.first?.text ?? "")")
        }
        libraries.implement("format.number") { args in
            if args.first == .int(123_456) { return .string("123,456") }
            return .string(args.first?.text ?? "")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["height"], .int(300))
        XCTAssertEqual(document.meta["background"], .string("card"))
        XCTAssertEqual(document.meta["modalBackground"], .string("card"))
        XCTAssertEqual(document.meta["ready"], .string("preview"))
        XCTAssertEqual(document.meta["analytics"], .string("affiliate.program"))
        XCTAssertNil(document.meta["button"])
        XCTAssertNil(document.meta["closeButton"])
        let localization = DefaultEnvironment(strings: [
            "AffiliateProgram.JoinTitle": "Affiliate Program",
            "AffiliateProgram.JoinSubtitle": "**%1$@** will share **%2$@** of the revenue from each user you refer to it for **%3$@**.",
            "AffiliateProgram.DurationLifetime": "Lifetime",
            "AffiliateProgram.MonthlyText": "Monthly users",
            "AffiliateProgram.DailyRevenueText": "App's average daily revenue per user: #**%@**",
            "AffiliateProgram.ActionJoin": "Join Program",
            "AffiliateProgram.JoinTerms": "By joining this program, you agree to the [terms and conditions](https://telegram.org/tos/affiliate-program) of Affiliate Programs.",
            "AffiliateProgram.Alert.Connected": "You have successfully connected to the affiliate program",
            "Timer.Months_other": "%d months",
            "Timer.Years_other": "%d years",
            "VoiceOver.Common.Close": "Close",
            "VoiceOver.Common.Stars": "Stars",
            "UnknownError": "Unknown Error",
        ])
        let runtime = LoomRuntime(document: document, environment: localization, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func preview(
        hasPeer: Bool = true,
        botName: String = "StarBot",
        commission: Int = 150,
        duration: Int = 12,
        monthlyUsers: Value = .int(123_456),
        revenue: Value = .record(["whole": .int(1), "nanos": .int(500_000_000)])
    ) -> Value {
        .record([
            "botName": .string(botName),
            "botAvatar": .string("affiliateProgram:bot"),
            "peerAvatar": hasPeer ? .string("affiliateProgram:peer") : .null,
            "commission": .int(commission),
            "duration": .int(duration),
            "monthlyUsers": monthlyUsers,
            "revenue": revenue,
        ])
    }

    private func element(_ runtime: LoomRuntime, id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        func visit(_ e: Element) {
            if found == nil, e.style.id == id { found = e; return }
            for c in e.children { visit(c) }
        }
        visit(runtime.root)
        return found
    }

    private func descendants(_ root: Element) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) {
            out.append(e)
            for c in e.children { visit(c) }
        }
        visit(root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime, id: id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    func testRendersHeaderStatsAndJoinsSuccessfully() throws {
        let flow = Flow()
        let runtime = try runtime(flow)
        XCTAssertNil(element(runtime, id: "header"))
        XCTAssertNil(element(runtime, id: "stats"))
        try tap(runtime, "join")
        XCTAssertEqual(flow.calls, ["subscribe"])

        try XCTUnwrap(flow.publish)(preview())
        let header = try XCTUnwrap(element(runtime, id: "header"))
        let headerElements = descendants(header)
        XCTAssertEqual(headerElements.filter { $0.kind == .image }.map { $0.style.image }, [
            "affiliateProgram:bot",
            "icon.affiliateChevron",
            "affiliateProgram:peer",
            "icon.affiliateBadge",
            "icon.glassClose",
        ])
        XCTAssertEqual(headerElements.filter { $0.kind == .text }.map { $0.style.text }, [
            "Affiliate Program",
            "**StarBot** will share **15.0%** of the revenue from each user you refer to it for **1 years**.",
        ])

        let stats = try XCTUnwrap(element(runtime, id: "stats"))
        let statsElements = descendants(stats)
        XCTAssertEqual(statsElements.filter { $0.kind == .text }.map { $0.style.text }, [
            "Monthly users",
            "App's average daily revenue per user",
            "123,456",
            "1.50",
        ])
        XCTAssertEqual(statsElements.filter { $0.kind == .media }.map { $0.style.image }, [
            "lottie:star_currency_new",
        ])

        try tap(runtime, "join")
        try tap(runtime, "join")
        XCTAssertEqual(flow.calls, ["subscribe", "join:joinFinished"])
        XCTAssertEqual(runtime.value(of: "joining"), .bool(true))
        XCTAssertEqual(try XCTUnwrap(element(runtime, id: "join")).style.disabled, true)

        XCTAssertTrue(runtime.handle(try XCTUnwrap(flow.joinEvent), [.string("connected")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "joining"), .bool(false))
        XCTAssertEqual(flow.calls, [
            "subscribe",
            "join:joinFinished",
            "toast:You have successfully connected to the affiliate program",
            "done:true",
        ])
        XCTAssertEqual(flow.doneResults, [[.bool(true)]])
    }

    func testDurationsDecimalsMissingSubscribersAndPeerAbsence() throws {
        let flow = Flow()
        let runtime = try runtime(flow)
        let publish = try XCTUnwrap(flow.publish)

        publish(preview(commission: 55, duration: Int(Int32.max), monthlyUsers: .null, revenue: .record(["whole": .int(0), "nanos": .int(0)])))
        let header = try XCTUnwrap(element(runtime, id: "header"))
        XCTAssertEqual(descendants(header).filter { $0.kind == .text }.last?.style.text,
                       "**StarBot** will share **5.5%** of the revenue from each user you refer to it for **Lifetime**.")
        let stats = try XCTUnwrap(element(runtime, id: "stats"))
        XCTAssertEqual(descendants(stats).filter { $0.kind == .text }.map { $0.style.text }, [
            "App's average daily revenue per user",
            "0",
        ])

        publish(preview(commission: 205, duration: 6, monthlyUsers: .null))
        let monthsHeader = try XCTUnwrap(element(runtime, id: "header"))
        XCTAssertEqual(descendants(monthsHeader).filter { $0.kind == .text }.last?.style.text,
                       "**StarBot** will share **20.5%** of the revenue from each user you refer to it for **6 months**.")

        publish(preview(hasPeer: false, monthlyUsers: .null))
        XCTAssertNil(element(runtime, id: "header"))
        XCTAssertNotNil(element(runtime, id: "stats"))
    }

    func testFailedOrCancelledJoinReenablesAndAllowsRetry() throws {
        let flow = Flow()
        let runtime = try runtime(flow)
        try XCTUnwrap(flow.publish)(preview())

        try tap(runtime, "join")
        XCTAssertTrue(runtime.handle("joinFinished", [.string("failed")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "joining"), .bool(false))
        XCTAssertEqual(flow.calls, ["subscribe", "join:joinFinished", "info:Unknown Error"])
        XCTAssertTrue(flow.doneResults.isEmpty)

        try tap(runtime, "join")
        XCTAssertTrue(runtime.handle("joinFinished", [.string("cancelled")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "joining"), .bool(false))
        XCTAssertEqual(flow.calls, ["subscribe", "join:joinFinished", "info:Unknown Error", "join:joinFinished"])
        XCTAssertTrue(flow.doneResults.isEmpty)
    }

    func testCloseButtonTermsLinkAndTeardown() throws {
        let flow = Flow()
        let runtime = try runtime(flow)
        try XCTUnwrap(flow.publish)(preview())

        let terms = try XCTUnwrap(element(runtime, id: "terms"))
        runtime.perform(action: try XCTUnwrap(terms.style.onLink), on: terms, arguments: [.string("https://telegram.org/tos/affiliate-program")])
        _ = runtime.flush()
        try tap(runtime, "close")
        runtime.stopSources()

        XCTAssertEqual(flow.calls, [
            "subscribe",
            "link:https://telegram.org/tos/affiliate-program",
            "done:",
            "unsubscribe",
        ])
        XCTAssertEqual(flow.doneResults, [[]])
    }
}
