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
        libraries.implementAction("starTransaction.convertToStars") { _, _ in
            flow.calls.append("convertToStars")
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

        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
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

    private func rowValue(
        id: String,
        left: String? = "Left",
        height: Double = 36,
        icon: String = "",
        iconSize: Int = 20,
        iconFill: Bool = false,
        rightSpans: [Value] = [.record(["text": .string("Right")])],
        rightLines: Int = 0,
        badgeText: String = "",
        badgeColor: String = "accent",
        badgeAction: String = "",
        badgePayload: String = "",
        badgeA11y: String = ""
    ) -> Value {
        .record([
            "id": .string(id),
            "hasLeft": .bool(left != nil),
            "left": .string(left ?? ""),
            "height": .double(height),
            "icon": .string(icon),
            "iconSize": .int(iconSize),
            "iconFill": .bool(iconFill),
            "rightSpans": .list(rightSpans),
            "rightLines": .int(rightLines),
            "badgeText": .string(badgeText),
            "badgeColor": .string(badgeColor),
            "badgeAction": .string(badgeAction),
            "badgePayload": .string(badgePayload),
            "badgeA11y": .string(badgeA11y),
        ])
    }

    private func snapshot(
        isGift: Bool = false,
        isUniqueGift: Bool = false,
        backdrop: String = "",
        showScene: Bool = true,
        artworkKind: String = "avatar",
        artworkImage: String = "starTxPeer:100:80",
        showSubscriptionBadge: Bool = false,
        title: String = "Durger King",
        hasAuthor: Bool = false,
        authorText: String = "",
        hasInfo: Bool = true,
        infoSpans: [Value] = [.record(["text": .string("-100 "), "color": .string("red")]), .record(["text": .string("🤡"), "emoji": .string("starTx.star")])],
        infoSize: Int = 15,
        infoBottomPad: Int = 2,
        hasResale: Bool = false,
        resaleSpans: [Value] = [],
        isRefund: Bool = false,
        hasDesc: Bool = false,
        descSpans: [Value] = [],
        headerBottomPad: Int = 0,
        afterHeaderGap: Int = 8,
        tableLeftWidth: Double = 110,
        rows: [Value] = [],
        showProfileFooter: Bool = false,
        savedToProfile: Bool = false,
        showTosFooter: Bool = true,
        buttonTitleKey: String = "Modal.Done",
        buttonAction: String = "done",
        prepaidUpgradeHash: String = "",
        hasReference: Bool = false,
        txId: String = "tx_12345",
        nftLink: String = "",
        canDeleteGift: Bool = false,
        canTransferUnique: Bool = false
    ) -> Value {
        .record([
            "ready": .bool(true),
            "isGift": .bool(isGift),
            "isUniqueGift": .bool(isUniqueGift),
            "backdrop": .string(backdrop),
            "showScene": .bool(showScene),
            "artworkKind": .string(artworkKind),
            "artworkImage": .string(artworkImage),
            "showSubscriptionBadge": .bool(showSubscriptionBadge),
            "title": .string(title),
            "hasAuthor": .bool(hasAuthor),
            "authorText": .string(authorText),
            "hasInfo": .bool(hasInfo),
            "infoSpans": .list(infoSpans),
            "infoSize": .int(infoSize),
            "infoBottomPad": .int(infoBottomPad),
            "hasResale": .bool(hasResale),
            "resaleSpans": .list(resaleSpans),
            "isRefund": .bool(isRefund),
            "hasDesc": .bool(hasDesc),
            "descSpans": .list(descSpans),
            "headerBottomPad": .int(headerBottomPad),
            "afterHeaderGap": .int(afterHeaderGap),
            "tableLeftWidth": .double(tableLeftWidth),
            "rows": .list(rows),
            "showProfileFooter": .bool(showProfileFooter),
            "savedToProfile": .bool(savedToProfile),
            "showTosFooter": .bool(showTosFooter),
            "buttonTitleKey": .string(buttonTitleKey),
            "buttonAction": .string(buttonAction),
            "prepaidUpgradeHash": .string(prepaidUpgradeHash),
            "hasReference": .bool(hasReference),
            "txId": .string(txId),
            "nftLink": .string(nftLink),
            "canDeleteGift": .bool(canDeleteGift),
            "canTransferUnique": .bool(canTransferUnique),
            "headerA11yValue": .string("100 Stars"),
        ])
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
        for (kind, id) in [("avatar", "peerAvatar"), ("webPhoto", "webPhoto"), ("paidMedia", "mediaPreview"), ("icon", "artworkIcon")] {
            publish(snapshot(showScene: true, artworkKind: kind, artworkImage: "artwork"))
            _ = runtime.flush()
            let scene = try XCTUnwrap(find(runtime.root, id: "header-scene"))
            XCTAssertEqual(scene.style.image, "starTx:scene")
            XCTAssertFalse(scene.style.aboveNatives)
            let content = try XCTUnwrap(find(runtime.root, id: "header-content"))
            XCTAssertTrue(content.style.aboveNatives)
            for child in [id, "headerTitle", "headerInfo"] {
                XCTAssertNotNil(find(content, id: child))
            }
            let chrome = try XCTUnwrap(find(runtime.root, id: "header-chrome"))
            XCTAssertTrue(chrome.style.aboveNatives)
            XCTAssertNotNil(find(chrome, id: "dismiss"))
        }

        publish(snapshot(isGift: true, isUniqueGift: true, backdrop: "gift:backdrop", showScene: true))
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "header-scene"))
        XCTAssertFalse(try XCTUnwrap(find(runtime.root, id: "header-content")).style.aboveNatives)
    }

    func testStandardPaymentLinksCopyTosAndDismiss() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "header"))

        let rows = [
            rowValue(id: "peer", left: "To", icon: "starTxPeer:100:20", rightSpans: [.record(["text": .string("Durger King"), "link": .string("peer:100")])], rightLines: 1),
            rowValue(id: "txId", left: "Transaction ID", rightSpans: [.record(["text": .string("tx_12345"), "mono": .bool(true), "link": .string("copy:tx_12345")])]),
            rowValue(id: "txUrl", left: "Transaction URL", rightSpans: [.record(["text": .string("tonviewer.com/tx"), "link": .string("https://tonviewer.com/tx")])]),
            rowValue(id: "date", left: "Date", rightSpans: [.record(["text": .string("Nov 21, 2026")])]),
        ]
        try XCTUnwrap(flow.publish)(snapshot(isRefund: true, rows: rows))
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
        let rows = [
            rowValue(id: "affiliate", left: "Reason", rightSpans: [.record(["text": .string("Affiliate Program"), "link": .string("affiliate")])], rightLines: 1),
        ]
        let desc: [Value] = [
            .record(["text": .string("Fee info ")]),
            .record(["text": .string("Change Fee"), "link": .string("changeFee")]),
        ]
        try XCTUnwrap(flow.publish)(snapshot(artworkKind: "paidMedia", artworkImage: "media:paid", hasDesc: true, descSpans: desc, rows: rows))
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
        let rows = [
            rowValue(id: "peer", left: "From", icon: "starTxPeer:200:20", rightSpans: [.record(["text": .string("Alice"), "link": .string("peer:200")])], rightLines: 1, badgeText: "Send Gift", badgeAction: "sendGift", badgePayload: "200"),
            rowValue(id: "value", left: "Value", icon: "icon.starCurrency", iconSize: 18, iconFill: true, rightSpans: [.record(["text": .string("50")])], badgeText: "Sell for 42 Stars", badgeAction: "convertStars"),
            rowValue(id: "visibility", left: "Visibility", rightSpans: [.record(["text": .string("Shown")])], badgeText: "Hide", badgeAction: "displayOnMyPage"),
        ]
        try XCTUnwrap(flow.publish)(snapshot(
            isGift: true,
            artworkKind: "gift",
            artworkImage: "",
            title: "Red Rose",
            hasAuthor: true,
            authorText: "Released by @gifts",
            hasInfo: false,
            infoSpans: [],
            rows: rows,
            showProfileFooter: true,
            savedToProfile: true,
            showTosFooter: false,
            buttonTitleKey: "Star.Transaction.Button.Upgrade",
            buttonAction: "upgrade",
            hasReference: true,
            canDeleteGift: true
        ))
        _ = runtime.flush()

        XCTAssertNotNil(find(runtime.root, id: "giftSticker"))
        XCTAssertNotNil(find(runtime.root, id: "actions"))
        XCTAssertNotNil(find(runtime.root, id: "profileFooter"))
        XCTAssertNil(find(runtime.root, id: "tosFooter"))

        flow.convertQuoteResult = .record(["allowed": .bool(false), "peerTitle": .string("Alice"), "stars": .int(42), "until": .string("Nov 28, 2026")])
        try tap(runtime, "badge.value")
        XCTAssertEqual(flow.calls.suffix(2), ["convertQuote", "toast:Too late to convert"])

        flow.convertQuoteResult = .record(["allowed": .bool(true), "peerTitle": .string("Alice"), "stars": .int(42), "until": .string("Nov 28, 2026")])
        try tap(runtime, "badge.value")
        XCTAssertEqual(flow.confirms.last?.event, "convertConfirmed")
        XCTAssertEqual(flow.confirms.last?.title, "Convert Gift")
        XCTAssertEqual(flow.confirms.last?.text, "Convert gift from Alice for 42 Stars until Nov 28, 2026?")
        XCTAssertEqual(flow.confirms.last?.button, "Convert")
        runtime.handle("convertConfirmed")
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

    func testUniqueGiftActionsPrepaidGiftUpgradeAndDisplayButton() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        let rows = [
            rowValue(id: "peer", left: "Owner", icon: "starTxPeer:1:20", rightSpans: [.record(["text": .string("Me"), "link": .string("peer:1")])], rightLines: 1, badgeText: "Transfer", badgeAction: "transferUnique"),
            rowValue(id: "attr.model.0", left: "Model", rightSpans: [.record(["text": .string("Gold")])], badgeText: "Rare", badgeColor: "#25a3b9"),
        ]
        try XCTUnwrap(flow.publish)(snapshot(
            isGift: true,
            isUniqueGift: true,
            backdrop: "uniqueGiftBackdrop:1,2,3,0,,h,91.0",
            showScene: false,
            artworkKind: "gift",
            artworkImage: "",
            title: "Plush Pepe",
            hasInfo: true,
            infoSpans: [.record(["text": .string("Collectible #42"), "color": .string("white@0.6")])],
            infoSize: 13,
            infoBottomPad: 1,
            hasResale: true,
            resaleSpans: [.record(["text": .string("+500 "), "color": .string("white@0.8")]), .record(["text": .string("🤡"), "emoji": .string("starTx.star")])],
            rows: rows,
            showTosFooter: false,
            buttonTitleKey: "Star.Transaction.Button.GiftUpgrade",
            buttonAction: "giftUpgrade",
            prepaidUpgradeHash: "prepaid_abc",
            hasReference: true,
            nftLink: "https://t.me/nft/PlushPepe-42",
            canTransferUnique: true
        ))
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

        try XCTUnwrap(flow.publish)(snapshot(
            isGift: true,
            artworkKind: "gift",
            artworkImage: "",
            title: "Red Rose",
            hasInfo: false,
            infoSpans: [],
            rows: [],
            showProfileFooter: false,
            savedToProfile: false,
            showTosFooter: false,
            buttonTitleKey: "Star.Transaction.StarGift.DisplayOnMyPage",
            buttonAction: "displayOnMyPage",
            hasReference: true
        ))
        _ = runtime.flush()

        try tap(runtime, "actionButton")
        XCTAssertEqual(flow.calls.suffix(3), ["toggleProfileVisibility", "toast:Gift shown on profile", "done"])
    }
}
