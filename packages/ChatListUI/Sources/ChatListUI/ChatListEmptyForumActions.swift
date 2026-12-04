import Cocoa
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

final class ChatListEmptyForumActions {
    private let registry: LoomHostText
    private var previous: (create: String, disable: String, appearance: TelegramPresentationTheme, labels: [String: Value])?

    init(registry: LoomHostText) {
        self.registry = registry
    }

    func update(titles: (create: String, disable: String)?, availableWidth: CGFloat, appearance: TelegramPresentationTheme) -> Value? {
        guard let titles else {
            if previous != nil {
                registry.unregister("chatListEmptyCreateTopic")
                registry.unregister("chatListEmptyDisableForum")
                previous = nil
            }
            return nil
        }
        var record: [String: Value]
        if let previous, previous.create == titles.create, previous.disable == titles.disable, previous.appearance === appearance {
            record = previous.labels
        } else {
            record = [
                "create": label(titles.create, color: appearance.colors.underSelectedColor, id: "chatListEmptyCreateTopic"),
                "disable": label(titles.disable, color: appearance.colors.accent, id: "chatListEmptyDisableForum"),
            ]
            previous = (titles.create, titles.disable, appearance, record)
        }
        record["available"] = .double(availableWidth)
        return .record(record)
    }

    private func label(_ title: String, color: NSColor, id: String) -> Value {
        let attributed = NSAttributedString.initialize(string: title, color: color, font: .normal(.text))
        guard let layout = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1) else {
            registry.unregister(id)
            return .null
        }
        let generation = registry.register(id, layout.withFixedColors())
        return .record([
            "title": .string(title),
            "width": .double(layout.size.width),
            "height": .double(layout.size.height),
            "spans": LoomHostText.spans(id: id, generation: generation, text: title),
        ])
    }
}
