import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

// Legacy behaviour (S-080):
// - Live state: peer + cachedStarGifts, cached channel wallpaper/emoji pack, participant count, channel + my boost status, stars/TON balances, wearable gifts (ProfileGiftsContext) feed the screen
// - Name colour swatch tap sets the name colour and drops the selected collectible gift (toggleColor name)
// - Profile colour swatch tap sets the profile colour and clears a star-gift emoji status (toggleColor profile)
// - Name / profile icon rows open the background-emoji popover anchored on the row value (showEmojiPanel)
// - Reset name colour / reset profile colour rows, shown only when the colour differs / is set (resetColor)
// - Channel and group wallpaper rows open ChannelWallpapersController (showChannelWallpaper)
// - Group: boost block opens the boost info modal (boost); emoji pack row pushes the group emoji pack screen (showEmojiPack)
// - Boost level badges on icon, wallpaper and emoji pack rows for channels and groups
// - Account gifts: wearing a gift (wearCollectible), collection tabs (selectCollection) with resale loading/empty states, "no gifts" link opens the first collection (browseGifts)
// - Buy panel for a gift the user doesn't own: buyAndApply(false) -> payment forms, confirmation, balance top-up, sendStarsPaymentForm, confetti, error toasts
// - Scrolling to the bottom loads more gifts and resale pages (loadMore)
// - Done: disabled while unchanged, spinner while saving; ignored while saving
// - Done for a non-premium account: toast "SelectColor.Premium" whose tap opens Premium (settings source)
// - Done otherwise: apply -> boost level checks, updateNameColorAndEmoji / updatePeerNameColorAndEmoji / updateGroupSpecificEmojiset / emoji status / wallpaper; buys an unowned selected gift first
// - Saved: success toast by source (user, channel, group) and close; failed: "UnknownError" toast; buy with close -> close
// - Leaving the screen cancels a pending save (cancel)

