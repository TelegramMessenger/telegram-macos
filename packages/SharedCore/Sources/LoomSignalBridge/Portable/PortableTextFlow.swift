import Foundation
import LoomCore
import LoomUI
import PlatformServices

final class PortableTextFlow: PlatformTextFlow {
    private let editor: LoomEditorText
    private let storage: ObservedText
    private var hidden: [NSRange] = []
    var onEdit: (() -> Void)?

    init(_ text: NSAttributedString, width: CGFloat) {
        editor = LoomEditorText(width: width, padding: 0)
        storage = ObservedText(mirror: editor.text)
        storage.setAttributedString(text)
        storage.onEdit = { [weak self] in self?.onEdit?() }
    }

    var text: NSMutableAttributedString { storage }

    var width: CGFloat {
        get { editor.width }
        set { editor.width = newValue }
    }

    var height: CGFloat {
        let used = editor.usedRect
        return used.isEmpty ? 0 : used.maxY
    }

    func invalidate() {
        editor.invalidate()
        onEdit?()
    }

    func hide(_ ranges: [NSRange]) {
        for range in hidden { editor.setInk(nil, in: range) }
        hidden = ranges.filter { $0.length > 0 && NSMaxRange($0) <= storage.length }
        for range in hidden { editor.setInk(.clear, in: range) }
    }

    func segments(in range: NSRange) -> [CGRect] {
        let total = storage.length
        guard total > 0 else { return [] }
        if range.length == 0 {
            let offset = max(0, min(range.location, total))
            let string = storage.string as NSString
            if offset == total {
                if editor.endsWithEmptyLine {
                    let used = editor.usedRect
                    let lineHeight = max(editor.lines.last?.used.height ?? used.height, 1)
                    return [CGRect(x: 0, y: max(0, used.maxY - lineHeight), width: 0, height: lineHeight)]
                }
                let unit = string.rangeOfComposedCharacterSequence(at: offset - 1)
                guard let rect = editor.segments(of: unit).last?.bounds else { return [] }
                return [CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height)]
            }
            if offset > 0 && string.character(at: offset) == 0x0A && string.character(at: offset - 1) != 0x0A {
                let unit = string.rangeOfComposedCharacterSequence(at: offset - 1)
                guard let rect = editor.segments(of: unit).last?.bounds else { return [] }
                return [CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height)]
            }
            let unit = string.rangeOfComposedCharacterSequence(at: offset)
            guard let rect = editor.segments(of: unit).first?.bounds else { return [] }
            return [CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height)]
        }
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: total))
        return clamped.length > 0 ? editor.segments(of: clamped).map(\.bounds) : []
    }

    func visitLines(_ visit: (PlatformTextFlowLine) -> Bool) {
        let total = storage.length
        guard total > 0 else { return }
        let string = storage.string as NSString
        let lines = editor.lines
        let firstBaseline = editor.firstBaseline?.y
        for (index, line) in lines.enumerated() {
            var paragraphStart = 0
            string.getParagraphStart(&paragraphStart, end: nil, contentsEnd: nil, for: NSRange(location: line.range.location, length: 0))
            let origin = line.used.origin
            let bounds = CGRect(origin: .zero, size: line.used.size)
            let baseline: CGFloat
            if index == 0, let firstBaseline {
                baseline = firstBaseline - origin.y
            } else {
                let font = LoomFont.attribute(storage.attribute(.font, at: line.range.location, effectiveRange: nil))
                baseline = font?.ascender ?? line.used.height
            }
            let local = NSRange(location: line.range.location - paragraphStart, length: line.range.length)
            let range = line.range
            let item = PlatformTextFlowLine(paragraphStart: paragraphStart, range: local, origin: origin, bounds: bounds, baseline: baseline) { [weak self] point in
                guard let self else { return 0 }
                let global = self.editor.index(at: CGPoint(x: origin.x + point.x, y: origin.y + point.y))
                return max(range.location, min(global, NSMaxRange(range))) - paragraphStart
            }
            guard visit(item) else { return }
        }
    }

    func paint(at origin: CGPoint) -> Any {
        let total = storage.length
        guard total > 0 else { return LoomContextPaint.group([]) }
        let source: NSAttributedString
        if hidden.isEmpty {
            source = storage
        } else {
            let masked = NSMutableAttributedString(attributedString: storage)
            for range in hidden where NSMaxRange(range) <= masked.length {
                masked.addAttribute(.foregroundColor, value: LoomColor.clear, range: range)
            }
            source = masked
        }
        let items = editor.lines.compactMap { line -> LoomContextPaint? in
            guard line.range.length > 0, NSMaxRange(line.range) <= source.length else { return nil }
            let label = LoomCoreTextBackend.Label(input: source.attributedSubstring(from: line.range))
            return .text(LoomContextText(label, at: CGPoint(x: origin.x + line.used.minX, y: origin.y + line.used.minY)))
        }
        return LoomContextPaint.group(items)
    }
}

private final class ObservedText: NSMutableAttributedString {
    private let mirror: NSMutableAttributedString
    private var depth = 0
    var onEdit: (() -> Void)?

    init(mirror: NSMutableAttributedString) {
        self.mirror = mirror
        super.init(string: "")
    }

    required init?(coder: NSCoder) { nil }

    private func apply(_ local: () -> Void, _ remote: () -> Void) {
        depth += 1
        local()
        depth -= 1
        if depth == 0 {
            remote()
            onEdit?()
        }
    }

    override func replaceCharacters(in range: NSRange, with string: String) {
        apply({ super.replaceCharacters(in: range, with: string) }, { mirror.replaceCharacters(in: range, with: string) })
    }

    override func replaceCharacters(in range: NSRange, with text: NSAttributedString) {
        apply({ super.replaceCharacters(in: range, with: text) }, { mirror.replaceCharacters(in: range, with: text) })
    }

    override func insert(_ text: NSAttributedString, at location: Int) {
        apply({ super.insert(text, at: location) }, { mirror.insert(text, at: location) })
    }

    override func append(_ text: NSAttributedString) {
        apply({ super.append(text) }, { mirror.append(text) })
    }

    override func deleteCharacters(in range: NSRange) {
        apply({ super.deleteCharacters(in: range) }, { mirror.deleteCharacters(in: range) })
    }

    override func setAttributedString(_ text: NSAttributedString) {
        apply({ super.setAttributedString(text) }, { mirror.setAttributedString(text) })
    }

    override func setAttributes(_ fields: [NSAttributedString.Key: Any]?, range: NSRange) {
        apply({ super.setAttributes(fields, range: range) }, { mirror.setAttributes(fields, range: range) })
    }

    override func addAttribute(_ name: NSAttributedString.Key, value: Any, range: NSRange) {
        apply({ super.addAttribute(name, value: value, range: range) }, { mirror.addAttribute(name, value: value, range: range) })
    }

    override func addAttributes(_ fields: [NSAttributedString.Key: Any], range: NSRange) {
        apply({ super.addAttributes(fields, range: range) }, { mirror.addAttributes(fields, range: range) })
    }

    override func removeAttribute(_ name: NSAttributedString.Key, range: NSRange) {
        apply({ super.removeAttribute(name, range: range) }, { mirror.removeAttribute(name, range: range) })
    }
}
