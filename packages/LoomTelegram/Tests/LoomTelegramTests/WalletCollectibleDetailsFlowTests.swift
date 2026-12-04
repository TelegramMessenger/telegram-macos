import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class WalletCollectibleDetailsFlowTests: XCTestCase {
    static let legacyPaging = [
        "Left arrow (keyCode 123, any modifiers) shows the previous collectible and is swallowed: LoomScreenController routes Left at .modal with any modifiers as on key(\"left\"), which calls walletCollectible.previous() without ui.pass(): testArrowKeysPageAndEveryOtherKeyGoesOn",
        "Right arrow (keyCode 124, any modifiers) shows the next collectible and is swallowed: on key(\"right\") calls walletCollectible.next() without ui.pass(): testArrowKeysPageAndEveryOtherKeyGoesOn",
        "Every other key goes on to the window (the monitor returns the event): Up, Down, Tab, Escape and Cmd+0...9 call ui.pass(): testArrowKeysPageAndEveryOtherKeyGoesOn",
        "A three-finger swipe (NSEvent .swipe) with deltaX > 0 shows the previous collectible and with deltaX < 0 the next, swallowed; deltaX 0 goes on: LoomScreenController's .swipe window handler sends on swipe(-1) or on swipe(1) and skips deltaX 0, and on swipe calls previous()/next() without ui.pass(): testThreeFingerSwipePagesBothWays",
        "At the first collectible Left and a previous swipe are still swallowed and it stays shown; at the last Right and a next swipe are still swallowed and it stays shown (WalletCollectibleDetailsSession.previous()/next() guard currentIndex as legacy did, and next() still runs fetchGiftTraits and loadMoreIfNeeded): testPagingIsTakenAndClampedAtBothEnds",
        "Paging replaces the shown collectible in place, with no slide: the legacy rows keep their stable ids and update through the animated table diff, and the hero drops the old model and fades the new artwork in as it loads (ImageView.animates); the screen redraws from walletCollectible.state() and the hero Media reloads by its key: testPagingIsTakenAndClampedAtBothEnds",
        "Paging works only while the modal is shown in its window (legacy isActive until willDisappear, result.modal, event.window === context.window): LoomScreenController installs the key and .swipe handlers on its window in viewDidAppear and removes them in viewWillDisappear",
    ]

    private final class Stubs {
        var calls: [String] = []
        var menuItems: [LoomRecord] = []
        var update: ((Value) -> Void)?
        var subscribedWidths: [Value] = []
        var cancelledSubscriptions = 0
        var confirmEvent: String?
        var transferEvent: String?
        var profileEvent: String?
        var cardEvent: String?
        var restrictEvent: String?
        var doneValues: [Value] = []
    }

    private func row(_ id: String, label: String, value: String, isAddress: Bool = false, badgeText: String = "", badgeColor: String = "", actionTitle: String = "", tapKind: String = "", tapArg: String = "") -> Value {
        .record([
            "id": .string(id),
            "label": .string(label),
            "value": .string(value),
            "isAddress": .bool(isAddress),
            "valueSpans": .list(isAddress ? [.record(["text": .string(value), "color": .string("text")])] : []),
            "valueWidth": .double(200),
            "height": .double(38),
            "badgeText": .string(badgeText),
            "badgeColor": .string(badgeColor),
            "badgeWidth": .double(badgeText.isEmpty ? 0 : 40),
            "badgeHeight": .double(badgeText.isEmpty ? 0 : 18),
            "badgeOffset": .double(-1),
            "actionTitle": .string(actionTitle),
            "actionWidth": .double(actionTitle.isEmpty ? 0 : 72),
            "actionOffset": .double(-1),
            "tapKind": .string(tapKind),
            "tapArg": .string(tapArg),
        ])
    }

    private func action(_ id: String, restricted: Bool = false) -> Value {
        .record([
            "id": .string(id),
            "icon": .string("icon.walletCollectible.\(id).white"),
            "restricted": .bool(restricted),
            "title": .string(id),
            "titleSpans": .list([.record(["text": .string(id), "host": .string("collectible-action-" + id), "gen": .int(1)])]),
            "width": .double(120),
            "offset": .double(-0.25),
            "smoothText": .bool(false),
            "iconWidth": .double(30), "iconHeight": .double(30),
            "iconLeft": .double(45), "iconTop": .double(5),
            "textWidth": .double(77), "textHeight": .double(38),
            "textLeft": .double(22), "textTop": .double(39),
        ])
    }

    private func giftState(
        allowsTrading: Bool = true,
        hasListing: Bool = false,
        ownListing: Bool = false,
        needsTopUp: Bool = false,
        transferRoute: String = "transfer",
        cardActions: [String] = [],
        displayedOnProfile: Bool? = true,
        actions: [Value]? = nil,
        rows: [Value]? = nil
    ) -> Value {
        let defaultActions: [Value] = actions ?? (
            hasListing
                ? [action(ownListing ? "manageListing" : "viewOnFragment")] + cardActions.map { action($0, restricted: $0 == "restrictedColor") }
                : (cardActions.isEmpty ? [action("transfer"), action("sell")] : [action("transfer")] + cardActions.map { action($0, restricted: $0 == "restrictedColor") })
        )
        let defaultRows: [Value] = rows ?? [
            row("type", label: "Type", value: "Collectible Gift"),
            row("address", label: "Address", value: "EQabc", isAddress: true, tapKind: "copyAddress"),
            row("collection", label: "Collection", value: "Plush Pepe", tapKind: "openCollection"),
            row("owner", label: ownListing ? "Seller Address" : "Owner", value: "UQowner", isAddress: true, tapKind: "copyOwner"),
            row("trait_model", label: "Model", value: "Golden", badgeText: "0.5%", badgeColor: "accent", tapKind: "openTrait", tapArg: "model"),
            row("trait_backdrop", label: "Backdrop", value: "Midnight", tapKind: "openTrait", tapArg: "backdrop"),
            row("trait_symbol", label: "Symbol", value: "Crown", tapKind: "openTrait", tapArg: "symbol"),
            row("availability", label: "Availability", value: "100/500 issued"),
            row("value", label: "Value", value: "~$1,500", actionTitle: "Learn More", tapKind: "openValue"),
        ]
        return .record([
            "ready": .bool(true),
            "hasCollectible": .bool(true),
            "isGift": .bool(true),
            "allowsTrading": .bool(allowsTrading),
            "hasListing": .bool(hasListing),
            "ownListing": .bool(ownListing),
            "usesGlass": .bool(false),
            "address": .string("EQabc"),
            "displayAddress": .string("EQabc"),
            "ownerDisplayAddress": .string("UQowner"),
            "walletAddress": .string("UQwallet"),
            "needsTopUp": .bool(needsTopUp),
            "transferRoute": .string(transferRoute),
            "titleSpans": .list([.record(["text": .string("Plush Pepe #42"), "size": .int(20), "weight": .string("medium"), "color": .string("white")])]),
            "titleSpoken": .string("Plush Pepe #42"),
            "subtitle": .string(hasListing ? "On Sale for 25 TON" : ""),
            "giftStatusSpoken": .string(hasListing ? "On Sale for 25 TON" : ""),
            "giftStatusTextHeight": .int(hasListing ? 15 : 0),
            "giftStatusTint": .list([.double(0.2), .double(0.3), .double(0.4), .double(0.55)]),
            "collectionUrl": .string("https://fragment.com/gifts/plushpepe"),
            "description": .string(""),
            "giftLink": .string("https://t.me/nft/PlushPepe-42"),
            "fragmentUrl": .string("https://fragment.com/gift/PlushPepe-42"),
            "explorerUrl": .string("https://tonscan.org/EQabc"),
            "displayedOnProfile": displayedOnProfile.map(Value.bool) ?? .null,
            "backdropImage": .string("walletCollectible:backdrop:EQabc:0:1:0"),
            "mediaKey": .string("walletCollectible:artwork:EQabc:1:136:1"),
            "mediaSide": .int(hasListing ? 122 : 136),
            "mediaY": .int(hasListing ? 22 : 20),
            "titleTop": .double(177),
            "heroHeight": .double(290),
            "actionHeight": .double(60),
            "headerTint": .string("#2481cc"),
            "actionTint": .string("#2481cc"),
            "giftActionDarkInk": .bool(false),
            "actions": .list(defaultActions),
            "cardActions": .list(cardActions.map(Value.string)),
            "tableColumnWidth": .double(112),
            "rows": .list(defaultRows),
        ])
    }

    private func plainState() -> Value {
        return .record([
            "ready": .bool(true),
            "hasCollectible": .bool(true),
            "isGift": .bool(false),
            "allowsTrading": .bool(true),
            "hasListing": .bool(false),
            "ownListing": .bool(false),
            "usesGlass": .bool(false),
            "address": .string("EQplain"),
            "displayAddress": .string("EQplain"),
            "ownerDisplayAddress": .string(""),
            "walletAddress": .string("UQwallet"),
            "needsTopUp": .bool(false),
            "transferRoute": .string("transfer"),
            "titleSpans": .list([.record(["text": .string("TON Diamond #404"), "size": .int(20), "weight": .string("medium"), "color": .string("text")])]),
            "titleSpoken": .string("TON Diamond #404"),
            "subtitle": .string("TON Diamonds"),
            "collectionUrl": .string("https://getgems.io/diamonds"),
            "description": .string("Handcrafted diamond"),
            "giftLink": .string(""),
            "fragmentUrl": .string(""),
            "explorerUrl": .string("https://tonscan.org/EQplain"),
            "displayedOnProfile": .null,
            "backdropImage": .string(""),
            "mediaKey": .string("walletCollectible:artwork:EQplain:0:164:0"),
            "mediaSide": .int(164),
            "mediaY": .int(56),
            "titleTop": .double(0),
            "heroHeight": .double(0),
            "actionHeight": .double(76),
            "headerTint": .string(""),
            "actionTint": .string("#2481cc"),
            "giftActionDarkInk": .bool(false),
            "actions": .list([action("transfer"), action("sell")]),
            "cardActions": .list([]),
            "tableColumnWidth": .double(100),
            "rows": .list([
                row("type", label: "Type", value: "Collectible"),
                row("address", label: "Address", value: "EQplain", isAddress: true, tapKind: "copyAddress"),
                row("collection", label: "Collection", value: "TON Diamonds", tapKind: "openCollection"),
            ]),
        ])
    }

    private func pages(_ count: Int) -> [Value] {
        (0..<count).map { index in
            guard case var .record(r) = giftState() else { return .null }
            r["address"] = .string("EQ\(index)")
            r["titleSpoken"] = .string("Plush Pepe #\(index)")
            return .record(r)
        }
    }

    private func shownTitle(_ runtime: LoomRuntime) -> String? {
        _ = runtime.flush()
        guard case let .record(r)? = runtime.value(of: "data") else { return nil }
        return r["titleSpoken"]?.text
    }

    private func runtime(_ stubs: Stubs, initial: Value? = nil, pages: [Value] = []) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.collectible.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var snapshot = initial ?? pages.first ?? giftState()
        var index = 0
        libraries.implementSource("walletCollectible.state") { args, _, update in
            stubs.subscribedWidths.append(args.first ?? .null)
            update(snapshot)
            stubs.update = { value in
                snapshot = value
                update(value)
            }
            return {
                stubs.cancelledSubscriptions += 1
                stubs.update = nil
            }
        }
        libraries.implementAction("walletCollectible.previous") { _, _ in
            stubs.calls.append("previous")
            guard index > 0 else { return }
            index -= 1
            stubs.update?(pages[index])
        }
        libraries.implementAction("walletCollectible.next") { _, _ in
            stubs.calls.append("next")
            guard index + 1 < pages.count else { return }
            index += 1
            stubs.update?(pages[index])
        }
        libraries.implementAction("ui.pass") { _, _ in stubs.calls.append("pass") }
        libraries.implementAction("walletCollectible.transfer") { args, _ in
            stubs.transferEvent = args[0].text
            stubs.calls.append("transfer")
        }
        libraries.implementAction("walletCollectible.openTopUp") { args, _ in
            stubs.calls.append("openTopUp:" + args[0].text)
        }
        libraries.implementAction("walletCollectible.openOwnListing") { _, _ in
            stubs.calls.append("openOwnListing")
        }
        libraries.implementAction("walletCollectible.openTrait") { args, _ in
            stubs.calls.append("openTrait:" + args[0].text)
        }
        libraries.implementAction("walletCollectible.openValue") { _, _ in
            stubs.calls.append("openValue")
        }
        libraries.implementAction("walletCollectible.toggleProfile") { args, _ in
            stubs.profileEvent = args[0].text
            stubs.calls.append("toggleProfile")
        }
        libraries.implementAction("walletCollectible.performCardAction") { args, _ in
            stubs.cardEvent = args[1].text
            stubs.calls.append("cardAction:\(args[0].isTruthy)")
        }
        libraries.implementAction("walletCollectible.restrictColor") { args, _ in
            stubs.restrictEvent = args[1].text
            stubs.calls.append("restrictColor:" + args[0].text)
        }
        libraries.implementAction("walletCollectible.copy") { args, _ in
            stubs.calls.append("copy:" + args[0].text)
        }
        libraries.implementAction("walletCollectible.shareLink") { args, _ in
            stubs.calls.append("shareLink:" + args[0].text)
        }
        libraries.implementAction("wallet.confirm") { args, _ in
            stubs.confirmEvent = args[0].text
            stubs.calls.append("confirm:" + args[1].text)
        }
        libraries.implementAction("wallet.openUrl") { args, _ in
            stubs.calls.append("openUrl:" + args[0].text)
        }
        libraries.implementAction("ui.done") { args, _ in
            let value = args.first ?? .null
            stubs.doneValues.append(value)
            stubs.calls.append(value == .null ? "done" : "done:" + value.text)
        }
        libraries.implementAction("ui.toast") { args, _ in
            stubs.calls.append("toast:" + args[0].text)
        }
        libraries.implementAction("ui.menu") { args, _ in
            stubs.calls.append("menu:" + args[0].text)
            stubs.menuItems = (args[1].asList ?? []).compactMap {
                if case let .record(r) = $0 { return r }
                return nil
            }
        }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["header"], .bool(false))
        XCTAssertEqual(document.meta["width"], .int(400))
        XCTAssertEqual(document.meta["button"], .string("Wallet.CollectibleDetailsController.OK"))
        XCTAssertEqual(document.meta["analytics"], .string("wallet.collectible"))
        XCTAssertEqual(document.meta["ready"], .string("data"))

        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil && $0.style.id == id { found = $0 } }
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    func testResizingKeepsLiveCollectibleAndResubscribesWithContentWidth() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, pages: pages(3))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #0")
        XCTAssertEqual(stubs.subscribedWidths, [.int(400)])

        _ = runtime.handle("key", [.string("right")])
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #1")
        runtime.set("viewportWidth", .int(380))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #1")
        XCTAssertEqual(stubs.subscribedWidths, [.int(400), .int(380)])
        XCTAssertEqual(stubs.cancelledSubscriptions, 1)

        _ = runtime.handle("key", [.string("right")])
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #2")
        runtime.set("viewportWidth", .int(400))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #2")
        XCTAssertEqual(stubs.subscribedWidths, [.int(400), .int(380), .int(400)])
        XCTAssertEqual(runtime.activeSubscriptions, 1)
    }

    func testGiftListingStatusRemainsPassiveAndFollowsPaging() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, pages: [giftState(hasListing: true), giftState()])
        let status = try XCTUnwrap(element(runtime, "collectible_status"))
        XCTAssertEqual(status.style.height, 20)
        XCTAssertTrue(status.style.clip)
        XCTAssertEqual(status.style.accessibilityLabel, "On Sale for 25 TON")
        XCTAssertEqual(status.style.accessibilityRole, "button")
        XCTAssertNil(status.style.onTap)

        let surface = try XCTUnwrap(status.children.first)
        guard case let .record(backdrop) = surface.style.backdrop else {
            return XCTFail("Missing listing status material")
        }
        XCTAssertEqual(backdrop["material"], .string("glass"))
        XCTAssertEqual(backdrop["shadow"], .bool(false))
        XCTAssertEqual(backdrop["border"], .bool(true))
        XCTAssertEqual(backdrop["appearance"], .string("dark"))

        runtime.set("viewportWidth", .int(340))
        XCTAssertNotNil(element(runtime, "collectible_status"))
        XCTAssertEqual(runtime.activeSubscriptions, 1)
        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        XCTAssertNil(element(runtime, "collectible_status"))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertNotNil(element(runtime, "collectible_status"))
        XCTAssertEqual(stubs.calls, ["next", "previous"])
    }

    func testGiftDetailsRowsAndPrimaryClose() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)

        XCTAssertNotNil(element(runtime, "collectible_header"))
        XCTAssertNotNil(element(runtime, "collectible_model"))
        XCTAssertNotNil(element(runtime, "collectible_details"))
        XCTAssertNotNil(element(runtime, "collectible_profile"))
        XCTAssertNotNil(element(runtime, "collectible_close"))
        XCTAssertNotNil(element(runtime, "collectible_menu"))
        XCTAssertNil(element(runtime, "collectible_actions"))

        try tap(runtime, "row_address")
        try tap(runtime, "row_owner")
        try tap(runtime, "row_collection")
        try tap(runtime, "row_trait_model")
        try tap(runtime, "row_action_value")
        XCTAssertEqual(stubs.calls, [
            "copy:EQabc",
            "toast:Wallet.Format.AddressCopied",
            "copy:UQowner",
            "toast:Wallet.Format.AddressCopied",
            "openUrl:https://fragment.com/gifts/plushpepe",
            "openTrait:model",
            "openValue",
        ])

        XCTAssertTrue(runtime.handle("primary"))
        try tap(runtime, "collectible_close")
        XCTAssertEqual(stubs.doneValues, [.null, .null])
    }

    func testTransferRoutesTopUpSyncingAndSuccess() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: giftState(needsTopUp: true))

        try tap(runtime, "action_transfer")
        XCTAssertEqual(stubs.calls, ["confirm:Wallet.TransactionController.NotEnoughGramsTitle"])
        XCTAssertTrue(runtime.handle(try XCTUnwrap(stubs.confirmEvent)))
        XCTAssertEqual(stubs.calls.last, "openTopUp:UQwallet")

        stubs.update?(giftState(needsTopUp: false, transferRoute: "unavailable"))
        try tap(runtime, "action_transfer")
        XCTAssertEqual(stubs.calls.last, "toast:Wallet.CollectibleDetailsController.StillSyncing")

        stubs.update?(giftState(needsTopUp: false, transferRoute: "transfer"))
        try tap(runtime, "action_transfer")
        XCTAssertEqual(stubs.calls.last, "transfer")
        XCTAssertTrue(runtime.handle(try XCTUnwrap(stubs.transferEvent), [.string("EQabc")]))
        XCTAssertEqual(stubs.doneValues.last, .string("EQabc"))
    }

    func testListingSellAndOwnListingCloseBeforeOpening() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: giftState(hasListing: false, ownListing: false))

        try tap(runtime, "action_sell")
        XCTAssertEqual(stubs.calls, ["openUrl:https://fragment.com/gift/PlushPepe-42"])

        stubs.calls.removeAll()
        stubs.update?(giftState(hasListing: true, ownListing: true))
        XCTAssertNotNil(element(runtime, "collectible_status"))
        try tap(runtime, "action_manageListing")
        XCTAssertEqual(stubs.calls, ["done", "openOwnListing"])
    }

    func testCardActionsAndRestrictedColorTooltip() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: giftState(cardActions: ["applyColor", "addToCard"]))

        try tap(runtime, "action_applyColor")
        XCTAssertEqual(stubs.calls, ["cardAction:true"])
        XCTAssertTrue(runtime.handle(try XCTUnwrap(stubs.cardEvent)))
        XCTAssertEqual(stubs.calls.last, "done")

        stubs.calls.removeAll()
        try tap(runtime, "action_addToCard")
        XCTAssertEqual(stubs.calls, ["cardAction:false"])

        stubs.calls.removeAll()
        stubs.update?(giftState(cardActions: ["restrictedColor", "addToCard"]))
        try tap(runtime, "action_restrictedColor")
        XCTAssertEqual(stubs.calls, ["restrictColor:action_restrictedColor"])
        XCTAssertTrue(runtime.handle(try XCTUnwrap(stubs.restrictEvent)))
        XCTAssertEqual(stubs.calls.last, "done")
    }

    func testProfileToggleAndToastOutcomes() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: giftState(displayedOnProfile: true))

        try tap(runtime, "collectible_profile")
        XCTAssertEqual(stubs.calls, ["toggleProfile"])
        let event = try XCTUnwrap(stubs.profileEvent)
        XCTAssertTrue(runtime.handle(event, [.string("hidden")]))
        XCTAssertTrue(runtime.handle(event, [.string("shown")]))
        XCTAssertTrue(runtime.handle(event, [.string("error")]))
        XCTAssertEqual(stubs.calls, [
            "toggleProfile",
            "toast:Gift.Hidden.NewText",
            "toast:Gift.Displayed.NewText",
            "toast:UnknownError",
        ])
    }

    func testContextMenuItemsAndDispatch() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: giftState(cardActions: ["restrictedColor", "removeFromCard"], displayedOnProfile: true))

        try tap(runtime, "collectible_menu")
        XCTAssertEqual(stubs.calls, ["menu:menuPicked"])
        let itemIds = stubs.menuItems.map { $0["separator"]?.isTruthy == true ? "---" : ($0["id"]?.text ?? "") }
        XCTAssertEqual(itemIds, ["card_restrictedColor", "card_card", "---", "copyLink", "shareLink", "toggleProfile", "transfer", "explorer", "sell"])

        stubs.calls.removeAll()
        XCTAssertTrue(runtime.handle("menuPicked", [.string("card_restrictedColor")]))
        XCTAssertTrue(runtime.handle("menuPicked", [.string("copyLink")]))
        XCTAssertTrue(runtime.handle("menuPicked", [.string("shareLink")]))
        XCTAssertTrue(runtime.handle("menuPicked", [.string("explorer")]))
        XCTAssertEqual(stubs.calls, [
            "restrictColor:",
            "copy:https://t.me/nft/PlushPepe-42",
            "toast:Share.Link.Copied",
            "shareLink:https://t.me/nft/PlushPepe-42",
            "openUrl:https://tonscan.org/EQabc",
        ])
    }

    func testRestrictedStorefrontKeepsCardAndProfileActions() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: giftState(allowsTrading: false, cardActions: ["addToCard"], actions: [action("addToCard")]))

        XCTAssertNotNil(element(runtime, "action_addToCard"))
        XCTAssertNil(element(runtime, "action_transfer"))
        XCTAssertNil(element(runtime, "action_sell"))
        try tap(runtime, "collectible_menu")
        let itemIds = stubs.menuItems.compactMap { $0["id"]?.text }
        XCTAssertEqual(itemIds, ["card_card", "copyLink", "shareLink", "toggleProfile", "explorer"])
        stubs.calls.removeAll()
        XCTAssertTrue(runtime.handle("menuPicked", [.string("transfer")]))
        XCTAssertTrue(runtime.handle("menuPicked", [.string("sell")]))
        XCTAssertEqual(stubs.calls, [])
    }

    func testActionTitlesUseMeasuredHostedLayoutAndDecorativeAccessibility() throws {
        let runtime = try runtime(Stubs(), initial: giftState(cardActions: ["removeFromCard"]))
        let button = try XCTUnwrap(element(runtime, "action_removeFromCard"))
        XCTAssertEqual(button.style.width, 120)
        XCTAssertEqual(button.style.offsetX, -0.25)
        XCTAssertEqual(button.style.accessibilityRole, "button")
        XCTAssertEqual(button.style.accessibilityLabel, "removeFromCard")
        var title: Element?
        button.forEachDescendant { if $0.kind == .text { title = $0 } }
        let caption = try XCTUnwrap(title)
        XCTAssertEqual(caption.style.width, 77)
        XCTAssertEqual(caption.style.height, 38)
        XCTAssertEqual(caption.style.accessibilityRole, "none")
        guard case let .list(spans) = caption.style.spans, case let .record(record) = try XCTUnwrap(spans.first) else {
            return XCTFail("Missing registered title layout")
        }
        XCTAssertEqual(record["host"], .string("collectible-action-removeFromCard"))
    }

    func testPlainCollectibleRendersActionsRowAndCollectionLink() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: plainState())

        XCTAssertNotNil(element(runtime, "collectible_actions"))
        XCTAssertNotNil(element(runtime, "collectible_collection"))
        XCTAssertNil(element(runtime, "collectible_profile"))

        try tap(runtime, "collectible_collection")
        XCTAssertEqual(stubs.calls, ["openUrl:https://getgems.io/diamonds"])
    }

    func testTwoFingerSwipePagesThroughTheSwipeHandler() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)

        var swipeHost: Element?
        if runtime.root.style.onSwipe != nil { swipeHost = runtime.root }
        runtime.root.forEachDescendant { if swipeHost == nil && $0.style.onSwipe != nil { swipeHost = $0 } }
        let host = try XCTUnwrap(swipeHost)
        let action = try XCTUnwrap(host.style.onSwipe)
        runtime.perform(action: action, on: host, arguments: [.int(1)])
        runtime.perform(action: action, on: host, arguments: [.int(-1)])
        XCTAssertEqual(stubs.calls, ["next", "previous"])
    }

    func testArrowKeysPageAndEveryOtherKeyGoesOn() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)

        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        XCTAssertEqual(stubs.calls, ["previous", "next"])

        stubs.calls = []
        let others = ["up", "down", "tab", "escape", "delete", "search", "return", "cmdR", "cmdT"] + (0...9).map { "cmd\($0)" }
        for name in others {
            XCTAssertTrue(runtime.handle("key", [.string(name)]), name)
        }
        XCTAssertEqual(stubs.calls, Array(repeating: "pass", count: others.count))
    }

    func testThreeFingerSwipePagesBothWays() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)

        XCTAssertTrue(runtime.handle("swipe", [.int(-1)]))
        XCTAssertTrue(runtime.handle("swipe", [.int(1)]))
        XCTAssertEqual(stubs.calls, ["previous", "next"])
    }

    func testPagingIsTakenAndClampedAtBothEnds() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, pages: pages(3))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #0")

        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertTrue(runtime.handle("swipe", [.int(-1)]))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #0")

        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #1")
        XCTAssertTrue(runtime.handle("swipe", [.int(1)]))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #2")
        XCTAssertNotNil(element(runtime, "collectible_header"))
        XCTAssertNotNil(element(runtime, "collectible_details"))

        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        XCTAssertTrue(runtime.handle("swipe", [.int(1)]))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #2")

        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertEqual(shownTitle(runtime), "Plush Pepe #1")

        XCTAssertEqual(stubs.calls, ["previous", "previous", "next", "next", "next", "next", "previous"])
    }
}
