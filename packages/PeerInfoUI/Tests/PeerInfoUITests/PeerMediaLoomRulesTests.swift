import XCTest
import AppKit
import SwiftSignalKit
import TelegramCore
import TelegramLinks
import Localization
import LoomCore
import TGUIKit
@testable import PeerInfoUI

final class PeerMediaLoomRulesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testSelectionArtworkKeepsBothProfileInksAvailableUnderStableKeys() throws {
        let asset = NSImage(size: NSSize(width: 30, height: 24), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        let darkInk = PeerInfoCardAppearance(edge: .white).mediaRowTheme.textColor
        let lightInk = PeerInfoCardAppearance(edge: .black).mediaRowTheme.textColor
        XCTAssertEqual(darkInk, .black)
        XCTAssertEqual(lightInk, .white)
        let source = PeerMediaSelectionImages(fallback: nil, delete: asset, forward: asset)
        let another = PeerMediaSelectionImages(fallback: nil, delete: asset, forward: asset)
        XCTAssertEqual(source.layout(for: .red), .null)
        XCTAssertFalse(source.handles("icon.storyMediaDelete"))
        XCTAssertFalse(source.handles("icon.messageActionForward"))

        func artworkBytes(_ image: CGImage?) throws -> Data {
            try XCTUnwrap(image?.dataProvider?.data) as Data
        }

        func assertArtwork(_ provider: PeerMediaSelectionImages, name: String, ink: NSColor) throws {
            XCTAssertTrue(provider.handles(name))
            XCTAssertFalse(provider.appliesTransforms(name))
            var rendered: CGImage?
            XCTAssertNil(provider.loadImage(name, size: asset.size, scale: 2) { image, animated in
                XCTAssertFalse(animated)
                rendered = image
            })
            XCTAssertEqual(try artworkBytes(rendered), try artworkBytes(asset.precomposed(ink)))
        }

        func layout(suffix: String) -> Value {
            .record([
                "delete": .record(["name": .string("peerMediaSelection:delete:\(suffix)"), "width": .double(30), "height": .double(24)]),
                "forward": .record(["name": .string("peerMediaSelection:forward:\(suffix)"), "width": .double(30), "height": .double(24)]),
            ])
        }

        let lightLayout = source.layout(for: lightInk)
        try assertArtwork(source, name: "peerMediaSelection:delete:white", ink: lightInk)
        let darkLayout = source.layout(for: darkInk)
        try assertArtwork(source, name: "peerMediaSelection:delete:black", ink: darkInk)
        try assertArtwork(source, name: "peerMediaSelection:forward:black", ink: darkInk)
        try assertArtwork(source, name: "peerMediaSelection:forward:white", ink: lightInk)
        try assertArtwork(another, name: "peerMediaSelection:delete:white", ink: lightInk)
        XCTAssertEqual(lightLayout, layout(suffix: "white"))
        XCTAssertEqual(darkLayout, layout(suffix: "black"))
        XCTAssertEqual(another.layout(for: lightInk), lightLayout)
        XCTAssertEqual(source.layout(for: lightInk), lightLayout)
    }

