// Legacy behaviour of the chat list body (ChatListController's TableView of ChatListRowItem), each asserted below:
// 1. Native rows follow the controller's entry order and keep their row-specific heights. Unsupported entries render nothing, with no hosted row fallback (testNativeRowsKeepListOrderAndOmitUnsupportedRows).
// 2. Clicking a chat or the archive opens it through the legacy selection path (chatList.open with the row key) (testOpenMenuSelectionAndPaging, testArchiveRowOpensMenusSwipesAndCollapses).
// 3. Right click shows the legacy row menu (chatList.menu with the row key) (menu).
// 4. The open chat's row is highlighted: the controller's selection follows the global location and survives list updates (select).
// 5. Scrolling near the end moves the list window to older chats (TableView's .bottom scroll handler) (loadMore).
// 10. Pinned chats can be dragged among themselves; the drop reorders them at once and saves the order through chatList.reorder(from, to); other rows don't move (reorder).
// 9. Native reveal on a chat or archive row uses the swipe options from the record and runs the picked one through chatListChrome.swipe (testOpenMenuSelectionAndPaging, testArchiveRowOpensMenusSwipesAndCollapses).
// 8. Up/down arrows highlight rows without opening them; Return opens the highlighted row, Escape clears it (highlight; the keys live in ChatListController, the row look and the reveal here).
// 7. Dropping files or an image on a chat row opens that chat with them (chatList.drop with the row key, the files and the pasteboard name) (drop).
// 11. The stories space row follows the header height (spaceHeight) as the stories reveal grows it, so the first chat stays under the header (space).
// 12. The archive row draws its avatar, title, date, the archived chats preview and the muted badge; collapsed it is the 35 pt "Archived Chats" pill; it opens and shows its menu by key and swipes with its own options (hide, collapse) through chatListChrome.swipe (archive).
// 6. Rows show title, preview, date, outgoing state, unread/mention/reaction counters, pin and mute, online and typing as their record says (rows).
// 13. A chat with stories draws the story ring around a 44 pt avatar; clicking the avatar opens the stories (chatList.openStory with the row key, the viewer zooming from avatar-<key>) instead of the chat, and the ring shows the loading progress while storyLoading holds the key; with a forum selected the avatar is not clickable (ring).
// 14. Dragging files over a chat row that can receive messages highlights it like the keyboard highlight until the drag leaves or drops; rows that can't receive messages don't highlight, and dropping on them does nothing (dropHover).
// 15. A sponsored (proxy) or PSA chat comes above the pinned chats, shows its label (Proxy Sponsor, PSA type) where the date goes, has no swipe options and can't be dragged among the pinned chats; it opens and shows its menu like any chat (ad).
// 16. A bot with a main mini app and no unread messages shows the OPEN button at the bottom right (left of the pin); clicking it opens the mini app (chatList.openMiniApp with the row key), not the chat (miniApp).
// 17. In the compact (minimisize) sidebar a chat row is its centred avatar with the unread badge on the avatar's corner (ringed in the row colour) or the online dot; the selection is a 64 pt plate around the avatar; title, preview and date are hidden; it opens and shows its menu by key (compact).
// 19. A chat's avatar carries legacy's marks: the active voice chat indicator, the paid subscription star, the auto-delete timer (not with the online dot or a voice chat) and, for a chat in a community, the community dropdown; the avatar and the dropdown then open the community preview (chatList.openCommunity) instead of the chat or its stories. The counters row adds the unseen poll-vote and AI assistant reply marks, the Gram transfer mark in the mention slot, and archived variants in the archive (marks).
// 22. A monoforum (a channel's direct messages) shows the channel's title and avatar with the "Messages" pill after the title (monoforum, in marks).
// 21. A chat whose peer is live streaming draws the live story ring and the LIVE badge over the bottom of the avatar (no online dot, voice chat or timer); the avatar opens the live stream like any story (live, in marks).
// 20. The row above a selected, keyboard-highlighted or drop-target row hides its divider, as legacy's invalidatePreviousRowBorder; the selection plate, title, date and badge use the theme's list-selection colours (edge).
// 23. A group's sender line starts with the author's small avatar (an inline avatar before the name, not for the user's own messages); in a forum it continues with an arrow and the topic's title, in a community with an arrow and the child chat's title (sender).
// 24. A forum with recent topics shows the hosted topic chips (ChatListTopicNameAndTextLayout: the unread topic's block, the other topics, the last message) instead of the sender and text; the forum's row is never drawn as the active selection: selected, it gets the grey plate (activeDraggingBackgroundColor) and keeps its normal colours (forum).
// 25. A community draws the stacked-cards shape behind its avatar (community).
// 26. While a forum is open the list shows only avatars at the left edge with the short unread badge (hideContent); the selection is the 64 pt plate around the avatar (hidden).
// 29. A selected forum keeps legacy's look: no selection plate and no divider (ChatListRowView.selectionBackgroundColor is clear for a forum); the forum that is open draws the accent bar at the left edge (selectionView) (forum, hidden).
// 30. While the forum controller is swiped back, the hidden rows fade their title, preview, counters and divider in with the swipe progress and the short avatar badge out (ChatListRowView.updateHideProgress); a finished or cancelled swipe settles (hidden fade).
// 27. The row above a row whose swipe surface is open hides its divider, as legacy does while the next row reveals (edge, revealing).
// 28. Inside an open forum each topic is a native row: the topic icon (custom emoji or the generated letter icon, 30 pt at 12,15) instead of an avatar, the title and preview from 50 pt, the closed lock where the outgoing state goes, the topic's own unread/mention counters, mute and pin; it opens, shows its menu and swipes (mute, delete, close/reopen) by key; selected it is the active selection and its icon takes the selection colour; pinned topics move only when the user may pin messages (topics).
// 31. A forum's recent topics are native text: the first topic (its icon and title) over "Author: message", and the other topics after the first line; an unread first topic gets legacy's block, one rounded shape around both lines (span block), and clicking it opens that topic (chatList.openTopic), while a click elsewhere opens the forum; selected, the text takes the selection colours and the block goes (chips).
// 36. A row that can't be dragged opens on mouse down, as legacy TableView selects on mouseDown; pinned rows that can be reordered open on mouse up so the press can start a drag (tapOnPress) (open).
// 32. Topic rows follow the list's layout like ChatListRowView: in the short forum sidebar (appearMode .short) the icon is a 16 pt slot at 12,12 and the title and preview start at 35; while the forum content is hidden or in the compact sidebar the row is the 30 pt topic icon inside the 64 pt avatar box (20,20) with the short badge, and the swipe fades the content in over it; a monoforum's topic list is the same native rows (topics short, hidden, compact).
// 33. When the forum content shows again without a swipe (the back button), the rows fade their content in over 0.2 s and the short badge out (hideFlip with hideProgress 0 -> 1), as ChatListRowView animates contentView's opacity in set(item:animated:); collapsing fades the content out before the rows turn compact (hidden fade).
// 34. A forum or monoforum chip whose topic has a thread peer shows that peer's avatar (an inline avatar span) instead of the topic icon, with no unread block (chips).
// 35. In a saved-messages list (Saved Messages viewed as chats) each saved chat is a native row: My Notes and the anonymous "Author Hidden" chat draw their icon avatars, other chats their peer's avatar; rows have no swipe options (legacy canArchive is false there); they open and show their menu by key (saved).
// 37. Pressing a row doesn't dim or tint it: legacy ChatListRowView has no pressed state, only the selection plate of the chat it opens (pressOpacity 1 on chat and archive rows) (press).
// 38. The keyboard highlight and the drop-target plate use legacy's colour, theme.chatList.activeDraggingBackgroundColor, which the host passes as litFill; the open chat keeps listSelection (highlight).
// 39. The archive row is native in every state: with archived stories its avatar wears the story ring and opens the stories (chatList.openStory with the archive key); with the content hidden (a forum open) or in the compact sidebar it is the 64 pt avatar box with the archiveAvatar Lottie (as the full row) and the muted short badge, and the swipe peeks the full row at the swipe progress; autohidden (hidden until overscroll) it is a 1 pt row like legacy's hideItem (archive).
// 40. The grace-period banner and custom text banners without an icon are native cards (ChatListGraceRowItem, ChatListTextActionRowItem): the title on one line, the info under it, a click on the card runs the banner's action (chatListChrome.bannerOpen) and the close button dismisses it (bannerClose); a banner that can't be dismissed has no close button (banner).
// 41. The AI assistant, AI chats and HTML demo chats are native chat rows (their legacy items stay for open and menu): the assistant sits on legacy's card (5 pt side and 2 pt top inset, 10 pt continuous corners, theme colors.background at 40% = the card token, with colors.border = the separator token) with the pin mark, an AI chat shows its own title and its pin, none of them swipe or move among the pinned chats; they open and show their menu by key (synthetic).
// 42. In the short forum sidebar (appearMode .short) a plain chat or topic row keeps 20 pt more between the title and the date, as legacy's titleWidth (titleGap).
// 43. Opening or closing a forum (hideContent) keeps every row element and its avatar image element: the hidden avatar sits where the full row draws it (10,10), the short badge, online dot and marks are the same elements, so only the content fades and no row is inserted or removed (forum switch).
// 44. Birthdays show up to two 30 pt avatars at card x = 10 and 30, centered to whole points at 1x and 2x. The first is above the second and has no border or mask. The second has a transparent circular cut-out over the normal and pressed card fills. When it becomes the sole birthday, it moves to the first slot without the mask (birthday avatars).
// 45. The birthday card opens the gift flow for all birthdays, its close control dismisses today's server suggestion, and its menu opens the peer entries and their existing lockdown-gated navigation (birthday banner actions).
// 46. The two-line preview wraps at the legacy width for plain, pinned, unread, muted, mention, Gram, reaction, assistant, multiple marks, mini-app and topic rows. Polls reserve their mark's slot, and a mini-app beside another mark keeps the preview clear of both. The compact row hides its text until peeking (testBasePreviewUsesLegacyWrapWidth).
// 47. The title keeps legacy's date, read-check, topic-lock and short-sidebar reservations, independently of the preview. A sent or sending mark bounds the title at the mark's leading edge. Preview width changes leave trailing marks and the date anchored at their existing positions (testBasePreviewUsesLegacyWrapWidth).
// 18. With folder tags on, a chat shows the tags of the other folders it belongs to (coloured pills, +N when they don't fit) under a one-line preview; folder titles keep their custom emoji (tags).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatListListFlowTests: XCTestCase {
    private final class Calls {
        var update: ((Value) -> Void)?
        var opened: [Value] = []
        var menus: [Value] = []
        var loads: [Value] = []
        var drops: [Value] = []
        var swipes: [Value] = []
        var reorders: [Value] = []
        var stories: [Value] = []
        var miniApps: [Value] = []
        var miniAppMenus: [Value] = []
        var updateAppearance: ((Value) -> Void)?
        var updateMotion: ((Value) -> Void)?
        var captionRefreshes = 0
        var previews: [Value] = []
        var communities: [Value] = []
        var topics: [Value] = []
        var banners: [Value] = []
    }

    private func chat(_ id: String, title: String, badge: String = "", pinned: Bool = false, muted: Bool = false, mention: Bool = false, typing: Bool = false, state: String = "", ring: String = "", storyTap: Bool = false, canDrop: Bool = true, miniApp: Bool = false, compact: Bool = false, tags: [Value] = [], marks: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "id": .string(id), "kind": .string("chat"), "peerId": .string(id), "avatar": .string("peer:" + id),
            "title": .string(title), "titleColor": .string("text"), "secret": .bool(false), "mark": .string(""),
            "status": .string(""), "statusWidth": .int(16), "muted": .bool(muted), "pinned": .bool(pinned),
            "date": .string("09:30"), "state": .string(state), "sender": .list([]),
            "text": .list([.record(["text": .string("Hello " + title)])]), "typing": .string(typing ? "t1" : ""),
            "badge": .string(badge), "badgeMuted": .bool(muted), "mention": .bool(mention), "reaction": .bool(false),
            "assistant": .bool(false), "online": .bool(false), "compact": .bool(compact), "label": .string(title),
            "ring": .string(ring), "storyTap": .bool(storyTap), "canDrop": .bool(canDrop), "miniApp": .bool(miniApp), "tags": .list(tags),
            "swipeLeading": .list([.record(["id": .string("read"), "title": .string("Read")])]),
            "swipeTrailing": .list([.record(["id": .string("pin"), "title": .string("Pin")]), .record(["id": .string("delete"), "title": .string("Delete"), "destructive": .bool(true)])]),
            "gram": .bool(false), "poll": .bool(false), "archived": .bool(false), "call": .bool(false), "star": .bool(false), "community": .bool(false), "timer": .string(""), "live": .bool(false), "liveTop": .double(0), "monoforum": .null,
            "topic": .string(""), "senderMax": .double(0), "topicMax": .double(0), "topics": .bool(false), "forum": .bool(false), "stack": .bool(false), "hidden": .bool(false),
            "topicIcon": .string(""), "closed": .bool(false), "inset": .double(70), "canMove": .bool(true),
            "iconSize": .double(30), "iconY": .double(15),
        ]
        for (key, value) in marks { fields[key] = value }
        if fields["miniApp"] == .bool(true) {
            let title = "ChatList.OpenMiniApp"
            let width = fields["miniAppTextWidth"]?.asDouble ?? Double(title.count * 7)
            fields["miniAppButton"] = .record(["text": .string(title), "width": .double(width + 16),
                                               "height": .double(27), "top": .double(40),
                                               "trailing": .double(fields["pinned"] == .bool(true) ? 35 : 10)])
        }
        return .record(fields)
    }

    private func rows(head: [Value] = [], pinned: [Value] = [], rest: [Value] = []) -> Value {
        var next = ""
        func link(_ list: [Value]) -> [Value] {
            var out = list
            for i in out.indices.reversed() {
                guard case var .record(fields) = out[i] else { continue }
                fields["next"] = .string(next)
                next = fields["id"]?.text ?? ""
                out[i] = .record(fields)
            }
            return out
        }
        let rest = link(rest), pinned = link(pinned), head = link(head)
        return .record(["head": .list(head), "pinned": .list(pinned), "rest": .list(rest)])
    }

    private func space() -> Value {
        .record(["id": .string("space"), "kind": .string("space")])
    }

    private func makeRuntime(_ calls: Calls, english: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("motion.reduced") { _, _, update in
            calls.updateMotion = update
            update(.bool(false))
            return { calls.updateMotion = nil }
        }
        libraries.implementSource("chatList.rows") { [self] _, _, update in
            calls.update = update
            update(rows(head: [archive(collapsed: false)],
                        pinned: [chat("cp1.1.-1", title: "Alice", badge: "3", pinned: true, state: "icon.chatListRead")],
                        rest: [chat("cp2.2.-1", title: "Bob", muted: true, mention: true, typing: true), space()]))
            return { calls.update = nil }
        }
        libraries.implementAction("chatList.open") { args, _ in calls.opened += args }
        libraries.implementAction("chatList.menu") { args, _ in calls.menus += args }
        libraries.implementAction("chatList.loadMore") { args, _ in calls.loads += args }
        libraries.implementAction("chatList.drop") { args, _ in calls.drops += args }
        libraries.implementAction("chatListChrome.swipe") { args, _ in calls.swipes += args }
        libraries.implementAction("chatList.reorder") { args, _ in calls.reorders += args }
        libraries.implementAction("chatList.openStory") { args, _ in calls.stories += args }
        libraries.implementAction("chatList.openMiniApp") { args, _ in calls.miniApps += args }
        libraries.implementAction("chatListChrome.miniAppMenu") { args, _ in calls.miniAppMenus += args }
        libraries.implementSource("chatListChrome.appearance") { _, _, update in
            calls.updateAppearance = update
            return { calls.updateAppearance = nil }
        }
        libraries.implementAction("chatListChrome.refreshCaptions") { _, _ in calls.captionRefreshes += 1 }
        libraries.implementAction("chatList.openPreview") { args, _ in calls.previews += args }
        libraries.implementAction("chatList.openCommunity") { args, _ in calls.communities += args }
        libraries.implementAction("chatList.openTopic") { args, _ in calls.topics += args }
        libraries.implementAction("chatListChrome.bannerOpen") { args, _ in calls.banners += [.string("open")] + args }
        libraries.implementAction("chatListChrome.bannerClose") { args, _ in calls.banners += [.string("close")] + args }
        libraries.implementAction("chatListChrome.reviewSession") { args, _ in calls.banners += [.string("review")] + args }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                     modules: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent())).encoded())
        let runtime = LoomRuntime(document: document, environment: english ? try EnglishFlowEnvironment() : nil, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        var result: [Element] = []
        func visit(_ element: Element) {
            result.append(element)
            for index in 0..<element.rowCount {
                _ = runtime.realize(element, row: index)
            }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func element(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        try XCTUnwrap(elements(runtime).first { $0.style.id == id }, id)
    }

    func testUnreadCountOpensChatPreviewWhenEnabled() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [
            chat("previewable", title: "Previewable", badge: "3", marks: ["canPreview": .bool(true)]),
            chat("ordinary", title: "Ordinary", badge: "2"),
        ]))

        let previewButton = try element(runtime, "preview-previewable")
        runtime.perform(action: try XCTUnwrap(previewButton.style.onTap), on: previewButton)
        XCTAssertEqual(calls.previews, [.string("previewable")])
        XCTAssertTrue(calls.opened.isEmpty)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "preview-ordinary" })

        let ordinary = try element(runtime, "ordinary")
        runtime.perform(action: try XCTUnwrap(ordinary.style.onTap), on: ordinary)
        XCTAssertEqual(calls.opened, [.string("ordinary")])
    }

    func testPreviewMediaReservesTextSpaceAndDisappearsWhileTyping() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let media = "chatlist-preview:story#0#photo"
        let marks: [String: Value] = [
            "storyReply": .bool(true),
            "mediaPreviews": .list([.record(["image": .string(media), "protected": .bool(true), "play": .bool(true)])]),
        ]
        calls.update?(rows(rest: [chat("story", title: "Story", marks: marks)]))
        let expanded = elements(runtime)
        let preview = try XCTUnwrap(expanded.first { $0.style.image == media })
        XCTAssertEqual(preview.kind, .image)
        XCTAssertTrue(preview.style.preventsCapture)
        XCTAssertEqual(preview.style.width, 16)
        XCTAssertEqual(preview.style.height, 16)
        XCTAssertTrue(expanded.contains { $0.style.firstLineIndent == 41 })
        XCTAssertTrue(expanded.contains { $0.style.image == "icon.chatListPreviewPlay" })
        XCTAssertTrue(expanded.contains { $0.style.image == "icon.chatListStoryReply" })
        XCTAssertTrue(runtime.handle("select", [.string("story")]))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "icon.chatListStoryReplyActive" })

        calls.update?(rows(rest: [chat("story", title: "Story", typing: true, marks: marks)]))
        XCTAssertFalse(elements(runtime).contains { $0.style.image == media || $0.style.image == "icon.chatListStoryReplyActive" })

        let concealed = media + ".concealed"
        let spoiler: [String: Value] = ["mediaPreviews": .list([.record(["image": .string(concealed), "protected": .bool(true), "spoiler": .bool(true)])])]
        calls.update?(rows(rest: [chat("story", title: "Story", marks: spoiler)]))
        XCTAssertFalse(elements(runtime).contains { $0.style.image == media })
        XCTAssertTrue(elements(runtime).contains { $0.style.image == concealed && $0.style.preventsCapture })
        XCTAssertTrue(elements(runtime).contains { $0.style.particles != .null })
        XCTAssertTrue(elements(runtime).contains { $0.style.firstLineIndent == 21 })
    }

    func testFocusPulseIsScopedToTheClickedRow() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(head: [archive(collapsed: false)], rest: [chat("compact", title: "Compact", compact: true)]))

        runtime.set("focusPulse", .record(["id": .string("g1"), "start": .double(5)]))
        let archivePulse = elements(runtime).filter { $0.style.id == "chatlist-focus-pulse" }
        XCTAssertEqual(archivePulse.count, 1)
        let archive = try XCTUnwrap(archivePulse.first)
        XCTAssertEqual(archive.kind, .rect)
        XCTAssertEqual(archive.style.opacity, 0)
        XCTAssertEqual(archive.style.height, 70)
        XCTAssertEqual(archive.style.value, 5)

        runtime.set("focusPulse", .record(["id": .string("compact"), "start": .double(6)]))
        let compactPulse = elements(runtime).filter { $0.style.id == "chatlist-focus-pulse" }
        XCTAssertEqual(compactPulse.count, 1)
        let compact = try XCTUnwrap(compactPulse.first)
        XCTAssertEqual(compact.style.width, 50)
        XCTAssertEqual(compact.style.height, 50)
        XCTAssertEqual(compact.style.cornerRadius, 25)

        runtime.set("focusPulse", .null)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "chatlist-focus-pulse" })
    }

    func testTypingActivityFollowsRowSelection() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("typing", title: "Typing", typing: true, marks: [
            "activity": .record([
                "text": "Recording audio",
                "color": "#667788",
                "selectedColor": "#ffffff",
                "kind": 3,
                "width": 26,
                "height": 20,
                "top": -4,
            ]),
        ])]))

        let indicator = try XCTUnwrap(elements(runtime).first { $0.style.image == "chatlist-activity:typing#t1:0" })
        XCTAssertEqual(indicator.style.value, 3)
        XCTAssertEqual(indicator.style.width, 26)
        XCTAssertEqual(indicator.style.offsetY, -4)
        XCTAssertTrue(elements(runtime).contains { $0.style.text == "Recording audio" && $0.style.foreground == .rgba(0x667788ff) })
        XCTAssertTrue(runtime.handle("select", [.string("typing")]))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-activity:typing#t1:1" })
        XCTAssertTrue(elements(runtime).contains { $0.style.text == "Recording audio" && $0.style.foreground == .rgba(0xffffffff) })
        XCTAssertTrue(runtime.handle("select", [.string("")]))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-activity:typing#t1:0" })
    }

    func testReducedMotionDrawsStaticTypingDotsWithTheSelectionTint() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let id = "chatlist-typing-dots:typing"
        func updateActivity(_ kind: Int) {
            calls.update?(rows(rest: [chat("typing", title: "Typing", typing: true, marks: [
                "activity": .record(["text": "Typing…", "color": "#667788", "selectedColor": "#ffffff", "kind": .int(kind)]),
            ])]))
        }
        updateActivity(1)
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-activity:typing#t1:0" })
        calls.updateMotion?(.bool(true))
        let dots = try element(runtime, id)
        XCTAssertEqual(dots.style.width, 26)
        XCTAssertEqual(dots.style.height, 20)
        XCTAssertEqual(dots.style.offsetY, -4)
        XCTAssertEqual(dots.style.foreground, .rgba(0x667788ff))
        XCTAssertNil(dots.style.keyframes)
        XCTAssertFalse(elements(runtime).contains { $0.style.image.hasPrefix("chatlist-activity:typing") })
        XCTAssertTrue(runtime.handle("select", [.string("typing")]))
        XCTAssertTrue(try element(runtime, id) === dots)
        XCTAssertEqual(dots.style.foreground, .rgba(0xffffffff))
        updateActivity(3)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == id })
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-activity:typing#t1:1" })
        calls.update?(rows())
        XCTAssertFalse(elements(runtime).contains { $0.style.id == id })
    }

    func testNativeRowsKeepListOrderAndOmitUnsupportedRows() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let all = elements(runtime)
        let ids = all.compactMap { $0.style.id }.filter { ["g1", "cp1.1.-1", "cp2.2.-1", "space"].contains($0) }
        XCTAssertEqual(ids, ["g1", "cp1.1.-1", "cp2.2.-1", "space"])
        XCTAssertTrue(all.contains { $0.kind == .media && $0.style.image == "chatlist-archive:1" })
        XCTAssertEqual(all.first { $0.style.id == "g1" }?.style.height, 70)
        XCTAssertEqual(all.first { $0.style.id == "space" }?.style.height, 0)
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-activity:cp2.2.-1#t1:0" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListRead" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListMention" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListMuted" })
        XCTAssertFalse(all.contains { $0.style.image == "icon.chatListPinned" })
        XCTAssertTrue(all.contains { $0.style.text == "3" })
        XCTAssertTrue(all.contains { $0.style.text == "Alice" })

        let unsupported: Value = .record(["id": .string("reveal"), "kind": .string("reveal"), "height": .double(40)])
        calls.update?(rows(head: [unsupported], rest: [chat("cp2.2.-1", title: "Bob"), chat("cp1.1.-1", title: "Alice")]))
        let updated = elements(runtime)
        let reordered = updated.compactMap { $0.style.id }.filter { ["g1", "cp1.1.-1", "cp2.2.-1", "space", "reveal"].contains($0) }
        XCTAssertEqual(reordered, ["cp2.2.-1", "cp1.1.-1"])
        XCTAssertFalse(updated.contains { $0.style.image == "icon.chatListPinned" })
        XCTAssertFalse((all + updated).contains { $0.kind == .media && $0.style.image.hasPrefix("chatlist-legacy:") })
    }

    func testOpenMenuSelectionAndPaging() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let alice = try element(runtime, "cp1.1.-1")
        runtime.perform(action: try XCTUnwrap(alice.style.onTap), on: alice)
        XCTAssertEqual(calls.opened, [.string("cp1.1.-1")])
        let bob = try element(runtime, "cp2.2.-1")
        runtime.perform(action: try XCTUnwrap(bob.style.onMenu), on: bob)
        XCTAssertEqual(calls.menus, [.string("cp2.2.-1")])

        XCTAssertFalse(elements(runtime).contains { $0.style.image == "icon.chatListReadActive" })
        XCTAssertTrue(runtime.handle("select", [.string("cp1.1.-1")]))
        XCTAssertEqual(runtime.value(of: "selected"), .string("cp1.1.-1"))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "icon.chatListReadActive" })
        calls.update?(rows(rest: [chat("cp1.1.-1", title: "Alice", state: "icon.chatListRead")]))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "icon.chatListReadActive" })
        XCTAssertTrue(runtime.handle("select", [.string("")]))
        XCTAssertFalse(elements(runtime).contains { $0.style.image == "icon.chatListReadActive" })

        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(calls.loads, [.string("bottom")])

        XCTAssertTrue(runtime.handle("highlight", [.string("cp1.1.-1")]))
        XCTAssertEqual(runtime.value(of: "highlighted"), .string("cp1.1.-1"))
        XCTAssertTrue(runtime.handle("highlight", [.string("")]))
        XCTAssertEqual(runtime.value(of: "highlighted"), .string(""))
        XCTAssertEqual(calls.opened, [.string("cp1.1.-1")])

        let swiped = try XCTUnwrap(elements(runtime).first { $0.style.onReveal != nil && $0.style.id == "cp1.1.-1" })
        runtime.perform(action: try XCTUnwrap(swiped.style.onReveal), on: swiped, arguments: [.string("pin")])
        XCTAssertEqual(calls.swipes, [.string("cp1.1.-1"), .string("pin")])

        let target = try element(runtime, "cp1.1.-1")
        runtime.perform(action: try XCTUnwrap(target.style.onDrop), on: target, arguments: [.list([.string("files")]), .list([.string("/tmp/a.png")]), .string(""), .string("drop-board")])
        XCTAssertEqual(calls.drops, [.string("cp1.1.-1"), .list([.string("/tmp/a.png")]), .string("drop-board")])
    }

    func testPinnedRowsReorder() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(head: [archive(collapsed: false)],
                           pinned: [chat("cp1.1.-1", title: "Alice", pinned: true), chat("cp3.3.-1", title: "Carol", pinned: true), chat("cp4.4.-1", title: "Dan", pinned: true)],
                           rest: [chat("cp2.2.-1", title: "Bob")]))
        XCTAssertTrue(elements(runtime).contains { $0.style.onMove != nil })
        XCTAssertTrue(runtime.handle("reorder", [.int(0), .int(2)]))
        XCTAssertEqual(calls.reorders, [.int(0), .int(2)])
        let order = elements(runtime).compactMap { $0.style.id }.filter { $0.hasPrefix("cp") }
        XCTAssertEqual(order, ["cp3.3.-1", "cp4.4.-1", "cp1.1.-1", "cp2.2.-1"])
        XCTAssertTrue(runtime.handle("reorder", [.int(1), .int(1)]))
        XCTAssertTrue(runtime.handle("reorder", [.int(0), .int(5)]))
        XCTAssertEqual(calls.reorders, [.int(0), .int(2)])
        XCTAssertTrue(runtime.handle("reorder", [.int(2), .int(0)]))
        XCTAssertEqual(calls.reorders, [.int(0), .int(2), .int(2), .int(0)])
        let restored = elements(runtime).map(\.style.id).filter { $0.hasPrefix("cp") }
        XCTAssertEqual(restored, ["cp1.1.-1", "cp3.3.-1", "cp4.4.-1", "cp2.2.-1"])
    }

    func testAutohiddenGeneralTopicKeepsItsOnePointPinnedSlot() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let hidden = Value.record(["id": .string("general"), "kind": .string("pending"), "height": .double(1)])
        calls.update?(rows(pinned: [hidden, chat("cp1.1.-1", title: "Alice", pinned: true)]))

        let slot = try element(runtime, "general")
        XCTAssertEqual(slot.style.height, 1)
        XCTAssertTrue(slot.style.moveDisabled)
        XCTAssertNil(slot.style.onTap)
        XCTAssertTrue(elements(runtime).contains { $0.style.onMove != nil })
    }

    private func archive(collapsed: Bool, extra: [String: Value] = [:]) -> Value {
        .record([
            "id": .string("g1"), "kind": .string("archive"), "avatar": .string("chatList:archive"), "lottie": .string("chatlist-archive:1"), "title": .string("Archived Chats"),
            "collapsed": .bool(collapsed), "height": .double(collapsed ? 35 : 70), "date": .string("Mon"),
            "text": .list([.record(["text": .string("Carol, Dan")])]), "badge": .string("4"), "badgeMuted": .bool(true), "label": .string("Archived Chats, 4"),
            "ring": .string(""), "storyTap": .bool(false), "compact": .bool(false), "hidden": .bool(false), "peerId": .string(""),
            "community": .bool(false), "stack": .bool(false), "topicIcon": .string(""), "online": .bool(false), "live": .bool(false),
            "liveTop": .double(0), "timer": .string(""), "star": .bool(false), "call": .bool(false),
            "swipeLeading": .list([.record(["id": .string("hide"), "title": .string("Hide")])]),
            "swipeTrailing": .list([.record(["id": .string("collapse"), "title": .string("Collapse")])]),
        ].merging(extra) { $1 })
    }

    func testBannerCardsOpenAndClose() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        func banner(_ id: String, close: Bool) -> Value {
            .record(["id": .string(id), "kind": .string("banner"), "height": .double(69), "title": .list([.record(["text": .string("Grace")])]),
                     "info": .list([.record(["text": .string("Update your payment")])]), "close": .bool(close), "icon": "",
                     "fill": .string("#ffffff66"), "stroke": .string("#eeeeee"), "pressFill": .string("#00000019"), "label": .string("Grace")])
        }
        calls.update?(rows(head: [banner("b1", close: true), banner("b2", close: false)], rest: [chat("cp2.2.-1", title: "Bob")]))
        let all = elements(runtime)
        XCTAssertEqual(all.filter { $0.style.text == "Grace" }.count, 2)
        XCTAssertEqual(all.filter { $0.style.image == "icon.chatListBannerClose" }.count, 1)
        let card = try XCTUnwrap(all.first { $0.style.onTap != nil && $0.children.contains { $0.children.contains { $0.style.text == "Grace" } } })
        runtime.perform(action: try XCTUnwrap(card.style.onTap), on: card)
        let close = try XCTUnwrap(all.first { $0.style.image == "icon.chatListBannerClose" })
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        XCTAssertEqual(calls.banners, [.string("open"), .string("b1"), .string("close"), .string("b1")])
        XCTAssertEqual(try element(runtime, "b1").style.height, 69)
    }

    func testGraceBannerKeepsPointerAndAccessibilityActionsSeparate() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let label: Value = .list([.record(["text": "Premium subscription"])])
        let detail: Value = .list([.record(["text": "Keep access to all features"])])
        func banner(close: Bool) -> Value {
            .record(["id": "grace", "kind": "graceBanner", "height": 67,
                "close": .bool(close), "label": "Premium subscription", "value": "Keep access to all features",
                "fill": "#ffffff66", "stroke": "#eeeeee"])
        }
        runtime.set("graceBanner", .record([
            "title": .record(["spans": label, "width": 98, "height": 19]),
            "info": .record(["spans": detail, "width": 102, "height": 38]),
            "height": 81,
        ]))
        calls.update?(rows(head: [banner(close: true)]))
        let row = try element(runtime, "grace")
        XCTAssertEqual(row.style.height, 81)
        XCTAssertEqual(row.style.accessibilityRole, "button")
        XCTAssertEqual(row.style.accessibilityLabel, "Premium subscription")
        XCTAssertEqual(row.style.accessibilityValue, .string("Keep access to all features"))
        XCTAssertEqual(row.style.accessibilityAction, "VoiceOver.Common.Close")
        XCTAssertNil(row.style.onTap)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        XCTAssertTrue(calls.banners.isEmpty)
        let card = try element(runtime, "grace-card")
        XCTAssertNil(card.style.pressColor)
        runtime.perform(action: try XCTUnwrap(card.style.onLongPress), on: card)
        let close = try element(runtime, "grace-close")
        runtime.perform(action: try XCTUnwrap(close.style.onLongPress), on: close)
        XCTAssertTrue(calls.banners.isEmpty)
        runtime.perform(action: try XCTUnwrap(card.style.onTap), on: card)
        runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityPress), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityAction), on: row, arguments: [.int(0)])
        XCTAssertEqual(close.style.accessibilityRole, "none")
        XCTAssertEqual(close.style.pressScale, 1.03)
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        XCTAssertEqual(calls.banners, [.string("open"), .string("grace"), .string("open"), .string("grace"),
                                      .string("close"), .string("grace"), .string("close"), .string("grace")])

        calls.update?(rows(head: [banner(close: false)]))
        let unchanged = try element(runtime, "grace")
        XCTAssertTrue(row === unchanged)
        XCTAssertTrue(unchanged.style.accessibilityAction.isEmpty)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "grace-close" })
        runtime.set("graceBanner", .null)
        XCTAssertEqual(try element(runtime, "grace").style.height, 67)
    }

    func testHostedTextActionPreservesPressCloseAndLegacyFallback() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let title: Value = .list([.record(["text": "Account notice"])])
        let info: Value = .list([.record(["text": "Your account is restricted"])])
        func row(close: Bool) -> Value {
            .record(["id": "custom", "kind": "banner", "height": 55,
                     "title": title, "info": info, "close": .bool(close), "icon": "",
                     "fill": "#ffffff66", "stroke": "#eeeeee", "pressFill": "#00000019",
                     "label": "Account notice"])
        }
        runtime.set("textAction", .record([
            "title": .record(["spans": title, "width": 84, "height": 19]),
            "info": .record(["spans": info, "width": 91, "height": 38]),
            "height": 81, "label": "Account notice", "value": "Your account is restricted",
        ]))
        calls.update?(rows(head: [row(close: true)]))
        let action = try element(runtime, "custom")
        let card = try element(runtime, "custom-card")
        let close = try element(runtime, "custom-close")
        XCTAssertEqual(action.style.height, 81)
        XCTAssertEqual(action.style.accessibilityRole, "button")
        XCTAssertEqual(action.style.accessibilityValue, .string("Your account is restricted"))
        XCTAssertNil(action.style.onTap)
        XCTAssertNotNil(action.style.onMenu)
        XCTAssertEqual(action.style.accessibilityAction, "VoiceOver.Common.Close")
        XCTAssertEqual(card.style.pressColor, .token("chatListBannerPress"))
        XCTAssertEqual(card.style.accessibilityRole, "none")
        XCTAssertEqual(close.style.accessibilityRole, "none")
        XCTAssertNotNil(card.style.onLongPress)
        XCTAssertNotNil(close.style.onLongPress)

        runtime.perform(action: try XCTUnwrap(card.style.onTap), on: card)
        runtime.perform(action: try XCTUnwrap(action.style.onAccessibilityPress), on: action)
        runtime.perform(action: try XCTUnwrap(action.style.onAccessibilityAction), on: action, arguments: [.int(0)])
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        XCTAssertEqual(calls.banners, ["open", "custom", "open", "custom", "close", "custom", "close", "custom"])

        calls.update?(rows(head: [row(close: false)]))
        XCTAssertTrue(action === (try element(runtime, "custom")))
        XCTAssertTrue(action.style.accessibilityAction.isEmpty)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "custom-close" })

        runtime.set("textAction", .null)
        let legacy = try element(runtime, "custom")
        XCTAssertEqual(legacy.style.height, 55)
        XCTAssertEqual(legacy.style.accessibilityValue, .null)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "custom-card" })
    }


    func testSessionReviewCardPublishesPassiveGroupAndNamedActions() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let session: Value = .record([
            "id": "suspicious", "kind": "session", "height": 100,
            "device": "Mac", "location": "Amsterdam", "fill": "#ffffff66", "stroke": "#eeeeee"
        ])
        func caption(_ text: String, _ x: Int, _ width: Int, _ height: Int) -> Value {
            .record([
                "text": .string(text), "spans": .list([.record(["text": .string(text)])]),
                "spoken": .string(text), "x": .int(x), "width": .int(width), "height": .int(height)
            ])
        }
        runtime.set("sessionCard", .record([
            "height": 123, "cardWidth": 310, "buttonsY": 83,
            "title": caption("New login", 90, 130, 21),
            "info": caption("Desktop login", 60, 190, 38),
            "accept": caption("Yes, it's me", 45, 65, 19),
            "revoke": caption("No, it isn't me", 187, 90, 19)
        ]))
        calls.update?(rows(head: [session]))
        let row = try element(runtime, "suspicious")
        XCTAssertEqual(row.style.height, 123)
        XCTAssertEqual(row.style.accessibilityRole, "groupWithChildren")
        XCTAssertEqual(row.style.accessibilityLabel, "New login")
        XCTAssertEqual(row.style.accessibilityValue, .string("Desktop login"))
        XCTAssertNil(row.style.onTap)
        XCTAssertNil(row.style.onAccessibilityPress)
        for suffix in ["title", "info"] {
            XCTAssertEqual(try element(runtime, "suspicious-" + suffix).style.accessibilityRole, "none")
        }
        for action in ["accept", "revoke"] {
            let button = try element(runtime, "suspicious-" + action)
            XCTAssertEqual(button.style.accessibilityRole, "button")
            XCTAssertEqual(button.style.pressScale, 1.03)
            runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        }
        XCTAssertEqual(calls.banners, ["review", "suspicious", "review", "suspicious"])
        calls.update?(rows())
        runtime.set("sessionCard", .null)
        XCTAssertFalse(elements(runtime).contains { $0.style.id.hasPrefix("suspicious") })
    }

    func testPrecedingSessionReviewResizeAdjustsViewportFillingStateHeight() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let session: Value = .record(["id": "suspicious", "kind": "session", "height": 142])
        let empty: Value = .record([
            "id": "empty", "kind": "empty", "height": 218, "heightBefore": 142,
            "sessionHeightBefore": 142, "hideContent": true
        ])
        runtime.set("viewportHeight", .int(360))
        calls.update?(rows(head: [session, empty]))
        XCTAssertEqual(try element(runtime, "empty").style.height, 218)
        runtime.set("sessionCard", .record(["height": 123, "cardWidth": 450]))
        XCTAssertEqual(try element(runtime, "empty").style.height, 237)
        runtime.set("sessionCard", .record(["height": 201, "cardWidth": 210]))
        XCTAssertEqual(try element(runtime, "empty").style.height, 159)

        let precedingEmpty: Value = .record(["id": "empty", "kind": "empty", "heightBefore": 0, "hideContent": true])
        calls.update?(rows(head: [precedingEmpty, session]))
        XCTAssertEqual(try element(runtime, "empty").style.height, 360)
    }

    func testDeprecatedNoticeHasPassiveCaptionsAndUpdatesTheFollowingStateHeight() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, english: true)
        let notice: Value = .record([
            "id": "deprecated", "kind": "deprecated", "height": 78,
            "label": "Update macOS", "value": "Your version is no longer supported."
        ])
        let empty: Value = .record([
            "id": "empty", "kind": "empty", "height": 282, "heightBefore": 78,
            "deprecatedHeightBefore": 78, "hideContent": true
        ])
        let title: Value = .record(["spans": .list([.record(["text": "Update macOS"])]), "width": 102, "height": 17])
        let info: Value = .record(["spans": .list([.record(["text": "Your version is no longer supported."])]), "width": 140, "height": 53])
        runtime.set("viewportHeight", .int(360))
        runtime.set("deprecatedNotice", .record(["title": title, "info": info, "height": 96]))
        calls.update?(rows(head: [notice, empty]))

        let row = try element(runtime, "deprecated")
        XCTAssertEqual(row.style.height, 96)
        XCTAssertEqual(row.style.accessibilityRole, "button")
        XCTAssertEqual(row.style.accessibilityLabel, "Update macOS")
        XCTAssertEqual(row.style.accessibilityValue, .string("Your version is no longer supported."))
        let captions = elements(runtime).filter { $0.kind == .text && $0.style.accessibilityRole == "none" }
        XCTAssertEqual(captions.map { $0.style.height }, [17, 53])
        XCTAssertEqual(try element(runtime, "empty").style.height, 264)
        runtime.perform(action: try XCTUnwrap(row.style.onLongPress), on: row)
        XCTAssertTrue(calls.banners.isEmpty)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityPress), on: row)
        XCTAssertEqual(calls.banners, [.string("open"), .string("deprecated"), .string("open"), .string("deprecated")])

        runtime.set("deprecatedNotice", .null)
        XCTAssertEqual(try element(runtime, "empty").style.height, 282)
        calls.update?(rows(head: [.record(["id": "deprecated", "kind": "deprecated", "height": 78])]))
        let fallback = try element(runtime, "deprecated")
        XCTAssertEqual(fallback.style.accessibilityLabel, "Update macOS")
        XCTAssertEqual(fallback.style.accessibilityValue, "Your version of macOS is no longer supported. Please update your Mac.")
    }

    func testNoticesSessionsAndIconBanners() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, english: true)
        let update: Value = .record([
            "id": "n1", "kind": "notice", "folderUpdate": true, "height": 60,
            "title": "12 New Chats Available", "titleColor": "#3390ec",
            "fill": "#ffffff", "pressFill": "#00000010",
        ])
        let auction: Value = .record([
            "id": "n3", "kind": "notice", "height": 60,
            "title": .list([.record(["text": "Active auction"])]), "titleHeight": 19,
            "info": .list([.record(["text": "You are winning"])]), "label": "Active auction",
            "auctionStatusValue": "You are winning", "buttonFill": "#3390ec",
            "buttonPress": "#5aa7f0", "buttonInk": "#ffffff", "fill": "#ffffff",
        ])
        let session: Value = .record(["id": .string("s1"), "kind": .string("session"), "height": .double(100), "device": "Mac", "location": "دبي",
                                       "acceptColor": .string("#3390ec"), "revokeColor": .string("#ff3b30"),
                                      "fill": .string("#ffffff66"), "stroke": .string("#eeeeee")])
        let custom: Value = .record(["id": .string("custom"), "kind": .string("banner"), "height": .double(60), "title": .list([.record(["text": .string("Custom")])]),
                                       "info": .list([.record(["text": .string("More information")])]), "close": .bool(true),
                                       "icon": .string("icon.custom"),
                                       "fill": .string("#ffffff66"), "stroke": .string("#eeeeee"), "pressFill": .string("#00000019"), "label": .string("Custom")])
        calls.update?(rows(head: [update, auction, session, custom], rest: [chat("cp2.2.-1", title: "Bob")]))
        let all = elements(runtime)
        XCTAssertEqual(all.filter { $0.style.image == "icon.chatListNoticeClose" }.count, 1)
        XCTAssertEqual(all.filter { $0.style.image == "icon.custom" }.count, 1)
        let n1 = try element(runtime, "n1")
        runtime.perform(action: try XCTUnwrap(n1.style.onTap), on: n1)
        let close = try XCTUnwrap(all.first { $0.style.image == "icon.chatListNoticeClose" })
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        let view = try XCTUnwrap(all.first { $0.style.onTap != nil && $0.children.contains { $0.style.text == "View" } })
        runtime.perform(action: try XCTUnwrap(view.style.onTap), on: view)
        for title in ["Yes, it's me", "No, it's not me!"] {
            let button = try XCTUnwrap(all.first { $0.style.onTap != nil && $0.children.contains { $0.style.text == title } })
            runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        }
        XCTAssertEqual(calls.banners, [.string("open"), .string("n1"), .string("close"), .string("n1"), .string("open"), .string("n3"), .string("review"), .string("s1"), .string("review"), .string("s1")])
        XCTAssertEqual(try element(runtime, "s1").style.accessibilityLabel, "Someone just got access to your messages!")
        XCTAssertTrue(all.contains { $0.style.text == "We detected a new login to your account from Mac, دبي. Is it you?" })
        XCTAssertEqual(try element(runtime, "s1").style.height, 100)
        let auctionRow = try element(runtime, "n3")
        runtime.perform(action: try XCTUnwrap(auctionRow.style.onTap), on: auctionRow)
        XCTAssertEqual(calls.opened, ["n3"])
    }

    func testFolderUpdateUsesMeasuredTitleAndNamedCloseAction() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let title: Value = .list([.record(["text": "12 New Chats Available"])])
        let notice: Value = .record([
            "id": "folderUpdated", "kind": "notice", "folderUpdate": true, "height": 41,
            "title": "12 New Chats Available", "titleColor": "#3390ec",
            "fill": "#ffffff", "pressFill": "#eeeeee",
        ])
        runtime.set("folderUpdateTitle", .record(["spans": title, "width": 78, "height": 39]))
        calls.update?(rows(head: [notice]))
        let row = try element(runtime, "folderUpdated")
        XCTAssertEqual(row.style.height, 59)
        XCTAssertEqual(row.style.accessibilityRole, "button")
        XCTAssertEqual(row.style.accessibilityLabel, "12 New Chats Available")
        XCTAssertEqual(row.style.accessibilityAction, "VoiceOver.Common.Close")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityAction), on: row, arguments: [.int(0)])
        let close = try XCTUnwrap(elements(runtime).first { $0.style.image == "icon.chatListNoticeClose" })
        XCTAssertEqual(close.style.accessibilityRole, "none")
        XCTAssertEqual(close.style.pressScale, 1.03)
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        XCTAssertEqual(calls.banners, [.string("open"), .string("folderUpdated"), .string("close"), .string("folderUpdated"), .string("close"), .string("folderUpdated")])

        runtime.set("folderUpdateTitle", .null)
        XCTAssertEqual(try element(runtime, "folderUpdated").style.height, 41)
        calls.update?(rows())
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "folderUpdated" })
    }

    func testBirthdayAvatarsOverlapWithOnlyTheSecondMasked() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let firstName = "peerContent:30:8:0:1"
        let secondName = "peerContent:30:8:0:2"
        let maskName = "chatlist-birthday-avatar-mask"
        let layout = LayoutEngine(measurer: FixedMeasurer())

        func birthday(_ avatars: [String]) -> Value {
            .record(["id": "birthdays", "kind": "birthday", "height": 60,
                     "avatars": .list(avatars.map(Value.string)),
                     "fill": "#ffffff66", "stroke": "#eeeeee", "label": "Birthdays", "value": "Send a gift"])
        }

        func frame(_ avatar: Element, in card: Element) -> CGRect {
            var frame = avatar.frame
            var parent = avatar.parent
            while let element = parent, element !== card {
                frame = frame.offsetBy(dx: element.frame.minX, dy: element.frame.minY)
                parent = element.parent
            }
            XCTAssertTrue(parent === card)
            return frame
        }

        runtime.set("birthdayBanner", .record([
            "title": .record(["spans": .list([.record(["text": "Birthdays"])]), "width": 60, "height": 16]),
            "info": .record(["spans": .list([.record(["text": "Send a gift"])]), "width": 60, "height": 16]),
            "height": 60,
        ]))
        calls.update?(rows(head: [birthday([firstName, secondName])]))
        let all = elements(runtime)
        let card = try element(runtime, "birthdays-card")
        let avatars = all.filter { $0.style.image == firstName || $0.style.image == secondName }
        XCTAssertEqual(avatars.map(\.style.image), [secondName, firstName])
        let title = try XCTUnwrap(all.first { $0.style.text == "Birthdays" })
        let first = try XCTUnwrap(avatars.last)
        let second = try XCTUnwrap(avatars.first)
        XCTAssertNil(first.style.borderColor)
        XCTAssertEqual(first.style.borderWidth, 0)
        XCTAssertEqual(first.style.mask, .null)
        let masked = try XCTUnwrap(second.parent)
        XCTAssertEqual(masked.style.mask, .string("content"))
        let mask = try XCTUnwrap(masked.children.first { $0.style.maskContent })
        XCTAssertEqual(mask.children.first?.style.image, maskName)
        XCTAssertEqual(card.style.background, .rgba(0xFFFFFF66))

        for scale: CGFloat in [1, 2] {
            layout.scale = scale
            layout.layout(runtime.root, in: CGSize(width: 400, height: 900))
            XCTAssertEqual(card.frame.height, 55)
            XCTAssertEqual(frame(first, in: card), CGRect(x: 10, y: 13, width: 30, height: 30))
            XCTAssertEqual(frame(second, in: card), CGRect(x: 30, y: 13, width: 30, height: 30))
            XCTAssertEqual(mask.frame.size, CGSize(width: 30, height: 30))
            XCTAssertEqual(frame(title, in: card).minX, 70)
        }
        let open = try element(runtime, "birthdays-open")
        let close = try element(runtime, "birthdays-close")
        let row = try element(runtime, "birthdays")
        XCTAssertNil(open.style.pressColor)
        runtime.perform(action: try XCTUnwrap(open.style.onLongPress), on: open)
        runtime.perform(action: try XCTUnwrap(close.style.onLongPress), on: close)
        XCTAssertTrue(calls.banners.isEmpty)
        runtime.perform(action: try XCTUnwrap(open.style.onTap), on: open)
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        XCTAssertEqual(calls.banners, ["open", "birthdays", "close", "birthdays"])
        XCTAssertEqual(calls.menus, ["birthdays"])

        calls.update?(rows(head: [birthday([secondName])]))
        let single = elements(runtime)
        XCTAssertFalse(single.contains { $0.style.image == firstName || $0.style.image == maskName || $0.style.mask == .string("content") })
        let promoted = try XCTUnwrap(single.first { $0.style.image == secondName })
        let singleCard = try element(runtime, "birthdays-card")
        layout.layout(runtime.root, in: CGSize(width: 400, height: 900))
        XCTAssertEqual(promoted.style.borderWidth, 0)
        XCTAssertEqual(frame(promoted, in: singleCard), CGRect(x: 10, y: 13, width: 30, height: 30))
        let singleTitle = try XCTUnwrap(single.first { $0.style.text == "Birthdays" })
        XCTAssertEqual(frame(singleTitle, in: singleCard).minX, 50)
    }

    func testBirthdayCaptionsResizeBeforeEmptyAndKeepOneAccessibleActionRow() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let narrowTitle: Value = .record(["spans": .list([.record(["text": "Add your birthday"])]), "width": 130, "height": 18])
        let narrowInfo: Value = .record(["spans": .list([.record(["text": "Tell your contacts when to celebrate."])]), "width": 210, "height": 34])
        let wideInfo: Value = .record(["spans": .list([.record(["text": "Tell your contacts when to celebrate."])]), "width": 295, "height": 16])
        let row: Value = .record(["id": "birthdays", "kind": "birthday", "height": 58, "avatars": .list([]),
                                 "fill": "#ffffff66", "stroke": "#eeeeee", "label": "Add your birthday", "value": "Tell your contacts when to celebrate."])
        let empty: Value = .record(["id": "empty", "kind": "empty", "hideContent": true,
                                   "height": 302, "heightBefore": 58, "birthdayHeightBefore": 58])
        runtime.set("viewportHeight", .int(360))
        runtime.set("birthdayBanner", .record(["title": narrowTitle, "info": narrowInfo, "height": 76]))
        calls.update?(rows(head: [row, empty]))

        let card = try element(runtime, "birthdays")
        XCTAssertEqual(card.style.height, 76)
        XCTAssertEqual(card.style.accessibilityRole, "button")
        XCTAssertEqual(card.style.accessibilityLabel, "Add your birthday")
        XCTAssertEqual(card.style.accessibilityValue, "Tell your contacts when to celebrate.")
        XCTAssertEqual(try element(runtime, "birthdays-close").style.accessibilityRole, "none")
        XCTAssertEqual(elements(runtime).filter { $0.kind == .text && $0.style.accessibilityRole == "none" }.map { $0.style.height }, [18, 34])
        XCTAssertEqual(try element(runtime, "empty").style.height, 284)
        runtime.perform(action: try XCTUnwrap(card.style.onAccessibilityPress), on: card)
        runtime.perform(action: try XCTUnwrap(card.style.onAccessibilityAction), on: card)
        runtime.perform(action: try XCTUnwrap(card.style.onMenu), on: card)
        XCTAssertEqual(calls.banners, ["open", "birthdays", "close", "birthdays"])
        XCTAssertTrue(calls.menus.isEmpty)

        runtime.set("birthdayBanner", .record(["title": narrowTitle, "info": wideInfo, "height": 58]))
        XCTAssertEqual(try element(runtime, "birthdays").style.height, 58)
        XCTAssertEqual(try element(runtime, "empty").style.height, 302)
        calls.update?(rows())
        runtime.set("birthdayBanner", .null)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "birthdays" })
    }

    func testArchiveRowWithStoriesHiddenContentAndAutohide() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(head: [archive(collapsed: false, extra: ["ring": .string("chatlist-ring:3:1:0"), "storyTap": .bool(true), "animate": .bool(true)])], rest: [chat("cp2.2.-1", title: "Bob")]))
        var all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-ring:3:1:0" })
        XCTAssertTrue(all.contains { $0.style.text == "Archived Chats" })
        let avatar = try element(runtime, "avatar-g1")
        let animation = try XCTUnwrap(all.first { $0.kind == .media && $0.style.image == "chatlist-archive:1" })
        XCTAssertEqual(animation.style.value, 1)
        XCTAssertEqual(animation.style.width, 44)
        XCTAssertEqual(animation.style.height, 44)
        XCTAssertEqual(animation.style.margin, Insets(top: 3, leading: 3))
        XCTAssertFalse(all.contains { $0.style.image == "chatList:archive" })
        runtime.perform(action: try XCTUnwrap(avatar.style.onTap), on: avatar)
        XCTAssertEqual(calls.stories, [.string("g1")])
        XCTAssertTrue(calls.opened.isEmpty)

        calls.update?(rows(head: [archive(collapsed: false, extra: ["compact": .bool(true), "hidden": .bool(true)])], rest: [chat("cp2.2.-1", title: "Bob")]))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.text == "Archived Chats" })
        XCTAssertTrue(all.contains { $0.kind == .media && $0.style.image == "chatlist-archive:1" && $0.style.width == 50 })
        XCTAssertFalse(all.contains { $0.style.image == "chatList:archive" })
        XCTAssertEqual(all.filter { $0.style.text == "4" }.count, 1)
        let row = try element(runtime, "g1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls.opened, [.string("g1")])
        runtime.set("hideProgress", .double(0.5))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.text == "Archived Chats" })
        XCTAssertEqual(all.filter { $0.style.text == "4" }.count, 2)
        runtime.set("hideProgress", .double(-1))

        calls.update?(rows(head: [.record(["id": .string("g1"), "kind": .string("pending"), "height": .double(1)])], rest: [chat("cp2.2.-1", title: "Bob")]))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.text == "Archived Chats" })
        XCTAssertFalse(all.contains { $0.style.image == "chatList:archive" || $0.style.image == "chatlist-archive:1" })
        XCTAssertEqual(try element(runtime, "g1").style.height, 1)
    }

    func testStorySpaceFollowsTheHeaderHeight() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(head: [space()], rest: [chat("cp2.2.-1", title: "Bob")]))
        XCTAssertEqual(try element(runtime, "space").style.height, 0)
        runtime.set("spaceHeight", .double(90))
        _ = runtime.flush()
        XCTAssertEqual(try element(runtime, "space").style.height, 90)
        runtime.set("spaceHeight", .double(176))
        XCTAssertEqual(try element(runtime, "space").style.height, 176)
        XCTAssertFalse(elements(runtime).contains { $0.style.image == "chatlist-legacy:space" })
    }

    func testEmptyAndLoadingRowsResizeWithTheViewportAndHeader() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let empty = Value.record(["id": .string("empty"), "kind": .string("empty"), "height": .double(600),
                                  "heightBefore": .double(35), "followsSpace": .bool(true),
                                  "isForum": .bool(true), "isCreator": .bool(true), "spokenText": "No Topics here yet"])
        let loading = Value.record(["id": .string("loading"), "kind": .string("loading"), "height": .double(600),
                                    "heightBefore": .double(70), "followsSpace": .bool(true)])
        runtime.set("viewportHeight", .double(500))
        runtime.set("spaceHeight", .double(90))
        calls.update?(rows(head: [space(), archive(collapsed: true), empty]))
        XCTAssertEqual(try element(runtime, "empty").style.height, 375)
        XCTAssertEqual(try element(runtime, "empty-sticker").style.margin, Insets(top: -132, bottom: 20))
        XCTAssertNotNil(try element(runtime, "empty-create-topic").style.onTap)

        calls.update?(rows(head: [space()], pinned: [chat("cp1.1.-1", title: "Alice", pinned: true)], rest: [loading]))
        XCTAssertEqual(try element(runtime, "loading").style.height, 340)
        XCTAssertEqual(try element(runtime, "loading-spinner").style.height, 30)
        runtime.set("viewportHeight", .double(600))
        XCTAssertEqual(try element(runtime, "loading").style.height, 440)
    }

    func testArchiveRowOpensMenusSwipesAndCollapses() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(head: [archive(collapsed: false)], rest: [chat("cp2.2.-1", title: "Bob")]))
        var all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-archive:1" })
        XCTAssertTrue(all.contains { $0.style.text == "Archived Chats" })
        XCTAssertTrue(all.contains { $0.style.text == "4" })
        XCTAssertTrue(all.contains { $0.style.text == "Mon" })
        XCTAssertFalse(all.contains { $0.style.image == "chatlist-legacy:g1" })
        XCTAssertFalse(all.contains { $0.style.image == "icon.chatListArchiveCollapsed" })
        let row = try element(runtime, "g1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        XCTAssertEqual(calls.opened, [.string("g1")])
        XCTAssertEqual(calls.menus, [.string("g1")])
        let swiped = try XCTUnwrap(elements(runtime).first { $0.style.onReveal != nil && $0.style.id == "g1" })
        runtime.perform(action: try XCTUnwrap(swiped.style.onReveal), on: swiped, arguments: [.string("collapse")])
        XCTAssertEqual(calls.swipes, [.string("g1"), .string("collapse")])

        calls.update?(rows(head: [archive(collapsed: true)], rest: [chat("cp2.2.-1", title: "Bob")]))
        all = elements(runtime)
        let collapsedIcon = try XCTUnwrap(all.first { $0.style.image == "icon.chatListArchiveCollapsed" })
        XCTAssertEqual(collapsedIcon.style.width, 24)
        XCTAssertEqual(collapsedIcon.style.height, 24)
        let collapsedChevron = try XCTUnwrap(all.first { $0.style.image == "icon.chatListArchiveChevron" })
        XCTAssertEqual(collapsedChevron.style.width, 9)
        XCTAssertEqual(collapsedChevron.style.height, 16)
        XCTAssertFalse(all.contains { $0.style.image == "chatList:archive" || $0.style.image == "chatlist-archive:1" })
        XCTAssertEqual(try element(runtime, "g1").style.height, 35)
        let collapsed = try element(runtime, "g1")
        runtime.perform(action: try XCTUnwrap(collapsed.style.onTap), on: collapsed)
        XCTAssertEqual(calls.opened, [.string("g1"), .string("g1")])
    }

    func testStoryRingOpensStoriesFromTheAvatar() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp5.5.-1", title: "Eve", ring: "chatlist-ring:3:2:0", storyTap: true), chat("cp6.6.-1", title: "Frank", ring: "chatlist-ring:1:0:0"), chat("cp7.7.-1", title: "Grace")]))
        let all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-ring:3:2:0" })
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-ring:1:0:0" })
        XCTAssertEqual(all.filter { $0.style.image.hasPrefix("chatlist-ring:") }.count, 2)
        let eve = try element(runtime, "avatar-cp5.5.-1")
        runtime.perform(action: try XCTUnwrap(eve.style.onTap), on: eve)
        XCTAssertEqual(calls.stories, [.string("cp5.5.-1")])
        XCTAssertTrue(calls.opened.isEmpty)
        let frank = try element(runtime, "avatar-cp6.6.-1")
        XCTAssertNil(frank.style.onTap)
        XCTAssertNil(elements(runtime).first { $0.style.id == "avatar-cp7.7.-1" }?.style.onTap, "a plain avatar keeps its drag id but opens no stories")

        runtime.set("storyLoading", .string("cp5.5.-1"))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-ring:3:2:0:loading" })
        runtime.set("storyLoading", .string(""))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-ring:3:2:0" })
    }

    func testDropHoverHighlightsTheRow() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp5.5.-1", title: "Eve"), chat("cp6.6.-1", title: "Frank", canDrop: false)]))
        let eve = try element(runtime, "cp5.5.-1")
        let frank = try element(runtime, "cp6.6.-1")
        runtime.perform(action: try XCTUnwrap(frank.style.onDropHover), on: frank, arguments: [.bool(true)])
        XCTAssertEqual(runtime.value(of: "dropping"), .string(""))
        func plates() -> Int { elements(runtime).filter { $0.style.background == .token("highlight") }.count }
        XCTAssertEqual(plates(), 0)
        runtime.perform(action: try XCTUnwrap(eve.style.onDropHover), on: eve, arguments: [.bool(true)])
        XCTAssertEqual(runtime.value(of: "dropping"), .string("cp5.5.-1"))
        XCTAssertEqual(plates(), 1)
        let hovered = try element(runtime, "cp5.5.-1")
        runtime.perform(action: try XCTUnwrap(hovered.style.onDropHover), on: hovered, arguments: [.bool(false)])
        XCTAssertEqual(runtime.value(of: "dropping"), .string(""))
        XCTAssertEqual(plates(), 0)
        runtime.perform(action: try XCTUnwrap(hovered.style.onDropHover), on: hovered, arguments: [.bool(true)])
        runtime.perform(action: try XCTUnwrap(hovered.style.onDrop), on: hovered, arguments: [.list([.string("files")]), .list([.string("/tmp/a.png")]), .string(""), .string("drop-board")])
        XCTAssertEqual(runtime.value(of: "dropping"), .string(""))
        XCTAssertEqual(calls.drops.first, .string("cp5.5.-1"))
    }

    func testSponsoredRowShowsItsLabelAndStaysOutOfThePinnedBlock() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        var ad = chat("cp8.8.-1", title: "Proxy Channel")
        if case var .record(fields) = ad {
            fields["date"] = .string("Proxy Sponsor")
            fields["swipeLeading"] = .list([])
            fields["swipeTrailing"] = .list([])
            ad = .record(fields)
        }
        calls.update?(rows(head: [ad], pinned: [chat("cp1.1.-1", title: "Alice", pinned: true), chat("cp3.3.-1", title: "Carol", pinned: true)], rest: [chat("cp2.2.-1", title: "Bob")]))
        let all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.text == "Proxy Sponsor" })
        let order = all.compactMap { $0.style.id }.filter { $0.hasPrefix("cp") }
        XCTAssertEqual(order, ["cp8.8.-1", "cp1.1.-1", "cp3.3.-1", "cp2.2.-1"])
        let row = try element(runtime, "cp8.8.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls.opened, [.string("cp8.8.-1")])
        XCTAssertTrue(runtime.handle("reorder", [.int(0), .int(1)]))
        let pinned = elements(runtime).compactMap { $0.style.id }.filter { $0.hasPrefix("cp") }
        XCTAssertEqual(pinned, ["cp8.8.-1", "cp3.3.-1", "cp1.1.-1", "cp2.2.-1"])
    }

    func testMiniAppButtonOpensTheMiniApp() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp9.9.-1", title: "Shop Bot", pinned: true, miniApp: true), chat("cp2.2.-1", title: "Bob")]))
        let buttons = elements(runtime).filter { $0.style.text == "OPEN" || $0.style.text == "ChatList.OpenMiniApp" }
        XCTAssertEqual(buttons.count, 1)
        let tappable = try element(runtime, "mini-app-cp9.9.-1")
        runtime.perform(action: try XCTUnwrap(tappable.style.onTap), on: tappable)
        XCTAssertEqual(calls.miniApps, [.string("cp9.9.-1")])
        XCTAssertNotNil(tappable.style.onLongPress)
        runtime.perform(action: try XCTUnwrap(tappable.style.onMenu), on: tappable)
        XCTAssertEqual(calls.miniAppMenus, [.string("cp9.9.-1"), .string("ChatList.OpenMiniApp")])
        let row = try element(runtime, "cp9.9.-1")
        XCTAssertFalse(row.style.accessibilityActions.contains("OPEN"))
        XCTAssertEqual(tappable.style.accessibilityRole, "none")
        XCTAssertTrue(calls.opened.isEmpty)
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "icon.chatListPinned" })
    }

    func testAppearanceChangesRefreshNativeCaptions() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let updateAppearance = try XCTUnwrap(calls.updateAppearance)
        updateAppearance(.int(1))
        updateAppearance(.int(1))
        XCTAssertEqual(calls.captionRefreshes, 1)
        try XCTUnwrap(calls.update)(rows(rest: [chat("cp2.2.-1", title: "Bob")]))
        XCTAssertEqual(calls.captionRefreshes, 1)
        updateAppearance(.int(2))
        XCTAssertEqual(calls.captionRefreshes, 2)
        runtime.stopSources()
        XCTAssertNil(calls.updateAppearance)
    }

    func testCompactRowsShowOnlyTheAvatarAndItsBadge() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp5.5.-1", title: "Eve", badge: "4", compact: true), chat("cp6.6.-1", title: "Frank", compact: true)]))
        var all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.text == "Eve" || $0.style.text == "Frank" })
        XCTAssertTrue(all.contains { $0.style.image == "peer:cp5.5.-1" })
        XCTAssertTrue(all.contains { $0.style.text == "4" })
        XCTAssertFalse(all.contains { $0.style.background == .token("listSelection") })
        XCTAssertTrue(runtime.handle("select", [.string("cp5.5.-1")]))
        all = elements(runtime)
        XCTAssertEqual(all.filter { $0.style.background == .token("listSelection") }.count, 1)
        XCTAssertTrue(all.contains { $0.style.background == .token("chatBadgeSelected") })
        let row = try element(runtime, "cp6.6.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls.opened, [.string("cp6.6.-1")])
    }

    func testBasePreviewUsesLegacyWrapWidth() throws {
        final class RowMeasurer: TextMeasurer {
            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
                let textWidth = element.style.spans == .null ? CGFloat(element.style.text.count * 7) : 1024
                let lineHeight: CGFloat = element.style.lineLimit == 2 ? 32 : 16
                return CGSize(width: min(maxWidth, textWidth), height: lineHeight)
            }

            func imageSize(_ element: Element) -> CGSize {
                switch element.style.image {
                case "icon.chatListRead": return CGSize(width: 16, height: 12)
                case "icon.chatListSent", "icon.chatListSending": return CGSize(width: 12, height: 12)
                case "icon.chatListMuted": return CGSize(width: 10, height: 10)
                case "icon.chatListTopicClosed": return CGSize(width: 8, height: 10)
                default: return CGSize(width: 20, height: 20)
                }
            }
        }

        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let layout = LayoutEngine(measurer: RowMeasurer())
        let id = "ct1.1.-1"
        let title = String(repeating: "A long title ", count: 15)
        let preview: Value = .list([.record(["text": .string(String(repeating: "A long preview keeps wrapping ", count: 15))])])
        let topic: [String: Value] = ["inset": .double(50), "topicIcon": .string(":0:1:0:Topic")]
        let badge: [String: Value] = ["badge": .string("8"), "badgeWidth": .double(20)]
        let miniAppText = "ChatList.OpenMiniApp"
        let miniAppTextWidth = CGFloat(miniAppText.count * 7)
        let miniApp: [String: Value] = ["miniApp": .bool(true), "miniAppTextWidth": .double(Double(miniAppTextWidth))]
        let monoforum: [String: Value] = ["monoforum": .record(["text": .string("DIRECT"), "width": .double(44), "height": .double(17)])]
        let cases: [(name: String, fields: [String: Value], previewReserve: CGFloat, titleReserve: CGFloat, mark: String?, markTrailing: CGFloat)] = [
            ("none", [:], 0, 0, nil, 0),
            ("read only", ["state": .string("icon.chatListRead"), "titleAdornmentGap": .double(2)], 0, 20, "icon.chatListRead", 9 + 35 + 2),
            ("sent", ["state": .string("icon.chatListSent"), "titleAdornmentGap": .double(-4)], 0, 12 + 1, "icon.chatListSent", 9 + 35 + 4),
            ("sending", ["state": .string("icon.chatListSending"), "titleAdornmentGap": .double(-4)], 0, 12 + 1, "icon.chatListSending", 9 + 35 + 4),
            ("pin", ["pinned": .bool(true)], 20, 0, "icon.chatListPinned", 10),
            ("unread", badge, 20 + 5, 0, nil, 0),
            ("unread and pin", badge.merging(["pinned": .bool(true)]) { $1 }, 20 + 5, 0, nil, 0),
            ("muted unread", badge.merging(["badgeMuted": .bool(true), "muted": .bool(true)]) { $1 }, 20 + 5, 10 + 4, nil, 0),
            ("marked unread", ["badge": .string(" "), "badgeWidth": .double(20)], 20 + 5, 0, nil, 0),
            ("wide counter", ["badge": .string("12345"), "badgeWidth": .double(43)], 43 + 5, 0, nil, 0),
            ("mention", ["mention": .bool(true)], 24, 0, "icon.chatListMention", 10),
            ("gram", ["gram": .bool(true)], 24, 0, "icon.chatListGram", 10),
            ("reaction", ["reaction": .bool(true)], 24, 0, "icon.chatListReaction", 10),
            ("poll", ["poll": .bool(true)], 24, 0, "icon.chatListPoll", 10),
            ("assistant", ["assistant": .bool(true)], 24, 0, "icon.chatListAssistant", 10),
            ("pin and mention", ["pinned": .bool(true), "mention": .bool(true)], 20 + 24, 0, "icon.chatListMention", 10),
            ("combined", badge.merging(["mention": .bool(true), "reaction": .bool(true), "poll": .bool(true), "assistant": .bool(true)]) { $1 },
             20 + 5 + 24 + 24 + 24 + 24, 0, "icon.chatListAssistant", 10 + 20 + 4 + 24 * 3),
            ("mini app", miniApp, miniAppTextWidth + 28, 0, nil, 0),
            ("pinned mini app", miniApp.merging(["pinned": .bool(true)]) { $1 }, 20 + miniAppTextWidth + 28, 0, "icon.chatListPinned", 10),
            ("mini app and reaction", miniApp.merging(["reaction": .bool(true)]) { $1 }, miniAppTextWidth + 28 + 24 + 3, 0, "icon.chatListReaction", miniAppTextWidth + 42),
            ("mono-forum holder", monoforum, 0, 50, nil, 0),
            ("muted mono-forum holder", monoforum.merging(["muted": .bool(true)]) { $1 }, 0, 64, nil, 0),
            ("short", ["titleGap": .double(20)], 0, 20, nil, 0),
            ("topic", topic.merging(["closed": .bool(true), "titleAdornmentGap": .double(-2)]) { $1 }, 0, 10, "icon.chatListTopicClosed", 9 + 35 + 4),
            ("short topic", topic.merging(["inset": .double(35), "titleGap": .double(20), "mention": .bool(true)]) { $1 }, 24, 20, "icon.chatListMention", 10),
            ("compact topic peek", topic.merging(badge) { $1 }.merging(["hidden": .bool(true), "compact": .bool(true)]) { $1 }, 20 + 5, 0, nil, 0),
        ]

        func frame(_ element: Element, in row: Element) -> CGRect {
            var frame = element.frame
            var parent = element.layoutParent
            while let ancestor = parent, ancestor !== row {
                frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
                parent = ancestor.layoutParent
            }
            XCTAssertTrue(parent === row)
            return frame
        }

        for test in cases {
            runtime.set("hideProgress", .double(-1))
            let fields = test.fields.merging(["text": preview]) { $1 }
            calls.update?(rows(rest: [chat(id, title: title, marks: fields)]))
            if fields["compact"] == .bool(true) {
                XCTAssertFalse(elements(runtime).contains { $0.style.spans == preview || $0.style.text == title }, test.name)
                runtime.set("hideProgress", .double(0.5))
            }
            let all = elements(runtime)
            let row = try XCTUnwrap(all.first { $0.style.id == id }, test.name)
            let previewText = try XCTUnwrap(all.first { $0.style.spans == preview }, test.name)
            let titleText = try XCTUnwrap(all.first { $0.style.text == title }, test.name)
            let date = try XCTUnwrap(all.first { $0.style.text == "09:30" }, test.name)
            let inset = CGFloat(fields["inset"]?.asDouble ?? 70)
            for (scale, width): (CGFloat, CGFloat) in [(1, 360), (2, 400)] {
                layout.scale = scale
                layout.layout(runtime.root, in: CGSize(width: width, height: 80))
                let baseWidth = max(200, width) - 9 * 3 - (inset - 20)
                XCTAssertEqual(previewText.style.lineLimit, 2, test.name)
                XCTAssertEqual(previewText.frame.width, baseWidth - test.previewReserve, test.name)
                XCTAssertEqual(titleText.style.lineLimit, 1, test.name)
                XCTAssertEqual(titleText.frame.width, baseWidth - 35 - 5 - test.titleReserve, test.name)
                XCTAssertEqual(frame(previewText, in: row).minX, inset, test.name)
                XCTAssertEqual(frame(date, in: row).maxX, width - 9, test.name)
                if let mark = test.mark {
                    let image = try XCTUnwrap(all.first { $0.style.image == mark }, test.name)
                    XCTAssertEqual(frame(image, in: row).maxX, width - test.markTrailing, test.name)
                }
                if fields["badge"] != nil {
                    let fill: ColorRef = .token(fields["badgeMuted"] == .bool(true) ? "chatBadgeMuted" : "chatBadge")
                    let badge = try XCTUnwrap(all.first { $0.style.background == fill && $0.style.borderWidth == 0 }, test.name)
                    XCTAssertEqual(frame(badge, in: row).maxX, width - 10, test.name)
                }
                if fields["miniApp"] == .bool(true) {
                    let button = try XCTUnwrap(all.first { $0.style.id == "mini-app-" + id }, test.name)
                    let trailing: CGFloat = fields["pinned"] == .bool(true) ? 35 : 10
                    XCTAssertEqual(frame(button, in: row).maxX, width - trailing, test.name)
                }
                if fields["monoforum"] != nil {
                    let holder = try XCTUnwrap(all.first { $0.style.id == "mono-forum-" + id }, test.name)
                    XCTAssertEqual(frame(holder, in: row).size, CGSize(width: 44, height: 17), test.name)
                    XCTAssertEqual(holder.style.accessibilityRole, "none")
                    XCTAssertNil(holder.style.onTap)
                    XCTAssertNil(holder.style.onMenu)
                }
            }
        }
    }

    func testFolderTagsShowUnderAOneLinePreview() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let tags: [Value] = [.record(["text": .string("WORK"), "spans": .list([]), "color": .string("#3e88f7"), "fill": .string("#3e88f71a")]),
                             .record(["text": .string("🚀 HOME"), "spans": .list([.record(["text": .string("🚀"), "emoji": .string("5368324170671202286")]), .record(["text": .string(" HOME")])]), "color": .string("#3e88f7"), "fill": .string("#3e88f71a")]),
                             .record(["text": .string("+2"), "spans": .list([]), "color": .string("#8e8e93"), "fill": .string("#8e8e931a")])]
        calls.update?(rows(rest: [chat("cp5.5.-1", title: "Eve", tags: tags), chat("cp6.6.-1", title: "Frank")]))
        let all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.text == "WORK" })
        XCTAssertTrue(all.contains { $0.style.text == "+2" })
        XCTAssertTrue(all.contains { element in
            (element.style.spans.asList ?? []).contains { span in
                if case let .record(fields) = span { return fields["emoji"] == .string("5368324170671202286") }
                return false
            }
        })
        XCTAssertTrue(all.contains { $0.style.background == .rgba(0x3e88f71a) || $0.style.text == "WORK" })
        XCTAssertTrue(runtime.handle("select", [.string("cp5.5.-1")]))
        XCTAssertTrue(elements(runtime).contains { $0.style.text == "WORK" && $0.style.background == .token("accentText") })

        let fixedColors: Value = .record(["text": .string("HOME"), "spans": .list([]), "color": .string("#3e88f7"),
                                         "fill": .string("#3e88f71a"), "invertOnSelection": .bool(false)])
        calls.update?(rows(rest: [chat("cp5.5.-1", title: "Eve", tags: [fixedColors])]))
        XCTAssertTrue(elements(runtime).contains {
            $0.style.text == "HOME" && $0.style.background == .rgba(0x3e88f71a) && $0.style.font.style == "chatListFolderTag"
        })
    }

    func testAvatarAndCounterMarks() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [
            chat("cp1.1.-1", title: "Voice", marks: ["call": .bool(true), "timer": .string("1d")]),
            chat("cp2.2.-1", title: "Paid", marks: ["star": .bool(true), "timer": .string("1w"), "poll": .bool(true), "assistant": .bool(true)]),
            chat("cp3.3.-1", title: "Child", ring: "chatlist-ring:1:1:0", storyTap: false, marks: ["community": .bool(true), "timer": .string("1d")]),
            chat("cp4.4.-1", title: "Plain", mention: true, marks: ["gram": .bool(true), "archived": .bool(true)]),
            chat("cp5.5.-1", title: "Live", ring: "chatlist-ring:1:1:0l", storyTap: true, marks: ["live": .bool(true), "liveTop": .double(52)]),
            chat("cp6.6.-1", title: "News", marks: ["monoforum": .record(["text": .string("ChatList.Monoforum.Holder"), "width": .double(44), "height": .double(17)])]),
            chat("compactCall", title: "Compact call", compact: true, marks: ["call": .bool(true)]),
            chat("unreadCompactCall", title: "Unread compact call", badge: "2", compact: true, marks: ["call": .bool(true)]),
        ]))
        var all = elements(runtime)
        let call = try XCTUnwrap(all.first { $0.style.image == "chatlist-call:normal" })
        XCTAssertEqual(call.style.value, 0)
        XCTAssertEqual(all.filter { $0.style.image == "chatlist-call:compact" }.count, 1)
        XCTAssertFalse(all.contains { $0.style.image.hasPrefix("chatlist-timer:cp1.1.-1") })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListStar" })
        XCTAssertTrue(all.contains { $0.kind == .image && $0.style.image == "chatlist-timer:cp2.2.-1:1w" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListPoll" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListAssistant" })
        XCTAssertTrue(all.contains { $0.kind == .image && $0.style.image == "icon.chatListCommunityDropdown" })
        XCTAssertFalse(all.contains { $0.style.image.hasPrefix("chatlist-timer:cp3.3.-1") })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListGram" })
        XCTAssertFalse(all.contains { $0.style.image.hasPrefix("icon.chatListMention") })
        XCTAssertFalse(all.contains { $0.style.image == "icon.chatListPinned" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListLive" })
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-ring:1:1:0l" })
        let holders = all.filter { $0.style.text == "Messages" || $0.style.text == "ChatList.Monoforum.Holder" }
        XCTAssertEqual(holders.count, 1)
        XCTAssertTrue(all.contains { $0.style.background == .token("chatHolderSelected") } == false)
        let live = try element(runtime, "avatar-cp5.5.-1")
        runtime.perform(action: try XCTUnwrap(live.style.onTap), on: live)
        XCTAssertEqual(calls.stories, [.string("cp5.5.-1")])
        calls.stories = []

        let community = try element(runtime, "avatar-cp3.3.-1")
        runtime.perform(action: try XCTUnwrap(community.style.onTap), on: community)
        XCTAssertEqual(calls.communities, [.string("cp3.3.-1")])
        let dropdown = try element(runtime, "community-cp3.3.-1")
        XCTAssertEqual(dropdown.style.width, 20)
        XCTAssertEqual(dropdown.style.height, 20)
        runtime.perform(action: try XCTUnwrap(dropdown.style.onTap), on: dropdown)
        XCTAssertEqual(calls.communities, Array(repeating: .string("cp3.3.-1"), count: 2))
        XCTAssertTrue(calls.stories.isEmpty)
        XCTAssertTrue(calls.opened.isEmpty)

        XCTAssertTrue(runtime.handle("select", [.string("cp1.1.-1")]))
        all = elements(runtime)
        let selectedCall = try XCTUnwrap(all.first { $0.style.image == "chatlist-call:normal" })
        XCTAssertTrue(selectedCall === call)
        XCTAssertEqual(selectedCall.style.value, 1)
        XCTAssertTrue(runtime.handle("select", [.string("cp2.2.-1")]))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListStarActive" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListPollActive" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListAssistantActive" })

        calls.update?(rows(rest: [chat("cp4.4.-1", title: "Archived", mention: true, marks: ["archived": .bool(true), "poll": .bool(true)])]))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListMentionArchived" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListPollArchived" })
    }

    func testOneChatChangeReevaluatesAtMostFourRows() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let layout = LayoutEngine(measurer: FixedMeasurer())
        let head = [archive(collapsed: false)]
        let pinned = (0..<3).map { chat("pp\($0).\($0).-1", title: "Pinned \($0)", pinned: true) }
        var rest = (0..<400).map { chat("cp\($0).\($0).-1", title: "Chat \($0)") }
        func push() {
            calls.update?(rows(head: head, pinned: pinned, rest: rest))
            _ = runtime.flush()
            layout.layout(runtime.root, in: CGSize(width: 400, height: 900))
        }
        push()
        let list = try XCTUnwrap(runtime.lazyForEaches.first { $0.rowCount == 400 })
        for i in 0..<150 { _ = runtime.realize(list, row: i) }
        _ = runtime.flush()
        layout.layout(runtime.root, in: CGSize(width: 400, height: 900))
        XCTAssertTrue(list.offsetsValid)
        func touched(_ change: () -> Void) -> Int {
            let before = runtime.stats.rowUpdates
            change()
            push()
            return runtime.stats.rowUpdates - before
        }
        let badge = touched { rest[40] = chat("cp40.40.-1", title: "Chat 40", badge: "5") }
        XCTAssertGreaterThan(badge, 0)
        XCTAssertLessThanOrEqual(badge, 4)
        XCTAssertLessThanOrEqual(touched { rest.insert(rest.remove(at: 80), at: 0) }, 4)
        XCTAssertLessThanOrEqual(touched { rest.remove(at: 10) }, 4)
        XCTAssertLessThanOrEqual(touched { rest.insert(chat("cn.1.-1", title: "New"), at: 5) }, 4)
        XCTAssertEqual(list.rowCount, 400)
        XCTAssertTrue(list.offsetsValid)
        XCTAssertEqual(list.lazyRows?[0]?.key, .string("cp80.80.-1"))
    }

    func testDividerAboveALitRowHides() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(pinned: [chat("cp1.1.-1", title: "Alice", pinned: true), chat("cp2.2.-1", title: "Bob", pinned: true)],
                           rest: [chat("cp3.3.-1", title: "Carol"), chat("cp4.4.-1", title: "Dan"), chat("cp5.5.-1", title: "Eve")]))
        func dividers() -> Int { elements(runtime).filter { $0.kind == .divider }.count }
        XCTAssertEqual(dividers(), 5)
        XCTAssertTrue(runtime.handle("select", [.string("cp4.4.-1")]))
        XCTAssertEqual(dividers(), 3)
        XCTAssertTrue(runtime.handle("select", [.string("cp3.3.-1")]))
        XCTAssertEqual(dividers(), 3)
        XCTAssertTrue(runtime.handle("select", [.string("")]))
        XCTAssertTrue(runtime.handle("highlight", [.string("cp5.5.-1")]))
        XCTAssertEqual(dividers(), 3)
        XCTAssertTrue(runtime.handle("highlight", [.string("")]))
        let eve = try element(runtime, "cp5.5.-1")
        runtime.perform(action: try XCTUnwrap(eve.style.onDropHover), on: eve, arguments: [.bool(true)])
        XCTAssertEqual(dividers(), 3)
        runtime.perform(action: try XCTUnwrap(try element(runtime, "cp5.5.-1").style.onDropHover), on: try element(runtime, "cp5.5.-1"), arguments: [.bool(false)])
        XCTAssertEqual(dividers(), 5)
        XCTAssertTrue(runtime.handle("select", [.string("cp2.2.-1")]))
        XCTAssertEqual(dividers(), 3)
        XCTAssertTrue(elements(runtime).contains { $0.style.foreground == .token("listSelectionText") && $0.style.text == "Bob" })
    }

    func testSenderLineCarriesTheAuthorAvatarAndTheTopic() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let sender: [Value] = [.record(["text": .string("🤡"), "emoji": .string("avatar.42")]), .record(["text": .string(" ")]), .record(["text": .string("Dan")])]
        calls.update?(rows(rest: [
            chat("cp1.1.-1", title: "Team", marks: ["sender": .list(sender)]),
            chat("cp2.2.-1", title: "Forum", marks: ["sender": .list(sender), "topic": .string("Design"), "senderMax": .double(120), "topicMax": .double(160), "forum": .bool(true)]),
            chat("cp3.3.-1", title: "Community", marks: ["sender": .list(sender), "topic": .string("Off-topic"), "senderMax": .double(120), "topicMax": .double(160), "stack": .bool(true)]),
        ]))
        var all = elements(runtime)
        let avatars = all.filter { element in
            (element.style.spans.asList ?? []).contains { span in
                if case let .record(fields) = span { return fields["emoji"] == .string("avatar.42") }
                return false
            }
        }
        XCTAssertEqual(avatars.count, 3)
        XCTAssertTrue(all.contains { $0.style.text == "Design" })
        XCTAssertTrue(all.contains { $0.style.text == "Off-topic" })
        XCTAssertEqual(all.filter { $0.style.image == "icon.chatListTopicArrow" }.count, 2)
        XCTAssertEqual(all.filter { $0.style.image == "chatlist-stack" }.count, 1)
        XCTAssertTrue(runtime.handle("select", [.string("cp3.3.-1")]))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListTopicArrowActive" })
        XCTAssertTrue(all.contains { $0.style.text == "Off-topic" && $0.style.foreground == .token("listSelectionGray") })
    }

    func testForumTopicsAreLoomTextAndTheForumIsNeverTheActiveSelection() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [
            chat("cf1.1.-1", title: "Forum", badge: "2", marks: ["topics": .bool(true), "forum": .bool(true), "chips": .list([.record(["text": .string("Design")])])]),
            chat("cp2.2.-1", title: "Bob"),
        ]))
        var all = elements(runtime)
        XCTAssertTrue(all.contains { $0.kind == .text && $0.style.spans.asList?.contains(.record(["text": .string("Design")])) == true })
        XCTAssertFalse(all.contains { $0.style.text == "Hello Forum" })
        XCTAssertTrue(runtime.handle("select", [.string("cf1.1.-1")]))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.background == .token("listSelection") })
        XCTAssertFalse(all.contains { $0.style.background == .token("separator") || $0.style.background == .token("highlight") })
        XCTAssertEqual(all.filter { $0.kind == .divider }.count, 1)
        XCTAssertTrue(all.contains { $0.kind == .text && $0.style.spans.asList?.contains(.record(["text": .string("Design")])) == true })
        XCTAssertTrue(all.contains { $0.style.text == "Forum" && $0.style.foreground == .token("text") })
        XCTAssertTrue(all.contains { $0.style.background == .token("chatBadge") })
        let row = try element(runtime, "cf1.1.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls.opened, [.string("cf1.1.-1")])
        XCTAssertTrue(runtime.handle("select", [.string("cp2.2.-1")]))
        XCTAssertEqual(elements(runtime).filter { $0.style.background == .token("listSelection") }.count, 1)
    }

    func testHiddenContentRowsShowAvatarsAtTheLeftEdge() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [
            chat("cp5.5.-1", title: "Eve", badge: "4", compact: true, marks: ["hidden": .bool(true)]),
            chat("cf6.6.-1", title: "Forum", compact: true, marks: ["hidden": .bool(true), "forum": .bool(true), "stack": .bool(false)]),
        ]))
        var all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.text == "Eve" || $0.style.text == "Forum" })
        XCTAssertTrue(all.contains { $0.style.image == "peer:cp5.5.-1" })
        XCTAssertTrue(all.contains { $0.style.text == "4" })
        XCTAssertEqual(all.filter { $0.kind == .divider }.count, 0)
        XCTAssertTrue(runtime.handle("select", [.string("cf6.6.-1")]))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.background == .token("listSelection") || $0.style.background == .token("separator") })
        XCTAssertFalse(all.contains { $0.style.background == .token("accent") })
        calls.update?(rows(rest: [
            chat("cp5.5.-1", title: "Eve", badge: "4", compact: true, marks: ["hidden": .bool(true)]),
            chat("cf6.6.-1", title: "Forum", compact: true, marks: ["hidden": .bool(true), "forum": .bool(true), "forumOpen": .bool(true)]),
        ]))
        XCTAssertEqual(elements(runtime).filter { $0.style.background == .token("accent") }.count, 1)
        let row = try element(runtime, "cp5.5.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls.opened, [.string("cp5.5.-1")])
    }

    func testDividersAboveAndBelowARevealedRowHide() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp3.3.-1", title: "Carol"), chat("cp4.4.-1", title: "Dan"), chat("cp5.5.-1", title: "Eve")]))
        func dividers() -> Int { elements(runtime).filter { $0.kind == .divider }.count }
        XCTAssertEqual(dividers(), 3)
        runtime.set("revealing", .string("cp4.4.-1"))
        XCTAssertEqual(dividers(), 1)
        runtime.set("revealing", .string(""))
        XCTAssertEqual(dividers(), 3)
    }

    func testTopicRowsDrawTheTopicIconAndTheClosedMark() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let topic: [String: Value] = ["topicIcon": .string(":0:7322096:0:Design review"), "inset": .double(50), "avatar": .string("")]
        calls.update?(rows(pinned: [
            chat("ct101.9.-1", title: "Design review", badge: "2", pinned: true, marks: topic),
            chat("ct102.9.-1", title: "Releases", pinned: true, marks: topic.merging(["canMove": .bool(false)]) { $1 }),
        ], rest: [
            chat("ct1.9.-1", title: "General", state: "icon.chatListRead", marks: topic.merging(["topicIcon": .string(":0:7322096:1:General")]) { $1 }),
            chat("ct103.9.-1", title: "Old news", muted: true, marks: topic.merging(["closed": .bool(true), "topicIcon": .string(":5368324170671202286:0:0:Old news")]) { $1 }),
        ]))
        var all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-topic:0:0:7322096:0:Design review" })
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-topic:0:0:7322096:1:General" })
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-topic:0:5368324170671202286:0:0:Old news" })
        XCTAssertFalse(all.contains { $0.style.image.hasPrefix("peer:") })
        XCTAssertEqual(all.filter { $0.style.image == "icon.chatListTopicClosed" }.count, 1)
        XCTAssertEqual(all.filter { $0.style.image == "icon.chatListRead" }.count, 1)
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListMuted" })
        XCTAssertTrue(all.contains { $0.style.text == "2" })
        XCTAssertEqual(all.filter { $0.style.moveDisabled }.compactMap { $0.style.id }, ["ct102.9.-1"])

        XCTAssertTrue(runtime.handle("select", [.string("ct103.9.-1")]))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-topic:1:5368324170671202286:0:0:Old news" })
        XCTAssertTrue(all.contains { $0.style.image == "icon.chatListTopicClosedActive" })
        XCTAssertEqual(all.filter { $0.style.background == .token("listSelection") }.count, 1)

        let row = try element(runtime, "ct1.9.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        XCTAssertEqual(calls.opened, [.string("ct1.9.-1")])
        XCTAssertEqual(calls.menus, [.string("ct1.9.-1")])
        let swiped = try XCTUnwrap(elements(runtime).first { $0.style.onReveal != nil && $0.style.id == "ct1.9.-1" })
        runtime.perform(action: try XCTUnwrap(swiped.style.onReveal), on: swiped, arguments: [.string("closeTopic")])
        XCTAssertEqual(calls.swipes, [.string("ct1.9.-1"), .string("closeTopic")])
    }

    func testHiddenRowsFadeTheirContentWithTheSwipe() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp5.5.-1", title: "Eve", badge: "4", compact: true, marks: ["hidden": .bool(true)])]))
        XCTAssertFalse(elements(runtime).contains { $0.style.text == "Eve" })
        runtime.set("hideProgress", .double(0.25))
        var all = elements(runtime)
        let title = try XCTUnwrap(all.first { $0.kind == .vstack && $0.children.contains { $0.children.contains { $0.style.text == "Eve" } } })
        XCTAssertEqual(title.style.opacity, 0.25, accuracy: 0.001)
        XCTAssertEqual(all.filter { $0.style.text == "4" }.count, 2)
        XCTAssertTrue(all.contains { $0.style.image == "peer:cp5.5.-1" })
        runtime.set("hideProgress", .double(-1))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.text == "Eve" })
        XCTAssertEqual(all.filter { $0.style.text == "4" }.count, 1)
    }

    func testForumChipsAreNativeTextWithOneBlockAroundTheUnreadTopic() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let block: [String: Value] = ["background": .string("#8e8e931a"), "block": .bool(true)]
        func span(_ text: String, _ extra: [String: Value] = [:]) -> Value { .record(["text": .string(text)].merging(extra) { $1 }) }
        let chips: Value = .list([span("🤡", block.merging(["emoji": .string("topic.ic")]) { $1 }), span(" Releases\n", block), span("Bob: ", block.merging(["color": .string("#000000ff")]) { $1 }), span("ship it", block)])
        calls.update?(rows(rest: [
            chat("cf1.1.-1", title: "Forum", marks: ["topics": .bool(true), "forum": .bool(true), "chips": chips, "chipsActive": .list([span("🤡", ["emoji": .string("topic.ic")]), span(" Releases\nBob: ship it")]), "chipsMoreX": .double(92), "chipsMoreY": .double(0), "chipsMoreWidth": .double(135), "chipsMore": .list([span("🤡", ["emoji": .string("topic.ic2")]), span("Random ")]), "chipsMoreActive": .list([span("Random ")]), "chipsBlock": .bool(true)]),
            chat("cf2.2.-1", title: "Quiet", marks: ["topics": .bool(true), "forum": .bool(true), "chips": .list([span(" Design\n"), span("Eve: hi")]), "chipsActive": .list([span(" Design\nEve: hi")]), "chipsMore": .list([]), "chipsMoreActive": .list([]), "chipsBlock": .bool(false)]),
        ]))
        var all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.image.hasPrefix("chatlist-topics:") })
        let main = try XCTUnwrap(all.first { $0.kind == .text && $0.style.spans == chips })
        XCTAssertNotNil(main.style.onTap)
        XCTAssertFalse(main.style.disabled)
        runtime.perform(action: try XCTUnwrap(main.style.onTap), on: main)
        XCTAssertEqual(calls.topics, [.string("cf1.1.-1")])
        let more = try XCTUnwrap(all.first { $0.kind == .text && LoomSpans.plainText($0.style.spans) == "🤡Random " })
        XCTAssertTrue(more.style.naturalTextAlignment)
        let quiet = try XCTUnwrap(all.first { $0.kind == .text && LoomSpans.plainText($0.style.spans) == " Design\nEve: hi" })
        XCTAssertTrue(quiet.style.disabled)
        XCTAssertTrue(LoomSpans.parse(chips).runs.allSatisfy { $0.block })

        XCTAssertTrue(runtime.handle("select", [.string("cf1.1.-1")]))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.kind == .text && $0.style.spans == chips })
        calls.update?(rows(rest: [
            chat("cf1.1.-1", title: "Tabs", marks: ["topics": .bool(true), "chips": chips, "chipsActive": .list([span("🤡", ["emoji": .string("topic.ic")]), span(" Releases\nBob: ship it")]), "chipsMore": .list([]), "chipsMoreActive": .list([]), "chipsBlock": .bool(true)]),
            chat("cf2.2.-1", title: "Quiet"),
        ]))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.kind == .text && $0.style.spans == chips })
        XCTAssertTrue(all.contains { $0.kind == .text && LoomSpans.plainText($0.style.spans) == "🤡 Releases\nBob: ship it" && $0.style.foreground == .token("listSelectionGray") })
        let row = try element(runtime, "cf2.2.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls.opened, [.string("cf2.2.-1")])
    }
    func testMeasuredTopicOwnsQuickOpenAndRowAccessibilityActions() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let id = "cf1.1.-1"
        let caption = "Design review, Eve: ready"
        let image = "chatlist-topic-block:theme:0,230,23;21,230,23"
        var marks: [String: Value] = [
            "topics": .bool(true), "forum": .bool(true), "community": .bool(true),
            "chips": .list([.record(["text": .string(caption)])]),
            "chipsActive": .list([.record(["text": .string(caption)])]),
            "chipsTop": .double(5), "chipsWidth": .double(223), "chipsBlock": .bool(true),
            "chipsBlockImage": .record([
                "label": .string(caption), "name": .string(image), "width": .double(230),
                "height": .double(44), "hitHeight": .double(51)
            ])
        ]
        calls.update?(rows(rest: [chat(id, title: "Forum", marks: marks)]))
        let preview = try element(runtime, "topic-preview-" + id)
        let row = try element(runtime, id)
        XCTAssertEqual(preview.style.pressScale, 1.03)
        XCTAssertNotNil(preview.style.onLongPress)
        XCTAssertTrue(elements(runtime).contains { $0.style.image == image })
        XCTAssertEqual(row.style.accessibilityActions, [caption, "VoiceOver.ChatList.OpenCommunity"])
        runtime.perform(action: try XCTUnwrap(preview.style.onTap), on: preview)
        runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityAction), on: row, arguments: [.int(0)])
        runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityAction), on: row, arguments: [.int(1)])
        XCTAssertEqual(calls.topics, [.string(id), .string(id)])
        XCTAssertEqual(calls.communities, [.string(id)])
        XCTAssertTrue(calls.opened.isEmpty)

        XCTAssertTrue(runtime.handle("select", [.string(id)]))
        XCTAssertFalse(elements(runtime).contains { $0.style.image == image })
        marks["forumOpen"] = .bool(true)
        calls.update?(rows(rest: [chat(id, title: "Forum", marks: marks)]))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == image })

        marks["chipsBlock"] = .bool(false)
        marks["chipsBlockImage"] = nil
        calls.update?(rows(rest: [chat(id, title: "Forum", marks: marks)]))
        let passiveCaption = try XCTUnwrap(elements(runtime).first {
            $0.kind == .text && LoomSpans.plainText($0.style.spans) == caption
        })
        XCTAssertNil(passiveCaption.style.onTap)
        let passiveRow = try element(runtime, id)
        XCTAssertEqual(passiveRow.style.accessibilityActions, ["VoiceOver.ChatList.OpenCommunity"])
        runtime.perform(action: try XCTUnwrap(passiveRow.style.onTap), on: passiveRow)
        XCTAssertEqual(calls.opened, [.string(id)])
    }

    func testRowsThatCantBeDraggedOpenOnMouseDown() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(pinned: [
            chat("cp1.1.-1", title: "Alice", pinned: true),
            chat("ct9.9.-1", title: "Locked", pinned: true, marks: ["canMove": .bool(false)]),
        ], rest: [chat("cp2.2.-1", title: "Bob")]))
        XCTAssertFalse(try element(runtime, "cp1.1.-1").style.tapOnPress)
        XCTAssertTrue(try element(runtime, "ct9.9.-1").style.tapOnPress)
        let bob = try element(runtime, "cp2.2.-1")
        XCTAssertTrue(bob.style.tapOnPress)
        runtime.perform(action: try XCTUnwrap(bob.style.onTap), on: bob)
        XCTAssertEqual(calls.opened, [.string("cp2.2.-1")])
    }
    func testPressingARowLeavesItsLookAlone() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(head: [archive(collapsed: false)], pinned: [chat("cp1.1.-1", title: "Alice", pinned: true)], rest: [chat("cp2.2.-1", title: "Bob")]))
        for id in ["cp1.1.-1", "cp2.2.-1", "g1"] {
            let row = try element(runtime, id)
            XCTAssertEqual(row.style.pressOpacity, 1, id)
            XCTAssertEqual(row.style.pressScale, 1, id)
            XCTAssertNil(row.style.pressColor, id)
            XCTAssertNil(row.style.hoverColor, id)
        }
    }
    func testSidebarRowStyleAppliesToSelectionContentAndDivider() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("a", title: "Alice"), chat("b", title: "Bob")]))
        runtime.set("selectionRadius", 9)
        runtime.set("selectionInsetVertical", 5)
        runtime.set("selectionInsetLeading", 7)
        runtime.set("selectionInsetTrailing", 11)
        runtime.set("rowPaddingTop", 6)
        runtime.set("rowPaddingTrailing", 12)
        runtime.set("separatorTrailing", 17)
        XCTAssertTrue(runtime.handle("select", ["a"]))
        let all = elements(runtime)
        let plate = try XCTUnwrap(all.first { $0.style.background == .token("listSelection") })
        XCTAssertEqual(plate.style.corners, .record(["all": 9, "curve": "continuous"]))
        XCTAssertEqual(plate.style.height, 60)
        XCTAssertEqual(plate.style.margin, Insets(top: 5, leading: 7, trailing: 11))
        XCTAssertTrue(all.contains { $0.style.padding.top == 6 && $0.style.padding.trailing == 12 })
        XCTAssertTrue(all.contains { $0.style.padding.trailing == 17 })
    }

    func testKeyboardHighlightUsesTheHostsLegacyColour() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp2.2.-1", title: "Bob"), chat("cp3.3.-1", title: "Carol")]))
        runtime.set("litFill", .string("#e4e4e7"))
        XCTAssertTrue(runtime.handle("highlight", [.string("cp2.2.-1")]))
        var all = elements(runtime)
        XCTAssertEqual(all.filter { $0.style.background == ColorRef(.string("#e4e4e7")) }.count, 1)
        XCTAssertFalse(all.contains { $0.style.background == .token("highlight") })
        XCTAssertTrue(runtime.handle("select", [.string("cp3.3.-1")]))
        all = elements(runtime)
        XCTAssertEqual(all.filter { $0.style.background == .token("listSelection") }.count, 1)
        XCTAssertEqual(all.filter { $0.style.background == ColorRef(.string("#e4e4e7")) }.count, 1)
    }

    func testTopicRowsInTheShortSidebarHiddenAndCompactLayouts() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let topic: [String: Value] = ["topicIcon": .string(":0:7322096:0:Design review"), "avatar": .string("")]
        calls.update?(rows(rest: [chat("ct101.9.-1", title: "Design review", badge: "2", marks: topic.merging(["inset": .double(35), "iconSize": .double(16), "iconY": .double(12)]) { $1 })]))
        var all = elements(runtime)
        var icon = try XCTUnwrap(all.first { $0.style.image == "chatlist-topic:0:0:7322096:0:Design review" })
        XCTAssertEqual(icon.style.width, 16)
        XCTAssertEqual(icon.style.margin?.leading, 12)
        XCTAssertEqual(icon.style.margin?.top, 12)
        let content = try XCTUnwrap(all.first { $0.kind == .vstack && $0.children.contains { $0.children.contains { $0.style.text == "Design review" } } })
        XCTAssertEqual(content.style.padding.leading, 35)

        calls.update?(rows(rest: [chat("ct101.9.-1", title: "Design review", badge: "2", compact: true, marks: topic.merging(["hidden": .bool(true), "inset": .double(50)]) { $1 })]))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.text == "Design review" })
        icon = try XCTUnwrap(all.first { $0.style.image == "chatlist-topic:0:0:7322096:0:Design review" })
        XCTAssertEqual(icon.style.width, 30)
        XCTAssertEqual(icon.style.margin?.leading, 20)
        XCTAssertEqual(icon.style.margin?.top, 20)
        XCTAssertEqual(all.filter { $0.style.text == "2" }.count, 1)
        XCTAssertTrue(runtime.handle("select", [.string("ct101.9.-1")]))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "chatlist-topic:1:0:7322096:0:Design review" })
        XCTAssertEqual(all.filter { $0.style.background == .token("listSelection") }.count, 1)

        runtime.set("hideProgress", .double(0.5))
        all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.text == "Design review" })
        icon = try XCTUnwrap(all.first { $0.style.image.hasPrefix("chatlist-topic:") })
        XCTAssertEqual(icon.style.margin?.leading, 20)
        XCTAssertEqual(icon.style.margin?.top, 20)
        XCTAssertEqual(all.filter { $0.style.image.hasPrefix("chatlist-topic:") }.count, 1)
        runtime.set("hideProgress", .double(-1))

        calls.update?(rows(rest: [chat("ct101.9.-1", title: "Design review", badge: "2", compact: true, marks: topic)]))
        all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.text == "Design review" })
        XCTAssertEqual(all.filter { $0.style.image.hasPrefix("chatlist-topic:") }.count, 1)
        let row = try element(runtime, "ct101.9.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(calls.opened, [.string("ct101.9.-1")])
    }

    func testRowsFadeTheirContentInWhenTheForumClosesWithoutASwipe() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        calls.update?(rows(rest: [chat("cp5.5.-1", title: "Eve", badge: "4")]))
        runtime.set("hideFlip", .bool(true))
        runtime.set("hideProgress", .double(0))
        var all = elements(runtime)
        let title = try XCTUnwrap(all.first { $0.kind == .vstack && $0.children.contains { $0.children.contains { $0.style.text == "Eve" } } })
        XCTAssertEqual(title.style.opacity, 0, accuracy: 0.001)
        XCTAssertEqual(all.filter { $0.style.text == "4" }.count, 2)
        runtime.set("hideAnimated", .bool(true))
        runtime.set("hideProgress", .double(1))
        all = elements(runtime)
        let shown = try XCTUnwrap(all.first { $0.kind == .vstack && $0.children.contains { $0.children.contains { $0.style.text == "Eve" } } })
        XCTAssertEqual(shown.style.opacity, 1, accuracy: 0.001)
        runtime.set("hideFlip", .bool(false))
        runtime.set("hideProgress", .double(-1))
        all = elements(runtime)
        XCTAssertEqual(all.filter { $0.style.text == "4" }.count, 1)
    }

    func testOpeningAndClosingAForumKeepsTheRowsAndTheirAvatars() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let ids = ["cp5.5.-1", "cp6.6.-1", "cp7.7.-1"]
        func feed(hidden: Bool) {
            calls.update?(rows(pinned: [chat(ids[0], title: "Eve", badge: "4", pinned: true, compact: hidden, marks: ["hidden": .bool(hidden)])],
                               rest: [chat(ids[1], title: "Frank", compact: hidden, marks: ["hidden": .bool(hidden), "online": .bool(true)]),
                                      chat(ids[2], title: "Grace", badge: "2", muted: true, compact: hidden, marks: ["hidden": .bool(hidden), "timer": .string("1d")])]))
        }
        func snapshot() -> (rows: [ObjectIdentifier], avatars: [ObjectIdentifier], inserted: Int) {
            let all = elements(runtime)
            let rows = ids.compactMap { id in all.first { $0.style.id == id }.map(ObjectIdentifier.init) }
            let avatars = ids.compactMap { id in all.first { $0.style.image == "peer:" + id }.map(ObjectIdentifier.init) }
            let inserted = all.filter { $0.dirty.contains(.inserted) }.count + runtime.lazyForEaches.filter { $0.insertedSpan != nil }.count
            all.forEach { runtime.clearDirty($0) }
            return (rows, avatars, inserted)
        }
        func settle(_ collapse: Bool) -> [(rows: [ObjectIdentifier], avatars: [ObjectIdentifier], inserted: Int)] {
            runtime.set("hideAnimated", .bool(false))
            runtime.set("hideFlip", .bool(!collapse))
            runtime.set("hideProgress", .double(collapse ? 1 : 0))
            feed(hidden: collapse)
            let first = snapshot()
            runtime.set("hideAnimated", .bool(true))
            runtime.set("hideProgress", .double(collapse ? 0 : 1))
            let middle = snapshot()
            runtime.set("hideAnimated", .bool(false))
            runtime.set("hideFlip", .bool(false))
            runtime.set("hideProgress", .double(-1))
            return [first, middle, snapshot()]
        }
        feed(hidden: false)
        let start = snapshot()
        XCTAssertEqual(start.rows.count, 3)
        XCTAssertEqual(start.avatars.count, 3)
        for step in settle(true) + settle(false) + settle(true) {
            XCTAssertEqual(step.rows, start.rows)
            XCTAssertEqual(step.avatars, start.avatars)
            XCTAssertEqual(step.inserted, 0)
        }
        let hidden = elements(runtime)
        XCTAssertFalse(hidden.contains { $0.style.text == "Eve" })
        XCTAssertEqual(hidden.filter { $0.style.text == "4" }.count, 1)
        XCTAssertTrue(hidden.contains { $0.style.image == "icon.chatListOnline" })
        XCTAssertFalse(hidden.contains { $0.style.image.hasPrefix("chatlist-timer:") })
    }

    func testChipsShowTheThreadPeersAvatar() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        func span(_ text: String, _ extra: [String: Value] = [:]) -> Value { .record(["text": .string(text)].merging(extra) { $1 }) }
        let chips: Value = .list([span("🤡", ["emoji": .string("avatar.77")]), span("  Eve\n"), span("Eve: hi")])
        let more: Value = .list([span("🤡", ["emoji": .string("avatar.5.78")]), span("Bob ")])
        calls.update?(rows(rest: [chat("cm1.1.-1", title: "News", marks: ["topics": .bool(true), "chips": chips, "chipsActive": chips, "chipsMoreX": .double(65), "chipsMoreY": .double(0), "chipsMoreWidth": .double(150), "chipsMore": more, "chipsMoreActive": more, "chipsBlock": .bool(false)])]))
        let all = elements(runtime)
        XCTAssertFalse(all.contains { $0.style.image.hasPrefix("chatlist-topics:") })
        let main = try XCTUnwrap(all.first { $0.kind == .text && $0.style.spans == chips })
        XCTAssertTrue(main.style.disabled)
        XCTAssertTrue(all.contains { $0.kind == .text && $0.style.spans == more })
        XCTAssertFalse(LoomSpans.parse(chips).runs.contains { $0.block })
    }
    func testSavedMessagesRowsDrawMyNotesAndTheHiddenAuthor() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let none: [String: Value] = ["swipeLeading": .list([]), "swipeTrailing": .list([])]
        calls.update?(rows(rest: [
            chat("cp1.1.-1", title: "My Notes", marks: none.merging(["avatar": .string("chatList:myNotes")]) { $1 }),
            chat("cp2666000.2666000.-1", title: "Author Hidden", marks: none.merging(["avatar": .string("chatList:hiddenAuthor")]) { $1 }),
            chat("cp3.3.-1", title: "Carol", marks: none),
        ]))
        let all = elements(runtime)
        XCTAssertTrue(all.contains { $0.style.image == "chatList:myNotes" })
        XCTAssertTrue(all.contains { $0.style.image == "chatList:hiddenAuthor" })
        XCTAssertTrue(all.contains { $0.style.image == "peer:cp3.3.-1" })
        XCTAssertFalse(all.contains { $0.style.image.hasPrefix("chatlist-legacy:") })
        let row = try element(runtime, "cp2666000.2666000.-1")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        XCTAssertEqual(calls.opened, [.string("cp2666000.2666000.-1")])
        XCTAssertEqual(calls.menus, [.string("cp2666000.2666000.-1")])
    }

    func testSyntheticRowsDrawTheAssistantCardAndShortRowsKeepTheTitleGap() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let fixed: [String: Value] = ["swipeLeading": .list([]), "swipeTrailing": .list([]), "canMove": .bool(false)]
        calls.update?(rows(head: [
            chat("aiAssistant", title: "Assistant", badge: "2", pinned: true, marks: fixed.merging(["card": .bool(true)]) { $1 }),
            chat("aiChat.1", title: "Trip planning", pinned: true, marks: fixed),
        ], rest: [chat("cp2.2.-1", title: "Bob", marks: ["titleGap": .double(20)])]))
        var all = elements(runtime)
        let cardFill = ColorRef(.string("card@0.4"))
        XCTAssertEqual(cardFill, .alpha(.token("card"), 0.4))
        let card = try XCTUnwrap(all.first { $0.style.background == cardFill })
        XCTAssertEqual(card.style.borderColor, .token("separator"))
        XCTAssertEqual(card.style.borderWidth, 1)
        XCTAssertEqual(card.style.height, 66)
        XCTAssertEqual(card.style.margin?.leading, 5)
        XCTAssertEqual(card.style.margin?.top, 2)
        XCTAssertEqual(card.style.margin?.trailing, 5)
        XCTAssertEqual(all.filter { $0.style.background == cardFill }.count, 1)
        XCTAssertTrue(all.contains { $0.style.text == "Trip planning" })
        XCTAssertEqual(all.filter { $0.style.image == "icon.chatListPinned" }.count, 1)
        for id in ["aiAssistant", "aiChat.1"] {
            let row = try element(runtime, id)
            guard case let .record(reveal) = row.style.reveal else { return XCTFail(id) }
            XCTAssertEqual(reveal["leading"], .list([]))
            XCTAssertEqual(reveal["trailing"], .list([]))
        }

        let assistant = try element(runtime, "aiAssistant")
        runtime.perform(action: try XCTUnwrap(assistant.style.onTap), on: assistant)
        let aiChat = try element(runtime, "aiChat.1")
        runtime.perform(action: try XCTUnwrap(aiChat.style.onMenu), on: aiChat)
        XCTAssertEqual(calls.opened, [.string("aiAssistant")])
        XCTAssertEqual(calls.menus, [.string("aiChat.1")])
        XCTAssertTrue(runtime.handle("reorder", [.int(0), .int(1)]))
        XCTAssertTrue(calls.reorders.isEmpty)

        let gaps = all.filter { $0.kind == .spacer && $0.style.width == 23 }
        XCTAssertEqual(gaps.count, 1)
        calls.update?(rows(rest: [chat("cp2.2.-1", title: "Bob")]))
        all = elements(runtime)
        XCTAssertTrue(all.filter { $0.kind == .spacer && $0.style.width == 23 }.isEmpty)
        XCTAssertFalse(all.contains { $0.style.background == cardFill })
    }

    func testSelectingRowPreservesEmojiStatusMediaKeyAndTogglesValue() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let row = chat("cp2.2.-1", title: "Alice", marks: ["status": .string("peerStatus:42"), "statusWidth": .int(16)])
        calls.update?(rows(rest: [row]))
        let before = try XCTUnwrap(elements(runtime).first { $0.kind == .media && $0.style.image == "peerStatus:42" })
        XCTAssertEqual(before.style.value, 0)

        XCTAssertTrue(runtime.handle("select", [.string("cp2.2.-1")]))
        let after = try XCTUnwrap(elements(runtime).first { $0.kind == .media && $0.style.image == "peerStatus:42" })
        XCTAssertEqual(after.style.value, 1)
        XCTAssertTrue(elements(runtime).filter { $0.kind == .media && $0.style.image == "peerStatus:42:selected" }.isEmpty)
    }
}
