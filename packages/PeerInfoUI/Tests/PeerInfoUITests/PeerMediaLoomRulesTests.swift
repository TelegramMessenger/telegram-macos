import AppKit
import InputDataUI
import Localization
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI
import PeerInfoRules
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramLinks
import XCTest
@testable import PeerInfoUI

final class PeerMediaLoomRulesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testSelectionSurfaceUsesProfileMediaRowColours() {
        let rowTheme = PeerInfoRowTheme(
            backgroundColor: PlatformColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1),
            secondaryColor: PlatformColor(0x0000ff),
            textColor: PlatformColor(red: 1, green: 0, blue: 0, alpha: 1),
            grayTextColor: PlatformColor(red: 0, green: 1, blue: 0, alpha: 1)
        )
        XCTAssertEqual(peerMediaSelectionSurface(inProfile: true, rowTheme: rowTheme), .record([
            "background": .list([.double(0.25), .double(0.5), .double(0.75)]),
            "foreground": .string("#ff0000ff"),
            "secondary": .string("#00ff00ff"),
        ]))
        XCTAssertEqual(peerMediaSelectionSurface(inProfile: true, rowTheme: nil), .null)
        XCTAssertEqual(peerMediaSelectionSurface(inProfile: false, rowTheme: rowTheme), .null)
    }

    func testMyStoriesNavigationTotalsReuseAndMenuRouting() throws {
        XCTAssertEqual(PeerMediaMyStories.mode, .stories)
        XCTAssertEqual(PeerMediaMyStories.menuButtonIds, ["more", "select"])
        let pageObj = NSObject()
        var creations = 0
        let makePage: () -> NSObject? = { creations += 1; return pageObj }
        if case .current = PeerMediaMyStories.destination(isShowingMyStories: true, makeLoomPage: makePage) {} else { XCTFail() }
        XCTAssertEqual(creations, 0)
        if case let .loom(result) = PeerMediaMyStories.destination(isShowingMyStories: false, makeLoomPage: makePage) {
            XCTAssertTrue(result === pageObj)
        } else { XCTFail() }
        if case .unavailable = PeerMediaMyStories.destination(isShowingMyStories: false, makeLoomPage: { nil as NSObject? }) {} else { XCTFail() }

        let list = MyStoriesList()
        var totals: [Int] = []
        let sub = PeerMediaMyStories.totalCount(from: list).start(next: { totals.append($0) })
        defer { sub.dispose() }
        for count in [0, 5, 5, 1, 0] { list.send(totalCount: count) }
        XCTAssertEqual(totals, [0, 5, 1, 0])

        let account = NSObject()
        let marker = PeerMediaMyStories.Marker()
        var markerReads = 0
        func readMarker() -> PeerMediaMyStories.Marker { markerReads += 1; return marker }
        for (id, acct): (String?, AnyObject?) in [("peerinfo.other", account), (nil, account), ("peerinfo.media", NSObject()), ("peerinfo.media", nil)] {
            XCTAssertFalse(PeerMediaMyStories.isCurrentPage(screenId: id, screenAccount: acct, account: account, marker: readMarker()))
        }
        XCTAssertEqual(markerReads, 0)
        XCTAssertFalse(PeerMediaMyStories.isCurrentPage(screenId: "peerinfo.media", screenAccount: account, account: account, marker: readMarker()))
        marker.isMyStories = true
        XCTAssertTrue(PeerMediaMyStories.isCurrentPage(screenId: "peerinfo.media", screenAccount: account, account: account, marker: readMarker()))
        XCTAssertEqual(markerReads, 2)

        let (_, host) = try mountedTabs(isProfileIntended: false)
        host.set(titles: [L.peerMedia.stories], selected: 0)
        XCTAssertEqual(host.contentHeight, 0)
        XCTAssertTrue(host.view.isHidden)

        let stories = MyStoriesPage()
        let archiveStories = MyStoriesPage()
        XCTAssertNil(PeerMediaMyStories.page(in: [.archiveStories: archiveStories]))
        let page = try XCTUnwrap(PeerMediaMyStories.page(in: [.stories: stories, .archiveStories: archiveStories]))
        XCTAssertTrue(page === stories)
        let menu = PeerMediaMyStories.menu(for: page)
        XCTAssertTrue(menu.options.betterInside)
        XCTAssertEqual(menu.items.count, stories.profileItems.count + 2)
        XCTAssertTrue(menu.items.dropLast().last?.isSeparatorItem == true)
        stories.profileItems.first?.handler?()
        XCTAssertTrue(stories.selecting)
        page.toggleSelection()
        XCTAssertFalse(stories.selecting)
        stories.profileItems.last?.handler?()
        XCTAssertEqual(stories.folderRequests, 1)
        menu.items.last?.handler?()
        XCTAssertEqual(stories.archiveOpens, 1)
        XCTAssertEqual(archiveStories.archiveOpens, 0)
        stories.canAddFolder = false
        XCTAssertEqual(PeerMediaMyStories.menu(for: page).items.map(\.title), [L.chat.contextEdit1, "", L.storyMedia.contextArchive])
    }

    func testProfilePageFrameHeaderEdgeAndAttachedViews() throws {
        let bar = PeerMediaLoomTabsBar(inContent: true, isProfileIntended: true)
        XCTAssertEqual(bar.contentFrame(NSRect(x: 0, y: 64, width: 420, height: 692)), NSRect(x: 20, y: 64, width: 380, height: 692))
        bar.headerOverflow = 64
        XCTAssertEqual(bar.contentFrame(NSRect(x: 0, y: 64, width: 420, height: 692)), NSRect(x: 20, y: -64, width: 380, height: 820))
        XCTAssertEqual(bar.contentFrame(NSRect(x: 0, y: 64, width: 420, height: 622)), NSRect(x: 20, y: -64, width: 380, height: 750))

        let (edgeBar, tabs) = try mountedTabs(isProfileIntended: true)
        let host = View(frame: NSRect(x: 0, y: 0, width: 420, height: 756))
        let pages = LoomView(document: Document(nodes: [Node(kind: .vstack)]))
        let shown = NSView()
        let neighbor = NSView()
        shown.addSubview(NSView())
        pages.addSubview(shown)
        host.addSubview(pages)
        host.addSubview(tabs.view)
        tabs.view.frame = NSRect(x: 0, y: 12, width: 420, height: 64)
        XCTAssertTrue(edgeBar.attachedPageViews.isEmpty)
        edgeBar.attach(sections: pages)
        XCTAssertEqual(edgeBar.attachedPageViews.map(ObjectIdentifier.init), [shown].map(ObjectIdentifier.init))
        pages.addSubview(neighbor)
        XCTAssertEqual(edgeBar.attachedPageViews.map(ObjectIdentifier.init), [shown, neighbor].map(ObjectIdentifier.init))
        neighbor.removeFromSuperview()
        XCTAssertEqual(edgeBar.attachedPageViews.map(ObjectIdentifier.init), [shown].map(ObjectIdentifier.init))
        XCTAssertEqual(tabs.view.layer?.masksToBounds, false)
        XCTAssertEqual(edgeBar.facts.edge, .null)

        edgeBar.headerOverflow = 64
        edgeBar.isHeaderPinned = true
        guard case let .record(pinned) = edgeBar.facts.edge else { return XCTFail() }
        XCTAssertEqual(pinned["x"]?.asDouble, 20)
        XCTAssertEqual(pinned["width"]?.asDouble, 380)
        XCTAssertEqual(pinned["pinned"], .bool(true))
        edgeBar.isHeaderPinned = false
        guard case let .record(unpinned) = edgeBar.facts.edge else { return XCTFail() }
        XCTAssertEqual(unpinned["pinned"], .bool(false))
        tabs.removeFromSuperview()
        XCTAssertEqual(edgeBar.facts.edge, .null)
    }

    func testReadinessWaitsForThePeerThePageAndTheTabs() {
        let peer = ValuePromise<Bool>()
        let page = ValuePromise<Bool>()
        let loaded = ValuePromise(false)
        var values: [Bool] = []
        let watch = peerMediaProfileReadiness(peerView: peer.get(), pageData: page.get(), tabsLoaded: loaded.get()).start(next: { values.append($0) })
        defer { watch.dispose() }
        page.set(false)
        XCTAssertEqual(values, [])
        peer.set(true)
        peer.set(false)
        loaded.set(true)
        XCTAssertEqual(values, [false, true])
    }

    func testTheBundledDocumentAnswersForTheTabs() {
        XCTAssertNil(peerMediaNavigation.observe(opening: .init(mode: .file, until: 10), observedAt: 3, loaded: true, modes: [.photoOrVideo, .file], requested: nil, initial: nil).opening)
        XCTAssertEqual(peerMediaNavigation.request(.file, loaded: true, available: [.gifts, .photoOrVideo, .saved]).selected, .saved)
        XCTAssertEqual(peerMediaNavigation.reselect(.file, shown: .file, clickedTab: true, hasTable: true)?.updated, true)
        XCTAssertEqual(peerMediaNavigation.escape(selecting: false, showingStoryPage: true), .storyPage)
        XCTAssertEqual(peerMediaNavigation.changePage(from: .file, to: .gifts, tabs: [.file, .gifts]).updated, true)
    }

    func testAMainTabIsOneTheServerKnows() {
        XCTAssertEqual([PeerMediaCollectionMode.stories, .photoOrVideo, .webpage, .saved, .polls].map(\.profileTab), [.posts, .media, .links, nil, nil])
    }

    func testTheOwnerOfTheTabsIsReadFromItsPeer() {
        let own = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101))
        func owner(_ namespace: PeerId.Namespace, bot: Bool = false) -> PeerMediaOwner {
            PeerMediaOwner(PeerId(namespace: namespace, id: ._internalFromInt64Value(202)), account: own, isBot: bot, isThread: false, isProfile: true)
        }
        for (namespace, bot, gifts, members, directory) in [
            (Namespaces.Peer.CloudUser, false, true, false, true), (Namespaces.Peer.CloudUser, true, false, false, true), (Namespaces.Peer.CloudChannel, false, true, true, true),
            (Namespaces.Peer.CloudGroup, false, false, true, true), (Namespaces.Peer.SecretChat, false, false, false, false),
        ] {
            let result = owner(namespace, bot: bot)
            XCTAssertEqual([result.hasProfileGifts, result.queryPlan().needsMembers, result.hasMediaDirectory, result.hasArchive], [gifts, members, directory, false])
        }
        XCTAssertTrue(PeerMediaOwner(own, account: own, isBot: false, isThread: false, isProfile: true).hasArchive)
    }
}

