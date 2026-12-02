import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class PeerMediaGiftsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the collection strip shows All, every collection (with its emoji) and, for the owner or channel creator under stargifts_collections_limit, Add; visitors only see collections that have gifts; tapping a chip selects it and Add opens the new collection prompt: testCollectionsGiftsMenusAndConfirmations",
        "the owner or channel creator drags collections along the strip; All and Add stay fixed and the new order is saved with reorderCollections: testCollectionReorderKeepsAllAndAddFixed",
        "a collection chip's right click (owner or creator only) offers Add Gifts, Rename, Share (when the peer has a public username) and Delete, which asks to confirm: testCollectionsGiftsMenusAndConfirmations",
        "gifts fill a grid of 3 per row, 2 below 411 pt; tapping a gift opens the collectible or the gift transaction modal, morphing from the card: testCollectionsGiftsMenusAndConfirmations",
        "a gift's right click (only gifts with a reference) offers Add to Collection (New Collection plus every collection, checked when the gift is in it, toggling it with an Added or Removed toast), Pin or Unpin (unique gifts in All), Wear or Take Off, Copy Link with a toast, Show or Hide, and Transfer for unique gifts: testCollectionsGiftsMenusAndConfirmations",
        "scrolling to the end loads the next page of the selected collection: testCollectionsGiftsMenusAndConfirmations",
        "an owned non-empty collection under stargifts_collection_gifts_limit shows the floating Add Gifts button; an owned empty collection shows the empty state with its Add Gifts button: testCollectionsGiftsMenusAndConfirmations",
        "the profile bar menu (Add Collection, channel gift notifications, sort by date or value in All, the gift type and visibility filters) is built by the library and handed to PeerMediaLoomLibrary through PeerMediaGiftsExternalArguments with setAlbum and setProfileColors: PeerMediaGiftsLoomLibrary.menuItems",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.peer_gifts.loom"), encoding: .utf8)
    }

    private func giftRecord(
        key: String,
        hasReference: Bool = true,
        isUnique: Bool = true,
        pinnedToTop: Bool = false,
        savedToProfile: Bool = true,
        weared: Bool = false,
        collectionIds: [Int] = [1]
    ) -> Value {
        .record([
            "id": .string("gift." + key),
            "key": .string(key),
            "giftId": .string(key),
            "label": .string("Gift " + key),
            "value": .string(""),
            "glass": .bool(false),
            "surface": .string("#ffffffff"),
            "dark": .bool(false),
            "tint": .string("#ffffff80"),
            "clip": .bool(true),
            "sticker": .string("giftSticker:" + key),
            "market": .bool(false),
            "text": .null,
            "price": .null,
            "starsLine": .null,
            "priceBadge": .null,
            "ribbon": .null,
            "backdrop": .string(""),
            "patternOnly": .bool(false),
            "backdropCenter": .double(0),
            "avatar": .string(""),
            "pinned": .bool(pinnedToTop),
            "invisible": .bool(!savedToProfile),
            "locked": .bool(false),
            "ton": .null,
            "premiumBorder": .string(""),
            "toggle": .null,
            "height": .int(130),
            "payment": .bool(false),
            "hasReference": .bool(hasReference),
            "isUnique": .bool(isUnique),
            "pinnedToTop": .bool(pinnedToTop),
            "savedToProfile": .bool(savedToProfile),
            "weared": .bool(weared),
            "collectionIds": .list(collectionIds.map { .int($0) }),
        ])
    }

    private func stateRecord(
        access: Bool = true,
        hasAddressName: Bool = true,
        selectedCollection: Int = -1,
        count: Int = 2,
        collectionGiftsLimit: Int = 500,
        hasCollections: Bool = true,
        collections: [Value]? = nil,
        allCollections: [Value]? = nil,
        gifts: [Value]? = nil
    ) -> Value {
        let defaultCollections: [Value] = [
            .record(["id": .int(-1), "kind": .string("all"), "title": .string(""), "emoji": .string("")]),
            .record(["id": .int(1), "kind": .string("collection"), "title": .string("Favorites"), "emoji": .string("")]),
            .record(["id": .int(2), "kind": .string("collection"), "title": .string("Rare"), "emoji": .string("giftColl.2")]),
            .record(["id": .int(Int(Int32.max)), "kind": .string("add"), "title": .string(""), "emoji": .string("giftCollAdd.ffffffff")]),
        ]
        let defaultAll: [Value] = [
            .record(["id": .int(1), "title": .string("Favorites")]),
            .record(["id": .int(2), "title": .string("Rare")]),
        ]
        let defaultGifts: [Value] = [
            giftRecord(key: "u1", isUnique: true, pinnedToTop: false, savedToProfile: true, weared: false, collectionIds: [1]),
            giftRecord(key: "g1", isUnique: false, pinnedToTop: false, savedToProfile: false, weared: false, collectionIds: []),
        ]
        return .record([
            "ready": .bool(true),
            "access": .bool(access),
            "hasAddressName": .bool(hasAddressName),
            "selectedCollection": .int(selectedCollection),
            "count": .int(count),
            "collectionGiftsLimit": .int(collectionGiftsLimit),
            "liquidGlass": .bool(false),
            "transparent": .bool(false),
            "chipTextColor": .string("text"),
            "chipSelectionFill": .string("listGray@0.15"),
            "emptyTitleColor": .string("text"),
            "emptyTextColor": .string("secondary"),
            "panelTint": .string("accent"),
            "panelInk": .string("#ffffffff"),
            "hasCollections": .bool(hasCollections),
            "collections": .list(collections ?? defaultCollections),
            "allCollections": .list(allCollections ?? defaultAll),
            "gifts": .list(gifts ?? defaultGifts),
        ])
    }

    private func ids(in runtime: LoomRuntime) -> [String: Element] {
        var out: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { out[e.style.id] = e }
            for row in 0..<e.rowCount { _ = runtime.realize(e, row: row) }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return out
    }

    func testCollectionsGiftsMenusAndConfirmations() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var lastMenu: (event: String, items: [LoomMenuItem])?
        var lastConfirm: (event: String, text: String)?
        var pushState: ((Value) -> Void)?

        libraries.implementSource("peerMediaGifts.state") { _, _, update in
            pushState = update
            update(self.stateRecord())
            return {}
        }
        libraries.implementAction("peerMediaGifts.selectCollection") { args, _ in calls.append("select:\(args[0].asInt ?? -99)") }
        libraries.implementAction("peerMediaGifts.createCollection") { args, _ in calls.append("create:\(args.first?.asString ?? "nil")") }
        libraries.implementAction("peerMediaGifts.renameCollection") { args, _ in calls.append("rename:\(args[0].asInt ?? -99)") }
        libraries.implementAction("peerMediaGifts.deleteCollection") { args, _ in calls.append("delete:\(args[0].asInt ?? -99)") }
        libraries.implementAction("peerMediaGifts.shareCollection") { args, _ in calls.append("share:\(args[0].asInt ?? -99)") }
        libraries.implementAction("peerMediaGifts.openAddGifts") { args, _ in calls.append("openAddGifts:\(args[0].asInt ?? -99)") }
        libraries.implementAction("peerMediaGifts.toggleGiftInCollection") { args, _ in calls.append("toggleInCol:\(args[0].asInt ?? -99):\(args[1].text)") }
        libraries.implementAction("peerMediaGifts.openGift") { args, _ in calls.append("openGift:\(args[0].text)") }
        libraries.implementAction("peerMediaGifts.togglePin") { args, _ in calls.append("pin:\(args[0].text)") }
        libraries.implementAction("peerMediaGifts.toggleWear") { args, _ in calls.append("wear:\(args[0].text)") }
        libraries.implementAction("peerMediaGifts.transferGift") { args, _ in calls.append("transfer:\(args[0].text)") }
        libraries.implementAction("peerMediaGifts.toggleVisibility") { args, _ in calls.append("visibility:\(args[0].text)") }
        libraries.implementAction("peerMediaGifts.copyGiftLink") { args, _ in calls.append("copy:\(args[0].text)") }
        libraries.implementAction("peerMediaGifts.loadMore") { _, _ in calls.append("loadMore") }
        libraries.implementAction("peerMediaGifts.reorderCollections") { args, _ in calls.append("reorder:\(args[0].asList?.count ?? -1)") }
        libraries.implementAction("ui.menu") { args, _ in
            lastMenu = (args[0].text, LoomMenuItem.parse(args[1]))
            calls.append("menu:\(args[0].text)")
        }
        libraries.implementAction("ui.confirm") { args, _ in
            lastConfirm = (args[0].text, args[2].text)
            calls.append("confirm:\(args[0].text)")
        }
        libraries.implementAction("ui.toast") { args, _ in calls.append("toast:\(args[0].text)") }

        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.set("width", .int(600))
        runtime.activateSources()
        _ = runtime.flush()

        let initial = ids(in: runtime)
        XCTAssertNotNil(initial["collections"])
        XCTAssertNotNil(initial["collection.all"])
        XCTAssertNotNil(initial["collection.1"])
        XCTAssertNotNil(initial["collection.add"])
        XCTAssertNotNil(initial["gift.u1"])
        XCTAssertNotNil(initial["gift.g1"])
        XCTAssertNil(initial["add-gifts-panel"])
        XCTAssertNil(initial["empty-collection"])

        let favChip = try XCTUnwrap(initial["collection.1"])
        runtime.perform(action: try XCTUnwrap(favChip.style.onTap), on: favChip)
        let addChip = try XCTUnwrap(initial["collection.add"])
        runtime.perform(action: try XCTUnwrap(addChip.style.onTap), on: addChip)
        let uniqueCard = try XCTUnwrap(initial["gift.u1"])
        runtime.perform(action: try XCTUnwrap(uniqueCard.style.onTap), on: uniqueCard)
        XCTAssertTrue(runtime.handle("scrollEnd"))
        drainMainQueue()
        XCTAssertEqual(calls, ["select:1", "create:nil", "openGift:u1", "loadMore"])

        calls.removeAll()
        runtime.perform(action: try XCTUnwrap(uniqueCard.style.onMenu), on: uniqueCard)
        drainMainQueue()
        XCTAssertEqual(lastMenu?.event, "giftMenuPicked")
        XCTAssertEqual(lastMenu?.items.first?.submenu.count, 4)
        XCTAssertEqual(lastMenu?.items.first?.submenu[2].checked, true)
        XCTAssertEqual(lastMenu?.items.first?.submenu[3].checked, false)

        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("pin")]))
        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("wear")]))
        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("copy")]))
        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("visibility")]))
        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("transfer")]))
        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("newCollection")]))
        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("c:1")]))
        XCTAssertTrue(runtime.handle("giftMenuPicked", [.string("c:2")]))
        drainMainQueue()
        XCTAssertEqual(calls, [
            "menu:giftMenuPicked",
            "pin:u1",
            "wear:u1",
            "copy:u1",
            "toast:Context.Alert.Copied",
            "visibility:u1",
            "transfer:u1",
            "create:u1",
            "toggleInCol:1:u1",
            "toast:PeerMedia.Gifts.Collection.Alert.Removed",
            "toggleInCol:2:u1",
            "toast:PeerMedia.Gifts.Collection.Alert.Added",
        ])

        calls.removeAll()
        runtime.perform(action: try XCTUnwrap(favChip.style.onMenu), on: favChip)
        drainMainQueue()
        XCTAssertEqual(lastMenu?.event, "collectionMenuPicked")
        XCTAssertEqual(lastMenu?.items.count, 5)
        XCTAssertTrue(runtime.handle("collectionMenuPicked", [.string("addGifts")]))
        XCTAssertTrue(runtime.handle("collectionMenuPicked", [.string("rename")]))
        XCTAssertTrue(runtime.handle("collectionMenuPicked", [.string("share")]))
        XCTAssertTrue(runtime.handle("collectionMenuPicked", [.string("delete")]))
        drainMainQueue()
        XCTAssertEqual(lastConfirm?.event, "deleteCollectionConfirmed")
        XCTAssertTrue(runtime.handle("deleteCollectionConfirmed"))
        drainMainQueue()
        XCTAssertEqual(calls, [
            "menu:collectionMenuPicked",
            "openAddGifts:1",
            "rename:1",
            "share:1",
            "confirm:deleteCollectionConfirmed",
            "delete:1",
        ])

        calls.removeAll()
        pushState?(stateRecord(selectedCollection: 1))
        _ = runtime.flush()
        let withPanel = ids(in: runtime)
        let panelButton = try XCTUnwrap(withPanel["add-gifts-panel"])
        runtime.perform(action: try XCTUnwrap(panelButton.style.onTap), on: panelButton)
        drainMainQueue()
        XCTAssertEqual(calls, ["openAddGifts:1"])

        calls.removeAll()
        pushState?(stateRecord(selectedCollection: 1, gifts: []))
        _ = runtime.flush()
        let emptyIds = ids(in: runtime)
        XCTAssertNotNil(emptyIds["empty-collection"])
        XCTAssertNil(emptyIds["add-gifts-panel"])
        let emptyAdd = try XCTUnwrap(emptyIds["empty-add-gifts"])
        runtime.perform(action: try XCTUnwrap(emptyAdd.style.onTap), on: emptyAdd)
        drainMainQueue()
        XCTAssertEqual(calls, ["openAddGifts:1"])
    }

    private func drainMainQueue(passes: Int = 2) {
        for _ in 0..<passes {
            let drained = expectation(description: "main queue drained")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 5)
        }
    }

    func testCollectionReorderKeepsAllAndAddFixed() throws {
        let libraries = LoomTelegramLibraries.registry()
        var orders: [[Int]] = []
        var pushState: ((Value) -> Void)?
        libraries.implementSource("peerMediaGifts.state") { _, _, update in
            pushState = update
            update(self.stateRecord())
            return {}
        }
        libraries.implementAction("peerMediaGifts.reorderCollections") { args, _ in
            orders.append(args[0].asList?.compactMap { $0.asInt } ?? [])
        }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.set("width", .int(600))
        runtime.activateSources()
        _ = runtime.flush()

        let chips = ids(in: runtime)
        XCTAssertTrue(try XCTUnwrap(chips["collection.all"]).style.moveDisabled)
        XCTAssertTrue(try XCTUnwrap(chips["collection.add"]).style.moveDisabled)
        XCTAssertFalse(try XCTUnwrap(chips["collection.1"]).style.moveDisabled)
        XCTAssertFalse(try XCTUnwrap(chips["collection.2"]).style.moveDisabled)

        XCTAssertTrue(runtime.handle("moveCollection", [.int(1), .int(2)]))
        XCTAssertTrue(runtime.handle("moveCollection", [.int(2), .int(2)]))
        XCTAssertEqual(orders, [[2, 1]])

        pushState?(stateRecord(access: false))
        _ = runtime.flush()
        XCTAssertTrue(try XCTUnwrap(ids(in: runtime)["collection.1"]).style.moveDisabled)
        XCTAssertTrue(runtime.handle("moveCollection", [.int(1), .int(2)]))
        XCTAssertEqual(orders, [[2, 1]])
    }
}
