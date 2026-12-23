import LoomCore; import Colors
import InlineStickerLayer
import InputView
import LoomUI

public final class ChatResizableLabel {
    public let value: ChatTextValue
    private let interactions: TextViewInteractions
    private let mayItems: Bool
    private let alwaysStaticItems: Bool
    private let layout: (CGFloat) -> TelegramTextLayout
    private var width: CGFloat = 0
    private var measured: TelegramTextLayout?
    private lazy var unmeasured = makeLabel()

    public convenience init(_ label: LoomCoreTextBackend.Label, lineLimit: Int = 0, alignment: LoomTextAlignment = .leading,
                            interactions: TextViewInteractions = .init(), mayItems: Bool = true, alwaysStaticItems: Bool = false) {
        self.init(ChatPlainTextValue(label.string, foreground: { label.foreground(at: $0).map { PlatformColor($0) } }), interactions: interactions, mayItems: mayItems, alwaysStaticItems: alwaysStaticItems) { width in
            TelegramTextLayout(label, width: width, lineLimit: lineLimit, alignment: alignment)
        }
    }

    public init(_ value: ChatTextValue, interactions: TextViewInteractions = .init(), mayItems: Bool = true, alwaysStaticItems: Bool = false,
                layout: @escaping (CGFloat) -> TelegramTextLayout) {
        self.value = value
        self.interactions = interactions
        self.mayItems = mayItems
        self.alwaysStaticItems = alwaysStaticItems
        self.layout = layout
    }

    public var size: NSSize { measured?.layoutSize ?? .zero }
    public var label: TelegramTextLayout { measured ?? unmeasured }

    public func measure(width newWidth: CGFloat) {
        guard measured == nil || (newWidth != 0 && newWidth != width) else { return }
        if newWidth != 0 { width = newWidth }
        measured = makeLabel()
    }

    private func makeLabel() -> TelegramTextLayout {
        layout(width).selectable(interactions: interactions, mayItems: mayItems, alwaysStaticItems: alwaysStaticItems, replacing: measured)
    }
}