private final class MyStoriesList: StoryListContext {
    private let values = Promise<StoryListContextState>()
    var state: Signal<StoryListContextState, NoError> { values.get() }
    func send(totalCount: Int) {
        values.set(.single(StoryListContextState(peerReference: nil, items: [], availableLanguages: [], availableFolders: [], pinnedIds: [], totalCount: totalCount, loadMoreToken: nil, isCached: false, hasCache: false, allEntityFiles: [:], isLoading: false)))
    }
    func loadMore(completion: (() -> Void)?) { completion?() }
}

private final class MyStoriesPage: LoomScreenHost, PeerMediaMyStoriesPage {
    private(set) var selecting = false
    private(set) var archiveOpens = 0
    private(set) var folderRequests = 0
    private(set) var profileItems: [ContextMenuItem] = []
    var canAddFolder = true
    func profileMenuItems(select: @escaping () -> Void) -> [ContextMenuItem] {
        profileItems = [ContextMenuItem(L.chat.contextEdit1, handler: select)]
        if canAddFolder {
            profileItems += [ContextMenuItem.separator(), ContextMenuItem(L.storyMedia.albumContextMenuAddFolder, handler: { [weak self] in self?.folderRequests += 1 })]
        }
        return profileItems
    }
    func toggleSelection() { selecting.toggle() }
    func openArchive() { archiveOpens += 1 }
}

private func mountedTabs(isProfileIntended: Bool) throws -> (PeerMediaLoomTabsBar, LoomSectionsBar) {
    let controller = try LoomScreenController(PeerInfoLoomPage.source, environment: testLightEnvironment())
    let bar = PeerMediaLoomTabsBar(inContent: true, isProfileIntended: isProfileIntended)
    return (bar, bar.mount(in: controller))
}
