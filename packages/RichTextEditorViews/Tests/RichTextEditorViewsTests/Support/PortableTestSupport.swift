#if !os(macOS)
import Colors; import Foundation; import PlatformServices
import RichTextEditorCore
import XCTest
@testable import RichTextEditorViews

typealias DocumentCanvasSession = TestCanvas

final class TestCanvas: DocumentEditor {
    var frame = CGRect.zero
    override var hostWidth: CGFloat { frame.width }

    override init(mapper: AttributedStringMapper = AttributedStringMapper()) {
        TestTextEditors.install()
        super.init(mapper: mapper)
    }

    lazy var view = TestHost(self)
    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    private var reportedHeight: CGFloat = -1

    func layoutSubtreeIfNeeded() {
        let height = layoutBlocks()
        guard abs(height - reportedHeight) > 0.5 else { return }
        reportedHeight = height
        onContentSizeChange?()
    }
}

final class TestWindow {}

final class TestHost {
    private unowned let canvas: TestCanvas
    let window: TestWindow? = TestWindow()
    init(_ canvas: TestCanvas) { self.canvas = canvas }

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
    func attributedSubstring(forProposedRange range: NSRange, actualRange: Never?) -> NSAttributedString? {
        canvas.substring(in: range)?.text
    }
    func accessibilityPlaceholderValue() -> String? { canvas.accessibility.placeholder }
    func accessibilityValue() -> Any? { canvas.accessibility.value }
    func accessibilityNumberOfCharacters() -> Int { canvas.accessibility.value.utf16.count }
    func accessibilityLabel() -> String? { canvas.accessibility.label }
    func setAccessibilityLabel(_ label: String?) { canvas.setAccessibilityLabel(label) }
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

func pressReturn(_ canvas: DocumentCanvasSession, shift: Bool, in window: TestWindow) { canvas.insertReturn(leavingBlock: shift) }
func pressReturn(_ canvas: DocumentCanvasSession, keyCode: UInt16 = 36, shift: Bool = false) { canvas.insertReturn(leavingBlock: shift) }

class AppKitTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        TestTextEditors.install()
    }

    func host(_ paragraphs: [ParagraphBlock]) -> (DocumentCanvasSession, TestWindow) { host(blocks: paragraphs.map { .paragraph($0) }) }

    func host(blocks: [Block]) -> (DocumentCanvasSession, TestWindow) {
        let canvas = DocumentCanvasSession()
        canvas.setBlocks(blocks, width: 400)
        let window = hostInWindow(canvas)
        canvas.layoutSubtreeIfNeeded()
        return (canvas, window)
    }

    @discardableResult
    func hostInWindow(_ canvas: DocumentCanvasSession) -> TestWindow {
        canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        return TestWindow()
    }
}

extension DocumentEditor {
    func setParagraphs(_ paragraphs: [ParagraphBlock], width: CGFloat) { setBlocks(paragraphs.map { .paragraph($0) }, width: width) }
    func currentParagraphs() -> [ParagraphBlock] { boxes.compactMap { ($0 as? BlockBox)?.currentParagraph() } }

    func box(containingGlobal pos: Int) -> (box: CanvasBlock, local: Int)? {
        for box in boxes where pos >= box.textStart && pos <= box.textStart + box.textLength { return (box, pos - box.textStart) }
        return nil
    }

    func mediaBoxesInSelection<T: CanvasBlock>(of type: T.Type) -> [T] {
        guard selFrom != selTo else { return [] }
        return boxes.compactMap { box in
            guard let media = box as? T, selFrom <= media.nodeStart, media.nodeStart < selTo else { return nil }
            return media
        }
    }
}

final class TestTextEditors: PlatformTextEditors {
    private static let installed: Void = {
        Platform.textEditors = TestTextEditors()
        RichTextFormulaRenderer.render = { latex, _, _ in RichTextFormulaRenderResult(image: latex as NSString, size: CGSize(width: 24, height: 12), descent: 2) }
    }()
    static func install() { _ = installed }

    func makeEditor(size: CGSize, attributes: [NSAttributedString.Key: Any], rules: PlatformTextLineRules) -> PlatformTextEditor { fatalError("The document needs no editor") }
    func makeLayout(size: CGSize, rules: PlatformTextLineRules) -> PlatformTextLayout { fatalError("The document needs no layout") }
    func makeScroller() -> PlatformTextScroller { fatalError("The document needs no scroller") }
    func makeFlow(_ text: NSAttributedString, width: CGFloat) -> PlatformTextFlow? { TestTextFlow(text, width: width) }
}

