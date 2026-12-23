import AppKit
import CoreServices
import XCTest
import LoomCompiler
import LoomUI
import PlatformLoom
@testable import PlatformMac

final class MacPlatformTests: XCTestCase, PlatformSurfacePalette {
    func testPreviewFontKeepsTheFamilyAndBothTraits() throws {
        let original = try XCTUnwrap(NSFont(name: "Helvetica", size: 18))
        let bold = NSFontManager.shared.convert(original, toHaveTrait: .boldFontMask)
        let font = MacPlatform().fonts.nativeFont(named: original.fontName, size: 18, bold: true, italic: true)
        XCTAssertEqual(font as? NSFont, NSFontManager.shared.convert(bold, toHaveTrait: .italicFontMask))
    }

    func testPDFRejectsOverflowInsteadOfReturningPartialPages() throws {
        let text = NSAttributedString(string: String(repeating: "Line\n", count: 60), attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let platform = MacPlatform()
        let size = CGSize(width: 200, height: 160)
        func pdf(pages: Int = 100, bytes: Int = 1 << 24) -> Data? {
            platform.pdf(of: text, layout: PlatformPDFLayout(page: size, margin: 20, maximumPages: pages, maximumBytes: bytes))
        }
        let data = try XCTUnwrap(pdf())
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertGreaterThan(document.numberOfPages, 1)
        XCTAssertEqual(document.page(at: 1)?.getBoxRect(.mediaBox).size, size)
        XCTAssertNotNil(pdf(pages: document.numberOfPages))
        XCTAssertNil(pdf(pages: document.numberOfPages - 1))
        XCTAssertNil(pdf(bytes: 100))
    }

    var background = PlatformColor(NSColor.white), lightBackground = PlatformColor(NSColor.white), darkBackground = PlatformColor(NSColor.black)
    var appearance = PlatformAppearance.light, isDark = false, usesPlainMaterial = true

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

    func testGlassButtonHasOnlyOneHostAboveItsEffect() throws {
        _ = NSApplication.shared
        let document = try LoomCompiler.compile(#"ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 20, interactive: true).id("button") }"#)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.makeGlass = { Platform.current.glass.loomSurface($0, palette: { self }) }
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
        view.updateNow()
        let host = try XCTUnwrap(view.hostedGlassView(id: "button") as? MacGlassSurface)
        XCTAssertTrue(host.superview === view); XCTAssertEqual(host.subviews, [try XCTUnwrap(host.effectView)]); XCTAssertEqual(host.effectView.frame, host.bounds); XCTAssertNil(host.hitTest(.zero))
        for hidden in [true, false] { host.isHidden = hidden; XCTAssertEqual(host.effectView.isHidden, hidden) }
        background = darkBackground; appearance = .dark; isDark = true; view.replaceTheme(.dark)
        XCTAssertEqual(host.forceAppearance, .forceDark); XCTAssertEqual(host.effectView.appearance?.glassAppearance, .forceDark)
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

    func testTypefacesReportTheFontAndGlyphsThatDrawEachRun() {
        let system = Platform.current.fonts.typeface(named: nil, size: 26), emoji = Platform.current.fonts.typeface(named: "AppleColorEmoji", size: 20)
        XCTAssertEqual(system.runs(in: "a😀").map(\.glyphs.count), [1, 1]); XCTAssertEqual(system.runs(in: "a😀").last?.font, CTFontCopyPostScriptName(CTFontCreateForString(NSFont.systemFont(ofSize: 26), "😀" as CFString, CFRange(location: 0, length: 2))) as String)
        XCTAssertEqual(emoji.glyphCount(in: "👩🏽‍🚀"), 1); XCTAssertEqual(emoji.glyphName(emoji.runs(in: "😀")[0].glyphs[0]), "u1F600")
        XCTAssertEqual(system.width(of: "To AV"), CTLineGetTypographicBounds(LoomCoreTextBackend.line("To AV", font: .systemFont(ofSize: 26)), nil, nil, nil))
        XCTAssertTrue(system.renders("∴")); XCTAssertFalse(system.renders("\u{10FFFE}")); XCTAssertFalse(system.renders(""))
    }

    func testPasteboardRoundTripsTextDataTypesAndOrderedFiles() {
        let native = NSPasteboard.withUniqueName()
        defer { native.releaseGlobally() }
        let pasteboard = MacPasteboard(native)
        let custom = PlatformPasteboardType("org.telegram.platform-services.test")
        XCTAssertTrue(pasteboard.copy("hello")); XCTAssertEqual(native.string(forType: .string), "hello"); XCTAssertTrue(pasteboard.hasString); _ = pasteboard.addTypes([custom])
        XCTAssertTrue(pasteboard.setData(Data([1, 2, 3]), forType: custom)); XCTAssertEqual(pasteboard.data(forType: custom), Data([1, 2, 3])); XCTAssertEqual(pasteboard.availableType(from: [.html, custom]), custom)
        XCTAssertEqual(pasteboard.changeCount, native.changeCount); XCTAssertTrue(pasteboard.writeFileURLs([URL(fileURLWithPath: "/tmp/platform-services")])); XCTAssertEqual((native.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.map(\.path), ["/tmp/platform-services"])
        native.clearContents()
        let urls = ["one", "two", "one"].map { URL(fileURLWithPath: "/tmp/" + $0) }
        let items = urls.map { url -> NSPasteboardItem in let item = NSPasteboardItem(); item.setString(url.absoluteString, forType: .fileURL); return item }
        XCTAssertTrue(native.writeObjects(items)); XCTAssertEqual(pasteboard.pasteboardItems.compactMap(\.fileURL), urls); XCTAssertTrue(pasteboard.pasteboardItems.allSatisfy { $0.types.contains(.fileURL) }); XCTAssertFalse(pasteboard.canReadImage)
    }
    func testADownloadedFileIsQuarantinedForTelegram() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("report #1 \(UUID()).pdf")
        try Data("pdf".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        Platform.current.workspace.markDownloaded(file)
        let properties = try XCTUnwrap(URL(fileURLWithPath: file.path).resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertEqual(properties[kLSQuarantineAgentNameKey as String] as? String, "Telegram")
        XCTAssertEqual(properties[kLSQuarantineTypeKey as String] as? String, kLSQuarantineTypeOtherDownload as String)
        XCTAssertEqual(try Data(contentsOf: file), Data("pdf".utf8))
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
        XCTAssertEqual(screens.all.map { $0.frame }, NSScreen.screens.map { $0.frame }); XCTAssertEqual(screens.main?.backingScaleFactor, NSScreen.main?.backingScaleFactor); XCTAssertEqual(screens.main?.visibleFrame, NSScreen.main?.visibleFrame)
        XCTAssertEqual(accessibility.reduceMotion, NSWorkspace.shared.accessibilityDisplayShouldReduceMotion); XCTAssertEqual(accessibility.reduceTransparency, NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency); XCTAssertEqual(accessibility.voiceOverEnabled, NSWorkspace.shared.isVoiceOverEnabled)
    }
    func testColorsAndDisplayProfilesRoundTrip() throws {
        let colors: [NSColor] = [.clear, NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 0.4), NSColor(displayP3Red: 1, green: 0, blue: 0.5, alpha: 0.25),
                                 NSColor(white: 0.3, alpha: 0), NSColor(deviceCyan: 0.1, magenta: 0.2, yellow: 0.3, black: 0.4, alpha: 0.5)]
        for color in colors { XCTAssertEqual(PlatformColor(color.cgColor).cgColor, color.cgColor) }
        XCTAssertEqual(PlatformColor(colors[1].cgColor), PlatformColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4))
        XCTAssertEqual(PlatformColor(space: .sRGB, components: [1]).cgColor.alpha, 0)
        let profile = PlatformColorSpace.profile(try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)?.copyICCData()) as Data)
        XCTAssertTrue(CFEqual(try XCTUnwrap(profile.cgColorSpace), try XCTUnwrap(PlatformColorSpace.displayP3.cgColorSpace)))
        XCTAssertNil(PlatformColorSpace.profile(Data([1])).cgColorSpace)
        for (screen, native) in zip(MacScreens().all, NSScreen.screens) {
            XCTAssertEqual(screen.backingScaleFactor, native.backingScaleFactor)
            XCTAssertTrue(CFEqual(try XCTUnwrap(screen.colorSpace?.cgColorSpace), try XCTUnwrap(native.colorSpace?.cgColorSpace)))
        }
    }
    func testStraightRGBAKeepsTransparentColorsAndChecksDimensions() throws {
        let bytes = Data([230, 85, 12, 64, 127, 30, 20, 0])
        let image = try XCTUnwrap(PlatformImage.straightRGBA(width: 2, height: 1, bytes: bytes))
        XCTAssertEqual(image.alphaInfo, .last)
        XCTAssertEqual((image.dataProvider?.data).map { $0 as Data }, bytes)
        XCTAssertNil(PlatformImage.straightRGBA(width: 1, height: 1, bytes: bytes))
        XCTAssertNil(PlatformImage.straightRGBA(width: Int.max, height: 2, bytes: bytes))
    }

    func testCopyImageWritesPNGAndTIFFWithoutClearingOnConversionFailure() throws {
        final class MissingPixels: PlatformImageStorage {
            func pixels() -> PlatformPixels? { nil }
        }
        let native = NSPasteboard.withUniqueName()
        defer { native.releaseGlobally() }
        let board: PlatformPasteboard = MacPasteboard(native)
        XCTAssertTrue(board.copy("keep"))
        XCTAssertFalse(board.copyImage(PlatformImage(width: 1, height: 1, storage: MissingPixels())))
        XCTAssertEqual(native.string(forType: .string), "keep")
        let pixels = PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 64, 0, 64, 0, 0, 0, 0]))
        let image = try XCTUnwrap(PlatformImage(width: 3, height: 1, pixels: pixels)?.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        XCTAssertTrue(board.copyImage(PlatformImage(image)))
        XCTAssertNil(native.string(forType: .string))
        XCTAssertEqual(try XCTUnwrap(native.data(forType: .png)), try XCTUnwrap(bitmap.representation(using: .png, properties: [:])))
        XCTAssertEqual(try XCTUnwrap(native.data(forType: .tiff)), try XCTUnwrap(bitmap.tiffRepresentation))
    }
    func testImagesRoundTripTransparencyScaleAndDimensions() throws {
        let bytes = Data([255, 0, 0, 255, 0, 64, 0, 64, 0, 0, 0, 0, 10, 20, 30, 255, 0, 0, 128, 128, 1, 1, 1, 1])
        for space in [PlatformColorSpace.sRGB, .displayP3] {
            let pixels = PlatformPixels(premultipliedRGBA: bytes, colorSpace: space)
            let image = try XCTUnwrap(PlatformImage(width: 3, height: 2, scale: 2, pixels: pixels)), native = try XCTUnwrap(image.cgImage)
            XCTAssertEqual([native.width, native.height], [3, 2])
            let back = PlatformImage(native, scale: 2)
            XCTAssertTrue(back.cgImage === native)
            XCTAssertEqual(back.pixels, pixels)
            XCTAssertEqual([back.width, back.height], [3, 2]); XCTAssertEqual(back.size, CGSize(width: 1.5, height: 1))
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let image = try XCTUnwrap(PlatformImage(width: 3, height: 2, scale: 2, pixels: PlatformPixels(premultipliedRGBA: bytes)))
        XCTAssertTrue(MacPasteboard(board).write(fileURLs: [URL(fileURLWithPath: "/tmp/a")], images: [image]))
        XCTAssertEqual(board.pasteboardItems?.count, 2)
        let pasted = try XCTUnwrap((board.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage])?.last)
        XCTAssertEqual(pasted.size, image.size); XCTAssertEqual(pasted.representations.first?.pixelsWide, 3)
    }
    func testApplicationAndWorkspaceNotificationsKeepTheirIdentities() {
        let app = MacApplication()
        XCTAssertEqual(app.notification(.didHide), NSApplication.didHideNotification); XCTAssertEqual(app.notification(.willTerminate), NSApplication.willTerminateNotification)
        XCTAssertEqual(Set(PlatformApplicationEvent.allCases.map(app.notification)).count, PlatformApplicationEvent.allCases.count)
        XCTAssertEqual(MacWorkspace.name(of: .didWake), NSWorkspace.didWakeNotification); XCTAssertEqual(MacWorkspace.name(of: .sessionDidResignActive), NSWorkspace.sessionDidResignActiveNotification)
        XCTAssertEqual(Set(PlatformWorkspaceEvent.allCases.map(MacWorkspace.name)).count, PlatformWorkspaceEvent.allCases.count)
    }
    func testTheScreenLockComesFromTheDistributedCenter() {
        let workspace = MacWorkspace(), center = NotificationCenter()
        workspace.distributed = center
        var events: [PlatformWorkspaceEvent] = []
        let observations = PlatformWorkspaceEvent.allCases.map { event in workspace.observe(event) { events.append(event) } }
        func toggle() { ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"].forEach { center.post(name: Notification.Name($0), object: nil) } }
        toggle()
        XCTAssertEqual(events, [.screenDidLock, .screenDidUnlock])
        observations.forEach { $0.cancel() }
        toggle()
        XCTAssertEqual(events.count, 2)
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
    func testDeliveredZoomGesturesReachTheView() {
        final class Gesture: NSEvent {
            var kindOfGesture = NSEvent.EventType.magnify
            override var type: NSEvent.EventType { kindOfGesture }
        }
        final class Recorder: NSResponder {
            var received: [NSEvent.EventType] = []
            override func magnify(with event: NSEvent) { received.append(event.type) }
            override func smartMagnify(with event: NSEvent) { received.append(event.type) }
        }
        let view = NSView(), recorder = Recorder(), event = Gesture()
        view.nextResponder = recorder
        view.deliver(event)
        event.kindOfGesture = .smartMagnify
        view.deliver(event)
        XCTAssertEqual(recorder.received, [.magnify, .smartMagnify])
    }

    func testAfterAnimationsRunsOnceTheBatchIsCommitted() {
        let mac = MacPlatform().compositor, headless = Platform.headless().compositor
        var ended: [String] = []
        headless.batch(animated: false) { headless.afterAnimations { ended.append("headless") } }
        mac.batch(animated: false) {
            mac.afterAnimations { ended.append("mac") }
            XCTAssertEqual(ended, ["headless"])
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(ended, ["headless", "mac"])
    }

    func testModifierAndPasteboardRawValuesMatchAppKit() {
        let flags: [PlatformModifierFlags] = [.command, .option, .shift, .control, .function]
        let native: [NSEvent.ModifierFlags] = [.command, .option, .shift, .control, .function]
        XCTAssertEqual(flags.map(\.rawValue), native.map(\.rawValue)); let types: [PlatformPasteboardType] = [.string, .rtf, .html, .png, .tiff, .pdf, .fileURL, .url, .rtfd]
        let nativeTypes: [NSPasteboard.PasteboardType] = [.string, .rtf, .html, .png, .tiff, .pdf, .fileURL, .URL, .rtfd]
        XCTAssertEqual(types.map(\.rawValue), nativeTypes.map(\.rawValue))
    }
    func testRemovingModifiersKeepsTheRestOfThePress() throws {
        let press = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 3, y: 5), modifierFlags: [.control, .shift], timestamp: 4,
                                                     windowNumber: 0, context: nil, eventNumber: 7, clickCount: 2, pressure: 1))
        let plain = try XCTUnwrap(press.removingModifiers(.control)?.nativeEvent)
        XCTAssertEqual(plain.modifiers, .shift)
        XCTAssertEqual(plain.type, .leftMouseDown)
        XCTAssertEqual(plain.locationInWindow, press.locationInWindow)
        XCTAssertEqual([plain.clickCount, plain.eventNumber], [2, 7])
        XCTAssertTrue(press.removingModifiers(.option) === press)
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: 0,
                                                 context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertNil(key.removingModifiers(.control))
    }

    func testNotificationsKeepTheStringKeyedUserInfoAndConvertPhotos() {
        let delivered = MacNotifications.described("reply-1", ["accountId": Int64(7), "timestamp": Int32(9), 1: "dropped"])
        XCTAssertEqual([delivered.identifier, MacNotifications.described(nil, nil).identifier], ["reply-1", ""]); XCTAssertTrue(delivered.userInfo["accountId"] as? Int64 == 7 && delivered.userInfo["timestamp"] as? Int32 == 9 && delivered.userInfo.count == 2)
        XCTAssertEqual(MacWorkspace().iconImage(forFileExtension: "txt", pixelSize: CGSize(width: 60, height: 60)).flatMap(MacNotifications.imageData).flatMap(NSImage.init(data:))?.size, NSSize(width: 50, height: 50))
    }
    func testSharedPanelOptionsApplyToOpenAndSaveWithoutPresenting() {
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
        let open = NSOpenPanel(); open.canChooseFiles = false; open.canChooseDirectories = true; open.allowsMultipleSelection = true
        MacFilePanels.configure(open, directoryURL: directory, message: "Open", prompt: "Choose", appearanceName: NSAppearance.Name.aqua.rawValue)
        XCTAssertEqual(open.directoryURL, directory); XCTAssertEqual(open.message, "Open"); XCTAssertEqual(open.prompt, "Choose"); XCTAssertEqual(open.appearance?.name, .aqua); XCTAssertFalse(open.canChooseFiles); XCTAssertTrue(open.canChooseDirectories); XCTAssertTrue(open.allowsMultipleSelection)
        let save = NSSavePanel(); save.nameFieldStringValue = "note.txt"; save.message = "kept"; let bare = NSOpenPanel(); let bareMessage = bare.message
        MacFilePanels.configure(save, directoryURL: nil, message: nil, prompt: nil, appearanceName: "not-an-appearance"); MacFilePanels.configure(bare, directoryURL: nil, message: nil, prompt: nil, appearanceName: nil)
        XCTAssertEqual(save.nameFieldStringValue, "note.txt"); XCTAssertEqual(save.message, "kept"); XCTAssertEqual(save.prompt, "Save"); XCTAssertNil(save.appearance); XCTAssertEqual(bare.message, bareMessage); XCTAssertNil(bare.appearance)
        MacFilePanels.configure(save, directoryURL: directory, message: "Save", prompt: "Store", appearanceName: NSAppearance.Name.aqua.rawValue)
        XCTAssertEqual(save.directoryURL, directory); XCTAssertEqual(save.message, "Save"); XCTAssertEqual(save.prompt, "Store"); XCTAssertEqual(save.appearance?.name, .aqua); XCTAssertEqual(save.nameFieldStringValue, "note.txt")
        let file = URL(fileURLWithPath: "/tmp/note.txt")
        guard case let .chosen(urls) = MacFilePanels.result(.OK, { [file] }), case let .chosen(url) = MacFilePanels.result(.OK, { file }), case .cancelled = MacFilePanels.result(.cancel, { file }), case .failed = MacFilePanels.result(.OK, { nil as URL? }), case .failed = MacFilePanels.result(.abort, { file }) else { return XCTFail() }
        XCTAssertEqual(urls, [file]); XCTAssertEqual(url, file)
        func once(_ host: PlatformPanelHost, openPanel: Bool = false) -> [String] {
            var order: [String] = []; let done = expectation(description: "\(host)"); done.assertForOverFulfill = true
            let present: (PlatformPanel) -> Void = { panel in order.append("will"); DispatchQueue.main.async { panel.cancel() } }
            if openPanel { _ = MacFilePanels().open(.init(message: "Open"), host: host, willPresent: present, completion: { order.append($0.value == nil ? "cancel" : "value"); done.fulfill() }) }
            else { _ = MacFilePanels().save(.init(nameFieldStringValue: "note.txt"), host: host, willPresent: present, completion: { order.append($0.value == nil ? "cancel" : "value"); done.fulfill() }) }
            wait(for: [done], timeout: 2); return order
        }
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        XCTAssertEqual(once(.floating, openPanel: true), ["will", "cancel"]); XCTAssertEqual(once(.sheet(window: window)), ["will", "cancel"]); XCTAssertEqual(once(.sheet(window: NSObject())), ["will", "cancel"])
        window.level = .floating
        XCTAssertEqual(once(.above(window: window)), ["will", "cancel"]); XCTAssertEqual(window.level, .floating)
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

    func testPointerEventConvertsAllRequestFieldsWithoutPostingGlobalEvents() throws {
        final class ScaledWindow: NSWindow {
            var scale: CGFloat = 1
            override var backingScaleFactor: CGFloat { scale }

            convenience init(scale: CGFloat) {
                self.init(contentRect: CGRect(x: 0, y: 0, width: 320, height: 240), styleMask: .borderless, backing: .buffered, defer: false)
                self.scale = scale
                isReleasedWhenClosed = false
            }
        }

        final class DetachedWindow: PlatformWindow {
            var frame: CGRect { .zero }
            var isKeyWindow: Bool { false }
            var canBecomeKey: Bool { false }
            var windowNumber: Int { 999 }
            var backingScaleFactor: CGFloat { 1 }
            var visibleScreenFrame: CGRect? { nil }
            var contentHost: PlatformHost? { nil }
            func hasFocus(in host: PlatformHost) -> Bool { false }
            func orderFrontRegardless() {}
            func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
            func convertToScreen(_ rect: CGRect) -> CGRect { rect }
            func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
            var pointerLocation: CGPoint { .zero }
            var isExposed: Bool { false }
            func host(at point: CGPoint) -> PlatformHost? { nil }
        }

        _ = NSApplication.shared
        let application = MacApplication()
        let previousCurrentEvent = NSApp.currentEvent
        let location = CGPoint(x: 43.5, y: 71.25)
        let timestamp: TimeInterval = 1234.5
        let modifiers: PlatformModifierFlags = [.command, .shift]
        let phases: [(PlatformEventKind, NSEvent.EventType, Float)] = [
            (.mouseDown, .leftMouseDown, 1),
            (.mouseUp, .leftMouseUp, 0),
            (.rightMouseDown, .rightMouseDown, 1),
            (.rightMouseUp, .rightMouseUp, 0),
        ]

        for scale in [CGFloat(1), CGFloat(2)] {
            let window = ScaledWindow(scale: scale)
            XCTAssertEqual(window.backingScaleFactor, scale)
            for (kind, expectedType, expectedPressure) in phases {
                let request = PlatformPointerEventRequest(
                    kind: kind,
                    location: location,
                    window: window,
                    timestamp: timestamp,
                    clickCount: 2,
                    modifiers: modifiers
                )
                let event = try XCTUnwrap(application.pointerEvent(request)?.nativeEvent)
                XCTAssertEqual(event.type, expectedType)
                XCTAssertEqual(event.pressure, expectedPressure)
                XCTAssertEqual(event.windowNumber, window.windowNumber)
                XCTAssertEqual(event.locationInWindow, location)
                XCTAssertEqual(event.timestamp, timestamp)
                XCTAssertEqual(event.clickCount, 2)
                XCTAssertEqual(event.modifierFlags.intersection(.deviceIndependentFlagsMask), [.command, .shift])
                XCTAssertEqual(event.modifiers, modifiers)
                XCTAssertTrue(NSApp.currentEvent === previousCurrentEvent)
            }
        }

        let detachedRequest = PlatformPointerEventRequest(
            kind: .rightMouseDown,
            location: location,
            window: DetachedWindow(),
            timestamp: timestamp,
            clickCount: 2,
            modifiers: modifiers
        )
        XCTAssertNil(application.pointerEvent(detachedRequest))
        XCTAssertTrue(NSApp.currentEvent === previousCurrentEvent)
    }
}
