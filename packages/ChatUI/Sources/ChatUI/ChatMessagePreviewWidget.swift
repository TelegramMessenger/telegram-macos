import Foundation
import LoomUI
import InputDataUI
import LoomApp
import ChatCore
import HostedRows
import TelegramCore
import ChatHistoryModel
import TelegramTheme
import ChatModeTypes
import HTMLBubbles
import Localization

public final class ChatMessagePreviewWidgetItem: HostedRowItem {
    let state: HTMLBubbleState
    let appearance: HTMLBubbleAppearance
    let isIncoming: Bool
    let isBubbled: Bool
    private let widget: TelegramMediaWidget
    private let heightDidChange: () -> Void
    private let entryId: AnyHashable
    private(set) var renderWidth: CGFloat = 0
    private(set) var contentHeight: CGFloat = 0
    private var rowHeight = ChatPreviewWidgetLayout.emptyHeight
    private var observer: Int?

    public init(_ size: NSSize, entry: ChatHistoryEntry, message: EngineMessage, widget: TelegramMediaWidget, interaction: ChatInteraction,
         presentation: TelegramPresentationTheme, heightDidChange: @escaping () -> Void) {
        self.widget = widget
        self.heightDidChange = heightDidChange
        self.entryId = entry.stableId
        self.isBubbled = entry.renderType == .bubble
        self.isIncoming = message._asMessage().isIncoming(interaction.interactionContext.account, entry.renderType == .bubble)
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

    public override var stableId: AnyHashable { entryId }

    public override var height: CGFloat { rowHeight }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard let renderWidth = ChatPreviewWidgetLayout.renderWidth(width, declared: CGFloat(widget.width)) else { return result }
        self.renderWidth = renderWidth
        state.prepareTwidget(appearance: appearance, width: renderWidth, wait: 0.025)
        observeTwidget()
        if let updated = measured(state.layout(width: renderWidth, appearance: appearance)) {
            contentHeight = updated.height
            rowHeight = updated.rowHeight
        }
        return result
    }

    private func measured(_ size: NSSize) -> (height: CGFloat, rowHeight: CGFloat)? {
        ChatPreviewWidgetLayout.measured(size, width: renderWidth, scrollInset: HTMLBubbleView.scrollIndicatorInset,
                                         stats: state.statsReservedHeight)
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
        guard let updated = measured(size), abs(updated.height - contentHeight) > 0.5 else { return }
        contentHeight = updated.height
        rowHeight = updated.rowHeight
        if index != -1 {
            noteHeightOfRow()
        }
        heightDidChange()
    }

    public func mount() -> ChatMessagePreviewWidgetMount? {
        ChatMessagePreviewWidgetMount(item: self)
    }
}

public final class ChatMessagePreviewWidgetMount {
    private let bubble: HTMLInteractiveBubble
    private let item: ChatMessagePreviewWidgetItem
    private var renderWidth: CGFloat?

    public var view: any LoomPageView { bubble.view }

    fileprivate init?(item: ChatMessagePreviewWidgetItem) {
        guard let bubble = HTMLInteractiveBubble() else { return nil }
        self.item = item
        self.bubble = bubble
        view.adoptLayer(true)
        view.layer?.masksToBounds = true
        bubble.onContentChanged = { [weak item] size, _ in
            item?.contentDidChange(size)
        }
    }

    public func place(in row: CGRect, flipped: Bool, refresh: Bool = false) {
        guard let layout = ChatPreviewWidgetLayout.frame(row.size, content: CGSize(width: item.renderWidth, height: item.contentHeight),
                                                         incoming: item.isIncoming, bubbled: item.isBubbled, flipped: flipped) else { return }
        let frame = layout.frame.offsetBy(dx: row.minX, dy: row.minY)
        if view.frame != frame {
            view.frame = frame
        }
        view.layer?.cornerRadius = layout.radius
        if renderWidth != item.renderWidth || refresh {
            renderWidth = item.renderWidth
            bubble.update(state: item.state, appearance: item.appearance, maxWidth: item.renderWidth)
        }
    }
}

private enum ChatPreviewWidgetLayout {
    private static let document = try? LoomScreenSource.bundled(id: "chat.preview.widget", bundle: .module).bundledDocument()
    static let emptyHeight = CGFloat(document?.meta["emptyHeight"]?.asFiniteDouble ?? 12)

    private static func plan(_ name: String, _ arguments: [Value]) -> Value? {
        guard let document else { return nil }
        let storage = Thread.current.threadDictionary, key = "chat.preview.widget"
        let runtime = storage[key] as? Rules ?? Rules(document: document, trust: .app)
        storage[key] = runtime
        return runtime.run(name, arguments, reading: "output")
    }

    static func renderWidth(_ width: CGFloat, declared: CGFloat) -> CGFloat? {
        plan("measureWidth", [.double(width), .double(declared), .double(HTMLWidgetSize.minimumWidth)])?.asFiniteDouble.map { CGFloat($0) }
    }

    static func measured(_ size: CGSize, width: CGFloat, scrollInset: CGFloat, stats: CGFloat) -> (height: CGFloat, rowHeight: CGFloat)? {
        guard let values = plan("measureHeight", [.double(size.width), .double(size.height), .double(width), .double(scrollInset), .double(stats)])?.asList,
              values.count == 2, let height = values[0].asFiniteDouble, let rowHeight = values[1].asFiniteDouble else { return nil }
        return (CGFloat(height), CGFloat(rowHeight))
    }

    static func frame(_ row: CGSize, content: CGSize, incoming: Bool, bubbled: Bool, flipped: Bool) -> (frame: CGRect, radius: CGFloat)? {
        guard let values = plan("place", [.double(row.width), .double(row.height), .double(content.width), .double(content.height),
                                          .bool(incoming), .bool(bubbled), .bool(flipped)])?.asList, values.count == 5,
              let x = values[0].asFiniteDouble, let y = values[1].asFiniteDouble,
              let width = values[2].asFiniteDouble, let height = values[3].asFiniteDouble,
              let radius = values[4].asFiniteDouble else { return nil }
        return (CGRect(x: x, y: y, width: width, height: height), CGFloat(radius))
    }
}
