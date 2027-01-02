import Colors; import Foundation; import PlatformServices
import LoomApp; import LoomCore; import LoomNavigation; import LoomSignalBridge
@testable import LoomUI
import RichTextEditorCore
import XCTest
@testable import RichTextEditorViews
#if DRAWS_PICTURES
import LoomDesktop
@testable import LoomRenderer
#endif

typealias TestHostView = LoomHostView
typealias TestWindow = PortableWindow

private let preparedPlatform: Void = {
    _ = PortableWindow(size: .zero)
}()

func prepareTestPlatform() { _ = preparedPlatform }
func makeTestWindow() -> PortableWindow { PortableWindow(size: CGSize(width: 600, height: 800)) }
private var editorWindow: PortableWindow?

func makeEditorWindow(_ view: LoomHostView, dark: Bool) -> PortableWindow {
    let window = PortableWindow(size: view.bounds.size)
    editorWindow = window
    show(view, in: window)
    return window
}

func testWindow(of view: LoomHostView) -> LoomViewWindow? { view.window }
func shownView(in window: LoomViewWindow?) -> LoomHostView? { window?.root.subviews.first { $0 is any LoomPageView } }

func show(_ view: LoomHostView, in window: LoomViewWindow?) {
    shownView(in: window)?.removeFromSuperview()
    window?.root.addSubview(view)
}

func requireScrollActions() throws { throw XCTSkip("A document scrolls itself with the frames of a shown window") }
func requirePicturesOfLongTables() throws { throw XCTSkip("A picture of a long table takes minutes in this process") }
func moveContent(of window: PortableWindow, by offset: CGPoint) { window.origin = offset }

func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint = .zero, clicks: Int = 1, in window: LoomViewWindow?) -> TestEvent {
    TestEvent(kind, in: window, at: point, clicks: clicks)
}

func keyEvent(_ characters: String, code: UInt16, shift: Bool = false, in window: LoomViewWindow?) -> TestEvent {
    TestEvent(.keyDown, in: window, key: code, characters: characters, modifiers: shift ? .shift : [])
}

func sendKey(_ event: TestEvent, to canvas: DocumentCanvasSession) {
    guard let window = canvas.view.window, window.focusTarget === canvas.view else {
        _ = canvas.handleKey(event)
        return
    }
    if !window.send(event), let text = event.characters, text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) {
        canvas.insert(text, replacing: NSRange(location: NSNotFound, length: 0))
    }
}

func inEveryAppearance(_ body: () -> Void) throws { body() }
func georgia(size: CGFloat) -> LoomFont? { LoomFont(name: "Georgia", size: size, ascender: size * 0.9, descender: size * -0.2, capHeight: size * 0.7) }
func emojiFont(size: CGFloat) -> LoomFont? { LoomFont(name: "NotoColorEmoji", size: size, ascender: size * 0.95, descender: size * -0.25, capHeight: size * 0.7) }
func attachmentSize(_ image: Any) -> CGSize { (image as? LoomPixelImage)?.pixelSize ?? .zero }

final class CountingLayer: SimpleLayer {
    var placements = 0
    var visibilityWrites = 0
    override var position: CGPoint { didSet { placements += 1 } }
    override var isHidden: Bool { didSet { visibilityWrites += 1 } }
}

class RawTestEvent: LoomInputEvent {
    let eventKind: LoomEventKind
    let eventWindow: LoomHostWindow?
    let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = []
    let eventModifiers: LoomModifierFlags
    let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
    let timestamp: TimeInterval = 0
    let locationInWindow: CGPoint
    let eventNumber = 0
    let clickCount: Int
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0
    let scrollingDeltaX: CGFloat, scrollingDeltaY: CGFloat
    let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false, isARepeat = false
    let magnification: CGFloat = 0, rotation: Float = 0
    let keyCode: UInt16
    let characters: String?
    var charactersIgnoringModifiers: String? { characters }

    init(_ kind: LoomEventKind, in window: LoomHostWindow?, at point: CGPoint = .zero, clicks: Int = 1, key: UInt16 = 0, characters: String? = nil,
         modifiers: LoomModifierFlags = [], scroll: CGSize = .zero) {
        (eventKind, eventWindow, locationInWindow, clickCount) = (kind, window, point, clicks)
        (keyCode, self.characters, eventModifiers) = (key, characters, modifiers)
        (scrollingDeltaX, scrollingDeltaY) = (scroll.width, scroll.height)
    }
}

final class TestEvent: RawTestEvent, PlatformInputEvent {
    private static let kinds: [PlatformEventKind: LoomEventKind] = [.mouseDown: .primaryDown, .mouseDragged: .primaryDragged, .mouseUp: .primaryUp, .rightMouseDown: .secondaryDown, .keyDown: .keyDown]
    let kind: PlatformEventKind
    let stage = 0
    let scrollPhase = PlatformScrollPhase.none, momentumScrollPhase = PlatformScrollPhase.none
    var hostWindow: PlatformWindow? { eventWindow as? PlatformWindow }
    var keyPress: UInt16? { kind == .keyDown ? keyCode : nil }
    var modifiers: PlatformModifierFlags { PlatformModifierFlags(rawValue: UInt(eventModifiers.rawValue)) }