    func testSelectionSurfaceUsesProfileMediaRowColours() {
        UITestBootstrap.install()
        let rowTheme = PeerInfoRowTheme(
            backgroundColor: NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1),
            secondaryColor: .blue,
            textColor: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
            grayTextColor: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        )
        XCTAssertEqual(peerMediaSelectionSurface(inProfile: true, rowTheme: rowTheme), .record([
            "background": .list([.double(0.25), .double(0.5), .double(0.75)]),
            "foreground": .string("#ff0000ff"),
            "secondary": .string("#00ff00ff"),
        ]))
        XCTAssertEqual(peerMediaSelectionSurface(inProfile: true, rowTheme: nil), .null)
        XCTAssertEqual(peerMediaSelectionSurface(inProfile: false, rowTheme: rowTheme), .null)
    }

    func testMyStoriesNavigationReusesTheCurrentPageOrReportsUnavailable() {
        let page = NSObject()
        var creations = 0
        func makePage() -> NSObject? {
            creations += 1
            return page
        }

        let repeated = PeerMediaMyStories.destination(isShowingMyStories: true, makeLoomPage: makePage)
        guard case .current = repeated else { return XCTFail("A second invocation must reuse the current My Stories page") }
        XCTAssertEqual(creations, 0)

        let opened = PeerMediaMyStories.destination(isShowingMyStories: false, makeLoomPage: makePage)
        guard case let .loom(result) = opened else { return XCTFail("Loom must open when available") }
        XCTAssertTrue(result === page)
        XCTAssertEqual(creations, 1)

        let unavailable = PeerMediaMyStories.destination(isShowingMyStories: false) { nil as NSObject? }
        guard case .unavailable = unavailable else { return XCTFail("Unavailable Loom must not fall back to a legacy route") }
    }

    func testPeerMediaNavigationPrefersLocalAndFallsBackToRoot() {
        let local = NSObject()
        let root = NSObject()
        var fallbackCalls = 0
        func fallback() -> NSObject {
            fallbackCalls += 1
            return root
        }

        XCTAssertTrue(peerMediaNavigation(local, fallback: fallback) === local)
        XCTAssertEqual(fallbackCalls, 0)
        XCTAssertTrue(peerMediaNavigation(nil, fallback: fallback) === root)
        XCTAssertEqual(fallbackCalls, 1)
    }

    func testMyStoriesInitialDataShowsOnlyStoriesWithoutWaitingForStories() {
        XCTAssertEqual(PeerMediaMyStories.mode, .stories)
        XCTAssertEqual(PeerMediaMyStories.initialData, [
            "ids": .list([.int(-6)]), "loaded": .bool(true), "initial": .int(-6), "myStoriesOnly": .bool(true),
        ])
        XCTAssertEqual(peerMediaSearchKind(PeerMediaMyStories.mode), .none)
        XCTAssertFalse(peerMediaShowsSelectionPanel(PeerMediaMyStories.mode))
        XCTAssertEqual(PeerMediaMyStories.title, L.storyMedia.titleMyStories)
    }

    func testMyStoriesSubtitleFollowsTheStoryListTotalRatherThanLoadedItems() {
        let list = MyStoriesList()
        var subtitles: [String?] = []
        let disposable = (PeerMediaMyStories.totalCount(from: list) |> map { PeerMediaMyStories.subtitle(count: $0) }).start(next: { subtitles.append($0) })
        defer { disposable.dispose() }
        list.send(totalCount: 0)
        XCTAssertEqual(subtitles, [nil])
        XCTAssertEqual(PeerMediaMyStories.initialData["ids"], .list([.int(-6)]))
        list.send(totalCount: 5)
        list.send(totalCount: 5)
        list.send(totalCount: 1)
        list.send(totalCount: 0)
        XCTAssertEqual(subtitles, [nil, L.chatList.archiveStoryCount(5).lowercased(), L.chatList.archiveStoryCount(1).lowercased(), nil])
    }

    func testMyStoriesHidesTheNativeTabsBar() {
        XCTAssertFalse(PeerMediaMyStories.showsTabs(myStoriesOnly: true))
        XCTAssertTrue(PeerMediaMyStories.showsTabs(myStoriesOnly: false))
        let controller = ViewController()
        let bar = PeerMediaLoomTabsBar(controller: controller, tabs: .hidden, inContent: true, menuItems: { _ in [] })
        bar.set(titles: [L.peerMedia.stories], selected: 0)
        XCTAssertEqual(bar.contentHeight, 0)
        XCTAssertTrue(bar.isHidden)
    }

    func testMyStoriesUsesTheRealBarForAnUnembeddedOwnPeer() {
        XCTAssertTrue(peerMediaIsBarReal(isOwnPeer: true, isProfileIntended: false))
        XCTAssertFalse(peerMediaIsBarReal(isOwnPeer: true, isProfileIntended: true))
        XCTAssertFalse(peerMediaIsBarReal(isOwnPeer: false, isProfileIntended: false))
    }

    func testMyStoriesReuseRequiresScreenAccountAndMarker() {
        let account = NSObject()
        let otherAccount = NSObject()
        let marker = PeerMediaMyStories.Marker()
        var markerReads = 0
        func readMarker() -> PeerMediaMyStories.Marker {
            markerReads += 1
            return marker
        }
        XCTAssertFalse(PeerMediaMyStories.isCurrentPage(screenId: "peerinfo.other", screenAccount: account, account: account, marker: readMarker()))
        XCTAssertFalse(PeerMediaMyStories.isCurrentPage(screenId: nil, screenAccount: account, account: account, marker: readMarker()))
        XCTAssertFalse(PeerMediaMyStories.isCurrentPage(screenId: "peerinfo.media", screenAccount: otherAccount, account: account, marker: readMarker()))
        XCTAssertFalse(PeerMediaMyStories.isCurrentPage(screenId: "peerinfo.media", screenAccount: nil, account: account, marker: readMarker()))
        XCTAssertEqual(markerReads, 0)
        XCTAssertFalse(PeerMediaMyStories.isCurrentPage(screenId: "peerinfo.media", screenAccount: account, account: account, marker: readMarker()))
        marker.isMyStories = true
        XCTAssertTrue(PeerMediaMyStories.isCurrentPage(screenId: "peerinfo.media", screenAccount: account, account: account, marker: readMarker()))
        XCTAssertEqual(markerReads, 2)
    }

    func testOnlyControlTabPassesWithSearchOpenOrClosed() {
        let shortcuts: [NSEvent.ModifierFlags] = [.control, [.control, .shift], [.control, .option]]
        for flags in shortcuts {
            XCTAssertEqual(peerMediaTabResult(modifierFlags: flags, searching: false), .rejected)
            XCTAssertEqual(peerMediaTabResult(modifierFlags: flags, searching: true), .rejected)
        }
        let consumed: [NSEvent.ModifierFlags] = [.option, .command, .shift, [.shift, .option]]
        for flags in consumed {
            XCTAssertEqual(peerMediaTabResult(modifierFlags: flags, searching: false), .invoked)
            XCTAssertEqual(peerMediaTabResult(modifierFlags: flags, searching: true), .invokeNext)
        }
    }

    func testPlainTabOnlyReachesTheResponderWhenSearching() {
        XCTAssertEqual(peerMediaTabResult(modifierFlags: [], searching: false), .invoked)
        XCTAssertEqual(peerMediaTabResult(modifierFlags: [], searching: true), .invokeNext)
        XCTAssertEqual(peerMediaTabResult(modifierFlags: .capsLock, searching: true), .invokeNext)
    }

    func testMyStoriesMoreAndDoneBothCarryTheStoriesMenu() {
        XCTAssertEqual(PeerMediaMyStories.menuButtonIds, ["more", "select"])
    }

    func testMyStoriesDoneEditAndArchiveRouteToTheStoriesChild() throws {
        let stories = MyStoriesPage()
        let archiveStories = MyStoriesPage()
        let controllers: [PeerMediaCollectionMode: ViewController] = [.stories: stories, .archiveStories: archiveStories]
        XCTAssertNil(PeerMediaMyStories.page(in: [.archiveStories: archiveStories]))
        let page = try XCTUnwrap(PeerMediaMyStories.page(in: controllers))
        XCTAssertTrue(page === stories)
        let menu = PeerMediaMyStories.menu(for: page)
        XCTAssertTrue(menu.betterInside)
        XCTAssertEqual(menu.items.count, stories.profileItems.count + 2)
        for (actual, expected) in zip(menu.items, stories.profileItems) {
            XCTAssertTrue(actual === expected)
        }
        XCTAssertTrue(menu.items.dropLast().last?.isSeparatorItem == true)
        let edit = try XCTUnwrap(stories.profileItems.first)
        XCTAssertEqual(edit.title, L.chat.contextEdit1)
        edit.handler?()
        XCTAssertTrue(stories.selecting)
        XCTAssertEqual(PeerMediaMyStories.selectionData(selecting: stories.selecting), ["selecting": .bool(true)])
        PeerMediaMyStories.toggleSelection(in: controllers)
        XCTAssertFalse(stories.selecting)
        XCTAssertEqual(PeerMediaMyStories.selectionData(selecting: stories.selecting), ["selecting": .bool(false)])
        let addFolder = try XCTUnwrap(stories.profileItems.last)
        addFolder.handler?()
        XCTAssertEqual(stories.folderRequests, 1)
        let archive = try XCTUnwrap(menu.items.last as? ContextMenuItem)
        XCTAssertEqual(archive.title, L.storyMedia.contextArchive)
        archive.handler?()
        XCTAssertEqual(stories.archiveOpens, 1)
        XCTAssertFalse(archiveStories.selecting)
        XCTAssertEqual(archiveStories.archiveOpens, 0)

        stories.canAddFolder = false
        let limitedMenu = PeerMediaMyStories.menu(for: page)
        XCTAssertEqual(limitedMenu.items.map(\.title), [L.chat.contextEdit1, "", L.storyMedia.contextArchive])
    }

    func testMyStoriesEscapePassesUnlessTheChildInvokedIt() {
        XCTAssertEqual(PeerMediaMyStories.escapeOutcome(.invoked), .handled)
        XCTAssertEqual(PeerMediaMyStories.escapeOutcome(.rejected), .pass)
        XCTAssertEqual(PeerMediaMyStories.escapeOutcome(.invokeNext), .pass)
        XCTAssertEqual(PeerMediaMyStories.escapeOutcome(nil), .pass)
    }

    func testSearchKindPerTab() {
        XCTAssertEqual(peerMediaSearchKind(.members), .members)
        for mode: PeerMediaCollectionMode in [.photoOrVideo, .gifs, .file, .webpage, .music, .voice, .savedMessages, .saved] {
            XCTAssertEqual(peerMediaSearchKind(mode), .page, "\(mode)")
        }
        for mode: PeerMediaCollectionMode in [.stories, .archiveStories, .gifts, .commonGroups, .similarChannels, .similarBots, .polls] {
            XCTAssertEqual(peerMediaSearchKind(mode), .none, "\(mode)")
        }
        XCTAssertEqual(peerMediaSearchKind(nil), .none)
    }

    func testSelectionPanelTabs() {
        XCTAssertFalse(peerMediaShowsSelectionPanel(.members))
        XCTAssertFalse(peerMediaShowsSelectionPanel(.stories))
        XCTAssertFalse(peerMediaShowsSelectionPanel(.archiveStories))
        XCTAssertTrue(peerMediaShowsSelectionPanel(.photoOrVideo))
        XCTAssertTrue(peerMediaShowsSelectionPanel(.file))
        XCTAssertTrue(peerMediaShowsSelectionPanel(nil))
    }

    func testProfilePageFrameExtendsAboveTheBlockAndReservesSelectionSpace() {
        let controller = ViewController()
        let bar = PeerMediaLoomTabsBar(controller: controller, tabs: .hidden, inContent: true, isProfileIntended: true, menuItems: { _ in [] })
        let profile = PeerMediaLoomProfileView(frame: NSRect(x: 0, y: 0, width: 420, height: 820))
        let screen = View(frame: .zero)
        profile.attachScreenView(screen)
        XCTAssertEqual(screen.frame, profile.bounds)

        profile.frame.size.height = 756
        XCTAssertEqual(screen.frame, NSRect(x: 0, y: 0, width: 420, height: 756))
        let belowTabs = NSRect(x: 0, y: 64, width: screen.bounds.width, height: screen.bounds.height - 64)
        XCTAssertEqual(bar.contentFrame(belowTabs), NSRect(x: 20, y: 64, width: 380, height: 692))

        bar.headerOverflow = 64
        XCTAssertEqual(bar.contentFrame(belowTabs), NSRect(x: 20, y: -64, width: 380, height: 820))
        let selecting = NSRect(x: 0, y: 64, width: 420, height: 622)
        XCTAssertEqual(bar.contentFrame(selecting), NSRect(x: 20, y: -64, width: 380, height: 750))
        profile.frame.size = NSSize(width: 500, height: 640)
        XCTAssertEqual(screen.frame, NSRect(x: 0, y: 0, width: 500, height: 640))
        let resized = NSRect(x: 0, y: 64, width: screen.bounds.width, height: screen.bounds.height - 64)
        XCTAssertEqual(bar.contentFrame(resized), NSRect(x: 20, y: -64, width: 460, height: 704))
    }

    func testProfilePageInsetAndMaskFollowOverflowAndScroll() {
        let layout = PeerMediaProfilePageLayout(headerOverflow: 64, tabsHeight: 64)
        XCTAssertEqual(layout.topInset, 128)
        XCTAssertEqual(layout.maskTop(scrollOffset: -128, blurEnabled: true), 128)
        XCTAssertEqual(layout.maskTop(scrollOffset: -64, blurEnabled: true), 64)
        XCTAssertEqual(layout.maskTop(scrollOffset: 60, blurEnabled: true), -20)
        XCTAssertEqual(layout.maskTop(scrollOffset: 60, blurEnabled: false), 128)
        let unextended = PeerMediaProfilePageLayout(headerOverflow: nil, tabsHeight: 64)
        XCTAssertEqual(unextended.topInset, 0)
        XCTAssertNil(unextended.maskTop(scrollOffset: 0, blurEnabled: true))
    }

    func testProfileHeaderEdgeUsesTheCardWidthAndFollowsPinningAndBlurSettings() throws {
        let pageFrame = NSRect(x: 20, y: -64, width: 380, height: 820)
        let pinned = try XCTUnwrap(PeerMediaProfileHeaderEdge(pageFrame: pageFrame, headerOverflow: 64, pinned: true, blurEnabled: true))
        XCTAssertEqual(pinned.frame, NSRect(x: 20, y: -64, width: 380, height: 132))
        XCTAssertEqual(pinned.blur?.rect, pinned.frame)
        XCTAssertEqual(pinned.blur?.edgeSize, 60)
        XCTAssertEqual(pinned.opacity, 1)
        XCTAssertEqual(PeerMediaProfileHeaderEdge.gradientAlpha, 0)

        let unpinned = try XCTUnwrap(PeerMediaProfileHeaderEdge(pageFrame: pageFrame, headerOverflow: 64, pinned: false, blurEnabled: true))
        XCTAssertEqual(unpinned.frame, pinned.frame)
        XCTAssertEqual(unpinned.opacity, 0)
        let withoutBlur = try XCTUnwrap(PeerMediaProfileHeaderEdge(pageFrame: pageFrame, headerOverflow: 64, pinned: true, blurEnabled: false))
        XCTAssertNil(withoutBlur.blur)
        XCTAssertNil(PeerMediaProfileHeaderEdge(pageFrame: pageFrame, headerOverflow: nil, pinned: true, blurEnabled: true))
    }

    func testProfileHeaderEdgeSitsBetweenThePagesAndTabs() throws {
        let controller = ViewController()
        let bar = PeerMediaLoomTabsBar(controller: controller, tabs: .hidden, inContent: true, isProfileIntended: true, menuItems: { _ in [] })
        let host = View(frame: NSRect(x: 0, y: 0, width: 420, height: 756))
        let pages = SectionControllerView(frame: .zero)
        host.addSubview(pages)
        host.addSubview(bar)
        bar.frame = NSRect(x: 0, y: 0, width: 420, height: 64)
        bar.attach(container: pages)
        let edge = try XCTUnwrap(host.subviews.compactMap { $0 as? EdgeEffectView }.first)
        XCTAssertEqual(host.subviews, [pages, edge, bar])
        XCTAssertTrue(edge.isEventLess)
        XCTAssertTrue(edge.isHidden)

        bar.headerOverflow = 64
        bar.isHeaderPinned = true
        XCTAssertFalse(edge.isHidden)
        XCTAssertEqual(edge.frame, NSRect(x: 20, y: -64, width: 380, height: 132))
        XCTAssertEqual(edge.layer?.opacity, 1)
        bar.isHeaderPinned = false
        XCTAssertEqual(edge.layer?.opacity, 0)
    }

    func testBasicActionsNeedEverySelectedMessage() {
        let none = peerMediaBasicActions([Int](), selectedCount: 0, canDelete: { _ in true }, canForward: { _ in true })
        XCTAssertFalse(none.delete)
        XCTAssertFalse(none.forward)
        let all = peerMediaBasicActions([1, 2, 3], selectedCount: 3, canDelete: { _ in true }, canForward: { _ in true })
        XCTAssertTrue(all.delete)
        XCTAssertTrue(all.forward)
        let mixed = peerMediaBasicActions([1, 2, 3], selectedCount: 3, canDelete: { $0 != 2 }, canForward: { $0 != 3 })
        XCTAssertFalse(mixed.delete)
        XCTAssertFalse(mixed.forward)
        let deleteOnly = peerMediaBasicActions([1, 2], selectedCount: 2, canDelete: { _ in true }, canForward: { $0 == 1 })
        XCTAssertTrue(deleteOnly.delete)
        XCTAssertFalse(deleteOnly.forward)
    }

    func testSetAsMainTab() {
        let tabs: [PeerMediaCollectionMode] = [.stories, .photoOrVideo, .members, .file]
        XCTAssertNil(peerMediaMainTab(index: 0, tabs: tabs, isOwnPeer: true, canEditGroupInfo: false))
        XCTAssertEqual(peerMediaMainTab(index: 1, tabs: tabs, isOwnPeer: true, canEditGroupInfo: false), PeerMediaCollectionMode.photoOrVideo.profileTab)
        XCTAssertNotNil(peerMediaMainTab(index: 1, tabs: tabs, isOwnPeer: false, canEditGroupInfo: true))
        XCTAssertNil(peerMediaMainTab(index: 1, tabs: tabs, isOwnPeer: false, canEditGroupInfo: false))
        XCTAssertNil(peerMediaMainTab(index: 2, tabs: tabs, isOwnPeer: true, canEditGroupInfo: false))
        XCTAssertNil(peerMediaMainTab(index: 9, tabs: tabs, isOwnPeer: true, canEditGroupInfo: false))
    }

    func testInitialTabWithinThreeSeconds() {
        let pending = PeerMediaPendingTab(mode: .file, until: 10)
        let unset = peerMediaInitialTab(nil, now: 0, loaded: true, modes: [.file])
        XCTAssertNil(unset.initial)
        XCTAssertNil(unset.pending)
        let waiting = peerMediaInitialTab(pending, now: 1, loaded: false, modes: [])
        XCTAssertEqual(waiting.initial, .file)
        XCTAssertEqual(waiting.pending, pending)
        let missing = peerMediaInitialTab(pending, now: 2, loaded: true, modes: [.photoOrVideo])
        XCTAssertNil(missing.initial)
        XCTAssertEqual(missing.pending, pending)
        let found = peerMediaInitialTab(pending, now: 3, loaded: true, modes: [.photoOrVideo, .file])
        XCTAssertEqual(found.initial, .file)
        XCTAssertNil(found.pending)
        let late = peerMediaInitialTab(pending, now: 11, loaded: true, modes: [.photoOrVideo, .file])
        XCTAssertNil(late.initial)
        XCTAssertNil(late.pending)
    }

    func testCounterSubtitle() {
        XCTAssertNil(peerMediaCounterText(.members, count: 5, isBot: false))
        XCTAssertEqual(peerMediaCounterText(.file, count: 3, isBot: false), L.sharedMedia.fileCount(3))
        XCTAssertEqual(peerMediaCounterText(.photoOrVideo, count: 4, isBot: false), L.sharedMedia.mediaCount(4))
        XCTAssertEqual(peerMediaCounterText(.stories, count: 2, isBot: true), L.sharedMedia.botPreviewCount(2))
        XCTAssertEqual(peerMediaCounterText(.stories, count: 2, isBot: false), L.sharedMedia.storyCount(2))
        XCTAssertEqual(peerMediaCounterText(.archiveStories, count: 2, isBot: false), L.sharedMedia.archiveStoryCount(2))
        XCTAssertEqual(peerMediaCounterText(.polls, count: 7, isBot: false), L.peerMedia.polls)
    }

    func testProfileArchiveRequiresOwnPeerAndNoThread() {
        XCTAssertTrue(peerMediaProfileHasArchive(isProfileIntended: true, isOwnPeer: true, isThread: false))
        XCTAssertFalse(peerMediaProfileHasArchive(isProfileIntended: true, isOwnPeer: true, isThread: true))
        XCTAssertFalse(peerMediaProfileHasArchive(isProfileIntended: true, isOwnPeer: false, isThread: false))
        XCTAssertFalse(peerMediaProfileHasArchive(isProfileIntended: false, isOwnPeer: true, isThread: false))
    }

    func testProfileGiftAlbumEligibilityMatchesTheLegacyController() {
        XCTAssertTrue(peerMediaProfileHasGifts(namespace: Namespaces.Peer.CloudUser, isBot: false))
        XCTAssertTrue(peerMediaProfileHasGifts(namespace: Namespaces.Peer.CloudChannel, isBot: false))
        XCTAssertFalse(peerMediaProfileHasGifts(namespace: Namespaces.Peer.CloudUser, isBot: true))
        XCTAssertFalse(peerMediaProfileHasGifts(namespace: Namespaces.Peer.CloudGroup, isBot: false))
        XCTAssertFalse(peerMediaProfileHasGifts(namespace: Namespaces.Peer.SecretChat, isBot: false))
    }

    func testProfileGiftsUsesAnEmptyReadyPageForABotAndItsLinkedChannel() {
        let gifts = ViewController()
        var constructions = 0
        func makeGifts() -> ViewController? {
            constructions += 1
            return gifts
        }

        let tabs: [(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool)] = [(.photoOrVideo, true, true), (.gifts, true, true), (.music, false, true)]
        for namespace in [Namespaces.Peer.CloudUser, Namespaces.Peer.CloudChannel] {
            let isEligible = peerMediaProfileHasGifts(namespace: namespace, isBot: true)
            XCTAssertEqual(peerMediaVisibleTabModes(tabs), [.photoOrVideo, .gifts])
            let page = peerMediaProfileGiftsPage(isEligible: isEligible, makeGifts: makeGifts)
            XCTAssertEqual(ObjectIdentifier(type(of: page)), ObjectIdentifier(ViewController.self))
            XCTAssertFalse(page === gifts)
            var ready: [Bool] = []
            let disposable = page.ready.get().start(next: { ready.append($0) })
            XCTAssertEqual(ready, [true])
            disposable.dispose()
        }
        XCTAssertEqual(constructions, 0)

        let isEligible = peerMediaProfileHasGifts(namespace: Namespaces.Peer.CloudUser, isBot: false)
        XCTAssertTrue(peerMediaProfileGiftsPage(isEligible: isEligible, makeGifts: makeGifts) === gifts)
        XCTAssertEqual(constructions, 1)
    }

    func testProfileReadinessTakesFirstPeerAndUnloadedCombinedValue() {
        let peer = ValuePromise<Bool>()
        let page = ValuePromise<Bool>()
        let loaded = ValuePromise(false)
        let readiness = peerMediaProfileReadiness(peerView: peer.get(), pageData: page.get(), tabsLoaded: loaded.get())
        var first: [Bool] = []
        var values: [Bool] = []
        let firstResult = (readiness |> take(1)).start(next: { first.append($0) })
        let updates = readiness.start(next: { values.append($0) })
        defer {
            firstResult.dispose()
            updates.dispose()
        }

        page.set(false)
        XCTAssertEqual(values, [])
        peer.set(true)
        XCTAssertEqual(first, [false])
        XCTAssertEqual(values, [false])
        peer.set(false)
        loaded.set(true)
        XCTAssertEqual(first, [false])
        XCTAssertEqual(values, [false, true])
    }

    func testProfileReadinessWaitsForTheSelectedChildToEmit() {
        let page = ValuePromise<Bool>()
        var values: [Bool] = []
        let result = peerMediaProfileReadiness(peerView: .single(true), pageData: page.get(), tabsLoaded: .single(true))
            .start(next: { values.append($0) })
        defer { result.dispose() }

        XCTAssertEqual(values, [])
        page.set(false)
        XCTAssertEqual(values, [true])
    }

    func testPrewarmPrefersTheNextVisibleTabAndPairsFilesWithMedia() {
        let tabs: [PeerMediaCollectionMode] = [.members, .photoOrVideo, .file, .stories, .archiveStories]
        XCTAssertEqual(peerMediaNextLikelyTab(after: .photoOrVideo, in: tabs), .file)
        XCTAssertEqual(peerMediaNextLikelyTab(after: .file, in: tabs), .photoOrVideo)
        XCTAssertEqual(peerMediaNextLikelyTab(after: .stories, in: tabs), .archiveStories)
        XCTAssertEqual(peerMediaNextLikelyTab(after: .archiveStories, in: tabs), .stories)
        XCTAssertNil(peerMediaNextLikelyTab(after: .music, in: tabs))
        XCTAssertNil(peerMediaNextLikelyTab(after: .stories, in: [.stories]))
    }

    private func drainMainQueue() {
        let drained = expectation(description: "drain main queue")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 5)
    }

    private func waitForIdlePass() {
        let idle = expectation(description: "idle pass")
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max) { _, _ in
            idle.fulfill()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .defaultMode)
        defer { CFRunLoopObserverInvalidate(observer) }
        wait(for: [idle], timeout: 5)
    }

    func testPrewarmWaitsForReadinessAndRunsOneStepPerIdlePass() {
        var now: CFTimeInterval = 100
        PeerMediaNeighborPreparation.clock = { now }
        PeerMediaNeighborPreparation.resetIdleDeadline()
        defer {
            PeerMediaNeighborPreparation.clock = CACurrentMediaTime
            PeerMediaNeighborPreparation.resetIdleDeadline()
        }

        let preparation = PeerMediaNeighborPreparation(quietPeriod: 0.03)
        var pendingDelay: (interval: TimeInterval, fire: () -> Void, cancelled: Bool)?
        preparation.scheduleDelay = { interval, fire in
            var entry: (interval: TimeInterval, fire: () -> Void, cancelled: Bool) = (interval, fire, false)
            pendingDelay = entry
            return {
                entry.cancelled = true
                pendingDelay?.cancelled = true
            }
        }

        let page = ViewController()
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var idlePass = 0
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            idlePass += 1
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .defaultMode)
        defer { CFRunLoopObserverInvalidate(observer) }
        var steps: [PeerMediaNeighborPreparation.Step] = []
        var passes: Set<Int> = []
        preparation.schedule(after: page, in: window, prepareProfileLayout: true) { step in
            steps.append(step)
            passes.insert(idlePass)
            return true
        }
        page.ready.set(.single(false))
        drainMainQueue()
        XCTAssertNil(pendingDelay)
        XCTAssertTrue(steps.isEmpty)
        page.readyOnce()
        XCTAssertTrue(steps.isEmpty)
        drainMainQueue()

        for expectedStep in [PeerMediaNeighborPreparation.Step.load, .mount, .layout] {
            guard let scheduled = pendingDelay, !scheduled.cancelled else {
                XCTFail("expected scheduled delay before \(expectedStep)")
                return
            }
            pendingDelay = nil
            now += scheduled.interval
            scheduled.fire()
            waitForIdlePass()
        }
        XCTAssertEqual(steps, [.load, .mount, .layout])
        XCTAssertEqual(passes.count, 3)
    }

    func testPrewarmCancelsBetweenStepsAndOnRelease() {
        var now: CFTimeInterval = 200
        PeerMediaNeighborPreparation.clock = { now }
        PeerMediaNeighborPreparation.resetIdleDeadline()
        defer {
            PeerMediaNeighborPreparation.clock = CACurrentMediaTime
            PeerMediaNeighborPreparation.resetIdleDeadline()
        }

        var preparation: PeerMediaNeighborPreparation? = PeerMediaNeighborPreparation(quietPeriod: 0.01)
        var pendingDelay: (interval: TimeInterval, fire: () -> Void)?
        var cancelCount = 0
        preparation?.scheduleDelay = { interval, fire in
            pendingDelay = (interval, fire)
            return {
                cancelCount += 1
                pendingDelay = nil
            }
        }
        let page = ViewController()
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        page.readyOnce()

        var steps: [PeerMediaNeighborPreparation.Step] = []
        preparation?.schedule(after: page, in: window, prepareProfileLayout: false) { step in
            steps.append(step)
            return true
        }
        drainMainQueue()
        guard let loadDelay = pendingDelay else {
            XCTFail("expected initial prewarm delay")
            return
        }
        pendingDelay = nil
        now += loadDelay.interval
        loadDelay.fire()
        waitForIdlePass()
        XCTAssertEqual(steps, [.load])
        XCTAssertNotNil(pendingDelay)

        preparation?.cancel()
        XCTAssertEqual(cancelCount, 1)
        XCTAssertNil(pendingDelay)
        drainMainQueue()
        XCTAssertEqual(steps, [.load])

        preparation?.schedule(after: page, in: window, prepareProfileLayout: false) { step in
            steps.append(step)
            return true
        }
        drainMainQueue()
        XCTAssertNotNil(pendingDelay)
        preparation = nil
        XCTAssertEqual(cancelCount, 2)
        XCTAssertNil(pendingDelay)
        drainMainQueue()
        XCTAssertEqual(steps, [.load])
    }

    func testAnotherOpeningRenewsTheIdleDeadline() {
        var now: CFTimeInterval = 300
        PeerMediaNeighborPreparation.clock = { now }
        PeerMediaNeighborPreparation.resetIdleDeadline()
        defer {
            PeerMediaNeighborPreparation.clock = CACurrentMediaTime
            PeerMediaNeighborPreparation.resetIdleDeadline()
        }

        let first = PeerMediaNeighborPreparation(quietPeriod: 0.05)
        let second = PeerMediaNeighborPreparation(quietPeriod: 0.05)
        var firstDelay: (interval: TimeInterval, fire: () -> Void)?
        first.scheduleDelay = { interval, fire in
            firstDelay = (interval, fire)
            return { firstDelay = nil }
        }
        second.scheduleDelay = { _, _ in {} }

        let page = ViewController()
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        page.readyOnce()

        var loadedAt: CFTimeInterval?
        first.schedule(after: page, in: window, prepareProfileLayout: false) { _ in
            loadedAt = now
            return false
        }
        drainMainQueue()
        guard let initialDelay = firstDelay else {
            XCTFail("expected first opening delay")
            return
        }
        firstDelay = nil

        now += 0.02
        let secondOpeningTime = now
        second.schedule(after: page, in: window, prepareProfileLayout: false) { _ in false }
        drainMainQueue()

        now = 300 + initialDelay.interval
        initialDelay.fire()
        waitForIdlePass()
        XCTAssertNil(loadedAt)
        guard let renewedDelay = firstDelay else {
            XCTFail("expected renewed delay after second opening")
            return
        }
        XCTAssertEqual(renewedDelay.interval, 0.02, accuracy: 1e-6)
        firstDelay = nil

        now += renewedDelay.interval
        renewedDelay.fire()
        waitForIdlePass()
        XCTAssertNotNil(loadedAt)
        XCTAssertGreaterThanOrEqual((loadedAt ?? 0) - secondOpeningTime, 0.05 - 1e-9)
    }

    func testProfileFallbackFollowsLegacyOrder() {
        XCTAssertEqual(peerMediaProfileFallback(from: nil, available: [.gifts, .photoOrVideo]), .gifts)
        XCTAssertEqual(peerMediaProfileFallback(from: .file, available: [.gifts, .photoOrVideo, .saved]), .saved)
        XCTAssertEqual(peerMediaProfileFallback(from: .members, available: [.photoOrVideo, .gifts]), .gifts)
        XCTAssertNil(peerMediaProfileFallback(from: .file, available: []))
    }

    func testProfileReadyModeUsesTheRequestedFallbackOrTheInitialPage() {
        let available: [PeerMediaCollectionMode] = [.gifts, .photoOrVideo]
        XCTAssertEqual(peerMediaProfileReadyMode(requested: nil, initial: .file, fallback: .gifts, available: available), .file)
        XCTAssertEqual(peerMediaProfileReadyMode(requested: nil, initial: nil, fallback: nil, available: available), .gifts)
        XCTAssertNil(peerMediaProfileReadyMode(requested: nil, initial: nil, fallback: nil, available: []))
        XCTAssertEqual(peerMediaProfileReadyMode(requested: .file, initial: .photoOrVideo, fallback: .gifts, available: available), .gifts)
        XCTAssertEqual(peerMediaProfileReadyMode(requested: .file, initial: .photoOrVideo, fallback: nil, available: []), .file)
    }

    func testProfileSectionChoiceDistinguishesSwipesFromListUpdates() {
        let applied = ["-1", "1"]
        XCTAssertTrue(peerMediaProfileSectionIsUserChoice(currentIds: applied, appliedIds: applied))
        XCTAssertFalse(peerMediaProfileSectionIsUserChoice(currentIds: ["1", "-1"], appliedIds: applied))
        XCTAssertFalse(peerMediaProfileSectionIsUserChoice(currentIds: ["1"], appliedIds: applied))
        XCTAssertFalse(peerMediaProfileSectionIsUserChoice(currentIds: ["-1", "1", "2"], appliedIds: applied))
        XCTAssertFalse(peerMediaProfileSectionIsUserChoice(currentIds: applied, appliedIds: nil))
        XCTAssertFalse(peerMediaProfileSectionIsUserChoice(currentIds: nil, appliedIds: applied))
        XCTAssertTrue(peerMediaProfileSectionIsUserChoice(currentIds: nil, appliedIds: nil))
    }

    func testProfileTabsReportOnlyTheAttachedPageRoots() {
        let controller = ViewController()
        let bar = PeerMediaLoomTabsBar(controller: controller, tabs: .hidden, isProfileIntended: true, menuItems: { _ in [] })
        let container = SectionControllerView(frame: .zero)
        let shown = NSView()
        let neighbor = NSView()
        shown.addSubview(NSView())
        container.addSubview(shown)
        XCTAssertTrue(bar.attachedPageViews.isEmpty)

        bar.attach(container: container)
        XCTAssertEqual(bar.attachedPageViews, [shown])
        neighbor.alphaValue = 0
        container.addSubview(neighbor)
        XCTAssertEqual(bar.attachedPageViews, [shown, neighbor])
        neighbor.removeFromSuperview()
        XCTAssertEqual(bar.attachedPageViews, [shown])
    }

    func testProfileSetModeUsesFallbackAndKeepsTheRequestUntilAvailable() {
        let unloaded = peerMediaProfileMode(.file, loaded: false, available: [.file])
        XCTAssertNil(unloaded.selected)
        XCTAssertEqual(unloaded.pending, .file)

        let missing = peerMediaProfileMode(.file, loaded: true, available: [.gifts, .photoOrVideo, .saved])
        XCTAssertEqual(missing.selected, .saved)
        XCTAssertEqual(missing.pending, .file)

        let empty = peerMediaProfileMode(.file, loaded: true, available: [])
        XCTAssertNil(empty.selected)
        XCTAssertEqual(empty.pending, .file)

        let available = peerMediaProfileMode(.file, loaded: true, available: [.gifts, .photoOrVideo, .file])
        XCTAssertEqual(available.selected, .file)
        XCTAssertNil(available.pending)
    }

    func testProfileReselectDistinguishesClickFromSetMode() throws {
        let clicked = try XCTUnwrap(peerMediaProfileReselect(.file, shown: .file, clickedTab: true, hasTable: true))
        XCTAssertTrue(clicked.animated)
        XCTAssertTrue(clicked.updated)
        let requested = try XCTUnwrap(peerMediaProfileReselect(.file, shown: .file, clickedTab: false, hasTable: false))
        XCTAssertTrue(requested.animated)
        XCTAssertFalse(requested.updated)
        XCTAssertNil(peerMediaProfileReselect(.file, shown: .file, clickedTab: true, hasTable: false))
        XCTAssertNil(peerMediaProfileReselect(.file, shown: .webpage, clickedTab: false, hasTable: true))
    }

    func testProfileSubtitleSourceUsesMemberStatusAndLocalizedCounters() {
        XCTAssertEqual(peerMediaSubtitleSource(mode: .members, count: nil, isBot: false, inProfile: true), .memberStatus)
        XCTAssertEqual(peerMediaSubtitleSource(mode: .members, count: 10, isBot: false, inProfile: true), .memberStatus)
        XCTAssertEqual(peerMediaSubtitleSource(mode: .members, count: 10, isBot: false, inProfile: false), .unchanged)
        XCTAssertEqual(peerMediaSubtitleSource(mode: .file, count: 3, isBot: false, inProfile: true), .counter(L.sharedMedia.fileCount(3)))
        XCTAssertEqual(peerMediaSubtitleSource(mode: .stories, count: 2, isBot: true, inProfile: true), .counter(L.sharedMedia.botPreviewCount(2)))
        XCTAssertEqual(peerMediaSubtitleSource(mode: .file, count: nil, isBot: false, inProfile: true), .unchanged)
    }

    func testProfileEscapeClearsSelectionBeforeDelegatingOrPassing() {
        XCTAssertEqual(peerMediaProfileEscape(selecting: true, showingStoryPage: true), .clearSelection)
        XCTAssertEqual(peerMediaProfileEscape(selecting: true, showingStoryPage: false), .clearSelection)
        XCTAssertEqual(peerMediaProfileEscape(selecting: false, showingStoryPage: true), .storyPage)
        XCTAssertEqual(peerMediaProfileEscape(selecting: false, showingStoryPage: false), .pass)
    }

    func testProfilePageChangeArguments() {
        let first = peerMediaProfilePageChange(from: nil, to: .file, tabs: [.file])
        XCTAssertFalse(first.animated)
        XCTAssertFalse(first.updated)
        let switched = peerMediaProfilePageChange(from: .file, to: .gifts, tabs: [.file, .gifts])
        XCTAssertTrue(switched.animated)
        XCTAssertTrue(switched.updated)
        let removed = peerMediaProfilePageChange(from: .file, to: .gifts, tabs: [.gifts])
        XCTAssertTrue(removed.animated)
        XCTAssertFalse(removed.updated)
        let empty = peerMediaProfilePageChange(from: .file, to: nil, tabs: [])
        XCTAssertFalse(empty.animated)
        XCTAssertFalse(empty.updated)
    }

    func testProfileScrollPinning() {
        XCTAssertTrue(peerMediaProfileCanHide(searching: false, selecting: false, mode: .photoOrVideo, mediaIsAtTop: true))
        XCTAssertFalse(peerMediaProfileCanHide(searching: false, selecting: false, mode: .photoOrVideo, mediaIsAtTop: false))
        XCTAssertTrue(peerMediaProfileCanHide(searching: false, selecting: false, mode: .file, mediaIsAtTop: false))
        XCTAssertFalse(peerMediaProfileCanHide(searching: true, selecting: false, mode: .file, mediaIsAtTop: true))
        XCTAssertFalse(peerMediaProfileCanHide(searching: false, selecting: true, mode: .file, mediaIsAtTop: true))
    }

    func testProfileMemberStatusOnlineCountThreshold() {
        XCTAssertFalse(peerMediaProfileUsesRecentOnlineCount(memberCount: nil))
        XCTAssertFalse(peerMediaProfileUsesRecentOnlineCount(memberCount: 200))
        XCTAssertTrue(peerMediaProfileUsesRecentOnlineCount(memberCount: 201))
    }
}

