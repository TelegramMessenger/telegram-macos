// Legacy behaviour (PreviewStarGiftController), each asserted below:
// 1. The title is Send a Gift, or Buy a Gift when the recipient is the account itself; the modal is 340 pt wide with a close button and gifts.preview analytics (star gift; limited/self buy).
// 2. Hide My Name toggles the anonymous flag sent with the gift; it starts on for a gift to oneself (the library's initial state) (star gift; limited/self buy).
// 3. Make Unique toggles includeUpgrade and adds the upgrade price to the button total; its Learn More link opens the upgrade preview (star gift).
// 4. The message field drops leading newlines and collapses three or more newlines to two; the emoji button opens the emoji picker and appends the picked emoji, with a customEmoji entity for a custom one, within the length limit (star gift).
// 5. A recipient who charges for messages hides the message field and the emoji button (paid messages).
// 6. Available for Resale opens the resale marketplace; the released-by pill opens the author menu (limited/self buy).
// 7. Limited gifts without the Premium requirement and outside auctions show the header count button (1x, 2x, 3x, 4x, 5x, 10x, current one checked); picking one updates the button icon and the button title with count and total; other gifts hide it (star gift; limited/self buy).
// 8. The primary button and Return in the message field do nothing until the Stars balance is known (balance unloaded).
// 9. A star gift with too few Stars opens Buy Stars for one gift's price (legacy passes the price without the count); otherwise it sends count gifts with hideName, includeUpgrade, text and entities, then closes all modals, or shows Unknown error on failure (star gift; insufficient balance; limited/self buy).
// 10. Auction gifts show Place a Bid with the next round countdown; Learn more opens the auction rules; the primary opens the bid sheet with hideName and the message and closes the preview, or stays when the auction context is missing; a finished auction closes the preview (auction).
// 11. Premium gifts show the price on the button and the draft message in the card; the primary buys through the App Store or checkout and closes on success, or shows the error text for each failure (premium).
// 12. Pay with Stars switches the button to the Stars price; the balance link opens Buy Stars; with too few Stars the primary opens Buy Stars for the price; otherwise it asks for confirmation, then buys with Stars and closes all modals on success, or shows the error text for each failure code (premium).
import XCTest
import Foundation
@testable import LoomCore
@testable import LoomCompiler
import LoomTelegram

final class PreviewStarGiftFlowTests: XCTestCase {
    private static let strings: [String: String] = [
        "StarGift.Preview.Title": "Send a Gift",
        "StarGift.Preview.Title.Buy": "Buy a Gift",
        "StarGift.Preview.WishPlaceholder": "Add Message...",
        "Stars.GiftPreview.Customize": "CUSTOMIZE YOUR GIFT",
        "Stars.GiftPreview.MessagePlaceholder": "Enter Message",
        "Stars.GiftPreview.Display": "Add this gift to your profile or convert it to %@",
        "Stars.GiftPreview.Channel.Display": "Add this gift to your channel's profile or convert it to %@",
        "Stars.GiftPreview.HideMyName": "Hide My Name",
        "Stars.GiftPreview.HideMyName.Info": "Hide my name and message from visitors to %1$@'s profile. %2$@ will still see your name and message.",
        "Gift.SendSelf.HideMyName.Info": "Hide my name and message from visitors to my profile.",
        "Stars.GiftPreview.Send": "Send a Gift for %@",
        "Stars.GiftPreview.Buy": "Buy a Gift for %@",
        "Stars.GiftPreview.BuyMulti_other": "Buy %d Gifts for %@",
        "Stars.GiftPreview.SendMulti_other": "Send %d Gifts for %@",
        "Star.Gift.Preview.AvailableForResale": "Available for Resale",
        "Star.Gift.Preview.PlaceBid": "Place a Bid",
        "Star.Gift.Preview.NextDropIn": "next round in %@",
        "StarsGift.Preview.Limited.Text": "This gift is limited and available only for **Telegram Premium** Users. You can send it **%d** more times.",
        "Gifting.StarGift.Limited": "Limited",
        "Star.List.Item.Count_other": "%d Stars",
        "Star.Transaction.Availability.Of": "%1$d of %2$@",
        "Star.Transaction.Released.By": "released by @%@",
        "Chat.Service.Gift.View": "View",
        "Chat.Service.StarGift.From": "Gift from %@",
        "Chat.Service.PremiumGift.Sent": "%1$@ sent you a gift for %2$@",
        "Chat.Service.PremiumGift.Sent.Channel": "%1$@ sent a gift to %2$@ for %3$@",
        "Notification.StarGift.Self.Title": "Saved Gift",
        "Notification.StarsGift.Self.Bought": "You bought a gift for %@",
        "Notification.StarsGift.Subtitle.Self": "You can add this gift to your profile or turn it into a unique transferable collectible.",
        "Gift.Upgrade.Upgrade": "Upgrade",
        "Gift.Send.Upgrade": "Make Unique for %@",
        "Gift.Send.Upgrade.Info": "Enable this to let %1$@ turn your gift into a unique collectible. [Learn More >]()",
        "Gift.Premium.Header": "%@ Premium",
        "Gift.Premium.Text": "Subscription for exclusive Telegram features",
        "Gift.Premium.PreviewInfo": "Only %@ will see your message.",
        "Gift.Premium.PayWith": "Pay with %@",
        "Gift.Premium.YourBalance": "Your balance is %@. [Get More Stars >]()",
        "Gifting.PremWithStars.Confirm.Title": "Send a Gift",
        "Gifting.PremWithStars.Confirm.Info": "Are you sure you want to gift **Telegram Premium** to **%1$@** for **%2$@**?",
        "Star.Auction.SendPreview.Left_other": "%d left",
        "Star.Auction.SendPreview.Sold_other": "%d sold",
        "Star.Auction.Preview.GiftsDroppedInfo_other": "%1$d gifts are dropped at varying intervals to the %2$@ by bid amount.",
        "Star.Auction.Preview.TopBidders_other": "top %d bidders",
        "Star.Auction.PreviewSend.LearnMore": "Learn more >",
        "Payments.Invoice.NotExists": "Invoice does not exist.",
        "Checkout.ErrorInvoiceAlreadyPaid": "Invoice already paid.",
        "UnknownError": "Unknown error.",
        "Checkout.ErrorPaymentFailed": "Payment failed.",
        "Checkout.ErrorPrecheckoutFailed": "Precheckout failed.",
        "Gift.SoldOut.Error": "Gift sold out.",
        "Gift.Send.Disallow.Error": "Disallowed gift.",
        "Gift.Options.Gift.BuyLimitReached": "Buy limit reached.",
        "Premium.Purchase.ErrorUnknown": "Purchase unknown error.",
        "Premium.Purchase.ErrorNetwork": "Network error.",
        "Premium.Purchase.ErrorNotAllowed": "Not allowed.",
        "Premium.Purchase.ErrorCantMakePayments": "Cannot make payments.",
        "Premium.Boarding.AppStore.Cancelled": "Cancelled.",
        "VoiceOver.Common.Emoji": "Emoji",
        "Modal.OK": "OK",
    ]

