import Foundation
import HTMLBubbles
import Localization
import LoomCore
import LoomUI
import TelegramCore
import TelegramTheme

final class InputContextLoomWidgetCell: LoomSlotView {
    private let preview: HTMLPassivePreview
    private let viewport: () -> CGSize?
    private var reportedHeight: CGFloat?
    private var displaySize: CGSize = .zero

    init?(widget: TelegramMediaWidget, reportedHeight: CGFloat?, viewport: @escaping () -> CGSize?, reported: @escaping (CGFloat) -> Void) {
        self.viewport = viewport
        self.reportedHeight = reportedHeight
        let state = HTMLWidgetStore.preview(widget: widget, locale: appCurrentLanguage.languageCode)
        let appearance = HTMLBubbleStyle.appearance(theme: theme, incoming: false)
        guard let preview = HTMLPassivePreview(state: state, appearance: appearance) else { return nil }
        self.preview = preview
        super.init(preview.view)
        if widget.height == 0 {
            preview.onContentSizeChanged = { [weak self] size in
                DispatchQueue.main.async {
                    guard let self, size.height.isFinite, self.reportedHeight != size.height else { return }
                    self.reportedHeight = size.height
                    reported(size.height)
                    self.preview.update(displaySize: self.displaySize, viewport: self.viewport())
                }
            }
        }
    }

    override func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        displaySize = slot.frame.size
        preview.update(displaySize: displaySize, viewport: viewport())
    }

    override func frame(for rect: CGRect) -> CGRect { CGRect(origin: rect.origin, size: displaySize) }
}
