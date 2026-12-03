import SwiftSignalKit
import TelegramCore

public protocol ChatThemesContextProviding: AnyObject {
    var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> { get }
    var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] { get }
}

public func accountChatThemes(for context: AnyObject) -> Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> {
    return (context as? ChatThemesContextProviding)?.chatThemes ?? .single([])
}

public func accountEmoticonThemes(for context: AnyObject) -> [(ChatTheme, TelegramPresentationTheme)] {
    return (context as? ChatThemesContextProviding)?.emoticonThemes ?? []
}
