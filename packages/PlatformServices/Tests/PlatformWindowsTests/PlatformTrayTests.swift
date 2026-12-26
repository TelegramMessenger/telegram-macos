import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class PlatformTrayTests: XCTestCase {
    private final class Item: PlatformStatusItem {
        var onActivate: (() -> Void)?
        var onMenuAction: ((String) -> Void)?
        var icons: [PlatformStatusIcon?] = [] { didSet { changed?.fulfill() } }
        var tooltips: [String?] = []
        var menus: [[PlatformStatusMenuItem]] = []
        var titles: [[String]] { menus.map { $0.map(\.title) } }
        var removals = 0

        var changed: XCTestExpectation?
        func setIcon(_ icon: PlatformStatusIcon?) { icons.append(icon) }
        func setTooltip(_ tooltip: String?) { tooltips.append(tooltip) }
        func setMenu(_ menu: [PlatformStatusMenuItem]) { menus.append(menu) }
        func remove() { removals += 1 }
    }

    private let host = WindowsApplicationTests.Host(), item = Item(), center = NotificationCenter()
    private lazy var application = WindowsApplication(host: host, center: center)
    private let icon = PlatformStatusIcon(name: "app", isTemplate: false)

    private lazy var tray = makeTray()
    private func makeTray() -> PlatformTray {
        host.status = item
        return PlatformTray(title: "App", icon: icon, application: application, center: center) { [application] in
            PlatformStatusMenu(accounts: [], isLocked: false, window: .window(show: "Show", hide: "Hide", of: application, isShown: { application.isVisible }) {
                application.activate(ignoringOtherApps: false)
            }, quit: PlatformStatusMenuRow("Quit") { application.terminate() })
        }
    }

    private func run(_ tray: PlatformTray, _ body: @escaping () -> Void) {
        host.loop = { _, _ in body() }
        withExtendedLifetime(tray) { application.run() }
    }

    func testTheIconIsShownOnceWhileTheSettingIsOn() {
        run(tray) { [tray, item, icon] in
            tray.refresh()
            tray.show(false)
            XCTAssertEqual([item.icons.count, item.tooltips.count, item.menus.count, item.removals], [0, 0, 0, 0])
            tray.show(true)
            tray.show(true)
            XCTAssertEqual(item.icons, [icon])
            XCTAssertEqual(item.tooltips, ["App"])
            XCTAssertEqual(item.menus, [[PlatformStatusMenuItem(id: "window", title: "Hide"), PlatformStatusMenuItem(id: "quit", title: "Quit")]])
            tray.show(false)
            tray.refresh()
            XCTAssertEqual(item.removals, 1)
            XCTAssertEqual(item.menus.count, 1)
        }
    }

    func testANewIconIsSetUpAgain() {
        let second = Item()
        run(tray) { [tray, host, icon] in
            tray.show(true)
            tray.show(false)
            host.status = second
            tray.show(true)
            XCTAssertEqual(second.icons, [icon])
            XCTAssertEqual(second.titles, [["Hide", "Quit"]])
            second.onActivate?()
            XCTAssertEqual(host.activations, [true])
            second.onMenuAction?("window")
            XCTAssertEqual(host.hides, 1)
        }
    }

    func testTheIconComesAndGoesWithTheProgram() {
        tray.show(true)
        XCTAssertEqual(item.icons, [])
        run(tray) { [item, icon] in
            XCTAssertEqual(item.icons, [icon])
            XCTAssertEqual(item.titles, [["Hide", "Quit"]])
            XCTAssertEqual(item.removals, 0)
        }
        XCTAssertEqual(item.removals, 1)
        tray.show(true)
        XCTAssertEqual(item.icons, [icon])
    }

    func testAProgramThatStartsWithTheSettingOffShowsNoIcon() {
        tray.show(true)
        tray.show(false)
        run(tray) { [item] in XCTAssertEqual(item.icons, []) }
        XCTAssertEqual(item.removals, 0)
    }

    func testQuitRemovesTheIcon() {
        run(tray) { [tray, host, item] in
            tray.show(true)
            item.onMenuAction?("quit")
            XCTAssertEqual(host.quits, 1)
            XCTAssertEqual(item.removals, 1)
        }
        XCTAssertEqual(item.removals, 1)
    }

    func testTheNewestBadgeOrSharingChangesThePictureOnce() {
        let folder = FileManager.default.temporaryDirectory, gate = DispatchSemaphore(value: 0)
        run(tray) { [tray, application, item, icon] in
            var drawn = 0
            func shown(_ badges: ClosedRange<UInt8>, sharing: Bool, timeout: TimeInterval = 3) -> Data? {
                let ready = XCTestExpectation(description: "picture")
                item.changed = ready
                for badge in badges {
                    application.dockBadgeLabel = "\(badge)"
                    tray.update(in: folder, sharing: sharing) {
                        if drawn == 0 { gate.wait() }
                        drawn += 1
                        return Data([badge])
                    }
                }
                gate.signal()
                guard XCTWaiter.wait(for: [ready], timeout: timeout) == .completed else { return nil }
                return try? Data(contentsOf: URL(fileURLWithPath: item.icons.last??.name ?? ""))
            }
            tray.show(true)
            XCTAssertEqual(shown(1...12, sharing: false), Data([12]))
            XCTAssertLessThanOrEqual(drawn, 2)
            XCTAssertNil(shown(12...12, sharing: false, timeout: 0.3))
            XCTAssertEqual(shown(13...13, sharing: true), Data([13]))
            XCTAssertNil(shown(14...14, sharing: true, timeout: 0.3))
            application.dockBadgeLabel = nil
            tray.update(in: folder, sharing: false) { nil }
            XCTAssertEqual(item.icons.count, 4)
            XCTAssertEqual(item.icons.last!, icon)
            let gone = NSPredicate { _, _ in !item.icons.contains { FileManager.default.fileExists(atPath: $0?.name ?? "") } }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: nil)], timeout: 3), .completed)
        }
    }

    func testTheTooltipShowsTheTextOfTheBadge() {
        run(tray) { [tray, application, item] in
            application.dockBadgeLabel = "5"
            tray.show(true)
            for badge in ["12", "", nil] {
                application.dockBadgeLabel = badge
                tray.refreshTooltip()
            }
            XCTAssertEqual(item.tooltips, ["App (5)", "App (12)", "App", "App"])
            XCTAssertEqual(item.menus.count, 1)
            application.dockBadgeLabel = "3"
            tray.refresh()
            XCTAssertEqual(item.tooltips.last, "App (3)")
            XCTAssertEqual(item.menus.count, 2)
        }
    }

    func testTheMenuFollowsTheWindow() {
        run(tray) { [tray, application, host, item] in
            tray.show(true)
            item.onMenuAction?("window")
            XCTAssertEqual(host.hides, 1)
            application.dockBadgeLabel = "5"
            application.update(active: false, hidden: true)
            XCTAssertEqual(item.titles.last, ["Show", "Quit"])
            XCTAssertEqual(item.tooltips.last, "App (5)")
            item.onMenuAction?("window")
            XCTAssertEqual(host.hides, 1)
            XCTAssertEqual(host.activations, [false])
            application.update(active: false, hidden: false)
            XCTAssertEqual(item.titles.last, ["Hide", "Quit"])
            host.windows = []
            application.occlusionChanged()
            XCTAssertEqual(item.titles.last, ["Show", "Quit"])
        }
    }

    func testAClickOnTheIconBringsTheWindowToTheFront() {
        run(tray) { [tray, application, host, item] in
            tray.show(true)
            item.onActivate?()
            application.update(active: false, hidden: true)
            item.onActivate?()
            XCTAssertEqual(host.activations, [true, true])
            XCTAssertEqual(host.hides, 0)
        }
    }

    func testTheWindowRowDoesWhatTheWindowNeedsNow() {
        for wasShown in [true, false] {
            var isShown = wasShown, shows = 0
            let host = WindowsApplicationTests.Host()
            let row = PlatformStatusMenuRow.window(show: "Show", hide: "Hide", of: WindowsApplication(host: host, center: center), isShown: { isShown }) { shows += 1 }
            let menu = PlatformStatusMenu(call: [row])
            isShown.toggle()
            XCTAssertEqual(menu.items.map(\.title), [wasShown ? "Hide" : "Show"])
            menu.choose("call 0")
            XCTAssertEqual([shows, host.hides], wasShown ? [1, 0] : [0, 1])
        }
    }

    func testWithoutATrayNothingIsBuilt() {
        var built = 0
        let tray = PlatformTray(title: "App", icon: icon, application: application, center: center) {
            built += 1
            return nil
        }
        run(tray) { [tray, application] in
            tray.show(true)
            tray.refresh()
            application.occlusionChanged()
            XCTAssertEqual(built, 0)
        }
    }

    func testAClosedTrayStopsFollowingTheWindow() {
        var tray: PlatformTray? = makeTray()
        host.loop = { [application, item] _, _ in
            tray?.show(true)
            tray = nil
            XCTAssertEqual(item.removals, 1)
            application.occlusionChanged()
            XCTAssertEqual(item.menus.count, 1)
        }
        application.run()
    }
}
