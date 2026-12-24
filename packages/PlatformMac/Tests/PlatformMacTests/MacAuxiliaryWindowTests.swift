import AppKit
import XCTest
@testable import PlatformMac

final class MacAuxiliaryWindowTests: XCTestCase {
    private func make(_ kind: PlatformAuxiliaryWindowKind) throws -> MacAuxiliaryWindow {
        _ = NSApplication.shared
        let made = Platform.current.application.makeAuxiliaryWindow(kind, contentRect: CGRect(x: 30, y: 40, width: 320, height: 240), title: "Title")
        let window = try XCTUnwrap(made as? MacAuxiliaryWindow)
        addTeardownBlock { window.close() }
        return window
    }

    private func key(_ code: UInt16, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: code))
    }

    func testMediaWindowFloatsOnEverySpaceAndReportsHiding() throws {
        let window = try make(.media)
        XCTAssertEqual(window.frame, CGRect(x: 30, y: 40, width: 320, height: 240))
        XCTAssertEqual(window.level, .modalPanel)
        XCTAssertTrue(window.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
        XCTAssertTrue(window.isMovableByWindowBackground && window.isResizable && !window.canBecomeKey && !window.hidesOnDeactivate)
        var hidden = 0
        window.onClose = { hidden += 1 }
        window.hide()
        XCTAssertEqual(hidden, 1)
        window.onClose = nil
    }

    func testKindsKeepTheirStyleAndStartHidden() throws {
        let panel = try make(.panel), dialog = try make(.dialog), window = try make(.window)
        XCTAssertEqual(panel.styleMask.intersection([.titled, .closable, .resizable, .utilityWindow]), [.titled, .closable, .resizable, .utilityWindow])
        XCTAssertEqual(dialog.styleMask.intersection([.titled, .closable, .resizable, .utilityWindow]), [.titled, .closable])
        XCTAssertEqual(window.styleMask.intersection([.titled, .closable, .resizable, .utilityWindow]), [.titled, .closable, .resizable])
        for item in [panel, dialog, window] {
            XCTAssertTrue(!item.isVisible && !item.hidesOnDeactivate && !item.isReleasedWhenClosed && item.canBecomeKey)
            XCTAssertEqual(item.title, "Title")
            XCTAssertEqual(item.contentRect(forFrameRect: item.frame).size, CGSize(width: 320, height: 240))
        }
    }

    func testAnEffectWindowNeverTakesClicksOrFocusAndLeavesWithItsOwner() throws {
        let effect = try make(.effect), owner = try make(.window), content = NSView()
        XCTAssertTrue(effect.ignoresMouseEvents && !effect.canBecomeKey && !effect.canBecomeMain && !effect.isOpaque && !effect.hasShadow)
        XCTAssertEqual(effect.level, .popUpMenu)
        XCTAssertEqual(effect.frame, CGRect(x: 30, y: 40, width: 320, height: 240))
        effect.content = content
        effect.owner = owner
        XCTAssertTrue(effect.parent === owner && content.window === effect)
        effect.owner = nil
        effect.hide()
        XCTAssertTrue(effect.parent == nil && owner.childWindows?.isEmpty != false && !effect.isVisible)
    }

    func testContentLimitsFloatingAndFrameCallbacks() throws {
        let window = try make(.panel), content = NSView()
        window.content = content
        XCTAssertTrue(window.contentView === content && window.contentHost === content)
        window.minimumContentSize = CGSize(width: 250, height: 44)
        window.maximumContentSize = CGSize(width: 900, height: 800)
        XCTAssertEqual(window.contentMinSize, CGSize(width: 250, height: 44))
        XCTAssertEqual(window.contentMaxSize, CGSize(width: 900, height: 800))
        window.isFloating = true
        XCTAssertEqual(window.level, .floating)
        window.isFloating = false
        XCTAssertEqual(window.level, .normal)
        var changes = 0
        window.onFrameChange = { changes += 1 }
        window.setFrame(window.frame.insetBy(dx: -20, dy: -20))
        XCTAssertGreaterThan(changes, 0)
        window.content = nil
        XCTAssertNil(content.window)
    }

    func testClosingAsksTheOwnerAndEscapeReachesOnlyDialogs() throws {
        let dialog = try make(.dialog), panel = try make(.panel)
        XCTAssertTrue(dialog.windowShouldClose(dialog))
        var closes = 0, escapes = 0
        dialog.onClose = { closes += 1 }
        XCTAssertFalse(dialog.windowShouldClose(dialog))
        XCTAssertEqual(closes, 1)
        for window in [dialog, panel] { window.onEscape = { escapes += 1 } }
        dialog.sendEvent(try key(53, in: dialog))
        dialog.cancelOperation(nil)
        XCTAssertEqual(escapes, 2)
        XCTAssertFalse(panel is MacDialogWindow)
    }

    func testOnlyEventsWithoutASendingProcessCountAsHardware() throws {
        func event(_ pid: Int64) throws -> PlatformInputEvent {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
            event.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        XCTAssertTrue(try event(0).isFromHardware)
        XCTAssertFalse(try event(Int64(ProcessInfo.processInfo.processIdentifier)).isFromHardware)
    }

    func testReplacingEditedTextTouchesOnlyTheFieldBeingEdited() throws {
        let window = try make(.window), field = NSTextField(string: "old"), other = NSTextField(string: "other")
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        for item in [field, other] { item.isEditable = true; content.addSubview(item) }
        window.content = content
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        window.replaceEditedText(of: other, with: "new")
        XCTAssertEqual(editor.string, "old")
        window.replaceEditedText(of: field, with: "new text")
        XCTAssertEqual(editor.string, "new text")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 8, length: 0))
        XCTAssertFalse(window.hasSheet)
    }

    func testTypedFieldTakesOnlyTypedTextWithinItsLimit() throws {
        _ = NSApplication.shared
        var typed: [String] = []
        let field = try XCTUnwrap(Platform.current.application.makeTypedField(label: "Phrase", rule: PlatformTypedTextRule(limit: 5)) { typed.append($0) })
        let native = try XCTUnwrap(field.host as? NSTextView)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("paste", forType: .string)
        native.paste(nil); native.pasteAsPlainText(nil); native.pasteAsRichText(nil)
        XCTAssertFalse(native.readSelection(from: pasteboard) || native.readSelection(from: pasteboard, type: .string))
        XCTAssertTrue(typed.isEmpty && field.text.isEmpty)
        for text in ["ab", "c\n", "cdef", "cde"] { native.insertText(text, replacementRange: native.selectedRange()) }
        XCTAssertEqual(typed, ["ab", "abcde"])
        XCTAssertEqual(field.text, "abcde")
        native.setSelectedRange(NSRange(location: 0, length: 5))
        native.setMarkedText("é", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 5))
        native.didChangeText()
        XCTAssertEqual(typed.last, "")
        XCTAssertEqual(native.accessibilityLabel(), "Phrase")
        field.text = ""
        XCTAssertEqual(native.string, "")
    }

    func testExclusionLeavesOnlyTheProtectedAreaUnpainted() throws {
        let compositor = Platform.current.compositor, host = NSView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        host.wantsLayer = true
        host.layer?.backgroundColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        func painted(_ x: Int, _ y: Int) throws -> Bool {
            let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            host.layer?.render(in: context)
            let pixels = [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
            return pixels[((39 - y) * 40 + x) * 4 + 3] == 255
        }
        XCTAssertTrue(compositor.exclude([CGRect(x: 0, y: 0, width: 20, height: 10), CGRect(x: 30, y: 30, width: 5, height: 5)], from: host))
        XCTAssertEqual([try painted(5, 5), try painted(32, 32)], [false, false])
        XCTAssertEqual([try painted(5, 15), try painted(25, 5), try painted(37, 37)], [true, true, true])
        XCTAssertTrue(compositor.exclude([], from: host))
        XCTAssertTrue(try painted(5, 5))
        XCTAssertNil(host.layer?.mask)
        let bare = NSView(frame: host.frame)
        XCTAssertFalse(compositor.exclude([host.bounds], from: bare))
        XCTAssertTrue(compositor.exclude([], from: bare))
    }

    private final class Host: NSView {
        private let usesFlippedCoordinates: Bool

        init(flipped: Bool) {
            usesFlippedCoordinates = flipped
            super.init(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
            wantsLayer = true
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { usesFlippedCoordinates }
    }

    func testExclusionStaysWhereAFlippedHostShowsIt() throws {
        _ = NSApplication.shared
        let compositor = Platform.current.compositor, hole = CGRect(x: 10, y: 4, width: 20, height: 8)
        for (containerIsFlipped, hostIsFlipped) in [(false, false), (false, true), (true, false), (true, true)] {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 40, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let container = Host(flipped: containerIsFlipped), host = Host(flipped: hostIsFlipped)
            XCTAssertTrue(compositor.exclude([hole], from: host))
            window.contentView = container
            let frame = try XCTUnwrap(container.superview)
            frame.wantsLayer = true
            container.addSubview(host)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            XCTAssertNotNil(host.layer?.superlayer)
            host.layer?.backgroundColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
            let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            try XCTUnwrap(frame.layer).render(in: context)
            let pixels = [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
            func painted(_ point: CGPoint) -> Bool {
                let seen = host.convert(point, to: nil), start = ((39 - Int(seen.y)) * 40 + Int(seen.x)) * 4
                return pixels[start] > 200 && pixels[start + 1] < 90
            }
            let label = "container flipped: \(containerIsFlipped), host flipped: \(hostIsFlipped)"
            XCTAssertFalse(painted(CGPoint(x: hole.midX, y: hole.midY)), label)
            XCTAssertTrue(painted(CGPoint(x: hole.midX, y: 40 - hole.midY)), label)
            XCTAssertTrue(painted(CGPoint(x: 5, y: hole.midY)), label)
        }
    }

    func testPausingStopsAndResumesTheHostClock() throws {
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 10, height: 10)), compositor = Platform.current.compositor
        host.wantsLayer = true
        compositor.setPaused(true, for: host)
        XCTAssertEqual(host.layer?.speed, 0)
        compositor.setPaused(false, for: host)
        XCTAssertEqual(host.layer?.speed, 1)
        XCTAssertEqual(host.layer?.timeOffset, 0)
    }

    func testLayersReportWhatIsPaintedAndWhatMoves() {
        let layer = CAShapeLayer(), child = CALayer()
        layer.addSublayer(child)
        XCTAssertTrue(child.parentSurface === layer && layer.childSurfaces.first === child)
        XCTAssertEqual(child.fillAlpha, 0)
        child.backgroundColor = CGColor(gray: 0, alpha: 0.5)
        layer.fillColor = CGColor(gray: 0, alpha: 0.75)
        XCTAssertEqual([child.fillAlpha, layer.fillAlpha], [0.5, 0.75])
        XCTAssertFalse(child.hasContents || child.isMoving)
        child.add(CABasicAnimation(keyPath: "opacity"), forKey: "fade")
        XCTAssertFalse(child.isMoving)
        child.add(CABasicAnimation(keyPath: "transform.scale"), forKey: "grow")
        XCTAssertTrue(child.isMoving)
        child.isHidden = true
        XCTAssertFalse(child.isShown)
    }

    func testTitlebarButtonFramesFollowTheVisibleButtons() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        XCTAssertEqual(window.titlebarButtonFrames.count, 3)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        XCTAssertEqual(window.titlebarButtonFrames.first, close.superview?.convert(close.frame, to: nil))
        close.isHidden = true
        XCTAssertEqual(window.titlebarButtonFrames.count, 2)
        let plain = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        plain.isReleasedWhenClosed = false
        XCTAssertTrue(plain.titlebarButtonFrames.isEmpty)
    }
}
