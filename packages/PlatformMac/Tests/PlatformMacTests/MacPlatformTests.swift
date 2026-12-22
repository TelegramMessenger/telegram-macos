import AppKit
import XCTest
import LoomCompiler
import LoomUI
import PlatformLoom
@testable import PlatformMac

final class MacPlatformTests: XCTestCase, PlatformSurfacePalette {
    var background = NSColor.white, lightBackground = NSColor.white, darkBackground = NSColor.black
    var appearance = NSAppearance(named: .aqua)!, isDark = false, usesPlainMaterial = true

    func testDefinitionConvertsTheWindowPointToContentCoordinates() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let content = try XCTUnwrap(window.contentView)
        content.setBoundsOrigin(CGPoint(x: 7, y: 13))
        let application = MacApplication()
        let point = CGPoint(x: 31, y: 47)
        XCTAssertEqual(application.definitionPoint(point, in: window), CGPoint(x: 38, y: 60))
        application.showDefinition("", at: point, in: window)
        application.showDefinition("word", at: point, in: NSObject())
        window.contentView = nil
        XCTAssertNil(application.definitionPoint(point, in: window))
        application.showDefinition("word", at: point, in: window)
    }

    func testGlassButtonHasOnlyOneHostAboveItsEffect() throws {
        _ = NSApplication.shared
        let document = try LoomCompiler.compile(#"ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 20, interactive: true).id("button") }"#)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.makeGlass = { Platform.current.glass.loomSurface($0, palette: { self }) }
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
        view.updateNow()
        let host = try XCTUnwrap(view.hostedGlassView(id: "button") as? MacGlassSurface)
        XCTAssertTrue(host.superview === view)
        XCTAssertEqual(host.subviews, [try XCTUnwrap(host.effectView)])
        XCTAssertEqual(host.effectView.frame, host.bounds)
        XCTAssertNil(host.hitTest(.zero))
        for hidden in [true, false] { host.isHidden = hidden; XCTAssertEqual(host.effectView.isHidden, hidden) }
        background = .black; appearance = NSAppearance(named: .darkAqua)!; isDark = true
        view.replaceTheme(.dark)
        XCTAssertEqual(host.forceAppearance, .forceDark)
        XCTAssertEqual(host.effectView.appearance?.glassAppearance, .forceDark)
        if let visual = host.effectView as? NSVisualEffectView { XCTAssertEqual(visual.material, .hudWindow) }
        host.forceAppearance = .forceLight
        XCTAssertEqual(host.effectView.appearance?.glassAppearance, .forceLight)
        host.forceAppearance = .forceDark
        XCTAssertEqual(host.effectView.appearance?.glassAppearance, .forceDark)
        let saved = (Platform.current.glass.enabled, Platform.current.glass.blurEnabled)
        defer { (Platform.current.glass.enabled, Platform.current.glass.blurEnabled) = saved }
        Platform.current.glass.enabled = false; Platform.current.glass.blurEnabled = true
        XCTAssertEqual((host.effectView as? NSVisualEffectView)?.material, .hudWindow)
        XCTAssertEqual(host.effectView.appearance?.glassAppearance, .forceDark)
        Platform.current.glass.blurEnabled = false
        view.replaceTheme(.dark)
        XCTAssertFalse(host.effectView is NSVisualEffectView)
    }

    func testTheRegistryDiscoversTheMacImplementationWithoutAnInstall() {
        XCTAssertTrue(NSClassFromString(Platform.providerClassNames[0]) === MacPlatform.self)
        XCTAssertTrue(Platform.current is MacPlatform)
        let accent = Platform.current.application.accentColor.map { NSColor(deviceRed: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha) }
        if #available(macOS 10.14, *) { XCTAssertEqual(accent, NSColor.controlAccentColor.usingColorSpace(.deviceRGB)) }
    }

    func testSystemSoundPlaysAudioFilesAndRejectsOthers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let silence = directory.appendingPathComponent("silence.wav"), text = directory.appendingPathComponent("text.wav")
        let header: [UInt8] = [0x52, 0x49, 0x46, 0x46, 0x64, 0x03, 0, 0, 0x57, 0x41, 0x56, 0x45, 0x66, 0x6D, 0x74, 0x20, 16, 0, 0, 0, 1, 0, 1, 0,
                               0x40, 0x1F, 0, 0, 0x80, 0x3E, 0, 0, 2, 0, 16, 0, 0x64, 0x61, 0x74, 0x61, 0x40, 0x03, 0, 0]
        try (Data(header) + Data(count: 832)).write(to: silence)
        try Data("not audio".utf8).write(to: text)
        let sounds = Platform.current.sounds
        XCTAssertTrue(sounds.playSystemSound(contentsOf: silence))
        XCTAssertFalse(sounds.playSystemSound(contentsOf: text))
        XCTAssertFalse(sounds.playSystemSound(contentsOf: directory.appendingPathComponent("missing.wav")))
    }

    func testPasteboardRoundTripsTextDataTypesAndOrderedFiles() {
        let native = NSPasteboard.withUniqueName()
        defer { native.releaseGlobally() }
        let pasteboard = MacPasteboard(native)
        let custom = PlatformPasteboardType("org.telegram.platform-services.test")
        XCTAssertTrue(pasteboard.copy("hello"))
        XCTAssertEqual(native.string(forType: .string), "hello")
        XCTAssertTrue(pasteboard.hasString)
        _ = pasteboard.addTypes([custom])
        XCTAssertTrue(pasteboard.setData(Data([1, 2, 3]), forType: custom))
        XCTAssertEqual(pasteboard.data(forType: custom), Data([1, 2, 3]))
        XCTAssertEqual(pasteboard.availableType(from: [.html, custom]), custom)
        XCTAssertEqual(pasteboard.changeCount, native.changeCount)
        XCTAssertTrue(pasteboard.writeFileURLs([URL(fileURLWithPath: "/tmp/platform-services")]))
        XCTAssertEqual((native.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.map(\.path), ["/tmp/platform-services"])
        native.clearContents()
        let urls = ["one", "two", "one"].map { URL(fileURLWithPath: "/tmp/" + $0) }
        let items = urls.map { url -> NSPasteboardItem in let item = NSPasteboardItem(); item.setString(url.absoluteString, forType: .fileURL); return item }
        XCTAssertTrue(native.writeObjects(items))
        XCTAssertEqual(pasteboard.pasteboardItems.compactMap(\.fileURL), urls)
        XCTAssertTrue(pasteboard.pasteboardItems.allSatisfy { $0.types.contains(.fileURL) })
        XCTAssertFalse(pasteboard.canReadImage)
    }
    func testNativeDropItemPreservesCustomTypesAndEscapedFileURL() {
        let item = NSPasteboardItem(), url = URL(fileURLWithPath: "/tmp/one two#three")
        let custom = PlatformPasteboardType("org.telegram.platform-services.drag")
        XCTAssertTrue(item.setString("token", forType: custom.nativeType))
        XCTAssertNil(PlatformPasteboardItem(item).fileURL)
        XCTAssertTrue(item.setString(url.absoluteString, forType: .fileURL))
        let result = PlatformPasteboardItem(item)
        XCTAssertEqual(result.types, [custom, .fileURL]); XCTAssertEqual(result.fileURL, url)
    }
    func testCursorShapesMapToTheSystemCursors() {
        let shapes: [PlatformCursorShape] = [.arrow, .pointingHand, .iBeam, .closedHand, .resizeLeftRight]
        let cursors: [NSCursor] = [.arrow, .pointingHand, .iBeam, .closedHand, .resizeLeftRight]
        for (shape, cursor) in zip(shapes, cursors) { XCTAssertTrue(MacFeedback.native(shape) === cursor) }
    }
    func testScreensAndAccessibilityMirrorAppKit() {
        let platform = MacPlatform(), screens = platform.screens, accessibility = platform.accessibility
        XCTAssertEqual(screens.all.map { $0.frame }, NSScreen.screens.map { $0.frame })
        XCTAssertEqual(screens.main?.backingScaleFactor, NSScreen.main?.backingScaleFactor)
        XCTAssertEqual(screens.main?.visibleFrame, NSScreen.main?.visibleFrame)
        XCTAssertEqual(accessibility.reduceMotion, NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        XCTAssertEqual(accessibility.reduceTransparency, NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        XCTAssertEqual(accessibility.voiceOverEnabled, NSWorkspace.shared.isVoiceOverEnabled)
    }
    func testApplicationAndWorkspaceNotificationsKeepTheirIdentities() {
        let app = MacApplication()
        XCTAssertEqual(app.notification(.didHide), NSApplication.didHideNotification)
        XCTAssertEqual(app.notification(.willTerminate), NSApplication.willTerminateNotification)
        XCTAssertEqual(Set(PlatformApplicationEvent.allCases.map(app.notification)).count, PlatformApplicationEvent.allCases.count)
        XCTAssertEqual(MacWorkspace.name(of: .didWake), NSWorkspace.didWakeNotification)
        XCTAssertEqual(MacWorkspace.name(of: .sessionDidResignActive), NSWorkspace.sessionDidResignActiveNotification)
        XCTAssertEqual(Set(PlatformWorkspaceEvent.allCases.map(MacWorkspace.name)).count, PlatformWorkspaceEvent.allCases.count)
    }
    func testAppearanceObservationRefreshesOncePerChangeUntilCancelled() throws {
        guard #available(macOS 10.14, *) else { return MacApplication().observeAppearance { XCTFail() }.cancel() }
        let application = NSApplication.shared, previous = application.appearance
        defer { application.appearance = previous }
        application.appearance = NSAppearance(named: .aqua)
        var names: [NSAppearance.Name?] = []
        let observation = MacApplication().observeAppearance { names.append(application.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])) }
        func drain() {
            let drained = expectation(description: "drained")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 2)
        }
        application.appearance = NSAppearance(named: .darkAqua)
        drain()
        XCTAssertEqual(names, [.darkAqua])
        application.appearance = NSAppearance(named: .aqua)
        observation.cancel()
        drain()
        application.appearance = NSAppearance(named: .darkAqua)
        drain()
        XCTAssertEqual(names, [.darkAqua])
    }
    func testModifierAndPasteboardRawValuesMatchAppKit() {
        let flags: [PlatformModifierFlags] = [.command, .option, .shift, .control, .function]
        let native: [NSEvent.ModifierFlags] = [.command, .option, .shift, .control, .function]
        XCTAssertEqual(flags.map(\.rawValue), native.map(\.rawValue))
        let types: [PlatformPasteboardType] = [.string, .rtf, .html, .png, .tiff, .pdf, .fileURL, .url, .rtfd]
        let nativeTypes: [NSPasteboard.PasteboardType] = [.string, .rtf, .html, .png, .tiff, .pdf, .fileURL, .URL, .rtfd]
        XCTAssertEqual(types.map(\.rawValue), nativeTypes.map(\.rawValue))
    }
    func testNotificationsKeepTheStringKeyedUserInfoAndConvertPhotos() {
        let delivered = MacNotifications.described("reply-1", ["accountId": Int64(7), "timestamp": Int32(9), 1: "dropped"])
        XCTAssertEqual([delivered.identifier, MacNotifications.described(nil, nil).identifier], ["reply-1", ""])
        XCTAssertTrue(delivered.userInfo["accountId"] as? Int64 == 7 && delivered.userInfo["timestamp"] as? Int32 == 9 && delivered.userInfo.count == 2)
        XCTAssertEqual(MacWorkspace().iconImage(forFileExtension: "txt", pixelSize: CGSize(width: 60, height: 60)).flatMap(MacNotifications.imageData).flatMap(NSImage.init(data:))?.size, NSSize(width: 50, height: 50))
    }

    func testLegacyNotificationActivationBecomesAResponse() {
        let activations: [NSUserNotification.ActivationType] = [.contentsClicked, .actionButtonClicked, .replied, .none]
        XCTAssertEqual(activations.map { MacNotifications.response($0, "hi").map { String(describing: $0) } }, ["opened", "opened", "replied(\"hi\")", nil])
    }

    private final class FakeWindow: NSWindow {
        var state = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true)
        override var isKeyWindow: Bool { state.isKey }
        override var occlusionState: NSWindow.OcclusionState { state.isVisible ? .visible : [] }
        override var isMiniaturized: Bool { state.isMinimized }
        override var isVisible: Bool { state.isOrderedIn }

        convenience init() {
            self.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true)
            isReleasedWhenClosed = false
        }

        func post(_ name: Notification.Name, _ change: (inout PlatformWindowState) -> Void = { _ in }) {
            change(&state)
            NotificationCenter.default.post(name: name, object: self)
        }
    }

    func testWindowNotificationsBecomePortableStateChanges() {
        _ = NSApplication.shared
        let application = MacApplication(), first = FakeWindow(), second = FakeWindow()
        var trace: [String] = []
        let observation = application.observeWindow(first, PlatformWindowEvent.allCases) { event in
            let state = application.windowState(first)
            trace.append("\(event) key \(state.isKey) visible \(state.isVisible) minimized \(state.isMinimized) ordered \(state.isOrderedIn)")
        }
        first.post(NSWindow.didResignKeyNotification) { $0.isKey = false }
        first.post(NSWindow.didMiniaturizeNotification) { $0.isMinimized = true; $0.isOrderedIn = false }
        first.post(NSWindow.didChangeOcclusionStateNotification) { $0.isVisible = false }
        first.post(NSWindow.didDeminiaturizeNotification) { $0.isMinimized = false; $0.isOrderedIn = true }
        first.post(NSWindow.didChangeOcclusionStateNotification) { $0.isVisible = true }
        first.post(NSWindow.didBecomeKeyNotification) { $0.isKey = true }
        first.post(NSWindow.willCloseNotification)
        second.post(NSWindow.didResignKeyNotification)
        first.post(NSWindow.didMoveNotification)
        let expected = [
            "focus key false visible true minimized false ordered true",
            "minimization key false visible true minimized true ordered false",
            "occlusion key false visible false minimized true ordered false",
            "minimization key false visible false minimized false ordered true",
            "occlusion key false visible true minimized false ordered true",
            "focus key true visible true minimized false ordered true",
            "close key true visible true minimized false ordered true",
        ]
        XCTAssertEqual(trace, expected)
        observation.cancel()
        observation.cancel()
        first.post(NSWindow.didResignKeyNotification)
        XCTAssertEqual(trace, expected)
        XCTAssertEqual(application.windowState(NSObject()), PlatformWindowState())
    }

    func testAWindowThatIsNotOrderedInAndForeignWindowsAreNeverHit() {
        _ = NSApplication.shared
        let application = MacApplication(), window = FakeWindow()
        window.setFrame(CGRect(x: -1920, y: 200, width: 800, height: 600), display: false)
        XCTAssertNil(application.windowHit(at: CGPoint(x: -1800, y: 500)))
        XCTAssertNil(application.windowHit(at: CGPoint(x: -1.0e6, y: -1.0e6)))
    }

    func testALateNotificationFromTheOldWindowIsDroppedAfterRebinding() {
        let first = FakeWindow(), second = FakeWindow(), posted = expectation(description: "posted")
        var events = 0
        let watch = PlatformWindowWatch([.occlusion]) { _ in events += 1 }
        watch.watch(first)
        DispatchQueue.global().async {
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: first)
            posted.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.2)
        watch.watch(second)
        wait(for: [posted], timeout: 5)
        XCTAssertEqual(events, 0)
        second.post(NSWindow.didChangeOcclusionStateNotification)
        XCTAssertEqual(events, 1)
    }

    private final class NamedWindow: NSWindow, PlatformNamedWindow {
        var name = ""

        convenience init(name: String) {
            self.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true)
            self.name = name
            isReleasedWhenClosed = false
        }
    }

    func testAWindowIsFoundByItsNameWhileItExists() {
        _ = NSApplication.shared
        let application = MacApplication()
        weak var released: NamedWindow?
        autoreleasepool {
            let reactions = NamedWindow(name: "reactions")
            released = reactions
            XCTAssertTrue(application.hasWindow(named: "reactions"))
            XCTAssertFalse(application.hasWindow(named: "volume"))
            XCTAssertFalse(application.hasWindow(named: ""))
        }
        XCTAssertNil(released)
        XCTAssertFalse(application.hasWindow(named: "reactions"))
    }
}
