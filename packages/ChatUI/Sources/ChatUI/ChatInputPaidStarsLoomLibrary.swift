import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI

final class ChatInputPaidStarsLoomHost: LoomNativeControl {
    private final class Actions {
        var send: (() -> Void)?
    }

    private let screen: LoomEmbeddedScreen
    private let images: ChatLoomSingleImage
    private let actions: Actions
    private var last: Value

    var view: NSView { screen.view }

    var onSend: (() -> Void)? {
        get { actions.send }
        set { actions.send = newValue }
    }

    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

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
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.input.paidstars", bundle: .module), environment: environment, account: nil, frame: frame, state: ["p": record], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.actions = actions
        last = record
    }

    private static func record(price: Int64, theme: TelegramPresentationTheme, text: TextViewLayout, size: NSSize, label: String) -> Value {
        let icon = theme.icons.chat_input_star.systemSize
        return .record(LoomRecord([
            "price": .string(price.prettyNumber),
            "icon": .string("chatPaidStars:star"),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "textW": .double(Double(text.layoutSize.width)),
            "textH": .double(Double(text.layoutSize.height)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "scale": .double(Double(System.backingScale)),
            "bg": .string(ChatInputAccessoryLoomContent.color(theme.colors.accent)),
            "fg": .string(ChatInputAccessoryLoomContent.color(theme.colors.underSelectedColor)),
            "label": .string(label),
        ]))
    }

    func update(price: Int64, theme: TelegramPresentationTheme, text: TextViewLayout, size: NSSize, label: String = "", animated: Bool) {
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
