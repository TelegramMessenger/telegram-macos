import Cocoa
import Localization
import LoomUI
import TelegramCore
import TelegramTheme
import TGUIKit

public final class ChatListFolderUpdatedRowItem : ChatListRow {
    public let action: () -> Void

    let title: NSAttributedString
    private(set) var titleLayout: LoomHostTextLayout?
    private var titleHeight: CGFloat = 0
    public let hide: () -> Void

    public init(_ initialSize: NSSize, stableId: AnyHashable, updates: ChatFolderUpdates, action: @escaping () -> Void, hide: @escaping () -> Void) {
        self.hide = hide
        let text = L.chatList.folderUpdatesTitle(updates.availableChatsToJoin)
        self.title = .initialize(string: text, color: theme.colors.accent, font: .medium(.title))
        self.action = action
        super.init(initialSize, stableId: stableId)
        _ = self.makeSize(initialSize.width)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        (titleHeight, titleLayout) = measureTitle(width: width)
        return true
    }

    func measureTitle(width: CGFloat) -> (CGFloat, LoomHostTextLayout?) {
        let layout = ChatListPassiveTextLayout(title, width: width - 40)
        return (layout.size.height, layout.host)
    }
    
    public override var height: CGFloat {
        return 20 + titleHeight
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(title)
    }
}
