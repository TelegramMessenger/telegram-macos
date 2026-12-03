import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI

final class ChatInputPaidStarsLoomHost {
    private final class Actions {
        var send: (() -> Void)?
    }

    let screen: ChatInputPartScreen
    private let images: ChatLoomSingleImage
    private let actions: Actions
    private var last: Value

    var view: NSView { screen.view }

    var onSend: (() -> Void)? {
        get { actions.send }
        set { actions.send = newValue }
    }

    private let label: String

    init?(context: any AccountContextProtocol, price: Int64, theme: TelegramPresentationTheme, text: TextViewLayout, size: NSSize, label: String = "") {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = ChatLoomSingleImage(exact: "chatPaidStars:star")
        images.image = theme.icons.chat_input_star
        let actions = Actions()
        let libraries = LoomLibraries([LoomTelegramLibraries.chatPaidStars])
        libraries.implementAction("chatPaidStars.send") { [weak actions] _, _ in
            actions?.send?()
        }
        let record = Self.record(price: price, theme: theme, text: text, size: size, label: label)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.paidstars", bundle: .module), environment: environment, account: nil, frame: frame, state: ["p": record], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.actions = actions
        self.label = label
        last = record
    }

    private static func record(price: Int64, theme: TelegramPresentationTheme, text: TextViewLayout, size: NSSize, label: String) -> Value {
        let icon = theme.icons.chat_input_star.systemSize
        let content = icon.width + 4 + text.layoutSize.width
        let iconX = floorToScreenPixels(System.backingScale, (size.width - content) / 2)
        return .record(LoomRecord([
            "price": .string(price.prettyNumber),
            "icon": .string("chatPaidStars:star"),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "iconX": .double(Double(iconX)),
            "iconY": .double(Double(floorToScreenPixels(System.backingScale, (size.height - icon.height) / 2))),
            "textX": .double(Double(iconX + icon.width + 4)),
            "textY": .double(Double(floorToScreenPixels(System.backingScale, (size.height - text.layoutSize.height) / 2))),
            "w": .double(Double(size.width)),
            "bg": .string(ChatInputAccessoryLoomContent.color(theme.colors.accent)),
            "fg": .string(ChatInputAccessoryLoomContent.color(theme.colors.underSelectedColor)),
            "label": .string(label),
        ]))
    }

    func update(price: Int64, theme: TelegramPresentationTheme, text: TextViewLayout, size: NSSize, animated: Bool) {
        images.image = theme.icons.chat_input_star
        let value = Self.record(price: price, theme: theme, text: text, size: size, label: label)
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}
