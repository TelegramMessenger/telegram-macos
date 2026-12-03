import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import Postbox
import ChatHistoryModel
import TelegramTheme
import HTMLBubbles
import Localization

final class ChatMessagePreviewWidgetItem: HostedRowItem {
    static let insets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)

    let state: HTMLBubbleState
    let appearance: HTMLBubbleAppearance
    let presentation: TelegramPresentationTheme
    let isIncoming: Bool
    let isBubbled: Bool
    private let widget: TelegramMediaWidget
    private let heightDidChange: () -> Void
    private let entryId: AnyHashable
    private(set) var renderWidth: CGFloat = 0
    private(set) var contentSize: NSSize = .zero
    private var observer: Int?

    init(_ size: NSSize, entry: ChatHistoryEntry, message: Message, widget: TelegramMediaWidget, interaction: ChatInteraction,
         presentation: TelegramPresentationTheme, heightDidChange: @escaping () -> Void) {
        self.widget = widget
        self.presentation = presentation
        self.heightDidChange = heightDidChange
        self.entryId = entry.stableId
        self.isBubbled = entry.renderType == .bubble
        self.isIncoming = message.isIncoming(interaction.interactionContext.account, entry.renderType == .bubble)
        self.state = HTMLWidgetStore.preview(widget: widget, locale: appCurrentLanguage.languageCode)
        self.appearance = HTMLBubbleStyle.appearance(theme: presentation, incoming: isIncoming)
        super.init(size)
    }

    deinit {
        if let observer {
            let state = self.state
            DispatchQueue.main.async {
                state.removeObserver(observer)
            }
        }
    }

    override var stableId: AnyHashable { entryId }

    override var height: CGFloat {
        contentSize.height + Self.insets.top + Self.insets.bottom
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        var render = floor(max(width - Self.insets.left - Self.insets.right, 40))
        if widget.width > 0 {
            render = min(render, max(CGFloat(widget.width), HTMLWidgetPayload.minimumWidth))
        }
        renderWidth = render
        if state.engine.usesWidgetSandbox {
            state.prepareTwidget(appearance: appearance, width: renderWidth, wait: 0.025)
            observeTwidget()
        }
        contentSize = measured(state.layout(width: renderWidth, appearance: appearance))
        return result
    }

    private func measured(_ size: NSSize) -> NSSize {
        let scrollable = size.width > renderWidth + 0.5
        return NSMakeSize(renderWidth, max(size.height + (scrollable ? HTMLBubbleView.scrollIndicatorInset : 0) + state.statsReservedHeight, 1))
    }

    private func observeTwidget() {
        guard observer == nil else { return }
        let observe = { [weak self] in
            guard let self, self.observer == nil else { return }
            self.observer = self.state.addObserver { [weak self] in
                guard let self else { return }
                self.contentDidChange(self.state.layout(width: self.renderWidth, appearance: self.appearance))
            }
        }
        if Thread.isMainThread {
            observe()
        } else {
            DispatchQueue.main.async(execute: observe)
        }
    }

    func contentDidChange(_ size: NSSize) {
        let updated = measured(size)
        guard abs(updated.height - contentSize.height) > 0.5 else { return }
        contentSize = updated
        (view as? ChatMessagePreviewWidgetView)?.layoutContent()
        if index != -1 {
            noteHeightOfRow()
        }
        heightDidChange()
    }

    var htmlFrame: NSRect {
        let x = isIncoming || !isBubbled ? Self.insets.left : width - Self.insets.right - contentSize.width
        return NSMakeRect(x, Self.insets.top, contentSize.width, contentSize.height)
    }

    override func viewClass() -> AnyClass {
        ChatMessagePreviewWidgetView.self
    }
}

final class ChatMessagePreviewWidgetView: HostedRowView {
    private let htmlView = HTMLBubbleView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        htmlView.wantsLayer = true
        htmlView.layer?.cornerRadius = 16
        htmlView.layer?.masksToBounds = true
        addSubview(htmlView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor { .clear }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? ChatMessagePreviewWidgetItem else { return }
        htmlView.onContentChanged = { [weak item] size, _ in
            item?.contentDidChange(size)
        }
        layoutContent()
        htmlView.update(state: item.state, appearance: item.appearance, maxWidth: item.renderWidth, rendering: nil)
    }

    func layoutContent() {
        guard let item = item as? ChatMessagePreviewWidgetItem else { return }
        htmlView.frame = item.htmlFrame
    }

    override func layout() {
        super.layout()
        layoutContent()
    }
}
