import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class PeerMediaPageFlowTests: XCTestCase {
    static let legacyBehaviors = [
        "1. Tabs are the PeerMediaCollectionMode raw values that exist (peerMediaAvailableTabs: members, stories, saved messages, media, saved, files, links, music, voice, GIFs, polls, common groups, similar channels and bots, gifts; the profile main tab first); nothing is shown until the tab data has loaded",
        "2. Tab titles follow PeerMediaCollectionMode.title(peer): the Stories tab reads Preview for a bot, Posts for a channel, Stories otherwise",
        "3. The page opens on the mode it was pushed with when that tab exists (legacy initialMode / pendingInitialMode), else on the first tab; a later tab list that now contains the initial mode switches to it until the user picks a tab",
        "4. Clicking or swiping a tab tells the library which mode is shown (legacy modeValue) and keeps that tab when the list changes. A vanished tab uses the legacy tabsOrder fallback. When the last tab disappears the hosted sections are cleared",
        "5. A peer with no media tabs shows the empty state, and the page becomes ready once the tab data loads (legacy ready = peer + tabs hasLoaded)",
        "6. Search follows the shown tab (photos, GIFs, files, links, music, voice, saved messages; on Members the button opens the member picker and pushes the picked profile, legacy searchGroupUsers): the bar search button and Cmd+F toggle it (PeerMediaSearchable.toggleSearch), the tab's search state opens and closes the search band, typing searches the tab, and closing the band closes the tab's search; tabs without search hide the button",
        "7. Selection (legacy More menu, Edit and MessageActionsPanelView): the More bar button opens on mouse down the shown page's menu items or Edit, which starts the ChatInteraction selection; Escape toggles it; while selecting the bar shows Done in place of More (search stays), the pages shrink by 70 pt (legacy contentHeight) and the 40 pt panel 14 pt above the bottom (meta sectionsBottom) shows delete, the selected count in a glass pill and forward; the three glasses sit in one glass group (legacy GlassEffectContainer, spacing 0) with a standalone tint of card@0.4 (legacy colors.background at 0.4), the delete and forward icons dim to 0.3 when not allowed while their glass stays opaque (legacy ghost alpha has no effect inside the container), delete is disabled then, forward stays tappable with a selection so it can show the restriction toast",
        "8. E-200 sections host the page controllers and their ChatInteraction. Standalone media, My Stories and the profile block always route through PeerMediaLoomLibrary",
        "9. Escape (legacy escapeKeyAction): with the tab's search open it closes the search first; otherwise it ends selecting; otherwise the key passes on (the page pops)",
        "10. The selection panel (legacy changeState(selectState:)) shows while selecting on every tab but Members and Stories: there the bar still shows Done, but no panel and no 70 pt inset; on Members, Edit switches the member rows to editing (legacy editing promise after scrolling the page to the top) and on Stories it toggles the story selection (legacy stories.toggleSelection)",
        "11. Appearing applies the screen-capture exclusion for secret and copy-protected chats (legacy didMoveToWindow / viewWillAppear updateCaptureExclusion), and disappearing closes the shown tab's search (legacy viewDidDisappear setSearchValue(.None) / savedEditSearch)",
        "12. The Swift decisions are shared pure functions covered by PeerMediaLoomRulesTests in PeerInfoUITests: which tabs search (peerMediaSearchKind, incl. the Saved tab through savedToggleSearch/savedEditSearch), delete/forward allowed only when every selected message allows it (peerMediaBasicActions, legacy notify canDeleteMessage/canForwardMessage), Set as main (peerMediaMainTab: not the first tab, own profile or canEditGroupInfo), the 3 s initial tab (peerMediaInitialTab) and the counter subtitle (peerMediaCounterText)",
        "13. The Loom environment builds the in-profile block. Own-peer profiles without a thread can show archived stories and omit the Saved Messages peers list. Availability and order use the shared tab signals. Set as main checks the tab and permissions, then starts the server call independently of the view lifetime. Tests cover archive eligibility, rendered tabs, and Set as main eligibility. not asserted: controller construction, live tab signals, and dispatch of the server call require an account",
        "14. Tabs publish collections and loaded separately from readiness, which waits for the first peer view and selected child data when a child exists, and can emit false while unloaded. A loaded empty pane disappears without an empty illustration. Reorders keep the chosen tab. A removed tab falls back in legacy order. setMode uses the available request or a fallback and keeps missing requests pending. Reselect arguments distinguish a tab click from setMode. not asserted: live peer/child signal bindings, native section changes, empty-row detachment, and outer-table pinning require the profile view",
        "15. Profile chrome uses the profile card width, clear background, tinted tabs and stacked buttons; the bar keeps the profile tint when More and Done replace each other. The tabs show up to three gifts and the profile palette reaches child pages, including regular and archived stories and gifts. The selection panel uses the media row background at 0.4 for all three glasses and recolours the delete and forward glyphs with the surface foreground, including when dimmed. The count uses the foreground, or secondary ink when empty or when both actions are unavailable. Standalone and plain profiles use the registered theme icons, and clearing the palette restores them. Tests cover the More and Done specs, plus the panel glass, count, icon tint and opacity. Native geometry, gift icons, and child palette rendering require AppKit. Engine gap: the search band card fill, separator and media ink",
        "16. The profile owns the row view frame, alpha and visibility; the block supplies a weak accessibility parent and group role. Attaching to a window applies capture exclusion for secret and copy-protected peers even before pinning; protection changes and window detach update the registration. Pinning enters the page lifecycle and swaps the navigation bars. Unpinning resets attached page offsets, closes search, removes the Tab handler and restores the bars. Plain Tab skips lower-priority section handlers and reaches the search field when open. Modified Tab passes to shortcut handlers. Tests cover Loom appearance and disappearance events and the Tab rule. not asserted: window capture, accessibility, navigation, Tab dispatch and cleanup, offset reset, and closing the live search require native views and account context",
        "17. The pinned header uses the displayed page counter with the tab id and index. Members uses peer status with the exact or recent online count. Subtitle changes notify the profile while pinned. Tests cover the subtitle source, localized counters and online-count threshold. not asserted: live status/counter results, tab id and index publication, and native header notification require the profile and account",
        "18. The shown section supplies the active table; adding the callback reports the current table immediately. Page switches report animation and whether the previous tab remains. Header overflow adjusts the inset and rounded mask of all attached pages, including swipe neighbors, and keeps their table backgrounds clear. Search, selection and a zoomed media grid keep the tab strip pinned. Tests cover callback flags and when the block can hide. not asserted: table identity, callback attachment, neighbor layout, and scrolling/masks require native page views",
        "19. Story and eligible gift album requests reach the child even before it is shown. A story album selection in the page asks the outer table to pin. Escape clears message selection, delegates to a shown story page, or passes. Analytics inheritance updates interactions and existing and future children and preserves exclusion. Tests cover gift eligibility and Escape routing. not asserted: album callbacks, actual selection mutation and story Escape result, and analytics scope propagation require the child controllers and account",
        "20. Construction forwards the embedded flag and profile theme to photos, GIFs, stories, saved messages, gifts, polls and recommendations, and prepares palette-sensitive legacy pages on main. The profile preserves More, search and edit routes. Tests cover dispatch from the Loom bar, search, and selection. not asserted: child construction flags and transition queues, native menu contents, member picker navigation, and child edit or search results require the account or native controllers",
        "21. My Stories opens from the Stories hook on the root navigation stack through PeerMediaLoomLibrary.pushMyStories: reuse the currently shown My Stories page or push a new one for the account peer. Read the reuse marker only for the shared media screen and matching account",
        "22. My Stories always starts on the non-archived Stories section, including with zero stories. The story controller supplies readiness and the story empty state. There are no Saved, Members, gifts, archive or other tabs, no tab strip, no message selection panel and no search. Cmd+F is consumed without opening search. Plain Tab is consumed in My Stories and on the standalone shared media page when search is closed. When standalone search is open, plain Tab reaches the focused search field and keeps the selected section. Ctrl+Tab and Ctrl+Shift+Tab pass to the chat shortcut handlers in either search state; Shift, Option and Command Tab behave like a plain Tab (legacy consumed them at .low)",
        "23. My Stories has the localized My Stories title, the real navigation bar and the list background. Its subtitle follows the total count from the main story list, uses the lowercase archive story count string when positive, and clears at zero",
        "24. More opens on mouse down and shows the story page's profile items (Edit and Add Folder when eligible), then a separator and Archive. Edit enters the story page's own selection and Archive pushes the existing standalone archive controller",
        "25. The story grid owns selection, including entry from a story's context menu and exits after story operations. Its onSelectionChanged swaps More and Done, without starting message selection or scrolling to the top. Clicking Done ends story selection. Right-click and long press on Done open the same stories menu as More, including after the buttons are rebuilt. Escape delegates to the child and passes through when idle",
        "26. The same child, account, navigation and story contexts preserve story and album opening, pagination, empty state, selection, and eligibility checks for folder, pin, profile and delete actions. The child still owns their validation, prompts, cancellable requests, errors and results. StoryMediaFlowTests covers dispatch and UI through testGridClicksOpenOrToggle, testGridEmptyStates, testAlbumClicksSelectOrCreate, testAlbumMenuListsTheLegacyItems, testAlbumMenuNeedsAnAlbumAndAccess, testAlbumDeleteAsksFirst, testAlbumNamePrompt, testAlbumNamePromptCancel, testPanelButtonsRunTheLegacyActions, testStoryMenuItems, testStoryMenuVariants, testStoryMenuPicksRunTheLegacyActions and testSourcesDisposeWithTheScreen",
        "27. Profile readiness uses the initial requested page or first tab before any mode is shown, then uses the current or pending mode with the legacy fallback. A swipe with the same applied tab IDs clears a pending mode. Section changes during a tab list update preserve it. PeerMediaLoomRulesTests covers the readiness modes and the section ID comparison",
        "28. An available Gifts tab stays selectable for a bot or its linked channel. Without an eligible gifts controller the page is an empty ViewController. Only eligible gift album requests create the gifts controller and reach its album handler. The flow test covers tab selection and PeerMediaLoomRulesTests covers the eligible page, the ready placeholder and album eligibility. Dispatch to the live album handler requires the account and child controller",
        "29. Profile page preparation applies to the shown page and any attached swipe neighbors. PeerMediaLoomRulesTests covers the attached page roots. The More and Done flow test covers button replacement. Native inset and mask layout, tint and restyle frequency require the profile view",
        "30. On initial show, tab change or a changed tab list, prepare only the immediate available neighbors in tab order, including Members and Stories when present. Wait for the shown page's readiness and load the cached neighbors asynchronously in the sections frame without attaching them, changing selection or adding navigation or server mutations. My Stories has no neighbors. PeerMediaLoomRulesTests drives the library's preparation with a controller factory and asserts readiness, view loading, cache reuse and cancellation",
        "31. The profile selection panel takes the bottom 54 pt of the block like the standalone one (legacy: a 52 pt MessageActionsPanelView at h - 54 in both modes, the same pixels), and keeps the 40 pt glasses 14 pt above the bottom. Pages shrink by 70 pt while it is shown. More, Done, Escape, the count, permissions, action dispatch, and the Members and Stories exceptions work as on the standalone page. Existing ChatInteraction handlers still own delete confirmation and results, forwarding, and the restriction toast",
        "32. The profile viewport follows the row size. Overflow extends the pages and header blur upward only. The page inset and scroll-dependent mask keep the card aligned under the tabs, including on swipe neighbors. The edge follows the system blur setting, has layer opacity 1 while pinned and 0 while unpinned, and uses a transparent gradient. PeerMediaLoomRulesTests covers row resizing, page frames, mask geometry, edge stacking and blur settings",
    ]

    func testProfileTabCaptionKeepsItsTextElementThroughLocalizationAndRemoval() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.media.tabcaption")
        let document = try Document(data: LoomScreenBuild.binary(at: file.appendingPathExtension("loomb"), profile: .telegram))
        let source = try String(contentsOf: file.appendingPathExtension("loom"), encoding: .utf8)
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: .app)
        XCTAssertEqual(compiled.encoded(), document.encoded())
        let runtime = LoomRuntime(document: document, trust: .app)
        _ = runtime.flush()
        let text = try XCTUnwrap(runtime.root)
        for title in ["Shared Media", "Gemeinsame Medien", "الوسائط المشتركة", ""] {
            let spans: [Value] = title.isEmpty ? [] : [.record(["text": .string(title)])]
            runtime.set("spans", .list(spans))
            _ = runtime.flush()
            XCTAssertTrue(runtime.root === text)
            XCTAssertEqual(LoomSpans.parse(text.style.spans).string, title)
        }
    }

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(113, maxWidth), height: 17)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    }

    private final class Harness: LoomRuntimeDelegate {
        var push: ((Value) -> Void)?
        var selected: [Int] = []
        var toggles = 0
        var actions: [String] = []
        var queries: [String] = []
        var visibility: [Bool] = []
        var emitted: [String] = []
        var tabSearchStates: [Value] = []
        var passedKeys = 0
        let runtime: LoomRuntime
        let document: Document

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.media.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            weak var box: Harness?
            libraries.implementSource("peerMedia.tabs") { _, _, update in
                box?.push = update
                return { box?.push = nil }
            }
            libraries.implementAction("peerMedia.select") { args, _ in
                box?.selected.append(args.first?.asInt ?? -99)
            }
            for name in ["toggleSelection", "forwardSelected", "deleteSelected", "more"] {
                libraries.implementAction("peerMedia.\(name)") { _, _ in
                    box?.actions.append(name)
                }
            }
            libraries.implementAction("peerMedia.toggleSearch") { _, _ in
                box?.toggles += 1
            }
            libraries.implementAction("peerMedia.search") { args, _ in
                box?.queries.append(args.first?.text ?? "")
            }
            libraries.implementAction("peerMedia.visible") { args, _ in
                box?.visibility.append(args.first?.isTruthy ?? false)
            }
            libraries.implementAction("ui.pass") { _, _ in
                box?.passedKeys += 1
            }
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            document = try Document(data: compiled.encoded())
            XCTAssertEqual(document.meta["sections"]?.asString, "tabs")
            runtime = LoomRuntime(document: document, environment: try EnglishFlowEnvironment(), initialState: [:], libraries: libraries, trust: .app)
            box = self
            runtime.delegate = self
            runtime.activateSources()
            _ = runtime.flush()
        }

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            emitted.append(name)
            if name == "tab" {
                tabSearchStates.append(contentsOf: args)
            }
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func send(ids: [Int], loaded: Bool = true, bot: Bool = false, channel: Bool = false, initial: Int? = nil, mode: Int? = nil, hasSearchablePage: Bool = false, searching: Bool = false, selecting: Bool = false, selected: Int = 0, reporting: Bool = false, canDelete: Bool = false, canForward: Bool = false, profile: Bool = false, fallback: Int? = nil, myStoriesOnly: Bool = false, surface: Value = .null, selectionIcons: Value = .null, supportsEditing: Bool? = nil, actions: [Value]? = nil) {
            let currentMode = mode ?? ids.first
            let messageSelection = currentMode.map { [-1, 1, 2, 3, 4, 5].contains($0) } ?? false
            let editable = supportsEditing ?? (messageSelection || currentMode.map { [-3, -6, -2].contains($0) } == true)
            let menu = actions ?? (editable ? [.record(["edit": true, "enabled": true, "handler": true, "submenu": false])] : [])
            push?(.record([
                "ids": .list(ids.map(Value.int)), "loaded": .bool(loaded), "bot": .bool(bot), "channel": .bool(channel),
                "initial": initial.map(Value.int) ?? .null, "fallback": fallback.map(Value.int) ?? .null,
                "mode": mode.map(Value.int) ?? .null, "hasSearchablePage": .bool(hasSearchablePage), "searching": .bool(searching),
                "storySelecting": .bool(myStoriesOnly && selecting), "hasMessageSelection": .bool(!myStoriesOnly && selecting),
                "selected": !myStoriesOnly && selecting ? .int(selected) : .null,
                "canDelete": .bool(canDelete), "canForward": .bool(canForward), "reporting": .bool(reporting),
                "profile": .bool(profile), "myStoriesOnly": .bool(myStoriesOnly), "surface": surface, "selectionIcons": selectionIcons,
                "supportsEditing": .bool(editable), "supportsMessageSelection": .bool(messageSelection), "actions": .list(menu),
            ]))
            _ = runtime.flush()
        }

        var spec: LoomSectionsSpec? {
            LoomSectionsSpec.parse(runtime.value(of: "tabs"))
        }

        func pick(_ index: Int) {
            runtime.set("tabs", LoomSectionsSpec.selecting(index, in: runtime.value(of: "tabs")))
            _ = runtime.handle("section", [.int(index)])
            _ = runtime.flush()
        }
    }

    func testSectionInputsForNeighborPreparation() throws {
        let h = try Harness()
        h.send(ids: [-3, -1, 1, -6], loaded: false)
        XCTAssertNil(h.spec)
        XCTAssertTrue(h.selected.isEmpty)

        h.send(ids: [-3, -1, 1, -6], initial: -1)
        XCTAssertEqual(h.spec?.ids, ["-3", "-1", "1", "-6"], Self.legacyBehaviors[29])
        XCTAssertEqual(h.spec?.selected, 1)
        XCTAssertEqual(h.selected.last, -1)

        h.pick(2)
        XCTAssertEqual(h.spec?.selected, 2)
        XCTAssertEqual(h.selected.last, 1)

        h.send(ids: [-3, -1, 1, 2, -6])
        XCTAssertEqual(h.spec?.ids, ["-3", "-1", "1", "2", "-6"])
        XCTAssertEqual(h.spec?.selected, 2)
        XCTAssertEqual(h.selected.last, 1)
    }

    func testMyStoriesHostsOnlyTheStorySectionWithNoSearchOrMediaEmptyState() throws {
        let h = try Harness()
        h.send(ids: [], loaded: false, mode: -6, myStoriesOnly: true)
        XCTAssertEqual(h.spec?.ids, ["-6"], Self.legacyBehaviors[21])
        XCTAssertEqual(h.spec?.selected, 0)
        XCTAssertEqual(h.runtime.value(of: "loaded"), .bool(true))
        XCTAssertNil(element(h, "empty"))
        XCTAssertEqual(h.runtime.value(of: "searching"), .bool(false))
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).map(\.hidden), [true, false])
        _ = h.runtime.handle("barButton", [.string("search")])
        _ = h.runtime.handle("key", [.string("search")])
        _ = h.runtime.handle("search", [.string("ignored")])
        XCTAssertEqual(h.toggles, 0)
        XCTAssertTrue(h.queries.isEmpty)
        XCTAssertEqual(h.passedKeys, 0, "Cmd+F is consumed")
        let passedKeys = h.passedKeys
        _ = h.runtime.handle("key", [.string("tab")])
        XCTAssertEqual(h.tabSearchStates, [.bool(false)], Self.legacyBehaviors[21])
        XCTAssertEqual(h.passedKeys, passedKeys, Self.legacyBehaviors[21])
        XCTAssertEqual(h.spec?.selected, 0)
        _ = h.runtime.handle("key", [.string("return")])
        XCTAssertEqual(h.passedKeys, 1)
    }

    func testStandaloneTabRoutesToTheLibraryWithoutChangingSections() throws {
        let h = try Harness()
        h.send(ids: [-1, 1], hasSearchablePage: true)
        h.pick(1)
        _ = h.runtime.handle("key", [.string("tab")])
        XCTAssertEqual(h.tabSearchStates, [.bool(false)], Self.legacyBehaviors[21])
        XCTAssertEqual(h.passedKeys, 0, Self.legacyBehaviors[21])
        XCTAssertEqual(h.spec?.selected, 1)
        h.send(ids: [-1, 1], hasSearchablePage: true, searching: true)
        let selected = h.selected
        _ = h.runtime.handle("key", [.string("tab")])
        XCTAssertEqual(h.tabSearchStates, [.bool(false), .bool(true)], Self.legacyBehaviors[21])
        XCTAssertEqual(h.passedKeys, 0, Self.legacyBehaviors[21])
        XCTAssertEqual(h.spec?.selected, 1, Self.legacyBehaviors[21])
        XCTAssertEqual(h.selected, selected, Self.legacyBehaviors[21])
        h.runtime.set("searching", .bool(false))
        _ = h.runtime.handle("key", [.string("tab")])
        XCTAssertEqual(h.tabSearchStates, [.bool(false), .bool(true), .bool(false)], Self.legacyBehaviors[21])
        XCTAssertEqual(h.passedKeys, 0, Self.legacyBehaviors[21])
        XCTAssertEqual(h.spec?.selected, 1, Self.legacyBehaviors[21])
    }

    func testMyStoriesMoreDoneAndEscapeFollowStorySelection() throws {
        let h = try Harness()
        h.send(ids: [], loaded: false, mode: -6, myStoriesOnly: true)
        let more = LoomBarButtonSpec(id: "more", kind: .image("icon.chatActions"), label: "VoiceOver.Common.More", menu: true)
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last, more, Self.legacyBehaviors[23])
        _ = h.runtime.handle("barButton", [.string("more")])
        _ = h.runtime.handle("key", [.string("escape")])
        XCTAssertEqual(h.actions, ["more"])
        XCTAssertEqual(h.emitted, ["myStoriesEscape"], Self.legacyBehaviors[24])

        h.send(ids: [], loaded: false, mode: -6, selecting: true, myStoriesOnly: true)
        let done = LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last
        XCTAssertEqual(done, LoomBarButtonSpec(id: "select", kind: .text("Navigation.Done")), Self.legacyBehaviors[24])
        XCTAssertEqual(done?.menu, false, "Done uses the click route while the native button supplies its context menu")
        XCTAssertNil(element(h, "selectionPanel"))
        XCTAssertEqual(h.runtime.value(of: "bottom"), .int(0))
        _ = h.runtime.handle("barButton", [.string("select")])
        _ = h.runtime.handle("key", [.string("escape")])
        XCTAssertEqual(h.actions, ["more", "toggleSelection"])
        XCTAssertEqual(h.emitted, ["myStoriesEscape", "myStoriesEscape"])

        h.send(ids: [], loaded: false, mode: -6, myStoriesOnly: true)
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last, more)
        XCTAssertEqual(h.spec?.ids, ["-6"])
    }

    func testProfileArchiveTabsAndEmptyPane() throws {
        let h = try Harness()
        h.send(ids: [-6, -2, -5], loaded: false, initial: -2, profile: true)
        XCTAssertNil(h.spec)
        XCTAssertFalse(h.runtime.value(of: "loaded")?.isTruthy == true)
        h.send(ids: [-6, -2, -5], initial: -2, profile: true)
        XCTAssertTrue(h.runtime.value(of: "loaded")?.isTruthy == true)
        XCTAssertEqual(h.spec?.ids, ["-6", "-2", "-5"], Self.legacyBehaviors[12])
        XCTAssertEqual(h.spec?.titles, ["PeerMedia.Stories", "PeerMedia.ArchivePosts", "PeerMedia.Gifts"])
        XCTAssertEqual(h.spec?.selected, 1)
        XCTAssertTrue(h.selected.isEmpty, "Profile actions follow the shown native section")
        h.send(ids: [], profile: true)
        XCTAssertNil(h.spec)
        XCTAssertNil(element(h, "empty"), Self.legacyBehaviors[13])
        h.send(ids: [-5], profile: true)
        XCTAssertEqual(h.spec?.ids, ["-5"])
    }

    func testProfileModeAndStableTabAcrossUpdates() throws {
        let h = try Harness()
        h.send(ids: [-1, 1, 2], initial: -1, profile: true)
        _ = h.runtime.handle("profileMode", [.int(1)])
        _ = h.runtime.flush()
        XCTAssertEqual(h.spec?.selected, 1)
        _ = h.runtime.handle("profileMode", [.int(-2)])
        _ = h.runtime.flush()
        XCTAssertEqual(h.spec?.selected, 1)
        h.send(ids: [1, -1, 2], initial: -1, profile: true)
        XCTAssertEqual(h.spec?.selected, 0)
        h.pick(2)
        XCTAssertEqual(h.spec?.selected, 2)
        XCTAssertEqual(h.selected, [2])
        h.send(ids: [1, -1, 3], profile: true, fallback: 1)
        XCTAssertEqual(h.spec?.selected, 0)
        h.send(ids: [1, -1, 3, -2], initial: -2, profile: true)
        XCTAssertEqual(h.spec?.selected, 0)
    }

    func testProfileGiftsTabStaysSelectableForABotAndItsLinkedChannel() throws {
        for (bot, channel) in [(true, false), (false, true)] {
            let h = try Harness()
            h.send(ids: [-1, -5], bot: bot, channel: channel, profile: true)
            XCTAssertEqual(h.spec?.ids, ["-1", "-5"], Self.legacyBehaviors[27])
            XCTAssertEqual(h.spec?.titles, ["PeerMedia.Media", "PeerMedia.Gifts"], Self.legacyBehaviors[27])
            h.pick(1)
            XCTAssertEqual(h.spec?.selected, 1, Self.legacyBehaviors[27])
            XCTAssertEqual(h.selected, [-5], Self.legacyBehaviors[27])
        }
    }

    func testProfileUnpickedInitialTabCanArriveLate() throws {
        let h = try Harness()
        h.send(ids: [-1, 1], initial: -2, profile: true)
        XCTAssertEqual(h.spec?.selected, 0)
        h.send(ids: [-1, 1, -2], initial: -2, profile: true)
        XCTAssertEqual(h.spec?.selected, 2)
    }

    func testProfileModeCanApplyAfterTheMissingTabArrives() throws {
        let h = try Harness()
        h.send(ids: [-1, 0], profile: true)
        _ = h.runtime.handle("profileMode", [.int(0)])
        _ = h.runtime.flush()
        XCTAssertEqual(h.spec?.selected, 1)
        h.send(ids: [-1, 0, 1], profile: true)
        XCTAssertEqual(h.spec?.selected, 1)
        _ = h.runtime.handle("profileMode", [.int(1)])
        _ = h.runtime.flush()
        XCTAssertEqual(h.spec?.selected, 2, Self.legacyBehaviors[13])
        XCTAssertTrue(h.selected.isEmpty)
    }

    func testProfileLifecycleAndActionsUseSharedHandlers() throws {
        let h = try Harness()
        h.send(ids: [-1], hasSearchablePage: true, profile: true)
        let edit = LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last
        XCTAssertEqual(edit?.id, "edit")
        XCTAssertEqual(edit?.menu, false)
        _ = h.runtime.handle("willAppear")
        _ = h.runtime.handle("barButton", [.string("edit")])
        _ = h.runtime.handle("barButton", [.string("search")])
        h.send(ids: [-1], hasSearchablePage: true, searching: true, profile: true)
        _ = h.runtime.handle("search", [.string("profile query")])
        _ = h.runtime.handle("key", [.string("escape")])
        h.send(ids: [-1], selecting: true, profile: true)
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last, LoomBarButtonSpec(id: "select", kind: .text("Navigation.Done")), Self.legacyBehaviors[14])
        _ = h.runtime.handle("barButton", [.string("select")])
        h.send(ids: [-1], profile: true)
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last, edit)
        _ = h.runtime.handle("disappear")
        XCTAssertEqual(h.visibility, [true, false], Self.legacyBehaviors[15])
        XCTAssertEqual(h.actions, ["toggleSelection"], Self.legacyBehaviors[19])
        XCTAssertEqual(h.emitted, ["directEdit"])
        XCTAssertEqual(h.toggles, 2)
        XCTAssertEqual(h.queries, ["profile query"])
    }

    func testTabsWaitForDataAndCarryIds() throws {
        let h = try Harness()
        h.send(ids: [-1, 1], loaded: false)
        XCTAssertNil(h.spec, Self.legacyBehaviors[0])
        h.send(ids: [-3, -1, 1, 2])
        XCTAssertEqual(h.spec?.ids, ["-3", "-1", "1", "2"], Self.legacyBehaviors[0])
        XCTAssertEqual(h.spec?.titles, ["PeerMedia.Members", "PeerMedia.Media", "PeerMedia.Files", "PeerMedia.Links"], Self.legacyBehaviors[0])
        XCTAssertEqual(h.spec?.selected, 0, Self.legacyBehaviors[2])
        XCTAssertEqual(h.selected.last, -3, Self.legacyBehaviors[3])
    }

    func testStoriesTitleByPeerKind() throws {
        let h = try Harness()
        h.send(ids: [-6, -1], bot: true)
        XCTAssertEqual(h.spec?.titles.first, "PeerMedia.Preview", Self.legacyBehaviors[1])
        h.send(ids: [-6, -1], channel: true)
        XCTAssertEqual(h.spec?.titles.first, "PeerMedia.Posts", Self.legacyBehaviors[1])
        h.send(ids: [-6, -1])
        XCTAssertEqual(h.spec?.titles.first, "PeerMedia.Stories", Self.legacyBehaviors[1])
    }

    func testInitialModeUntilTheUserPicks() throws {
        let h = try Harness()
        h.send(ids: [-1, 1], initial: 2)
        XCTAssertEqual(h.spec?.selected, 0, Self.legacyBehaviors[2])
        h.send(ids: [-1, 1, 2], initial: 2)
        XCTAssertEqual(h.spec?.selected, 2, Self.legacyBehaviors[2])
        XCTAssertEqual(h.selected.last, 2, Self.legacyBehaviors[2])
        h.pick(1)
        XCTAssertEqual(h.selected.last, 1, Self.legacyBehaviors[3])
        h.send(ids: [-1, 1, 2, 3], initial: 2)
        XCTAssertEqual(h.spec?.selected, 1, Self.legacyBehaviors[3])
        XCTAssertEqual(h.spec?.ids, ["-1", "1", "2", "3"], Self.legacyBehaviors[3])
    }

    func testStandaloneSwipeKeepsTheTabAcrossAReorderAndUsesTheLegacyFallback() throws {
        let h = try Harness()
        h.send(ids: [-1, 1, 2])
        h.pick(1)
        XCTAssertEqual(h.selected.last, 1)
        let selectCalls = h.selected
        h.send(ids: [-1, 1, 2], hasSearchablePage: true, searching: true)
        XCTAssertEqual(h.selected, selectCalls)
        h.send(ids: [2, -1, 1])
        XCTAssertEqual(h.spec?.selected, 2)
        XCTAssertEqual(h.selected.last, 1)
        h.send(ids: [2, -1], fallback: -1)
        XCTAssertEqual(h.spec?.selected, 1)
        XCTAssertEqual(h.selected.last, -1)
        h.send(ids: [])
        XCTAssertNil(h.spec)
        XCTAssertNotNil(element(h, "empty"))
        let selections = h.selected
        _ = h.runtime.handle("section", [.int(1)])
        _ = h.runtime.flush()
        XCTAssertEqual(h.selected, selections)
        h.send(ids: [2])
        XCTAssertEqual(h.spec?.ids, ["2"])
        XCTAssertNil(element(h, "empty"))
    }

    func testEmptyStateAndReady() throws {
        let h = try Harness()
        XCTAssertEqual(h.runtime.value(of: "loaded"), .bool(false), Self.legacyBehaviors[4])
        h.send(ids: [], loaded: false)
        XCTAssertEqual(h.runtime.value(of: "loaded"), .bool(false), Self.legacyBehaviors[4])
        h.send(ids: [])
        XCTAssertEqual(h.runtime.value(of: "loaded"), .bool(true), Self.legacyBehaviors[4])
        XCTAssertNil(h.spec, Self.legacyBehaviors[4])
        var found = false
        func visit(_ e: Element) { if e.style.id == "empty" { found = true }; e.children.forEach(visit) }
        visit(h.runtime.root)
        XCTAssertTrue(found, Self.legacyBehaviors[4])
    }

    func testSearchFollowsTheShownTab() throws {
        let h = try Harness()
        XCTAssertEqual(h.document.meta["search"]?.asString, "searching", Self.legacyBehaviors[5])
        h.send(ids: [-3, -1])
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).first?.hidden, true, Self.legacyBehaviors[5])
        _ = h.runtime.handle("barButton", [.string("search")])
        XCTAssertEqual(h.toggles, 0, Self.legacyBehaviors[5])

        h.send(ids: [-3, -1], mode: -3)
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).first?.hidden, false, Self.legacyBehaviors[5])
        _ = h.runtime.handle("barButton", [.string("search")])
        _ = h.runtime.handle("key", [.string("search")])
        XCTAssertEqual(h.toggles, 2, Self.legacyBehaviors[5])

        h.send(ids: [-3, -1], mode: -3, searching: true)
        XCTAssertEqual(h.runtime.value(of: "searching"), .bool(true), Self.legacyBehaviors[5])
        _ = h.runtime.handle("search", [.string("cat")])
        _ = h.runtime.flush()
        XCTAssertEqual(h.queries, ["cat"], Self.legacyBehaviors[5])

        h.runtime.set("searching", .bool(false))
        _ = h.runtime.handle("search", [.string("")])
        _ = h.runtime.flush()
        XCTAssertEqual(h.toggles, 3, Self.legacyBehaviors[5])
        h.send(ids: [-3, -1], mode: -3, searching: false)
        _ = h.runtime.handle("search", [.string("dog")])
        _ = h.runtime.flush()
        XCTAssertEqual(h.queries, ["cat"], Self.legacyBehaviors[5])
    }

    func testEquivalentPermissionUpdatePreservesLocalSearchDismissal() throws {
        let h = try Harness()
        h.send(ids: [1], mode: 1, hasSearchablePage: true, searching: true, selecting: true, selected: 1, canDelete: true, canForward: true)
        h.runtime.set("searching", .bool(false))
        h.send(ids: [1], mode: 1, hasSearchablePage: true, searching: true, selecting: true, selected: 1, reporting: true)
        XCTAssertEqual(h.runtime.value(of: "searching"), .bool(false))
        h.send(ids: [1], mode: 1, hasSearchablePage: true, searching: true, selecting: true, selected: 1)
        XCTAssertEqual(h.runtime.value(of: "searching"), .bool(true))
    }

    private func element(_ h: Harness, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if e.style.id == id { found = e }; e.children.forEach(visit) }
        visit(h.runtime.root)
        return found
    }

    private func tap(_ h: Harness, _ id: String) throws {
        let e = try XCTUnwrap(element(h, id), id)
        guard !e.style.disabled else { return }
        h.runtime.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
        _ = h.runtime.flush()
    }

    func testSelectionPanel() throws {
        try assertSelectionPanel(profile: false)
    }

    func testProfileSelectionPanel() throws {
        try assertSelectionPanel(profile: true)
    }

    private func selectionArtwork(of button: Element?) -> [Element] {
        var images: [Element] = []
        button?.forEachDescendant { if $0.kind == .image { images.append($0) } }
        return images
    }

    private func assertSelectionPanel(profile: Bool) throws {
        let h = try Harness()
        XCTAssertEqual(h.document.meta["sectionsBottom"]?.asString, "bottom", Self.legacyBehaviors[6])
        h.send(ids: [-1, 1], hasSearchablePage: true, profile: profile)
        let bar = LoomBarButtonSpec.parse(h.runtime.value(of: "bar"))
        XCTAssertEqual(bar.map(\.id), ["search", "edit"], Self.legacyBehaviors[6])
        XCTAssertEqual(bar.last?.hidden, false, Self.legacyBehaviors[6])
        XCTAssertEqual(bar.last?.menu, false, Self.legacyBehaviors[6])
        XCTAssertNil(element(h, "selectionPanel"), Self.legacyBehaviors[6])
        _ = h.runtime.handle("barButton", [.string("edit")])
        XCTAssertTrue(h.actions.isEmpty)
        XCTAssertEqual(h.emitted, ["directEdit"])
        h.actions.removeAll()

        h.send(ids: [-1, 1], hasSearchablePage: true, selecting: true, selected: 0, profile: profile)
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).map(\.id), ["search", "select"], Self.legacyBehaviors[6])
        _ = h.runtime.handle("barButton", [.string("select")])
        XCTAssertEqual(h.actions, ["toggleSelection"], Self.legacyBehaviors[6])
        h.actions.removeAll()
        XCTAssertEqual(h.runtime.value(of: "bottom")?.asInt, 70, Self.legacyBehaviors[6])
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).first?.hidden, false, Self.legacyBehaviors[6])
        XCTAssertNotNil(element(h, "selectionPanel"), Self.legacyBehaviors[6])
        XCTAssertEqual(element(h, "selectedCount")?.style.text, "Select messages", Self.legacyBehaviors[6])
        h.actions.removeAll()
        try tap(h, "deleteSelected")
        try tap(h, "forwardSelected")
        XCTAssertEqual(h.actions, [], Self.legacyBehaviors[6])

        h.send(ids: [-1, 1], hasSearchablePage: true, selecting: true, selected: 3, canDelete: true, canForward: false, profile: profile)
        XCTAssertEqual(element(h, "forwardSelected")?.style.opacity, 0.3, Self.legacyBehaviors[6])
        XCTAssertEqual(element(h, "deleteSelected")?.style.opacity, 1, Self.legacyBehaviors[6])
        XCTAssertEqual(element(h, "selectedCount")?.style.text, "3 messages selected", Self.legacyBehaviors[6])
        XCTAssertEqual(element(h, "selectionPanel")?.style.glassGroup, 0, Self.legacyBehaviors[6])
        try tap(h, "deleteSelected")
        try tap(h, "forwardSelected")
        XCTAssertEqual(h.actions, ["deleteSelected", "forwardSelected"], Self.legacyBehaviors[6])

        h.send(ids: [-1, 1], hasSearchablePage: true, selecting: true, selected: 3, canDelete: true, canForward: true, profile: profile)
        XCTAssertEqual(element(h, "forwardSelected")?.style.opacity, 1, Self.legacyBehaviors[6])
        try tap(h, "forwardSelected")
        XCTAssertEqual(h.actions, ["deleteSelected", "forwardSelected", "forwardSelected"], Self.legacyBehaviors[6])

        let layout = LayoutEngine(measurer: Measurer())
        for height: CGFloat in [756, 640] {
            layout.layout(h.runtime.root, in: CGSize(width: 420, height: height))
            let panel = try XCTUnwrap(element(h, "selectionPanel"))
            XCTAssertEqual(panel.frame, CGRect(x: 0, y: height - 54, width: 420, height: 54), Self.legacyBehaviors[30])
            for id in ["deleteSelected", "selectedCount", "forwardSelected"] {
                let glass = try XCTUnwrap(element(h, id))
                XCTAssertEqual(glass.frame.height, 40, Self.legacyBehaviors[30])
                XCTAssertEqual(panel.frame.minY + glass.frame.maxY, height - 14, Self.legacyBehaviors[30])
            }
            XCTAssertEqual(element(h, "deleteSelected")?.frame.minX, 12, Self.legacyBehaviors[30])
            XCTAssertEqual(element(h, "forwardSelected")?.frame.maxX, 408, Self.legacyBehaviors[30])
        }

        h.actions.removeAll()
        _ = h.runtime.handle("key", [.string("escape")])
        XCTAssertEqual(h.actions, ["toggleSelection"], Self.legacyBehaviors[6])
        h.send(ids: [-1, 1], hasSearchablePage: true, profile: profile)
        XCTAssertEqual(h.runtime.value(of: "bottom")?.asInt, 0, Self.legacyBehaviors[6])
        XCTAssertNil(element(h, "selectionPanel"), Self.legacyBehaviors[30])
    }

    func testSelectionPanelSurfaceColours() throws {
        let h = try Harness()
        let behavior = Self.legacyBehaviors[14]
        let background: [Value] = [.double(0.18), .double(0.32), .double(0.52)]
        let surface = Value.record(["background": .list(background), "foreground": .string("#ffffff"), "secondary": .string("#c1bfd9")])
        let profileTint = Value.list(background + [.double(0.4)])
        let lightBackground: [Value] = [.double(0.88), .double(0.93), .double(0.96)]
        let lightSurface = Value.record(["background": .list(lightBackground), "foreground": .string("#000000"), "secondary": .string("#343b40")])
        let lightTint = Value.list(lightBackground + [.double(0.4)])
        let standaloneTint = Value.string("background@0.4")
        let iconSize: Double = 30
        func selectionIcons(_ ink: String) -> Value {
            .record([
                "delete": .record(["name": .string("peerMediaSelection:delete:\(ink)"), "width": .double(iconSize), "height": .double(iconSize)]),
                "forward": .record(["name": .string("peerMediaSelection:forward:\(ink)"), "width": .double(iconSize), "height": .double(iconSize)]),
            ])
        }

        func assertPanel(tint: Value, ink: String? = nil, countColour: ColorRef, deleteOpacity: CGFloat, forwardOpacity: CGFloat) throws {
            let panel = try XCTUnwrap(element(h, "selectionPanel"), behavior)
            let count = try XCTUnwrap(element(h, "selectedCount"), behavior)
            let delete = try XCTUnwrap(element(h, "deleteSelected"), behavior)
            let forward = try XCTUnwrap(element(h, "forwardSelected"), behavior)
            XCTAssertEqual(panel.style.glassGroup, 0, behavior)
            XCTAssertEqual(count.parent?.style.pixelCenter, true, behavior)
            XCTAssertEqual(count.style.foreground, countColour, behavior)
            for glass in [delete, count, forward] {
                XCTAssertEqual(glass.style.backdrop, .record([
                    "material": .string("glass"), "radius": .int(20), "tint": tint, "shadow": .bool(true), "border": .bool(true),
                ]), behavior)
            }
            XCTAssertEqual(count.style.opacity, 1, behavior)
            let deleteName = ink.map { "peerMediaSelection:delete:\($0)" } ?? "icon.storyMediaDelete"
            let forwardName = ink.map { "peerMediaSelection:forward:\($0)" } ?? "icon.messageActionForward"
            for (button, iconName, opacity) in [(delete, deleteName, deleteOpacity), (forward, forwardName, forwardOpacity)] {
                XCTAssertEqual(button.style.opacity, opacity, behavior)
                let icons = selectionArtwork(of: button)
                XCTAssertEqual(icons.count, 1, behavior)
                let icon = try XCTUnwrap(icons.first, behavior)
                XCTAssertEqual(icon.style.image, iconName, behavior)
                XCTAssertNil(icon.style.foreground, behavior)
                XCTAssertEqual(icon.style.width, ink.map { _ in CGFloat(iconSize) }, behavior)
                XCTAssertEqual(icon.style.height, ink.map { _ in CGFloat(iconSize) }, behavior)
            }
        }

        h.send(ids: [-1], selecting: true, selected: 2, canDelete: true)
        try assertPanel(tint: standaloneTint, countColour: .token("text"), deleteOpacity: 1, forwardOpacity: 0.3)
        h.send(ids: [-1], selecting: true)
        try assertPanel(tint: standaloneTint, countColour: .token("secondary"), deleteOpacity: 0.3, forwardOpacity: 0.3)
        h.send(ids: [-1], selecting: true, selected: 2, canDelete: true, profile: true, surface: surface, selectionIcons: selectionIcons("white"))
        try assertPanel(tint: profileTint, ink: "white", countColour: .rgba(0xffffffff), deleteOpacity: 1, forwardOpacity: 0.3)
        h.send(ids: [-1], selecting: true, canDelete: true, profile: true, surface: surface, selectionIcons: selectionIcons("white"))
        try assertPanel(tint: profileTint, ink: "white", countColour: .rgba(0xc1bfd9ff), deleteOpacity: 1, forwardOpacity: 0.3)
        h.send(ids: [-1], selecting: true, selected: 2, profile: true, surface: surface, selectionIcons: selectionIcons("white"))
        try assertPanel(tint: profileTint, ink: "white", countColour: .rgba(0xc1bfd9ff), deleteOpacity: 0.3, forwardOpacity: 0.3)
        h.send(ids: [-1], selecting: true, selected: 2, canForward: true, profile: true, surface: surface, selectionIcons: selectionIcons("white"))
        try assertPanel(tint: profileTint, ink: "white", countColour: .rgba(0xffffffff), deleteOpacity: 0.3, forwardOpacity: 1)
        h.send(ids: [-1], selecting: true, selected: 2, canForward: true, profile: true, surface: lightSurface, selectionIcons: selectionIcons("black"))
        try assertPanel(tint: lightTint, ink: "black", countColour: .rgba(0x000000ff), deleteOpacity: 0.3, forwardOpacity: 1)
        h.send(ids: [-1], selecting: true, selected: 2, canForward: true, profile: true)
        try assertPanel(tint: standaloneTint, countColour: .token("text"), deleteOpacity: 0.3, forwardOpacity: 1)
    }

    func testEscapeClosesSearchBeforeSelection() throws {
        let h = try Harness()
        h.send(ids: [-1, 1], hasSearchablePage: true, searching: true, selecting: true)
        _ = h.runtime.handle("key", [.string("escape")])
        XCTAssertEqual(h.toggles, 1, Self.legacyBehaviors[8])
        XCTAssertEqual(h.actions, [], Self.legacyBehaviors[8])
        h.send(ids: [-1, 1], hasSearchablePage: true, searching: false, selecting: true)
        _ = h.runtime.handle("key", [.string("escape")])
        XCTAssertEqual(h.toggles, 1, Self.legacyBehaviors[8])
        XCTAssertEqual(h.actions, ["toggleSelection"], Self.legacyBehaviors[8])
        h.send(ids: [-1, 1], hasSearchablePage: true)
        h.actions.removeAll()
        _ = h.runtime.handle("key", [.string("escape")])
        XCTAssertEqual(h.toggles, 1, Self.legacyBehaviors[8])
        XCTAssertEqual(h.actions, [], Self.legacyBehaviors[8])
    }

    func testNoSelectionPanelOnMembersAndStories() throws {
        let h = try Harness()
        for mode in [-3, -6, -2] {
            h.send(ids: [mode, -1], mode: mode, selecting: true, selected: 2, canDelete: true, canForward: true)
            XCTAssertNil(element(h, "selectionPanel"), Self.legacyBehaviors[9])
            XCTAssertEqual(h.runtime.value(of: "bottom")?.asInt, 0, Self.legacyBehaviors[9])
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.id, "select", Self.legacyBehaviors[9])
        }
        h.send(ids: [-3, -1], mode: -1, selecting: true, selected: 2, canDelete: true, canForward: true)
        XCTAssertNotNil(element(h, "selectionPanel"), Self.legacyBehaviors[9])
        XCTAssertEqual(h.runtime.value(of: "bottom")?.asInt, 70, Self.legacyBehaviors[9])
    }

    func testUnsupportedPagesHideEditingAndIgnoreStaleBarEvents() throws {
        for profile in [false, true] {
            for mode in [-5, -4, 0, 6, 7, 8, 9] {
                let h = try Harness()
                h.send(ids: [mode], mode: mode, selecting: true, selected: 2, profile: profile, supportsEditing: false)
                let action = try XCTUnwrap(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last)
                XCTAssertEqual(action.id, "more")
                XCTAssertTrue(action.hidden)
                XCTAssertNil(element(h, "selectionPanel"))
                XCTAssertEqual(h.runtime.value(of: "bottom"), .int(0))
                _ = h.runtime.handle("barButton", [.string("more")])
                _ = h.runtime.handle("barButton", [.string("select")])
                XCTAssertTrue(h.actions.isEmpty)
            }
        }
    }

    func testMemberEligibilityRefreshesMoreWithoutChangingTabs() throws {
        for profile in [false, true] {
            let h = try Harness()
            h.send(ids: [-3, -1], mode: -3, profile: profile, supportsEditing: false)
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.hidden, true)
            let selections = h.selected
            h.send(ids: [-3, -1], mode: -3, profile: profile, supportsEditing: true)
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.hidden, false)
            h.send(ids: [-3, -1], mode: -3, selecting: true, profile: profile, supportsEditing: true)
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.id, "select")
            XCTAssertNil(element(h, "selectionPanel"))
            h.send(ids: [-3, -1], mode: -3, profile: profile, supportsEditing: false)
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.hidden, true)
            XCTAssertEqual(h.selected, selections)
        }
    }

    func testChildActionsRemainAvailableWithoutSelectionSupport() throws {
        let h = try Harness()
        let separator = Value.record(["separator": true])
        h.send(ids: [-5], mode: -5, supportsEditing: false, actions: [separator])
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.hidden, true)
        h.send(ids: [-5], mode: -5, supportsEditing: false, actions: [separator, .record(["enabled": true, "handler": true])])
        XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.hidden, false)
        _ = h.runtime.handle("barButton", [.string("more")])
        XCTAssertEqual(h.actions, ["more"])
        XCTAssertNil(element(h, "selectionPanel"))
    }

    func testSingleValidEditUsesPencilAndDirectActionInEveryEditableMode() throws {
        let separator = Value.record(["separator": true])
        let edit = Value.record(["edit": true, "enabled": true, "handler": true, "submenu": false])
        for profile in [false, true] {
            for mode in [-6, -3, -2, -1, 1, 2, 3, 4, 5] {
                let h = try Harness()
                h.send(ids: [mode], mode: mode, profile: profile, supportsEditing: true, actions: [separator, edit, separator])
                let spec = try XCTUnwrap(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last)
                XCTAssertEqual(spec, LoomBarButtonSpec(id: "edit", kind: .image("icon.composeNewChat"), label: "Chat.Context.Edit1"))
                _ = h.runtime.handle("barButton", [.string("edit")])
                XCTAssertEqual(h.emitted, ["directEdit"])
                XCTAssertTrue(h.actions.isEmpty)
                h.send(ids: [mode], mode: mode, selecting: true, profile: profile)
                XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.kind, .text("Navigation.Done"))
                _ = h.runtime.handle("barButton", [.string("edit")])
                XCTAssertEqual(h.emitted, ["directEdit"])
                _ = h.runtime.handle("barButton", [.string("select")])
                XCTAssertEqual(h.actions, ["toggleSelection"])
            }
        }
    }

    func testDisabledMissingHandlerSubmenuOrOtherActionsNeverEnterDirectEdit() throws {
        let valid = Value.record(["edit": true, "enabled": true, "handler": true, "submenu": false])
        let variants: [[Value]] = [
            [.record(["edit": true, "enabled": false, "handler": true])],
            [.record(["edit": true, "enabled": true, "handler": false])],
            [.record(["edit": true, "enabled": true, "handler": true, "submenu": true])],
            [.record(["edit": false, "enabled": true, "handler": true])],
            [valid, .record(["edit": false, "enabled": true, "handler": true])],
        ]
        for items in variants {
            let h = try Harness()
            h.send(ids: [-6], mode: -6, actions: items)
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last, LoomBarButtonSpec(id: "more", kind: .image("icon.chatActions"), label: "VoiceOver.Common.More", menu: true))
            _ = h.runtime.handle("barButton", [.string("edit")])
            XCTAssertTrue(h.emitted.isEmpty)
            _ = h.runtime.handle("barButton", [.string("more")])
            XCTAssertEqual(h.actions, ["more"])
        }
        let unsupported = try Harness()
        unsupported.send(ids: [6], mode: 6, supportsEditing: false, actions: [valid])
        XCTAssertEqual(LoomBarButtonSpec.parse(unsupported.runtime.value(of: "bar")).last?.id, "more")
    }

    func testChildActionUpdatesReplaceMoreAndEditWithoutReselecting() throws {
        let edit = Value.record(["edit": true, "enabled": true, "handler": true])
        let addFolder = Value.record(["edit": false, "enabled": true, "handler": true])
        for profile in [false, true] {
            let h = try Harness()
            h.send(ids: [-6, -1], mode: -6, profile: profile, actions: [edit, addFolder])
            let selections = h.selected
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.id, "more")
            h.send(ids: [-6, -1], mode: -6, profile: profile, actions: [edit])
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.id, "edit")
            h.send(ids: [-6, -1], mode: -6, profile: profile, actions: [edit, addFolder])
            XCTAssertEqual(LoomBarButtonSpec.parse(h.runtime.value(of: "bar")).last?.id, "more")
            XCTAssertEqual(h.selected, selections)
        }
        let myStories = try Harness()
        myStories.send(ids: [], mode: -6, myStoriesOnly: true, actions: [edit])
        XCTAssertEqual(LoomBarButtonSpec.parse(myStories.runtime.value(of: "bar")).last?.id, "more")
    }

    func testVisibilityReachesTheLibrary() throws {
        let h = try Harness()
        h.send(ids: [-1, 1], hasSearchablePage: true)
        _ = h.runtime.handle("willAppear", [])
        _ = h.runtime.flush()
        XCTAssertEqual(h.visibility, [true], Self.legacyBehaviors[10])
        _ = h.runtime.handle("disappear", [])
        _ = h.runtime.flush()
        XCTAssertEqual(h.visibility, [true, false], Self.legacyBehaviors[10])
    }

    func testCapabilityTrust() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.media.loom"), encoding: .utf8)
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user), Self.legacyBehaviors[7])
    }
}
