import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxX11ScreenSharingTests: XCTestCase {
    private final class System: LinuxX11ShareSystem {
        var monitors: [LinuxX11ShareMonitor] = []
        var windows: [LinuxX11ShareWindow] = []
        var willRead: () -> Void = {}

        func read() -> (monitors: [LinuxX11ShareMonitor], windowsFromFrontToBack: [LinuxX11ShareWindow]) {
            willRead()
            return (monitors, windows)
        }
    }

    private let system = System()
    private var read: (() -> Void)?
    private var reading = 0
    private lazy var sharing = LinuxX11ScreenSharing(system: system, ownProcess: 1, schedule: { [weak self] action in
        self?.read = action
        self?.reading += 1
        return PlatformBlockObservation { self?.reading -= 1 }
    })

    private func monitor(_ number: Int, _ name: String, x: Double, width: Double = 1920, height: Double = 1080, isPrimary: Bool = false) -> LinuxX11ShareMonitor {
        LinuxX11ShareMonitor(number: number, monitor: LinuxMonitor(name: name, geometry: LinuxRect(x: x, y: 0, width: width, height: height), isPrimary: isPrimary))
    }

    private func window(_ number: UInt32, name: String? = nil) -> LinuxX11ShareWindow {
        LinuxX11ShareWindow(number: number, processIdentifier: 2, name: name ?? "Window \(number)", width: 800, height: 600)
    }

    private func screen(_ number: Int, _ title: String, width: Int = 1920, height: Int = 1080) -> PlatformShareSource {
        PlatformShareSource(id: "desktop_capturer_screen_\(number)", kind: .screen, title: title, pixelWidth: width, pixelHeight: height)
    }

    private func source(_ number: UInt32, title: String? = nil) -> PlatformShareSource {
        PlatformShareSource(id: "desktop_capturer_window_\(number)", kind: .window, title: title ?? "Window \(number)", pixelWidth: 800, pixelHeight: 600)
    }

    private func finishDelivery() {
        let delivered = expectation(description: "The main queue is empty")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 10)
    }

    func testScreensAreNamedAndOrderedAsThoseOfPlatformScreens() {
        system.monitors = [
            monitor(303, "DP-2", x: 2560, width: 1920), monitor(101, "DP-1", x: 0, width: 2560, height: 1440, isPrimary: true),
            monitor(404, "off", x: 0, width: 0), monitor(202, "HDMI-1", x: -1280, width: 1280),
        ]
        XCTAssertEqual(sharing.sources(), [screen(101, "Screen 1", width: 2560, height: 1440), screen(202, "Screen 2", width: 1280), screen(303, "Screen 3")])
        XCTAssertEqual(sharing.sources().map(\.pixelWidth), LinuxDisplayLayout(system.monitors.map(\.monitor)).screens.map { Int($0.frame.width) })
        system.monitors = [monitor(0, "", x: 0)]
        XCTAssertEqual(sharing.sources(), [screen(0, "Screen")])
        system.monitors = []
        XCTAssertEqual(sharing.sources(), [])
    }

    func testOnlyWindowsOfTheTaskbarThatTheEngineCanTakeAreListed() {
        func listed(_ change: (inout LinuxX11ShareWindow) -> Void = { _ in }) -> PlatformShareSource? {
            var window = self.window(7)
            change(&window)
            system.windows = [window]
            return sharing.sources().first
        }
        XCTAssertEqual(listed(), source(7))
        XCTAssertNil(listed { $0.number = 0 })
        XCTAssertNil(listed { $0.isShown = false })
        XCTAssertNil(listed { $0.processIdentifier = 1 })
        XCTAssertEqual(listed { $0.processIdentifier = nil }, source(7))
        XCTAssertNil(listed { $0.width = 0 })
        XCTAssertNil(listed { $0.height = 0 })
        XCTAssertNil(listed { $0.skipsTaskbar = true })
        XCTAssertNil(listed { $0.isOfNormalType = false })
        for desktopElement in ["gnome-panel", "desktop_window"] {
            XCTAssertNil(listed { $0.instanceName = desktopElement })
            XCTAssertEqual(listed { ($0.instanceName, $0.isOfNormalType) = (desktopElement, true) }, source(7))
        }
        XCTAssertNil(listed { $0.name = "" })
        XCTAssertNil(listed { $0.name = " \t" })
        XCTAssertNil(listed { ($0.name, $0.fullName) = ("", "Notes") })
        XCTAssertEqual(listed { $0.fullName = "Заметки" }, source(7, title: "Заметки"))
    }

    func testTheListHasScreensFirstThenWindowsFromFrontToBack() {
        system.monitors = [monitor(5, "screen", x: 0)]
        system.windows = [window(30), window(10), window(20)]
        XCTAssertEqual(sharing.sources(), [screen(5, "Screen"), source(30), source(10), source(20)])
        XCTAssertNil(sharing.preview(of: source(30).id, PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 0.5, showsCursor: false)))
    }

    func testObserversHearOnlyAboutChangesAndWindowsKeepTheirPlaces() throws {
        var lists: [[PlatformShareSource]] = []
        let observation = sharing.observeSources {
            XCTAssertTrue(Thread.isMainThread)
            lists.append($0)
        }
        XCTAssertEqual(reading, 1)
        let read = try XCTUnwrap(read)
        func update(_ windows: [LinuxX11ShareWindow]) {
            system.windows = windows
            read()
            finishDelivery()
        }
        update([window(1), window(2)])
        update([window(2), window(1)])
        XCTAssertEqual(lists, [[source(1), source(2)]])
        update([window(3), window(2, name: "Renamed")])
        XCTAssertEqual(lists.last, [source(2, title: "Renamed"), source(3)])
        XCTAssertEqual(lists.count, 2)
        observation.cancel()
        XCTAssertEqual(reading, 0)
        update([])
        XCTAssertEqual(lists.count, 2)
    }

    func testTheListIsReadOffTheMainThread() {
        system.windows = [window(1)]
        system.willRead = { XCTAssertFalse(Thread.isMainThread) }
        let delivered = expectation(description: "The list is delivered")
        let observation = LinuxX11ScreenSharing(system: system, ownProcess: 9).observeSources { [expected = source(1)] in
            XCTAssertEqual($0, [expected])
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 10)
        observation.cancel()
    }

    func testOnlyALocalX11SessionIsRead() {
        func display(_ environment: [String: String]) -> LinuxX11Display? { LinuxX11Display(environment: environment) }
        XCTAssertEqual(display(["DISPLAY": ":0"])?.socketPath, "/tmp/.X11-unix/X0")
        XCTAssertEqual(display(["DISPLAY": ":12.1", "XDG_SESSION_TYPE": "x11"])?.socketPath, "/tmp/.X11-unix/X12")
        XCTAssertEqual(display(["DISPLAY": ":12.1"])?.screen, 1)
        XCTAssertEqual(display(["DISPLAY": "unix:3"])?.number, 3)
        XCTAssertNotNil(display(["DISPLAY": ":0", "XDG_SESSION_TYPE": "wayland"]))
        XCTAssertNotNil(display(["DISPLAY": ":0", "WAYLAND_DISPLAY": "wayland-0"]))
        XCTAssertNil(display(["DISPLAY": ":0", "XDG_SESSION_TYPE": "wayland", "WAYLAND_DISPLAY": "wayland-0"]))
        for name in ["", "0", "host:0", "localhost:10.0", ":", ":x", ":-1"] {
            XCTAssertNil(display(["DISPLAY": name]), name)
        }
        XCTAssertNil(display([:]))
    }

    func testPropertiesAreReadAsTheTextOfTheirType() {
        let latin1: [UInt8] = [0x43, 0x61, 0x66, 0xe9, 0, 0x58], utf8 = [UInt8]("Café\0X".utf8)
        XCTAssertEqual(LinuxX11Display.text(latin1[...], isLatin1: true), "Café")
        XCTAssertEqual(LinuxX11Display.text(utf8[...]), "Café")
        XCTAssertEqual(LinuxX11Display.text([]), "")
    }

    func testTheCookieOfTheDisplayIsFound() throws {
        let display = try XCTUnwrap(LinuxX11Display(environment: ["DISPLAY": ":7"]))
        func entry(_ family: Int, _ address: String, _ number: String, _ name: String, _ data: [UInt8]) -> [UInt8] {
            [[UInt8](address.utf8), [UInt8](number.utf8), [UInt8](name.utf8), data].reduce([UInt8(family >> 8), UInt8(family & 0xff)]) {
                $0 + [UInt8($1.count >> 8), UInt8($1.count & 0xff)] + $1
            }
        }
        let name = "MIT-MAGIC-COOKIE-1", host = [UInt8]("home".utf8)
        let others = entry(256, "home", "8", name, [1]) + entry(256, "away", "7", name, [2]) + entry(256, "home", "7", "XDM-AUTHORIZATION-1", [3])
        XCTAssertEqual(display.cookie(in: others + entry(256, "home", "7", name, [4, 5]), host: host).data, [4, 5])
        XCTAssertEqual(display.cookie(in: others + entry(0xffff, "", "", name, [6]), host: host).data, [6])
        XCTAssertEqual(display.cookie(in: others, host: host).data, [])
        XCTAssertEqual(display.cookie(in: others, host: host).name, [])
        let whole = entry(256, "home", "7", name, [4, 5])
        for length in 0 ..< whole.count {
            XCTAssertEqual(display.cookie(in: Array(whole.prefix(length)), host: host).data, [])
        }
    }
}
