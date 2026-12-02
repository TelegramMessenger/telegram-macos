import AppKit
import InputTextView
import LoomUI
import TelegramContext
import TGUIKit

final class GalleryMessageCaption {
    final class Section {
        let content: LoomCaptionContent
        let presentation = LoomCaptionSurface.Presentation()
        let allowsDisclosure: Bool
        let interactions: TextViewInteractions
        private(set) var menuSelection: NSRange?
        private(set) var shape: TextSystem.AttributedParagraphShape
        private(set) var canDisclose = false
        private(set) var collapsed = false
        private(set) var size: CGSize = .zero
        private var disclosed = false

        init(_ attributed: NSAttributedString, interactions: TextViewInteractions) {
            let content = LoomCaptionContent(attributed)
            self.content = content
            self.interactions = interactions
            allowsDisclosure = content.blockData.last?.collapsable == true
            shape = TextSystem.shapeAttributedParagraph(content.shaped, width: 0, blocks: content.blocks, defaultFont: .normal(.text))
        }

        func measure(width: CGFloat) {
            shape = TextSystem.shapeAttributedParagraph(content.shaped, width: width, blocks: content.blocks, defaultFont: .normal(.text))
            canDisclose = allowsDisclosure && !shape.blocks.isEmpty && shape.lines.count > 3
            collapsed = canDisclose && !disclosed
            size = shape.size
            if collapsed {
                size.height = shape.lines[1].frame.maxY + 8
            }
        }

        func inheritMenuSelection(from previous: Section) {
            if menuSelection == nil, previous.content.original.string == content.original.string {
                menuSelection = previous.menuSelection
            }
        }

        func selectForMenu(_ proposed: NSRange?) -> NSAttributedString? {
            let source = content.original
            if menuSelection == nil, let proposed, proposed.length > 0,
               proposed.location >= 0, proposed.location < source.length {
                var range = proposed
                var quoteRange = NSRange()
                let link = source.attribute(.link, at: proposed.location, effectiveRange: nil)
                if link == nil,
                   let quote = source.attribute(TextInputAttributes.quote, at: proposed.location, effectiveRange: &quoteRange) as? TextViewBlockQuoteData {
                    source.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: source.length)) { value, range, _ in
                        if value as? TextViewBlockQuoteData === quote {
                            quoteRange.location = min(range.location, quoteRange.location)
                            quoteRange.length += range.length
                        }
                    }
                    range = NSRange(location: max(0, quoteRange.location), length: min(source.length, quoteRange.length))
                }
                menuSelection = range
            }
            guard let menuSelection, menuSelection.length <= source.length - menuSelection.location else { return nil }
            return source.attributedSubstring(from: menuSelection)
        }

        func toggle(width: CGFloat) {
            disclosed.toggle()
            measure(width: width)
        }
    }

    let sections: [Section]
    let context: any AccountContextProtocol
    private var width: CGFloat = 0

    init(_ attributed: NSAttributedString, context: any AccountContextProtocol, interactions: TextViewInteractions) {
        self.context = context
        sections = FoldingTextLayout.breakString(attributed).map { range in
            Section(attributed.attributedSubstring(from: range), interactions: interactions)
        }
    }

    var size: CGSize {
        sections.reduce(into: CGSize.zero) { size, section in
            size.width = max(size.width, section.size.width)
            size.height += section.size.height
        }
    }

    func measure(width: CGFloat) {
        self.width = width
        for section in sections {
            section.measure(width: width)
        }
    }

    func toggle(_ index: Int) {
        guard sections.indices.contains(index) else { return }
        sections[index].toggle(width: width)
    }
}
