import AppKit
import LoomUI

@available(macOS 12, *)
final class MacTextFlow: NSObject, PlatformTextFlow, NSTextStorageDelegate {
    private let content = NSTextContentStorage()
    private let manager = NSTextLayoutManager()
    private let container: NSTextContainer
    private let storage: NSTextStorage
    private var hidden: [NSTextRange] = []
    var onEdit: (() -> Void)?

    init(_ text: NSAttributedString, width: CGFloat) {
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        storage = NSTextStorage(attributedString: text)
        super.init()
        container.lineFragmentPadding = 0
        manager.textContainer = container
        content.addTextLayoutManager(manager)
        storage.delegate = self
        content.textStorage = storage
    }

    func textStorage(_: NSTextStorage, didProcessEditing _: NSTextStorageEditActions, range _: NSRange, changeInLength _: Int) { onEdit?() }

    var text: NSMutableAttributedString { storage }
    var width: CGFloat {
        get { container.size.width }
        set { container.size = CGSize(width: newValue, height: .greatestFiniteMagnitude) }
    }
    var height: CGFloat {
        var height: CGFloat = 0
        manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) {
            height = max(height, $0.layoutFragmentFrame.maxY)
            return true
        }
        return height
    }

    func invalidate() { manager.invalidateLayout(for: manager.documentRange) }

    func hide(_ ranges: [NSRange]) {
        hidden.forEach { manager.removeRenderingAttribute(.foregroundColor, for: $0) }
        hidden = ranges.compactMap(textRange)
        hidden.forEach { manager.addRenderingAttribute(.foregroundColor, value: NSColor.clear, for: $0) }
    }

    private func textRange(_ range: NSRange) -> NSTextRange? {
        let origin = content.documentRange.location
        guard let start = content.location(origin, offsetBy: range.location), let end = content.location(origin, offsetBy: NSMaxRange(range)) else { return nil }
        return NSTextRange(location: start, end: end)
    }

    func segments(in range: NSRange) -> [CGRect] {
        guard let target = textRange(range) else { return [] }
        var rects: [CGRect] = []
        manager.enumerateTextSegments(in: target, type: .selection, options: []) { _, frame, _, _ in
            rects.append(frame)
            return range.length > 0
        }
        return rects
    }

    func visitLines(_ visit: (PlatformTextFlowLine) -> Bool) {
        let origin = content.documentRange.location
        manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            let start = content.offset(from: origin, to: fragment.rangeInElement.location)
            return fragment.textLineFragments.allSatisfy { line in
                visit(PlatformTextFlowLine(paragraphStart: start, range: line.characterRange, origin: fragment.layoutFragmentFrame.origin,
                                           bounds: line.typographicBounds, baseline: line.glyphOrigin.y, index: line.characterIndex))
            }
        }
    }

    func paint(at origin: CGPoint) -> Any { LoomContextPaint.text(LoomContextText(manager, at: origin)) }
}

final class MacTextScroller: PlatformTextScroller {
    private let view = ScrollView()
    var surface: PlatformHost { view }

    init() {
        view.layer?.backgroundColor = nil
        view.contentView.drawsBackground = false
    }

    var content: PlatformHost? {
        get { view.documentView }
        set { view.documentView = (newValue as? LoomHost)?.appKitView }
    }
    var showsBar: Bool {
        get { view.hasVerticalScroller }
        set { view.hasVerticalScroller = newValue }
    }
}