final class SelectColorFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SelectColorUI/Sources/SelectColorUI/Loom/settings.selectcolor.loom"), encoding: .utf8)
    }

    private func baseRecord(_ overrides: [String: Value] = [:]) -> Value {
        var r: [String: Value] = [
            "ready": .bool(true),
            "source": .string("account"),
            "destination": .string("all"),
            "isPremium": .bool(true),
            "changed": .bool(true),
            "saving": .bool(false),
            "peerTitle": .string("Alex"),
            "subscribers": .null,
            "bubbled": .bool(true),
            "chatBackground": .string("#ffffff"),
            "previewChatMedia": .string("selectColorPreview:1"),
            "nameColors": .list([
                .record(["id": .string("0"), "fill": .string("selectColorFill:name:0"), "ring": .string("selectColorRing:name:0"), "hueKeys": .list(["VoiceOver.Color.Red"])]),
                .record(["id": .string("5"), "fill": .string("selectColorFill:name:5"), "ring": .string("selectColorRing:name:5"), "hueKeys": .list(["VoiceOver.Color.Blue"])]),
            ]),
            "selectedNameColor": .string("5"),
            "nameIconImage": .string(""),
            "nameIconBadge": .string(""),
            "canResetName": .bool(true),
            "profileAvatar": .string("peer:1001"),
            "profileBgMedia": .string("selectColorProfileBg:1"),
            "profileTextColor": .string("#ffffffff"),
            "profileSubtextColor": .string("#ffffff66"),
            "profileStatusMedia": .string(""),
            "profileStatusWidth": .int(0),
            "profileStatusHeight": .int(0),
            "profileColors": .list([
                .record(["id": .string("1"), "fill": .string("selectColorFill:profile:1"), "ring": .string("selectColorRing:profile:1"), "hueKeys": .list(["VoiceOver.Color.Orange"])]),
                .record(["id": .string("3"), "fill": .string("selectColorFill:profile:3"), "ring": .string("selectColorRing:profile:3"), "hueKeys": .list(["VoiceOver.Color.Green"])]),
            ]),
            "selectedProfileColor": .string("1"),
            "profileIconImage": .string(""),
            "profileIconBadge": .string(""),
            "canResetProfile": .bool(true),
            "wallpaperBadge": .string(""),
            "emojiPackIconImage": .string(""),
            "emojiPackBadge": .string(""),
            "showGifts": .bool(false),
            "hasCollections": .bool(true),
            "collections": .list([
                .record(["id": .string("-1"), "title": .null, "icon": .string(""), "tab": .int(-1)]),
                .record(["id": .string("42"), "title": .string("Plush Pepe"), "icon": .string("selectColorCollectionIcon:7"), "tab": .int(42)]),
            ]),
            "selectedCollection": .int(0),
            "selectedCollectionId": .int(-1),
            "resaleLoading": .bool(false),
            "resaleEmpty": .bool(false),
            "giftRows": .list([]),
            "selectedGiftId": .string(""),
            "buyPrice": .string(""),
        ]
        for (k, v) in overrides { r[k] = v }
        return .record(r)
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        let libraries: LoomLibraries

        init(initial: Value) {
            let libraries = LoomTelegramLibraries.registry()
            self.libraries = libraries
            libraries.implementSource("selectColor.state") { [weak self] _, _, update in
                self?.push = update
                update(initial)
                return {}
            }
            for name in ["toggleColor", "showEmojiPanel", "resetColor", "showChannelWallpaper", "showEmojiPack", "boost", "selectCollection", "browseGifts", "wearCollectible", "buyAndApply", "loadMore", "apply", "cancel"] {
                libraries.implementAction("selectColor.\(name)") { [weak self] args, _ in
                    let suffix = args.isEmpty ? "" : " " + args.map { $0.text }.joined(separator: " ")
                    self?.calls.append("\(name)\(suffix)")
                }
            }
            libraries.implementAction("ui.toast") { [weak self] args, _ in
                self?.calls.append("toast \(args.first?.text ?? "")")
            }
            libraries.implementAction("ui.alert") { [weak self] args, _ in
                self?.calls.append("alert \(args.map { $0.text }.joined(separator: "|"))")
            }
            libraries.implementAction("ui.done") { [weak self] _, _ in
                self?.calls.append("done")
            }
            libraries.implementAction("navigate.premium") { [weak self] args, _ in
                self?.calls.append("premium \(args.first?.text ?? "")")
            }
        }
    }

    private func makeRuntime(libraries: LoomLibraries) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Telegram.AppearanceViewController")
        let environment = DefaultEnvironment(strings: [
            "SelectColor.MyGifts": "My Gifts",
            "VoiceOver.Common.Color": "Color",
            "VoiceOver.Color.Red": "Red",
            "VoiceOver.Color.Green": "Green",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func ids(in runtime: LoomRuntime) -> [String: Element] {
        var out: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { out[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return out
    }

    func testAccountColorsIconsResetAndSave() throws {
        let harness = Harness(initial: baseRecord())
        let runtime = try makeRuntime(libraries: harness.libraries)

        let bar = runtime.value(of: "bar")
        if case let .record(r)? = bar {
            XCTAssertEqual(r["enabled"]?.isTruthy, true)
            XCTAssertEqual(r["loading"]?.isTruthy, false)
        } else {
            XCTFail("expected bar record")
        }

        let elements = ids(in: runtime)
        let nameSwatch = try XCTUnwrap(elements["colors_0"])
        XCTAssertEqual(nameSwatch.style.accessibilityLabel, "Color, Red")
        runtime.perform(action: try XCTUnwrap(nameSwatch.style.onTap), on: nameSwatch)
        let profileSwatch = try XCTUnwrap(elements["colors_profile_3"])
        XCTAssertEqual(profileSwatch.style.accessibilityLabel, "Color, Green")
        runtime.perform(action: try XCTUnwrap(profileSwatch.style.onTap), on: profileSwatch)
        let nameIcon = try XCTUnwrap(elements["icon_name"])
        runtime.perform(action: try XCTUnwrap(nameIcon.style.onTap), on: nameIcon)
        let profileIcon = try XCTUnwrap(elements["icon_profile"])
        runtime.perform(action: try XCTUnwrap(profileIcon.style.onTap), on: profileIcon)
        let resetName = try XCTUnwrap(elements["reset_color_name"])
        runtime.perform(action: try XCTUnwrap(resetName.style.onTap), on: resetName)
        let resetProfile = try XCTUnwrap(elements["reset_color_profile"])
        runtime.perform(action: try XCTUnwrap(resetProfile.style.onTap), on: resetProfile)
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertTrue(runtime.handle("saved"))
        XCTAssertTrue(runtime.handle("saveFailed"))
        XCTAssertTrue(runtime.handle("removed"))

        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(harness.calls, [
            "toggleColor 0 name",
            "toggleColor 3 profile",
            "showEmojiPanel name icon_name_anchor",
            "showEmojiPanel profile icon_profile_anchor",
            "resetColor name",
            "resetColor profile",
            "apply saved saveFailed closed",
            "toast SelectColor.Success.Appearance.User",
            "done",
            "toast UnknownError",
            "cancel",
        ])

        harness.push?(baseRecord(["saving": .bool(true), "changed": .bool(true)]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        if case let .record(r)? = runtime.value(of: "bar") {
            XCTAssertEqual(r["loading"]?.isTruthy, true)
            XCTAssertEqual(r["enabled"]?.isTruthy, false)
        } else {
            XCTFail("expected loading bar record")
        }
    }

    func testNonPremiumAccountPromptsPremium() throws {
        let harness = Harness(initial: baseRecord(["isPremium": .bool(false)]))
        let runtime = try makeRuntime(libraries: harness.libraries)

        XCTAssertTrue(runtime.handle("done"))
        XCTAssertTrue(runtime.handle("openPremium"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(harness.calls, [
            "alert SelectColor.Premium||openPremium",
            "premium settings",
        ])
    }

    func testChannelAndGroupActions() throws {
        let channelHarness = Harness(initial: baseRecord(["source": .string("channel"), "destination": .string("all"), "wallpaperBadge": .string("selectColorBoost:5")]))
        let channelRuntime = try makeRuntime(libraries: channelHarness.libraries)
        let channelIds = ids(in: channelRuntime)
        let channelWallpaper = try XCTUnwrap(channelIds["wallpaper"])
        channelRuntime.perform(action: try XCTUnwrap(channelWallpaper.style.onTap), on: channelWallpaper)
        XCTAssertNil(channelIds["group_block"])
        XCTAssertTrue(channelRuntime.handle("saved"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(channelHarness.calls, [
            "showChannelWallpaper",
            "toast SelectColor.Success.Appearance.Channel",
            "done",
        ])

        let groupHarness = Harness(initial: baseRecord(["source": .string("group"), "destination": .string("profile")]))
        let groupRuntime = try makeRuntime(libraries: groupHarness.libraries)
        let groupIds = ids(in: groupRuntime)
        XCTAssertNil(groupIds["preview"])
        let boost = try XCTUnwrap(groupIds["group_block"])
        groupRuntime.perform(action: try XCTUnwrap(boost.style.onTap), on: boost)
        let emojiPack = try XCTUnwrap(groupIds["emoji_pack"])
        groupRuntime.perform(action: try XCTUnwrap(emojiPack.style.onTap), on: emojiPack)
        let groupWallpaper = try XCTUnwrap(groupIds["wallpaper"])
        groupRuntime.perform(action: try XCTUnwrap(groupWallpaper.style.onTap), on: groupWallpaper)
        XCTAssertTrue(groupRuntime.handle("saved"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(groupHarness.calls, [
            "boost",
            "showEmojiPack",
            "showChannelWallpaper",
            "toast SelectColor.Success.Appearance.Group",
            "done",
        ])
    }

    func testWearableGiftsCollectionsAndBuyPanel() throws {
        let giftCard: Value = .record([
            "id": .string("gift.g1"),
            "key": .string("g1"),
            "giftId": .string("77"),
            "label": .string("Gift"),
            "glass": .bool(false),
            "surface": .string("#ffffffff"),
            "dark": .bool(false),
            "tint": .string("#ffffff80"),
            "clip": .bool(true),
            "sticker": .string(""),
            "market": .bool(false),
            "text": .null,
            "price": .null,
            "starsLine": .null,
            "priceBadge": .null,
            "ribbon": .null,
            "backdrop": .string(""),
            "patternOnly": .bool(false),
            "avatar": .string(""),
            "pinned": .bool(false),
            "invisible": .bool(false),
            "locked": .bool(false),
            "ton": .null,
            "premiumBorder": .string(""),
            "toggle": .null,
            "height": .int(120),
            "payment": .bool(false),
            "value": .string(""),
            "backdropCenter": .double(60),
        ])
        let harness = Harness(initial: baseRecord([
            "source": .string("account"),
            "destination": .string("profile"),
            "showGifts": .bool(true),
            "selectedCollection": .int(0),
            "giftRows": .list([.record(["id": .string("gifts_-1_0"), "items": .list([giftCard])])]),
            "selectedGiftId": .string("77"),
            "buyPrice": .string("500 Stars"),
        ]))
        let runtime = try makeRuntime(libraries: harness.libraries)
        let elements = ids(in: runtime)

        let gift = try XCTUnwrap(elements["gift.g1"])
        runtime.perform(action: try XCTUnwrap(gift.style.onTap), on: gift)
        let collections = try XCTUnwrap(elements["collections"])
        XCTAssertEqual(collections.style.steps, .list([
            .record(["id": "-1", "title": "My Gifts", "icon": "", "tab": -1]),
            .record(["id": "42", "title": "Plush Pepe", "icon": "selectColorCollectionIcon:7", "tab": 42]),
        ]))
        XCTAssertEqual(collections.parent?.style.accessibilityRole, "tabGroup")
        XCTAssertEqual(collections.parent?.style.accessibilityLabel, "VoiceOver.Common.Filter")
        runtime.perform(action: try XCTUnwrap(collections.style.onChange), on: collections, arguments: [.int(1)])
        let buy = try XCTUnwrap(elements["buy_button"])
        runtime.perform(action: try XCTUnwrap(buy.style.onTap), on: buy)
        XCTAssertTrue(runtime.handle("closed"))
        XCTAssertTrue(runtime.handle("scrollEnd"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(harness.calls, [
            "wearCollectible g1",
            "selectCollection 42",
            "buyAndApply false closed",
            "done",
            "loadMore",
        ])
    }

    private func manyCollections(_ count: Int) -> Value {
        var records: [Value] = [.record(["id": .string("-1"), "title": .null, "icon": .string(""), "tab": .int(-1)])]
        for index in 0..<count {
            records.append(.record(["id": .string(String(100 + index)), "title": .string("Collection number \(index)"), "icon": .string("selectColorCollectionIcon:\(index)"), "tab": .int(100 + index)]))
        }
        return .list(records)
    }

    private func assertCollectionsStayInTheCard(_ overrides: [String: Value], emptyId: String, collectionCount: Int = 40, file: StaticString = #filePath, line: UInt = #line) throws {
        var values: [String: Value] = [
            "source": .string("account"),
            "showGifts": .bool(true),
            "hasCollections": .bool(true),
            "collections": manyCollections(collectionCount),
            "giftRows": .list([]),
        ]
        for (key, value) in overrides { values[key] = value }
        let harness = Harness(initial: baseRecord(values))
        let runtime = try makeRuntime(libraries: harness.libraries)
        runtime.set("screenWidth", .int(640))
        _ = runtime.flush()
        LayoutEngine(measurer: TextSystem(theme: .light)).layout(runtime.root, in: CGSize(width: 640, height: 900))
        let elements = ids(in: runtime)
        let collections = try XCTUnwrap(elements["collections"], file: file, line: line)
        let strip = try XCTUnwrap(collections.parent, file: file, line: line)
        var cardCandidate = strip.parent
        while let candidate = cardCandidate, candidate.kind.isTransparent { cardCandidate = candidate.parent }
        let card = try XCTUnwrap(cardCandidate, file: file, line: line)
        XCTAssertEqual(card.frame.width, 600, file: file, line: line)
        XCTAssertEqual(card.frameInRoot.minX, 20, file: file, line: line)
        XCTAssertEqual(strip.frame.width, 600, file: file, line: line)
        if collectionCount > 10 {
            XCTAssertEqual(collections.frame.width, 576, file: file, line: line)
            XCTAssertEqual(collections.frameInRoot.minX, 32, file: file, line: line)
            XCTAssertEqual(collections.frameInRoot.maxX, 608, file: file, line: line)
        } else {
            XCTAssertLessThan(collections.frame.width, 576, file: file, line: line)
        }
        XCTAssertEqual(collections.frameInRoot.midX, 320, file: file, line: line)
        XCTAssertEqual(try XCTUnwrap(card.parent, file: file, line: line).frame.width, 640, file: file, line: line)
        let empty = try XCTUnwrap(elements[emptyId], file: file, line: line)
        XCTAssertEqual(empty.frame.width, 600, file: file, line: line)
        XCTAssertEqual(empty.frameInRoot.midX, 320, file: file, line: line)
        let sticker = try XCTUnwrap(empty.descendant { $0.kind == .media }, file: file, line: line)
        XCTAssertEqual(sticker.frameInRoot.midX, 320, file: file, line: line)
    }

    func testNamePreviewDrawsItsBackdropAndOnlyTheChatRowIsHosted() throws {
        let text = try source()
        let preview = try XCTUnwrap(text.range(of: "component NamePreview()")).upperBound
        let end = try XCTUnwrap(text.range(of: "component ProfilePreview()")).lowerBound
        let body = String(text[preview..<end])
        XCTAssertTrue(body.contains("Wallpaper()"))
        XCTAssertTrue(body.contains("Divider().alignSelf(.bottom)"))
        XCTAssertEqual(body.components(separatedBy: "Media(").count - 1, 1)
        XCTAssertFalse(text.contains("hasCustomWallpaper"))

        try assertPreview(bubbled: true, drawsWallpaper: true)
        try assertPreview(bubbled: false, drawsWallpaper: false)
    }

    private func assertPreview(bubbled: Bool, drawsWallpaper: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let harness = Harness(initial: baseRecord(["bubbled": .bool(bubbled)]))
        let runtime = try makeRuntime(libraries: harness.libraries)
        let system = TextSystem(theme: .light)
        system.measureMedia = { element, width in
            element.style.image == "selectColorPreview:1" ? CGSize(width: width, height: 100) : nil
        }
        LayoutEngine(measurer: system).layout(runtime.root, in: CGSize(width: 640, height: 900))
        let preview = try XCTUnwrap(ids(in: runtime)["preview"], file: file, line: line)
        var media: [Element] = []
        var wallpapers = 0
        func visit(_ e: Element) {
            if e.style.image == "selectColorPreview:1" { media.append(e) }
            if case let .record(g) = e.style.gradient, g["type"]?.text == "wallpaper" { wallpapers += 1 }
            e.children.forEach(visit)
        }
        visit(preview)
        XCTAssertEqual(media.count, 1, file: file, line: line)
        XCTAssertEqual(wallpapers, drawsWallpaper ? 1 : 0, file: file, line: line)
        XCTAssertEqual(preview.frame.height, 124, file: file, line: line)
    }

    func testManyCollectionsKeepTheNameTabEmptyStateInTheCard() throws {
        try assertCollectionsStayInTheCard([
            "destination": .string("name"),
            "selectedCollectionId": .int(-1),
        ], emptyId: "gifts_none")
    }

    func testManyCollectionsKeepTheProfileTabEmptyCollectionInTheCard() throws {
        try assertCollectionsStayInTheCard([
            "destination": .string("profile"),
            "selectedCollection": .int(30),
            "selectedCollectionId": .int(130),
            "resaleEmpty": .bool(true),
        ], emptyId: "gifts_empty")
    }

    func testFewCollectionsStayCentredInTheCard() throws {
        try assertCollectionsStayInTheCard([
            "destination": .string("name"),
            "selectedCollectionId": .int(-1),
        ], emptyId: "gifts_none", collectionCount: 2)
    }

    func testDoneGatingHiddenRowsAndBrowseGiftsLink() throws {
        let harness = Harness(initial: baseRecord([
            "destination": .string("profile"),
            "changed": .bool(false),
            "canResetName": .bool(false),
            "canResetProfile": .bool(false),
            "showGifts": .bool(true),
            "selectedCollectionId": .int(-1),
            "giftRows": .list([]),
        ]))
        let runtime = try makeRuntime(libraries: harness.libraries)

        if case let .record(r)? = runtime.value(of: "bar") {
            XCTAssertEqual(r["enabled"]?.isTruthy, false)
            XCTAssertEqual(r["loading"]?.isTruthy, false)
        } else {
            XCTFail("expected bar record")
        }

        let elements = ids(in: runtime)
        XCTAssertNil(elements["colors"])
        XCTAssertNotNil(elements["colors_profile"])
        XCTAssertNil(elements["reset_color_name"])
        XCTAssertNil(elements["reset_color_profile"])
        XCTAssertNil(elements["buy_button"])

        let none = try XCTUnwrap(elements["gifts_none"])
        var linkText: Element?
        none.forEachDescendant { if linkText == nil, $0.style.onLink != nil { linkText = $0 } }
        let text = try XCTUnwrap(linkText)
        runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string("browse")])

        harness.push?(baseRecord(["saving": .bool(true)]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("done"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertEqual(harness.calls, ["browseGifts"])
    }

    func testEmptyGiftsStates() throws {
        let harness = Harness(initial: baseRecord([
            "source": .string("account"),
            "destination": .string("profile"),
            "showGifts": .bool(true),
            "selectedCollectionId": .int(-1),
            "giftRows": .list([]),
        ]))
        let runtime = try makeRuntime(libraries: harness.libraries)
        XCTAssertNotNil(ids(in: runtime)["gifts_none"])

        harness.push?(baseRecord([
            "source": .string("account"),
            "destination": .string("profile"),
            "showGifts": .bool(true),
            "selectedCollectionId": .int(99),
            "resaleLoading": .bool(true),
            "giftRows": .list([]),
        ]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        XCTAssertNotNil(ids(in: runtime)["gifts_loading"])

        harness.push?(baseRecord([
            "source": .string("account"),
            "destination": .string("profile"),
            "showGifts": .bool(true),
            "selectedCollectionId": .int(99),
            "resaleEmpty": .bool(true),
            "giftRows": .list([]),
        ]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        XCTAssertNotNil(ids(in: runtime)["gifts_empty"])
    }
}
