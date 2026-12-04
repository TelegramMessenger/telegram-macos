// Legacy behaviour (QrStudioController), each asserted below:
// 1. Borderless fixed-size modal (400x740, headerless, analytics app.qr_studio, ready gate on data, gift list pages with .loadMore(threshold: 200)).
// 2. Editable mode (own peer or admin public channel): renders stage, QR card, close button, share button, and bottom capsule with color/emoji/gift tabs.
// 3. Read-only mode (other user or non-admin channel): hides bottom capsule and ignores openTab; close and share still work.
// 4. Close button: always pushes modified share theme (qrStudio.flush) and closes modal (ui.done), even when the customization sheet is open.
// 5. Escape / modal close (on close): closes open customization sheet without dismissing modal; when sheet is closed, pushes share theme (qrStudio.flush) and closes modal (ui.done).
// 6. Share button: opens share context menu (Share…, Copy Link, Save Image, Copy Image with icons menu_share, menu_copy_link, menu_save_as, menu_copy_media); picking each invokes qrStudio.shareImage, qrStudio.copyLink, qrStudio.saveImage, qrStudio.copyImage. Hidden/disabled while sheet is open.
// 7. Paid-message fee code pill (when paidPrice != nil):
//    a. Paid state (!codeRemoveFee): tap invokes qrStudio.codeAction("expire", true); right-click menu does not open.
//    b. Free expiring state (codeRemoveFee && codeExpires, non-temporary): tap and right-click open menu [Reset Code (menu_reload), Disable timer (menu_autodelete_never), separator, Restore message fee (menu_paid)]; picking each invokes qrStudio.codeAction(action, false).
//    c. Free permanent state (codeRemoveFee && !codeExpires, non-temporary): menu offers [Reset Code (menu_reload), Expire after 1 minute (menu_autodelete_1m), separator, Restore message fee (menu_paid)].
//    d. Temporary contact QR (temporary == true): menu omits Disable timer / Expire after 1 minute and offers only [Reset Code (menu_reload), separator, Restore message fee (menu_paid)].
//    e. Absent when hasPaidPrice == false.
// 8. Customization sheet: opening from capsule sets sheetOpen/activeTab and calls qrStudio.setSheet(true, kind); switching tabs in header calls qrStudio.setSheet(true, nextKind); tapping stage or card closes sheet (qrStudio.setSheet(false, "")); dragging sheet header down past threshold closes sheet.
// 9. Colors tab: lists themes and backdrop palettes; tapping a palette invokes qrStudio.selectPalette(id); tapping a theme invokes qrStudio.selectTheme(id).
// 10. Emoji tab: mounts the emoji picker Media element.
// 11. Gifts tab: empty state (giftsLoaded && giftCount == 0) shows animation and Browse Gifts button invoking qrStudio.openGiftShop(); populated state renders gift tiles invoking qrStudio.selectGift(id), and on loadMore(id) invokes qrStudio.loadMoreGifts(); the gift list carries .loadMore, so nothing pages while the tab is empty.
// 12. Toast banner: renders icon and message text; when action == "subscribe" renders Subscribe button which dismisses toast (qrStudio.dismissToast) and opens Premium (qrStudio.openPremium).
// 13. Stage and card drag gestures forward (dx, dy, ended) to qrStudio.pan.
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class QrStudioFlowTests: XCTestCase {
    private final class Harness {
        var calls: [String] = []
        var lastMenuEvent: String?
        var lastMenuItems: [Value] = []
        var pushState: ((Value) -> Void)?
    }

    private func makeState(
        ready: Bool = true,
        canEdit: Bool = true,
        temporary: Bool = false,
        hasPaidPrice: Bool = false,
        paidPrice: Int = 0,
        codeRemoveFee: Bool = false,
        codeExpires: Bool = false,
        themes: [Value] = [],
        palettes: [Value] = [],
        giftsLoaded: Bool = true,
        gifts: [Value] = [],
        toast: Value = .null,
        username: String = "telegram",
        cardBounce: Int = 0,
        fillColors: [String] = []
    ) -> Value {
        func chunk(_ items: [Value], _ size: Int) -> [Value] {
            var rows: [Value] = []
            var i = 0
            while i < items.count {
                let end = min(i + size, items.count)
                rows.append(.list(Array(items[i ..< end])))
                i = end
            }
            return rows
        }
        return .record([
            "ready": .bool(ready),
            "canEdit": .bool(canEdit),
            "temporary": .bool(temporary),
            "username": .string(username),
            "baseColor": .string("#1c1d1e"),
            "isLight": .bool(false),
            "glassTint": .string("#2c2d2e"),
            "glassIsDark": .bool(true),
            "panelIsDark": .bool(false),
            "panelTint": .string("#ffffff"),
            "panelText": .string("#000000"),
            "panelSecondary": .string("#8e8e93"),
            "panelAccent": .string("#2481cc"),
            "panelPillColor": .string("#00000014"),
            "toastTint": .string("#000000"),
            "cardHeight": .int(319),
            "cardRestY": .double(180),
            "cardOpenY": .double(40),
            "cardOpenScale": .double(0.84),
            "pillRestY": .double(515),
            "pillOpenY": .double(360),
            "sheetHeight": .double(290),
            "emojiPickerKey": .string("1"),
            "cardBounce": .int(cardBounce),
            "usernameSpans": .list([.record(["text": .string("@TELEGRAM"), "host": .string("usernameA"), "gen": .int(1)])]),
            "usernameX": .double(60),
            "usernameY": .double(272),
            "usernameW": .double(180),
            "usernameH": .double(30),
            "usernameSlot": .int(0),
            "cardAnimates": .bool(false),
            "usernameSmooth": .bool(false),
            "fillColors": .list(fillColors.map { Value.string($0) }),
            "fillKey": .string(fillColors.joined(separator: ",")),
            "cardAccessibility": .string("QR Code, @telegram"),
            "hasPaidPrice": .bool(hasPaidPrice),
            "paidPrice": .int(paidPrice),
            "codeRemoveFee": .bool(codeRemoveFee),
            "codeExpires": .bool(codeExpires),
            "colorsTitle": .string("COLORS"),
            "giftsTitle": .string("COLLECTIBLES"),
            "themeRows": .list(chunk(themes, 6)),
            "paletteRows": .list(chunk(palettes, 6)),
            "giftsLoaded": .bool(giftsLoaded),
            "giftCount": .int(gifts.count),
            "giftRows": .list(chunk(gifts, 3)),
            "toast": toast,
        ])
    }

    private func makeScreen(initial: Value, harness: Harness) throws -> (Document, LoomRuntime) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("QrStudioUI/Sources/QrStudioUI/Loom/qr.studio.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("qrStudio.state") { _, _, update in
            harness.pushState = update
            update(initial)
            return {}
        }
        libraries.implementSource("qrStudio.pill") { _, _, update in
            var fields: [String: Value] = [:]
            fields["width"] = .double(150)
            fields["kind"] = .int(0)
            fields["slashed"] = .bool(false)
            fields["isLight"] = .bool(false)
            fields["glyphColor"] = .string("#f5f5f5")
            fields["dotColor"] = .string("#f5f5f580")
            fields["star"] = .string("")
            fields["starX"] = .double(0)
            fields["starY"] = .double(0)
            fields["title"] = .list([])
            fields["titleX"] = .double(0)
            fields["titleY"] = .double(0)
            fields["titleW"] = .double(0)
            fields["titleH"] = .double(0)
            fields["detail"] = .list([])
            fields["detailX"] = .double(0)
            fields["detailY"] = .double(0)
            fields["detailW"] = .double(0)
            fields["detailH"] = .double(0)
            fields["dotX"] = .double(0)
            fields["dotY"] = .double(0)
            fields["accessibility"] = .string("Remove fee")
            fields["bump"] = .int(0)
            fields["fade"] = .double(0.2)
            fields["smooth"] = .bool(false)
            update(.record(fields))
            return {}
        }
        libraries.implementAction("qrStudio.setSheet") { args, _ in
            harness.calls.append("setSheet:\(args[0].isTruthy):\(args[1].text)")
        }
        libraries.implementAction("qrStudio.selectPalette") { args, _ in
            harness.calls.append("selectPalette:\(args[0].text)")
        }
        libraries.implementAction("qrStudio.selectTheme") { args, _ in
            harness.calls.append("selectTheme:\(args[0].text)")
        }
        libraries.implementAction("qrStudio.selectGift") { args, _ in
            harness.calls.append("selectGift:\(args[0].text)")
        }
        libraries.implementAction("qrStudio.loadMoreGifts") { _, _ in
            harness.calls.append("loadMoreGifts")
        }
        libraries.implementAction("qrStudio.codeAction") { args, _ in
            harness.calls.append("codeAction:\(args[0].text):\(args[1].isTruthy)")
        }
        libraries.implementAction("qrStudio.shareImage") { _, _ in
            harness.calls.append("shareImage")
        }
        libraries.implementAction("qrStudio.copyLink") { _, _ in
            harness.calls.append("copyLink")
        }
        libraries.implementAction("qrStudio.saveImage") { _, _ in
            harness.calls.append("saveImage")
        }
        libraries.implementAction("qrStudio.copyImage") { _, _ in
            harness.calls.append("copyImage")
        }
        libraries.implementAction("qrStudio.openPremium") { _, _ in
            harness.calls.append("openPremium")
        }
        libraries.implementAction("qrStudio.openGiftShop") { _, _ in
            harness.calls.append("openGiftShop")
        }
        libraries.implementAction("qrStudio.dismissToast") { _, _ in
            harness.calls.append("dismissToast")
        }
        libraries.implementAction("qrStudio.pan") { args, _ in
            harness.calls.append("pan:\(Int(args[0].asDouble ?? 0)),\(Int(args[1].asDouble ?? 0)),\(args[2].isTruthy)")
        }
        libraries.implementAction("qrStudio.flush") { _, _ in
            harness.calls.append("flush")
        }
        libraries.implementAction("ui.done") { _, _ in
            harness.calls.append("done")
        }
        libraries.implementAction("ui.menu") { args, _ in
            harness.lastMenuEvent = args[0].text
            if case let .list(items) = args[1] {
                harness.lastMenuItems = items
            } else {
                harness.lastMenuItems = []
            }
            harness.calls.append("menu:\(args[0].text)")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (document, runtime)
    }

    private func find(_ id: String, in runtime: LoomRuntime) -> Element? {
        var match: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == id { match = element }
        }
        return match
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let el = try XCTUnwrap(find(id, in: runtime), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, "onTap for \(id)"), on: el)
        _ = runtime.flush()
    }

    private func menuIds(_ items: [Value]) -> [String] {
        items.map { item in
            if case let .record(r) = item {
                if r["separator"]?.isTruthy == true { return "-" }
                return "\(r["id"]?.text ?? ""):\(r["icon"]?.text ?? "")"
            }
            return ""
        }
    }

    func testMetaAndEditableLayout() throws {
        let harness = Harness()
        let (doc, runtime) = try makeScreen(initial: makeState(canEdit: true), harness: harness)
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["size"], .string("fixed"))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["width"], .int(400))
        XCTAssertEqual(doc.meta["height"], .int(740))
        XCTAssertEqual(doc.meta["analytics"], .string("app.qr_studio"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        XCTAssertNil(doc.meta["scrollEndDistance"])

        for id in ["stage", "card", "close", "share", "capsule", "tab-color", "tab-emoji", "tab-gift"] {
            XCTAssertNotNil(find(id, in: runtime), id)
        }
        XCTAssertNil(find("code-pill", in: runtime))
        XCTAssertNil(find("sheet", in: runtime))
        XCTAssertNil(find("toast", in: runtime))
    }

    func testCardIsDrawnWithUsernameFillAndBounce() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)

        var mediaKeys: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .media {
                mediaKeys.append(element.style.image)
            }
        }
        XCTAssertTrue(mediaKeys.contains("qrStudio.stage"))
        XCTAssertTrue(mediaKeys.contains("qrStudio.code"))
        XCTAssertFalse(mediaKeys.contains { $0.hasPrefix("qrStudio.card:") })

        let resting = try XCTUnwrap(find("card-face", in: runtime))
        let restingScales = try XCTUnwrap(resting.style.keyframes?.values["scale"])
        XCTAssertEqual(restingScales.count, 37)
        XCTAssertEqual(Set(restingScales), [1])
        XCTAssertNotNil(find("card-username-0-", in: runtime))

        harness.pushState?(makeState(cardBounce: 1, fillColors: ["#112233", "#445566"]))
        _ = runtime.flush()
        let bouncing = try XCTUnwrap(find("card-face", in: runtime))
        let scales = try XCTUnwrap(bouncing.style.keyframes?.values["scale"])
        XCTAssertEqual(scales.count, 37)
        XCTAssertEqual(scales.first, 1)
        XCTAssertEqual(scales.last, 1)
        XCTAssertEqual(scales[1], 0.95)
        XCTAssertEqual(bouncing.style.keyframes?.duration, 0.82)
        XCTAssertNotNil(find("card-username-0-#112233,#445566", in: runtime))

        harness.pushState?(makeState(username: ""))
        _ = runtime.flush()
        XCTAssertNotNil(find("card-face", in: runtime))
        XCTAssertNil(find("card-username-0-", in: runtime))
    }

    func testTheGradientUsernameMaskIsAFullCardBoxSoItsTextLandsOnTheVisibleUsername() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(fillColors: ["#112233", "#445566"]), harness: harness)
        let username = try XCTUnwrap(find("card-username-0-#112233,#445566", in: runtime))
        var masks: [Element] = []
        username.forEachDescendant { if $0.style.maskContent { masks.append($0) } }
        let mask = try XCTUnwrap(masks.first)
        let box = try XCTUnwrap(([mask] + mask.children).first { $0.kind == .zstack && $0.style.width == 300 })
        XCTAssertEqual(box.style.height, 319)
        let text = try XCTUnwrap(box.children.first { $0.kind == .text })
        XCTAssertEqual(text.style.width, 180)
        XCTAssertEqual(text.style.height, 30)
        var visible: Element?
        for child in username.children where child.kind == .text { visible = visible ?? child }
        let shown = try XCTUnwrap(visible)
        XCTAssertEqual(text.style.width, shown.style.width)
        XCTAssertEqual(text.style.height, shown.style.height)
        XCTAssertEqual(text.style.offsetX, shown.style.offsetX)
        XCTAssertEqual(text.style.offsetY, shown.style.offsetY)
        XCTAssertEqual(text.style.offsetX, 60)
        XCTAssertEqual(text.style.offsetY, 272)
    }

    func testReadOnlyHidesCapsuleAndIgnoresOpenTab() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(canEdit: false), harness: harness)
        XCTAssertNotNil(find("close", in: runtime))
        XCTAssertNotNil(find("share", in: runtime))
        XCTAssertNil(find("capsule", in: runtime))
        XCTAssertNil(find("sheet", in: runtime))

        XCTAssertTrue(runtime.handle("openTab", [.string("color")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(false))
        XCTAssertTrue(harness.calls.isEmpty)
    }

    func testCloseButtonAndEscapeSemantics() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(canEdit: true), harness: harness)

        try tap("tab-color", in: runtime)
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(true))
        XCTAssertEqual(harness.calls, ["setSheet:true:color"])

        harness.calls.removeAll()
        XCTAssertTrue(runtime.handle("close"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(false))
        XCTAssertEqual(harness.calls, ["setSheet:false:"])

        harness.calls.removeAll()
        XCTAssertTrue(runtime.handle("close"))
        _ = runtime.flush()
        XCTAssertEqual(harness.calls, ["flush", "done"])

        harness.calls.removeAll()
        try tap("tab-emoji", in: runtime)
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(true))
        try tap("close", in: runtime)
        XCTAssertEqual(harness.calls, ["setSheet:true:emoji", "flush", "done"])
    }

    func testShareMenuActions() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(canEdit: true), harness: harness)
        try tap("share", in: runtime)
        XCTAssertEqual(harness.lastMenuEvent, "sharePicked")
        XCTAssertEqual(menuIds(harness.lastMenuItems), [
            "share:menu_share",
            "copyLink:menu_copy_link",
            "saveImage:menu_save_as",
            "copyImage:menu_copy_media",
        ])

        harness.calls.removeAll()
        for action in ["share", "copyLink", "saveImage", "copyImage"] {
            XCTAssertTrue(runtime.handle("sharePicked", [.string(action)]))
        }
        XCTAssertEqual(harness.calls, ["shareImage", "copyLink", "saveImage", "copyImage"])
    }

    func testPaidCodePillAndMenusAcrossAllStates() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(hasPaidPrice: true, paidPrice: 250, codeRemoveFee: false, codeExpires: false), harness: harness)

        let pillPaid = try XCTUnwrap(find("code-pill", in: runtime))
        runtime.perform(action: try XCTUnwrap(pillPaid.style.onMenu), on: pillPaid)
        XCTAssertTrue(harness.calls.isEmpty)

        try tap("code-pill", in: runtime)
        XCTAssertEqual(harness.calls, ["codeAction:expire:true"])

        harness.calls.removeAll()
        harness.pushState?(makeState(temporary: false, hasPaidPrice: true, paidPrice: 250, codeRemoveFee: true, codeExpires: true))
        _ = runtime.flush()
        try tap("code-pill", in: runtime)
        XCTAssertEqual(harness.lastMenuEvent, "codeMenuPicked")
        XCTAssertEqual(menuIds(harness.lastMenuItems), [
            "renew:menu_reload",
            "permanent:menu_autodelete_never",
            "-",
            "restore:menu_paid",
        ])

        let pillFree = try XCTUnwrap(find("code-pill", in: runtime))
        harness.calls.removeAll()
        runtime.perform(action: try XCTUnwrap(pillFree.style.onMenu), on: pillFree)
        XCTAssertEqual(harness.calls, ["menu:codeMenuPicked"])

        harness.calls.removeAll()
        for action in ["renew", "permanent", "expire", "restore"] {
            XCTAssertTrue(runtime.handle("codeMenuPicked", [.string(action)]))
        }
        XCTAssertEqual(harness.calls, [
            "codeAction:renew:false",
            "codeAction:permanent:false",
            "codeAction:expire:false",
            "codeAction:restore:false",
        ])

        harness.pushState?(makeState(temporary: false, hasPaidPrice: true, paidPrice: 250, codeRemoveFee: true, codeExpires: false))
        _ = runtime.flush()
        try tap("code-pill", in: runtime)
        XCTAssertEqual(menuIds(harness.lastMenuItems), [
            "renew:menu_reload",
            "expire:menu_autodelete_1m",
            "-",
            "restore:menu_paid",
        ])

        harness.pushState?(makeState(temporary: true, hasPaidPrice: true, paidPrice: 250, codeRemoveFee: true, codeExpires: true))
        _ = runtime.flush()
        try tap("code-pill", in: runtime)
        XCTAssertEqual(menuIds(harness.lastMenuItems), [
            "renew:menu_reload",
            "-",
            "restore:menu_paid",
        ])
    }

    func testSheetTabsColorsEmojiAndGiftsFlows() throws {
        let harness = Harness()
        let themeItem: Value = .record(["id": .string("🏠"), "image": .string("qrStudio:theme:🏠"), "ringColor": .string("#6ba587"), "selected": .bool(false), "label": .string("🏠")])
        let paletteItem: Value = .record(["id": .string("b:1"), "image": .string("qrStudio:palette:b:1"), "ringColor": .string("#3b82f6"), "selected": .bool(true), "label": .string("Color")])
        let giftItem: Value = .record(["id": .string("9001"), "bgKey": .string("qrStudio.giftBg:9001"), "stickerKey": .string("qrStudio.giftSticker:9001"), "ringColor": .string("#ec4899"), "selected": .bool(false), "label": .string("Star")])
        let (_, runtime) = try makeScreen(
            initial: makeState(themes: [themeItem], palettes: [paletteItem], giftsLoaded: true, gifts: []),
            harness: harness
        )

        try tap("tab-color", in: runtime)
        XCTAssertEqual(find("share", in: runtime)?.style.disabled, true)
        XCTAssertNotNil(find("colors-tab", in: runtime))
        try tap("theme-🏠", in: runtime)
        try tap("palette-b:1", in: runtime)
        XCTAssertEqual(harness.calls, ["setSheet:true:color", "selectTheme:🏠", "selectPalette:b:1"])

        harness.calls.removeAll()
        try tap("sheet-tab-emoji", in: runtime)
        XCTAssertNotNil(find("emoji-picker", in: runtime))
        XCTAssertEqual(harness.calls, ["setSheet:true:emoji"])

        harness.calls.removeAll()
        try tap("sheet-tab-gift", in: runtime)
        XCTAssertNotNil(find("gifts-empty", in: runtime))
        try tap("browse-gifts", in: runtime)
        XCTAssertEqual(harness.calls, ["setSheet:true:gift", "openGiftShop"])

        harness.calls.removeAll()
        harness.pushState?(makeState(themes: [themeItem], palettes: [paletteItem], giftsLoaded: true, gifts: [giftItem]))
        _ = runtime.flush()
        XCTAssertNotNil(find("gifts-tab", in: runtime))
        try tap("gift-9001", in: runtime)
        XCTAssertTrue(runtime.handle("loadMore", [.string("list")]))
        XCTAssertEqual(harness.calls, ["selectGift:9001", "loadMoreGifts"])

        harness.calls.removeAll()
        let header = try XCTUnwrap(find("sheet-header", in: runtime))
        runtime.perform(action: try XCTUnwrap(header.style.onDrag), on: header, arguments: [.double(0), .double(40), .bool(true)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(true))
        runtime.perform(action: try XCTUnwrap(header.style.onDrag), on: header, arguments: [.double(0), .double(100), .bool(true)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(false))
        XCTAssertEqual(harness.calls, ["setSheet:false:"])

        harness.calls.removeAll()
        try tap("tab-color", in: runtime)
        try tap("stage", in: runtime)
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(false))
        try tap("tab-color", in: runtime)
        try tap("card", in: runtime)
        XCTAssertEqual(runtime.value(of: "sheetOpen"), .bool(false))
        XCTAssertEqual(harness.calls, ["setSheet:true:color", "setSheet:false:", "setSheet:true:color", "setSheet:false:"])
    }

    func testToastActionAndStagePan() throws {
        let harness = Harness()
        let toast: Value = .record([
            "id": .int(1),
            "icon": .string("stars"),
            "text": .string("Custom emoji require Premium."),
            "actionTitle": .string("Subscribe"),
            "action": .string("subscribe"),
        ])
        let (_, runtime) = try makeScreen(initial: makeState(toast: toast), harness: harness)
        XCTAssertNotNil(find("toast", in: runtime))
        try tap("toast-action", in: runtime)
        XCTAssertEqual(harness.calls, ["dismissToast", "openPremium"])

        harness.calls.removeAll()
        let plainToast: Value = .record([
            "id": .int(2),
            "icon": .string("link"),
            "text": .string("Link copied."),
            "actionTitle": .string(""),
            "action": .string(""),
        ])
        harness.pushState?(makeState(toast: plainToast))
        _ = runtime.flush()
        XCTAssertNotNil(find("toast", in: runtime))
        XCTAssertNil(find("toast-action", in: runtime))

        let stage = try XCTUnwrap(find("stage", in: runtime))
        runtime.perform(action: try XCTUnwrap(stage.style.onDrag), on: stage, arguments: [.double(12), .double(-8), .bool(false)])
        let card = try XCTUnwrap(find("card", in: runtime))
        runtime.perform(action: try XCTUnwrap(card.style.onDrag), on: card, arguments: [.double(20), .double(15), .bool(true)])
        XCTAssertEqual(harness.calls, ["pan:12,-8,false", "pan:20,15,true"])
    }
}
