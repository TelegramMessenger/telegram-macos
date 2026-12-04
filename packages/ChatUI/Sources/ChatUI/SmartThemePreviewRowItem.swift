import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme

public struct ThemeTuple : Comparable, Identifiable {
    public static func < (lhs: ThemeTuple, rhs: ThemeTuple) -> Bool {
        return lhs.index < rhs.index
    }
    
    public var chatTheme: ChatTheme?
    public var image: CGImage?
    public var theme: TelegramPresentationTheme
    public var index: Int
    public var selected: Bool = false
    
    public init(chatTheme: ChatTheme? = nil, image: CGImage? = nil, theme: TelegramPresentationTheme, index: Int, selected: Bool = false) {
        self.chatTheme = chatTheme
        self.image = image
        self.theme = theme
        self.index = index
        self.selected = selected
    }
    
    public var stableId: AnyHashable {
        return chatTheme
    }
    
    var isLoading: Bool {
        return chatTheme != nil && image == nil
    }
}
