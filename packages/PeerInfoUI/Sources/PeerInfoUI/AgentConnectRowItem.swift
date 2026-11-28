import Cocoa
import TGUIKit
import GeneralRows
import TelegramTheme

final class AgentConnectRowItem: GeneralRowItem {
    let title: String

    init(_ size: NSSize, stableId: AnyHashable, title: String, connecting: Bool, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        super.init(size, height: 60, stableId: stableId, viewType: .legacy, action: action, enabled: enabled && !connecting)
    }

    override var backdorColor: NSColor { .clear }
    override var blockWidth: CGFloat { width }
    override func viewClass() -> AnyClass { AgentConnectRowView.self }

    override var accessibilityLabel: String? {
        return title
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }

    override var accessibilityIsEnabled: Bool {
        return enabled
    }
}

private final class AgentConnectRowView: GeneralContainableRowView {
    private let button = TextButton()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(button)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor { .clear }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AgentConnectRowItem else { return }
        button.set(font: .medium(.text), for: .Normal)
        button.set(text: item.title, for: .Normal)
        button.set(color: theme.colors.underSelectedColor, for: .Normal)
        button.set(background: .clear, for: .Normal)
        button.setGlassEffect(tintColor: theme.colors.accent)
        button.layer?.cornerRadius = 20
        button.scaleOnClick = true
        button.autohighlight = false
        button.isEnabled = item.enabled
        button.alphaValue = item.enabled ? 1 : 0.5
        button.removeAllHandlers()
        button.set(handler: { [weak item] _ in
            guard let item, item.enabled else { return }
            item.action()
        }, for: .Click)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        button.frame = containerView.focus(NSMakeSize(containerView.frame.width - 20, 40))
    }
}
