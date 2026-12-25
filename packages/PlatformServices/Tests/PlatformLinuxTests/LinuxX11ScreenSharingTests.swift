import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxX11ScreenSharingTests: XCTestCase {
    private final class System: LinuxX11ShareSystem {
        var monitors: [LinuxX11ShareMonitor] = []
        var windows: [LinuxX11ShareWindow] = []
        var willRead: () -> Void = {}
        var picture: LinuxX11SharePicture?
        var asked: [String] = []

        func read() -> (monitors: [LinuxX11ShareMonitor], windowsFromFrontToBack: [LinuxX11ShareWindow]) {
            willRead()
            return (monitors, windows)
        }

        func pictures(of source: (kind: PlatformShareSource.Kind, number: UInt32), _ settings: PlatformSharePreviewSettings, active: @escaping () -> Bool) -> () -> LinuxX11SharePicture? {
            asked.append("\(source.kind) \(source.number) \(settings.maximumWidth)x\(settings.maximumHeight)")
            return { [unowned self] in active() ? picture : nil }
        }
    }

    private final class Surface: PlatformVideoSurface {
        var shown: [PlatformVideoFrame] = []
        var clears = 0
        func show(_ frame: PlatformVideoFrame) { shown.append(frame) }
        func clear() { clears += 1 }
    }

    private let system = System()
    private var read: (() -> Void)?
    private var reading = 0
    private lazy var sharing = LinuxX11ScreenSharing(system: system, ownProcess: 1, schedule: { [weak self] action in
        self?.read = action
        self?.reading += 1
        return PlatformBlockObservation { self?.reading -= 1 }
    })

    private let surface = Surface()
    private let content = NSObject()
    private let settings = PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 0.5, showsCursor: false)
    private var takePicture: (() -> Void)?
    private var intervals: [TimeInterval] = []
    private var running = 0
    private lazy var previewing = LinuxX11ScreenSharing(system: system, ownProcess: 1, makeSurface: { [content, surface] in (content, surface) }, takePictures: { [weak self] interval, action in
        self?.takePicture = action
        self?.intervals.append(interval)
        self?.running += 1
        return PlatformBlockObservation { self?.running -= 1 }
    })

    private func frame(red: UInt8, green: UInt8, blue: UInt8) -> PlatformVideoFrame? {
        PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([red, green, blue, 255]))).flatMap { PlatformVideoFrame($0) }
    }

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
    }

    func testAPreviewShowsEveryNewPictureOnlyWhileItRuns() throws {
        let preview = try XCTUnwrap(previewing.preview(of: source(30).id, settings))
        XCTAssertTrue(preview.content === content)
        XCTAssertEqual(running, 0)
        XCTAssertEqual(system.asked, [])
        preview.setRunning(true)
        XCTAssertEqual(intervals, [2])
        XCTAssertEqual(system.asked, ["window 30 270x180"])
        let take = try XCTUnwrap(takePicture)
        take()
        XCTAssertEqual(surface.shown, [])
        system.picture = LinuxX11SharePicture(width: 1, height: 1, bgrx: [10, 20, 200, 0])
        take()
        take()
        XCTAssertEqual(surface.shown, [frame(red: 200, green: 20, blue: 10)])
        system.picture = LinuxX11SharePicture(width: 1, height: 1, bgrx: [200, 20, 10, 0])
        take()
        system.picture = nil
        take()
        XCTAssertEqual(surface.shown, [frame(red: 200, green: 20, blue: 10), frame(red: 10, green: 20, blue: 200)])
        XCTAssertEqual([running, surface.clears], [1, 0])
        preview.setRunning(false)
        XCTAssertEqual([running, surface.clears], [0, 1])
        system.picture = LinuxX11SharePicture(width: 1, height: 1, bgrx: [200, 20, 10, 0])
        take()
        XCTAssertEqual(surface.shown.count, 2)
        preview.setRunning(true)
        takePicture?()
        XCTAssertEqual(surface.shown.count, 3)
    }

    func testOnlySourcesThatX11CanNameHaveAPreview() {
        for id in ["", "30", "desktop_capturer_pipewire", "desktop_capturer_screen_-1", "desktop_capturer_window_0", "desktop_capturer_window_-2",
                   "desktop_capturer_window_4294967296", "desktop_capturer_window_030"] {
            XCTAssertNil(previewing.preview(of: id, settings), id)
        }
        XCTAssertNotNil(previewing.preview(of: "desktop_capturer_window_4294967295", settings))
        XCTAssertNotNil(previewing.preview(of: "desktop_capturer_screen_0", settings))
        var still = settings
        still.framesPerSecond = 0
        XCTAssertNil(previewing.preview(of: "desktop_capturer_screen_0", still))
        XCTAssertNil(sharing.preview(of: "desktop_capturer_screen_0", settings))
        XCTAssertTrue(previewing.preview(of: "desktop_capturer_screen_0", settings)?.content === content)
    }

    func testPicturesFitIntoTheAskedSizeAndNeverGrow() {
        func size(_ width: Int, _ height: Int) -> [Int] {
            let size = settings.size(fitting: width, height)
            return [size.width, size.height]
        }
        XCTAssertEqual(size(1920, 1080), [270, 151])
        XCTAssertEqual(size(800, 600), [240, 180])
        XCTAssertEqual(size(270, 180), [270, 180])
        XCTAssertEqual(size(100, 50), [100, 50])
        XCTAssertEqual(size(100, 360), [50, 180])
        XCTAssertEqual(size(5000, 10), [270, 1])
        XCTAssertEqual(size(10, 5000), [1, 180])
    }

    func testAPictureIsReadInPartsThatFitIntoOneAnswer() throws {
        func picture(_ width: Int, _ height: Int, _ asked: (width: Int, height: Int), rows most: Int, pixels: [UInt8]? = nil) -> (picture: LinuxX11SharePicture?, parts: [Range<Int>]) {
            var parts: [Range<Int>] = [], settings = self.settings
            (settings.maximumWidth, settings.maximumHeight) = asked
            let picture = LinuxX11SharePicture(width: width, height: height, settings, largestAnswer: most * width * 4 + 3) { top, count in
                parts.append(top ..< top + count)
                return pixels.map { Array($0[top * width * 4 ..< (top + count) * width * 4]) } ?? [UInt8](repeating: 7, count: width * count * 4)
            }
            return (picture, parts)
        }
        let pixels = (0 ..< 4 * 12 * 4).map { UInt8(truncatingIfNeeded: $0 * 37) }
        let whole = LinuxX11SharePicture(width: 2, height: 6, bgrx: PlatformPixels.averaged(pixels, from: (4, 12), to: (2, 6), rounded: true))
        XCTAssertEqual(picture(4, 12, (2, 6), rows: 12, pixels: pixels).picture, whole)
        XCTAssertEqual(picture(4, 12, (2, 6), rows: 12, pixels: pixels).parts, [0 ..< 12])
        XCTAssertEqual(picture(4, 12, (2, 6), rows: 5, pixels: pixels).picture, whole)
        XCTAssertEqual(picture(4, 12, (2, 6), rows: 5, pixels: pixels).parts, [0 ..< 4, 4 ..< 8, 8 ..< 12])
        XCTAssertEqual(picture(4, 12, (9, 20), rows: 5, pixels: pixels).picture, LinuxX11SharePicture(width: 4, height: 12, bgrx: pixels))
        XCTAssertEqual(picture(4, 12, (1, 3), rows: 3).parts, [0 ..< 3, 4 ..< 7, 8 ..< 11])
        XCTAssertEqual(picture(4, 12, (1, 3), rows: 3).picture, LinuxX11SharePicture(width: 1, height: 3, bgrx: [UInt8](repeating: 7, count: 12)))
        XCTAssertNil(picture(0, 12, (2, 6), rows: 5).picture)
        XCTAssertNil(picture(4, 0, (2, 6), rows: 5).picture)
        XCTAssertNil(picture(4, 12, (0, 6), rows: 5).picture)
        XCTAssertNil(LinuxX11SharePicture(width: 4, height: 2, settings) { _, _ in nil })
        XCTAssertNil(LinuxX11SharePicture(width: 4, height: 2, settings) { _, count in [UInt8](repeating: 0, count: count * 4 * 3) })
    }

    func testThePointerIsMixedIntoTheRowsThatItCovers() {
        let gray = [UInt8](repeating: 100, count: 3 * 2 * 4), solid: [UInt8] = [1, 2, 3, 255], clear: [UInt8] = [0, 0, 0, 0], half: [UInt8] = [100, 50, 0, 128]
        func drawn(_ left: Int, _ top: Int, from first: Int = 0) -> [[UInt8]] {
            var rows = gray
            LinuxX11SharePointer(left: left, top: top, width: 2, height: 2, bgra: ([9, 9] + solid + clear + half + solid).dropFirst(2)).draw(on: &rows, from: first, width: 3)
            return stride(from: 0, to: rows.count, by: 4).map { Array(rows[$0 ..< $0 + 4]) }
        }
        let old: [UInt8] = [100, 100, 100, 100], new: [UInt8] = [1, 2, 3, 100], mixed: [UInt8] = [150, 100, 50, 100]
        XCTAssertEqual(drawn(1, 0), [old, new, old, old, mixed, new])
        XCTAssertEqual(drawn(1, 7, from: 7), [old, new, old, old, mixed, new])
        XCTAssertEqual(drawn(2, 1), [old, old, old, old, old, new])
        XCTAssertEqual(drawn(-1, -1), [new, old, old, old, old, old])
        XCTAssertEqual(drawn(0, 6, from: 7), [mixed, new, old, old, old, old])
        for outside in [drawn(3, 0), drawn(-2, 0), drawn(0, 2), drawn(0, -2)] { XCTAssertEqual(outside, [old, old, old, old, old, old]) }
        var rows = gray
        LinuxX11SharePointer(left: 0, top: 0, width: 2, height: 2, bgra: [1, 2, 3, 255]).draw(on: &rows, from: 0, width: 3)
        XCTAssertEqual(rows, gray)
        rows.removeLast(11)
        LinuxX11SharePointer(left: 1, top: 1, width: 1, height: 1, bgra: solid[...]).draw(on: &rows, from: 0, width: 3)
        XCTAssertEqual(rows, Array(gray.dropLast(11)))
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
            let delivered = expectation(description: "The main queue is empty")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 10)
        }
        update([window(1), window(2)])
        update([window(2), window(1)])
        XCTAssertEqual(lists, [[source(1), source(2)]])
        update([window(3), window(2, name: "Renamed")])
        XCTAssertEqual(lists.last, [source(2, title: "Renamed"), source(3)])
        XCTAssertEqual(lists.count, 2)
        observation.cancel()
        XCTAssertEqual(reading, 0)
        system.willRead = { XCTFail("Read sources after cancellation") }
        withExtendedLifetime(observation) { update([]) }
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
