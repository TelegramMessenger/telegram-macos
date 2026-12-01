import Localization
import Cocoa
import AlertsUI
import TGUIKit
import TelegramCore
import Postbox
import ChatHistoryModel
import TelegramContext
import TelegramTheme
import TelegramMediaUtils

final class LockdownWidgetRowItem: ChatRowItem {
    fileprivate let textLayout: TextViewLayout

    override init(_ initialSize: NSSize, _ chatInteraction: ChatInteraction, _ context: any AccountContextProtocol, _ object: ChatHistoryEntry, theme: TelegramPresentationTheme) {
        let incoming = object.message?.isIncoming(context.account, object.renderType == .bubble) ?? true
        let text = NSMutableAttributedString()
        _ = text.append(string: strings().lockdownWidgetRowItemWidgetHiddenByLockdownMode, color: theme.chat.textColor(incoming, object.renderType == .bubble), font: .medium(.text))
        let subtitle = LockdownContentPolicy.widgetRule == .never ? "Blocked in Lockdown settings" : strings().lockdownWidgetRowItemClickToLoadIt //TODOLANG
        _ = text.append(string: "\n" + subtitle, color: theme.chat.grayText(incoming, object.renderType == .bubble), font: .normal(.short))
        textLayout = TextViewLayout(text, maximumNumberOfLines: 3)
        super.init(initialSize, chatInteraction, context, object, theme: theme)
    }

    override func makeContentSize(_ width: CGFloat) -> NSSize {
        textLayout.measure(width: min(width, 320))
        return NSMakeSize(textLayout.layoutSize.width, textLayout.layoutSize.height)
    }

    func load() {
        guard let id = message?.id else { return }
        confirmLockdownCategory(for: context.window, category: .miniApps, title: strings().lockdownWidgetRowItemLoadWidgetTitle, information: strings().lockdownWidgetRowItemLoadWidgetInfo, action: strings().lockdownWidgetRowItemLoadWidget, blockedInformation: "Widgets are blocked by your Lockdown Mode settings for mini apps and games.") { confirmed in //TODOLANG
            if confirmed { LockdownContentPolicy.reveal(id) }
        }
    }

    override func viewClass() -> AnyClass {
        return LockdownWidgetRowView.self
    }
}

private final class LockdownWidgetRowView: ChatRowView {
    private let textView = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        addSubview(textView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseUp(with event: NSEvent) {
        if contentView.mouseInside(), let item = item as? LockdownWidgetRowItem {
            item.load()
        } else {
            super.mouseUp(with: event)
        }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let widget = item as? LockdownWidgetRowItem, LockdownContentPolicy.widgetRule != .never else {
            return super.accessibilityCustomActions()
        }
        var actions = super.accessibilityCustomActions() ?? []
        actions.append(NSAccessibilityCustomAction(name: strings().lockdownWidgetRowItemLoadWidget, handler: { [weak widget] in
            guard let widget else { return false }
            widget.load()
            return true
        }))
        return actions
    }

    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        if let item = item as? LockdownWidgetRowItem {
            textView.update(item.textLayout, origin: .zero)
            let label = LockdownContentPolicy.widgetRule == .never ? "Widget blocked by Lockdown Mode settings" : strings().lockdownWidgetRowItemHiddenAccessibility //TODOLANG
            contentView.setAccessibilityLabel(label)
        }
    }
}
