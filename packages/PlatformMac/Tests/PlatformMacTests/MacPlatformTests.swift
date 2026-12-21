import AppKit
import XCTest
import LoomCompiler
import LoomUI
import PlatformLoom
@testable import PlatformMac

final class MacPlatformTests: XCTestCase, PlatformSurfacePalette {
    var background = NSColor.white, lightBackground = NSColor.white, darkBackground = NSColor.black
    var appearance = NSAppearance(named: .aqua)!, isDark = false, usesPlainMaterial = true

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
        background = .black; appearance = NSAppearance(named: .darkAqua)!; isDark = true; view.replaceTheme(.dark)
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
        XCTAssertTrue(NSClassFromString(Platform.providerClassNames[0]) === MacPlatform.self); XCTAssertTrue(Platform.current is MacPlatform)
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
    func testApplicationAndWorkspaceNotificationsKeepTheirIdentities() {
        let app = MacApplication()
        XCTAssertEqual(app.notification(.didHide), NSApplication.didHideNotification); XCTAssertEqual(app.notification(.willTerminate), NSApplication.willTerminateNotification)
        XCTAssertEqual(Set(PlatformApplicationEvent.allCases.map(app.notification)).count, PlatformApplicationEvent.allCases.count)
        XCTAssertEqual(MacWorkspace.name(of: .didWake), NSWorkspace.didWakeNotification); XCTAssertEqual(MacWorkspace.name(of: .sessionDidResignActive), NSWorkspace.sessionDidResignActiveNotification)
        XCTAssertEqual(Set(PlatformWorkspaceEvent.allCases.map(MacWorkspace.name)).count, PlatformWorkspaceEvent.allCases.count)
    }
    func testModifierAndPasteboardRawValuesMatchAppKit() {
        let flags: [PlatformModifierFlags] = [.command, .option, .shift, .control, .function]
        let native: [NSEvent.ModifierFlags] = [.command, .option, .shift, .control, .function]
        XCTAssertEqual(flags.map(\.rawValue), native.map(\.rawValue)); let types: [PlatformPasteboardType] = [.string, .rtf, .html, .png, .tiff, .pdf, .fileURL, .url, .rtfd]
        let nativeTypes: [NSPasteboard.PasteboardType] = [.string, .rtf, .html, .png, .tiff, .pdf, .fileURL, .URL, .rtfd]
        XCTAssertEqual(types.map(\.rawValue), nativeTypes.map(\.rawValue))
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
    }
}
