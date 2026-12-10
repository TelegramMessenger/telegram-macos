import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-228), StarGift_MarketplaceController.swift@5e0a9b8d3b^:
// - Currency filters from stargifts_stars_resale / stargifts_ton_resale (hidden, visible, default), fragment only when buying for the account, none in craft mode, stars only when resale is restricted to stars (:1249-1277)
// - Gram balance subscription when TON or Fragment is offered (:1278-1288); starsContext.load(force: true) and the stars balance (:1298-1308)
// - ResaleGiftsContext for the gift with forCrafting, the initial currency filter and onchainFixedSalesOnly when buying for another peer (:1289)
// - Craft mode: owned gifts from CraftGiftsContext, unique only, minus excludedReferences (:1318-1338)
// - Header: gift title, "N available" resale count, stars balance and optional gram balance, close button (:263-330, :532-541)
// - Filter chips: sort (Date/Price/Number with its icon), Model/Backdrop/Symbol with selected counts (:629-700)
// - Sort menu: Price/Date/Number call updateSorting, checked only when shown (!currency filters) (:1430-1442)
// - Currency menu items toggle by symmetric difference and never leave the filter empty; selected ones carry the check icon (:1444-1456)
// - Attribute menu: Select All (only when the group has a selection) removes that group; items "name (count)" checked when selected or all; toggle inserts at the front or removes (:1352-1407, :1460-1490)
// - Listings: unique gifts with a file, allowed for resale, with a TON price when on-chain or a stars price, 3 per row (:1178-1190)
// - Loading row while loading; otherwise the empty state whose Clear resets attributes and the initial currency filter (:1210-1222, :1424-1427)
// - Scrolling to the bottom loads more (:1531-1538)
// - Tapping a listing opens StarGift_Nft_Controller quick look with the resale context, toPeerId and morph source (:1408-1416)
// - After a purchase: when the picker rejects the gift the craft gifts reload, otherwise the marketplace closes (:1409-1415)
// - Craft mode: Your gifts section with owned tiles or "no other gifts", "Suitable gifts on sale (N)", sticky filters (:1127-1172)
// - Craft tile: locked until canCraftAt shows the too-early toast with the remaining time; otherwise the picker validates and the marketplace closes when accepted (:861-872, :1427-1433)
// - Craft mode title Select Gifts; analytics giftsCraftPicker / giftsMarketplace (:1500-1501)

final class StarGift_MarketplaceFlowTests: XCTestCase {
    private final class Flow {
        private(set) var runtime: LoomRuntime!
        var calls: [(String, [Value])] = []
        var update: ((Value) -> Void)?
        var accepted = false

