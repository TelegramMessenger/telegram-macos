import InputDataUI
import TelegramCore
import TelegramContext
import TelegramTheme

public protocol ChatPagePreview: AnyObject {
    func update(messages: [EngineMessage], bubbled: Bool, presentation: TelegramPresentationTheme)
    func height(width: Double) -> Double
    func makeControl() -> LoomNativeControl?
}

public enum ChatPreviewLayout {
    case settings, accent, wallpaper, theme, editor, sender
}

public extension AppAction {
    static var chatPreview: AppAction<ChatPreviewLayout, any ChatPagePreview> { .init("chat.preview") }
}
