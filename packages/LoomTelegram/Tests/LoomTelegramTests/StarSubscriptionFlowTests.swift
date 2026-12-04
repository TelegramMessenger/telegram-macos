import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class StarSubscriptionFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
        var invite: (() -> Void)?
        var sourceArguments: [[Value]] = []
        var dateArguments: [[Value]] = []
        var sourceStopped = false
    }

    private func screen(
        _ calls: Calls,
        status: String = "active",
        bot: Bool = false,
        refulfil: Bool = false,
        hasInvite: Bool = false,
        title: Value = .string("Monthly access"),
        photo: Value = .null,
        heroPhoto: Bool = false
    ) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.subscription.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let snapshot: Value = .record([
            "status": .string(status), "bot": .bool(bot), "refulfil": .bool(refulfil), "hasInvite": .bool(hasInvite),
            "avatar": .string("peer:42"), "photo": photo, "title": title, "peerTitle": .string("Studio"),
            "amount": .string("250"), "date": .int(100), "renewDate": .int(200),
        ])
        libraries.implementSource("stars.subscription") { args, _, update in
            calls.sourceArguments.append(args)
            update(snapshot)
            return { calls.sourceStopped = true }
        }
        libraries.implement("stars.subscriptionDate") { args in
            calls.dateArguments.append(args)
            return .string(args[1].isTruthy ? "Tomorrow at 10:00" : "Date \(args[0].text)")
        }
        libraries.implement("stars.subscriptionTable") { args in
            XCTAssertEqual(args[1], .int(340))
            let rows = args[0].asList?.compactMap { row -> Value? in
                guard case let .record(fields) = row else { return nil }
                return .record(fields.merging(["height": .int(40)]))
            } ?? []
            return .record(["column": .int(100), "rows": .list(rows)])
        }
        for name in ["stars.openSubscriptionChat", "stars.fulfilSubscription", "ui.done"] {
            libraries.implementAction(name) { args, _ in
                XCTAssertEqual(args, [])
                calls.actions.append(name)
            }
        }
        for name in ["stars.setSubscriptionCancelled", "ui.closeModals", "ui.toast", "navigate.link"] {
            libraries.implementAction(name) { args, _ in
                XCTAssertEqual(args.count, 1)
                calls.actions.append("\(name):\(args[0].text)")
            }
        }
        libraries.implementAction("stars.renewSubscription") { args, _ in
            XCTAssertEqual(args, [])
            calls.actions.append("renew")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertEqual(document.meta["analytics"], .string("stars.subscription"))
        let environment = DefaultEnvironment(strings: [
            "Star.SubScreen.Price": "%@ / month",
            "Star.SubScreen.Title": "Subscription",
            "Star.SubScreen.Status.Active": "Access until %@",
            "Star.SubScreen.Cancelled.Alert": "Subscription canceled",
            "Star.Transaction.Tos": "Review the [Terms](https://telegram.org/tos/stars)",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.set("heroImage", .string(heroPhoto ? "media:subscriptionPhoto" : "starSubscription:avatar"))
        runtime.set("heroPhoto", .bool(heroPhoto))
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "subscription"), snapshot)
        XCTAssertEqual(calls.sourceArguments, [[]])
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func images(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var images: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .image { images.append($0.style.image) } }
        return images
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime, id))
        runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
        _ = runtime.flush()
    }

    private func button(_ runtime: LoomRuntime, _ title: String, enabled: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string(title), "enabled": .bool(enabled)]), file: file, line: line)
    }

    func testActiveSubscriptionShowsDetailsAndCancelsOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        button(runtime, "Star.SubScreen.Action.Open")
        XCTAssertEqual(element(runtime, "peer")?.style.text, "Studio")
        var texts: [String] = []
        var media: [String] = []
        runtime.root.forEachDescendant {
            if $0.kind == .text { texts.append($0.style.text) }
            if $0.kind == .media { media.append($0.style.image) }
        }
        XCTAssertTrue(texts.contains("Monthly access"))
        XCTAssertTrue(texts.contains("Date 100"))
        XCTAssertTrue(texts.contains("Date 200"))
        XCTAssertTrue(texts.contains("Access until Tomorrow at 10:00"))
        XCTAssertTrue(calls.dateArguments.contains([.int(200), .bool(true)]))
        XCTAssertEqual(media, ["starSubscription:scene"])
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.actions, ["ui.done"])
        calls.actions.removeAll()
        try tap(runtime, "cancel")
        try tap(runtime, "cancel")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["stars.setSubscriptionCancelled:true", "ui.toast:Subscription canceled", "ui.done"])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        runtime.stopSources()
        XCTAssertTrue(calls.sourceStopped)
    }

    func testHeroShowsAvatarWithBadgeAndSubscriptionPrice() throws {
        let runtime = try screen(Calls())
        XCTAssertEqual(images(runtime), ["starSubscription:avatar", "icon.avatarStarBadgeLarge", "icon.glassClose", "peer:42"])
        XCTAssertNotNil(element(runtime, "heroAvatar"))
        XCTAssertNil(element(runtime, "heroPhoto"))
        let title = try XCTUnwrap(element(runtime, "heroTitle"))
        XCTAssertEqual(title.style.accessibilityLabel, "Subscription")
        XCTAssertEqual(title.style.accessibilityValue, .string("Studio, 250 / month"))
        let price = try XCTUnwrap(element(runtime, "heroPrice"))
        let text = LoomSpans.plainText(price.style.spans)
        XCTAssertTrue(text.contains("\u{1F921}"))
        XCTAssertTrue(text.hasSuffix("\u{2009}\u{2009}250 / month"))
    }

    func testHeroShowsRoundedPhotoWithoutBadge() throws {
        let runtime = try screen(Calls(), heroPhoto: true)
        XCTAssertEqual(images(runtime), ["media:subscriptionPhoto", "icon.glassClose", "peer:42"])
        XCTAssertNotNil(element(runtime, "heroPhoto"))
        XCTAssertNil(element(runtime, "heroAvatar"))
    }

    func testBotPeerAndTermsLinksHaveSeparateDestinations() throws {
        let calls = Calls()
        let runtime = try screen(calls, bot: true, title: .null, photo: .string("media:subscription"))
        button(runtime, "Star.SubScreen.Action.Bot")
        XCTAssertEqual(images(runtime), ["starSubscription:avatar", "icon.avatarStarBadgeLarge", "icon.glassClose", "peer:42"])
        let terms = try XCTUnwrap(element(runtime, "terms"))
        runtime.perform(action: try XCTUnwrap(terms.style.onLink), on: terms, arguments: [.string("https://telegram.org/tos/stars")])
        try tap(runtime, "peer")
        XCTAssertEqual(calls.actions, ["navigate.link:https://telegram.org/tos/stars", "stars.openSubscriptionChat", "ui.done"])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testPrimaryOpensOrRestoresTheExistingSubscription() throws {
        let scenarios: [(String, Bool, Bool, String, [String])] = [
            ("active", true, false, "Bot", []),
            ("active", false, false, "Open", []),
            ("active", false, true, "Join", ["stars.fulfilSubscription"]),
            ("cancelled", false, true, "Join", ["stars.fulfilSubscription"]),
            ("cancelled", false, false, "Renew", ["stars.setSubscriptionCancelled:false"]),
        ]
        for (status, bot, refulfil, title, update) in scenarios {
            let calls = Calls()
            let runtime = try screen(calls, status: status, bot: bot, refulfil: refulfil)
            button(runtime, "Star.SubScreen.Action." + title)
            if refulfil || status != "active" { XCTAssertNil(element(runtime, "cancel")) }
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertEqual(calls.actions, update + ["stars.openSubscriptionChat", "ui.closeModals:true"])
            XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        }
    }

    func testExpiredSubscriptionRenewsThroughTheInviteAndClosesLikeLegacy() throws {
        let calls = Calls()
        let runtime = try screen(calls, status: "expired", hasInvite: true)
        button(runtime, "Star.SubScreen.Action.Renew")
        XCTAssertNil(element(runtime, "cancel"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["renew", "ui.done"])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testExpiredSubscriptionWithoutAnInviteCannotRenew() throws {
        let calls = Calls()
        let runtime = try screen(calls, status: "expired")
        button(runtime, "Star.SubScreen.Action.Renew", enabled: false)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.actions.isEmpty)
        XCTAssertEqual(runtime.value(of: "finished"), .bool(false))
    }
}