        init(data: Value, craft: Bool = false) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.marketplace.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementSource("marketplace.state") { [weak self] _, _, update in
                self?.update = update
                update(data)
                return {}
            }
            libraries.implementSource("time.now") { _, _, update in
                update(1_000)
                return {}
            }
            libraries.implement("marketplace.remainingTime") { [weak self] args in
                self?.calls.append(("marketplace.remainingTime", args))
                return .string("\(args[0].text) seconds")
            }
            libraries.implement("marketplace.textWidth") { args in .int(args[0].text.count * 7) }
            for name in ["ui.menu", "marketplace.attributeMenu", "marketplace.openListing", "marketplace.pickGift", "marketplace.loadMore", "marketplace.setSorting", "marketplace.setCurrencies", "marketplace.setAttributes", "marketplace.openBalance", "marketplace.balanceMenu", "marketplace.reloadOwnedGifts", "ui.alert", "ui.toast", "ui.done"] {
                libraries.implementAction(name) { [weak self] args, _ in
                    guard let self else { return }
                    self.calls.append((name, args))
                    if name == "marketplace.pickGift" {
                        _ = self.runtime.handle(args[0].text, [.bool(self.accepted), args[1]])
                    }
                }
            }
            runtime = LoomRuntime(document: doc, initialState: ["craft": .bool(craft)], lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(find(runtime.root, id: id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
            _ = runtime.flush()
        }

        func openMenu(_ id: String) throws {
            let element = try XCTUnwrap(find(runtime.root, id: id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onMenu, id), on: element)
            _ = runtime.flush()
        }

        func has(_ id: String) -> Bool {
            find(runtime.root, id: id) != nil
        }

        func last(_ name: String) -> [Value]? {
            calls.last { $0.0 == name }?.1
        }

        func send(_ event: String, _ value: Value) {
            XCTAssertTrue(runtime.handle(event, [value]))
            _ = runtime.flush()
        }

        private func find(_ element: Element, id: String) -> Element? {
            if element.style.id == id { return element }
            for child in element.children {
                if let result = find(child, id: id) { return result }
            }
            return nil
        }
    }

    private func data(selected: [Value] = [], currencies: [Value] = ["stars", "ton"], listings: [Value] = [], owned: [Value] = [], loading: Bool = false, more: Bool = false, glass: Bool = false, hasListingState: Bool = true, showSort: Bool = false, grams: Value = "12.34") -> Value {
        [
            "ready": true, "hasListingState": .bool(hasListingState), "loading": .bool(loading), "canLoadMore": .bool(more), "glass": .bool(glass), "blurEnabled": true,
            "title": "Desk Calendar", "count": 12, "stars": "1,250", "grams": grams, "sorting": "date", "showSortSelection": .bool(showSort),
            "timeOffset": 10, "selected": .list(selected), "selectedCurrencies": .list(currencies), "initialCurrencies": ["stars", "ton"],
            "currencies": [["id": "stars", "title": "StarGift.MarketplaceController.ForStars"], ["id": "ton", "title": "StarGift.MarketplaceController.ForGrams"]],
            "attributes": [["id": "model:1", "name": "Calendar", "count": 3], ["id": "model:2", "name": "Crimson", "count": 7], ["id": "symbol:1", "name": "Star", "count": 3]],
            "listings": .list(listings), "owned": .list(owned),
        ]
    }

    func testMarketplaceBalanceOpensStarsOrOffersBothCurrencies() throws {
        let dual = try Flow(data: data())
        try dual.tap("balance")
        let menu = try XCTUnwrap(dual.last("marketplace.balanceMenu"))
        XCTAssertEqual(menu, ["balancePicked", "1,250", "12.34"])
        XCTAssertNil(dual.last("marketplace.openBalance"))
        try dual.openMenu("balance")
        XCTAssertEqual(dual.calls.filter { $0.0 == "marketplace.balanceMenu" }.count, 2)
        dual.send("balancePicked", "unknown")
        XCTAssertNil(dual.last("marketplace.openBalance"))
        dual.send("balancePicked", "stars")
        XCTAssertEqual(dual.last("marketplace.openBalance"), ["stars"])
        dual.send("balancePicked", "ton")
        XCTAssertEqual(dual.last("marketplace.openBalance"), ["ton"])

        let starsOnly = try Flow(data: data(grams: .null))
        try starsOnly.openMenu("balance")
        XCTAssertNil(starsOnly.last("marketplace.openBalance"))
        try starsOnly.tap("balance")
        XCTAssertNil(starsOnly.last("marketplace.balanceMenu"))
        XCTAssertEqual(starsOnly.last("marketplace.openBalance"), ["stars"])
    }

    func testSortCurrencyAndClearFilters() throws {
        let flow = try Flow(data: data(currencies: ["stars"], glass: true))
        try flow.tap("filter.sort")
        let args = try XCTUnwrap(flow.last("ui.menu"))
        XCTAssertEqual(args[0], "sortPicked")
        let menu = LoomMenuItem.parse(args[1])
        XCTAssertEqual(menu.map(\.reply), ["value", "date", "number", 3, "stars", "ton"])
        XCTAssertTrue(menu[3].separator)
        XCTAssertEqual(menu[4].icon, "menu_check_selected")
        XCTAssertFalse(menu[4].checked)
        XCTAssertNil(menu[5].icon)
        XCTAssertFalse(menu[5].checked)
        flow.send("sortPicked", "number")
        XCTAssertEqual(flow.last("marketplace.setSorting"), ["number"])
        flow.send("sortPicked", "stars")
        XCTAssertNil(flow.last("marketplace.setCurrencies"))
        flow.send("sortPicked", "ton")
        XCTAssertEqual(flow.last("marketplace.setCurrencies"), [["stars", "ton"]])
        try flow.tap("clear")
        XCTAssertEqual(flow.last("marketplace.setAttributes"), [[]])
        XCTAssertEqual(flow.last("marketplace.setCurrencies"), [["stars", "ton"]])
        try flow.tap("close")
        XCTAssertEqual(flow.last("ui.done"), [])
    }

    func testAttributeMenusKeepOtherGroupsSelected() throws {
        let flow = try Flow(data: data(selected: ["model:1", "symbol:1"]))
        try flow.tap("filter.model")
        let args = try XCTUnwrap(flow.last("marketplace.attributeMenu"))
        XCTAssertEqual(args[0], "attributePicked")
        let menu = LoomMenuItem.parse(args[1])
        XCTAssertEqual(menu.map(\.reply), ["all", 1, "model:2", "model:1"])
        XCTAssertEqual(menu.map(\.checked), [false, false, false, true])
        XCTAssertEqual(menu.map(\.title).suffix(2), ["Crimson (7)", "Calendar (3)"])
        flow.send("attributePicked", "model:2")
        XCTAssertEqual(flow.last("marketplace.setAttributes"), [["model:2", "model:1", "symbol:1"]])
        flow.send("attributePicked", "model:1")
        XCTAssertEqual(flow.last("marketplace.setAttributes"), [["symbol:1"]])
        flow.send("attributePicked", "all")
        XCTAssertEqual(flow.last("marketplace.setAttributes"), [["symbol:1"]])
        XCTAssertEqual(flow.runtime.value(of: "attributeKind"), "model")
    }

    func testPagesAndOpensTheListingThenCompletesAPurchase() throws {
        let listing: Value = ["id": "gift.calendar", "key": "calendar", "height": 135, "label": "Calendar", "sticker": "", "backdrop": "", "premiumBorder": "", "avatar": ""]
        let flow = try Flow(data: data(hasListingState: false))
        XCTAssertFalse(flow.has("loading"))
        XCTAssertFalse(flow.has("clear"))
        flow.update?(data(loading: true))
        _ = flow.runtime.flush()
        XCTAssertTrue(flow.has("loading"))
        XCTAssertTrue(flow.runtime.handle("scrollEnd"))
        XCTAssertNil(flow.last("marketplace.loadMore"))
        flow.update?(data(listings: [[listing]], more: true))
        _ = flow.runtime.flush()
        XCTAssertTrue(flow.runtime.handle("scrollEnd"))
        XCTAssertEqual(flow.last("marketplace.loadMore"), [])
        try flow.tap("gift.calendar")
        XCTAssertEqual(flow.last("marketplace.openListing"), ["purchased", "calendar"])
        flow.send("purchased", "purchased")
        XCTAssertEqual(flow.last("marketplace.pickGift"), ["giftPicked", "purchased"])
        XCTAssertEqual(flow.last("marketplace.reloadOwnedGifts"), [])
        XCTAssertNil(flow.last("ui.done"))
        flow.accepted = true
        flow.send("purchased", "purchased")
        XCTAssertEqual(flow.last("ui.done"), ["purchased"])
        XCTAssertEqual(flow.runtime.value(of: "data"), data(listings: [[listing]], more: true))
    }

    func testCraftSelectionRechecksUnlockAndWaitsForAcceptance() throws {
        let locked: Value = ["id": "owned.locked", "title": "Calendar", "number": 12, "unlockAt": 1070, "chancePermille": 100, "backdrop": "", "tint": ""]
        let unlocked: Value = ["id": "owned.unlocked", "title": "Calendar", "number": 13, "unlockAt": 0, "chancePermille": 80, "backdrop": "uniqueGiftBackdrop:1,2,3,0,,i,44.0,10.0,0", "tint": ""]
        let flow = try Flow(data: data(owned: [[locked, unlocked]]), craft: true)
        XCTAssertFalse(flow.has("close"))
        var backdrops: [NodeKind] = []
        flow.runtime.root.forEachDescendant { if $0.style.image == "uniqueGiftBackdrop:1,2,3,0,,i,44.0,10.0,0" { backdrops.append($0.kind) } }
        XCTAssertEqual(backdrops, [.image])
        try flow.tap("owned.locked")
        XCTAssertNotNil(flow.last("ui.toast"))
        XCTAssertEqual(flow.last("marketplace.remainingTime"), [60])
        flow.runtime.set("now", .double(1059.75))
        try flow.tap("owned.locked")
        XCTAssertEqual(flow.last("marketplace.remainingTime"), [60])
        try flow.tap("owned.locked")
        XCTAssertEqual(flow.last("marketplace.remainingTime"), [1])
        XCTAssertNil(flow.last("marketplace.pickGift"))
        try flow.tap("owned.unlocked")
        XCTAssertEqual(flow.last("marketplace.pickGift"), ["giftPicked", "owned.unlocked"])
        XCTAssertNil(flow.last("ui.done"))
        XCTAssertNil(flow.last("marketplace.reloadOwnedGifts"))
        flow.accepted = true
        flow.runtime.set("now", 1060)
        _ = flow.runtime.flush()
        try flow.tap("owned.locked")
        XCTAssertEqual(flow.last("ui.done"), ["owned.locked"])
        XCTAssertEqual(flow.runtime.value(of: "now"), 1060)
    }

    func testSortSelectionAndUnfilteredAttributeGroup() throws {
        let flow = try Flow(data: data(selected: ["model:1"], showSort: true))
        try flow.tap("filter.sort")
        let sorts = LoomMenuItem.parse(try XCTUnwrap(flow.last("ui.menu"))[1])
        XCTAssertEqual(sorts.prefix(3).map { $0.checked }, [false, true, false])
        flow.send("sortPicked", "value")
        XCTAssertEqual(flow.last("marketplace.setSorting"), ["value"])
        try flow.tap("filter.symbol")
        let symbols = LoomMenuItem.parse(try XCTUnwrap(flow.last("marketplace.attributeMenu"))[1])
        XCTAssertEqual(symbols.map { $0.reply }, ["symbol:1"])
        XCTAssertEqual(symbols.map { $0.checked }, [true])
        flow.send("attributePicked", "symbol:1")
        XCTAssertEqual(flow.last("marketplace.setAttributes"), [["symbol:1", "model:1"]])
        flow.send("attributePicked", "model:2")
        XCTAssertEqual(flow.calls.filter { $0.0 == "marketplace.setAttributes" }.count, 1)
    }

    func testCraftAcceptedPickIgnoresFurtherTaps() throws {
        let unlocked: Value = ["id": "owned.unlocked", "title": "Calendar", "number": 13, "unlockAt": 0, "chancePermille": 80, "backdrop": "", "tint": ""]
        let flow = try Flow(data: data(owned: [[unlocked]]), craft: true)
        XCTAssertTrue(flow.has("filter.sort"))
        flow.accepted = true
        try flow.tap("owned.unlocked")
        XCTAssertEqual(flow.last("ui.done"), ["owned.unlocked"])
        try flow.tap("owned.unlocked")
        XCTAssertEqual(flow.calls.filter { $0.0 == "marketplace.pickGift" }.count, 1)
        XCTAssertEqual(flow.calls.filter { $0.0 == "ui.done" }.count, 1)
    }
}