private final class MyStoriesList: StoryListContext {
    private let values = Promise<StoryListContextState>()
    var state: Signal<StoryListContextState, NoError> { values.get() }

    func send(totalCount: Int) {
        values.set(.single(StoryListContextState(peerReference: nil, items: [], availableLanguages: [], availableFolders: [], pinnedIds: [], totalCount: totalCount, loadMoreToken: nil, isCached: false, hasCache: false, allEntityFiles: [:], isLoading: false)))
    }

    func loadMore(completion: (() -> Void)?) {
        completion?()
    }
}

private final class MyStoriesPage: ViewController, PeerMediaMyStoriesPage {
    private(set) var selecting = false
    private(set) var archiveOpens = 0
    private(set) var folderRequests = 0
    private(set) var profileItems: [ContextMenuItem] = []
    var canAddFolder = true

    func profileMenuItems(select: @escaping () -> Void) -> [ContextMenuItem] {
        profileItems = [ContextMenuItem(L.chat.contextEdit1, handler: select)]
        if canAddFolder {
            profileItems.append(ContextSeparatorItem())
            profileItems.append(ContextMenuItem(L.storyMedia.albumContextMenuAddFolder, handler: { [weak self] in
                self?.folderRequests += 1
            }))
        }
        return profileItems
    }

    func toggleSelection() {
        selecting.toggle()
    }

    func openArchive() {
        archiveOpens += 1
    }
}

