import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarGiftNftFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "dismiss: the header close button closes the modal (starGiftNft.dismiss), hidden while a craft runs",
        "toggleName: the upgrade page's 'add sender name' toggle (starGiftNft.toggleName)",
        "transfer: the header Transfer action and menu item (starGiftNft.action transfer): locked/transfer-date alerts, Star top-up, outcome toasts in the session",
        "copyNftLink: the Copy Link menu item (starGiftNft.action copyLink) copies the link and shows Copied",
        "shareNft: the Share action (starGiftNft.action share)",
        "sellNft: Sell, Edit Price and Unlist actions (starGiftNft.action sell/editPrice/unlist): on-chain list/change/cancel with confirming state and releaseHold after indexing, managed listing, resale-date alert, sell confirm",
        "toggleWear: the Wear/Take Off action (starGiftNft.action wear)",
        "togglePin: the Pin/Unpin menu item (starGiftNft.action pin) toggles pinnedToTop and shows the pinned/unpinned tooltip",
        "openPeer: the header sender, message avatar and table peer links (starGiftNft.openSender, starGiftNft.openTablePeer) close without morph and open the chat or profile",
        "openValue: the Value row's Details badge (starGiftNft.openValue)",
        "setAsTheme: the Set as Theme menu item (starGiftNft.action setAsTheme): replace confirm, close and open the chat",
        "deleteOriginalInfo: the original-details row's delete control (starGiftNft.deleteOriginalInfo)",
        "makeOffer: the Make Offer action (starGiftNft.action makeOffer), on-chain or Stars",
        "showModels: the model/backdrop/symbol rarity badges and the upgrade variants pill (starGiftNft.showModels <kind>)",
        "startCrafting: the about-craft Start Crafting button (starGiftNft.startCrafting)",
        "craft page (toggleCraftGift, showCraftModels, showCraftMarketplace with validateCraftGift + selectCraftGift, showCraftAbout, chance hints, performCraft, showCraftVariants, craftAnother, showCraftSuccess): the crafting area is drawn in the screen from the giftCrafting library (state, dismiss, info, models, chance, craft); the screen shows it in crafting mode and hides the close button",
        "openCraftAbout: the Craft button and menu item (starGiftNft.openCraftAbout): first-source alert, about page",
        "okAction: the modal button per mode (starGiftNft.primary): buy/resale with fresh-price check and top-ups, upgrade, wear preview, accept on-chain gift, craft-success marketplace; the button title, hidden and collapsed state follow the mode",
        "on-sale pill opens the resale listing (starGiftNft.openOnSale); the author pill opens the author menu (starGiftNft.openAuthorMenu)",
        "profile visibility note toggles saved-to-profile (starGiftNft.toggleProfileVisibility); blockchain notes and table links open the explorer",
        "header menu lists the session's items and runs the picked one (menu headerMenu -> starGiftNft.action <id>)",
        "analytics: each mode change reports its screen (starGiftNft.trackMode)",
        "wear preview badge shows the gift name toast",
        "sell: Stars/TON switch converts the field, TON input filtered, floor price and USD quote shown, min/max validation, submit with the parsed amount (starGiftSell.*)",
        "add message: live preview of the typed text, public toggle, 255-character limit with a shake, Enter or the send button sends once and closes (starGiftAddMessage.*), the input focused on open",
    ]

    func testLegacyBehaviourIsListed() {
        XCTAssertEqual(Self.legacyBehaviour.count, 25)
    }

    private func starsLoomURL(_ name: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/\(name).loom")
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func visit(_ e: Element) -> Element? {
            if e.style.id == id { return e }
            return e.children.lazy.compactMap(visit).first
        }
        return visit(runtime.root)
    }

    private func drainMain(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        _ = runtime.flush()
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), "missing element \(id)")
        let action = try XCTUnwrap(element.style.onTap, "missing onTap on \(id)")
        runtime.perform(action: action, on: element)
        drainMain(runtime)
    }

    private func makeNftState(
        mode: String = "quickLook",
        converted: Bool = true,
        isConfirmingOnchainSale: Bool = false,
        fromManualShow: Bool = false,
        nameEnabled: Bool = true,
        hasToggle: Bool = false,
        toggleHasComment: Bool = false,
        analytics: String = "gifts.unique",
        okText: String = "OK",
        okHidden: Bool = false,
        hasUniqueGift: Bool = true,
        hasProfileMenu: Bool = false,
        showCraftButton: Bool = false,
        hasVariants: Bool = false,
        hasOnSale: Bool = false,
        hasAuthorMenu: Bool = false,
        authorPillColor: String = "",
        hasSenderInfo: Bool = false,
        hasGiftMessage: Bool = false,
        actions: [Value] = [],
        menuItems: [Value] = [],
        showTopBlockchainInfo: Bool = false,
        showBottomBlockchainInfo: Bool = false,
        showProfileVisibility: Bool = false,
        profileSaved: Bool = false,
        rows: [Value] = []
    ) -> Value {
        let infoSpans: Value = hasSenderInfo ? .list([.record(["text": .string("From Alice"), "size": .double(13), "weight": .string("regular")])]) : .null
        let giftMessage: Value = hasGiftMessage ? .record([
            "avatar": .string("peer:100"),
            "spans": .list([.record(["text": .string("Happy birthday!"), "size": .double(13), "weight": .string("regular")])]),
            "textWidth": .double(96), "textHeight": .double(16),
            "bubbleWidth": .double(122), "bubbleHeight": .double(26),
            "accessibility": .string("Happy birthday!"),
        ]) : .null
        let header: Value = .record([
            "height": .double(240),
            "titleSpans": .list([.record(["text": .string("Plush Pepe #42"), "size": .double(18), "weight": .string("medium")])]),
            "infoText": .string(hasAuthorMenu ? "@telegram" : "Cozy"),
            "infoSpans": infoSpans,
            "hasInfoLink": .bool(hasSenderInfo),
            "hasAuthorMenu": .bool(hasAuthorMenu),
            "authorPillColor": .string(authorPillColor),
            "hasVariants": .bool(hasVariants),
            "variantsSpans": .list(hasVariants ? [.record(["text": .string("View variants"), "size": .double(14), "weight": .string("medium")])] : []),
            "hasOnSale": .bool(hasOnSale),
            "onSaleCaption": hasOnSale ? .record([
                "label": .string("On sale for Stars 500"),
                "width": .double(110),
                "height": .double(18),
                "top": .double(2),
                "spans": .list([.record(["text": .string("On sale for 500"), "size": .double(12), "weight": .string("regular")])]),
                "icon": .record(["name": .string("starGiftNft:onSaleCurrency:stars"), "x": .double(65), "y": .double(2), "width": .double(16), "height": .double(14)])
            ]) : .null,
            "onSalePillHeight": .double(22),
            "stacksOnSaleAboveInfo": .bool(hasOnSale && hasSenderInfo),
            "giftMessage": giftMessage,
            "giftMessageHeight": .double(hasGiftMessage ? 36 : 0),
            "backdropKey": .string("uniqueGiftBackdrop:1,2,3,0,f,h,96.0"),
            "modelKey": .string("starGiftNft:model"),
            "modelRev": .int(1),
            "avatarKey": .string(mode == "previewWear" ? "peer:1" : ""),
            "wearTooltip": .string("Plush Pepe #42"),
            "glassTint": .string("#112233ff"),
            "craftGlassTint": .string("#336699ff"),
            "darkIcon": .bool(false),
            "showCraftButton": .bool(showCraftButton),
            "actions": .list(actions),
            "menuItems": .list(menuItems),
        ])
        return .record([
            "ready": .bool(true),
            "mode": .string(mode),
            "converted": .bool(converted),
            "acceptsOnchainGift": .bool(false),
            "isConfirmingOnchainSale": .bool(isConfirmingOnchainSale),
            "fromManualShow": .bool(fromManualShow),
            "nameEnabled": .bool(nameEnabled),
            "hasToggle": .bool(hasToggle),
            "toggleHasComment": .bool(toggleHasComment),
            "analytics": .string(analytics),
            "okText": .string(okText),
            "okHidden": .bool(okHidden),
            "hasUniqueGift": .bool(hasUniqueGift),
            "hasProfileMenu": .bool(hasProfileMenu),
            "header": header,
            "explorerLink": .string("https://tonviewer.com/example"),
            "showTopBlockchainInfo": .bool(showTopBlockchainInfo),
            "showBottomBlockchainInfo": .bool(showBottomBlockchainInfo),
            "showProfileVisibility": .bool(showProfileVisibility),
            "profileSaved": .bool(profileSaved),
            "table": .record(["leftWidth": .double(96), "rows": .list(rows)]),
        ])
    }

    private func makeCraftChance(index: Int, kind: String, percent: Int) -> Value {
        .record([
            "id": .string("c\(index)"),
            "index": .int(index),
            "x": .double(Double(110 + index * 60)),
            "y": .double(264),
            "percent": .int(percent),
            "ring": .double(Double(percent) / 100),
            "pill": .string("\(percent)%"),
            "pillW": .double(32),
            "pillH": .double(14),
            "kind": .string(kind),
            "colors": .list(kind == "backdrop" ? [.string("#336699ff"), .string("#336699ff")] : []),
            "image": .string(kind == "backdrop" ? "" : "giftCrafting:pattern:7"),
        ])
    }

    private func makeLostGift(id: String, x: Double) -> Value {
        .record([
            "id": .string(id),
            "x": .double(x),
            "title": .string("Plush Pepe #\(id)"),
            "backdrop": .string(""),
            "sticker": .string(""),
            "glassTint": .string(""),
            "ribbonArt": .string("giftCrafting:ribbonArt"),
            "ribbonText": .string("giftCrafting:ribbonText:#1"),
        ])
    }

    private func makeCraftState(chances: [Value], enabled: Bool = true, failed: Bool = false, lost: [Value] = []) -> Value {
        let title = failed ? "Craft another gift" : "Craft Plush Pepe #42"
        return .record([
            "width": .double(340),
            "height": .double(420),
            "failed": .bool(failed),
            "sure": .bool(false),
            "liquid": .bool(false),
            "title": .string("Gift Crafting"),
            "desc": .list([.record(["text": .string("Combine gifts"), "size": .double(13), "weight": .string("regular"), "color": .string("#ffffffb3")])]),
            "descSpoken": .string("Combine gifts"),
            "descY": .double(224),
            "chances": .list(chances),
            "variants": .list([.record(["text": .string("View all models"), "size": .double(12), "weight": .string("medium"), "color": .string("#ffffffff")])]),
            "variantsLabel": .string("View all models"),
            "vx": .double(100),
            "vy": .double(330),
            "vw": .double(140),
            "vh": .double(26),
            "vtx": .double(8),
            "vty": .double(3),
            "vcx": .double(120),
            "vcy": .double(8),
            "vfill": .string("#253144"),
            "vborder": .string("#3b4a63"),
            "craftY": .double(371),
            "button": .record([
                "title": .string(title),
                "subtitle": .string(failed ? "" : "Success chance 40%"),
                "label": .string(title),
                "enabled": .bool(enabled),
                "colors": .list([.string("#3390ecff"), .string("#2a7ad0ff")]),
                "titleColor": .string("#ffffffff"),
                "subtitleColor": .string("#ffffffcc"),
                "sub": .bool(!failed),
            ]),
            "failedTitle": .string(failed ? "Crafting failed" : ""),
            "failedDesc": .list(failed ? [.record(["text": .string("Gifts lost"), "size": .double(13), "weight": .string("regular"), "color": .string("#E8C1B2ff")])] : []),
            "failedTitleY": .double(219),
            "failedDescY": .double(247),
            "failedGiftsY": .double(300),
            "lost": .list(lost),
        ])
    }

    private func makeNftScreen(_ initial: Value) throws -> (LoomRuntime, NftCalls) {
        let calls = NftCalls()
        let source = try String(contentsOf: starsLoomURL("stars.gift.nft"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("starGiftNft.state") { _, _, update in
            calls.publishState = update
            update(initial)
            return { calls.publishState = nil }
        }
        libraries.implementAction("starGiftNft.trackMode") { args, _ in
            calls.events.append("trackMode \(args[0].text)")
        }
        libraries.implementAction("starGiftNft.dismiss") { args, call in
            calls.events.append("dismiss")
            if calls.closeOnDismiss, let event = args.first?.text, !event.isEmpty {
                call.send(event, [])
            }
        }
        libraries.implementAction("starGiftNft.primary") { args, call in
            calls.events.append("primary")
            if calls.closeOnPrimary, let event = args.first?.text, !event.isEmpty {
                call.send(event, [])
            }
        }
        libraries.implementAction("starGiftNft.toggleName") { _, _ in
            calls.events.append("toggleName")
        }
        libraries.implementAction("starGiftNft.toggleProfileVisibility") { _, _ in
            calls.events.append("toggleProfileVisibility")
        }
        libraries.implementAction("starGiftNft.action") { args, call in
            let id = args.first?.text ?? ""
            calls.events.append("action \(id)")
            if calls.closeOnAction, args.count > 1, !args[1].text.isEmpty {
                call.send(args[1].text, [])
            }
        }
        libraries.implementAction("starGiftNft.openCraftAbout") { _, _ in
            calls.events.append("openCraftAbout")
        }
        libraries.implementAction("starGiftNft.startCrafting") { _, _ in
            calls.events.append("startCrafting")
        }
        libraries.implementAction("starGiftNft.showModels") { args, _ in
            calls.events.append("showModels \(args.first?.text ?? "")")
        }
        libraries.implementAction("starGiftNft.openValue") { _, _ in
            calls.events.append("openValue")
        }
        libraries.implementAction("starGiftNft.openSender") { _, _ in
            calls.events.append("openSender")
        }
        libraries.implementAction("starGiftNft.openAuthorMenu") { _, _ in
            calls.events.append("openAuthorMenu")
        }
        libraries.implementAction("starGiftNft.openProfileMenu") { _, _ in
            calls.events.append("openProfileMenu")
        }
        libraries.implementAction("starGiftNft.openTablePeer") { args, _ in
            calls.events.append("openTablePeer \(args.first?.text ?? "")")
        }
        libraries.implementAction("starGiftNft.deleteOriginalInfo") { _, _ in
            calls.events.append("deleteOriginalInfo")
        }
        libraries.implementAction("navigate.link") { args, _ in
            calls.events.append("link \(args[0].text)")
        }
        libraries.implementAction("starGiftNft.openOnSale") { _, _ in
            calls.events.append("openOnSale")
        }
        libraries.implementSource("giftCrafting.state") { _, _, update in
            calls.publishCraft = update
            return { calls.publishCraft = nil }
        }
        libraries.implementAction("giftCrafting.dismiss") { _, _ in
            calls.events.append("craftDismiss")
        }
        libraries.implementAction("giftCrafting.info") { _, _ in
            calls.events.append("craftInfo")
        }
        libraries.implementAction("giftCrafting.models") { _, _ in
            calls.events.append("craftModels")
        }
        libraries.implementAction("giftCrafting.chance") { args, _ in
            calls.events.append("craftChance \(args.first?.asInt ?? -1)")
        }
        libraries.implementAction("giftCrafting.craft") { _, _ in
            calls.events.append("craft")
        }
        libraries.implementAction("ui.toast") { args, _ in
            calls.events.append("toast \(args[0].text)")
        }
        libraries.implementAction("ui.menu") { args, _ in
            calls.events.append("menu \(args[0].text)")
            calls.menuItems = args[1]
        }
        libraries.implementAction("ui.done") { _, _ in
            calls.events.append("done")
        }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["background"], .string("card"))
        XCTAssertEqual(document.meta["modalBackground"], .string("none"))

        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return (runtime, calls)
    }

    func testProfileQuickLookRoutesToSharedMenuAndStandaloneKeepsNativeItems() throws {
        let (runtime, calls) = try makeNftScreen(makeNftState(hasProfileMenu: true))
        calls.events.removeAll()
        try tap(runtime, "actionsButton")
        XCTAssertEqual(calls.events, ["openProfileMenu"])
        calls.publishState?(makeNftState(hasProfileMenu: false, menuItems: [["id": "sell", "title": "Sell"]]))
        _ = runtime.flush()
        calls.events.removeAll()
        try tap(runtime, "actionsButton")
        XCTAssertEqual(calls.events, ["menu headerMenu"])
        XCTAssertEqual(calls.menuItems, .list([.record(["id": "sell", "title": "Sell"])]))
    }

    private final class NftCalls {
        var events: [String] = []
        var menuItems: Value = .null
        var publishState: ((Value) -> Void)?
        var publishCraft: ((Value) -> Void)?
        var closeOnDismiss = true
        var closeOnPrimary = false
        var closeOnAction = false
    }

    func testNftQuickLookActionsTableMenuAndLinks() throws {
        let actionTransfer: Value = .record([
            "id": .string("transfer"),
            "icon": .string("starGiftNftIcon:transfer:light"),
            "titleSpans": .list([.record(["text": .string("Transfer"), "size": .double(13), "weight": .string("regular")])]),
            "label": .string("Transfer"),
            "useGlass": .bool(true),
            "fill": .string("#ffffff33"),
        ])
        let actionWear: Value = .record([
            "id": .string("wear"),
            "icon": .string("starGiftNftIcon:wear:light"),
            "titleSpans": .list([.record(["text": .string("Wear"), "size": .double(13), "weight": .string("regular")])]),
            "label": .string("Wear"),
            "useGlass": .bool(false),
            "fill": .string("#ffffff33"),
        ])
        let rows: [Value] = [
            .record([
                "id": .string("owner"),
                "left": .string("Owner"),
                "value": .string(""),
                "valueColor": .string("text"),
                "spans": .list([.record(["text": .string("Alice"), "link": .string("owner")])]),
                "maxLines": .int(1),
                "leftAvatar": .string("peer:100"),
                "rightStatus": .string("starGiftNft:status:100"),
                "rightStatusWidth": .int(16),
                "badge": .null,
                "canDelete": .bool(false),
                "minHeight": .int(40),
            ]),
            .record([
                "id": .string("model.0"),
                "left": .string("Model"),
                "value": .string("Cozy"),
                "valueColor": .string("text"),
                "spans": .null,
                "maxLines": .int(0),
                "leftAvatar": .string(""),
                "rightStatus": .string(""),
                "rightStatusWidth": .int(0),
                "badge": .record(["text": .string("0.5%"), "color": .string("#007affff"), "bg": .string("#007aff33"), "action": .string("models")]),
                "canDelete": .bool(false),
                "minHeight": .int(40),
            ]),
            .record([
                "id": .string("value"),
                "left": .string("Value"),
                "value": .string("$120"),
                "valueColor": .string("text"),
                "spans": .null,
                "maxLines": .int(0),
                "leftAvatar": .string(""),
                "rightStatus": .string(""),
                "rightStatusWidth": .int(0),
                "badge": .record(["text": .string("Details"), "color": .string("#007affff"), "bg": .string("#007aff33"), "action": .string("value")]),
                "canDelete": .bool(false),
                "minHeight": .int(40),
            ]),
            .record([
                "id": .string("originalInfo"),
                "left": .string(""),
                "value": .string(""),
                "valueColor": .string("text"),
                "spans": .list([.record(["text": .string("Gift from Bob"), "link": .string("peer:200")])]),
                "maxLines": .int(0),
                "leftAvatar": .string(""),
                "rightStatus": .string(""),
                "rightStatusWidth": .int(0),
                "badge": .null,
                "canDelete": .bool(true),
                "minHeight": .int(40),
            ]),
        ]
        let menuItems: [Value] = [
            .record(["id": .string("copyLink"), "title": .string("Copy Link"), "icon": .string("menu_copy_link")]),
            .record(["id": .string("transfer"), "title": .string("Transfer"), "icon": .string("menu_replace")]),
        ]
        let state = makeNftState(
            okText: "Buy for 500",
            showCraftButton: true,
            hasOnSale: true,
            hasSenderInfo: true,
            hasGiftMessage: true,
            actions: [actionTransfer, actionWear],
            menuItems: menuItems,
            showTopBlockchainInfo: true,
            showBottomBlockchainInfo: true,
            showProfileVisibility: true,
            profileSaved: true,
            rows: rows
        )
        let (runtime, calls) = try makeNftScreen(state)

        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Buy for 500"), "enabled": .bool(true), "destructive": .bool(false), "hidden": .bool(false), "collapsed": .bool(false)]))
        XCTAssertTrue(calls.events.contains("trackMode gifts.unique"))
        XCTAssertNotNil(find(runtime, "attributesTable"))
        XCTAssertNotNil(find(runtime, "ownerActions"))
        let headerMessage = try XCTUnwrap(find(runtime, "headerMessage"))
        var caption: Element?
        var artwork: Element?
        headerMessage.forEachDescendant { element in
            if element.kind == .text { caption = element }
            if element.style.image == "starGiftNft:messageBubble" { artwork = element }
        }
        XCTAssertEqual(caption?.style.accessibilityRole, "staticTextValue")
        XCTAssertEqual(caption?.style.accessibilityValue, .string("Happy birthday!"))
        XCTAssertEqual(artwork?.style.accessibilityRole, "none")
        let transferTile = try XCTUnwrap(find(runtime, "action.transfer"))
        if case let .record(glass) = transferTile.style.backdrop {
            XCTAssertEqual(glass["tint"]?.asString, "#336699ff")
        } else {
            XCTFail("expected glass backdrop on action.transfer")
        }
        XCTAssertEqual(transferTile.style.pressScale, 1)
        let wearTile = try XCTUnwrap(find(runtime, "action.wear"))
        XCTAssertEqual(wearTile.style.pressScale, 1.03)
        let backdrop = try XCTUnwrap(find(runtime, "headerBackdrop"))
        XCTAssertEqual(backdrop.kind, .image)
        XCTAssertEqual(backdrop.style.image, "uniqueGiftBackdrop:1,2,3,0,f,h,96.0")

        try tap(runtime, "action.transfer")
        try tap(runtime, "action.wear")
        try tap(runtime, "craftButton")
        let salePill = try XCTUnwrap(find(runtime, "onSalePill"))
        XCTAssertEqual(salePill.style.width, 126)
        XCTAssertEqual(salePill.style.height, 22)
        XCTAssertEqual(salePill.style.accessibilityLabel, "On sale for Stars 500")
        var saleIcon: Element?
        salePill.forEachDescendant { if $0.style.image == "starGiftNft:onSaleCurrency:stars" { saleIcon = $0 } }
        XCTAssertEqual(saleIcon?.style.width, 16)
        XCTAssertEqual(saleIcon?.style.height, 14)
        try tap(runtime, "onSalePill")
        try tap(runtime, "headerSender")
        try tap(runtime, "messageAvatar")
        try tap(runtime, "badge.model.0")
        try tap(runtime, "badge.value")
        try tap(runtime, "deleteOriginalInfo")
        try tap(runtime, "actionsButton")
        XCTAssertEqual(calls.menuItems.asList?.count, 2)

        XCTAssertTrue(runtime.handle("headerMenu", [.string("copyLink")]))
        _ = runtime.flush()

        let vis = try XCTUnwrap(find(runtime, "profileVisibility"))
        runtime.perform(action: try XCTUnwrap(vis.style.onLink), on: vis, arguments: [.string("toggle")])
        let topChain = try XCTUnwrap(find(runtime, "topBlockchainInfo"))
        runtime.perform(action: try XCTUnwrap(topChain.style.onLink), on: topChain, arguments: [.string("explorer")])
        let bottomChain = try XCTUnwrap(find(runtime, "bottomBlockchainInfo"))
        runtime.perform(action: try XCTUnwrap(bottomChain.style.onLink), on: bottomChain, arguments: [.string("explorer")])
        _ = runtime.flush()

        XCTAssertTrue(calls.events.contains("action transfer"))
        XCTAssertTrue(calls.events.contains("action wear"))
        XCTAssertTrue(calls.events.contains("openCraftAbout"))
        XCTAssertTrue(calls.events.contains("openOnSale"))
        XCTAssertEqual(calls.events.filter { $0 == "openSender" }.count, 2)
        XCTAssertTrue(calls.events.contains("showModels models"))
        XCTAssertTrue(calls.events.contains("openValue"))
        XCTAssertTrue(calls.events.contains("deleteOriginalInfo"))
        XCTAssertTrue(calls.events.contains("menu headerMenu"))
        XCTAssertTrue(calls.events.contains("action copyLink"))
        XCTAssertTrue(calls.events.contains("toggleProfileVisibility"))
        XCTAssertEqual(calls.events.filter { $0 == "link https://tonviewer.com/example" }.count, 2)

        XCTAssertTrue(runtime.handle("tableLink", [.string("peer:200")]))
        XCTAssertTrue(runtime.handle("tableLink", [.string("https://tonviewer.com/owner")]))
        _ = runtime.flush()
        XCTAssertTrue(calls.events.contains("openTablePeer peer:200"))
        XCTAssertTrue(calls.events.contains("link https://tonviewer.com/owner"))

        calls.closeOnPrimary = true
        XCTAssertTrue(runtime.handle("primary"))
        drainMain(runtime)
        XCTAssertTrue(calls.events.contains("primary"))
        XCTAssertTrue(calls.events.contains("done"))
    }

    func testNftModesUpgradeWearCraftAndConfirmingGuard() throws {
        let upgradeState = makeNftState(
            mode: "upgrade",
            converted: false,
            nameEnabled: true,
            hasToggle: true,
            toggleHasComment: true,
            analytics: "gifts.upgrade",
            okText: "Upgrade for 25 Stars",
            hasUniqueGift: false,
            hasVariants: true
        )
        let (runtime, calls) = try makeNftScreen(upgradeState)

        XCTAssertNotNil(find(runtime, "variantsPill"))
        XCTAssertNotNil(find(runtime, "nameToggle"))
        XCTAssertNil(find(runtime, "actionsButton"))
        try tap(runtime, "variantsPill")
        try tap(runtime, "nameToggle")
        XCTAssertTrue(calls.events.contains("showModels models"))
        XCTAssertTrue(calls.events.contains("toggleName"))

        let wearState = makeNftState(
            mode: "previewWear",
            converted: false,
            analytics: "gifts.wear_preview",
            okText: "Start Wearing"
        )
        try XCTUnwrap(calls.publishState)(wearState)
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime, "headerAvatar"))
        XCTAssertNotNil(find(runtime, "wearTitle"))
        XCTAssertNil(find(runtime, "actionsButton"))
        try tap(runtime, "wearBadge")
        XCTAssertTrue(calls.events.contains("toast Plush Pepe #42"))

        let aboutCraft = makeNftState(
            mode: "aboutCraft",
            converted: true,
            fromManualShow: false,
            analytics: "gifts.craft_about",
            okText: "",
            okHidden: true
        )
        try XCTUnwrap(calls.publishState)(aboutCraft)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string(""), "enabled": .bool(false), "destructive": .bool(false), "hidden": .bool(true), "collapsed": .bool(true)]))
        XCTAssertTrue(calls.events.contains("trackMode gifts.craft_about"))
        XCTAssertNotNil(find(runtime, "craftFeatures"))
        try tap(runtime, "craftStartButton")
        XCTAssertTrue(calls.events.contains("startCrafting"))

        let craftingState = makeNftState(
            mode: "crafting",
            converted: true,
            analytics: "gifts.craft",
            okText: "",
            okHidden: true
        )
        try XCTUnwrap(calls.publishState)(craftingState)
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime, "craftingArea"))
        XCTAssertNil(find(runtime, "dismiss"))
        XCTAssertTrue(calls.events.contains("trackMode gifts.craft"))

        let chances: [Value] = [
            makeCraftChance(index: 0, kind: "backdrop", percent: 40),
            makeCraftChance(index: 1, kind: "pattern", percent: 25),
        ]
        try XCTUnwrap(calls.publishCraft)(makeCraftState(chances: chances))
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime, "craftingCube"))
        XCTAssertNotNil(find(runtime, "craftingTitle"))
        XCTAssertNotNil(find(runtime, "craftingDescription"))
        XCTAssertNotNil(find(runtime, "craftingChance.c0"))
        XCTAssertNotNil(find(runtime, "craftingChance.c1"))
        XCTAssertNotNil(find(runtime, "craftingVariants"))
        XCTAssertNil(find(runtime, "craftingFailedContainer"))
        try tap(runtime, "craftingChance.c1")
        XCTAssertTrue(calls.events.contains("craftChance 1"))
        try tap(runtime, "craftingVariants")
        XCTAssertTrue(calls.events.contains("craftModels"))
        try tap(runtime, "craftingInfo")
        XCTAssertTrue(calls.events.contains("craftInfo"))
        try tap(runtime, "craftingDismiss")
        XCTAssertTrue(calls.events.contains("craftDismiss"))
        try tap(runtime, "craftingButton")
        XCTAssertEqual(calls.events.filter { $0 == "craft" }.count, 1)

        try XCTUnwrap(calls.publishCraft)(makeCraftState(chances: chances, enabled: false))
        _ = runtime.flush()
        try tap(runtime, "craftingButton")
        XCTAssertEqual(calls.events.filter { $0 == "craft" }.count, 1)

        let lost: [Value] = [
            makeLostGift(id: "g0", x: 76),
            makeLostGift(id: "g1", x: 148),
        ]
        try XCTUnwrap(calls.publishCraft)(makeCraftState(chances: chances, failed: true, lost: lost))
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime, "craftingFailedContainer"))
        XCTAssertNotNil(find(runtime, "craftingFailedTitle"))
        XCTAssertNotNil(find(runtime, "craftingFailedGifts"))
        XCTAssertNotNil(find(runtime, "craftingLost.g0"))
        XCTAssertNotNil(find(runtime, "craftingLost.g1"))
        try tap(runtime, "craftingChance.c0")
        XCTAssertFalse(calls.events.contains("craftChance 0"))
        try tap(runtime, "craftingVariants")
        XCTAssertEqual(calls.events.filter { $0 == "craftModels" }.count, 1)
        try tap(runtime, "craftingButton")
        XCTAssertEqual(calls.events.filter { $0 == "craft" }.count, 2)

        let confirmingState = makeNftState(
            mode: "quickLook",
            converted: true,
            isConfirmingOnchainSale: true,
            okText: "Waiting for Confirmation"
        )
        try XCTUnwrap(calls.publishState)(confirmingState)
        _ = runtime.flush()
        let beforePrimary = calls.events.count
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events.count, beforePrimary)

        let authorState = makeNftState(hasAuthorMenu: true, authorPillColor: "#11223366")
        try XCTUnwrap(calls.publishState)(authorState)
        _ = runtime.flush()
        try tap(runtime, "headerAuthor")
        XCTAssertTrue(calls.events.contains("openAuthorMenu"))

        try tap(runtime, "dismiss")
        XCTAssertTrue(calls.events.contains("dismiss"))
        XCTAssertTrue(calls.events.contains("done"))
    }

    func testSellScreenFilteringConversionValidationAndSubmit() throws {
        final class SellCalls {
            var events: [String] = []
            var publishFloor: ((Value) -> Void)?
            var result: Value = .null
        }
        let calls = SellCalls()
        let source = try String(contentsOf: starsLoomURL("stars.gift.sell"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("starGiftSell.floorPrice") { _, _, update in
            calls.publishFloor = update
            update(.null)
            return { calls.publishFloor = nil }
        }
        libraries.implement("starGiftSell.filterTonInput") { args in
            let amount = args[0].text.replacingOccurrences(of: ",", with: ".")
            return .string(String(amount.filter { ("0"..."9").contains($0) || $0 == "." }))
        }
        libraries.implement("starGiftSell.convert") { args in
            let raw = args.first?.asString ?? ""
            let from = args.count > 1 ? (args[1].asString ?? "stars") : "stars"
            let v = Double(raw) ?? 0
            return .string(from == "stars" ? "\(v / 100.0)" : "\(Int(v * 100.0))")
        }
        libraries.implement("starGiftSell.quote") { args in
            let raw = args.first?.asString ?? ""
            let currency = args.count > 1 ? (args[1].asString ?? "stars") : "stars"
            let v = Double(raw) ?? 0
            let valid = currency == "ton" ? (v >= 1 && v <= 10000) : (v >= 125 && v <= 100000)
            let usd = v > 0 ? "~$\(Int(v))" : ""
            return .record([
                "amount": valid ? .int(Int(v * (currency == "ton" ? 1_000_000_000 : 1))) : .null,
                "usd": .string(usd),
                "proceeds": .string(v > 0 ? raw : "80%"),
            ])
        }
        libraries.implementAction("ui.shake") { args, _ in
            calls.events.append("shake \(args[0].text)")
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.result = args[0]
            calls.events.append("done")
        }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "Star.Nft.Sell.Title")
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["analytics"], .string("gifts.sale"))

        let runtime = LoomRuntime(document: document, initialState: [
            "amountText": .string(""),
            "currency": .string("stars"),
            "isUpdating": .bool(true),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()

        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Star.Nft.Sell.Button.Update"), "enabled": .bool(true), "destructive": .bool(false)]))
        XCTAssertNil(find(runtime, "usd"))
        XCTAssertNil(find(runtime, "floorPrice"))

        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["shake amount"])

        let field = try XCTUnwrap(find(runtime, "amount"))
        runtime.writeBinding(field, .string("500abc"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("500"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "usd")).style.text, "~$500")

        try XCTUnwrap(calls.publishFloor)(.int(250))
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime, "floorPrice"))

        try tap(runtime, "onlyTon")
        XCTAssertEqual(runtime.value(of: "currency"), .string("ton"))
        XCTAssertEqual(runtime.value(of: "amountText"), .string("5.0"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "currencyIcon")).style.image, "starGiftSell:ton")

        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.result, .record(["amount": .int(5_000_000_000), "currency": .string("ton")]))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["shake amount", "done"])
    }

    func testAddMessagePreviewToggleOverLimitAndSend() throws {
        final class AddMessageCalls {
            var events: [String] = []
            var allowSend = false
            var publishDraft: ((Value) -> Void)?
        }
        let calls = AddMessageCalls()
        let source = try String(contentsOf: starsLoomURL("stars.gift.add_message"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        func draftValue(counter: String, counterColor: String) -> Value {
            .record([
                "backdrop": .string("uniqueGiftBackdrop:1,2,3,0,,m,98.0,20.0"),
                "senderName": .string("Me"),
                "titleText": .string("Plush Pepe #42"),
                "titleColor": .string("#ffffffcc"),
                "avatar": .string("peer:1"),
                "messageBody": .record([
                    "spans": .list([.record(["text": .string("Your message"), "size": .double(13), "weight": .string("regular")])]),
                    "textWidth": .double(90), "textHeight": .double(16),
                    "bubbleWidth": .double(116), "bubbleHeight": .double(36),
                    "accessibility": .string("Your message"),
                ]),
                "messageAccessibility": .string("Your message"),
                "inputHeight": .double(56),
                "input": .record([
                    "capsuleHeight": .double(36), "rowHeight": .double(36),
                    "textHeight": .double(18), "textTop": .double(9),
                    "emojiWidth": .double(24), "emojiHeight": .double(24),
                    "counter": .string(counter), "counterColor": .string(counterColor),
                    "sendColor": .string("#2481cc"), "sendIcon": .string("starGiftAddMessage:send:#ffffffff"),
                ]),
                "ribbonGlass": .bool(true),
            ])
        }
        libraries.implementSource("starGiftAddMessage.draft") { _, _, update in
            calls.publishDraft = update
            update(draftValue(counter: "", counterColor: "#ffffff"))
            return { calls.publishDraft = nil }
        }
        libraries.implementAction("starGiftAddMessage.send") { args, call in
            calls.events.append("send \(args[1].isTruthy)")
            call.send(args[0].text, [.bool(calls.allowSend)])
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.events.append(args.first == .bool(true) ? "sent" : "dismissed")
        }
        libraries.implementAction("ui.shakeWhole") { args, _ in
            calls.events.append("shake \(args[0].text)")
        }
        libraries.implementAction("starGiftAddMessage.pickEmoji") { args, _ in
            calls.events.append("pickEmoji \(args[0].text)")
        }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["returnKey"], .string("send"))
        XCTAssertEqual(document.meta["analytics"], .string("gifts.purchase_message"))

        let strings = DefaultEnvironment(strings: ["Chat.Service.StarGift.From": "Gift from %@"])
        let runtime = LoomRuntime(document: document, environment: strings, initialState: ["isPublic": .bool(false)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertEqual(try XCTUnwrap(find(runtime, "previewFrom")).style.text, "Gift from Me")
        XCTAssertEqual(try XCTUnwrap(find(runtime, "previewTitle")).style.text, "Plush Pepe #42")
        let previewMessage = try XCTUnwrap(find(runtime, "previewMessage"))
        var caption: Element?
        previewMessage.forEachDescendant { element in
            if element.kind == .text { caption = element }
        }
        XCTAssertEqual(caption?.style.accessibilityRole, "staticTextValue")
        XCTAssertEqual(caption?.style.accessibilityValue, .string("Your message"))
        let backdrop = try XCTUnwrap(find(runtime, "backdrop"))
        XCTAssertEqual(backdrop.kind, .image)
        XCTAssertEqual(backdrop.style.image, "uniqueGiftBackdrop:1,2,3,0,,m,98.0,20.0")

        XCTAssertNil(find(runtime, "limitCounter"))
        try XCTUnwrap(calls.publishDraft)(draftValue(counter: "-3", counterColor: "#fff4f2"))
        let counter = try XCTUnwrap(find(runtime, "limitCounter"))
        XCTAssertEqual(counter.style.text, "-3")
        XCTAssertEqual(counter.style.foreground, ColorRef(string: "#fff4f2"))
        XCTAssertEqual(counter.style.accessibilityRole, "staticTextValue")
        XCTAssertEqual(counter.style.accessibilityValue, .string("-3"))
        try XCTUnwrap(calls.publishDraft)(draftValue(counter: "", counterColor: "#ffffff"))
        XCTAssertNil(find(runtime, "limitCounter"))

        try tap(runtime, "publicToggle")
        XCTAssertEqual(runtime.value(of: "isPublic"), .bool(true))

        try tap(runtime, "sendNow")
        XCTAssertEqual(calls.events, ["send true", "shake inputBar"])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))

        try tap(runtime, "emojiButton")
        XCTAssertEqual(calls.events.last, "pickEmoji emojiButton")
        try tap(runtime, "sendButton")
        XCTAssertEqual(Array(calls.events.suffix(2)), ["send true", "shake inputBar"])

        calls.allowSend = true
        try tap(runtime, "sendNow")
        XCTAssertEqual(Array(calls.events.suffix(2)), ["send true", "sent"])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))

        let countAfterSubmit = calls.events.count
        XCTAssertTrue(runtime.handle("send"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events.count, countAfterSubmit)

        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.events.last, "dismissed")
    }
}
