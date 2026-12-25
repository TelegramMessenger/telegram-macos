import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest
#if os(Windows)
import WinSDK
#endif

final class WindowsScreenSharingTests: XCTestCase {
    private final class Host: WindowsShareHost {
        let currentProcessIdentifier: Int32 = 1
        var monitors: [WindowsMonitor?] = []
        var windows: [WindowsShareWindow] = []
        var titles: [UInt: String] = [:]
        var silent: Set<UInt> = []
        var asked: [UInt] = []
        var limits: Set<UInt32> = []
        var captures: [(target: WindowsShareTarget, settings: PlatformSharePreviewSettings, receive: (PlatformCameraEvent) -> Void)] = []
        var openCaptures = 0
        var willList: () -> Void = {}

        func monitorsOfDisplayDevices() -> [WindowsMonitor?] { monitors }

        func windowsFromFrontToBack() -> [WindowsShareWindow] {
            willList()
            return windows
        }

        func answers(_ window: UInt, withinMilliseconds limit: UInt32) -> Bool {
            asked.append(window)
            limits.insert(limit)
            return !silent.contains(window)
        }

        func title(of window: UInt) -> String { titles[window] ?? "Window \(window)" }

        func capture(_ target: WindowsShareTarget, _ settings: PlatformSharePreviewSettings, receive: @escaping (PlatformCameraEvent) -> Void) -> PlatformObservation? {
            captures.append((target, settings, receive))
            openCaptures += 1
            return PlatformBlockObservation { [weak self] in self?.openCaptures -= 1 }
        }
    }

    private final class Surface: PlatformVideoSurface {
        var shown: [PlatformVideoFrame] = []
        var clears = 0
        func show(_ frame: PlatformVideoFrame) { shown.append(frame) }
        func clear() { clears += 1 }
    }

