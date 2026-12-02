import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

final class GiftingFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the catalog of Premium options, Star gifts and owned collectibles for the recipient, with live filters and the birthday ordering: testLiveFiltersAndBirthdayOrdering",
        "selectFilter: the filter strip narrows the Star gifts: testLiveFiltersAndBirthdayOrdering",
        "giftPremium: a Premium card opens the Premium gift preview; the self title for gifting yourself: testPremiumCardsAndSelfTitle",
        "openPromo: the Stars and Premium promo links; executeLink for other links: testPremiumCardsAndSelfTitle (gifting.open stars, navigate.premium, navigate.link)",
        "openGift: checkCanSendStarGift first (unknown error, locked text), then limited Premium boarding, the gift preview, the auction lookup and its bid/preview/continue routes with the change-recipient confirmation, the marketplace for resale, the unavailable-gift transaction: testStarGiftLockAndRoutePrecedence, testAuctionRepliesAndRecipientConfirmation",
        "transfer: an owned collectible checks the Stars balance (top up), confirms, starts the transfer and closes immediately: testTransferBalanceConfirmationAndClose",
        "close: a recipient who rejects every gift type closes the catalog with a notice: testRecipientRejectingAllGiftsClosesCatalog",
    ]

    private final class Fixture {
        private(set) var runtime: LoomRuntime!
        var calls: [(String, [Value])] = []
        private var updateCatalog: ((Value) -> Void)?
        private var updatePremium: ((Value) -> Void)?
        private var confirmationEvent: String?

        init(selfGift: Bool = false) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gifting.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementSource("gifting.catalog") { [weak self] _, _, update in
                self?.updateCatalog = update
                return {}
            }
            libraries.implementSource("account.isPremium") { [weak self] _, _, update in
                self?.updatePremium = update
                return {}
            }
            for name in [
                "gifting.checkLock", "gifting.lookupAuction", "gifting.continueAuction", "gifting.open", "gifting.transfer",
                "navigate.premium", "navigate.link", "ui.done", "ui.toast", "ui.info",
            ] {
                libraries.implementAction(name) { [weak self] args, _ in self?.calls.append((name, args)) }
            }
            for name in ["gifting.confirmTransfer", "gifting.confirmRecipient"] {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append((name, args))
                    self?.confirmationEvent = args[0].text
                }
            }
            runtime = LoomRuntime(document: document, initialState: ["selfGift": .bool(selfGift)], lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            handle("appear")
        }

        func catalog(gifts: [Value] = [], owned: [Value] = [], products: [Value] = [], balance: Int = 100, resale: [Value] = [], noUnique: Bool = false, channel: Bool = false, rejectsAll: Bool = false) {
            updateCatalog?(.record([
                "ready": .bool(true), "peerName": .string("Alice"), "avatar": .string("peer:1"), "markdownName": .string("Alice"),
                "user": .bool(!channel), "channel": .bool(channel), "balance": .int(balance),
                "rejectsAll": .bool(rejectsAll), "noUnique": .bool(noUnique),
                "gifts": .list(gifts), "resale": .list(resale), "collectibles": .list(owned), "products": .list(products),
                "premiumIntro": .list([]), "starsIntro": .list([]),
            ]))
            _ = runtime.flush()
        }

        func premium(_ value: Bool) {
            updatePremium?(.bool(value))
            _ = runtime.flush()
        }

        func handle(_ event: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, args), event)
            _ = runtime.flush()
        }

        func accept() throws {
            let event = try XCTUnwrap(confirmationEvent)
            confirmationEvent = nil
            handle(event)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(elements.first { $0.style.id == id }, id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            _ = runtime.flush()
        }

        var selectedTab: Int? {
            elements.first { $0.style.id == "filterTabs" }.map { Int($0.style.value) }
        }

        func selectFilter(_ id: String) throws {
            let tabs = try XCTUnwrap(elements.first { $0.style.id == "filterTabs" })
            guard case let .list(options) = tabs.style.steps else { return XCTFail("steps") }
            let ids = options.compactMap { option -> String? in
                guard case let .record(fields) = option else { return nil }
                return fields["id"]?.asString
            }
            let index = try XCTUnwrap(ids.firstIndex(of: id), id)
            runtime.perform(action: try XCTUnwrap(tabs.style.onChange), on: tabs, arguments: [.int(index)])
            _ = runtime.flush()
        }

        var elements: [Element] {
            var result: [Element] = []
            func visit(_ element: Element) {
                result.append(element)
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return result
        }

        var giftIDs: [String] {
            elements.map(\.style.id).filter { $0.hasPrefix("gift.") }
        }

        func assertLast(_ name: String, _ args: [Value]? = nil, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(calls.last?.0, name, file: file, line: line)
            if let args { XCTAssertEqual(calls.last?.1, args, file: file, line: line) }
        }
    }

    private func card(_ key: String, _ fields: [String: Value] = [:]) -> Value {
        .record(["id": .string("gift." + key), "key": .string(key), "height": .int(154)].merging(fields) { _, new in new })
    }

    func testHeadingsAndTabsDrawAboveTheHero() throws {
        let selfGift = try Fixture(selfGift: true)
        selfGift.catalog(products: [card("premium.12")])
        XCTAssertEqual(selfGift.runtime.document.meta["headerContentInset"], .int(56))
        XCTAssertNil(selfGift.elements.first { $0.style.id == "premium-heading" })
        XCTAssertTrue(try XCTUnwrap(selfGift.elements.first { $0.style.id == "stars-heading" }).style.aboveNatives)
        XCTAssertNotNil(selfGift.elements.first { $0.style.id == "filterTabs" })

        let recipient = try Fixture()
        recipient.catalog(products: [card("premium.12")])
        for id in ["premium-heading", "stars-heading", "hero-avatar"] {
            XCTAssertTrue(try XCTUnwrap(recipient.elements.first { $0.style.id == id }).style.aboveNatives, id)
        }
        let avatar = try XCTUnwrap(recipient.elements.first { $0.style.image == "peer:1" })
        XCTAssertEqual(avatar.style.width, 100)
        XCTAssertEqual(avatar.style.height, 100)
        XCTAssertEqual(try XCTUnwrap(recipient.elements.first { $0.style.id == "hero" }).style.height, 70)
        let scene = try XCTUnwrap(recipient.elements.first { $0.style.image == "gifting:scene" })
        XCTAssertFalse(scene.style.aboveNatives)
        XCTAssertEqual(scene.parent?.style.accessibilityLabel, "Alice")
    }

    func testLiveFiltersAndBirthdayOrdering() throws {
        let fixture = try Fixture()
        XCTAssertTrue(fixture.giftIDs.isEmpty)
        let normal = card("normal", ["limited": .bool(true)])
        let resale = card("resale", ["resale": .bool(true), "limited": .bool(true)])
        let birthday = card("birthday", ["birthday": .bool(true)])
        let owned = card("owned")
        fixture.catalog(gifts: [birthday, resale], owned: [owned], resale: [resale])
        XCTAssertEqual(fixture.giftIDs, ["gift.birthday", "gift.resale"])
        XCTAssertEqual(fixture.selectedTab, 0)
        try fixture.selectFilter("resale")
        XCTAssertEqual(fixture.giftIDs, ["gift.resale"])
        XCTAssertEqual(fixture.selectedTab, 2)
        try fixture.selectFilter("mine")
        XCTAssertEqual(fixture.giftIDs, ["gift.owned"])
        XCTAssertEqual(fixture.selectedTab, 1)
        fixture.catalog(gifts: [normal, resale], owned: [owned], resale: [resale], noUnique: true)
        XCTAssertEqual(fixture.runtime.value(of: "filterId"), .string("all"))
        XCTAssertEqual(fixture.giftIDs, ["gift.normal", "gift.resale"])
        try fixture.selectFilter("resale")
        fixture.catalog(gifts: [normal])
        XCTAssertEqual(fixture.runtime.value(of: "filterId"), .string("all"))
        XCTAssertEqual(fixture.giftIDs, ["gift.normal"])
        XCTAssertTrue(fixture.calls.isEmpty)
    }

    func testPremiumCardsAndSelfTitle() throws {
        let product = card("premium.12", ["payment": .bool(true)])
        let fixture = try Fixture()
        fixture.catalog(products: [product])
        try fixture.tap("gift.premium.12")
        fixture.assertLast("gifting.open", [.string("premiumGift"), .string("premium.12")])
        fixture.handle("link", [.string("premium")])
        fixture.assertLast("navigate.premium", [])
        fixture.handle("link", [.string("stars")])
        fixture.assertLast("gifting.open", [.string("stars"), .string("")])
        fixture.handle("link", [.string("https://telegram.org")])
        fixture.assertLast("navigate.link", [.string("https://telegram.org")])
        let selfGift = try Fixture(selfGift: true)
        selfGift.catalog(products: [product])
        XCTAssertEqual(selfGift.runtime.value(of: "titleKey"), .string("Gift.Options.GiftSelf.Title"))
        XCTAssertTrue(selfGift.giftIDs.isEmpty)
    }

    func testStarGiftLockAndRoutePrecedence() throws {
        let fixture = try Fixture()
        fixture.catalog(gifts: [
            card("available"),
            card("limit", ["limitReached": .bool(true), "limit": .int(3), "premiumOnly": .bool(true)]),
            card("premium", ["premiumOnly": .bool(true)]),
            card("auction", ["auction": .bool(true)]),
            card("resale", ["limited": .bool(true), "resale": .bool(true), "unavailable": .bool(true), "limitReached": .bool(true)]),
            card("sold", ["limited": .bool(true), "unavailable": .bool(true)]),
        ])
        func check(_ id: String, status: String = "available") throws {
            try fixture.tap("gift." + id)
            fixture.assertLast("gifting.checkLock", [.string(id)])
            fixture.handle("lockChecked", [.string(id), .string(status)])
        }
        try check("available", status: "failed")
        fixture.assertLast("ui.info", [.string("UnknownError")])
        try check("available", status: "locked")
        fixture.assertLast("gifting.open", [.string("locked"), .string("available")])
        fixture.handle("lockChecked", [.string("premium"), .string("locked")])
        fixture.assertLast("gifting.open", [.string("locked"), .string("available")])
        try check("available")
        fixture.assertLast("gifting.open", [.string("preview"), .string("available")])
        try check("limit")
        fixture.assertLast("ui.toast")
        try check("premium")
        fixture.assertLast("gifting.open", [.string("limitedPremium"), .string("premium")])
        fixture.premium(true)
        try check("premium")
        fixture.assertLast("gifting.open", [.string("preview"), .string("premium")])
        try check("auction")
        fixture.assertLast("gifting.lookupAuction", [.string("auction")])
        try check("resale")
        fixture.assertLast("gifting.open", [.string("marketplace"), .string("resale")])
        try check("sold")
        fixture.assertLast("gifting.open", [.string("unavailable"), .string("sold")])
        fixture.catalog(gifts: [card("limited", ["limited": .bool(true)])], channel: true)
        try check("limited")
        fixture.assertLast("gifting.open", [.string("unavailable"), .string("limited")])
    }

    func testAuctionRepliesAndRecipientConfirmation() throws {
        let fixture = try Fixture()
        fixture.catalog(gifts: [card("auction", ["auction": .bool(true)])])
        try fixture.tap("gift.auction")
        fixture.handle("lockChecked", [.string("auction"), .string("available")])
        fixture.handle("auctionLoaded", [.string("auction"), .string("missing"), .string("")])
        fixture.assertLast("ui.toast", [.string("Auction.Error.NotExists")])
        fixture.handle("auctionLoaded", [.string("auction"), .string("active"), .string("")])
        fixture.assertLast("gifting.open", [.string("auctionBid"), .string("auction")])
        fixture.handle("auctionLoaded", [.string("auction"), .string("inactive"), .string("")])
        fixture.assertLast("gifting.open", [.string("auctionPreview"), .string("auction")])
        fixture.handle("auctionContinue", [.string("auction")])
        fixture.assertLast("gifting.continueAuction", [.string("auction")])
        fixture.handle("auctionLoaded", [.string("auction"), .string("changeRecipient"), .string("Bob")])
        fixture.assertLast("gifting.confirmRecipient", [.string("auctionConfirmed"), .string("auction"), .string("Star.Auction.ChangePeer.Title"), .string("Star.Auction.ChangePeer.Info"), .string("Star.Auction.ChangePeer.Ok")])
        XCTAssertEqual(fixture.runtime.value(of: "pendingAuction"), .string("auction"))
        try fixture.accept()
        fixture.assertLast("gifting.continueAuction", [.string("auction")])
        XCTAssertEqual(fixture.runtime.value(of: "pendingAuction"), .string(""))
    }

    func testTransferBalanceConfirmationAndClose() throws {
        let fixture = try Fixture()
        let paid = card("paid", ["name": .string("Card #1"), "cost": .int(150)])
        let free = card("free", ["name": .string("Card #2"), "cost": .null])
        fixture.catalog(owned: [paid, free])
        try fixture.selectFilter("mine")
        try fixture.tap("gift.paid")
        fixture.assertLast("gifting.open", [.string("topUp"), .string("paid")])
        fixture.catalog(owned: [paid, free], balance: 200)
        try fixture.tap("gift.paid")
        fixture.assertLast("gifting.confirmTransfer")
        XCTAssertEqual(fixture.calls.last?.1.prefix(2), [.string("transferConfirmed"), .string("paid")])
        try fixture.accept()
        XCTAssertEqual(fixture.calls.suffix(2).map(\.0), ["gifting.transfer", "ui.done"])
        XCTAssertEqual(fixture.calls.dropLast().last?.1, [.string("paid")])
        XCTAssertEqual(fixture.runtime.value(of: "pendingTransfer"), .string(""))
        let count = fixture.calls.count
        try fixture.tap("gift.free")
        XCTAssertEqual(fixture.calls.count, count)
        let freeTransfer = try Fixture()
        freeTransfer.catalog(owned: [free])
        try freeTransfer.selectFilter("mine")
        try freeTransfer.tap("gift.free")
        freeTransfer.assertLast("gifting.confirmTransfer")
        XCTAssertEqual(freeTransfer.calls.last?.1[3], .string("Gift.Transfer.Confirmation.TransferFree"))
        try freeTransfer.accept()
        XCTAssertEqual(freeTransfer.calls.suffix(2).map(\.0), ["gifting.transfer", "ui.done"])
    }

    func testRecipientRejectingAllGiftsClosesCatalog() throws {
        let fixture = try Fixture()
        fixture.catalog(gifts: [card("normal")], rejectsAll: true)
        XCTAssertEqual(fixture.calls.map(\.0), ["ui.done", "ui.toast"])
        XCTAssertTrue(fixture.giftIDs.isEmpty)
    }

    func testConfirmationBodiesAndActions() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gifting.confirm.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var results: [[Value]] = []
        libraries.implementAction("ui.done") { args, _ in results.append(args) }

        func find(_ id: String, in runtime: LoomRuntime) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return result
        }

        let transfer = LoomRuntime(document: document, initialState: [
            "width": 340, "info": "Transfer this gift?", "confirmTitle": "Transfer", "cancelTitle": "Cancel",
            "transfer": ["header": ["title": "Confirm Transfer", "label": "Gift #1, Alice", "avatar": "peer:1", "backdrop": "", "sticker": ""],
                         "rows": [["id": "model", "left": "Model", "value": "Calendar", "valueWidth": 54, "height": 40, "badge": ""]], "leftWidth": 60],
        ], lazy: false, libraries: libraries, trust: .app)
        let layout = LayoutEngine(measurer: TextSystem(theme: .light))
        layout.layout(transfer.root, in: CGSize(width: 340, height: 300))
        let transferHeader = try XCTUnwrap(find("header", in: transfer))
        XCTAssertEqual(transferHeader.style.accessibilityLabel, "Confirm Transfer")
        XCTAssertEqual(transferHeader.frame.height, 120)
        XCTAssertEqual(find("attribute.model", in: transfer)?.frame.height, 40)
        XCTAssertTrue(transfer.handle("key", [.string("return")]))
        XCTAssertTrue(transfer.handle("primary"))
        XCTAssertEqual(results, [[.bool(true)]])

        let auction = LoomRuntime(document: document, initialState: [
            "info": "Change recipient?", "confirmTitle": "Change", "cancelTitle": "Cancel",
            "recipients": ["from": "peer:2", "to": "peer:1", "label": "Bob → Alice"],
        ], lazy: false, libraries: libraries, trust: .app)
        layout.layout(auction.root, in: CGSize(width: 280, height: 300))
        let auctionHeader = try XCTUnwrap(find("header", in: auction))
        XCTAssertEqual(auctionHeader.style.accessibilityLabel, "Bob → Alice")
        XCTAssertEqual(auctionHeader.frame.height, 55)
        XCTAssertNil(find("attributes", in: auction))
        let cancel = try XCTUnwrap(find("secondary", in: auction))
        auction.perform(action: try XCTUnwrap(cancel.style.onTap), on: cancel)
        XCTAssertEqual(results, [[.bool(true)], []])
    }

    func testConfirmationButtonsUseExactNativeFrames() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gifting.confirm.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let layout = LayoutEngine(measurer: TextSystem(theme: .light))
        let cases: [(width: Int, confirm: Int, cancel: Int, primary: CGRect, secondary: CGRect)] = [
            (260, 68, 63, CGRect(x: 135, y: 0, width: 105, height: 40), CGRect(x: 20, y: 0, width: 105, height: 40)),
            (299, 124, 85, CGRect(x: 154, y: 0, width: 124, height: 40), CGRect(x: 20, y: 0, width: 124, height: 40)),
            (340, 242, 63, CGRect(x: 78, y: 0, width: 242, height: 40), CGRect(x: 20, y: 0, width: 48, height: 40)),
            (310, 233, 61, CGRect(x: 57, y: 0, width: 233, height: 40), CGRect(x: 20, y: 0, width: 27, height: 40)),
            (330, 264, 61, CGRect(x: 46, y: 0, width: 264, height: 40), CGRect(x: 20, y: 0, width: 16, height: 40)),
            (366, 68, 188, CGRect(x: 208, y: 0, width: 128, height: 40), CGRect(x: 20, y: 0, width: 188, height: 40)),
            (340, 420, 63, CGRect(x: -100, y: 0, width: 420, height: 40), CGRect(x: -110, y: 0, width: 130, height: 40)),
        ]
        for item in cases {
            let runtime = LoomRuntime(document: document, initialState: [
                "width": .int(item.width), "confirmTitle": "Confirm", "cancelTitle": "Cancel",
                "confirmFitWidth": .int(item.confirm), "cancelFitWidth": .int(item.cancel),
            ], lazy: false, libraries: libraries, trust: .app)
            layout.layout(runtime.root, in: CGSize(width: item.width, height: 300))
            var buttons: [String: Element] = [:]
            runtime.root.forEachDescendant { element in
                if element.style.id == "primary" || element.style.id == "secondary" {
                    buttons[element.style.id] = element
                }
            }
            let primary = try XCTUnwrap(buttons["primary"])
            let secondary = try XCTUnwrap(buttons["secondary"])
            XCTAssertEqual(primary.frame, item.primary, "Primary at modal width \(item.width)")
            XCTAssertEqual(secondary.frame, item.secondary, "Secondary at modal width \(item.width)")
        }
    }

    func testConfirmationOverlapKeepsCancelInFrontWithoutChangingAccessibilityOrder() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gifting.confirm.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let frame = CGRect(x: 0, y: 0, width: 340, height: 260)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        var defaultDocument = document
        defaultDocument.meta["hitTestDepthContainer"] = nil
        let view = LoomView(document: defaultDocument, context: context, initialState: [
            "width": 340, "confirmTitle": "Transfer", "cancelTitle": "Cancel",
            "confirmFitWidth": 326, "cancelFitWidth": 69,
        ], frame: frame, trust: .app)
        window.contentView = view
        defer { window.contentView = nil }
        view.shapesOffMain = false
        view.updateNow()

        let left = try XCTUnwrap(view.element(withId: "secondary"))
        let right = try XCTUnwrap(view.element(withId: "primary"))
        let overlap = view.absoluteFrame(left).intersection(view.absoluteFrame(right))
        XCTAssertFalse(overlap.isEmpty)
        let point = CGPoint(x: 10, y: overlap.midY)
        XCTAssertEqual(view.interactiveElement(at: point)?.style.id, "primary")

        view.update(context: context, document: document)
        view.updateNow()
        XCTAssertEqual(view.interactiveElement(at: point)?.style.id, "secondary")
        let screenPoint = window.convertPoint(toScreen: view.convert(point, to: nil))
        XCTAssertEqual((view.accessibilityHitTest(screenPoint) as? NSAccessibilityProtocol)?.accessibilityLabel(), "Cancel")
        let buttons = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
            .filter { $0.accessibilityRole() == .button }
        XCTAssertEqual(buttons.map { $0.accessibilityLabel() }, ["Cancel", "Transfer"])

        view.update(context: context, document: defaultDocument)
        view.updateNow()
        XCTAssertEqual(view.interactiveElement(at: point)?.style.id, "primary")

        let opened = LoomView(document: document, context: context, initialState: [
            "width": 340, "confirmTitle": "Transfer", "cancelTitle": "Cancel",
            "confirmFitWidth": 326, "cancelFitWidth": 69,
        ], frame: frame, trust: .app)
        window.contentView = opened
        opened.shapesOffMain = false
        opened.updateNow()
        XCTAssertEqual(opened.interactiveElement(at: point)?.style.id, "secondary")
        opened.trust = .user
        XCTAssertEqual(opened.interactiveElement(at: point)?.style.id, "primary")
        opened.trust = .app
        XCTAssertEqual(opened.interactiveElement(at: point)?.style.id, "secondary")
    }
}
