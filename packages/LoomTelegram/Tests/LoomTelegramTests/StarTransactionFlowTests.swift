import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class StarTransactionFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "openPeer: a peer in a row opens its chat and closes the modal: testStandardPaymentLinksCopyTosAndDismiss (peer:100 -> navigate.chat, ui.done)",
        "copyTransaction: the transaction id copies with the 'copied' notice: testStandardPaymentLinksCopyTosAndDismiss",
        "openLink: transaction URLs, the terms link and message links open through StarsHooks.openLink: testStandardPaymentLinksCopyTosAndDismiss, testPaidMediaPreviewAffiliateAndDescLinks",
        "close: the OK button and the close button dismiss: testStandardPaymentLinksCopyTosAndDismiss",
        "previewMedia, openApps, openStars, openAffiliate (closes first): testPaidMediaPreviewAffiliateAndDescLinks",
        "convertStars: the convert quote, the confirmation, the too-late notice and the converted toast: testStarGiftConvertProfileToggleUpgradeAuthorAndDelete",
        "displayOnMyPage: show/hide on the profile with its toast: testStarGiftConvertProfileToggleUpgradeAuthorAndDelete",
        "sendGift: the Send Gift badge on the sender row: testStarGiftConvertProfileToggleUpgradeAuthorAndDelete",
        "upgrade and giftUpgrade (prepaid upgrade hash): testStarGiftConvertProfileToggleUpgradeAuthorAndDelete, testUniqueGiftActionsPrepaidGiftUpgradeAndDisplayButton",
        "the gift author's context menu opens the picked peer: testStarGiftConvertProfileToggleUpgradeAuthorAndDelete (openAuthorMenu)",
        "deleteGift: the delete confirmation, deletion, close and toast: testStarGiftConvertProfileToggleUpgradeAuthorAndDelete",
        "transferUnqiue, copyNftLink, shareNft from the unique gift's actions menu and the Transfer badge: testUniqueGiftActionsPrepaidGiftUpgradeAndDisplayButton",
        "changeFee: the paid messages fee settings from the description link: testPaidMediaPreviewAffiliateAndDescLinks",
        "seeInProfile and startWearing are declared in legacy Arguments but never called by its rows; not carried over",
    ]

    private final class Flow {
        var calls: [String] = []
        var menus: [(event: String, items: Value)] = []
        var confirms: [(event: String, title: String, text: String, button: String)] = []
        var convertQuoteResult: Value = .null
        var convertSucceeds = true
        var publish: ((Value) -> Void)?
    }

    private func makeRuntime(_ flow: Flow, strings: [String: String]? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.transaction.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()

        libraries.implementSource("starTransaction.details") { args, _, update in
            XCTAssertTrue(args.isEmpty)
            flow.calls.append("subscribe")
            flow.publish = update
            return {
                flow.calls.append("unsubscribe")
                flow.publish = nil
            }
        }
        libraries.implement("starTransaction.layoutTable") { args in
            let rows = (args.first?.asList ?? []).compactMap { value -> Value? in
                guard case let .record(row) = value else { return nil }
                let span = row["span"] ?? .record(["text": row["right"] ?? ""])
                let layout: [String: Value] = ["height": 36, "rightSpans": .list([span]), "badgeColor": "accent"]
                return .record(row.merging(layout))
            }
            return ["rows": .list(rows), "tableWidth": 300, "tableLeftWidth": 110]
        }
        libraries.implement("starTransaction.descriptionText") { args in
            ["spans": .list([.record(["text": args[0]])]), "speech": args[0]]
        }
        libraries.implement("starTransaction.groupedNumber") { .string($0[0].text) }
        libraries.implement("starTransaction.speechPart") { .string($0[0].text) }
        libraries.implement("starTransaction.convertQuote") { _ in
            flow.calls.append("convertQuote")
            return flow.convertQuoteResult
        }
        libraries.implementAction("starTransaction.copy") { args, _ in
            flow.calls.append("copy:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("starTransaction.openLink") { args, _ in
            flow.calls.append("openLink:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("starTransaction.previewMedia") { _, _ in
            flow.calls.append("previewMedia")
        }
        libraries.implementAction("starTransaction.openApps") { _, _ in
            flow.calls.append("openApps")
        }
        libraries.implementAction("starTransaction.openStars") { _, _ in
            flow.calls.append("openStars")
        }
        libraries.implementAction("starTransaction.convertToStars") { args, call in
            flow.calls.append("convertToStars")
            call.send(args.first?.asString ?? "", [.bool(flow.convertSucceeds)])
        }
        libraries.implementAction("starTransaction.toggleProfileVisibility") { _, _ in
            flow.calls.append("toggleProfileVisibility")
        }
        libraries.implementAction("starTransaction.sendGift") { args, _ in
            flow.calls.append("sendGift:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("starTransaction.openAffiliate") { _, _ in
            flow.calls.append("openAffiliate")
        }
        libraries.implementAction("starTransaction.upgrade") { args, _ in
            flow.calls.append("upgrade:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("starTransaction.giftUpgrade") { args, _ in
            flow.calls.append("giftUpgrade:\(args[0].asString ?? ""):\(args[1].asString ?? "")")
        }
        libraries.implementAction("starTransaction.transferUnique") { args, _ in
            flow.calls.append("transferUnique:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("starTransaction.shareNft") { _, _ in
            flow.calls.append("shareNft")
        }
        libraries.implementAction("starTransaction.changeFee") { _, _ in
            flow.calls.append("changeFee")
        }
        libraries.implementAction("starTransaction.deleteGift") { _, _ in
            flow.calls.append("deleteGift")
        }
        libraries.implementAction("starTransaction.openAuthorMenu") { args, _ in
            flow.calls.append("openAuthorMenu:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("navigate.chat") { args, _ in
            flow.calls.append("chat:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("ui.done") { _, _ in
            flow.calls.append("done")
        }
        libraries.implementAction("ui.closeModals") { _, _ in
            flow.calls.append("closeModals")
        }
        libraries.implementAction("ui.toast") { args, _ in
            flow.calls.append("toast:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("ui.menu") { args, _ in
            flow.calls.append("menu:\(args[0].asString ?? "")")
            flow.menus.append((args[0].asString ?? "", args[1]))
        }
        libraries.implementAction("ui.confirm") { args, _ in
            let event = args[0].asString ?? ""
            let title = args[1].asString ?? ""
            let text = args[2].asString ?? ""
            let button = args.count > 3 ? (args[3].asString ?? "") : ""
            flow.calls.append("confirm:\(event)")
            flow.confirms.append((event, title, text, button))
        }

        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                modules: LoomScreenBuild.moduleFiles(root: sourceURL.deletingLastPathComponent()))
        let binary = compiled.encoded()
        XCTAssertEqual(binary, try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        let document = try Document(data: binary)
        XCTAssertEqual(document.title, "")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["height"], .int(300))
        XCTAssertEqual(document.meta["analytics"], .string("stars.transaction"))
        XCTAssertEqual(document.meta["ready"], .string("tx"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertNil(document.meta["button"])

        let env = DefaultEnvironment(strings: strings ?? [
            "Star.Transaction.Released.By": "Released by @%@",
            "Modal.Done": "OK",
            "Modal.Delete": "Delete",
            "Context.Copy": "Copy",
            "Context.Alert.Copied": "Copied",
            "Story.MyInput.Share": "Share",
            "Star.List.Refund": "Refund",
            "Star.List.Item.Count_other": "%@ Stars",
            "Star.Transaction.Copied": "Transaction ID copied",
            "Star.Transaction.Tos": "By using Stars you agree to [Terms](https://telegram.org/tos/stars).",
            "Star.Transaction.Button.Upgrade": "Upgrade",
            "Star.Transaction.Button.GiftUpgrade": "Upgrade Gift",
            "Star.Transaction.StarGift.DisplayOnMyPage": "Display on My Profile",
            "Star.Transaction.StarGift.HideFromMyPage": "Hide from My Profile",
            "Star.Transaction.StarGift.DisplayOnPage.Alert": "Gift shown on profile",
            "Star.Transaction.StarGift.HideFromMyPage.Alert": "Gift hidden from profile",
            "Star.Transaction.StarGift.ShownInProfile": "Visible on your profile. [Hide]()",
            "Star.Transaction.StarGift.HidInProfile": "Hidden from your profile. [Show]()",
            "Star.Transaction.StarGift.ConvertToStars.Alert": "Converted to Stars",
            "Star.Transaction.ConvertAlert.Header": "Convert Gift",
            "Star.Transaction.ConvertAlert.Info.Until": "Convert gift from %1$@ for %2$@ until %3$@?",
            "Star.Transaction.ConvertAlert.OK": "Convert",
            "Star.Transaction.ConvertAlert.TooLate": "Too late to convert",
            "Gift.Transfer.Confirmation.TransferFree": "Transfer Gift",
            "Gift.View.Context.Delete": "Delete Gift",
            "Gift.Delete.Title": "Delete Gift?",
            "Gift.Delete.Text": "Are you sure?",
            "Gift.Delete.Success": "Gift deleted",
            "VoiceOver.Common.Close": "Close",
            "VoiceOver.Common.More": "More",
            "VoiceOver.Common.Open": "Open",
        ])
        let runtime = LoomRuntime(document: document, environment: env, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func transaction(_ fields: [String: Value] = [:]) -> Value {
        let model: [String: Value] = [
            "purpose": "payment", "peerKind": "peer", "accountId": "1", "serviceId": "777000",
            "peer": ["id": "100", "name": "Durger King", "compact": "Durger King", "user": true],
            "transactionPeer": ["id": "1"], "value": 100, "total": 100, "amountText": "100.0",
            "showAnimatedScene": true, "date": "Nov 21, 2026", "txId": "", "linkPrefix": "https://t.me/", "urlPrefix": "t.me/"
        ]
        return .record(model.merging(fields) { _, new in new })
    }

    private func find(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let hit = find(child, id: id) { return hit }
        }
        return nil
    }

    private func fields(_ value: Value) -> LoomRecord? {
        if case let .record(r) = value { return r }
        return nil
    }

    private func drainMain(_ runtime: LoomRuntime) {
        for _ in 0 ..< 4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            _ = runtime.flush()
        }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(find(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        _ = runtime.flush()
    }

    private func triggerLink(_ runtime: LoomRuntime, _ id: String, url: String) throws {
        let el = try XCTUnwrap(find(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onLink, id), on: el, arguments: [.string(url)])
        _ = runtime.flush()
    }

    func testArtworkAndHeaderDrawAboveTheScene() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        let publish = try XCTUnwrap(flow.publish)
        let artworks: [(String, [String: Value])] = [
            ("peerAvatar", [:]), ("webPhoto", ["hasPhoto": true]),
            ("mediaPreview", ["media": ["photo"], "messageId": 1]), ("artworkIcon", ["peer": .null, "peerKind": "appStore"])
        ]
        for (id, fields) in artworks {
            publish(transaction(fields))
            _ = runtime.flush()
            let scene = try XCTUnwrap(find(runtime.root, id: "header-scene"))
            XCTAssertEqual(scene.style.image, "starTx:scene")
            XCTAssertFalse(scene.style.aboveNatives)
            let content = try XCTUnwrap(find(runtime.root, id: "header-content"))
            XCTAssertTrue(content.style.aboveNatives)
            for child in [id, "headerTitle", "headerInfo"] {
                XCTAssertNotNil(find(content, id: child), "\(id) should contain \(child)")
            }
            let chrome = try XCTUnwrap(find(runtime.root, id: "header-chrome"))
            XCTAssertTrue(chrome.style.aboveNatives)
            XCTAssertNotNil(find(chrome, id: "dismiss"))
        }

        publish(transaction(["hasStarGift": true, "uniqueNumber": 1, "uniqueTitle": "Gift", "backdrop": "gift:backdrop"]))
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "header-scene"))
        XCTAssertFalse(try XCTUnwrap(find(runtime.root, id: "header-content")).style.aboveNatives)
    }

    func testStandardPaymentLinksCopyTosAndDismiss() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "header"))

        try XCTUnwrap(flow.publish)(transaction([
            "refund": true, "txId": "tx_12345", "idTarget": "tx_12345",
            "url": "tonviewer.com/tx", "urlTarget": "https://tonviewer.com/tx"
        ]))
        _ = runtime.flush()

        XCTAssertEqual(find(runtime.root, id: "headerTitle")?.style.text, "Durger King")
        XCTAssertEqual(find(runtime.root, id: "refundBadge")?.style.text, "Refund")
        XCTAssertNil(find(runtime.root, id: "actions"))
        XCTAssertNotNil(find(runtime.root, id: "tosFooter"))

        try triggerLink(runtime, "rowText.txId", url: "copy:tx_12345")
        try triggerLink(runtime, "rowText.txUrl", url: "https://tonviewer.com/tx")
        try triggerLink(runtime, "rowText.peer", url: "peer:100")
        try triggerLink(runtime, "tosFooter", url: "https://telegram.org/tos/stars")
        try tap(runtime, "actionButton")
        try tap(runtime, "dismiss")

        XCTAssertEqual(flow.calls, [
            "subscribe",
            "copy:tx_12345",
            "toast:Transaction ID copied",
            "openLink:https://tonviewer.com/tx",
            "chat:100",
            "done",
            "openLink:https://telegram.org/tos/stars",
            "done",
            "done",
        ])
    }

    func testPaidMediaPreviewAffiliateAndDescLinks() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        try XCTUnwrap(flow.publish)(transaction(["messageId": 1, "media": ["photo"], "commission": 25]))
        _ = runtime.flush()

        let preview = try XCTUnwrap(find(runtime.root, id: "mediaPreview"))
        let image = try XCTUnwrap(preview.children.first)
        XCTAssertEqual(image.style.image, "media:paid")
        XCTAssertTrue(image.style.preventsCapture)
        try tap(runtime, "mediaPreview")
        try triggerLink(runtime, "rowText.affiliate", url: "affiliate")
        try triggerLink(runtime, "headerDesc", url: "apps")
        try triggerLink(runtime, "headerDesc", url: "stars")
        try triggerLink(runtime, "headerDesc", url: "changeFee")

        XCTAssertEqual(flow.calls, [
            "subscribe",
            "previewMedia",
            "done",
            "openAffiliate",
            "openApps",
            "openStars",
            "closeModals",
            "changeFee",
        ])
    }

    func testStarGiftConvertProfileToggleUpgradeAuthorAndDelete() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        try XCTUnwrap(flow.publish)(transaction([
            "purpose": "starGift", "hasStarGift": true, "hasReference": true, "author": ["address": "gifts"],
            "peer": ["id": "200", "compact": "Alice", "user": true], "ownerPeer": ["channel": false],
            "convertDeadline": 100, "now": 50,
            "gift": ["title": "Red Rose", "generic": ["price": 50], "saved": true, "convertStars": 42, "canUpgrade": true]
        ]))
        _ = runtime.flush()

        XCTAssertNotNil(find(runtime.root, id: "giftSticker"))
        XCTAssertNotNil(find(runtime.root, id: "actions"))
        XCTAssertNotNil(find(runtime.root, id: "profileFooter"))
        XCTAssertNil(find(runtime.root, id: "tosFooter"))

        flow.convertQuoteResult = .record(["deadline": 10, "now": 10, "peerTitle": .string("Alice"), "stars": .int(42), "until": .string("Nov 28, 2026")])
        try tap(runtime, "badge.value")
        XCTAssertEqual(flow.calls.suffix(2), ["convertQuote", "toast:Too late to convert"])

        flow.convertQuoteResult = .record(["deadline": 10, "now": 9, "peerTitle": .string("Alice"), "stars": .int(42), "until": .string("Nov 28, 2026")])
        try tap(runtime, "badge.value")
        XCTAssertEqual(flow.confirms.last?.event, "convertConfirmed")
        XCTAssertEqual(flow.confirms.last?.title, "Convert Gift")
        XCTAssertEqual(flow.confirms.last?.text, "Convert gift from Alice for 42 Stars until Nov 28, 2026?")
        XCTAssertEqual(flow.confirms.last?.button, "Convert")
        runtime.handle("convertConfirmed")
        drainMain(runtime)
        XCTAssertEqual(flow.calls.suffix(3), ["convertToStars", "done", "toast:Converted to Stars"])

        try tap(runtime, "badge.visibility")
        XCTAssertEqual(flow.calls.suffix(3), ["toggleProfileVisibility", "toast:Gift hidden from profile", "done"])

        try triggerLink(runtime, "profileFooter", url: "")
        XCTAssertEqual(flow.calls.suffix(3), ["toggleProfileVisibility", "toast:Gift hidden from profile", "done"])

        try tap(runtime, "badge.peer")
        XCTAssertEqual(flow.calls.suffix(2), ["sendGift:200", "done"])

        try tap(runtime, "actionButton")
        XCTAssertEqual(flow.calls.last, "upgrade:closedAfterAction")
        runtime.handle("closedAfterAction")
        XCTAssertEqual(flow.calls.last, "done")

        try tap(runtime, "author")
        XCTAssertEqual(flow.calls.last, "openAuthorMenu:authorPeerPicked")
        runtime.handle("authorPeerPicked", [.string("777")])
        XCTAssertEqual(flow.calls.suffix(2), ["chat:777", "done"])

        try tap(runtime, "actions")
        XCTAssertEqual(flow.menus.last?.event, "actionPicked")
        let deleteItems = try XCTUnwrap(flow.menus.last?.items.asList)
        XCTAssertEqual(deleteItems.count, 1)
        XCTAssertEqual(fields(deleteItems[0])?["id"], .string("deleteGift"))
        XCTAssertEqual(fields(deleteItems[0])?["destructive"], .bool(true))
        runtime.handle("actionPicked", [.string("deleteGift")])
        XCTAssertEqual(flow.confirms.last?.event, "deleteConfirmed")
        runtime.handle("deleteConfirmed")
        XCTAssertEqual(flow.calls.suffix(3), ["deleteGift", "done", "toast:Gift deleted"])
    }

    func testExpiredConversionHidesTheBadgeButKeepsProfileVisibility() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        let publish = try XCTUnwrap(flow.publish)
        let gift: Value = ["title": "Red Rose", "generic": ["price": 50], "saved": true, "convertStars": 42]
        publish(transaction(["purpose": "starGift", "hasStarGift": true, "hasReference": true, "convertDeadline": 100, "now": 99, "gift": gift]))
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "badge.value"))

        publish(transaction(["purpose": "starGift", "hasStarGift": true, "hasReference": true, "convertDeadline": 100, "now": 100, "gift": gift]))
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "badge.value"))
        XCTAssertNotNil(find(runtime.root, id: "badge.visibility"))

        publish(transaction(["purpose": "starGift", "hasStarGift": true, "hasReference": true, "convertDeadline": .null, "now": 100, "gift": gift]))
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "badge.value"))

        flow.convertSucceeds = false
        let before = flow.calls.count
        runtime.handle("convertConfirmed")
        drainMain(runtime)
        XCTAssertEqual(Array(flow.calls.dropFirst(before)), ["convertToStars", "toast:Too late to convert"])

        try tap(runtime, "actionButton")
        XCTAssertEqual(flow.calls.suffix(3), ["toggleProfileVisibility", "toast:Gift hidden from profile", "done"])
    }

    func testUniqueGiftActionsPrepaidGiftUpgradeAndDisplayButton() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        try XCTUnwrap(flow.publish)(transaction([
            "purpose": "starGift", "hasStarGift": true, "uniqueNumber": 42, "uniqueTitle": "Plush Pepe",
            "uniqueOwner": "1", "resale": true, "backdrop": "uniqueGiftBackdrop:1,2,3,0,,h,91.0",
            "linkPrefix": "https://t.me/", "hasReference": true,
            "gift": ["unique": ["total": 100, "issued": 42, "attributes": [["index": 0, "kind": "model", "name": "Gold", "rarity": "rare"]]]]
        ]))
        _ = runtime.flush()

        XCTAssertNotNil(find(runtime.root, id: "resaleInfo"))
        let backdrop = try XCTUnwrap(find(runtime.root, id: "backdrop"))
        XCTAssertEqual(backdrop.kind, .image)
        XCTAssertEqual(backdrop.style.image, "uniqueGiftBackdrop:1,2,3,0,,h,91.0")
        try tap(runtime, "actions")
        let menuItems = try XCTUnwrap(flow.menus.last?.items.asList)
        XCTAssertEqual(menuItems.compactMap { fields($0)?["id"]?.asString }, ["copyNft", "shareNft", "transferUnique"])

        runtime.handle("actionPicked", [.string("copyNft")])
        runtime.handle("actionPicked", [.string("shareNft")])
        runtime.handle("actionPicked", [.string("transferUnique")])
        try tap(runtime, "badge.peer")
        try tap(runtime, "badge.attr.model.0")
        try XCTUnwrap(flow.publish)(transaction([
            "purpose": "starGift", "transactionPeer": ["id": "200"],
            "gift": ["hash": "prepaid_abc", "canUpgrade": true, "generic": ["upgradeStars": 0]]
        ]))
        _ = runtime.flush()
        try tap(runtime, "actionButton")

        XCTAssertEqual(flow.calls, [
            "subscribe",
            "menu:actionPicked",
            "copy:https://t.me/nft/PlushPepe-42",
            "toast:Copied",
            "shareNft",
            "transferUnique:closedAfterAction",
            "transferUnique:closedAfterAction",
            "giftUpgrade:closedAfterAction:prepaid_abc",
        ])

        try XCTUnwrap(flow.publish)(transaction([
            "purpose": "starGift", "gift": ["title": "Red Rose", "convertStars": 42, "generic": ["price": 50]],
            "hasReference": true
        ]))
        _ = runtime.flush()

        try tap(runtime, "actionButton")
        XCTAssertEqual(flow.calls.suffix(3), ["toggleProfileVisibility", "toast:Gift shown on profile", "done"])
    }
}
