import Foundation; import InputTextView
import LoomUI
import TelegramContext
import InputView

final class GalleryMessageCaption {
    final class Section: LoomCaptionSection {
        let interactions: TextViewInteractions

        init(_ content: LoomCaptionContent, interactions: TextViewInteractions) {
            self.interactions = interactions
            super.init(content, font: .normal(.text))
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
