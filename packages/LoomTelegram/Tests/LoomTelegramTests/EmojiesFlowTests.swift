import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class EmojiesFlowTests: XCTestCase {
    static let legacyBehaviours: [String] = [
        "1. Lifecycle (legacy viewWillAppear/viewDidAppear/viewWillDisappear and the picker's dataHostWillAppear/WillDisappear/prepareReleasedData): willAppear puts the data on stage, loads the full set and scrolls back to the last-sent pack once rebuilt; willDisappear takes it off stage (release after 5 min hidden); the picker popover's hostWillAppear/hostWillDisappear/prepare reach the data lifecycle; ready flips when data arrives. [loom: testLifecycleAndTabsNavigationAndReorder; the lifecycle itself is swift]",
        "2. Top pack tabs: Recent tab scrolls to top; Unicode Segments tab expands the 8-segment strip and scrolls to the selected segment; installed and featured pack tabs scroll to the pack; the list's topmost visible section highlights its tab and segment while scrolling (legacy scroll handler). [loom: testLifecycleAndTabsNavigationAndReorder]",
        "3. Installed pack tab reorder via hold-drag persists CloudEmojiPacks order. [loom: testLifecycleAndTabsNavigationAndReorder]",
        "4. Installed pack tab context menu removes/archives pack; Control-click adds Copy thumbnail (Dev.) and Save all (Dev.); featured pack tabs have no remove menu. [loom: testPackTabContextMenuRemoveArchiveAndDevActions]",
        "5. Unicode emoji tap delivers emoji and anchor rect; drag forwards unicode drag when enabled. [loom: testUnicodeTapDragSkinToneAndRemoveFromRecent]",
        "6. Unicode emoji context menu shows skin-tone modifiers (saving/clearing in Postbox) and Remove From Recent for recent items. [loom: testUnicodeTapDragSkinToneAndRemoveFromRecent]",
        "7. Animated/custom emoji tap enforces Premium gate in emoji/stories (unless ignorePremium or self-chat), alerting EmojiPack.PremiumAlert and opening Premium stickers onboarding on dismiss; otherwise sends item with packId and anchor rect. [loom: testAnimatedTapPremiumGateLongPressAndDrag]",
        "8. Animated/custom emoji long-press sends large reaction when sendLargeReaction is provided, otherwise opens quick preview peek; drag respects Premium gate. [loom: testAnimatedTapPremiumGateLongPressAndDrag]",
        "9. Pack headers open pack preview modal via viewSet (except messageEffects); Unlock/Restore buttons open Premium emoji onboarding (closing the reactions window through closeCurrent); Add button installs pack. [loom: testPackHeadersUnlockRestoreAddViewSetAndCollapseReveal; closeCurrent is swift]",
        "10. Collapsible packs (3 rows) and status recents (5 rows) show +N tile; tapping reveals remaining items and notifies windowed store. [loom: testPackHeadersUnlockRestoreAddViewSetAndCollapseReveal, testContextMenusAcrossEmojiReactionsAndStatusModes]",
        "11. Animated emoji context menus: reactions/quickReaction (Set As Quick, Copy); status (5 expiration timers 1h/2h/8h/1d/2d + debug Focus Filter + toast, skipped for bundle icons); emoji/stories/selectAvatar (Set as Status when premium custom emoji, Remove From Recent when recent, View Emoji Set and Copy for packs); Control-click Copy thumbnail (Dev.) for animated stickers. [loom: testContextMenusAcrossEmojiReactionsAndStatusModes]",
        "12. Reactions Recently Used sticky header Clear button clears recently used reactions. [loom: testContextMenusAcrossEmojiReactionsAndStatusModes]",
        "13. Message effects mode hides top tabs, renders big cells, and disables viewSet on section header. [loom: testMessageEffectsSearchCategoriesPaginationAndKeyboard]",
        "14. Search input hides top tabs, updates search focus and query, shows loading shimmer and empty state, supports inline emoji categories and Back button, paginates via .loadMore(hasMore: hasMoreSearch). [loom: testMessageEffectsSearchCategoriesPaginationAndKeyboard]",
        "15. Keyboard and picker commands: Cmd+F focuses search; Escape cancels active search/category (the picker takes it) or passes through (the picker closes); re-tapping the Emoji tab (scrollup) resets search and category and scrolls to top; the picker's search toggle focuses or clears. [loom: testMessageEffectsSearchCategoriesPaginationAndKeyboard; EntertainmentViewController's handleTaking/handle calls are swift]",
        "16. Opening animation: reactions carried from the quick bar keep their cell identity and skip the spring. Newly revealed emoji and tabs scale in unless the window has to move up near the screen bottom. [loom: testAppearanceAnimationPlaysOnRequest, testReactionExpansionKeepsCarriedCellsStable]",
        "17. Picker chrome: the menu-panel style of the chat input picker (usesMenuPanel) switches tabs, search and selection fills to the picker colours. [loom: testMenuPanelChromeNoSwipeAndFocus]",
        "18. No section swipe over the pack tabs and the search band (legacy supportSwipes); the search field is not focused when the panel opens (legacy never focused it). [loom: testMenuPanelChromeNoSwipeAndFocus]",
        "19. The chat input picker passes the emoji search query with sent stickers and GIFs (legacy effectiveSearchView.query). [swift: EntertainmentViewController.emojiQuery reads currentState query]",
        "20. Glass-surface pickers (story viewer, story privacy, translate, editing and rich-text pickers) show in a clear popover (legacy popoverBackgroundColor); the others keep the popover background. [loom: meta popoverBackgroundState asserted in the harness; the slot value comes from the host state, swift]",
        "21. External selection (legacy setSelectedItem/setSelectedItems/updateSelectedItems from channel reactions, forum topic, QrStudio, story reaction picker): the handle's selection reaches the snapshot and selected items draw the selection fill, the 0.8 scale and the order badge. [loom: testSelectionAndOrderBadgesRender; EmojiesPanel.setSelectedItems -> session snapshot is swift]",
        "22. Forum topic icon (legacy setExternalForumTitle): the letter icon built from the title and colour replaces the first topic item and the selection follows. [swift: EmojiesPanel.setExternalForumTitle -> snapshot externalTopicTitle/IconColor]",
        "23. Group emoji pack (legacy update(with:chatInteraction:)): in emoji and stories modes a supergroup's emoji pack loads once per chat and shows as the GROUP EMOJI section and tab; other modes and chats load none. [swift: EmojiesPanel keeps peerId and supergroupId strongly; session.chatUpdated]",
        "24. Caller options kept from the legacy initializer and properties: mode, selected items, presentation, color tint (tabs and bundle icons), ignorePremium, ordered tags, glass, glass surface, bottom inset (the chat input picker's tab strip), deferred full set until the picker is shown, and the QrStudio static emoji filter. [swift: EmojiesController parameters -> EmojiesLoomLibrary.Options]",
        "25. Deferred full set (legacy defersFullSetUntilShown): the chat input picker loads the full set only once the panel appears inside a visible picker (willAppear with hostWillAppear), not during the hidden preload. [loom: visibility events asserted in testLifecycleAndTabsNavigationAndReorder; the gating is swift in session.showIfVisible]",
        "26. The Unicode emoji segments (emojiesInstance, built from EmojiPanelStore) are read on prepareQueue in the same data callback that marks the panel ready, as legacy entries were, so the first ready record already carries the recents and the Unicode categories and the main thread never touches them. [loom: testUnicodeSectionsAppearWhenTheSegmentsArrive; the prepareQueue read is swift]",
        "27. Search categories (legacy AnimatedEmojiesCategories in the left-oriented SearchView): at rest the magnifier and placeholder keep the leading edge and the category strip takes the rest of the pill at its trailing edge (categoryRect: min(field - holder, count * 30)), never under the field; while the field is focused (also after its query is deleted) or search is active the strip is gone and the field spans the pill, and it comes back once the field leaves focus; the field keeps focus when typing moves the band above the tabs and back; a selected category shows the back button and the strip from 35 pt (revealedCategoryRect); the pill is vibrant mixed with black (pickerSearch) on transparent, glass and menu-panel pickers, theme.search (surface) otherwise; theme icons and server emoji icons alike. [loom: testSearchCategoriesSitBesideTheFieldAndHideWhileItIsFocused]",
    ]

    private final class Harness {
        private(set) var runtime: LoomRuntime!
        var calls: [String: [[Value]]] = [:]
        var update: ((Value) -> Void)?
        var controlClick = false
        var skinMap: [String: [Value]] = [:]
        var visibleUpdate: ((Value) -> Void)?
        var visibleOffsets: [Value] = []

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.emojies.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.title, "Telegram.EmojiesController")
            XCTAssertEqual(document.meta["background"], .string("clear"))
            XCTAssertEqual(document.meta["acceptsFocus"], .bool(false))
            XCTAssertEqual(document.meta["widthState"], .string("width"))
            XCTAssertEqual(document.meta["ready"], .string("ready"))
            XCTAssertEqual(document.meta["structuralAnimation"], .int(0))
            XCTAssertNil(document.meta["scrollEndDistance"])
            XCTAssertEqual(document.meta["scrollState"], .string("offset"))
            XCTAssertEqual(document.meta["autoFocus"], .bool(false))
            XCTAssertEqual(document.meta["noSwipe"], .string("packTabs,searchBar"))
            XCTAssertEqual(document.meta["popoverBackgroundState"], .string("popoverBackground"))

            libraries.implementSource("emojies.state") { [weak self] _, _, update in
                self?.update = update
                return {}
            }
            libraries.implementSource("emojies.visibleSection") { [weak self] args, _, update in
                self?.visibleOffsets.append(args.first ?? .null)
                self?.visibleUpdate = update
                update(.record(["tabId": .string(""), "segmentId": .int(0)]))
                return {}
            }
            libraries.implement("emojies.mediaTime") { _ in
                .double(1234.5)
            }
            libraries.implementSource("motion.reduced") { _, _, update in
                update(.bool(false))
                return {}
            }
            libraries.implement("emojies.duration") { args in
                let sec = args.first?.asInt ?? 0
                if sec >= 86400 { return .string("\(sec / 86400)d") }
                return .string("\(sec / 3600)h")
            }
            libraries.implement("emojies.skinVariants") { [weak self] args in
                let key = args.first?.asString ?? ""
                return .list(self?.skinMap[key] ?? [])
            }
            libraries.implement("emojies.isControlClick") { [weak self] _ in
                .bool(self?.controlClick ?? false)
            }
            let actions = LoomTelegramLibraries.emojies.functions.filter { $0.kind == .action }.map(\.name)
            for action in actions + ["ui.alert", "ui.menu", "ui.toast", "ui.focus", "ui.pass"] {
                libraries.implementAction(action) { [weak self] args, _ in
                    self?.calls[action, default: []].append(args)
                }
            }

            runtime = LoomRuntime(document: document, initialState: ["width": .int(350)], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func push(_ record: [String: Value]) {
            var full: [String: Value] = [
                "ready": .bool(true),
                "mode": .string("emoji"),
                "isPremium": .bool(false),
                "userIsPremium": .bool(false),
                "isSelfChat": .bool(false),
                "ignorePremium": .bool(false),
                "isTransparent": .bool(false),
                "isGlass": .bool(false),
                "showsGlassSurface": .bool(false),
                "usesMenuPanel": .bool(false),
                "blackChrome": .bool(false),
                "isFocusSearch": .bool(false),
                "canDrag": .bool(false),
                "canSendLarge": .bool(false),
                "debugFocusFilter": .bool(false),
                "bottomInset": .double(0),
                "searchActive": .bool(false),
                "searchLoading": .bool(false),
                "hasMoreSearch": .bool(false),
                "categories": .list([]),
                "hasRecentTab": .bool(true),
                "hasSegmentsTab": .bool(true),
                "recentTabIcon": .string("emojies:tab:recent:normal"),
                "recentTabActiveIcon": .string("emojies:tab:recent:active"),
                "segments": .list([
                    .record(["id": .int(1), "icon": .string("emojies:seg:1:normal"), "activeIcon": .string("emojies:seg:1:active")]),
                    .record(["id": .int(2), "icon": .string("emojies:seg:2:normal"), "activeIcon": .string("emojies:seg:2:active")]),
                ]),
                "installedTabs": .list([]),
                "featuredTabs": .list([]),
                "sections": .list([]),
            ]
            for (k, v) in record { full[k] = v }
            update?(.record(full))
            _ = runtime.flush()
            realizeAll()
        }

        func realizeAll() {
            runtime.root.forEachDescendant { el in
                if el.isLazy {
                    for i in 0 ..< el.rowCount {
                        _ = runtime.realize(el, row: i)
                    }
                }
            }
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            realizeAll()
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func handle(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args), name)
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let el = try XCTUnwrap(element(id), id)
            let action = try XCTUnwrap(el.style.onTap, id)
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }

        func longPress(_ id: String) throws {
            let el = try XCTUnwrap(element(id), id)
            let action = try XCTUnwrap(el.style.onLongPress, id)
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }

        func menu(_ id: String) throws {
            let el = try XCTUnwrap(element(id), id)
            let action = try XCTUnwrap(el.style.onMenu, id)
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }

        func drag(_ id: String, dx: Double, dy: Double, ended: Bool) throws {
            let el = try XCTUnwrap(element(id), id)
            let action = try XCTUnwrap(el.style.onDrag, id)
            runtime.perform(action: action, on: el, arguments: [.double(dx), .double(dy), .bool(ended)])
            _ = runtime.flush()
        }

        func lastMenuIds() -> [String] {
            guard let last = calls["ui.menu"]?.last, last.count > 1, let items = last[1].asList else { return [] }
            return items.compactMap { item in
                if case let .record(r) = item { return r["id"]?.asString }
                return nil
            }
        }
    }

    private func animItem(
        _ id: String,
        premium: Bool = false,
        custom: Bool = true,
        animatedSticker: Bool = false,
        bundle: Bool = false,
        locked: Bool = false,
        selected: String = "",
        order: Int? = nil,
        placeholder: Bool = false
    ) -> Value {
        .record([
            "id": .string(id),
            "media": .string("emojiesFile:" + id),
            "label": .string("😀"),
            "isPremium": .bool(premium),
            "isCustomEmoji": .bool(custom),
            "isAnimatedSticker": .bool(animatedSticker),
            "isBundle": .bool(bundle),
            "locked": .bool(locked),
            "selected": .string(selected),
            "order": order.map(Value.int) ?? .null,
            "placeholder": .bool(placeholder),
            "collectible": .bool(false),
        ])
    }

    private func animSection(
        id: String,
        packId: String = "",
        revealId: String = "",
        title: String = "",
        actionKind: String = "",
        isBig: Bool = false,
        isRecent: Bool = false,
        collapsible: Bool = false,
        isStatusCap: Bool = false,
        collapseRows: Int = 0,
        totalCount: Int? = nil,
        items: [Value]
    ) -> Value {
        .record([
            "id": .string(id),
            "kind": .string("animatedBlock"),
            "packId": .string(packId),
            "revealId": .string(revealId),
            "title": .string(title),
            "groupEmojiPack": .bool(false),
            "lockedHeader": .bool(actionKind == "unlock" || actionKind == "restore"),
            "actionKind": .string(actionKind),
            "isBig": .bool(isBig),
            "isRecent": .bool(isRecent),
            "isCollectibles": .bool(false),
            "collapsible": .bool(collapsible),
            "isStatusCap": .bool(isStatusCap),
            "collapseRows": .int(collapseRows),
            "totalCount": .int(totalCount ?? items.count),
            "items": .list(items),
        ])
    }

    func testLifecycleAndTabsNavigationAndReorder() throws {
        let h = try Harness()
        XCTAssertEqual(h.runtime.value(of: "ready"), .bool(false))
        for event in ["willAppear", "willDisappear", "hostWillAppear", "hostWillDisappear", "prepare"] {
            h.handle(event)
        }
        XCTAssertEqual(h.calls["emojies.visibility"], ["willAppear", "willDisappear", "hostWillAppear", "hostWillDisappear", "prepare"].map { [.string($0)] })
        h.push([
            "installedTabs": .list([
                .record(["id": .string("10"), "title": .string("Pack A"), "media": .string("emojiesTab:10"), "badge": .string(""), "archive": .bool(false)]),
                .record(["id": .string("20"), "title": .string("Pack B"), "media": .string("emojiesTab:20"), "badge": .string("lock"), "archive": .bool(true)]),
            ]),
            "featuredTabs": .list([
                .record(["id": .string("30"), "title": .string("Featured"), "media": .string("emojiesTab:30"), "badge": .string("plus"), "archive": .bool(false)]),
            ]),
        ])
        XCTAssertEqual(h.runtime.value(of: "ready"), .bool(true))

        try h.tap("segments")
        XCTAssertEqual(h.runtime.value(of: "activeTab"), .string("segments"))
        XCTAssertEqual(h.runtime.value(of: "activeSegment"), .int(1))
        XCTAssertEqual(h.calls["emojies.scrollTo"]?.last, [.string("seg_1")])
        XCTAssertNotNil(h.element("segTab.2"))

        try h.tap("segTab.2")
        XCTAssertEqual(h.runtime.value(of: "activeSegment"), .int(2))
        XCTAssertEqual(h.calls["emojies.scrollTo"]?.last, [.string("seg_2")])

        try h.tap("pack_10")
        XCTAssertEqual(h.runtime.value(of: "activeTab"), .string("pack_10"))
        XCTAssertEqual(h.calls["emojies.scrollTo"]?.last, [.string("pack_10")])

        try h.tap("recent")
        XCTAssertEqual(h.runtime.value(of: "activeTab"), .string("recent"))
        XCTAssertEqual(h.calls["emojies.scrollTo"]?.last, [.string("top")])

        h.runtime.set("offset", .double(420))
        _ = h.runtime.flush()
        XCTAssertEqual(h.visibleOffsets.last, .double(420))
        h.visibleUpdate?(.record(["tabId": .string("pack_20"), "segmentId": .int(0)]))
        _ = h.runtime.flush()
        XCTAssertEqual(h.runtime.value(of: "activeTab"), .string("pack_20"))
        h.visibleUpdate?(.record(["tabId": .string("segments"), "segmentId": .int(3)]))
        _ = h.runtime.flush()
        XCTAssertEqual(h.runtime.value(of: "activeTab"), .string("segments"))
        XCTAssertEqual(h.runtime.value(of: "activeSegment"), .int(3))
        h.visibleUpdate?(.record(["tabId": .string(""), "segmentId": .int(0)]))
        _ = h.runtime.flush()
        XCTAssertEqual(h.runtime.value(of: "activeTab"), .string("segments"))

        h.handle("movePack", [.int(0), .int(1)])
        XCTAssertEqual(h.calls["emojies.reorderPack"], [[.int(0), .int(1)]])
        h.handle("movePack", [.int(1), .int(1)])
        XCTAssertEqual(h.calls["emojies.reorderPack"]?.count, 1)
    }

    func testPackTabContextMenuRemoveArchiveAndDevActions() throws {
        let h = try Harness()
        h.push([
            "installedTabs": .list([
                .record(["id": .string("10"), "title": .string("Pack A"), "media": .string("emojiesTab:10"), "badge": .string(""), "archive": .bool(false)]),
                .record(["id": .string("20"), "title": .string("Pack B"), "media": .string("emojiesTab:20"), "badge": .string(""), "archive": .bool(true)]),
            ]),
            "featuredTabs": .list([
                .record(["id": .string("30"), "title": .string("Featured"), "media": .string("emojiesTab:30"), "badge": .string("plus"), "archive": .bool(false)]),
            ]),
        ])

        try h.menu("pack_10")
        XCTAssertEqual(h.lastMenuIds(), ["remove"])
        h.handle("packTabMenuAction", [.string("remove")])
        XCTAssertEqual(h.calls["emojies.removePack"], [[.string("10")]])

        h.controlClick = true
        try h.menu("pack_20")
        XCTAssertEqual(h.lastMenuIds(), ["remove", "devCopyThumb", "devSaveAll"])
        h.handle("packTabMenuAction", [.string("devCopyThumb")])
        h.handle("packTabMenuAction", [.string("devSaveAll")])
        XCTAssertEqual(h.calls["emojies.devPackAction"], [[.string("copyThumb"), .string("20")], [.string("saveAll"), .string("20")]])

        let before = h.calls["ui.menu"]?.count ?? 0
        try h.menu("pack_30")
        XCTAssertEqual(h.calls["ui.menu"]?.count ?? 0, before)
    }

    func testUnicodeTapDragSkinToneAndRemoveFromRecent() throws {
        let h = try Harness()
        h.skinMap["👍"] = [
            .record(["emoji": .string("👍"), "modifier": .string("")]),
            .record(["emoji": .string("👍🏽"), "modifier": .string("🏽")]),
        ]
        h.push([
            "canDrag": .bool(true),
            "sections": .list([
                .record([
                    "id": .string("seg_block_0_0"),
                    "kind": .string("unicodeBlock"),
                    "isRecent": .bool(true),
                    "items": .list([
                        .record(["id": .string("u1"), "emoji": .string("👍🏻"), "unmodified": .string("👍"), "source": .string("👍🏻"), "order": .int(1)]),
                    ]),
                ]),
                .record([
                    "id": .string("seg_block_1_0"),
                    "kind": .string("unicodeBlock"),
                    "isRecent": .bool(false),
                    "items": .list([
                        .record(["id": .string("u2"), "emoji": .string("😀"), "unmodified": .string("😀"), "source": .string("😀"), "order": .null]),
                    ]),
                ]),
            ]),
        ])

        try h.tap("u.u1")
        XCTAssertEqual(h.calls["emojies.sendUnicode"], [[.string("👍🏻"), .string("u.u1")]])

        try h.drag("u.u1", dx: 12, dy: 4, ended: false)
        try h.drag("u.u1", dx: 20, dy: 8, ended: true)
        XCTAssertEqual(h.calls["emojies.dragItem"], [
            [.string("unicode"), .string("👍🏻"), .double(12), .double(4), .bool(false)],
            [.string("unicode"), .string("👍🏻"), .double(20), .double(8), .bool(true)],
        ])

        try h.menu("u.u1")
        XCTAssertEqual(h.lastMenuIds(), ["skin_0", "skin_1", "removeRecent"])
        h.handle("unicodeMenuAction", [.string("skin_1")])
        XCTAssertEqual(h.calls["emojies.setSkinTone"], [[.string("👍"), .string("🏽"), .string("👍🏻")]])
        h.handle("unicodeMenuAction", [.string("skin_0")])
        XCTAssertEqual(h.calls["emojies.setSkinTone"]?.last, [.string("👍"), .string(""), .string("👍🏻")])
        h.handle("unicodeMenuAction", [.string("removeRecent")])
        XCTAssertEqual(h.calls["emojies.removeRecentUnicode"], [[.string("👍🏻")]])

        let before = h.calls["ui.menu"]?.count ?? 0
        try h.menu("u.u2")
        XCTAssertEqual(h.calls["ui.menu"]?.count ?? 0, before)
    }

    func testAnimatedTapPremiumGateLongPressAndDrag() throws {
        let h = try Harness()
        let section = animSection(id: "pack_100", packId: "100", title: "Premium Pack", items: [
            animItem("p1", premium: true),
            animItem("f1", premium: false),
            animItem("ph", placeholder: true),
        ])
        h.push([
            "mode": .string("emoji"),
            "userIsPremium": .bool(false),
            "isSelfChat": .bool(false),
            "ignorePremium": .bool(false),
            "canDrag": .bool(true),
            "canSendLarge": .bool(false),
            "sections": .list([section]),
        ])

        try h.tap("a.pack_100.p1")
        XCTAssertNil(h.calls["emojies.sendAnimated"])
        XCTAssertEqual(h.calls["ui.alert"], [[.string("EmojiPack.PremiumAlert"), .string(""), .string("unlockPremiumStickers")]])
        h.handle("unlockPremiumStickers")
        XCTAssertEqual(h.calls["emojies.openPremium"], [[.string("stickers")]])

        try h.tap("a.pack_100.f1")
        XCTAssertEqual(h.calls["emojies.sendAnimated"], [[.string("f1"), .string("100"), .null, .string("a.pack_100.f1")]])

        try h.tap("a.pack_100.ph")
        XCTAssertEqual(h.calls["emojies.sendAnimated"]?.count, 1)

        try h.drag("a.pack_100.p1", dx: 5, dy: 5, ended: false)
        XCTAssertNil(h.calls["emojies.dragItem"])
        try h.drag("a.pack_100.f1", dx: 5, dy: 5, ended: true)
        XCTAssertEqual(h.calls["emojies.dragItem"], [[.string("animated"), .string("f1"), .double(5), .double(5), .bool(true)]])

        try h.longPress("a.pack_100.f1")
        XCTAssertEqual(h.calls["emojies.peek"], [[.string("f1")]])

        h.push([
            "mode": .string("emoji"),
            "userIsPremium": .bool(false),
            "isSelfChat": .bool(true),
            "canSendLarge": .bool(true),
            "sections": .list([section]),
        ])
        try h.tap("a.pack_100.p1")
        XCTAssertEqual(h.calls["emojies.sendAnimated"]?.last, [.string("p1"), .string("100"), .null, .string("a.pack_100.p1")])

        try h.longPress("a.pack_100.p1")
        XCTAssertEqual(h.calls["emojies.sendLarge"], [[.string("p1"), .string("a.pack_100.p1")]])
    }

    func testPackHeadersUnlockRestoreAddViewSetAndCollapseReveal() throws {
        let h = try Harness()
        let items30 = (0..<30).map { animItem("i\($0)", premium: true) }
        h.push([
            "sections": .list([
                animSection(id: "pack_1", packId: "1", revealId: "1", title: "Locked Pack", actionKind: "unlock", collapsible: true, collapseRows: 3, totalCount: 30, items: items30),
                animSection(id: "pack_2", packId: "2", title: "Restore Pack", actionKind: "restore", items: [animItem("r1")]),
                animSection(id: "pack_3", packId: "3", title: "Free Pack", actionKind: "add", items: [animItem("a1")]),
            ]),
        ])

        XCTAssertNotNil(h.element("more.1"))
        XCTAssertNil(h.element("a.pack_1.i25"))
        try h.tap("more.1")
        XCTAssertEqual(h.calls["emojies.revealSection"], [[.string("1")]])
        XCTAssertNil(h.element("more.1"))
        XCTAssertNotNil(h.element("a.pack_1.i25"))

        try h.tap("packHeader.1")
        XCTAssertEqual(h.calls["emojies.viewSet"], [[.string("1")]])

        try h.tap("headerAction.1")
        try h.tap("headerAction.2")
        XCTAssertEqual(h.calls["emojies.openPremium"], [[.string("emoji")], [.string("emoji")]])

        try h.tap("headerAction.3")
        XCTAssertEqual(h.calls["emojies.installPack"], [[.string("3")]])
    }

    func testContextMenusAcrossEmojiReactionsAndStatusModes() throws {
        let h = try Harness()
        h.controlClick = true
        h.push([
            "mode": .string("emoji"),
            "userIsPremium": .bool(true),
            "sections": .list([
                animSection(id: "recent_animated", isRecent: true, items: [animItem("rec1", custom: true)]),
                animSection(id: "pack_9", packId: "9", title: "Custom Pack", items: [animItem("pk1", custom: true, animatedSticker: true)]),
            ]),
        ])

        try h.menu("a.recent_animated.rec1")
        XCTAssertEqual(h.lastMenuIds(), ["setStatus", "removeRecent"])
        h.handle("animatedMenuAction", [.string("setStatus")])
        h.handle("animatedMenuAction", [.string("removeRecent")])
        XCTAssertEqual(h.calls["emojies.setStatus"], [[.string("rec1")]])
        XCTAssertEqual(h.calls["emojies.removeRecentAnimated"], [[.string("rec1")]])

        try h.menu("a.pack_9.pk1")
        XCTAssertEqual(h.lastMenuIds(), ["devCopyThumb", "setStatus", "viewSet", "copy"])
        h.handle("animatedMenuAction", [.string("devCopyThumb")])
        h.handle("animatedMenuAction", [.string("viewSet")])
        h.handle("animatedMenuAction", [.string("copy")])
        XCTAssertEqual(h.calls["emojies.devItemAction"], [[.string("copyThumb"), .string("pk1")]])
        XCTAssertEqual(h.calls["emojies.viewSet"], [[.string("9")]])
        XCTAssertEqual(h.calls["emojies.copy"], [[.string("pk1"), .string("9")]])

        h.controlClick = false
        h.push([
            "mode": .string("reactions"),
            "sections": .list([
                .record(["id": .string("reactions_recent_header"), "kind": .string("stickyHeader"), "clearable": .bool(true)]),
                animSection(id: "reactions_popular", items: [animItem("rx1")]),
            ]),
        ])
        try h.tap("clearRecentReactions")
        XCTAssertEqual(h.calls["emojies.clearRecentReactions"]?.count, 1)
        try h.menu("a.reactions_popular.rx1")
        XCTAssertEqual(h.lastMenuIds(), ["setQuick", "copy"])
        h.handle("animatedMenuAction", [.string("setQuick")])
        XCTAssertEqual(h.calls["emojies.setQuickReaction"], [[.string("rx1")]])

        let statusItems = (0..<45).map { animItem("st\($0)", bundle: $0 == 0) }
        h.push([
            "mode": .string("status"),
            "debugFocusFilter": .bool(true),
            "sections": .list([
                .record(["id": .string("status_banner"), "kind": .string("statusBanner"), "remainingSeconds": .null]),
                animSection(id: "status_recent_block", revealId: "status_recent", collapsible: true, isStatusCap: true, collapseRows: 5, totalCount: 45, items: statusItems),
            ]),
        ])
        XCTAssertNotNil(h.element("more.status_recent"))
        try h.tap("more.status_recent")
        XCTAssertEqual(h.calls["emojies.revealSection"], [[.string("status_recent")]])

        let beforeBundle = h.calls["ui.menu"]?.count ?? 0
        try h.menu("a.status_recent_block.st0")
        XCTAssertEqual(h.calls["ui.menu"]?.count ?? 0, beforeBundle)

        try h.menu("a.status_recent_block.st1")
        XCTAssertEqual(h.lastMenuIds(), ["timer_3600", "timer_7200", "timer_28800", "timer_86400", "timer_172800", "focusFilter"])
        h.handle("animatedMenuAction", [.string("timer_7200")])
        XCTAssertEqual(h.calls["emojies.sendAnimated"], [[.string("st1"), .string(""), .int(7200), .string("a.status_recent_block.st1")]])
        h.handle("animatedMenuAction", [.string("focusFilter")])
        XCTAssertEqual(h.calls["emojies.applyFocusFilter"], [[.string("st1")]])
        XCTAssertEqual(h.calls["ui.toast"]?.last, [.string("This emoji will be used for system Focus Mode")])
    }

    func testMessageEffectsSearchCategoriesPaginationAndKeyboard() throws {
        let h = try Harness()
        h.push([
            "mode": .string("messageEffects"),
            "hasRecentTab": .bool(false),
            "hasSegmentsTab": .bool(false),
            "sections": .list([
                animSection(id: "pack_1", packId: "", isBig: true, items: [animItem("ef1")]),
            ]),
        ])
        XCTAssertNil(h.element("recent"))
        XCTAssertNil(h.element("segments"))
        try h.tap("packHeader.")
        XCTAssertNil(h.calls["emojies.viewSet"])

        h.push([
            "mode": .string("emoji"),
            "searchActive": .bool(true),
            "searchLoading": .bool(true),
            "hasMoreSearch": .bool(true),
            "categories": .list([
                .record(["id": .string("501"), "title": .string("Love"), "icon": .string("emojies:cat:501"), "media": .string("")]),
            ]),
            "sections": .list([]),
        ])
        XCTAssertNotNil(h.element("searchLoading"))
        h.handle("loadMore", [.string("list")])
        XCTAssertEqual(h.calls["emojies.loadMoreSearch"]?.count, 1)

        h.handle("queryChanged", [.string("fire")])
        XCTAssertEqual(h.calls["emojies.setSearchFocused"]?.last, [.bool(true)])
        XCTAssertEqual(h.calls["ui.focus"], [[.string("searchField")]])
        XCTAssertEqual(h.calls["emojies.search"]?.last, [.string("fire"), .string("")])

        h.push([
            "mode": .string("emoji"),
            "searchActive": .bool(true),
            "searchLoading": .bool(false),
            "hasMoreSearch": .bool(false),
            "categories": .list([
                .record(["id": .string("501"), "title": .string("Love"), "icon": .string("emojies:cat:501"), "media": .string("")]),
            ]),
            "sections": .list([]),
        ])
        XCTAssertNotNil(h.element("searchEmpty"))

        h.handle("key", [.string("escape")])
        XCTAssertEqual(h.runtime.value(of: "query"), .string(""))
        XCTAssertEqual(h.calls["emojies.search"]?.last, [.string(""), .string("")])
        XCTAssertNil(h.calls["ui.pass"])

        h.handle("key", [.string("escape")])
        XCTAssertEqual(h.calls["ui.pass"]?.count, 1)

        try h.tap("cat.501")
        XCTAssertEqual(h.runtime.value(of: "selectedCategory"), .string("501"))
        XCTAssertEqual(h.calls["emojies.search"]?.last, [.string(""), .string("501")])
        XCTAssertNotNil(h.element("closeCategory"))

        try h.tap("closeCategory")
        XCTAssertEqual(h.runtime.value(of: "selectedCategory"), .string(""))
        XCTAssertEqual(h.calls["emojies.search"]?.last, [.string(""), .string("")])

        h.handle("key", [.string("search")])
        XCTAssertEqual(h.calls["ui.focus"], [[.string("searchField")], [.string("searchField")]])
        XCTAssertEqual(h.calls["emojies.setSearchFocused"]?.last, [.bool(true)])

        h.handle("toggleSearch")
        XCTAssertEqual(h.runtime.value(of: "searchFocused"), .bool(false))
        h.handle("toggleSearch")
        XCTAssertEqual(h.runtime.value(of: "searchFocused"), .bool(true))

        h.handle("queryChanged", [.string("heart")])
        XCTAssertEqual(h.runtime.value(of: "query"), .string("heart"))
        XCTAssertEqual(h.calls["emojies.search"]?.last, [.string("heart"), .string("")])

        h.handle("scrollup")
        XCTAssertEqual(h.runtime.value(of: "query"), .string(""))
        XCTAssertEqual(h.runtime.value(of: "searchFocused"), .bool(false))
        XCTAssertEqual(h.calls["emojies.setSearchFocused"]?.last, [.bool(false)])
        XCTAssertEqual(h.calls["emojies.search"]?.last, [.string(""), .string("")])
        XCTAssertEqual(h.calls["emojies.scrollTo"]?.last, [.string("top")])

        try h.tap("cat.501")
        let passes = h.calls["ui.pass"]?.count ?? 0
        h.handle("key", [.string("escape")])
        XCTAssertEqual(h.runtime.value(of: "selectedCategory"), .string(""))
        XCTAssertEqual(h.calls["ui.pass"]?.count ?? 0, passes)
    }

    func testSearchCategoriesSitBesideTheFieldAndHideWhileItIsFocused() throws {
        func category(_ id: Int, icon: Bool = true) -> Value {
            .record(["id": .string("\(id)"), "title": .string("\(id)"), "icon": .string(icon ? "emojies:cat:\(id)" : ""), "media": .string(icon ? "" : "emojiesCat:\(id)")])
        }
        let h = try Harness()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        func relayout() {
            layout.layout(h.runtime.root, in: CGSize(width: 350, height: 300))
        }
        func push(_ categories: [Value], _ record: [String: Value] = ["isTransparent": .bool(true)]) {
            h.push(record.merging(["mode": .string("reactions"), "categories": .list(categories)]) { $1 })
            relayout()
        }
        func field() throws -> CGRect {
            try XCTUnwrap(h.element("searchField")).frameInRoot
        }
        func strip() throws -> CGRect {
            try XCTUnwrap(h.element("cat.501")?.ancestor(.hscroll)).frameInRoot
        }
        func pill() -> ColorRef? {
            h.element("searchField")?.ancestor(.hstack)?.style.background
        }
        func focus(_ focused: Bool) throws {
            let search = try XCTUnwrap(h.element("searchField"))
            h.runtime.perform(action: try XCTUnwrap(search.style.onFocus), on: search, arguments: [.bool(focused), .bool(focused), .bool(false)])
            _ = h.runtime.flush()
            relayout()
        }
        func type(_ text: String) {
            h.handle("queryChanged", [.string(text)])
            relayout()
        }

        let all = [category(501), category(502, icon: false)] + (503 ..< 520).map { category($0) }
        push(all)
        XCTAssertNotNil(h.element("cat.501")?.descendant { $0.kind == .image })
        XCTAssertNotNil(h.element("cat.502")?.descendant { $0.kind == .media })
        let rest = try field()
        XCTAssertFalse(rest.intersects(try strip()))
        let placeholder = try XCTUnwrap(h.element("searchField")?.parent?.children.first { $0.kind == .text })
        XCTAssertEqual(rest.minX, 18)
        XCTAssertEqual(rest.width, 25 + CGFloat(placeholder.style.text.count * 7))
        XCTAssertEqual(try strip(), CGRect(x: rest.maxX, y: rest.minY, width: 342 - rest.maxX, height: 30))
        XCTAssertEqual(pill(), .token("pickerSearch"))

        try focus(true)
        XCTAssertNil(h.element("cat.501"))
        let spanning = CGRect(x: 8, y: rest.minY, width: 334, height: 30)
        XCTAssertEqual(try field(), spanning)
        try focus(false)
        XCTAssertEqual(try field(), rest)

        try focus(true)
        type("h")
        XCTAssertNil(h.element("cat.501"))
        XCTAssertEqual(h.calls["ui.focus"]?.last, [.string("searchField")])
        try focus(true)
        type("")
        XCTAssertEqual(h.calls["ui.focus"]?.count, 2)
        try focus(true)
        XCTAssertEqual(try field(), spanning)
        try focus(false)
        XCTAssertEqual(try field(), rest)

        h.handle("key", [.string("search")])
        try focus(true)
        XCTAssertNil(h.element("cat.501"))
        h.handle("key", [.string("escape")])
        relayout()
        XCTAssertEqual(try field(), rest)

        try h.tap("cat.502")
        relayout()
        XCTAssertNil(h.element("searchField"))
        let selected = try strip()
        XCTAssertEqual([selected.minX, selected.width], [43, 299])
        try h.tap("closeCategory")

        push([category(501), category(502, icon: false)])
        XCTAssertEqual(try strip(), CGRect(x: 282, y: rest.minY, width: 60, height: 30))
        XCTAssertEqual(try field(), rest)

        push(all, ["isTransparent": .bool(false), "isGlass": .bool(true)])
        XCTAssertEqual(pill(), .token("pickerSearch"))
        push(all, ["isTransparent": .bool(false)])
        XCTAssertEqual(pill(), .token("surface"))
        h.runtime.set("menuPanel", .bool(true))
        _ = h.runtime.flush()
        XCTAssertEqual(pill(), .token("pickerSearch"))
    }

    func testSearchFieldFocusHandsKeyStatusOnlyToPopupWindow() throws {
        let h = try Harness()
        h.push(["mode": .string("reactions"), "isTransparent": .bool(true)])
        func focus(_ focused: Bool, responder: Bool? = nil) throws {
            let search = try XCTUnwrap(h.element("searchField"))
            h.runtime.perform(action: try XCTUnwrap(search.style.onFocus), on: search, arguments: [.bool(focused), .bool(responder ?? focused), .bool(false)])
            _ = h.runtime.flush()
        }
        func type(_ text: String) {
            h.handle("queryChanged", [.string(text)])
        }
        func keyCalls() -> [[Value]] {
            h.calls["emojies.setSearchFocused"] ?? []
        }

        h.runtime.set("popupMaterial", .string("glass"))
        _ = h.runtime.flush()

        try focus(true)
        XCTAssertEqual(keyCalls().last, [.bool(true)])
        try focus(false)
        XCTAssertEqual(keyCalls().last, [.bool(false)])

        try focus(true)
        XCTAssertEqual(keyCalls().last, [.bool(true)])
        type("h")
        try focus(true)
        let beforeEmpty = keyCalls().count
        type("")
        XCTAssertEqual(keyCalls().count, beforeEmpty)
        try focus(true)
        XCTAssertEqual(keyCalls().last, [.bool(true)])
        try focus(false)
        XCTAssertEqual(keyCalls().last, [.bool(false)])

        let uiFocusBeforeRetry = h.calls["ui.focus"]?.count ?? 0
        try focus(true, responder: false)
        XCTAssertEqual(keyCalls().last, [.bool(true)])
        XCTAssertEqual(h.calls["ui.focus"]?.count ?? 0, uiFocusBeforeRetry + 1)
        XCTAssertEqual(h.calls["ui.focus"]?.last, [.string("searchField")])
        try focus(false)
        XCTAssertEqual(keyCalls().last, [.bool(false)])

        h.runtime.set("popupMaterial", .string(""))
        _ = h.runtime.flush()
        let embedded = keyCalls().count
        try focus(true)
        try focus(false)
        XCTAssertEqual(keyCalls().count, embedded)
        try focus(true)
        h.handle("key", [.string("escape")])
        XCTAssertEqual(keyCalls().count, embedded)

        h.runtime.set("popupMaterial", .string("glass"))
        _ = h.runtime.flush()
        try focus(false)
        try focus(true)
        XCTAssertEqual(keyCalls().last, [.bool(true)])
        h.handle("key", [.string("escape")])
        XCTAssertEqual(keyCalls().last, [.bool(false)])
        XCTAssertEqual(h.runtime.value(of: "searchFieldFocused"), .bool(false))
    }

    func testAppearanceAnimationPlaysOnRequest() throws {
        let h = try Harness()
        h.push([
            "mode": .string("reactions"),
            "installedTabs": .list([
                .record(["id": .string("10"), "title": .string("Pack A"), "media": .string("emojiesTab:10"), "badge": .string(""), "archive": .bool(false)]),
            ]),
            "sections": .list([
                animSection(id: "reactions_popular", items: [animItem("rx1")]),
                animSection(id: "reactions_recent", items: [animItem("rx2")]),
            ]),
        ])
        XCTAssertEqual(h.runtime.value(of: "appearAt"), .int(0))
        XCTAssertNil(h.element("a.reactions_popular.rx1")?.style.keyframes)
        XCTAssertNil(h.element("pack_10")?.style.keyframes)

        h.handle("playAppearance")
        XCTAssertEqual(h.runtime.value(of: "appearAt"), .double(1234.5))
        let first = try XCTUnwrap(h.element("a.reactions_popular.rx1")?.style.keyframes)
        let second = try XCTUnwrap(h.element("a.reactions_recent.rx2")?.style.keyframes)
        let tab = try XCTUnwrap(h.element("pack_10")?.style.keyframes)
        let recent = try XCTUnwrap(h.element("recent")?.style.keyframes)
        XCTAssertEqual(first.values["scale"], [0.1, 1])
        XCTAssertEqual(first.since, 1234.5)
        XCTAssertEqual(first.duration, 0.35, accuracy: 0.0001)
        XCTAssertLessThan(first.delay, second.delay)
        XCTAssertEqual(tab.values["scale"], [0.1, 1])
        XCTAssertEqual(tab.delay, 0.1, accuracy: 0.0001)
        XCTAssertEqual(recent.since, 1234.5)
    }

    func testReactionExpansionKeepsCarriedCellsStable() throws {
        let h = try Harness()
        h.push([
            "mode": .string("reactions"),
            "sections": .list([
                animSection(id: "reactions_popular", items: [animItem("custom"), animItem("new"), animItem("builtin")]),
                animSection(id: "other_pack", items: [animItem("builtin")]),
            ]),
        ])
        let carriedIDs = ["a.reactions_popular.builtin", "a.reactions_popular.custom"]
        let before = try carriedIDs.map { id in
            let cell = try XCTUnwrap(h.element(id))
            let media = try XCTUnwrap(cell.layoutChildren.first { $0.kind == .media })
            return (cell, media)
        }

        h.handle("playAppearance", [.record(Dictionary(uniqueKeysWithValues: carriedIDs.map { ($0, .bool(true)) })), .bool(true)])

        for (id, previous) in zip(carriedIDs, before) {
            let cell = try XCTUnwrap(h.element(id))
            let media = try XCTUnwrap(cell.layoutChildren.first { $0.kind == .media })
            XCTAssertTrue(cell === previous.0)
            XCTAssertTrue(media === previous.1)
            XCTAssertEqual(cell.style.id, id)
            XCTAssertNil(cell.style.keyframes)
            XCTAssertTrue(cell.style.transition.isEmpty)
        }
        XCTAssertEqual(h.element("a.reactions_popular.new")?.style.keyframes?.values["scale"], [0.1, 1])
        XCTAssertEqual(h.element("a.other_pack.builtin")?.style.keyframes?.values["scale"], [0.1, 1])
    }

    func testSelectionAndOrderBadgesRender() throws {
        let h = try Harness()
        h.push([
            "mode": .string("reactions"),
            "sections": .list([
                animSection(id: "reactions_popular", items: [animItem("s1", selected: "normal", order: 2), animItem("s2", selected: "transparent"), animItem("s3")]),
            ]),
        ])
        func images(_ id: String) -> [String] {
            var names: [String] = []
            h.element(id)?.forEachDescendant { if !$0.style.image.isEmpty { names.append($0.style.image) } }
            return names
        }
        func fills(_ id: String) -> [NodeKind] {
            var kinds: [NodeKind] = []
            h.element(id)?.forEachDescendant { if $0.kind == .rect || $0.kind == .circle { kinds.append($0.kind) } }
            return kinds
        }
        XCTAssertTrue(images("a.reactions_popular.s1").contains("emojies:order:2"))
        XCTAssertEqual(fills("a.reactions_popular.s1"), [.circle])
        XCTAssertFalse(images("a.reactions_popular.s2").contains { $0.hasPrefix("emojies:order:") })
        XCTAssertEqual(fills("a.reactions_popular.s2"), [.rect])
        XCTAssertEqual(fills("a.reactions_popular.s3"), [])
        XCTAssertFalse(images("a.reactions_popular.s3").contains { $0.hasPrefix("emojies:order:") })
    }

    func testUnicodeSectionsAppearWhenTheSegmentsArrive() throws {
        let h = try Harness()
        h.push(["sections": .list([])])
        XCTAssertEqual(h.runtime.value(of: "ready"), .bool(true))
        XCTAssertNil(h.element("seg_block_0_0"))
        h.push([
            "sections": .list([
                .record(["id": .string("seg_block_0_0"), "kind": .string("unicodeBlock"), "isRecent": .bool(true), "items": .list([
                    .record(["id": .string("r1"), "emoji": .string("😂"), "unmodified": .string("😂"), "source": .string("😂"), "order": .null]),
                ])]),
                .record(["id": .string("seg_1"), "kind": .string("stickyHeader"), "segmentId": .int(1), "clearable": .bool(false)]),
                .record(["id": .string("seg_block_1_0"), "kind": .string("unicodeBlock"), "isRecent": .bool(false), "items": .list([
                    .record(["id": .string("p1"), "emoji": .string("😀"), "unmodified": .string("😀"), "source": .string("😀"), "order": .null]),
                ])]),
            ]),
        ])
        XCTAssertNotNil(h.element("seg_block_0_0"))
        XCTAssertNotNil(h.element("u.r1"))
        XCTAssertNotNil(h.element("seg_1"))
        XCTAssertNotNil(h.element("u.p1"))
    }

    func testPopupMaterialTintsThePickerSurface() throws {
        func surface(_ h: Harness) -> ColorRef? {
            var element: Element? = h.runtime.root
            while let current = element {
                if let background = current.style.background { return background }
                element = current.children.first
            }
            return nil
        }
        let h = try Harness()
        h.push(["mode": .string("reactions"), "isTransparent": .bool(true)])
        XCTAssertEqual(surface(h), ColorRef(.string("clear")))
        for (material, fill) in [("glass", "clear"), ("blur", "#ffffff@0.45|card@0.35"), ("plain", "card")] {
            h.runtime.set("popupMaterial", .string(material))
            _ = h.runtime.flush()
            XCTAssertEqual(surface(h), ColorRef(.string(fill)), material)
        }
        h.push(["mode": .string("reactions"), "isTransparent": .bool(true), "sections": .list([animSection(id: "pack_1", packId: "1", items: [animItem("1")])])])
        XCTAssertEqual(surface(h), ColorRef(.string("card")))
        h.runtime.set("popupMaterial", .string(""))
        _ = h.runtime.flush()
        h.push(["mode": .string("emoji"), "isTransparent": .bool(false)])
        XCTAssertEqual(surface(h), ColorRef(.string("card")))
    }

    func testMenuPanelChromeNoSwipeAndFocus() throws {
        let h = try Harness()
        h.push([
            "installedTabs": .list([
                .record(["id": .string("10"), "title": .string("Pack A"), "media": .string("emojiesTab:10"), "badge": .string(""), "archive": .bool(false)]),
            ]),
        ])
        XCTAssertNotNil(h.element("packTabs"))
        XCTAssertNotNil(h.element("searchBar"))
        let plain = h.element("packTabs")?.style.background
        h.runtime.set("menuPanel", .bool(true))
        _ = h.runtime.flush()
        XCTAssertNotEqual(h.element("packTabs")?.style.background, plain)
        XCTAssertNil(h.calls["ui.focus"])
        XCTAssertEqual(h.runtime.value(of: "popoverBackground"), .string(""))
        h.handle("queryChanged", [.string("cat")])
        XCTAssertNotNil(h.element("searchBar"))
        XCTAssertNil(h.element("packTabs"))
    }
}
