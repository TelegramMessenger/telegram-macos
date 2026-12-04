import TGUIKit
import Cocoa
import Postbox
import TelegramCore
import Localization
import TelegramContext
import TelegramTheme




public class ChatListEmptyRowItem: ChatListRow {
    private let _stableId: AnyHashable
    
    public override var stableId: AnyHashable {
        return _stableId
    }
    public let context: any AccountContextProtocol
    public let filter: ChatListFilter
    public let mode: PeerListMode
    public let peer: Peer?
    public let layoutState: SplitViewState
    public let hideContent: Bool
    public let hiddenByFocus: Bool
    public let openFilterSettings: (ChatListFilter)->Void
    public let createTopic:()->Void
    public let switchOffForum:()->Void
    public init(_ initialSize: NSSize, stableId: AnyHashable, filter: ChatListFilter, mode: PeerListMode, peer: Peer?, layoutState: SplitViewState, hideContent: Bool = false, hiddenByFocus: Bool = false, context: any AccountContextProtocol, openFilterSettings: @escaping(ChatListFilter)->Void, createTopic:@escaping()->Void, switchOffForum:@escaping()->Void) {
        self.context = context
        self.filter = filter
        self.mode = mode
        self.peer = peer
        self.layoutState = layoutState
        self.hideContent = hideContent
        self.hiddenByFocus = hiddenByFocus
        self.createTopic = createTopic
        self.switchOffForum = switchOffForum
        self._stableId = stableId
        self.openFilterSettings = openFilterSettings
        super.init(initialSize)
    }
    
    public var shouldHideContent: Bool {
        return hideContent || layoutState == .minimisize
    }
    
    public override var height: CGFloat {
        return initialSize.height
    }
    
    public override var accessibilityLabel: String? {
        if shouldHideContent {
            return nil
        }
        let text = ChatListChromeLoomLibrary.emptyText(filter: filter, mode: mode, hiddenByFocus: hiddenByFocus)
        return parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.title), textColor: theme.colors.text), bold: MarkdownAttributeSet(font: .medium(.title), textColor: theme.colors.text), link: MarkdownAttributeSet(font: .normal(.title), textColor: theme.colors.link), linkAttribute: { _ in
            return nil
        })).detectBold(with: .medium(.title)).string
    }
}


public class ChatListLoadingRowItem: ChatListRow {
    private let _stableId: AnyHashable
    
    public override var stableId: AnyHashable {
        return _stableId
    }
    public let context: any AccountContextProtocol
    public let filter: ChatListFilter?
    public init(_ initialSize: NSSize, stableId: AnyHashable, filter: ChatListFilter?, context: any AccountContextProtocol) {
        self.context = context
        self.filter = filter
        self._stableId = stableId
        super.init(initialSize)
    }
    
    public override var height: CGFloat {
        return initialSize.height
    }
    
    public override var accessibilityLabel: String? {
        if filter != .allChats {
            return L.chatList.filterLoading
        } else {
            return L.voiceOver.commonLoading
        }
    }
}
