import AppKit
import InputView
import XCTest
@testable import InputTextView

final class EditingSessionTextEffectTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func mounted(_ text: String, width: CGFloat = 300) throws -> (InputEditingSession, NSWindow) {
        let session = InputEditingSession(size: NSSize(width: width, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width + 20, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let surface = try XCTUnwrap(session.makeLoomSurface())
        window.contentView?.addSubview(surface)
        session.inputView.string = text
        session.ensureTextLayout()
        return (session, window)
    }

    func testTextRectsFollowTheLayoutInEditorCoordinates() throws {
        let (session, window) = try mounted("hello world")
        defer { window.close() }
        let first = try XCTUnwrap(session.textRect(forCharacterRange: NSRange(location: 0, length: 1)))
        let second = try XCTUnwrap(session.textRect(forCharacterRange: NSRange(location: 1, length: 1)))
        let word = try XCTUnwrap(session.textRect(forCharacterRange: NSRange(location: 0, length: 5)))
        XCTAssertGreaterThan(first.width, 0)
        XCTAssertGreaterThan(first.height, 0)
        XCTAssertLessThan(first.minX, second.minX)
        XCTAssertEqual(first.minY, second.minY, accuracy: 0.5)
        XCTAssertTrue(word.contains(NSPoint(x: first.midX, y: first.midY)))
        XCTAssertTrue(word.contains(NSPoint(x: second.midX, y: second.midY)))
        XCTAssertTrue(session.hasGlyphs(forCharacterRange: NSRange(location: 0, length: 1)))

        let lines = session.lineTextRects(forCharacterRange: NSRange(location: 0, length: 5))
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.characterRange, NSRange(location: 0, length: 5))
        XCTAssertEqual(lines.first?.rect, word)
    }

    func testWrappedRangesSplitIntoOrderedLines() throws {
        let text = String(repeating: "wrapping words ", count: 12)
        let (session, window) = try mounted(text, width: 160)
        defer { window.close() }
        let range = NSRange(location: 0, length: (text as NSString).length)
        let lines = session.lineTextRects(forCharacterRange: range)
        XCTAssertGreaterThan(lines.count, 1)
        var location = 0
        var previousMaxY = -CGFloat.greatestFiniteMagnitude
        for line in lines {
            XCTAssertEqual(line.characterRange.location, location)
            XCTAssertGreaterThanOrEqual(line.rect.minY, previousMaxY - 0.5)
            location = NSMaxRange(line.characterRange)
            previousMaxY = line.rect.maxY
        }
        XCTAssertEqual(location, range.length)
        let union = lines.dropFirst().reduce(lines[0].rect) { $0.union($1.rect) }
        let whole = try XCTUnwrap(session.textRect(forCharacterRange: range))
        XCTAssertEqual(union.minY, whole.minY, accuracy: 0.5)
        XCTAssertEqual(union.maxY, whole.maxY, accuracy: 0.5)
    }

    func testCharacterIndexAndVisibleRangeRoundTrip() throws {
        let (session, window) = try mounted("abcdef")
        defer { window.close() }
        for index in 0 ..< 6 {
            let rect = try XCTUnwrap(session.textRect(forCharacterRange: NSRange(location: index, length: 1)))
            XCTAssertEqual(session.characterIndex(at: NSPoint(x: rect.minX + 1, y: rect.midY)), index)
        }
        let visible = try XCTUnwrap(session.characterRange(intersecting: session.visibleEditorRect))
        XCTAssertEqual(visible, NSRange(location: 0, length: 6))
        let point = NSPoint(x: 12, y: 7)
        XCTAssertEqual(session.editorPoint(fromWindow: session.windowPoint(fromEditor: point)), point)
    }

    func testEffectColorsCaretAndHostLayer() throws {
        let (session, window) = try mounted("colour")
        defer { window.close() }
        let range = NSRange(location: 1, length: 3)
        session.setEffectColor(.red, forCharacterRange: range)
        let layout = try XCTUnwrap(session.inputView.layoutManager)
        XCTAssertEqual(layout.temporaryAttribute(.foregroundColor, atCharacterIndex: 2, effectiveRange: nil) as? NSColor, .red)
        XCTAssertNil(layout.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil))
        session.clearEffectColor(forCharacterRange: range)
        XCTAssertNil(layout.temporaryAttribute(.foregroundColor, atCharacterIndex: 2, effectiveRange: nil))

        let caret = session.caretColor
        session.caretColor = .clear
        XCTAssertEqual(session.caretColor, .clear)
        XCTAssertEqual(session.inputView.caretColor, .clear)
        session.caretColor = caret
        let hidden = EditorHiddenCaretIndicators()
        session.hideCaretIndicators(into: hidden)
        hidden.restore()

        XCTAssertIdentical(session.effectHostLayer, session.view.editorMount.view.layer)
        XCTAssertEqual(session.isEditorFlipped, session.inputView.isFlipped)
        XCTAssertIdentical(session.editorFont, session.inputView.font)
    }

    func testDrawTextPaintsTheRangeIntoTheCurrentContext() throws {
        let (session, window) = try mounted("ink")
        defer { window.close() }
        let rect = try XCTUnwrap(session.textRect(forCharacterRange: NSRange(location: 0, length: 3))).insetBy(dx: -2, dy: -2).integral
        func paintedPixels(_ draw: () -> Void) throws -> Int {
            let width = Int(rect.width), height = Int(rect.height)
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: rect.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            draw()
            NSGraphicsContext.restoreGraphicsState()
            let image = try XCTUnwrap(context.makeImage())
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            return stride(from: 3, to: data.count, by: 4).filter { data[$0] > 0 }.count
        }
        XCTAssertGreaterThan(try paintedPixels { session.drawText(characterRange: NSRange(location: 0, length: 3), relativeTo: rect) }, 0)
        XCTAssertGreaterThan(try paintedPixels { session.drawText(visibleIn: rect) }, 0)
        XCTAssertEqual(try paintedPixels { session.drawText(characterRange: NSRange(location: 0, length: 0), relativeTo: rect) }, 0)
    }

    func testTextChangeObservation() throws {
        let (session, window) = try mounted("")
        defer { window.close() }
        var changes = 0
        let token = session.observeTextChanges { changes += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: session.inputView)
        XCTAssertEqual(changes, 1)
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: nil)
        XCTAssertEqual(changes, 1)
    }
}