    private func compiled() throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gift.preview.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let bytes = try LoomCompiler.compile(
            source,
            prelude: LoomPrelude.telegram,
            libraries: LoomTelegramLibraries.registry(),
            trust: .app
        ).encoded()
        return try Document(data: bytes)
    }

    private func defaultLive(_ overrides: [String: Value] = [:]) -> Value {
        var r: [String: Value] = [
            "kind": .string("starGift"),
            "isSelf": .bool(false),
            "isChannel": .bool(false),
            "peerTitle": .string("Alex Mercer"),
            "peerCompactTitle": .string("Alex"),
            "myName": .string("Sam"),
            "myAvatar": .string("peer:100"),
            "giftStars": .int(100),
            "convertStars": .int(85),
            "upgradeStars": .int(25),
            "limited": .bool(false),
            "remains": .int(0),
            "total": .int(0),
            "limitedLabels": .null,
            "availabilityValue": .string(""),
            "remainingBadge": .null,
            "hasResale": .bool(false),
            "resaleCount": .int(0),
            "canMultiBuy": .bool(false),
            "perUserRemains": .null,
            "hasRibbon": .bool(false),
            "ribbonArt": .string(""),
            "ribbonText": .string(""),
            "ribbonGlass": .bool(false),
            "ribbonSpoken": .string(""),
            "canComment": .bool(true),
            "maxTextLength": .int(200),
            "hasAuthor": .bool(false),
            "authorUsername": .string(""),
            "isAuction": .bool(false),
            "auctionFinished": .bool(false),
            "auctionOngoing": .bool(false),
            "auctionGiftsLeft": .int(0),
            "auctionTotalGifts": .int(0),
            "auctionDropSize": .int(0),
            "auctionDropsLeft": .int(0),
            "auctionNextDropDate": .int(0),
            "timeDifference": .int(0),
            "premiumPeriod": .string(""),
            "premiumPrice": .string(""),
            "premiumStarAmount": .null,
            "premiumStarOptionAmount": .null,
            "hasBalance": .bool(true),
            "starsBalance": .int(500),
            "starsBalanceText": .string("500"),
            "showButtonStars": .bool(false),
            "viewButton": .record([
                "width": .double(69),
                "height": .double(16),
                "spans": .list([.record(["text": .string("View")])])
            ]),
            "upgradeButton": .record([
                "width": .double(92),
                "height": .double(16),
                "spans": .list([.record(["text": .string("Upgrade")])])
            ]),
            "reduceMotion": .bool(true),
            "isDark": .bool(false),
            "serviceTextColor": .string("#ffffffff"),
            "serviceBlurTint": .string("#00000040"),
            "buttonTint": .string("#0000001f"),
            "barTrackColor": .string("#e4e4e4ff"),
            "appearanceRev": .int(1),
            "emojiIcon": .string("giftPreviewEmojiIcon:1"),
        ]
        for (k, v) in overrides { r[k] = v }
        return .record(r)
    }

    private final class Harness {
        var calls: [String] = []
        var publishLive: ((Value) -> Void)?
        var publishNow: ((Int) -> Void)?
        var lastConfirmEvent: String?
        var sendReply: String? = "done"
        var auctionBidOpened = true
        var premStarsReply: (String, String)? = ("done", "")
        var premReply: (String, String)? = ("done", "")
        var initialLive: Value
        var initialNow: Int

        init(live: Value, now: Int = 1000) {
            self.initialLive = live
            self.initialNow = now
        }

        func makeRuntime(document: Document, state: [String: Value] = [:]) -> LoomRuntime {
            let libs = LoomTelegramLibraries.registry()

            libs.implementSource("giftPreview.state") { [weak self] _, _, update in
                self?.publishLive = update
                if let initial = self?.initialLive { update(initial) }
                return {}
            }
            libs.implementSource("time.now") { [weak self] args, _, update in
                let running = args.count > 1 ? args[1].isTruthy : true
                self?.calls.append("time.now:\(running)")
                self?.publishNow = { update(.int($0)) }
                if let n = self?.initialNow { update(.int(n)) }
                return {}
            }
            libs.implement("giftPreview.filterMessage") { args in
                var text = args[0].text
                while text.contains("\n\n\n") {
                    text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
                }
                while text.hasPrefix("\n") {
                    text.removeFirst()
                }
                return .record(["text": .string(text), "entities": args[1]])
            }
            libs.implement("giftPreview.appendEmoji") { [weak self] args in
                self?.calls.append("appendEmoji:limit=\(args[4].asInt ?? -1)")
                let text = args[0].text
                let emoji = args[2].text
                let fileId = args[3].asString
                let limit = args[4].asInt ?? 0
                if limit > 0, text.utf16.count + emoji.utf16.count > limit {
                    return .record(["text": .string(text), "entities": args[1]])
                }
                var list: [Value] = []
                if case let .list(existing) = args[1] { list = existing }
                if let fileId, !fileId.isEmpty {
                    list.append(.record([
                        "type": .string("customEmoji"),
                        "offset": .int(text.utf16.count),
                        "length": .int(emoji.utf16.count),
                        "text": .string(emoji),
                        "fileId": .string(fileId),
                    ]))
                }
                return .record(["text": .string(text + emoji), "entities": .list(list)])
            }
            libs.implement("giftPreview.wishPreview") { args in
                let shown = args[0].text.isEmpty ? args[2].text : args[0].text
                return .record([
                    "spans": .list([.record(["text": .string(shown), "size": .double(13), "weight": .string("regular"), "color": args[3]])]),
                    "textWidth": .double(120),
                    "textHeight": .double(16),
                    "accessibility": .string(shown),
                    "bubbleWidth": .double(140),
                    "bubbleHeight": .double(36),
                ])
            }
            libs.implement("giftPreview.premiumDraftSpans") { args in
                .list([.record(["text": args[0], "size": .double(13), "weight": .string("regular"), "color": args[2]])])
            }
            libs.implement("giftPreview.upgradeInfoSpans") { args in
                .list([
                    .record(["text": .string("Upgrade for \(args[0].text) "), "size": .double(11.5), "weight": .string("regular"), "color": .string("#888888ff")]),
                    .record(["text": .string("Learn More >"), "size": .double(11.5), "weight": .string("regular"), "color": .string("#007affff"), "link": .string("previewUpgrade")]),
                ])
            }
            libs.implement("giftPreview.auctionDroppedSpans") { args in
                .list([
                    .record(["text": .string("\(args[0].asInt ?? 0) dropped to top \(args[1].asInt ?? 0) "), "size": .double(11.5), "weight": .string("regular"), "color": .string("#888888ff")]),
                    .record(["text": .string("Learn more >"), "size": .double(11.5), "weight": .string("regular"), "color": .string("#007affff"), "link": .string("auctionInfo")]),
                ])
            }
            libs.implement("giftPreview.balanceSpans") { args in
                .list([
                    .record(["text": .string("Balance \(args[0].text) "), "size": .double(13), "weight": .string("regular"), "color": .string("#888888ff")]),
                    .record(["text": .string("Get More Stars >"), "size": .double(13), "weight": .string("regular"), "color": .string("#007affff"), "link": .string("buyStars")]),
                ])
            }
            libs.implement("giftPreview.badgeShape") { args in
                .record([
                    "d": .string("M0 0 L1 1"),
                    "x": .double(0),
                    "y": .double(-9),
                    "width": .double(args[0].asDouble ?? 0),
                    "height": .double(41),
                ])
            }
            libs.implement("giftPreview.formatTimer") { args in
                let s = max(0, args[0].asInt ?? 0)
                return .string(String(format: "%02d:%02d", s / 60, s % 60))
            }
            libs.implementAction("giftPreview.openMarketplace") { [weak self] _, _ in
                self?.calls.append("openMarketplace")
            }
            libs.implementAction("giftPreview.previewUpgrade") { [weak self] _, _ in
                self?.calls.append("previewUpgrade")
            }
            libs.implementAction("giftPreview.showAuctionInfo") { [weak self] _, _ in
                self?.calls.append("showAuctionInfo")
            }
            libs.implementAction("giftPreview.buyStars") { [weak self] args, _ in
                let amount = args.first?.asInt.map(String.init) ?? "nil"
                self?.calls.append("buyStars:\(amount)")
            }
            libs.implementAction("giftPreview.openAuthorMenu") { [weak self] args, _ in
                self?.calls.append("openAuthorMenu:\(args.first?.text ?? "")")
            }
            libs.implementAction("giftPreview.pickEmoji") { [weak self] args, _ in
                self?.calls.append("pickEmoji:\(args[1].text)")
            }
            libs.implementAction("giftPreview.openAuctionBid") { [weak self] args, call in
                self?.calls.append("openAuctionBid:\(args[1].isTruthy):\(args[2].text)")
                if let opened = self?.auctionBidOpened {
                    call.send(args[0].text, [.bool(opened)])
                }
            }
            libs.implementAction("giftPreview.sendStarGift") { [weak self] args, call in
                self?.calls.append("sendStarGift:hide=\(args[1].isTruthy):upg=\(args[2].isTruthy):qty=\(args[3].asInt ?? 0):text=\(args[4].text)")
                if let reply = self?.sendReply {
                    call.send(args[0].text, [.string(reply)])
                }
            }
            libs.implementAction("giftPreview.buyPremiumWithStars") { [weak self] args, call in
                self?.calls.append("buyPremiumWithStars:\(args[1].text)")
                if let reply = self?.premStarsReply {
                    call.send(args[0].text, [.string(reply.0), .string(reply.1)])
                }
            }
            libs.implementAction("giftPreview.buyPremium") { [weak self] args, call in
                self?.calls.append("buyPremium:\(args[1].text)")
                if let reply = self?.premReply {
                    call.send(args[0].text, [.string(reply.0), .string(reply.1)])
                }
            }
            libs.implementAction("ui.done") { [weak self] _, _ in
                self?.calls.append("ui.done")
            }
            libs.implementAction("ui.closeModals") { [weak self] _, _ in
                self?.calls.append("ui.closeModals")
            }
            libs.implementAction("ui.info") { [weak self] args, _ in
                self?.calls.append("ui.info:\(args[0].text)")
            }
            libs.implementAction("ui.toast") { [weak self] args, _ in
                self?.calls.append("ui.toast:\(args[0].text)")
            }
            libs.implementAction("ui.confirm") { [weak self] args, _ in
                self?.lastConfirmEvent = args[0].text
                self?.calls.append("ui.confirm:\(args[1].text)|\(args[2].text)")
            }
            libs.implementAction("ui.menu") { [weak self] args, _ in
                var checked: [String] = []
                if case let .list(items) = args[1] {
                    for item in items where item.asRecord?["checked"]?.isTruthy == true {
                        checked.append(item.asRecord?["title"]?.asString ?? "")
                    }
                }
                self?.calls.append("ui.menu:\(args[0].text):\(checked.joined(separator: ","))")
            }

            let env = DefaultEnvironment(strings: PreviewStarGiftFlowTests.strings)
            let rt = LoomRuntime(document: document, environment: env, initialState: state, libraries: libs, trust: .app)
            rt.activateSources()
            _ = rt.flush()
            return rt
        }
    }

    private func drain() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func visit(_ e: Element) -> Element? {
            if e.style.id == id { return e }
            return e.children.lazy.compactMap(visit).first
        }
        return visit(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        _ = runtime.flush()
    }

    private func triggerLink(_ runtime: LoomRuntime, _ id: String, url: String) throws {
        let el = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onLink, id), on: el, arguments: [.string(url)])
        _ = runtime.flush()
    }

    private func allTexts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        func visit(_ e: Element) {
            if !e.style.text.isEmpty { result.append(e.style.text) }
            let spanText = LoomSpans.plainText(e.style.spans)
            if !spanText.isEmpty { result.append(spanText) }
            for child in e.children { visit(child) }
        }
        visit(runtime.root)
        return result
    }

    func testStarGiftTogglesMessageEmojiAndSend() throws {
        let doc = try compiled()
        XCTAssertEqual(doc.title, "StarGift.Preview.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["width"], .int(340))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["analytics"], .string("gifts.preview"))

        let h = Harness(live: defaultLive())
        let rt = h.makeRuntime(document: doc)

        XCTAssertEqual(rt.value(of: "titleKey")?.asString, "StarGift.Preview.Title")
        XCTAssertEqual(rt.value(of: "button")?.asRecord?["title"]?.asString, "Send a Gift for 100 Stars")
        XCTAssertTrue(h.calls.contains("time.now:false"))
        XCTAssertEqual(doc.meta["rightButton"], .string("countButton"))
        XCTAssertEqual(rt.value(of: "countButton")?.asRecord?["hidden"]?.isTruthy, true)
        XCTAssertTrue(rt.handle("rightButton"))
        XCTAssertFalse(h.calls.contains { $0.hasPrefix("ui.menu") })

        try tap(rt, "upgrade")
        XCTAssertEqual(rt.value(of: "includeUpgrade")?.isTruthy, true)
        XCTAssertEqual(rt.value(of: "button")?.asRecord?["title"]?.asString, "Send a Gift for 125 Stars")

        try tap(rt, "anonymous")
        XCTAssertEqual(rt.value(of: "anonymous")?.isTruthy, true)

        try triggerLink(rt, "upgradeInfo", url: "previewUpgrade")
        XCTAssertTrue(h.calls.contains("previewUpgrade"))

        XCTAssertTrue(rt.handle("input", [.string("message"), .string("\n\nHello\n\n\nWorld"), .list([])]))
        XCTAssertEqual(rt.value(of: "messageText")?.asString, "Hello\n\nWorld")
        _ = rt.flush()
        var wishCaption: Element?
        rt.root.forEachDescendant { element in
            if element.kind == .text, element.style.accessibilityValue == .string("Hello\n\nWorld") {
                wishCaption = element
            }
        }
        XCTAssertEqual(wishCaption?.style.accessibilityRole, "staticTextValue")
        XCTAssertEqual(wishCaption?.style.disabled, false)

        try tap(rt, "emojiButton")
        XCTAssertTrue(h.calls.contains("pickEmoji:emojiButton"))
        XCTAssertTrue(rt.handle("emojiPicked", [.string("🎉"), .string("987654")]))
        XCTAssertTrue(h.calls.contains("appendEmoji:limit=200"))
        XCTAssertEqual(rt.value(of: "messageText")?.asString, "Hello\n\nWorld🎉")
        if case let .list(ents)? = rt.value(of: "messageEntities") {
            XCTAssertEqual(ents.count, 1)
            XCTAssertEqual(ents[0].asRecord?["fileId"]?.asString, "987654")
        } else {
            XCTFail("expected customEmoji entity")
        }

        XCTAssertTrue(allTexts(rt).contains("Upgrade"))

        XCTAssertTrue(rt.handle("primary"))
        drain()
        XCTAssertTrue(h.calls.contains("sendStarGift:hide=true:upg=true:qty=1:text=Hello\n\nWorld🎉"))
        XCTAssertTrue(h.calls.contains("ui.closeModals"))
    }

    func testStarGiftInsufficientBalanceErrorAndSubmit() throws {
        let doc = try compiled()
        let h = Harness(live: defaultLive(["starsBalance": .int(50), "upgradeStars": .int(25)]))
        let rt = h.makeRuntime(document: doc)

        XCTAssertTrue(rt.handle("submit", [.string("message")]))
        XCTAssertTrue(h.calls.contains("buyStars:100"))

        h.publishLive?(defaultLive(["starsBalance": .int(500), "upgradeStars": .int(25)]))
        _ = rt.flush()
        h.sendReply = "error"
        XCTAssertTrue(rt.handle("primary"))
        drain()
        XCTAssertTrue(h.calls.contains("ui.info:Unknown error."))
    }

    func testLimitedGiftBadgePublishesOnePassiveAvailabilityGroup() throws {
        let doc = try compiled()
        func inventory(remains: Int, width: Double) -> Value {
            defaultLive([
                "limited": .bool(true),
                "remains": .int(remains),
                "total": .int(1000),
                "limitedLabels": .record([
                    "left": .record(["width": .double(45), "height": .double(19), "spans": .list([.record(["text": .string("Limited")])])]),
                    "right": .record(["width": .double(35), "height": .double(19), "spans": .list([.record(["text": .string("1 000")])])])
                ]),
                "availabilityValue": .string("\(remains) of 1K"),
                "remainingBadge": .record([
                    "width": .double(width),
                    "spans": .list([.record(["text": .string(String(remains))])])
                ])
            ])
        }

        let h = Harness(live: inventory(remains: 420, width: 59))
        let rt = h.makeRuntime(document: doc)
        let initialCalls = h.calls
        func elements(in element: Element, where match: (Element) -> Bool) -> [Element] {
            (match(element) ? [element] : []) + element.children.flatMap { elements(in: $0, where: match) }
        }
        func widths(_ height: Double, in element: Element) -> [Double] {
            elements(in: element, where: { $0.style.height == CGFloat(height) && $0.style.pathData.isEmpty }).map { Double($0.style.width ?? 0) }
        }

        for (remaining, width) in [(420, 59.0), (999, 61.0), (1, 41.0), (0, 42.0)] {
            h.publishLive?(inventory(remains: remaining, width: width))
            let row = try XCTUnwrap(find(rt, "limit"))
            XCTAssertEqual(row.style.accessibilityRole, "group")
            XCTAssertEqual(row.style.accessibilityLabel, "Limited")
            XCTAssertEqual(row.style.accessibilityValue.asString, "\(remaining) of 1K")
            XCTAssertEqual(row.style.width, 340)
            XCTAssertNil(row.style.onTap)
            let shapes = elements(in: row, where: { !$0.style.pathData.isEmpty })
            XCTAssertEqual(shapes.count, 1)
            XCTAssertEqual(shapes.first?.style.width, CGFloat(width))
            XCTAssertEqual(shapes.first?.style.height, 41)
            XCTAssertNil(shapes.first?.style.onTap)
            let pixels = Double(remaining) / 1000 * 300
            let bars = widths(30, in: row)
            XCTAssertTrue(bars.contains(300))
            XCTAssertTrue(bars.contains { abs($0 - pixels) < 0.000_001 })
            let labelWidths = widths(19, in: row)
            XCTAssertTrue(labelWidths.contains { abs($0 - max(0, min(45, pixels - 10))) < 0.000_001 })
            XCTAssertTrue(labelWidths.contains { abs($0 - max(0, min(35, pixels - 255))) < 0.000_001 })
            XCTAssertTrue(allTexts(rt).contains(String(remaining)))
        }

        rt.set("width", .double(341))
        XCTAssertEqual(find(rt, "limit")?.style.width, 341)
        let resized = try XCTUnwrap(find(rt, "limit"))
        XCTAssertTrue(widths(30, in: resized).contains(301))
        h.publishLive?(defaultLive([
            "isAuction": .bool(true), "auctionOngoing": .bool(true), "auctionDropSize": .int(25),
            "auctionDropsLeft": .int(3), "auctionGiftsLeft": .int(75), "auctionTotalGifts": .int(100)
        ]))
        XCTAssertNil(find(rt, "limit"))
        _ = try XCTUnwrap(find(rt, "auctionLimit"))
        XCTAssertTrue(allTexts(rt).contains("75 left"))
        XCTAssertTrue(allTexts(rt).contains("25 sold"))
        XCTAssertEqual(h.calls, initialCalls + ["time.now:true"])
    }

    func testLimitedGiftResaleMultiBuyAuthorAndSelfBuy() throws {
        let doc = try compiled()
        let h = Harness(live: defaultLive([
            "isSelf": .bool(true),
            "upgradeStars": .null,
            "limited": .bool(true),
            "remains": .int(420),
            "total": .int(1000),
            "totalText": .string("1 000"),
            "availabilityValue": .string("420 of 1K"),
            "remainingBadge": .record([
                "width": .double(59),
                "spans": .list([.record(["text": .string("420")])])
            ]),
            "hasResale": .bool(true),
            "resaleCount": .int(12),
            "canMultiBuy": .bool(true),
            "perUserRemains": .int(3),
            "hasRibbon": .bool(true),
            "ribbonArt": .string("giftPreviewRibbon:light:0"),
            "ribbonText": .string("giftPreviewLettering:1000"),
            "hasAuthor": .bool(true),
            "authorUsername": .string("durov"),
        ]))
        let rt = h.makeRuntime(document: doc, state: ["anonymous": .bool(true)])

        XCTAssertEqual(rt.value(of: "titleKey")?.asString, "StarGift.Preview.Title.Buy")
        XCTAssertEqual(rt.value(of: "button")?.asRecord?["title"]?.asString, "Buy a Gift for 100 Stars")

        XCTAssertNotNil(find(rt, "limit"))
        XCTAssertNil(find(rt, "upgrade"))
        try tap(rt, "resale")
        XCTAssertTrue(h.calls.contains("openMarketplace"))

        try tap(rt, "author")
        XCTAssertTrue(h.calls.contains("openAuthorMenu:author"))

        XCTAssertEqual(rt.value(of: "countButton")?.asRecord?["hidden"]?.isTruthy, false)
        XCTAssertEqual(rt.value(of: "countButton")?.asRecord?["image"]?.asString, "icon.giftCount1x")
        XCTAssertTrue(rt.handle("rightButton"))
        XCTAssertTrue(h.calls.contains("ui.menu:countPicked:1x"))
        XCTAssertTrue(rt.handle("countPicked", [.int(5)]))
        XCTAssertEqual(rt.value(of: "button")?.asRecord?["title"]?.asString, "Buy 5 Gifts for 500 Stars")
        XCTAssertEqual(rt.value(of: "countButton")?.asRecord?["image"]?.asString, "icon.giftCount5x")
        XCTAssertTrue(rt.handle("rightButton"))
        XCTAssertTrue(h.calls.contains("ui.menu:countPicked:5x"))
        XCTAssertTrue(rt.handle("countPicked", [.int(7)]))
        XCTAssertEqual(rt.value(of: "count")?.asInt, 5)

        h.publishLive?(defaultLive(["isSelf": .bool(true), "giftStars": .int(100), "upgradeStars": .null, "canMultiBuy": .bool(true), "starsBalance": .int(300)]))
        _ = rt.flush()
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertTrue(h.calls.contains("buyStars:100"))
        XCTAssertFalse(h.calls.contains { $0.hasPrefix("sendStarGift") })

        h.publishLive?(defaultLive(["isSelf": .bool(true), "giftStars": .int(100), "upgradeStars": .null, "canMultiBuy": .bool(true), "starsBalance": .int(600)]))
        _ = rt.flush()
        XCTAssertTrue(rt.handle("primary"))
        drain()
        XCTAssertTrue(h.calls.contains("sendStarGift:hide=true:upg=false:qty=5:text="))
        XCTAssertTrue(h.calls.contains("ui.closeModals"))
    }

    func testPaidMessagesHideWishInput() throws {
        let doc = try compiled()
        let h = Harness(live: defaultLive(["canComment": .bool(false)]))
        let rt = h.makeRuntime(document: doc)
        XCTAssertNil(find(rt, "message"))
        XCTAssertNil(find(rt, "emojiButton"))
    }

    func testAuctionCountdownBidLearnMoreAndAutoClose() throws {
        let doc = try compiled()
        let h = Harness(live: defaultLive([
            "isAuction": .bool(true),
            "auctionOngoing": .bool(true),
            "auctionGiftsLeft": .int(75),
            "auctionTotalGifts": .int(100),
            "auctionDropSize": .int(25),
            "auctionDropsLeft": .int(3),
            "auctionNextDropDate": .int(1125),
            "timeDifference": .int(0),
        ]), now: 1000)
        let rt = h.makeRuntime(document: doc)

        XCTAssertTrue(h.calls.contains("time.now:true"))
        XCTAssertEqual(rt.value(of: "button")?.asRecord?["title"]?.asString, "Place a Bid")
        XCTAssertEqual(rt.value(of: "button")?.asRecord?["subtext"]?.asString, "next round in 02:05")

        XCTAssertNotNil(find(rt, "auctionLimit"))
        try triggerLink(rt, "auctionDroppedInfo", url: "auctionInfo")
        XCTAssertTrue(h.calls.contains("showAuctionInfo"))

        h.auctionBidOpened = false
        XCTAssertTrue(rt.handle("primary"))
        drain()
        XCTAssertFalse(h.calls.contains("ui.done"))

        h.auctionBidOpened = true
        XCTAssertTrue(rt.handle("primary"))
        drain()
        XCTAssertTrue(h.calls.contains("openAuctionBid:false:"))
        XCTAssertTrue(h.calls.contains("ui.done"))

        h.calls.removeAll()
        h.publishLive?(defaultLive(["isAuction": .bool(true), "auctionFinished": .bool(true)]))
        _ = rt.flush()
        XCTAssertTrue(h.calls.contains("ui.done"))
    }

    func testPremiumGiftStarsAndStoreFlowsAndAllErrorCodes() throws {
        let doc = try compiled()
        let h = Harness(live: defaultLive([
            "kind": .string("premium"),
            "premiumPeriod": .string("3 months"),
            "premiumPrice": .string("$11.99"),
            "premiumStarAmount": .int(1000),
            "premiumStarOptionAmount": .int(1000),
            "starsBalance": .int(1500),
            "starsBalanceText": .string("1500"),
            "maxTextLength": .int(256),
        ]))
        let rt = h.makeRuntime(document: doc)

        XCTAssertEqual(rt.value(of: "button")?.asRecord?["title"]?.asString, "Send a Gift for $11.99")

        try triggerLink(rt, "balanceInfo", url: "buyStars")
        XCTAssertTrue(h.calls.contains("buyStars:nil"))

        XCTAssertTrue(rt.handle("primary"))
        drain()
        XCTAssertTrue(h.calls.contains("buyPremium:"))
        XCTAssertTrue(h.calls.contains("ui.done"))

        let storeErrors: [(String, String)] = [
            ("invoiceNotExists", "Invoice does not exist."),
            ("network", "Network error."),
            ("notAllowed", "Not allowed."),
            ("cantMakePayments", "Cannot make payments."),
            ("cancelled", "Cancelled."),
            ("generic", "Purchase unknown error."),
        ]
        for (code, expected) in storeErrors {
            h.calls.removeAll()
            h.premReply = (code, "")
            XCTAssertTrue(rt.handle("primary"))
            drain()
            XCTAssertTrue(h.calls.contains("ui.toast:\(expected)"), code)
        }

        try tap(rt, "payWithStars")
        XCTAssertEqual(rt.value(of: "payWithStars")?.isTruthy, true)
        XCTAssertEqual(rt.value(of: "button")?.asRecord?["title"]?.asString, "Send a Gift for 1000 Stars")

        h.calls.removeAll()
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.lastConfirmEvent, "confirmPremStars")
        XCTAssertTrue(h.calls.contains("ui.confirm:Send a Gift|Are you sure you want to gift **Telegram Premium** to **Alex Mercer** for **1000 Stars**?"))

        XCTAssertTrue(rt.handle("confirmPremStars"))
        drain()
        XCTAssertTrue(h.calls.contains("buyPremiumWithStars:"))
        XCTAssertTrue(h.calls.contains("ui.closeModals"))

        let starsErrors: [(String, String, String)] = [
            ("invoiceNotExists", "", "Invoice does not exist."),
            ("alreadyPaid", "", "Invoice already paid."),
            ("paymentFailed", "", "Payment failed."),
            ("precheckoutFailed", "", "Precheckout failed."),
            ("starGiftOutOfStock", "", "Gift sold out."),
            ("disallowedStarGift", "", "Disallowed gift."),
            ("starGiftUserLimit", "", "Buy limit reached."),
            ("serverProvided", "Custom server error", "Custom server error"),
            ("generic", "", "Unknown error."),
        ]
        for (code, msg, expected) in starsErrors {
            h.calls.removeAll()
            h.premStarsReply = (code, msg)
            XCTAssertTrue(rt.handle("confirmPremStars"))
            drain()
            XCTAssertTrue(h.calls.contains("ui.toast:\(expected)"), code)
        }

        h.calls.removeAll()
        h.publishLive?(defaultLive([
            "kind": .string("premium"),
            "premiumPeriod": .string("3 months"),
            "premiumPrice": .string("$11.99"),
            "premiumStarAmount": .int(1000),
            "premiumStarOptionAmount": .int(1000),
            "starsBalance": .int(200),
            "starsBalanceText": .string("200"),
        ]))
        _ = rt.flush()
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertTrue(h.calls.contains("buyStars:1000"))

        XCTAssertTrue(rt.handle("input", [.string("message"), .string("Enjoy Premium!"), .list([])]))
        XCTAssertTrue(allTexts(rt).contains("Enjoy Premium!"))
    }

    func testPrimaryIgnoredWhileBalanceUnloaded() throws {
        let doc = try compiled()
        let h = Harness(live: defaultLive(["hasBalance": .bool(false)]))
        let rt = h.makeRuntime(document: doc)
        h.calls.removeAll()
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertTrue(rt.handle("submit", [.string("message")]))
        drain()
        XCTAssertTrue(h.calls.isEmpty)
    }

    func testOverwideUpgradePreviewRemainsCentered() throws {
        let live = defaultLive([
            "upgradeButton": .record([
                "width": .double(313),
                "height": .double(19),
                "spans": .list([.record(["text": .string("Upgrade")])])
            ])
        ])
        let harness = Harness(live: live)
        let runtime = harness.makeRuntime(document: try compiled())
        XCTAssertTrue(runtime.handle("toggle", [.string("upgrade")]))
        _ = runtime.flush()

        func capsule(_ element: Element) -> Element? {
            if element.kind == .zstack, element.children.contains(where: { $0.style.text == "Upgrade" }) {
                return element
            }
            return element.children.lazy.compactMap(capsule).first
        }

        XCTAssertEqual(try XCTUnwrap(capsule(runtime.root)).style.offsetX, -57)
        withExtendedLifetime(harness) {}
    }

    func testCompiledBinaryMatchesBundledLoomb() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gift.preview.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertNotNil(libraries.violation(document, trust: .user))
        let bundled = try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram)
        XCTAssertEqual(document.encoded(), bundled)
    }
}

private extension Value {
    var asRecord: [String: Value]? {
        if case let .record(r) = self { return r.dictionary }
        return nil
    }
}