    init(_ kind: PlatformEventKind, in window: LoomHostWindow?, at point: CGPoint = .zero, clicks: Int = 1, key: UInt16 = 0, characters: String? = nil, modifiers: LoomModifierFlags = []) {
        self.kind = kind
        super.init(Self.kinds[kind] ?? .other, in: window, at: point, clicks: clicks, key: key, characters: characters, modifiers: modifiers)
    }
}

extension LoomPageView {
    private var canvas: DocumentCanvasSession { documentTextInput as! DocumentCanvasSession }

    func selectedRange() -> NSRange { canvas.selection }
    func markedRange() -> NSRange { canvas.markedRange }
    func insertText(_ text: String, replacementRange: NSRange) { canvas.insert(text, replacing: replacementRange) }
    func insertText(_ text: NSAttributedString, replacementRange: NSRange) { canvas.insert(text.string, replacing: replacementRange) }
    func setMarkedText(_ text: String, selectedRange: NSRange, replacementRange: NSRange) { canvas.mark(text, selecting: selectedRange, replacing: replacementRange) }
    func setMarkedText(_ text: NSAttributedString, selectedRange: NSRange, replacementRange: NSRange) { canvas.mark(text.string, selecting: selectedRange, replacing: replacementRange) }
    func unmarkText() { canvas.unmark() }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: inout NSRange) -> NSAttributedString? {
        guard let result = canvas.substring(in: range) else { return nil }
        actualRange = result.range
        return result.text
    }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: Never?) -> NSAttributedString? { canvas.substring(in: range)?.text }
    func keyDown(with event: TestEvent) { sendKey(event, to: canvas) }

    func accessibilityPlaceholderValue() -> String? { canvas.accessibility.placeholder }
    func accessibilityValue() -> Any? { canvas.accessibility.value }
    func accessibilityNumberOfCharacters() -> Int { canvas.accessibility.value.utf16.count }
    func accessibilitySelectedTextRange() -> NSRange { canvas.accessibility.selection }
    func setAccessibilitySelectedTextRange(_ range: NSRange) { canvas.accessibilitySelect(range) }
    func accessibilitySelectedText() -> String? { canvas.accessibility.selectedText }
    func accessibilityInsertionPointLineNumber() -> Int { accessibilityLine(for: canvas.accessibility.selection.location) }
    func accessibilityLine(for index: Int) -> Int { canvas.accessibility.lines.lastIndex(where: { $0.location <= index }) ?? 0 }
    func accessibilityRange(forLine line: Int) -> NSRange {
        let lines = canvas.accessibility.lines
        return lines.indices.contains(line) ? lines[line] : NSRange(location: NSNotFound, length: 0)
    }
    func accessibilityFrame(for range: NSRange) -> CGRect { canvas.accessibilityRect(for: range) }
    func accessibilityRange(for point: CGPoint) -> NSRange { canvas.accessibilityRange(at: point) }
    func accessibilityString(for range: NSRange) -> String? {
        let text = canvas.accessibility.value as NSString
        guard range.location >= 0, range.location <= text.length, range.length >= 0, range.length <= text.length - range.location else { return nil }
        return text.substring(with: range)
    }
}

class DrawnEditorTestCase: AppKitTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        #if DRAWS_PICTURES
        DesktopStage.install()
        RenderWindows.drawsFrames = true
        #else
        throw XCTSkip("Nothing draws Loom documents in this process")
        #endif
    }

    func snapshot(_ session: DocumentCanvasSession) -> EditorPicture { snapshot(session.view) }

    func snapshot(_ view: any LoomPageView) -> EditorPicture {
        view.layoutSubtreeIfNeeded()
        return EditorPicture(image: view.capture(scale: 1))
    }
}

struct EditorPicture {
    let image: LoomPixelImage?

    func shows(_ color: PlatformColor, in rect: CGRect, tolerance: CGFloat = 0.12) -> Bool {
        guard let image else { return false }
        let area = rect.integral, wanted = color.sRGB.components, pixels = image.pixels
        return stride(from: max(0, Int(area.minY)), to: min(Int(area.maxY), image.height), by: 1).contains { y in
            stride(from: max(0, Int(area.minX)), to: min(Int(area.maxX), image.width), by: 1).contains { x in
                let start = y * image.bytesPerRow + x * 4, alpha = CGFloat(pixels[start + 3]) / 255
                let shown = [2, 1, 0].map { alpha == 0 ? 0 : CGFloat(pixels[start + $0]) / 255 / alpha } + [alpha]
                return zip(shown, wanted).allSatisfy { abs($0 - $1) < tolerance }
            }
        }
    }
}
