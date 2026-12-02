import AppKit
import SwiftSignalKit
import XCTest
@testable import TGUIKit
@testable import ChatListUI

final class MainTabSlotsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        suite = "MainTabSlotsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private static let image: CGImage = {
        let context = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.gray.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        return context.makeImage()!
    }()

    private final class Pages {
        var pages: [MainTab: ViewController] = [:]
        let assistant = ViewController()
        var showsAssistant = false

        init() {
            for tab in MainTab.allCases {
                let page = ViewController()
                page.bar = .init(height: 0)
                pages[tab] = page
            }
            assistant.bar = .init(height: 0)
        }

        func controller(_ tab: MainTab) -> ViewController {
            if tab == .contacts && showsAssistant {
                return assistant
            }
            return pages[tab]!
        }

        func tab(of controller: ViewController) -> MainTab? {
            if controller === assistant {
                return .contacts
            }
            return pages.first(where: { $0.value === controller })?.key
        }
    }

    private func makeHost() -> MainTabContainerHost {
        let host = MainTabContainerHost()
        host.bar = .init(height: 0)
        host._frameRect = NSMakeRect(0, 0, 380, 700)
        host.loadViewIfNeeded()
        return host
    }

    private func makeItem(_ controller: ViewController) -> TabItem {
        return TabItem(image: MainTabSlotsTests.image, selectedImage: MainTabSlotsTests.image, controller: controller)
    }

    private func makeSlots(host: MainTabContainerHost, pages: Pages) -> MainTabSlots {
        return MainTabSlots(container: host, order: MainTabOrder(defaults: defaults), controller: { [weak pages] in
            pages?.controller($0)
        }, makeTab: { [weak pages, weak self] tab in
            guard let pages, let self else { return nil }
            return self.makeItem(pages.controller(tab))
        })
    }

    private func shown(_ host: MainTabContainerHost, _ pages: Pages) -> [MainTab] {
        return (0 ..< host.count).compactMap { pages.tab(of: host.tab(at: $0).controller) }
    }

    private func assertUnique(_ host: MainTabContainerHost, file: StaticString = #filePath, line: UInt = #line) {
        let ids = (0 ..< host.count).map { ObjectIdentifier(host.tab(at: $0).controller) }
        XCTAssertEqual(Set(ids).count, ids.count, "a controller is in the tab bar twice", file: file, line: line)
        let keys = (0 ..< host.count).map { MainTabBarModel.key(host.tab(at: $0)) }
        XCTAssertEqual(Set(keys).count, keys.count, file: file, line: line)
        XCTAssertEqual(host.surface.anchors.count, host.count, file: file, line: line)
    }

    private func saveOwnerOrder() {
        defaults.set(["contacts", "calls", "chats", "news", "settings"], forKey: MainTabOrder.defaultsKey)
    }

    private final class Shell: GenericViewController<View> {
        let host: MainTabContainerHost
        let slots: MainTabSlots
        let newsFeed: Signal<Bool, NoError>
        private let newsDisposable = MetaDisposable()
        private(set) var newsBeforeInstall: [Bool] = []

        init(host: MainTabContainerHost, slots: MainTabSlots, newsFeed: Signal<Bool, NoError>) {
            self.host = host
            self.slots = slots
            self.newsFeed = newsFeed
            super.init(frame: NSMakeRect(0, 0, 380, 700))
            bar = .init(height: 0)
        }

        deinit {
            newsDisposable.dispose()
        }

        override func loadView() {
            super.loadView()
            slots.install(showsNews: true, showsContactsSlot: true)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            newsDisposable.set((newsFeed |> deliverOnMainQueue).start(next: { [weak self] show in
                guard let self else { return }
                if !self.slots.isInstalled {
                    self.newsBeforeInstall.append(show)
                }
                self.slots.setVisible(.news, show)
            }))
        }
    }

    func testNewsDeliveredFromViewDidLoadInsideLoadViewIsShownOnceInItsSlot() {
        saveOwnerOrder()
        let pages = Pages()
        let host = makeHost()
        let slots = makeSlots(host: host, pages: pages)
        let shell = Shell(host: host, slots: slots, newsFeed: .single(true))
        shell.loadViewIfNeeded()
        XCTAssertEqual(shell.newsBeforeInstall, [true])
        slots.setVisible(.contacts, true)
        slots.setVisible(.calls, false)
        XCTAssertEqual(shown(host, pages), [.contacts, .chats, .news, .settings])
        assertUnique(host)
    }

    func testTheOldSequenceNoLongerDuplicatesNewsInTheContainer() {
        saveOwnerOrder()
        let pages = Pages()
        let host = makeHost()
        let order = MainTabOrder(defaults: defaults)
        let isShown: (MainTab) -> Bool = { host.index(of: pages.controller($0)) != nil }
        let early = order.insertionIndex(of: .news, isShown: isShown)
        XCTAssertEqual(early, 0)
        host.insert(tab: makeItem(pages.controller(.news)), at: early!)
        order.initialTabs(showsNews: true, showsContactsSlot: true).forEach { host.add(tab: makeItem(pages.controller($0))) }
        XCTAssertEqual(host.count, 5)
        XCTAssertEqual(shown(host, pages), [.news, .contacts, .calls, .chats, .settings])
        assertUnique(host)
    }

    func testVisibilityBeforeInstallOverridesTheLaunchFlags() {
        let pages = Pages()
        let host = makeHost()
        let slots = makeSlots(host: host, pages: pages)
        slots.setVisible(.news, false)
        slots.setVisible(.calls, false)
        slots.setVisible(.contacts, true)
        XCTAssertEqual(host.count, 0)
        slots.install(showsNews: true, showsContactsSlot: false)
        XCTAssertEqual(shown(host, pages), [.contacts, .chats, .settings])
        slots.install(showsNews: true, showsContactsSlot: true)
        XCTAssertEqual(shown(host, pages), [.contacts, .chats, .settings])
        assertUnique(host)
    }

    func testShowingAndHidingKeepsTheSavedSlots() {
        saveOwnerOrder()
        let pages = Pages()
        let host = makeHost()
        let slots = makeSlots(host: host, pages: pages)
        slots.install(showsNews: false, showsContactsSlot: false)
        XCTAssertEqual(shown(host, pages), [.calls, .chats, .settings])
        slots.setVisible(.news, true)
        slots.setVisible(.news, true)
        slots.setVisible(.contacts, true)
        slots.setVisible(.calls, false)
        XCTAssertEqual(shown(host, pages), [.contacts, .chats, .news, .settings])
        slots.setVisible(.calls, true)
        XCTAssertEqual(shown(host, pages), [.contacts, .calls, .chats, .news, .settings])
        assertUnique(host)
    }

    func testHidingTheSelectedTabFallsBackToChats() {
        let pages = Pages()
        let host = makeHost()
        let slots = makeSlots(host: host, pages: pages)
        slots.install(showsNews: true, showsContactsSlot: true)
        host.select(index: slots.index(of: .news)!)
        XCTAssertTrue(host.current === pages.controller(.news))
        slots.setVisible(.news, false)
        XCTAssertTrue(host.current === pages.controller(.chats))
        XCTAssertNil(slots.index(of: .news))
        assertUnique(host)
    }

    func testAssistantTakesTheContactsSlotInPlace() {
        saveOwnerOrder()
        let pages = Pages()
        let host = makeHost()
        let slots = makeSlots(host: host, pages: pages)
        slots.install(showsNews: true, showsContactsSlot: true)
        slots.setVisible(.contacts, false)
        pages.showsAssistant = true
        slots.setVisible(.contacts, true)
        XCTAssertTrue(host.tab(at: 0).controller === pages.assistant)
        XCTAssertNil(host.index(of: pages.pages[.contacts]!))
        XCTAssertEqual(shown(host, pages), [.contacts, .calls, .chats, .news, .settings])
        assertUnique(host)
    }

    func testReorderIsSavedWithHiddenTabsKeptInTheirSlots() {
        saveOwnerOrder()
        let pages = Pages()
        let host = makeHost()
        let slots = makeSlots(host: host, pages: pages)
        host.didReorderTabs = { slots.saveOrder() }
        slots.install(showsNews: true, showsContactsSlot: true)
        slots.setVisible(.calls, false)
        host.moveTab(from: slots.index(of: .news)!, to: 0)
        XCTAssertEqual(shown(host, pages), [.news, .contacts, .chats, .settings])
        XCTAssertEqual(defaults.stringArray(forKey: MainTabOrder.defaultsKey), ["news", "calls", "contacts", "chats", "settings"])
        let reloaded = MainTabOrder(defaults: defaults)
        XCTAssertEqual(reloaded.initialTabs(showsNews: true, showsContactsSlot: true), [.news, .calls, .contacts, .chats, .settings])
        assertUnique(host)
    }

    func testContainerRefusesASecondTabForTheSameController() {
        let host = makeHost()
        let first = ViewController()
        let second = ViewController()
        host.add(tab: makeItem(first))
        host.add(tab: makeItem(second))
        host.add(tab: makeItem(first))
        host.insert(tab: makeItem(second), at: 0)
        XCTAssertEqual(host.count, 2)
        host.replace(tab: makeItem(second), at: 0)
        XCTAssertTrue(host.tab(at: 0).controller === first)
        let refreshed = makeItem(first)
        host.replace(tab: refreshed, at: 0)
        XCTAssertTrue(host.tab(at: 0) === refreshed)
        let third = ViewController()
        host.replace(tab: makeItem(third), at: 1)
        XCTAssertTrue(host.tab(at: 1).controller === third)
        XCTAssertEqual(host.count, 2)
        assertUnique(host)
    }

    func testEveryStructuralChangeIsReported() {
        let host = makeHost()
        var changes = 0
        host.didChangeTabs = { changes += 1 }
        let pages = (0 ..< 3).map { _ in ViewController() }
        pages.forEach { host.add(tab: makeItem($0)) }
        XCTAssertEqual(changes, 3)
        host.add(tab: makeItem(pages[0]))
        XCTAssertEqual(changes, 3)
        host.replace(tab: makeItem(pages[1]), at: 1)
        XCTAssertEqual(changes, 4)
        host.moveTab(from: 0, to: 2)
        XCTAssertEqual(changes, 5)
        host.moveTab(from: 1, to: 1)
        XCTAssertEqual(changes, 5)
        host.remove(at: 0)
        XCTAssertEqual(changes, 6)
        host.remove(at: 7)
        XCTAssertEqual(changes, 6)
    }

    func testTitlesFollowTheTabsAfterEveryChange() {
        let pages = Pages()
        let host = makeHost()
        let slots = makeSlots(host: host, pages: pages)
        host.didChangeTabs = {
            for index in 0 ..< host.count {
                let title = pages.tab(of: host.tab(at: index).controller)?.rawValue ?? ""
                host.tab(at: index).accessibilityTitle = title
                host.control(for: index).toolTip = title
            }
        }
        slots.install(showsNews: true, showsContactsSlot: true)
        slots.setVisible(.calls, false)
        host.moveTab(from: slots.index(of: .news)!, to: 0)
        slots.setVisible(.contacts, false)
        let expected = shown(host, pages).map(\.rawValue)
        XCTAssertEqual(expected, ["news", "chats", "settings"])
        XCTAssertEqual((0 ..< host.count).map { host.control(for: $0).toolTip ?? "" }, expected)
        XCTAssertEqual((0 ..< host.count).map { host.tab(at: $0).accessibilityTitle ?? "" }, expected)
    }
}