final class TestTextFlow: PlatformTextFlow {
    static let advance: CGFloat = 8, lineHeight: CGFloat = 17

    private let storage: EditedText
    var text: NSMutableAttributedString { storage }
    var onEdit: (() -> Void)?
    var width: CGFloat

    init(_ text: NSAttributedString, width: CGFloat) {
        storage = EditedText(string: "")
        storage.setAttributedString(text)
        self.width = width
        storage.onEdit = { [weak self] in self?.onEdit?() }
    }

    private struct Line {
        let paragraph: Int
        let start: Int
        let length: Int
        let isLast: Bool
        let y: CGFloat
    }

    private static func edge(_ at: Int, in string: NSString) -> Int {
        at > 0 && at < string.length && UTF16.isTrailSurrogate(string.character(at: at)) ? at - 1 : at
    }

    private func lines() -> [Line] {
        let columns = max(1, Int(width / Self.advance)), string = text.string as NSString
        var lines: [Line] = [], paragraph = 0
        while true {
            let rest = NSRange(location: paragraph, length: string.length - paragraph), newline = string.range(of: "\n", options: [], range: rest)
            let end = newline.location == NSNotFound ? string.length : newline.location
            var start = paragraph
            repeat {
                let next = Self.edge(start + min(columns, end - start), in: string), length = next > start ? next - start : min(2, end - start)
                lines.append(Line(paragraph: paragraph, start: start, length: length, isLast: start + length == end, y: CGFloat(lines.count) * Self.lineHeight))
                start += length
            } while start < end
            if newline.location == NSNotFound { return lines }
            paragraph = end + 1
        }
    }

    var height: CGFloat { CGFloat(lines().count) * Self.lineHeight }
    func invalidate() { onEdit?() }
    func hide(_ ranges: [NSRange]) {}
    func paint(at origin: CGPoint) -> Any { origin }

    func segments(in range: NSRange) -> [CGRect] {
        if range.length == 0 {
            let place = Self.edge(range.location, in: text.string as NSString)
            guard let line = lines().first(where: { place >= $0.start && (place < $0.start + $0.length || place == $0.start + $0.length && $0.isLast) }) else { return [] }
            return [CGRect(x: CGFloat(place - line.start) * Self.advance, y: line.y, width: 0, height: Self.lineHeight)]
        }
        return lines().compactMap { line in
            let first = max(range.location, line.start), last = min(NSMaxRange(range), line.start + line.length)
            guard first < last else { return nil }
            return CGRect(x: CGFloat(first - line.start) * Self.advance, y: line.y, width: CGFloat(last - first) * Self.advance, height: Self.lineHeight)
        }
    }

    func visitLines(_ visit: (PlatformTextFlowLine) -> Bool) {
        let string = text.string as NSString
        guard string.length > 0 else { return }
        for line in lines() {
            let range = NSRange(location: line.start - line.paragraph, length: line.length)
            let next = PlatformTextFlowLine(paragraphStart: line.paragraph, range: range, origin: CGPoint(x: 0, y: line.y),
                                            bounds: CGRect(x: 0, y: 0, width: CGFloat(line.length) * Self.advance, height: Self.lineHeight), baseline: 13) { point in
                Self.edge(line.start + max(0, min(range.length, Int((point.x / Self.advance).rounded()))), in: string) - line.paragraph
            }
            guard visit(next) else { return }
        }
    }
}

private final class EditedText: NSMutableAttributedString {
    var onEdit: (() -> Void)?

    private func edited<Value>(_ change: () -> Value) -> Value {
        defer { onEdit?() }
        return change()
    }

    override func replaceCharacters(in range: NSRange, with string: String) { edited { super.replaceCharacters(in: range, with: string) } }
    override func replaceCharacters(in range: NSRange, with text: NSAttributedString) { edited { super.replaceCharacters(in: range, with: text) } }
    override func setAttributes(_ attributes: [NSAttributedString.Key: Any]?, range: NSRange) { edited { super.setAttributes(attributes, range: range) } }
    override func addAttribute(_ name: NSAttributedString.Key, value: Any, range: NSRange) { edited { super.addAttribute(name, value: value, range: range) } }
    override func addAttributes(_ attributes: [NSAttributedString.Key: Any] = [:], range: NSRange) { edited { super.addAttributes(attributes, range: range) } }
    override func removeAttribute(_ name: NSAttributedString.Key, range: NSRange) { edited { super.removeAttribute(name, range: range) } }
    override func setAttributedString(_ text: NSAttributedString) { edited { super.setAttributedString(text) } }
}
#endif
