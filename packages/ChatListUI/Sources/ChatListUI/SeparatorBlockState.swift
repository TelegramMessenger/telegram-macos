import TelegramContext

public enum SeparatorBlockState : Equatable {
    
    
    public struct DropdownAction : Equatable {
        public static func == (lhs: DropdownAction, rhs: DropdownAction) -> Bool {
            return lhs.title == rhs.title
        }
        public var title: String
        public var selected: Bool
        public var action:()->Void
        public init(title: String, selected: Bool, action: @escaping ()->Void) {
            self.title = title
            self.selected = selected
            self.action = action
        }
    }
    
    
    public enum Action : Equatable {
      
        case showAsMessages(onlyMy: Bool)
        case showPublicPosts(CachedSearchMessages)
    }
    case short
    case all
    case none
    case clear
    case custom(String, Action)
    case dropdown(String, [DropdownAction])
}

