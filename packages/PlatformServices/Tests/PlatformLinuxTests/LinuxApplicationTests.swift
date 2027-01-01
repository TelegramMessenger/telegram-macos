import Foundation
import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class LinuxApplicationTests: XCTestCase {
    private final class Window: PlatformNamedWindow { let name = "chat" }

    final class Host: StandInApplicationHost, LinuxApplicationHost {
        var loop: ((Host, LinuxApplication) -> Void)?
        var activations: [Bool] = []
        var writes = 0
        var badge: String? { didSet { writes += 1 } }
        var windowChanged: ((PlatformWindowEvent) -> Void)?
        init() {
            super.init(name: "Linux", appearance: .dark)
            windows = [Window()]
        }
        func run(_ application: LinuxApplication) { loop?(self, application) }
        func activate(force: Bool) { activations.append(force) }
        override func hide() { windows.removeAll() }
        func requestAttention(critical: Bool) -> Int { critical ? 2 : 1 }
        func windowState(_ window: AnyObject) -> PlatformWindowState {
            PlatformWindowState(isKey: window === windows.first, isVisible: windows.contains { $0 === window })
        }
        func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
            windowChanged = { if events.contains($0) { handler($0) } }
            return PlatformBlockObservation { [weak self] in self?.windowChanged = nil }
        }
        override func relaunchAfterExit() throws { quits += 1 }
    }

    func testDesktopRequests() {
        let host = Host(), app = LinuxApplication(host: host)
        app.activateCooperatively()
        app.activate(ignoringOtherApps: true)
        XCTAssertEqual(host.activations, [false, true])
        XCTAssertFalse(app.isActive)
        XCTAssertEqual(app.requestUserAttention(.critical), 2)
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = nil
        XCTAssertEqual(host.writes, 2)
        XCTAssertEqual(app.systemColor(.red, appearance: nil), PlatformColor(red: 0, green: 0, blue: 0))
        XCTAssertEqual(app.systemColor(.red, appearance: .light), PlatformColor(red: 1, green: 0, blue: 0))
    }

    func testOnlyAWindowOnX11TakesAnotherIcon() {
        let name = "WAYLAND_DISPLAY", before = ProcessInfo.processInfo.environment[name], app = LinuxApplication(host: Host())
        defer { if let before { setenv(name, before, 1) } else { unsetenv(name) } }
        let answers = ["", "wayland-0"].map { (value: String) in setenv(name, value, 1) == 0 && app.canChangeIcon }
        unsetenv(name)
        XCTAssertEqual(answers + [app.canChangeIcon], [true, false, true])
    }
}
