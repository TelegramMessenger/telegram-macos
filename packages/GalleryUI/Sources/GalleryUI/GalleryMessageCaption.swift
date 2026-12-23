import Foundation; import InputTextView
import LoomUI
import TelegramContext
import InputView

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

        init(_ content: LoomCaptionContent, interactions: TextViewInteractions) {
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
            if menuSelection == nil, previous.content.text == content.text {
                menuSelection = previous.menuSelection
            }
        }

        func selectForMenu(_ proposed: NSRange?) -> NSRange? {
            let length = (content.text as NSString).length
            if menuSelection == nil, let proposed, proposed.length > 0,
               proposed.location >= 0, proposed.location < length {
                var range = proposed
                let onLink = content.links.contains { NSLocationInRange(proposed.location, $0.range) }
                if !onLink, let quote = content.quotes.first(where: { NSLocationInRange(proposed.location, $0) }) {
                    let run = content.runs.first { NSLocationInRange(proposed.location, $0.range) }?.range.length ?? 0
                    range = NSRange(location: max(0, quote.location), length: min(length, run + quote.length))
                }
                menuSelection = range
            }
            guard let menuSelection, menuSelection.length <= length - menuSelection.location else { return nil }
            return menuSelection
        }

        func toggle(width: CGFloat) {
            disclosed.toggle()
            measure(width: width)
        }
    }

    let sections: [Section]
    let context: any AccountContextProtocol
    private var width: CGFloat = 0

    init(_ source: [LoomCaptionContent], context: any AccountContextProtocol, interactions: TextViewInteractions) {
        self.context = context
        sections = source.map { Section($0, interactions: interactions) }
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