    private let host = Host()
    private let surface = Surface()
    private let content = NSObject()
    private let settings = PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 0.5, showsCursor: false)
    private var read: (() -> Void)?
    private var reading = 0
    private lazy var sharing = WindowsScreenSharing(host: host, makeSurface: { [content, surface] in (content, surface) }, schedule: { [weak self] action in
        self?.read = action
        self?.reading += 1
        return PlatformBlockObservation { self?.reading -= 1 }
    })

    private func monitor(_ path: String, x: Int, width: Int = 1920, height: Int = 1080, isPrimary: Bool = false) -> WindowsMonitor {
        let bounds = WindowsRect(left: x, top: 0, right: x + width, bottom: height)
        return WindowsMonitor(devicePath: path, bounds: bounds, workArea: bounds, dpi: 96, refreshRate: 60, isPrimary: isPrimary)
    }

    private func window(_ handle: UInt, process: Int32 = 2, width: Int = 800, height: Int = 600) -> WindowsShareWindow {
        WindowsShareWindow(window: WindowsWindowRecord(handle: handle, processIdentifier: process), className: "Notepad",
                           bounds: WindowsRect(left: -100, top: 50, right: width - 100, bottom: height + 50))
    }

    private func screen(_ device: Int, _ title: String, width: Int = 1920, height: Int = 1080) -> PlatformShareSource {
        PlatformShareSource(id: "desktop_capturer_screen_\(device)", kind: .screen, title: title, pixelWidth: width, pixelHeight: height)
    }

    private func source(_ handle: UInt, title: String? = nil, width: Int = 800, height: Int = 600) -> PlatformShareSource {
        PlatformShareSource(id: "desktop_capturer_window_\(handle)", kind: .window, title: title ?? "Window \(handle)", pixelWidth: width, pixelHeight: height)
    }

    func testScreensKeepTheNumberOfTheirDisplayDeviceWhenOthersAreOff() {
        let devices = [monitor("b", x: 1920), nil, monitor("a", x: 0, width: 2560, height: 1440, isPrimary: true), nil, nil, monitor("c", x: -1920)]
        XCTAssertEqual(WindowsScreenSharing.screens(devices), [
            screen(2, "Screen 1", width: 2560, height: 1440), screen(5, "Screen 2"), screen(0, "Screen 3"),
        ])
        XCTAssertEqual(WindowsScreenSharing.screens([nil, monitor("a", x: 0)]), [screen(1, "Screen")])
        XCTAssertEqual(WindowsScreenSharing.screens([monitor("empty", x: 0, width: 0), monitor("a", x: 0)]), [screen(1, "Screen")])
        XCTAssertEqual(WindowsScreenSharing.screens([nil, nil]), [])
    }

    func testScreensComeInTheOrderOfPlatformScreens() {
        let monitors = [monitor("d", x: 3840), monitor("c", x: 1920), monitor("a", x: 0, width: 1000, isPrimary: true), monitor("b", x: -1280, width: 1280)]
        let layout = WindowsDisplayLayout(monitors)
        XCTAssertEqual(WindowsScreenSharing.screens(monitors).map(\.pixelWidth), layout.screens.map { Int($0.frame.width) })
        XCTAssertEqual(WindowsScreenSharing.screens(monitors).map(\.id), [2, 3, 1, 0].map { "desktop_capturer_screen_\($0)" })
    }

    func testEveryListedWindowIsInTheListOfTheEngineToo() {
        var listed = 0
        for flags in 0 ..< 1 << 8 {
            func has(_ bit: Int) -> Bool { flags & 1 << bit != 0 }
            for (className, title) in [("Notepad", "Notes"), ("Progman", "Notes"), ("Button", "Notes"), ("", "Notes"), ("Notepad", ""), ("Notepad", " \t")] {
                let record = WindowsWindowRecord(handle: 7, processIdentifier: has(0) ? 1 : 2, isVisible: !has(1), isCloaked: has(2), isToolWindow: has(3), isMinimized: has(4))
                let window = WindowsShareWindow(window: record, className: className, bounds: self.window(7).bounds, hasOwner: has(5), isAppWindow: has(6))
                let answers = !has(7)
                let engineListsIt = record.isVisible && !record.isMinimized && !record.isCloaked && (!window.hasOwner || window.isAppWindow)
                    && answers && !title.isEmpty && !["", "Progman", "Button"].contains(className)
                guard let source = window.source(ownProcess: 1, answers: { answers }, title: { title }) else { continue }
                XCTAssertTrue(engineListsIt, "\(window) \(answers) \(title)")
                XCTAssertEqual(source, self.source(7, title: title))
                listed += 1
            }
        }
        XCTAssertEqual(listed, 5)
    }

    func testOnlyWindowsOfTheTaskbarAreListed() {
        func isListed(_ change: (inout WindowsShareWindow) -> Void) -> Bool {
            var window = self.window(7)
            change(&window)
            return window.source(ownProcess: 1, answers: { true }, title: { "Notes" }) != nil
        }
        XCTAssertTrue(isListed { _ in })
        XCTAssertFalse(isListed { $0.window.handle = 0 })
        XCTAssertFalse(isListed { $0.window.processIdentifier = 0 })
        XCTAssertFalse(isListed { $0.window.processIdentifier = 1 })
        XCTAssertFalse(isListed { $0.window.isTopLevel = false })
        XCTAssertFalse(isListed { $0.bounds = WindowsRect(left: 5, top: 5, right: 5, bottom: 100) })
        XCTAssertFalse(isListed { $0.window.isToolWindow = true })
        XCTAssertTrue(isListed { ($0.hasOwner, $0.isAppWindow) = (true, true) })
        XCTAssertTrue(isListed { ($0.window.isToolWindow, $0.isAppWindow) = (true, true) })
    }

    func testOwnAndHiddenWindowsAreNeverAskedForATitle() {
        let own = window(3, process: 1)
        var hidden = window(4)
        hidden.window.isVisible = false
        for window in [own, hidden] {
            XCTAssertNil(window.source(ownProcess: 1, answers: { XCTFail("asked"); return true }, title: { XCTFail("read"); return "" }))
        }
        XCTAssertNil(window(5).source(ownProcess: 1, answers: { false }, title: { XCTFail("read"); return "" }))
    }

    func testTheListHasScreensFirstThenWindowsFromFrontToBack() {
        host.monitors = [monitor("a", x: 0, isPrimary: true)]
        host.windows = [window(30), window(10, width: 400, height: 300), window(20), window(40, process: 1)]
        host.titles = [30: "Editor"]
        host.silent = [20]
        XCTAssertEqual(sharing.sources(), [screen(0, "Screen"), source(30, title: "Editor"), source(10, width: 400, height: 300)])
        XCTAssertEqual(host.asked, [30, 10, 20])
        XCTAssertEqual(host.limits, [50])
    }

    func testKnownWindowsKeepTheirPlacesAndNewOnesGoToTheEnd() {
        let known = [1, 2, 3].map { source($0) }
        XCTAssertEqual(WindowsScreenSharing.keepingPlaces(of: [], in: known), known)
        XCTAssertEqual(WindowsScreenSharing.keepingPlaces(of: known, in: [source(5), source(3), source(4), source(1, title: "Renamed")]),
                       [source(1, title: "Renamed"), source(3), source(5), source(4)])
        XCTAssertEqual(WindowsScreenSharing.keepingPlaces(of: known, in: []), [])
    }

    func testObserversHearOnlyAboutChangesUntilTheyCancel() throws {
        var lists: [[PlatformShareSource]] = []
        let observation = sharing.observeSources {
            XCTAssertTrue(Thread.isMainThread)
            lists.append($0)
        }
        XCTAssertEqual(reading, 1)
        let read = try XCTUnwrap(read)
        func update(_ windows: [WindowsShareWindow], monitors: [WindowsMonitor?] = []) {
            (host.windows, host.monitors) = (windows, monitors)
            read()
            let delivered = expectation(description: "The main queue is empty")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 10)
        }
        update([window(1), window(2)])
        update([window(2), window(1)])
        XCTAssertEqual(lists, [[source(1), source(2)]])
        update([window(2, width: 1024), window(1)])
        XCTAssertEqual(lists.last, [source(1), source(2, width: 1024)])
        update([window(3), window(2, width: 1024)])
        XCTAssertEqual(lists.last, [source(2, width: 1024), source(3)])
        update([window(3), window(2, width: 1024)], monitors: [nil, monitor("a", x: 0)])
        XCTAssertEqual(lists.last, [screen(1, "Screen"), source(2, width: 1024), source(3)])
        XCTAssertEqual(lists.count, 4)
        observation.cancel()
        XCTAssertEqual(reading, 0)
        host.willList = { XCTFail("Read sources after cancellation") }
        withExtendedLifetime(observation) { update([]) }
        XCTAssertEqual(lists.count, 4)
    }

    func testTheListIsReadOffTheMainThread() {
        host.windows = [window(1)]
        host.willList = { XCTAssertFalse(Thread.isMainThread) }
        let delivered = expectation(description: "The list is delivered")
        let observation = WindowsScreenSharing(host: host, makeSurface: { nil }).observeSources { [expected = source(1)] in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual($0, [expected])
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 10)
        observation.cancel()
    }

    func testTheHostCanWakeItsMainLoopAfterAReading() {
        host.windows = [window(1)]
        var events: [String] = []
        let woken = expectation(description: "The main loop is woken")
        let sharing = WindowsScreenSharing(host: host, makeSurface: { nil }, schedule: { read in
            PlatformBlockObservation.repeating(every: 60) {
                read()
                DispatchQueue.main.async {
                    events.append("wake")
                    woken.fulfill()
                }
            }
        })
        let observation = sharing.observeSources { _ in events.append("list") }
        wait(for: [woken], timeout: 10)
        XCTAssertEqual(events, ["list", "wake"])
        observation.cancel()
    }

    func testNothingIsReadForAReleasedObserver() throws {
        var observation: PlatformObservation? = sharing.observeSources { _ in }
        let read = try XCTUnwrap(read)
        XCTAssertNotNil(observation)
        XCTAssertEqual(reading, 1)
        observation = nil
        XCTAssertEqual(reading, 0)
        host.willList = { XCTFail("read") }
        read()
    }

    func testAPreviewCapturesOnlyWhileItRuns() throws {
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 2, height: 2, planes: [1, 2, 3, 4, 5, 6]))
        let preview = try XCTUnwrap(sharing.preview(of: "desktop_capturer_window_42", settings))
        XCTAssertTrue(preview.content === content)
        XCTAssertTrue(host.captures.isEmpty)
        preview.setRunning(true)
        preview.setRunning(true)
        XCTAssertEqual(host.captures.map(\.target), [.window(42)])
        XCTAssertEqual(host.captures.map(\.settings), [settings])
        host.captures[0].receive(.frame(frame, timestampNanoseconds: 1))
        XCTAssertEqual(surface.shown, [frame])
        preview.setRunning(false)
        XCTAssertEqual([host.openCaptures, surface.clears], [0, 1])
        host.captures[0].receive(.frame(frame, timestampNanoseconds: 2))
        XCTAssertEqual(surface.shown, [frame])
        preview.setRunning(true)
        host.captures[1].receive(.frame(frame, timestampNanoseconds: 1))
        XCTAssertEqual(surface.shown, [frame, frame])
    }

    func testAPreviewEndsWithItsSource() throws {
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 2, height: 2, planes: [1, 2, 3, 4, 5, 6]))
        let preview = try XCTUnwrap(sharing.preview(of: "desktop_capturer_screen_5", settings))
        preview.setRunning(true)
        XCTAssertEqual(host.captures.map(\.target), [.screen(displayDevice: 5)])
        host.captures[0].receive(.frame(frame, timestampNanoseconds: 1))
        host.captures[0].receive(.failed(.deviceRemoved))
        XCTAssertEqual([host.openCaptures, surface.clears], [0, 1])
    }

    func testAReleasedPreviewStopsItsCapture() {
        var preview = sharing.preview(of: "desktop_capturer_window_42", settings)
        preview?.setRunning(true)
        XCTAssertEqual(host.openCaptures, 1)
        preview = nil
        XCTAssertEqual(host.openCaptures, 0)
    }

    func testIdentifiersAreTheOnesOfTheEngine() {
        let targets: [(WindowsShareTarget, String)] = [
            (.screen(displayDevice: 0), "desktop_capturer_screen_0"), (.window(65_538), "desktop_capturer_window_65538"),
            (.window(UInt(bitPattern: -2)), "desktop_capturer_window_-2"),
        ]
        for (target, id) in targets {
            XCTAssertEqual(target.id, id)
            XCTAssertEqual(WindowsShareTarget(id: id), target)
        }
        for id in ["", "7", "desktop_capturer_pipewire", "desktop_capturer_screen_", "desktop_capturer_screen_-1", "desktop_capturer_screen_+0",
                   "desktop_capturer_window_0", "desktop_capturer_window_042", "desktop_capturer_window_x"] {
            XCTAssertNil(sharing.preview(of: id, settings))
        }
        XCTAssertNil(WindowsScreenSharing(host: host, makeSurface: { nil }).preview(of: "desktop_capturer_screen_0", settings))
    }

    func testVideoFrameConvertsBGRAAndForcesOpaqueAlpha() throws {
        let samples: [(b: UInt8, g: UInt8, r: UInt8)] = [
            (255, 0, 0),
            (0, 255, 0),
            (0, 0, 255),
            (255, 255, 255),
        ]
        for sample in samples {
            let pixel: [UInt8] = [sample.b, sample.g, sample.r, 0]
            let bgra = Array(repeating: pixel, count: 4).flatMap { $0 }
            let frame = try XCTUnwrap(WindowsScreenSharing.videoFrame(width: 2, height: 2, bgra: bgra))
            XCTAssertEqual(frame.width, 2)
            XCTAssertEqual(frame.height, 2)
            XCTAssertEqual(frame.planes.count, PlatformVideoFrame.bytes(width: 2, height: 2))
            let pixels = frame.pixels(blueFirst: true)
            XCTAssertEqual(pixels.count, 16)
            XCTAssertLessThanOrEqual(abs(Int(pixels[0]) - Int(sample.b)), 3)
            XCTAssertLessThanOrEqual(abs(Int(pixels[1]) - Int(sample.g)), 3)
            XCTAssertLessThanOrEqual(abs(Int(pixels[2]) - Int(sample.r)), 3)
            XCTAssertEqual([pixels[3], pixels[7], pixels[11], pixels[15]], [255, 255, 255, 255])
        }

        XCTAssertNil(WindowsScreenSharing.videoFrame(width: 0, height: 2, bgra: []))
        XCTAssertNil(WindowsScreenSharing.videoFrame(width: 2, height: 2, bgra: [0, 0, 0]))
    }

    #if os(Windows)
    func testNativeHostListsRealDisplaysAndFiltersCurrentProcessWindows() {
        let liveSharing = WindowsScreenSharing()
        let current = liveSharing.currentSources()
        XCTAssertFalse(current.screens.isEmpty)
        for screen in current.screens {
            XCTAssertEqual(screen.kind, .screen)
            XCTAssertGreaterThan(screen.pixelWidth, 0)
            XCTAssertGreaterThan(screen.pixelHeight, 0)
            XCTAssertNil(liveSharing.preview(of: screen.id, settings))
        }

        let nativeHost = NativeWindowsShareHost()
        let ownPID = nativeHost.currentProcessIdentifier
        let ownHandles = Set(
            nativeHost.windowsFromFrontToBack()
                .filter { $0.window.processIdentifier == ownPID }
                .map { PlatformShareSource.identifier(.window, Int(bitPattern: $0.window.handle)) }
        )
        for window in current.windows {
            XCTAssertEqual(window.kind, .window)
            XCTAssertFalse(ownHandles.contains(window.id))
            XCTAssertGreaterThan(window.pixelWidth, 0)
            XCTAssertGreaterThan(window.pixelHeight, 0)
        }

        if let desktop = GetDesktopWindow() {
            let desktopHandle = UInt(bitPattern: desktop)
            XCTAssertTrue(nativeHost.answers(desktopHandle, withinMilliseconds: 500))
            _ = nativeHost.title(of: desktopHandle)
        }
    }

    func testNativeHostCapturesLiveScreenPreviewFrameAndStopsCleanly() throws {
        final class LiveSurface: PlatformVideoSurface {
            private let lock = NSLock()
            private var frames: [PlatformVideoFrame] = []
            private var clearCount = 0
            private var firstFrame: XCTestExpectation?

            init(firstFrame: XCTestExpectation) {
                self.firstFrame = firstFrame
            }

            func show(_ frame: PlatformVideoFrame) {
                let expectation = lock.withLock { () -> XCTestExpectation? in
                    frames.append(frame)
                    defer { firstFrame = nil }
                    return firstFrame
                }
                expectation?.fulfill()
            }

            func clear() {
                lock.withLock { clearCount += 1 }
            }

            var received: [PlatformVideoFrame] { lock.withLock { frames } }
            var clears: Int { lock.withLock { clearCount } }
        }

        let firstFrame = expectation(description: "Received live screen preview frame")
        let liveSurface = LiveSurface(firstFrame: firstFrame)
        let previewContent = NSObject()
        let liveSharing = WindowsScreenSharing(makeSurface: { (previewContent, liveSurface) })
        let firstScreen = try XCTUnwrap(liveSharing.currentSources().screens.first)
        let liveSettings = PlatformSharePreviewSettings(maximumWidth: 320, maximumHeight: 240, framesPerSecond: 4, showsCursor: true)
        let preview = try XCTUnwrap(liveSharing.preview(of: firstScreen.id, liveSettings))
        XCTAssertTrue(preview.content === previewContent)

        preview.setRunning(true)
        wait(for: [firstFrame], timeout: 5)

        let captured = try XCTUnwrap(liveSurface.received.first)
        XCTAssertGreaterThan(captured.width, 0)
        XCTAssertGreaterThan(captured.height, 0)
        XCTAssertLessThanOrEqual(captured.width, liveSettings.maximumWidth)
        XCTAssertLessThanOrEqual(captured.height, liveSettings.maximumHeight)
        XCTAssertEqual(captured.planes.count, PlatformVideoFrame.bytes(width: captured.width, height: captured.height))

        preview.setRunning(false)
        XCTAssertGreaterThanOrEqual(liveSurface.clears, 1)
        let countAfterStop = liveSurface.received.count
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(liveSurface.received.count, countAfterStop)
    }

    func testNativeHostReportsDeviceRemovedForMissingScreen() {
        let removed = expectation(description: "Missing display device triggers deviceRemoved")
        let host = NativeWindowsShareHost()
        let liveSettings = PlatformSharePreviewSettings(maximumWidth: 160, maximumHeight: 120, framesPerSecond: 10, showsCursor: false)
        let observation = host.capture(.screen(displayDevice: 9999), liveSettings) { event in
            if case .failed(.deviceRemoved) = event {
                removed.fulfill()
            }
        }
        XCTAssertNotNil(observation)
        wait(for: [removed], timeout: 5)
        observation?.cancel()
    }
    #endif
}
