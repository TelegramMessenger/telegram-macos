import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import Reactions
import SwiftSignalKit
import InAppSettings
import FetchManager
import Localization
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import HiddenChats
import LocalAnimations
import InputDataUI
import AlertsUI
import AvatarUI
import SceneEffects
import PremiumStatusUI
import ProxyUtils
import WebAppUI
import StoriesUI
import ChatHistoryModel
import ChatUI
import ChatModeTypes
import InlineStickerLayer
import HTMLBubbles
import AppAnalytics
import LoomCore
import LoomUI

public struct PeerListHiddenItems : Equatable {
    public var archive: ItemHideStatus
    public var generalTopic: ItemHideStatus?
    public var promo: Set<PeerId>
    
    public static var `default`: PeerListHiddenItems {
        return PeerListHiddenItems(archive: FastSettings.archiveStatus, generalTopic: nil, promo: Set())
    }
}


private final class Arguments {
    let context: any AccountContextProtocol
    let openStory:(StoryInitialIndex?, Bool, Bool)->Void
    let getStoryInterfaceState:()->StoryListChatListRowItem.InterfaceState
    let revealStoriesState:()->Void
    let setupFilter: (ChatListFilter)->Void
    let tabsMenuItems: (ChatListFilter, Int?, Bool?)->[ContextMenuItem]
    let getController:()->ViewController?
    let navigationBarLeftPosition:()->CGFloat
    let contextMenu:()->ContextMenu
    let selectSearchTag:(PeerListState.SelectedSearchTag)->Void
    let setPeerAsTag:(Peer?)->Void
    init(context: any AccountContextProtocol, openStory:@escaping(StoryInitialIndex?, Bool, Bool)->Void, getStoryInterfaceState:@escaping()->StoryListChatListRowItem.InterfaceState, revealStoriesState:@escaping()->Void, setupFilter: @escaping(ChatListFilter)->Void, tabsMenuItems: @escaping(ChatListFilter, Int?, Bool?)->[ContextMenuItem], getController:@escaping()->ViewController?, navigationBarLeftPosition:@escaping()->CGFloat, contextMenu: @escaping()->ContextMenu, selectSearchTag:@escaping(PeerListState.SelectedSearchTag)->Void, setPeerAsTag:@escaping(Peer?)->Void) {
        self.context = context
        self.openStory = openStory
        self.getStoryInterfaceState = getStoryInterfaceState
        self.revealStoriesState = revealStoriesState
        self.setupFilter = setupFilter
        self.tabsMenuItems = tabsMenuItems
        self.getController = getController
        self.navigationBarLeftPosition = navigationBarLeftPosition
        self.contextMenu = contextMenu
        self.selectSearchTag = selectSearchTag
        self.setPeerAsTag = setPeerAsTag
    }
}


public struct PeerListState : Equatable {
    
    public enum SelectedSearchTag : Int32 {
        case hashtagThisChat = -7
        case hashtagMyMessages = -6
        case hashtagPublicPosts = -5
        case chats = -4
        case downloads = -3
        case channels = -2
        case apps = -1
        case globalPosts = 0
        case photos = 256
        case videos = 512
        case links = 8
        case music = 4
        case voice = 16
        case gif = 128
        case files = 2
   
        
        public func searchTags(_ peerTag: PeerId?, hashtag: Hashtag?) -> SearchTags {
            switch self {
            case .chats:
                return SearchTags(messageTags: nil, peerTag: peerTag)
            case .downloads:
                return SearchTags(messageTags: nil, peerTag: nil)
            case .channels:
                return SearchTags(messageTags: nil, peerTag: nil, listType: .channels)
            case .apps:
                return SearchTags(messageTags: nil, peerTag: nil, listType: .bots)
            case .globalPosts:
                return SearchTags(messageTags: nil, peerTag: nil, listType: .globalPosts)
            case .hashtagThisChat:
                return SearchTags(messageTags: nil, peerTag: hashtag?.peer?.id, text: hashtag?.text, publicPosts: false, myMessages: false)
            case .hashtagMyMessages:
                return SearchTags(messageTags: nil, peerTag: nil, text: hashtag?.text, publicPosts: false, myMessages: true)
            case .hashtagPublicPosts:
                return SearchTags(messageTags: nil, peerTag: nil, text: hashtag?.text, publicPosts: true, myMessages: false)
            default:
                return SearchTags(messageTags: self.messageTags, peerTag: peerTag)
            }
        }
        
        public var searchOptions: AppSearchOptions {
            switch self {
            case .chats:
                return [.chats, .messages]
            case .downloads:
                return []
            case .channels:
                return [.chats]
            case .apps:
                return [.chats]
            default:
                return [.messages]
            }
        }
        
        
        public var title: String {
            switch self {
            case .chats:
                return L.chatList.chatsTag
            case .downloads:
                return L.chatList.downloadsTag
            case .channels:
                return L.chatList.channelsTag
            case .apps:
                return L.chatList.appsTag
            case .globalPosts:
                //TODO
                return "Posts"
            case .photos:
                return L.search.filterPhotos
            case .videos:
                return L.search.filterVideos
            case .links:
                return L.search.filterLinks
            case .music:
                return L.search.filterMusic
            case .voice:
                return L.search.filterVoice
            case .gif:
                return L.search.filterGIFs
            case .files:
                return L.search.filterFiles
            case .hashtagThisChat:
                return L.chat.hashtagThisChat
            case .hashtagMyMessages:
                return L.chat.hashtagMyMessages
            case .hashtagPublicPosts:
                return L.chat.hashtagPublicPosts
            }
        }
        
        public var messageTags: MessageTags? {
            switch self {
            case .chats:
                return nil
            case .downloads:
                return nil
            case .channels:
                return nil
            case .apps:
                return nil
            case .globalPosts:
                return nil
            case .photos:
                return .photo
            case .videos:
                return .video
            case .links:
                return .webPage
            case .music:
                return .music
            case .voice:
                return .voiceOrInstantVideo
            case .gif:
                return .gif
            case .files:
                return .file
            case .hashtagThisChat:
                return nil
            case .hashtagMyMessages:
                return nil
            case .hashtagPublicPosts:
                return nil
            }
        }
        
        public static func list(_ state: PeerListState) -> [SelectedSearchTag] {
            var list: [SelectedSearchTag] = []
            if state.searchState == .Focus {
                if state.peerTag == nil, state.forumPeer == nil, !state.mode.isForumLike, !state.mode.isCommunity {
                    if state.hasDownloads {
                        list.append(.downloads)
                    }
                    list.append(.channels)
                    list.append(.apps)
                    list.append(.globalPosts)
                }
                list.append(.photos)
                list.append(.videos)
                list.append(.links)
                list.append(.music)
                list.append(.voice)
                list.append(.gif)
                list.append(.files)
                
                list.append(.hashtagThisChat)
                list.append(.hashtagMyMessages)
                list.append(.hashtagPublicPosts)
                
                return list

            } else {
                return []
            }
        }
        
    }
    
    public typealias ContactsSort = InAppSettings.ContactsSort
    
    public enum AppearMode : Equatable {
        case normal
        case short
    }
    
    public struct InputActivities : Equatable {
        public struct Activity : Equatable {
            public let peer: PeerEquatable
            public let activity: PeerInputActivity
            public init(_ peer: Peer, _ activity: PeerInputActivity) {
                self.peer = PeerEquatable(peer)
                self.activity = activity
            }
        }
        public var activities: [PeerActivitySpace: [Activity]]
    }
    public struct ForumData : Equatable {
        public static func == (lhs: PeerListState.ForumData, rhs: PeerListState.ForumData) -> Bool {
            if lhs.peer != rhs.peer {
                return false
            }
            if let lhsCached = lhs.peerView.cachedData, let rhsCached = rhs.peerView.cachedData {
                if !lhsCached.isEqual(to: rhsCached) {
                    return false
                }
            } else if (lhs.peerView.cachedData != nil) != (rhs.peerView.cachedData != nil) {
                return false
            }
            if lhs.online != rhs.online {
                return false
            }
            return true
        }
        
        public var peer: TelegramChannel
        public var peerView: PeerView
        public var online: Int32
        
    }
    
    public var proxySettings: ProxySettings
    public var connectionStatus: ConnectionStatus
    public var splitState: SplitViewState
    public var searchState: SearchFieldState = .None
    public var searchQuery: String = ""
    public var peer: PeerEquatable?
    public var forumPeer: ForumData?
    public var mode: PeerListMode
    public var activities: InputActivities
    
    public var appear: AppearMode
    public var controllerAppear: AppearMode
    public var hiddenItems: PeerListHiddenItems
    public var selectedForum: PeerId?
    public var stories: EngineStorySubscriptions?
    public var isContacts: Bool
    public var filterData: FilterData
    public var presentation: TelegramPresentationTheme
    public var privacy: GlobalPrivacySettings?
    public var webapps: BrowserStateContext.FullState? = nil
    
    public var contactsSort: ContactsSort = FastSettings.contactsSort
    
    public var selectedTag: SelectedSearchTag = .chats
    public var peerTag: EnginePeer? = nil
    
    public var hasDownloads = false
    
    public struct Hashtag : Equatable {
        public var mode: SelectedSearchTag
        public var peer: EnginePeer?
        public var text: String
    }
    
    public var hashtag: Hashtag?
    
    public var hasStories: Bool {
        if let stories = self.stories, !isContacts, !mode.isForumLike {
            if self.splitState == .minimisize {
                return false
            }
            if let accountItem = stories.accountItem, accountItem.storyCount > 0, mode.groupId != .archive {
                return true
            }
            if !stories.items.isEmpty {
                return true
            }
        }
        return false
    }
    
    public static func initialize(_ isContacts: Bool) -> PeerListState {
        return .init(proxySettings: .defaultSettings, connectionStatus: .waitingForNetwork, splitState: .dual, searchState: .None, peer: nil, forumPeer: nil, mode: .plain, activities: .init(activities: [:]), appear: .normal, controllerAppear: .normal, hiddenItems: .default, selectedForum: nil, stories: nil, isContacts: isContacts, filterData: FilterData(), presentation: theme, privacy: nil)

    }
}


private final class StatusView : Control {
    private var badge: PremiumStatusLayer?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
    }
    
    private weak var effectPanel: Window?
    
    func update(_ peer: Peer, context: any AccountContextProtocol, animated: Bool) {
        
        
        var interactiveStatus: Reactions.InteractiveStatus? = nil
        if visibleRect != .zero, window != nil, let interactive = context.reactions.interactiveStatus, !context.isLite(.emoji_effects) {
            interactiveStatus = interactive
        }
        if let badge, interactiveStatus?.fileId != nil {
            performSublayerRemoval(badge, animated: animated, duration: 0.3)
            self.badge = nil
        }

        if let current = PremiumStatusLayer.layer(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: false, isSelected: false, isBig: true, playTwice: true, cached: badge, animated: animated) {
            if current !== badge {
                badge = current
                layer?.addSublayer(current)
                current.visibilityView = self
            }
            layoutBadge()
        } else {
            badge?.removeFromSuperlayer()
            badge = nil
        }
        
        if let interactive = interactiveStatus {
            self.playAnimation(interactive, context: context)
        }
    }
    
    private func playAnimation(_  status: Reactions.InteractiveStatus, context: any AccountContextProtocol) {
        guard let badge, let window else {
            return
        }
        
        guard let fileId = status.fileId else {
            return
        }
        
        badge.playsExternally = true
        badge.setPlayable(false)
        badge.isHidden = true
        
        let play:(StatusView)->Void = { [weak badge] superview in
            
            guard let badge else {
                return
            }
            badge.isHidden = false
            badge.playsExternally = false
            
            let panel = Window(contentRect: NSMakeRect(0, 0, 160, 120), styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
            panel._canBecomeMain = false
            panel._canBecomeKey = false
            panel.ignoresMouseEvents = true
            panel.level = .popUpMenu
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false

            let player = CustomReactionEffectView(frame: NSMakeSize(160, 120).bounds, context: context, fileId: fileId)
            
            player.isEventLess = true
            
            player.triggerOnFinish = { [weak panel] in
                if let panel = panel  {
                    panel.parent?.removeChildWindow(panel)
                    panel.orderOut(nil)
                }
            }
            superview.effectPanel = panel
                    
            let controlRect = superview.convert(badge.frame, to: nil)
            
            var rect = CGRect(origin: CGPoint(x: controlRect.midX - player.frame.width / 2, y: controlRect.midY - player.frame.height / 2), size: player.frame.size)
            
            
            rect = window.convertToScreen(rect)
            
            panel.setFrame(rect, display: true)
            
            panel.contentView?.addSubview(player)
            
            window.addChildWindow(panel, ordered: .above)
        }
        if let fromRect = status.rect {
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: badge.frame.size)
            
            let toRect = convert(badge.frame, to: nil)
            
            let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
            let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)
            
            let completed: (Bool)->Void = { [weak self] _ in
                DispatchQueue.main.async {
                    if let container = self {
                        play(container)
                        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                    }
                }
            }
            parabollicReactionAnimation(layer, fromPoint: from, toPoint: to, window: context.window, completion: completed)
        } else {
            play(self)
        }
    }
    
  
    override func layout() {
        super.layout()
        layoutBadge()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        badge?.hostDidMoveToWindow()
    }

    override func viewDidHide() {
        super.viewDidHide()
        badge?.updatePlayback()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        badge?.updatePlayback()
    }

    private func layoutBadge() {
        guard let badge else { return }
        let size = badge.bounds.size
        let origin = CGPoint(x: round((bounds.width - size.width) / 2), y: round((bounds.height - size.height) / 2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badge.frame = CGRect(origin: origin, size: size)
        CATransaction.commit()
        badge.updatePlayback()
    }
    
    deinit {
        if let panel = effectPanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
    }
}

fileprivate final class WebappsControl : Control {
    
    
    struct WebAppItem : Identifiable, Comparable {
        static func < (lhs: WebAppItem, rhs: WebAppItem) -> Bool {
            return lhs.index < rhs.index
        }
        let data: BrowserTabData
        let index: Int
        var stableId: AnyHashable {
            return data.unique
        }
    }
    
    class Control : View {
        private var avatarView: AvatarControl?
        private var iconView: ImageView?
        
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            self.layer?.cornerRadius = 4
            self.layer?.borderWidth = 2
            self.layer?.borderColor = theme.colors.background.cgColor
        }
        
        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override func updateLocalizationAndTheme(theme: PresentationTheme) {
            super.updateLocalizationAndTheme(theme: theme)
            self.layer?.borderColor = theme.colors.background.cgColor
        }
        
        func update(item: WebAppItem, context: any AccountContextProtocol) {
            if let enginePeer = item.data.peer {
                let current: AvatarControl
                if let view = self.avatarView {
                    current = view
                } else {
                    current = AvatarControl(font: .avatar(8))
                    current.setFrameSize(24, 24)
                    current.userInteractionEnabled = false
                    self.avatarView = current
                    addSubview(current)
                    current.center()
                }
                current.setPeer(account: context.account, peer: enginePeer._asPeer())
            } else if let avatarView {
                performSubviewRemoval(avatarView, animated: false)
                self.avatarView = nil
            }
            
            if item.data.external?.isSite == true {
                let current: ImageView
                if let view = self.iconView {
                    current = view
                } else {
                    current = ImageView()
                    current.setFrameSize(24, 24)
                    current.isEventLess = true
                    current.isAccessibilityDecorative = true
                    current.layer?.cornerRadius = 4
                    self.iconView = current
                    addSubview(current)
                    current.animates = true
                    current.center()
                }
                
                let color: NSColor = theme.colors.listBackground

                if case .instantView = item.data.unique {
                    current.nsImage = generateContextMenuInstantView(color: color, size: NSMakeSize(24, 24))
                } else  if let favicon = item.data.external?.favicon {
                    current.nsImage = favicon
                } else {
                    current.nsImage = generateContextMenuUrl(color: color, state: item.data.external, size: NSMakeSize(24, 24))
                }
            } else if let iconView {
                performSubviewRemoval(iconView, animated: false)
                self.iconView = nil
            }
        }
        
        override func layout() {
            super.layout()
            self.updateLayout(size: self.frame.size, transition: .immediate)
        }
        
        func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
            if let avatarView {
                transition.updateFrame(view: avatarView, frame: size.bounds)
            }
            if let iconView {
                transition.updateFrame(view: iconView, frame: size.bounds)
            }
        }
    }
    
    private var views: [Control] = []
    private var items: [WebAppItem] = []
    
    private var imageView: ImageView?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
        scaleOnClick = true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func update(webapps: [BrowserTabData], context: any AccountContextProtocol, animated: Bool) {
        var items: [WebAppItem] = []
        var index: Int = .max
        for webapp in webapps.prefix(4).reversed() {
            items.append(.init(data: webapp, index: index))
            index -= 1
        }
        
        let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: self.items, rightList: items)
        
        for rdx in deleteIndices.reversed() {
            performSubviewRemoval(views.remove(at: rdx), animated: animated, scale: true)
        }
        
        let rects = getRects(items)
        
        for (idx, item, _) in indicesAndItems {
            let view = Control(frame: rects[idx])
            view.setAccessibilityLabel(item.data.peer?._asPeer().displayTitle)
            view.update(item: item, context: context)
            
            views.insert(view, at: idx)
            self.addSubview(view)
            if animated {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                view.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.5, bounce: true)
            }
           
        }
        for (idx, item, _) in updateIndices {
            let item = item
            views[idx].update(item: item, context: context)
        }
        
        self.items = items
        
        if items.isEmpty {
            let current: ImageView
            let isNew: Bool
            if let view = self.imageView {
                current = view
                isNew = false
            } else {
                current = ImageView()
                current.isAccessibilityDecorative = true
                addSubview(current)
                self.imageView = current
                isNew = true
            }
            current.image = theme.icons.chatlist_apps
            current.sizeToFit()
            
            
            if animated, isNew {
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                current.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.5, bounce: true)
            }
        } else if let view = self.imageView {
            performSubviewRemoval(view, animated: animated, scale: true)
            self.imageView = nil
        }
        
        
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.35, curve: .spring) : .immediate
        
        self.updateLayout(size: self.frame.size, transition: transition)
        
        for (_, view) in views.enumerated() {
            view.layer?.borderWidth = items.count < 4 ? 2 : 0
            view.layer?.cornerRadius = items.count < 4 ? 6 : 2
            if animated {
                view.layer?.animateBorder()
                view.layer?.animateCornerRadius()
            }
        }
        
        let size: NSSize
        if items.count == 4 || items.count == 0 {
            size = NSMakeSize(28, 24)
        } else {
            let last = getRects(items).last!
            size = NSMakeSize(last.maxX, 24)
        }
        transition.updateFrame(view: self, frame: CGRect(origin: self.frame.origin, size: size))
    }
    
    private func getRects(_ items: [WebAppItem]) -> [NSRect] {
        var rects: [NSRect] = []
        
        if items.count < 4 {
            let size = NSMakeSize(24, 24)
            if items.count == 1 {
                rects.append(.init(origin: NSPoint(x: 2, y: 0), size: size))
            } else {
                rects.append(.init(origin: NSPoint(x: 0, y: 0), size: size))
            }
            if items.count < 3 {
                rects.append(.init(origin: NSPoint(x: size.width / 2, y: 0), size: size))
            } else {
                rects.append(.init(origin: NSPoint(x: floorToScreenPixels(size.width / 3), y: 0), size: size))
                rects.append(.init(origin: NSPoint(x: floorToScreenPixels(size.width / 3 * 2), y: 0), size: size))
            }
        } else {
            let size = NSMakeSize(11, 11)
            rects.append(.init(origin: NSPoint(x: 2, y: 2), size: size))
            rects.append(.init(origin: NSPoint(x: size.width + 4, y: 2), size: size))
            rects.append(.init(origin: NSPoint(x: 2, y: size.height + 4), size: size))
            rects.append(.init(origin: NSPoint(x: size.width + 4, y: size.height + 4), size: size))
            rects = rects.reversed()
        }
        
        return Array(rects.prefix(items.count))
    }
    
    override func layout() {
        super.layout()
        self.imageView?.center()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let rects = self.getRects(self.items)
        for (i, view) in views.enumerated() {
            transition.updateFrame(view: view, frame: rects[i])
            view.updateLayout(size: view.frame.size, transition: transition)
        }
    }
}

fileprivate final class TitleView : Control {
    
    enum Source {
        case contacts
        case forum
        case chats
        case archivedChats
        case savedMessages
        var text: String {
            switch self {
            case .contacts:
                return L.peerList.titleContacts
            case .chats:
                return L.peerList.titleChats
            case .archivedChats:
                return L.peerList.titleArchive
            case .forum:
                return L.peerList.titleForum
            case .savedMessages:
                return L.peerList.titleSavedMessages
            }
        }
    }
    
    var openStatus:((Control)->Void)? = nil
    
    private var textScreen: LoomEmbeddedScreen?
    private let titleText = LoomHostText(limit: 1)
    private var titleSpans: Value = .list([])
    private var contactsTitle: ContactsHeaderTitle?
    private var textSize: CGSize = .zero
    private var premiumStatus: StatusView?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
    }
    
    
    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
    }
        
    private struct TitleKey: Equatable {
        var text: String
        var maxWidth: CGFloat
        var theme: ObjectIdentifier
        var isContacts: Bool
    }

    private var titleKey: TitleKey?

    fileprivate func updateState(_ state: PeerListState, arguments: Arguments, communityTitle: String?, maxWidth: CGFloat, animated: Bool) {

        let source: Source
        if state.mode.isSavedMessages {
            source = .savedMessages
        } else if state.isContacts {
            source = .contacts
        } else if state.mode.groupId == .archive {
            source = .archivedChats
        } else if state.mode.isForum {
            source = .forum
        } else {
            source = .chats
        }
        let text: String
        if state.mode.isForum {
            text = state.forumPeer?.peer.title ?? source.text
        } else if state.mode.isCommunity, let communityTitle = communityTitle, !communityTitle.isEmpty {
            text = communityTitle
        } else {
            text = source.text
        }
        let isContacts = source == .contacts
        let titleKey = TitleKey(text: text, maxWidth: maxWidth, theme: ObjectIdentifier(theme), isContacts: isContacts)
        if isContacts {
            if contactsTitle == nil {
                let view = ContactsHeaderTitle(frame: .zero)
                contactsTitle = view
                addSubview(view, positioned: .below, relativeTo: nil)
                textScreen?.view.isHidden = true
            }
        } else if let contactsTitle {
            contactsTitle.removeFromSuperview()
            self.contactsTitle = nil
            textScreen?.view.isHidden = false
        }
        if !isContacts, textScreen == nil, let environment = (arguments.context as? LoomUIContextProviding)?.loomUI,
           let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.header-title", bundle: .module), environment: environment,
                                           account: arguments.context, frame: .zero, rendersInitially: false, hostTextRegistry: titleText) {
            textScreen = screen
            screen.view.passesThroughUnpainted = true
            screen.view.layer?.masksToBounds = false
            if #available(macOS 14.0, *) {
                screen.view.clipsToBounds = false
            }
            addSubview(screen.view, positioned: .below, relativeTo: nil)
        }
        if titleKey != self.titleKey {
            self.titleKey = titleKey
            if let contactsTitle {
                contactsTitle.update(text: text, color: theme.colors.text, maxWidth: maxWidth)
                textSize = contactsTitle.frame.size
            } else {
                updateTitleText(text, color: theme.colors.text, maxWidth: maxWidth)
            }
            setAccessibilityLabel(text)
        }
        if !isContacts, let view = textScreen?.view {
            view.runtime.set("smoothText", .bool(backingScaleFactor == 1))
            if view.runtime.value(of: "title") != .string(text) || view.runtime.value(of: "content") != titleSpans || view.frame.size != textSize {
                view.performPresentationUpdate {
                    view.runtime.set("title", .string(text))
                    view.runtime.set("content", titleSpans)
                    view.setFrameSize(textSize)
                    view.updateNow()
                }
            }
        }
        
        let hasStatus = state.peer?.peer.isPremium ?? false && state.mode == .plain && source != .contacts

        if hasStatus, let peer = state.peer?.peer {
            
            let current: StatusView
            if let view = self.premiumStatus {
                current = view
            } else {
                current = StatusView(frame: CGRect(origin: NSMakePoint(textSize.width + 4, (frame.height - 20) / 2), size: NSMakeSize(20, 20)))
                self.premiumStatus = current
                self.addSubview(current)
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
                current.set(handler: { [weak self] control in
                    self?.openStatus?(control)
                }, for: .Click)
                current.scaleOnClick = true
                current.setAccessibilityLabel(L.accountSettings.changeStatus)
            }
            current.update(peer, context: arguments.context, animated: animated)
            
        } else if let view = self.premiumStatus {
            performSubviewRemoval(view, animated: animated)
            self.premiumStatus = nil
        }
    }
    
    private func updateTitleText(_ text: String, color: NSColor, maxWidth: CGFloat) {
        let attributed = NSAttributedString.initialize(string: text, color: color, font: .medium(.title))
        guard let layout = TextSystem.shapeAttributedText(attributed, maxWidth: max(1, maxWidth), alignment: .natural, lineLimit: 1) else {
            titleText.unregister("title")
            titleSpans = .list([])
            textSize = .zero
            return
        }
        textSize = layout.size
        let generation = titleText.register("title", layout.withFixedColors())
        titleSpans = LoomHostText.spans(id: "title", generation: generation, text: text)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let screen = textScreen, hit === screen.view {
            return self
        }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let caption = textScreen?.view, !caption.isHidden,
           caption.bounds.contains(caption.convert(event.locationInWindow, from: nil)) {
            rightMouseDown(with: event)
            return
        }
        super.mouseDown(with: event)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let view = textScreen?.view {
            view.runtime.set("smoothText", .bool(backingScaleFactor == 1))
            view.updateNow()
        }
    }

    var displaysStatus: Bool = true
    
    var size: NSSize {
        return size(displayingStatus: displaysStatus)
    }
    
    func size(displayingStatus: Bool) -> NSSize {
        var width = textSize.width
        if displayingStatus, let premiumStatus = self.premiumStatus {
            width += premiumStatus.frame.width + 4
        }
        return NSMakeSize(width, 20)
    }
    
    override func layout() {
        super.layout()
        self.updateLayout(size: frame.size, transition: .immediate)
    }
    
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let contactsTitle {
            transition.updateFrame(view: contactsTitle, frame: contactsTitle.centerFrameY(x: 0))
        } else if let view = textScreen?.view {
            view.runtime.set("smoothText", .bool(backingScaleFactor == 1))
            transition.updateFrame(view: view, frame: view.centerFrameY(x: 0))
        }
        if let premiumStatus = self.premiumStatus {
            premiumStatus.isHidden = !displaysStatus
            transition.updateFrame(view: premiumStatus, frame: premiumStatus.centerFrameY(x: textSize.width + 4, addition: 1))
        }
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension StoryRevealModel {
    var interfaceState: StoryListChatListRowItem.InterfaceState {
        switch self.presentation {
        case .revealed:
            return .revealed
        case .concealed:
            return .concealed
        case let .moving(fraction, opening, tracking):
            return .progress(fraction, opening ? .concealed : .revealed, tracking)
        }
    }
}

public class PeerListContainerView : Control {

    fileprivate var folderSidebarWindowControlsInset: CGFloat? {
        didSet {
            if oldValue != folderSidebarWindowControlsInset {
                needsLayout = true
            }
        }
    }
    
    fileprivate var windowButtonsInset: CGFloat = 0 {
        didSet {
            if oldValue != windowButtonsInset {
                needsLayout = true
            }
        }
    }
    
    public override func removeFromSuperview() {
        super.removeFromSuperview()
    }
    
    
    public var layoutBottomOverlay: ((CGFloat, ContainedViewLayoutTransition) -> NSRect?)?

    public var contentBottomInset: CGFloat = 0 {
        didSet {
            guard contentBottomInset != oldValue else {
                return
            }
            updateBottomControls(size: frame.size, transition: .immediate)
        }
    }

    private var downloads: DownloadsControl?
    private var removalUndo: ChatRemovalUndoView?
    private var proxy: ChatListLoomHeaderControl?
    private var compose: ChatListLoomHeaderControl?
    private var backButton: ChatListLoomHeaderControl?
    private var glassContainer: NSView?

    private var contactsSort: TextButton?

    
    private var forumTitle: ChatListLoomForumHeader?
    
    private var scrollerView: ChatNavigationScroller?
    var scrolledAway: Bool = false {
        didSet {
            if oldValue != scrolledAway {
                updateScroller(animated: true)
            }
        }
    }
    
    public let backgroundView = View(frame: NSZeroRect)
    
    private var listFrame: NSRect = .zero
    private var listBottomInset: CGFloat = 0
    var forwardLoomListScroll: ((NSEvent) -> Bool)?
    public var listOverlay: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let listOverlay {
                listOverlay.frame = listFrame
                addList(listOverlay)
                listOverlay.wantsLayer = true
                listOverlayMask.backgroundColor = NSColor.black.cgColor
                listOverlay.layer?.mask = listOverlayMask
            }
        }
    }

    public func addList(_ view: NSView) {
        addSubview(view, positioned: .above, relativeTo: backgroundView)
    }

    private func forwardListScroll(_ event: NSEvent) {
        _ = forwardLoomListScroll?(event)
    }
    
    
    private let containerView = Control()
    private let statusContainer = Control()

    public override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        return NSAccessibility.unignoredChildren(from: [containerView] + subviews.filter { $0 !== containerView })
    }
    
    public let searchView = ChatListSearchField(frame: NSMakeRect(10, 0, 0, 0))
    
    
    fileprivate let titleView = TitleView(frame: .zero)
    
    private var openAppsButton: ChatListLoomHeaderControl?
        
    
    public var searchViewRect: NSRect {
        var stories: CGFloat = 0
        if let state = self.state, let storiesItem = self.storiesItem, state.splitState != .minimisize, state.mode.isPlain || state.mode.isCommunity {
            stories = storiesItem.navigationHeight
        }
        let y = navigationHeight - stories

        return NSMakeRect(0, max(0, y), frame.width, frame.height - y)
    }

    public var mode: PeerListMode = .plain

    public var communityTitle: String? = nil {
        didSet {
            if communityTitle != oldValue {
                needsLayout = true
            }
        }
    }
    private let borderView = View()
    private let forumSeparatorView = View()
    private let listOverlayMask = CALayer()
    private var layoutSize: NSSize?

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        proxy?.updateBackingScale(backingScaleFactor)
        titleView.needsLayout = true
    }


    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizesSubviews = false

        backgroundView.layer?.opacity = 0

        containerView.layer?.masksToBounds = false

        addSubview(backgroundView)
        addSubview(containerView)
        addSubview(borderView)
        addSubview(forumSeparatorView)
        forumSeparatorView.isHidden = true


        statusContainer.handleScrollEventOnInteractionEnabled = true
        statusContainer.userInteractionEnabled = false
        statusContainer.isEventLess = true
        statusContainer.isAccessibilityDecorative = true
        containerView.isAccessibilityDecorative = true
        
        searchView.externalScroll = { [weak self] event in
            self?.forwardListScroll(event)
        }
        
        statusContainer.addSubview(titleView)
        
        containerView.addSubview(statusContainer)
        
        containerView.addSubview(searchView)
        
        
        titleView.scaleOnClick = true
        
       
        
        updateLocalizationAndTheme(theme: theme)
        
        
    }
    
    private var state: PeerListState?
    private var arguments: Arguments?
    
    private var storiesItem: StoryListChatListRowItem?
    private var storiesStrip: ChatListStoriesStrip?
    
    private var foldersItem: ChatListRevealItem?
    private var loomFoldersView: ChatListLoomFoldersView?
    

    
    public var openProxy: (() -> Void)?
    public var openCurrentProfile:((PeerId)->Void)? = nil
    public var openStatus:((Control)->Void)? = nil {
        didSet {
            titleView.openStatus = { [weak self] control in
                self?.openStatus?(control)
            }
        }
    }

    fileprivate func updateState(_ state: PeerListState, arguments: Arguments, animated: Bool) {
        
        let previous = self.state
        
        let animated = animated && self.state?.splitState == state.splitState && self.state != nil
        let prevSearchState = self.state?.searchState
        let prevSplitState = self.state?.splitState
        let prevAppear = self.state?.appear
        self.state = state
        self.arguments = arguments

        if prevSearchState != state.searchState || prevSplitState != state.splitState || prevAppear != state.appear {
            applyDownloadsVisibility(animated: animated)
        }
        if prevSplitState != state.splitState || prevAppear != state.appear {
            applyRemovalUndoVisibility(animated: animated)
        }

        self.mode = state.mode
        let displaysFullForumHeader = state.splitState != .minimisize && state.mode.isFullForum

        let hideHeader = state.splitState == .minimisize && state.filterData.sidebar

        if !hideHeader, let stories = state.stories, state.hasStories {
            self.storiesItem = .init(stableId: 0, context: arguments.context, isArchive: state.mode.groupId == .archive, state: stories, showsAddStory: state.mode == .plain, open: arguments.openStory, getInterfaceState: arguments.getStoryInterfaceState, reveal: arguments.revealStoriesState)
        } else {
            self.storiesItem = nil
        }
        
        if !state.filterData.isEmpty && !state.filterData.sidebar, state.splitState != .minimisize, state.mode == .plain, state.searchState == .None {
            self.foldersItem = ChatListRevealItem(context: arguments.context, tabs: state.filterData.tabs, selected: state.filterData.filter, counters: state.filterData.badges, action: arguments.setupFilter, menuItems: arguments.tabsMenuItems, getCurrentStoriesState: { [weak self] in
                return self?.arguments?.getStoryInterfaceState()
            })
        } else {
            self.foldersItem = nil
        }

        
        let hasCompose = state.splitState != .minimisize && (state.isContacts || state.mode.isSavedMessages || state.mode == .plain || state.mode.groupId == .archive || state.mode.isCommunity)
        
        if hasCompose {
            if compose == nil {
                let controlFrame = NSMakeRect(frame.width - 40, (statusHeight - 30) / 2, 30, 30)
                if let control = ChatListLoomHeaderControl(context: arguments.context, frame: controlFrame, presentsMenu: true) {
                    compose = control
                    statusContainer.addSubview(control.view)
                }
            }
            let image: String
            let label: String
            if state.isContacts {
                image = "icon.chatListContactsAdd"
                label = L.voiceOver.contactsAddContact
            } else if state.mode.groupId == .archive || state.mode.isSavedMessages || state.mode.isCommunity {
                image = "icon.chatListComposeOptions"
                if state.mode.groupId == .archive {
                    label = L.voiceOver.chatListArchiveOptions
                } else if state.mode.isSavedMessages {
                    label = L.voiceOver.chatListSavedMessagesOptions
                } else {
                    label = L.voiceOver.chatListCommunityOptions
                }
            } else {
                image = "icon.composeNewChat"
                label = L.voiceOver.navigationCompose
            }
            compose?.update(image: image, label: label)
            compose?.menu = { [weak arguments] in arguments?.contextMenu() }
        } else if let compose {
            performSubviewRemoval(compose.view, animated: animated)
            self.compose = nil
        }

        let hasForumTitle = state.splitState != .minimisize && (delta != nil || state.appear == .short || displaysFullForumHeader)
        
        if hasForumTitle, let forumData = state.forumPeer {
            if forumTitle == nil, let header = ChatListLoomForumHeader(context: arguments.context, frame: NSMakeRect(0, 0, frame.width, 50)) {
                forumTitle = header
                statusContainer.addSubview(header)
            }
            forumTitle?.openProfile = { [weak self] in self?.openCurrentProfile?(forumData.peer.id) }
            forumTitle?.contextMenu = { [weak arguments] in arguments?.contextMenu() }
            forumTitle?.update(title: forumData.peer.displayTitle,
                               status: stringStatus(for: forumData.peerView, context: arguments.context).status.string,
                               sidebar: state.filterData.sidebar && !state.filterData.isEmpty)
        } else if let view = self.forumTitle {
            performSubviewRemoval(view, animated: animated)
            self.forumTitle = nil
        }
        
        self.titleView.isHidden = (state.splitState == .minimisize) || (!mode.isPlain && !mode.isCommunity) || mode.isForumLike
        
        let componentSize = NSMakeSize(30, 30)
        
        var controlPoint = NSMakePoint(frame.width - 10, floorToScreenPixels(backingScaleFactor, (containerView.frame.height - componentSize.height)/2.0))
        
        if let compose = self.compose {
            controlPoint.x -= compose.view.frame.width
        }
        
        let hasControls = state.splitState != .minimisize && mode.isPlain && mode == .plain
        
        let hasProxy = (!state.proxySettings.servers.isEmpty || state.proxySettings.effectiveActiveServer != nil) && hasControls && !state.isContacts
        
        
        if hasProxy {
            controlPoint.x -= componentSize.width
            if proxy == nil {
                let controlFrame = CGRect(origin: controlPoint, size: componentSize)
                if let control = ChatListLoomHeaderControl(context: arguments.context, frame: controlFrame, presentsMenu: false) {
                    proxy = control
                    statusContainer.addSubview(control.view, positioned: .below, relativeTo: nil)
                    if animated {
                        control.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    }
                    control.activate = { [weak self] in self?.openProxy?() }
                }
            }
            let spinning: Bool
            switch state.connectionStatus {
            case .connecting, .waitingForNetwork:
                spinning = state.proxySettings.enabled
            case .online, .updating:
                spinning = false
            }
            let image = spinning ? "icon.chatListProxyConnecting" : (state.proxySettings.enabled ? "icon.chatListProxyOnline" : "icon.chatListProxyOff")
            proxy?.updateBackingScale(backingScaleFactor)
            proxy?.update(image: image, label: L.voiceOver.navigationProxySettings, spinning: spinning)
        } else if let proxy {
            performSubviewRemoval(proxy.view, animated: animated)
            self.proxy = nil
        }

        glassContainer?.removeFromSuperview()
        glassContainer = nil

        if let item = self.storiesItem {
            if self.storiesStrip == nil, let current = ChatListStoriesStrip(frame: NSMakeRect(0, 50, frame.width, item.height), context: arguments.context) {
                containerView.addSubview(current.view, positioned: .below, relativeTo: statusContainer)
                self.storiesStrip = current
                current.forwardVerticalScroll = { [weak self] event in
                    self?.forwardListScroll(event)
                }
                if animated {
                    current.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            self.storiesStrip?.set(item: item, animated: animated)
        } else if let strip = self.storiesStrip {
            performSubviewRemoval(strip.view, animated: animated)
            self.storiesStrip = nil
        }
        
        if let item = self.foldersItem {
            let current: ChatListLoomFoldersView
            if let view = self.loomFoldersView {
                current = view
            } else {
                current = ChatListLoomFoldersView(frame: NSMakeRect(0, navigationHeight - item.height, frame.width, item.height))
                current.forwardListScroll = { [weak self] event in
                    self?.forwardListScroll(event)
                }
                containerView.addSubview(current, positioned: .below, relativeTo: statusContainer)
                self.loomFoldersView = current
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            current.set(item: item, animated: animated)
        } else if let view = self.loomFoldersView {
            performSubviewRemoval(view, animated: animated)
            self.loomFoldersView = nil
        }

        let hasSidebar = state.filterData.sidebar && !state.filterData.isEmpty
        if !hideHeader, hasSidebar || state.mode.groupId == .archive || state.mode.isCommunity || displaysFullForumHeader || state.appear == .short, (state.searchState != .Focus || hasSidebar) {
            if backButton == nil, let control = ChatListLoomHeaderControl(context: arguments.context, frame: backRect(size: frame.size), presentsMenu: false) {
                backButton = control
                control.activate = { [weak arguments, weak self] in
                    arguments?.getController()?.navigationController?.back()
                    self?.searchView.cancel(true)
                }
                containerView.addSubview(control.view, positioned: .below, relativeTo: searchView)
            }
            backButton?.update(image: state.splitState == .minimisize ? "icon.instantViewBack" : "icon.chatListBack",
                               label: L.voiceOver.commonBackTo(L.peerList.titleChats))
        } else if let backButton {
            performSubviewRemoval(backButton.view, animated: animated)
            self.backButton = nil
        }

        let hasOpenMiniApps = state.webapps?.opened.contains { $0.data.peer != nil } == true
        if !hideHeader, state.mode == .plain, !state.isContacts, state.splitState != .minimisize, state.searchState != .Focus, state.appear != .short, hasOpenMiniApps {
            if openAppsButton == nil,
               let control = ChatListLoomHeaderControl(context: arguments.context, frame: NSMakeRect(0, 0, 30, 30), presentsMenu: false) {
                control.activate = { [weak context = arguments.context] in
                    guard let context else { return }
                    BrowserStateContext.get(context).browser?.makeKeyAndOrderFront()
                }
                containerView.addSubview(control.view, positioned: .below, relativeTo: searchView)
                openAppsButton = control
            }
            openAppsButton?.update(image: "icon.chatListOpenApps", label: L.chatList.appsTag)
        } else if let openAppsButton {
            openAppsButton.view.removeFromSuperview()
            self.openAppsButton = nil
        }
        
        
                
//                        default:
//                        default:
        
        if let view = self.contactsSort {
            performSubviewRemoval(view, animated: animated)
            self.contactsSort = nil
        }
        
        if previous?.appear != state.appear {
            self.delta = nil
        } else if previous?.splitState != state.splitState {
            self.delta = nil
        }
        
        self.updateScroller(animated: animated)

        
        let transition: ContainedViewLayoutTransition
        if animated, previous?.splitState == state.splitState {
            if previous?.appear != state.appear {
                transition = .animated(duration: 0.4, curve: .spring)
            } else {
                transition = .animated(duration: 0.2, curve: .easeOut)
            }
        } else {
            transition = .immediate
        }
        self.updateLayout(self.frame.size, transition: transition)
    }
    
    public func updateScroller(animated: Bool) {
        guard let state else {
            return
        }
        
        let isShown: Bool = !state.filterData.isTop || scrolledAway
        
        if !state.isContacts, isShown {
            let current: ChatNavigationScroller
            if let view = self.scrollerView {
                current = view
            } else {
                current = ChatNavigationScroller(.scrollerUp)
                if let environment = InputDataUIHooks.shared.loomEnvironment(theme) {
                    current.attachLoom(environment: environment)
                }
                addSubview(current)
                self.scrollerView = current
                updateBottomControls(size: frame.size, transition: .immediate)
                
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            current.setSingle(handler: { [weak self] _ in
                self?.arguments?.getController()?.scrollup()
            }, for: .Click)
            
        } else if let view = self.scrollerView {
            performSubviewRemoval(view, animated: animated)
            self.scrollerView = nil
            updateBottomControls(size: frame.size, transition: .immediate)
        }
    }
    
    
    
    fileprivate func searchStateChanged(_ state: PeerListState, arguments: Arguments, animated: Bool, updateSearchTags: @escaping(PeerListState.SelectedSearchTag)->Void) {
        self.updateState(state, arguments: arguments, animated: animated)
    }
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        let theme = (theme as! TelegramPresentationTheme)


        borderView.backgroundColor = theme.colors.border
        forumSeparatorView.backgroundColor = theme.colors.border

        self.backgroundColor = .clear
        self.backgroundView.backgroundColor = .clear

        searchView.searchImageScale = theme.scaleFactor
        searchView.searchTheme = .init(theme.colors.background, theme.search.searchImage, theme.search.clearImage, {
            return L.chatList.searchPlaceholder
        }, theme.search.textColor, theme.search.placeholderColor)
        searchView.setBorder(color: theme.colors.border.withAlphaComponent(0.75), width: 1)

        self.containerView.backgroundColor = .clear


        super.updateLocalizationAndTheme(theme: theme)

        updateLayout(self.frame.size, transition: .immediate)
    }
    
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layout() {
        super.layout()
        self.updateLayout(frame.size, transition: .immediate)
    }
    
    public private(set) var delta: CGFloat? = nil
    
    public func updateSwipingState(_ state: SwipeState, controller: ViewController) -> Void {
        let transition: ContainedViewLayoutTransition
        switch state {
        case let .swiping(delta, _):
            if controller.stake.keepLeft > 0 {
                self.delta = max(0, min(delta, frame.width - controller.stake.keepLeft))
            } else {
                self.delta = nil
            }
            transition = .immediate
        case .success:
            if controller.stake.keepLeft > 0 {
                self.delta = frame.width - controller.stake.keepLeft
            } else {
                self.delta = nil
            }
            transition = .animated(duration: 0.2, curve: .easeOut)
        case .failed:
            if controller.stake.keepLeft > 0 {
                self.delta = 0
            } else {
                self.delta = nil
            }
            transition = .animated(duration: 0.2, curve: .easeOut)
        case .start:
            if controller.stake.keepLeft > 0 {
                self.delta = 0
            } else {
                self.delta = nil
            }
            transition = .immediate
        }
        if let arguments = arguments, let state = self.state {
            self.updateState(state, arguments: arguments, animated: transition.isAnimated)
        }

        self.updateLayout(frame.size, transition: transition)
    }
    
    private func usesInlineBackButton(_ state: PeerListState) -> Bool {
        guard state.splitState != .minimisize else {
            return false
        }
        let hasLeftSidebar = state.filterData.sidebar && !state.filterData.isEmpty
        return !hasLeftSidebar && (state.mode.isCommunity || state.mode.isFullForum || state.splitState != .single)
    }

    private var headerWindowControlsInset: CGFloat {
        arguments?.getController()?.navigationController?.navigationBarLeftPosition ?? windowButtonsInset
    }

    private var searchRowY: CGFloat {
        var y = self.statusHeight
        if let storiesItem = self.storiesItem {
            y += (StoryListChatListRowItem.InterfaceState.revealed.height * storiesItem.progress) + 9 * storiesItem.progress
        }
        return y
    }

    private func backRect(size: NSSize) -> NSRect {
        guard let state = self.state else {
            return NSMakeRect(10, 10, 30, 30)
        }
        let edge: CGFloat = 10
        let buttonSize: CGFloat = 30

        if state.splitState == .minimisize {
            return NSMakeRect(floorToScreenPixels(backingScaleFactor, (size.width - buttonSize) / 2), 30, buttonSize, buttonSize)
        }

        let inline = usesInlineBackButton(state)
        let leading = state.mode.isFullForum && !inline ? headerWindowControlsInset + edge : edge
        return NSMakeRect(leading, inline ? searchRowY : 10, buttonSize, buttonSize)
    }

    public func updateLayout(_ size: NSSize, transition: ContainedViewLayoutTransition) {


        guard let state = self.state, let arguments = self.arguments else {
            return
        }
        let transition: ContainedViewLayoutTransition = layoutSize == size ? transition : .immediate
        layoutSize = size
        let displaysFullForumHeader = state.splitState != .minimisize && state.mode.isFullForum
        
        let openAppsPlacement: ChatListOpenAppsPlacement? = openAppsButton == nil ? nil : ChatListOpenAppsPlacement(containerWidth: size.width, windowButtonsInset: windowButtonsInset, titleRowHeight: self.statusHeight, searchRowY: self.searchRowY, searchHeight: 30)
        let openAppsTitleReserve = openAppsPlacement?.titleLeadingReserve ?? 0
        let controlsInset = max(folderSidebarWindowControlsInset ?? 0, openAppsTitleReserve)
        var maxTitleWidth: CGFloat = max(size.width, 300) - 60 - controlsInset
        if let compose = self.compose {
            maxTitleWidth -= compose.view.frame.width
        }
        if let proxy = self.proxy {
            maxTitleWidth -= proxy.view.frame.width
        }
        
        self.titleView.updateState(state, arguments: arguments, communityTitle: self.communityTitle, maxWidth: maxTitleWidth, animated: transition.isAnimated)
        
        let offset: CGFloat = navigationHeight
        
        let progress: CGFloat = displaysFullForumHeader ? 0.0 : (getDeltaProgress() ?? (state.appear == .short ? 0.0 : 1.0))
        
        var inset: CGFloat = 0
        
        let containerSize = NSMakeSize(state.splitState == .minimisize ? 90 : size.width, offset)
                
        transition.updateFrame(view: self.containerView, frame: NSMakeRect(0, inset, containerSize.width, offset))
        
        
        transition.updateFrame(view: self.statusContainer, frame: NSMakeRect(0, 0, containerSize.width, statusHeight))
        
        inset = self.statusContainer.frame.maxY


        transition.updateFrame(view: self.backgroundView, frame: size.bounds)
        
        let navigationHeight_ = self.navigationHeight

        transition.updateFrame(view: self.borderView, frame: CGRect(origin: CGPoint(x: 0, y: navigationHeight_ - .borderSize), size: CGSize(width: size.width, height: .borderSize)))
        transition.updateAlpha(view: borderView, alpha: state.searchState == .Focus ? 0 : 1)

        forumSeparatorView.isHidden = !mode.isForumLike || displaysFullForumHeader
        transition.updateFrame(view: forumSeparatorView, frame: NSMakeRect(0, 0, .borderSize, size.height))

        let statusHeight: CGFloat = self.statusHeight


        let componentSize = NSMakeSize(30, 30)
                        
        
        let edge: CGFloat = 10
        let inlineBackButton = self.backButton != nil && usesInlineBackButton(state)
        let inlineCommunityOptions = state.mode.isCommunity && state.splitState == .single && compose != nil
        let backFrame = backRect(size: size)
        let inlineControlGap: CGFloat = 10
        let searchLeading: CGFloat = inlineBackButton ? backFrame.maxX + inlineControlGap : edge
        var searchTrailing = inlineCommunityOptions ? 14 + componentSize.width + inlineControlGap : edge
        if let view = openAppsButton?.view, let placement = openAppsPlacement {
            transition.updateFrame(view: view, frame: placement.frame)
            transition.updateAlpha(view: view, alpha: placement.inTitleRow ? progress : 1)
            view.isHidden = placement.inTitleRow && progress < 1
            if let reserve = placement.searchTrailingReserve {
                searchTrailing = reserve
            }
        }
        let searchRect = NSMakeRect(searchLeading, searchRowY, size.width - searchLeading - searchTrailing, componentSize.height)


        transition.updateFrame(view: searchView, frame: searchRect)
        searchView.updateLayout(size: searchRect.size, transition: transition)
        searchView.isHidden = state.splitState == .minimisize || (mode.isForumLike && !displaysFullForumHeader)
        


        updateBottomControls(size: size, transition: transition)
        updateTableMask(spaceHeight: navigationHeight)
        
        var controlPoint = NSMakePoint(containerSize.width - 14, floorToScreenPixels(backingScaleFactor, (statusHeight - componentSize.height)/2.0))

        controlPoint.x -= componentSize.width
        
        if let compose = compose?.view {
            let composeContainer = inlineCommunityOptions ? containerView : statusContainer
            if compose.superview !== composeContainer {
                compose.removeFromSuperview()
                composeContainer.addSubview(compose)
            }
            let anchor = inlineCommunityOptions ? NSMakePoint(controlPoint.x, searchRowY) : controlPoint
            transition.updateFrame(view: compose, frame: CGRect(origin: anchor, size: componentSize))
            transition.updateAlpha(view: compose, alpha: inlineCommunityOptions || state.splitState == .minimisize ? 1 : progress)
        }
        
        if let view = forumTitle {
            transition.updateFrame(view: view, frame: CGRect(origin: .zero, size: NSMakeSize(size.width, 50)))
            let titleSideInset = inlineBackButton ? max(48, headerWindowControlsInset + 10) : max(48, headerWindowControlsInset + 10, backFrame.maxX + 8)
            view.setTitleSideInset(displaysFullForumHeader ? titleSideInset : nil)
            transition.updateAlpha(view: view, alpha: 1 - progress)
        }
        
        if let view = proxy?.view {
            controlPoint.x -= componentSize.width
            transition.updateFrame(view: view, frame: CGRect(origin: controlPoint, size: componentSize))
            transition.updateAlpha(view: view, alpha: progress)
        }

        if let glassContainer = glassContainer {
            let controls: [NSView?] = [compose?.view, proxy?.view]
            let glassFrame = controls.compactMap { $0?.frame }.reduce(NSRect.null) { $0.union($1) }
            let frame = glassFrame.isNull ? .zero : glassFrame
            transition.updateFrame(view: glassContainer, frame: frame)
            (glassContainer as? LiquidGlassView)?.updateLayout(size: frame.size, transition: transition)
            transition.updateAlpha(view: glassContainer, alpha: progress)
        }

        if let view = backButton?.view {
            transition.updateFrame(view: view, frame: backFrame)
            if state.splitState == .minimisize || inlineBackButton || state.mode.groupId == .archive || state.mode.isSavedMessages || state.mode.isCommunity || displaysFullForumHeader {
                transition.updateAlpha(view: view, alpha: 1)
            } else {
                transition.updateAlpha(view: view, alpha: 1 - progress)
            }
        }

        let storiesShift: CGFloat
        if let storiesItem = storiesItem, storiesItem.compactItemsCount < 3 {
            storiesShift = StoryListChatListRowItem.smallSize.width / 2 * CGFloat(3 - storiesItem.compactItemsCount)
        } else {
            storiesShift = 0
        }
        let titlePlusStoryMinX = max(folderSidebarWindowControlsInset ?? arguments.navigationBarLeftPosition(), openAppsTitleReserve) + 8 - storiesShift
        let titlePlusStoryMaxX = controlPoint.x - 4
        titleView.displaysStatus = storiesItem == nil || titlePlusStoryMinX + 59 + titleView.size(displayingStatus: true).width <= titlePlusStoryMaxX

        let titlePlusStorySize = titleView.size.width + (59)
        var titlePlusStoryStartX = (size.width - titlePlusStorySize) / 2
        titlePlusStoryStartX = max(titlePlusStoryMinX, titlePlusStoryStartX)
        titlePlusStoryStartX = min(titlePlusStoryMaxX - titlePlusStorySize, titlePlusStoryStartX)

        let storyXStart = titlePlusStoryStartX - 10
        let titleXStart = titlePlusStoryStartX + (59)

        let storyXEnd: CGFloat = 0
        let titleXEnd = max(controlsInset, (size.width - titleView.size.width) / 2)



        var titleX: CGFloat = titleXEnd
        var storyX: CGFloat = storyXEnd

        if let stories = self.storiesItem {
            titleX = titleXEnd - (titleXEnd - titleXStart) * (1 - stories.progress)
            storyX = storyXEnd + (storyXStart - storyXEnd) * (1 - stories.progress)
        }


        transition.updateFrame(view: titleView, frame: CGRect(origin: CGPoint(x: titleX, y: floorToScreenPixels(bsc, (statusHeight - titleView.size.height) / 2) - 2), size: titleView.size))
        titleView.updateLayout(size: titleView.size, transition: transition)
        transition.updateAlpha(view: titleView, alpha: progress)

        if let storiesItem = storiesItem, let strip = storiesStrip {
            let size = NSMakeSize(size.width, storiesItem.height)
                        
            var rect = CGRect(origin: NSMakePoint(storyX, 10 + storiesItem.getInterfaceState().progress * 40), size: size)
                        
            rect.origin.x += (1 - storiesItem.getInterfaceState().progress) * storiesShift
            transition.updateFrame(view: strip.view, frame: rect)
            strip.set(item: storiesItem, size: size, animated: transition.isAnimated)
            transition.updateAlpha(view: strip.view, alpha: progress)
        }
        
        if let foldersItem = foldersItem, let view = loomFoldersView {
            let rect = CGRect(origin: NSMakePoint(0, navigationHeight - foldersItem.height), size: NSMakeSize(size.width, foldersItem.height))
            transition.updateFrame(view: view, frame: rect)
            view.set(item: foldersItem, animated: transition.isAnimated)
        }
        transition.updateAlpha(view: self.backgroundView, alpha: 1 - progress)

        self.updateScrollerInset(animated: transition.isAnimated)

    }
    
    public func getDeltaProgress() -> CGFloat? {
        let progress: CGFloat?
        if let delta = self.delta {
            progress = delta / (frame.width - 70)
        } else {
            if let state = self.state, state.appear == .short {
                progress = 0.0
            } else {
                progress = nil
            }
        }
        return progress
    }
    
    public var navigationHeight: CGFloat {
        guard let state = self.state else {
            return 50
        }

        if case .forum = state.mode, state.splitState != .minimisize, !state.mode.isFullForum {
            return 0
        }
        if state.splitState == .minimisize, state.filterData.sidebar {
            return (folderSidebarWindowControlsInset ?? 0) > 0 ? 36 : 0
        }
        var offset: CGFloat = 50



        if state.splitState != .minimisize, state.mode.isPlain || state.mode.isCommunity {

            offset += 40

            if let storiesItem = self.storiesItem {
                offset += storiesItem.navigationHeight
            }
            if let foldersItem = self.foldersItem {
                offset += foldersItem.height
            }
        } else if state.splitState == .minimisize {
            if state.mode.groupId == .archive || state.mode.isCommunity {
                offset += 16
            } else if state.mode.groupId == .root {
                offset = 36
            }
        }
        return offset
    }
    public var statusHeight: CGFloat {
        guard let state = self.state else {
            return 0
        }
        if !state.mode.isPlain && !state.mode.isCommunity {
            return 10
        }
        let height: CGFloat = 50
        
//        if state.splitState == .minimisize {
//            if !state.filterData.sidebar {
//                height += 40
//            }
//        }
        return height
    }
    
    public func updateScrollerInset(animated: Bool) {
        var top: CGFloat = 0
        if listOverlay != nil {
            top = navigationHeight
            onListInsets?(top, listBottomInset, animated)
        }
        updateTableMask(spaceHeight: top)
    }

    var onListInsets: ((_ top: CGFloat, _ bottom: CGFloat, _ animated: Bool) -> Void)?

    public func updateTableMask(spaceHeight: CGFloat) {
        guard listFrame.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let listOverlay {
            let top = listOverlay.isFlipped ? spaceHeight : 0
            listOverlayMask.frame = NSMakeRect(0, top, listOverlay.bounds.width, max(0, listOverlay.bounds.height - spaceHeight))
        }
        CATransaction.commit()
    }
    
    public func updateBottomControls(size: NSSize, transition: ContainedViewLayoutTransition) {
        var bottomControlsY = size.height - contentBottomInset
        let downloadsView = downloads?.view
        for view in [downloadsView, removalUndo?.view].compactMap({ $0 }) {
            let edge: CGFloat = 12
            let y = bottomControlsY - view.frame.height - edge
            let rect = view === downloadsView ? downloadsFrame(in: size, y: y) : NSMakeRect(edge, y, size.width - edge * 2, view.frame.height)
            transition.updateFrame(view: view, frame: rect)
            bottomControlsY = rect.minY
        }
        let overlay = layoutBottomOverlay?(bottomControlsY, transition)
        var tableHeight = size.height
        if state?.splitState == .minimisize, let overlay {
            tableHeight = min(tableHeight, max(0, overlay.minY - 12))
        }
        let tableFrame = NSMakeRect(0, 0, size.width, tableHeight)
        if listFrame != tableFrame {
            listFrame = tableFrame
            updateTableMask(spaceHeight: navigationHeight)
        }
        if let listOverlay, listOverlay.frame != tableFrame {
            listOverlay.frame = tableFrame
        }
        var bottomInset = contentBottomInset
        if let overlay, overlay.intersects(tableFrame) {
            bottomInset = max(bottomInset, tableFrame.maxY - overlay.minY + 12)
        }

        if let view = self.scrollerView {
            let gap: CGFloat = 12
            let visualInset = (view.frame.height - (view.glassSize?.height ?? view.frame.height)) / 2
            let bottomOffset: CGFloat = downloads != nil || removalUndo != nil ? gap - visualInset : 10
            var rect = NSMakeRect(size.width - view.frame.width - 10, bottomControlsY - view.frame.height - bottomOffset, view.frame.width, view.frame.height)
            if let overlay, overlay.intersects(NSRect(origin: .zero, size: size)) {
                rect.origin.y = min(overlay.midY - rect.height / 2, bottomControlsY - rect.height - gap + visualInset)
                if rect.insetBy(dx: -6, dy: 0).intersects(overlay) {
                    rect.origin.y = overlay.minY - rect.height - gap + visualInset
                }
                if tableHeight > 0, tableHeight < size.height {
                    let dividerGap: CGFloat = 4
                    rect.origin.y = min(rect.minY, tableHeight - dividerGap - rect.height + visualInset)
                }
            }
            transition.updateFrame(view: view, frame: rect)
            if !view.isHidden, view.superview === self, rect.intersects(tableFrame) {
                bottomInset = max(bottomInset, tableFrame.maxY - rect.minY + gap)
            }
        }
        if listBottomInset != bottomInset {
            listBottomInset = bottomInset
            updateScrollerInset(animated: false)
        }
    }

    private func downloadsFrame(in size: NSSize, y: CGFloat) -> NSRect {
        let width = min(500, max(0, size.width - 40))
        return NSMakeRect(floorToScreenPixels((size.width - width) / 2), y, width, 30)
    }

    private var pendingRemovalUndo: (toast: PendingChatRemovalToast, context: any AccountContextProtocol, undo: () -> Void)?

    public func updateRemovalUndo(_ toast: PendingChatRemovalToast?, context: any AccountContextProtocol, undo: @escaping () -> Void, animated: Bool) {
        if let toast = toast {
            self.pendingRemovalUndo = (toast: toast, context: context, undo: undo)
        } else {
            self.pendingRemovalUndo = nil
        }
        applyRemovalUndoVisibility(animated: animated)
    }

    fileprivate func applyRemovalUndoVisibility(animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate
        let edge: CGFloat = 12
        let allowed: Bool
        if let st = self.state {
            allowed = st.splitState != .minimisize && st.appear != .short
        } else {
            allowed = true
        }
        if let pending = self.pendingRemovalUndo, allowed {
            let current: ChatRemovalUndoView
            if let view = self.removalUndo {
                current = view
            } else {
                guard let overlay = ChatRemovalUndoView(frame: NSMakeRect(edge, frame.height, frame.width - edge * 2, ChatRemovalUndoView.height), context: pending.context) else { return }
                current = overlay
                self.removalUndo = current
                addSubview(current.view, positioned: .above, relativeTo: listOverlay ?? backgroundView)
                if animated {
                    current.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2, timingFunction: .easeInEaseOut)
                }
            }
            current.update(toast: pending.toast, undo: pending.undo)
        } else if let undo = self.removalUndo {
            self.removalUndo = nil
            undo.stopHandlingUndo()
            let view = undo.view
            transition.updateFrame(view: view, frame: NSRect(origin: NSMakePoint(edge, frame.height), size: view.frame.size), completion: { _ in
                undo.view.removeFromSuperview()
            })
        }
        updateBottomControls(size: frame.size, transition: transition)
    }

    private var pendingDownloads: (state: DownloadsSummary.State, context: any AccountContextProtocol, arguments: DownloadsControlArguments)?

    public func updateDownloads(_ state: DownloadsSummary.State, context: any AccountContextProtocol, arguments: DownloadsControlArguments, animated: Bool) {
        self.pendingDownloads = (state, context, arguments)
        applyDownloadsVisibility(animated: animated)
    }

    fileprivate func applyDownloadsVisibility(animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate
        let allowed: Bool
        if let st = self.state {
            let hideContent = st.splitState == .minimisize || st.appear == .short
            allowed = !hideContent && st.searchState == .None
        } else {
            allowed = true
        }
        if let pending = self.pendingDownloads, !pending.state.isEmpty, allowed {
            let current: DownloadsControl
            if let view = self.downloads {
                current = view
            } else {
                guard let overlay = DownloadsControl(frame: downloadsFrame(in: frame.size, y: frame.height), context: pending.context) else { return }
                current = overlay
                self.downloads = current
                addSubview(current.view, positioned: .above, relativeTo: listOverlay ?? backgroundView)
                if animated {
                    current.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2, timingFunction: .easeInEaseOut)
                }
            }
            current.update(pending.state, context: pending.context, arguments: pending.arguments, animated: animated)
        } else if let downloads = self.downloads {
            self.downloads = nil
            transition.updateFrame(view: downloads.view, frame: downloadsFrame(in: frame.size, y: frame.height), completion: { _ in
                downloads.view.removeFromSuperview()
            })
        }
        updateBottomControls(size: frame.size, transition: transition)
    }
    
}


public enum PeerListMode : Equatable {
    case plain
    case folder(EngineChatList.Group)
    case filter(Int32)
    case forum(PeerId, Bool, Bool)
    case savedMessagesChats(peerId: PeerId)
    case community(PeerId)

    public var isCommunity: Bool {
        switch self {
        case .community:
            return true
        default:
            return false
        }
    }
    public var communityId: PeerId? {
        switch self {
        case let .community(peerId):
            return peerId
        default:
            return nil
        }
    }

    public var isForumLike: Bool {
        switch self {
        case .forum, .savedMessagesChats:
            return true
        default:
            return false
        }
    }
    
    public var isPlain:Bool {
        switch self {
        case .plain:
            return true
        case .forum:
            return true
        case .savedMessagesChats:
            return true
        default:
            if self.groupId == .archive {
                return true
            } else {
                return false
            }
        }
    }
    public var groupId: EngineChatList.Group {
        switch self {
        case let .folder(groupId):
            return groupId
        default:
            return .root
        }
    }
    public var filterId: Int32? {
        switch self {
        case let .filter(id):
            return id
        default:
            return nil
        }
    }
    public var isSavedMessages: Bool {
        switch self {
        case .savedMessagesChats:
            return true
        default:
            return false
        }
    }
    public var isForum: Bool {
        switch self {
        case .forum:
            return true
        default:
            return false
        }
    }
    public var isFullForum: Bool {
        switch self {
        case let .forum(_, isFull, _):
            return isFull
        default:
            return false
        }
    }
    public var location: ChatListControllerLocation {
        switch self {
        case .plain:
            return .chatList(groupId: .root)
        case let .folder(group):
            return .chatList(groupId: group._asGroup())
        case let .forum(peerId, _, _):
            return .forum(peerId: peerId)
        case let .filter(filterId):
            return .chatList(groupId: .group(filterId))
        case let .savedMessagesChats(peerId):
            return .savedMessagesChats(peerId: peerId)
        case .community:
            return .chatList(groupId: .root)
        }
    }
}

private final class SearchContainer: Control {
    private let searchView: NSView
    private let tabs: LoomEmbeddedScreen?
    private var selectedTab: PeerListState.SelectedSearchTag?
    private var topicIconIds: [Int64] = []
    private var selectedTopicIcon: Int64?
    private var selectTopicIcon: ((Int64?) -> Void)?
    private weak var arguments: Arguments?
    private let topicIconsDisposable = MetaDisposable()

    init(frame frameRect: NSRect, searchView: NSView, context: any AccountContextProtocol) {
        self.searchView = searchView
        tabs = (context as? LoomUIContextProviding).flatMap { provider in
            LoomEmbeddedScreen(.bundled(id: "chatlist.search-tabs", bundle: .module), environment: provider.loomUI, account: context, frame: NSMakeRect(0, 0, frameRect.width, 30), layers: { element in
                guard element.style.image.hasPrefix(ChatListLoomBody.TopicIconLayer.prefix) else { return nil }
                return ChatListLoomBody.TopicIconLayer(context: context)
            })
        }
        super.init(frame: frameRect)
        if let tabs {
            addSubview(tabs.view)
            tabs.onEvent = { [weak self] action, args in
                guard let self, let id = args.first?.asString else { return }
                if action == "selectTab", let rawValue = Int32(id), let tag = PeerListState.SelectedSearchTag(rawValue: rawValue) {
                    self.arguments?.selectSearchTag(tag)
                } else if action == "selectIcon", let value = Int64(id), self.topicIconIds.contains(value) {
                    self.selectedTopicIcon = self.selectedTopicIcon == value ? nil : value
                    self.tabs?.view.publish("selectedIcon", .string(self.selectedTopicIcon.map(String.init) ?? ""))
                    self.selectTopicIcon?(self.selectedTopicIcon)
                }
            }
        }
        addSubview(searchView)
    }

    override var sendRightMouseAnyway: Bool { false }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        topicIconsDisposable.dispose()
    }

    func loadForumTopicIcons(context: any AccountContextProtocol, peerId: PeerId, selectionChanged: @escaping (Int64?) -> Void) {
        guard tabs != nil else { return }
        selectTopicIcon = selectionChanged
        topicIconsDisposable.set(ForumTopicIconTagsView.loadIcons(context: context, peerId: peerId).startStrict(next: { [weak self] fileIds in
            guard let self else { return }
            self.topicIconIds = fileIds
            let title = L.chatList.topicsTag
            self.tabs?.view.publish("icons", .list(fileIds.enumerated().map { index, id in
                .record(["id": .string(String(id)), "media": .string("chatlist-topic:0:\(id):0:0:"), "label": .string("\(title) \(index + 1)")])
            }))
            self.needsLayout = true
        }))
    }

    func cancelForumTopicIcons() {
        topicIconsDisposable.set(nil)
    }

    fileprivate func update(_ state: PeerListState, arguments: Arguments?) {
        self.arguments = arguments
        selectedTab = state.selectedTag
        needsLayout = true
        guard state.searchState == .Focus, let tabs else { return }

        var items: [(tag: PeerListState.SelectedSearchTag, title: String)] = []
        if let peer = state.hashtag?.peer {
            items = [
                (.hashtagThisChat, peer._asPeer().compactDisplayTitle),
                (.hashtagMyMessages, PeerListState.SelectedSearchTag.hashtagMyMessages.title),
                (.hashtagPublicPosts, PeerListState.SelectedSearchTag.hashtagPublicPosts.title)
            ]
        } else {
            let chatsTitle = state.forumPeer != nil ? L.chatList.topicsTag : state.peerTag == nil ? L.chatList.chatsTag : L.chatList.messagesTag
            items.append((.chats, chatsTitle))
            if state.hashtag != nil {
                items.append((.hashtagPublicPosts, PeerListState.SelectedSearchTag.hashtagPublicPosts.title))
            }
            if state.peerTag == nil, state.forumPeer == nil, !state.mode.isForumLike, !state.mode.isCommunity {
                if state.hasDownloads { items.append((.downloads, L.chatList.downloadsTag)) }
                items.append(contentsOf: [
                    (.channels, L.chatList.channelsTag),
                    (.apps, L.chatList.appsTag),
                    (.globalPosts, L.chatList.postsTag)
                ])
            }
            let media: [PeerListState.SelectedSearchTag] = [.photos, .videos, .links, .music, .voice, .gif, .files]
            items.append(contentsOf: media.map { ($0, $0.title) })
        }
        let values: [Value] = items.map { .record(["title": .string($0.title), "id": .string(String($0.tag.rawValue))]) }
        tabs.view.publish("tabs", .list(values))
        tabs.view.publish("selected", .string(items.contains { $0.tag == state.selectedTag } ? String(state.selectedTag.rawValue) : ""))
    }

    override func layout() {
        super.layout()
        var resultsTop: CGFloat = 0
        if let tabs {
            resultsTop = selectedTab == .chats && !topicIconIds.isEmpty ? 70 : 30
            tabs.view.frame = NSMakeRect(0, 0, frame.width, resultsTop)
        }
        searchView.frame = NSMakeRect(0, resultsTop, frame.width, max(0, frame.height - resultsTop))
    }
}

open class PeersListController<Context: AccountContextProtocol>: TelegramGenericViewController<PeerListContainerView, Context> {
    private let htmlDemoContents = HTMLDemoChatCache()
    
    public let stateValue: Atomic<PeerListState>
    private let stateSignal: ValuePromise<PeerListState>
    open var stateUpdater: Signal<PeerListState, NoError> {
        return stateSignal.get()
    }
    

    open var filterSignal : Signal<FilterData, NoError> {
        return self.stateSignal.get() |> map { $0.filterData }
    }
    open var filterValue: FilterData {
        return self.stateValue.with { $0.filterData }
    }

    private let forumPeerData: Promise<PeerListState.ForumData?> = Promise(nil)
    public let storyList: Signal<EngineStorySubscriptions, NoError>?

    
    private let progressDisposable = MetaDisposable()
    private let actionsDisposable = DisposableSet()
    private let followGlobal:Bool
    private let searchOptions: AppSearchOptions
    
    public private(set) var searchSection: SectionViewController? = nil
    private var searchContainer: SearchContainer?

    private let appearMode: ValuePromise<PeerListState.AppearMode> = ValuePromise(.normal, ignoreRepeated: true)
    private let controllerAppear: ValuePromise<PeerListState.AppearMode> = ValuePromise(.normal, ignoreRepeated: true)
    
    public let mode:PeerListMode
    
    open func updateState(_ f:(PeerListState)->PeerListState) -> Void {
        self.stateSignal.set(self.stateValue.modify(f))
    }

    open func selectFilter(_ filter: ChatListFilter) {
        self.updateState { current in
            var current = current
            current.filterData = current.filterData.withUpdatedFilter(filter)
            return current
        }
    }

    open func updateHiddenItemsState(_ f:(PeerListHiddenItems)->PeerListHiddenItems) {
        
    
        updateState { current in
            var current = current
            current.hiddenItems = f(current.hiddenItems)
            return current
        }
        
        let value = self.stateValue.with { $0.hiddenItems.archive }
        FastSettings.archiveStatus = value

    }
    
    public let topics: ForumChannelTopics?
    public let isContacts: Bool
    weak var loomListView: NSView?
    var moveListSelection: ((Int, Bool) -> Bool)?

    
    public init(_ context: Context, isContacts: Bool = false, followGlobal:Bool = true, mode: PeerListMode = .plain, searchOptions: AppSearchOptions = [.chats, .messages]) {
        self.followGlobal = followGlobal
        self.mode = mode
        self.stateValue = Atomic(value: .initialize(isContacts))
        self.stateSignal = ValuePromise(.initialize(isContacts), ignoreRepeated: true)

        self.isContacts = isContacts
        self.searchOptions = searchOptions
        switch mode {
        case let .forum(peerId, _, _):
            self.topics = ForumChannelTopics(account: context.account, peerId: peerId)
        default:
            self.topics = nil
        }
        if mode.isPlain && !isContacts {
            self.storyList = combineLatest(context.engine.messages.storySubscriptions(isHidden: mode.groupId == .archive), HiddenChatsContext.context(for: context.account).visibility) |> map { stories, visibility in
                return visibility.apply(to: stories)
            }
        } else {
            self.storyList = nil
        }
        super.init(context)

        if case let .forum(peerId, _, _) = mode, mode.isFullForum {
            self.forumPeerData.set(context.account.postbox.peerView(id: peerId) |> map { view -> PeerListState.ForumData? in
                if let peer = peerViewMainPeer(view) as? TelegramChannel, TelegramUtilsHooks.shared.peerIsForum(peer) {
                    return .init(peer: peer, peerView: view, online: 0)
                } else {
                    return nil
                }
            })
        }

        self.bar = .init(height: 0)
        self.insets = NSEdgeInsets()

    }
    
    open override var containerCornerRadius: CGFloat {
        return 0
    }
    
    open override var redirectUserInterfaceCalls: Bool {
        return true
    }

    open override var wantsContainerGlass: Bool {
        return false
    }

    open override var responderPriority: HandlerPriority {
        return .low
    }
    
    deinit {
        progressDisposable.dispose()
        actionsDisposable.dispose()
    }
    
    open override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
    }

    public func setFolderSidebarWindowControlsInset(_ inset: CGFloat?) {
        folderSidebarWindowControlsInset = inset
        if isLoaded() {
            genericView.folderSidebarWindowControlsInset = inset
        }
    }

    private var folderSidebarWindowControlsInset: CGFloat?

    public func setWindowButtonsInset(_ inset: CGFloat) {
        windowButtonsInset = inset
        if isLoaded() {
            genericView.windowButtonsInset = inset
        }
    }

    private var windowButtonsInset: CGFloat = 0
    
    open func makeDownloadSearch() {
        showDownloads(animated: true)
    }
    
    open func showDownloads(animated: Bool) {
        
        self.genericView.searchView.change(state: .Focus,  true)
        if let controller = self.searchSection {
            let ready = controller.ready.get()
            |> filter { $0 }
            |> take(1)
            
            _ = ready.startStandalone(next: { [weak self] _ in
                guard let `self` = self, let searchSection = self.searchSection else {
                    return
                }
                
                let index = searchSection.sections.firstIndex(where: { $0.title() == "\(PeerListState.SelectedSearchTag.downloads.rawValue)"})
                
                if let index {
                    searchSection.select(index, false)
                }
            })
        }
    }
    
    open func updateHighlightEvents(_ hasChat: Bool) {
        if let searchSection {
            for section in searchSection.sections {
                if let controller = section.controller as? SearchController<Context>, controller.isLoaded() {
                    controller.updateHighlightEvents(hasChat)
                }
            }
        }
    }
    
    open func makeHashtag(_ hashtag: PeerListState.Hashtag, cached: CachedSearchMessages? = nil) {
        self.updateState { current in
            var current = current
            current.hashtag = hashtag
            current.selectedTag = hashtag.mode
            current.searchQuery = hashtag.text
            return current
        }

        self.genericView.searchView.setString(hashtag.text)

        if hashtag.peer == nil {
                        
            if let cached {
                let section = self.searchSection?.sections.first(where:  {
                    $0.title() == "\(PeerListState.SelectedSearchTag.hashtagPublicPosts.rawValue)"
                })?.controller as? SearchController<Context>
                
                section?.setCachedMessages(cached, query: hashtag.text)
            }
            
            self.takeArguments()?.selectSearchTag(.hashtagPublicPosts)

        }
    }

    open func globalSearch(_ query: String, peer: EnginePeer?, cached: CachedSearchMessages?, isSuperTag: Bool) {
        let context = self.context

        if query.isEmpty {
            self.genericView.searchView.change(state: .Focus, true)
        } else {
            let invoke = { [weak self] in
                if let peer {
                    let mode: PeerListState.SelectedSearchTag
                    if isSuperTag {
                        mode = .hashtagThisChat
                    } else if case let .channel(channel) = peer, case .broadcast = channel.info, !(channel.addressName ?? "").isEmpty {
                        mode = .hashtagPublicPosts
                    } else {
                        mode = .hashtagThisChat
                    }
                    self?.makeHashtag(.init(mode: mode, peer: peer, text: query), cached: cached)
                } else {
                    self?.makeHashtag(.init(mode: .hashtagPublicPosts, peer: nil, text: query), cached: cached)
                }
                self?.genericView.searchView.change(state: .Focus, false)
            }

            switch context.layout {
            case .single:
                context.bindings.rootNavigation().back()
                Queue.mainQueue().justDispatch(invoke)
            case .minimisize:
                context.bindings.needFullsize()
                Queue.mainQueue().justDispatch(invoke)
            default:
                invoke()
            }
        }
    }
    
    open override func viewDidLoad() {
        super.viewDidLoad()
        genericView.folderSidebarWindowControlsInset = folderSidebarWindowControlsInset
        genericView.windowButtonsInset = windowButtonsInset
        updateContainerContentInsets(containerContentInsets, transition: .immediate)
        let context = self.context
        let mode = self.mode
        let isContacts = self.isContacts
        #if DEBUG
        if mode == .plain, !isContacts {
            StoryRevealLabRegistry.target = self
        }
        #endif
        
        
        genericView.customHandler.size = { [weak self] size in
            let frame = self?.genericView.searchViewRect ?? size.bounds
            self?.searchContainer?.frame = frame
        }
        
        actionsDisposable.add(context.engine.peers.requestGlobalRecommendedChannelsIfNeeded().startStrict())
                

        genericView.titleView.set(handler: { [weak self] _ in
            self?.toggleStoriesState()
        }, for: .Click)
        
        
        let actionsDisposable = self.actionsDisposable
        
        actionsDisposable.add((context.cancelGlobalSearch.get() |> deliverOnMainQueue).start(next: { [weak self] animated in
            self?.genericView.searchView.cancel(animated)
        }))
        
        genericView.mode = mode
        
        if followGlobal {
            let combined = combineLatest(queue: .mainQueue(), context.globalPeerHandler.get(), context.globalForumId.get())
            
            actionsDisposable.add(combined.start(next: { [weak self] location, forumId in
                guard let `self` = self else {return}
                self.changeSelection(location, globalForumId: forumId)
                if location == nil {
                    if !self.genericView.searchView.isEmpty {
                        _ = self.window?.makeFirstResponder(self.genericView.searchView.input)
                    }
                }
            }))
        }
        
        if self.navigationController?.modalAction is ChatListForwardAction {
            self.setCenterTitle(L.chat.forwardActionHeader)
        }
        
        if self.navigationController?.modalAction is ChatInterfaceInlineResultAction {
            self.setCenterTitle(L.chat.shareInlineResultActionHeader)
        }
        
        let state = self.stateSignal
        let stateValue = self.stateValue
       
        let updateState:((PeerListState)->PeerListState) -> Void = { f in
            state.set(stateValue.modify(f))
        }
        

        let layoutSignal = context.layoutValue
        
        let proxy = proxySettings(accountManager: context.sharedContext.accountManager) |> mapToSignal { ps -> Signal<(ProxySettings, ConnectionStatus), NoError> in
            return context.account.network.connectionStatus |> map { status -> (ProxySettings, ConnectionStatus) in
                return (ps, status)
            }
        }
        
        let peer: Signal<PeerEquatable?, NoError> = getPeerView(peerId: context.peerId, postbox: context.account.postbox) |> map { peer in
            if let peer = peer {
                return PeerEquatable(peer)
            } else {
                return nil
            }
        }
        let forumPeer: Signal<PeerListState.ForumData?, NoError> = self.forumPeerData.get()
        
        
        let postbox = context.account.postbox
        let previousPeerCache = Atomic<[PeerId: Peer]>(value: [:])
        let previousActivities = Atomic<PeerListState.InputActivities?>(value: nil)
        let peerInputActivities = context.account.allPeerInputActivities()
                                           |> mapToSignal { activitiesByPeerId -> Signal<[PeerActivitySpace: [PeerListState.InputActivities.Activity]], NoError> in
                var foundAllPeers = true
                var cachedResult: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [:]
                previousPeerCache.with { dict -> Void in
                    for (chatPeerId, activities) in activitiesByPeerId {
                        
                        var cachedChatResult: [PeerListState.InputActivities.Activity] = []
                        for (peerId, activity) in activities {
                            if let peer = dict[peerId] {
                                cachedChatResult.append(PeerListState.InputActivities.Activity(peer, activity))
                            } else {
                                foundAllPeers = false
                                break
                            }
                            cachedResult[chatPeerId] = cachedChatResult
                        }
                    }
                }
                if foundAllPeers {
                    return .single(cachedResult)
                } else {
                    return postbox.transaction { transaction -> [PeerActivitySpace: [PeerListState.InputActivities.Activity]] in
                        var result: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [:]
                        var peerCache: [PeerId: Peer] = [:]
                        for (chatPeerId, activities) in activitiesByPeerId {
                            
                            var chatResult: [PeerListState.InputActivities.Activity] = []
                            for (peerId, activity) in activities {
                                if let peer = transaction.getPeer(peerId) {
                                    chatResult.append(PeerListState.InputActivities.Activity(peer, activity))
                                    peerCache[peerId] = peer
                                }
                            }
                            result[chatPeerId] = chatResult
                        }
                        let _ = previousPeerCache.swap(peerCache)
                        return result
                    }
                }
            }
            |> map { activities -> PeerListState.InputActivities in
                return previousActivities.modify { current in
                    var updated = false
                    let currentList: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = current?.activities ?? [:]
                    if currentList.count != activities.count {
                        updated = true
                    } else {
                        outer: for (space, currentValue) in currentList {
                            if let value = activities[space] {
                                if currentValue.count != value.count {
                                    updated = true
                                    break outer
                                } else {
                                    for i in 0 ..< currentValue.count {
                                        if currentValue[i] != value[i] {
                                            updated = true
                                            break outer
                                        }
                                    }
                                }
                            } else {
                                updated = true
                                break outer
                            }
                        }
                    }
                    if updated {
                        if activities.isEmpty {
                            return .init(activities: [:])
                        } else {
                            return .init(activities: activities)
                        }
                    } else {
                        return current
                    }
                } ?? .init(activities: [:])
            }
        let inputActivities: Signal<PeerListState.InputActivities, NoError> = isContacts ? .single(.init(activities: [:])) : peerInputActivities
        
        let isFull: Bool
        switch mode {
        case let .forum(_, value, _):
            isFull = value
        default:
            isFull = true
        }
                
        let storyList = self.storyList
        let storyState: Signal<EngineStorySubscriptions?, NoError>
        if let storyList = storyList {
            storyState = storyList |> map(Optional.init)
        } else {
            storyState = .single(nil)
        }
        
        let privacy: Promise<GlobalPrivacySettings?> = Promise(nil)
       
        
        let downloadsVisibility = HiddenChatsContext.context(for: context.account).visibility
        let hasRecentDownload = combineLatest(recentDownloadItems(postbox: context.account.postbox), downloadsVisibility) |> map { items, visibility in
            return items.contains { visibility.isVisible($0.message) }
        }
        let hasDownloading = combineLatest((accountFetchManager(for: context) as! FetchManagerImpl).entriesSummary, downloadsVisibility) |> map { entries, visibility in
            return entries.contains { entry in
                if case let .messageId(id) = entry.id.locationKey {
                    return visibility.isVisible(id.peerId)
                }
                return true
            }
        }
        
        let hasDownloads = combineLatest(hasRecentDownload, hasDownloading) |> map { $0 || $1 }
        
        actionsDisposable.add(combineLatest(queue: .mainQueue(), proxy, layoutSignal, peer, forumPeer, inputActivities, storyState, appearMode.get(), privacy.get(), appearanceSignal, BrowserStateContext.get(context).fullState(), hasDownloads).start(next: { pref, layout, peer, forumPeer, inputActivities, storyState, appearMode, privacy, appearance, webappsState, hasDownloads in
            updateState { value in
                var current: PeerListState = value
                current.proxySettings = pref.0
                current.connectionStatus = pref.1
                current.splitState = layout
                current.controllerAppear = isFull ? .normal : .short
                current.peer = peer
                current.forumPeer = forumPeer
                current.mode = mode
                current.activities = inputActivities
                current.stories = storyState
                current.appear = layout == .minimisize ? .normal : appearMode
                current.isContacts = isContacts
                current.presentation = appearance.presentation
                current.privacy = privacy
                current.webapps = webappsState
                current.hasDownloads = hasDownloads
                return current
            }
        }))
        
        if self.mode.groupId == .archive {
            privacy.set(context.engine.privacy.requestAccountPrivacySettings() |> map { $0.globalSettings } |> map(Optional.init))
        }
        
        let pushController:(ViewController)->Void = { [weak self] c in
            guard let navigation = self?.context.bindings.rootNavigation() else {
                return
            }
            let animated = navigation.stackCount > 1
            navigation.push(c, animated)
        }
                
        let openProxySettings:()->Void = { [weak self] in
            if (self?.context.bindings.rootNavigation().controller as? LoomScreenController)?.screenId == "proxy.list" {
                return
            }
            let push: (ViewController) -> Void = { controller in
                pushController(controller)
            }
            if let controller = LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]) {
                pushController(controller)
            }
        }
        
        
        genericView.openProxy = openProxySettings
        
        genericView.openCurrentProfile = { peerId in
            AppActions.perform(.chatListPushPeerInfo, context, (context.bindings.rootNavigation(), peerId))

        }
        
        genericView.openStatus = { control in
            let peer = stateValue.with { $0.peer?.peer }
            if let peer = peer as? TelegramUser {
                let callback:(TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?)->Void = { file, starGift, timeout, fromRect in
                    context.reactions.setStatus(file, peer: peer, timestamp: context.timestamp, timeout: timeout, fromRect: fromRect, starGift: starGift)
                }
                if control.popover == nil, let controller = LoomScreens.controller(
                    "premium.status",
                    context: context,
                    state: ["mode": .string("status")],
                    native: ["peer": peer, "callback": callback]
                ) {
                    controller.bar = .init(height: 0)
                    controller._frameRect = NSMakeRect(0, 0, 350, 300)
                    showPopover(for: control, with: controller, edge: .maxY, inset: NSMakePoint(-80, -35), static: true, animationMode: .reveal)
                }
            }
        }
        
        let updateSearch:(SearchState)->Void = { [weak self] state in
            updateState { current in
                var current = current
                current.searchState = state.state
                current.searchQuery = state.request
                if !current.searchQuery.hasPrefix("#") && !current.searchQuery.hasPrefix("$"), current.hashtag != nil {
                    current.hashtag = nil
                    current.peerTag = nil
                    current.selectedTag = .chats
                }
                return current
            }
            if let strongSelf = self {
                if state.state == .None {
                    HiddenChatsEntry.shared.cancel()
                } else {
                    HiddenChatsEntry.shared.evaluate(query: state.request, account: strongSelf.context.account, origin: strongSelf.genericView.searchView)
                }
            }
            let selected = self?.state?.selectedTag ?? .chats
            let sectionIndex = self?.searchSection?.sections.firstIndex(where: { $0.title() == "\(selected.rawValue)" })
            
            if let sectionIndex {
                self?.searchSection?.select(sectionIndex, true)
            }
        }

        genericView.searchView.searchInteractions = SearchInteractions({ [weak self] state, animated in
            updateSearch(state)
            switch state.state {
            case .Focus:
                self?.showSearchController(animated: animated)
                
            case .None:
                self?.hideSearchController(animated: animated)
            }
        }, updateSearch, responderModified: { [weak self] state in
            self?.context.isInGlobalSearch = state.responder
        })
        
        let stateSignal = state.get() |> distinctUntilChanged(isEqual: { lhs, rhs in
            var lhs = lhs
            lhs.activities = rhs.activities
            return lhs == rhs
        })
        
        let previousState: Atomic<PeerListState?> = Atomic(value: nil)
        
        
        let arguments = Arguments(context: context, openStory: { initialId, singlePeer, isHidden in
            ChatUIHooks.shared.showStories(context, isHidden, initialId, singlePeer)
        }, getStoryInterfaceState: { [weak self] in
            guard let `self` = self else {
                return .empty
            }
            if self.state?.splitState == .minimisize {
                return .empty
            }
            if self.state?.hasStories == true {
                return self.storyInterfaceState
            }
            return .empty
        }, revealStoriesState: { [weak self] in
            self?.revealStoriesState()
        }, setupFilter: { [weak self] filter in
            if self?.stateValue.with({ $0.filterData.filter }) != filter {
                Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: filter == .allChats ? .allChats : .custom, via: .click))
            }
            self?.navigationController?.back()
            self?.selectFilter(filter)
            self?.scrollup(force: true)
        }, tabsMenuItems: { filter, unreadCount, allMuted in
            if ChatListAgentsFolder.isAgents(filter) {
                return []
            }
            return AppActions.perform(.chatListFilterContextMenuItems, context, (filter, unreadCount, allMuted)) ?? []
        }, getController: { [weak self] in
            return self
        }, navigationBarLeftPosition: { [weak self] in
            guard let state = self?.state else {
                return 0
            }
            if state.filterData.sidebar && !state.filterData.isEmpty {
                return 0
            } else {
                if case .forum = state.mode {
                    return 0
                } else {
                    if state.splitState != .minimisize {
                        return Window.controlsInset
                    } else {
                        return 0
                    }
                }
            }
        }, contextMenu: { [weak self] in
            let menu = ContextMenu()
            if let custom = self?.customContextMenu() {
                return custom
            }
            if case .savedMessagesChats = self?.state?.mode {
                return menu
            }
            if let peer = self?.state?.forumPeer {
                var items: [ContextMenuItem] = []

                let chatController = context.bindings.rootNavigation().controller as? ChatController<Context>
                let infoController = context.bindings.rootNavigation().controller as? ChatListPeerInfoController
                let topicController = context.bindings.rootNavigation().controller as? LoomScreenController

                if infoController == nil || (infoController?.peerId != peer.peer.id || infoController?.threadInfo != nil) {
                    items.append(ContextMenuItem(L.forumTopic.contextInfo, handler: {
                        ForumUI.openInfo(peer.peer.id, context: context)
                    }, itemImage: MenuAnimation.menu_show_info.value))
                }

                if !peer.peer.flags.contains(.displayForumAsSidebar), chatController == nil || (chatController?.chatInteraction.chatLocation != .peer(peer.peer.id)) {
                    items.append(ContextMenuItem(L.forumTopic.contextShowAsMessages, handler: { [weak self] in
                        self?.open(with: .chatId(.chatList(peer.peer.id), peer.peer.id, -1), forceAnimated: true)
                        _ = context.engine.peers.updateForumViewAsMessages(peerId: peer.peer.id, value: true).start()
                    }, itemImage: MenuAnimation.menu_read.value))
                }
               

                if peer.peer.hasPermission(.manageTopics) || peer.peer.hasPermission(.createTopics) {
                    if topicController?.screenId != "forum.topic" {
                        if !items.isEmpty {
                            items.append(ContextSeparatorItem())
                        }
                        items.append(ContextMenuItem(L.forumTopic.contextNew, handler: {
                            ForumUI.createTopic(peer.peer.id, context: context)
                        }, itemImage: MenuAnimation.menu_edit.value))
                    }
                }

                for item in items {
                    menu.addItem(item)
                }
            } else if isContacts {
                menu.addItem(ContextMenuItem(L.newContact.title, handler: {
                    LoomScreens.open("contacts.add", context: context, presentation: .modal)
                }, itemImage: MenuAnimation.menu_add_member.value))
            } else if self?.state?.mode.groupId == .archive {
                menu.addItem(ContextMenuItem(L.peerList.archiveSettings, handler: {
                    let update: (GlobalPrivacySettings) -> Void = { updated in
                        updateState { current in
                            var current = current
                            current.privacy = updated
                            return current
                        }
                    }
                    var native: [String: Any] = ["update": update]
                    if let privacy = self?.state?.privacy {
                        native["privacy"] = privacy
                    }
                    if let controller = LoomScreens.controller("settings.archive", context: context, native: native) {
                        pushController(controller)
                    }
                }, itemImage: MenuAnimation.menu_gear.value))
            } else {
                if HiddenChatsContext.context(for: context.account).isPrivate {
                    menu.addItem(ContextMenuItem(L.hiddenChats.widgetAddChats, handler: {
                        HiddenChatsEntry.shared.addChats?(context.account)
                    }, itemImage: MenuAnimation.menu_hide.value))
                    menu.addItem(ContextSeparatorItem())
                }
                menu.addItem(ContextMenuItem(L.peersList.controllerNewStory, handler: {
                    showStoryCreator(context: context, window: context.window)
                }, itemImage: MenuAnimation.menu_stories.value))
                let items = [ContextMenuItem(L.compose.popoverNewGroup, handler: { [weak self] in
                    if let context = self?.context {
                        AppActions.perform(.chatListComposeCreateGroup, context, ())
                    }
                }, itemImage: MenuAnimation.menu_create_group.value),
                ContextMenuItem(L.compose.popoverNewSecretChat, handler: { [weak self] in
                    if let context = self?.context {
                        AppActions.perform(.chatListComposeCreateSecretChat, context, ())
                    }
                }, itemImage: MenuAnimation.menu_lock.value),
                ContextMenuItem(L.compose.popoverNewChannel, handler: { [weak self] in
                    if let context = self?.context {
                        AppActions.perform(.chatListComposeCreateChannel, context, ())
                    }
                }, itemImage: MenuAnimation.menu_channel.value)];

                for item in items {
                    menu.addItem(item)
                }
            }
            return menu
        }, selectSearchTag: { [weak self] selected in
            let previous = self?.state
            self?.updateState { current in
                var current = current
                current.selectedTag = selected
                if selected == previous?.selectedTag, selected == .chats {
                    current.peerTag = nil
                    current.hashtag = nil
                }
                return current
            }
            
            let sectionIndex = self?.searchSection?.sections.firstIndex(where: { $0.title() == "\(selected.rawValue)" })
            
            if let sectionIndex {
                self?.searchSection?.select(sectionIndex, true)
            }
        }, setPeerAsTag: { [weak self] peer in
            self?.updateState { current in
                var current = current
                current.peerTag = peer.flatMap { .init($0) }
                return current
            }
        })
        
        self.takeArguments = { [weak arguments] in
            return arguments
        }
        
        actionsDisposable.add((stateSignal |> deliverOnMainQueue).start(next: { [weak self] state in
            CATransaction.begin()
            self?.updateState(state, previous: previousState.swap(state), arguments: arguments)
            CATransaction.commit()
        }))
        
        centerBarView.set(handler: { _ in
            switch mode {
            case let .forum(peerId, _, _):
                ForumUI.openInfo(peerId, context: context)
            default:
                break
            }
        }, for: .Click)
    }
    
    open var state: PeerListState? {
        return self.stateValue.with { $0 }
    }
    
    private func updateState(_ state: PeerListState, previous: PeerListState?, arguments: Arguments) {
        
       
        
        if previous?.forumPeer != state.forumPeer {
            if state.forumPeer == nil {
                switch self.mode {
                case .forum:
                    self.navigationController?.back()
                default:
                    break
                }
                return
            } else if let peer = state.forumPeer?.peer, peer.displayForumAsTabs(splitState: state.splitState), TelegramUtilsHooks.shared.peerIsForum(peer) {
                switch self.mode {
                case .forum:
                    self.navigationController?.back()
                default:
                    break
                }
            }
        }
        if previous?.splitState != state.splitState {
            if  case .minimisize = state.splitState {
                if self.genericView.searchView.state == .Focus {
                    self.genericView.searchView.change(state: .None,  false)
                }
            }
                        

            genericView.updateLayout(frame.size, transition: .immediate)
        }
                      
        let animated = genericView.window != nil && state.splitState == previous?.splitState && !context.window.inLiveResize
        
        self.genericView.searchStateChanged(state, arguments: arguments, animated: animated, updateSearchTags: { [weak self] value in
            self?.takeArguments()?.selectSearchTag(value)
        })
        
        if let forum = state.forumPeer {
            if forum.peer.participationStatus == .left && previous?.forumPeer?.peer.participationStatus == .member {
                self.navigationController?.back()
            }
        }
        
        if let searchSection {
            for section in searchSection.sections {
                if let controller = section.controller as? SearchController<Context> {
                    if let tagRawValue = Int32(section.title()), let tag = PeerListState.SelectedSearchTag(rawValue: tagRawValue) {
                        controller.updateSearchTags(tag.searchTags(state.peerTag?.id, hashtag: state.hashtag))
                        if tag == state.selectedTag {
                            controller.request(with: state.searchQuery)
                        }
                    }
                }
            }
        }
        
        self.searchContainer?.update(state, arguments: arguments)
        
    }
    

        
    private var takeArguments:()->Arguments? = {
        return nil
    }
    
    
    
    
    private var previousLocation: (ChatLocation?, PeerId?) = (nil, nil)
    private var previousAIChat: Int32?

    open func listContains(_ id: UIChatListEntryId) -> Bool {
        return false
    }

    open func listChangeSelection(_ id: UIChatListEntryId?) {
    }

    open func changeSelection(_ location: ChatLocation?, globalForumId: PeerId?) {
        let aiChat = location.flatMap { AppActions.perform(.chatListOpenedAIChat, context, $0.peerId) ?? nil }
        if previousLocation.0 != location || previousAIChat != aiChat {
            if let location = location {
                var id: UIChatListEntryId
                switch location {
                case .peer:
                    switch self.mode {
                    case .savedMessagesChats:
                        id = .empty
                    default:
                        id = .chatId(.chatList(location.peerId), location.peerId, -1)
                    }
                case let .thread(data):
                    let threadId = data.threadId
                    
                    switch self.mode {
                    case .plain, .filter, .folder:
                        if data.isMonoforumPost {
                            id = .chatId(.chatList(location.peerId), location.peerId, -1)
                        } else {
                            id = .forum(location.peerId)
                        }
                    case .forum:
                        id = .chatId(.forum(threadId), location.peerId, -1)
                    case .savedMessagesChats:
                        id = .chatId(.chatList(PeerId(data.threadId)), PeerId(data.threadId), -1)
                    case .community:
                        id = .chatId(.chatList(location.peerId), location.peerId, -1)
                    }
                }
                if !self.listContains(id) {
                    let fId = UIChatListEntryId.forum(location.peerId)
                    if self.listContains(fId) {
                        id = fId
                    }
                }
                if let aiChat {
                    let row = UIChatListEntryId.aiChat(aiChat)
                    if !self.listContains(row), self.listContains(UIChatListEntryId.aiAssistant) {
                        id = .aiAssistant
                    } else {
                        id = row
                    }
                }
                self.listChangeSelection(id)
            } else {
                self.listChangeSelection(nil)
            }
        }
        self.previousLocation = (location, globalForumId)
        self.previousAIChat = aiChat
        if globalForumId != nil || location?.threadId != nil {
            self.updateHighlight(globalForumId ?? location?.peerId)
        } else {
            self.updateHighlight(nil)
        }
    }
    
    private func searchSiblingController() -> ViewController? {
        guard let nav = self.navigationController else { return nil }
        let isVisibleSibling: (ViewController) -> Bool = { other in
            if other.stake.keepLeft > 0 { return true }
            if let peers = other as? PeersListController<Context>, peers.mode.isForumLike || peers.mode.isCommunity { return true }
            return false
        }
        if nav.controller === self {
            if let prev = nav.previousController, prev !== self, isVisibleSibling(prev) {
                return prev
            }
        } else if nav.previousController === self {
            if nav.controller !== self, isVisibleSibling(nav.controller) {
                return nav.controller
            }
        }
        return nil
    }

    private func showSearchController(animated: Bool) {
            
        
        if searchSection == nil, let state = self.state {
            
            self.completeUndefiedStates(animated: true)
            let rect = self.genericView.searchViewRect
            let isCommunityHashtag = state.hashtag != nil && mode.isCommunity
            let searchesForum = state.appear == .short || (state.splitState != .minimisize && state.mode.isFullForum)

            let target: SearchController.Target
            if isCommunityHashtag {
                target = .common(.root)
            } else if let peerId = state.forumPeer?.peer.id, searchesForum {
                target = .forum(peerId)
            } else if case let .savedMessagesChats(peerId) = mode {
                target = .savedMessages(peerId)
            } else if case let .community(communityId) = mode {
                target = .community(communityId)
            } else {
                target = .common(.root)
            }
            let searchCommunityId = isCommunityHashtag ? nil : self.mode.communityId
            
            var items: [SectionControllerItem] = []
            
            do {
                let initialTags: SearchTags
                if state.forumPeer != nil, searchesForum {
                    initialTags = .init(messageTags: nil, peerTag: nil)
                } else if case .savedMessagesChats = mode {
                    initialTags = .init(messageTags: nil, peerTag: nil)
                } else {
                    initialTags = .init(messageTags: nil, peerTag: nil)
                }

                let rect = self.genericView.searchViewRect
                let searchController = SearchController<Context>(context: self.context, open: { [weak self] (id, messageId, close) in
                    if let id = id {
                        self?.open(with: id, messageId: messageId, close: close)
                    } else {
                        self?.genericView.searchView.cancel(true)
                    }
                }, options: self.searchOptions, frame: rect, target: target, communityId: searchCommunityId, tags: initialTags)
                    
                searchController.setPeerAsTag = { [weak self] peer in
                    self?.genericView.searchView.setString("")
                    self?.takeArguments()?.setPeerAsTag(peer)
                }
    
                searchController.owningSearchField = self.genericView.searchView
                searchController.navigationController = self.navigationController
                
                items.append(.init(title: { "\(PeerListState.SelectedSearchTag.chats.rawValue)" }, controller: searchController))
            }
            
            
            for tag in PeerListState.SelectedSearchTag.list(state) {
                if tag == .downloads {
                    let controller = DownloadsController(context: context, searchValue: self.genericView.searchView.searchValue |> map { $0.request })
                    controller._frameRect = rect
                    items.append(.init(title: { "\(tag.rawValue)" }, controller: controller))
                } else {
                    let searchController = SearchController<Context>(context: self.context, open: { [weak self] (id, messageId, close) in
                        if let id = id {
                            self?.open(with: id, messageId: messageId, close: close)
                        } else {
                            self?.genericView.searchView.cancel(true)
                        }
                    }, options: tag.searchOptions, frame: rect, target: target, communityId: searchCommunityId, tags: tag.searchTags(state.peerTag?.id, hashtag: state.hashtag))

                    searchController.owningSearchField = self.genericView.searchView
                    searchController.navigationController = self.navigationController
                    
                    
                    items.append(.init(title: { "\(tag.rawValue)" }, controller: searchController))
                }
            }
            

            if searchSection == nil {
                let index = items.firstIndex(where: { $0.title() == "\(state.selectedTag.rawValue)" }) ?? 0
                let searchSection = SectionViewController(sections: items, selected: index, hasBar: false)
                let rect = self.genericView.searchViewRect
                
                searchSection._frameRect = rect
                searchSection.navigationController = self.navigationController
                searchSection.loadViewIfNeeded()
                searchSection.updateContainerContentInsets(containerContentInsets, transition: .immediate)
                searchSection.genericView._backgroundColor = .clear
                searchSection.selectionUpdateHandler = { [weak self] idx in
                    if let searchSection = self?.searchSection {
                        if let sectionTagRaw = Int32(searchSection.sections[idx].title()) {
                            if let tag = PeerListState.SelectedSearchTag(rawValue: sectionTagRaw) {
                                self?.takeArguments()?.selectSearchTag(tag)
                            }
                        }
                        if let controller = searchSection.sections[idx].controller as? SearchController<Context> {
                            self?.progressDisposable.set((controller.isLoading.get() |> deliverOnMainQueue).start(next: { [weak self] isLoading in
                                self?.genericView.searchView.isLoading = isLoading
                            }))
                        } else {
                            self?.progressDisposable.set(nil)
                            self?.genericView.searchView.isLoading = false
                        }
                        
                    }
                }
                
                self.searchSection = searchSection
                
                let signal = searchSection.ready.get() |> take(1) |> deliverOnMainQueue
                _ = signal.start(next: { [weak searchSection, weak self] _ in
                    if let searchSection, let self, self.searchSection === searchSection {
                        let container = SearchContainer(frame: self.genericView.searchViewRect, searchView: searchSection.view, context: self.context)
                        container.update(self.state ?? state, arguments: self.takeArguments())
                        if case let .forum(peerId) = target {
                            container.loadForumTopicIcons(context: self.context, peerId: peerId) { [weak searchSection] fileId in
                                let topics = searchSection?.sections.first?.controller as? SearchController<Context>
                                topics?.updateForumTopicIcon(fileId)
                            }
                        }
                        if animated {
                            container.layer?.animateAlpha(from: 0.0, to: 1.0, duration: 0.25, completion:{ [weak self, weak searchSection] complete in
                                if complete, let searchSection, self?.searchSection === searchSection {
                                    searchSection.viewDidAppear(animated)
                                }
                            })
                            container.layer?.animateScaleSpring(from: 1.05, to: 1.0, duration: 0.4, bounce: false)
                            container.layer?.animatePosition(from: NSMakePoint(rect.minX, rect.minY + 15), to: rect.origin, duration: 0.4, timingFunction: .spring)
                        } else {
                            self.completeUndefiedStates(animated: false)
                            searchSection.viewDidAppear(animated)
                        }
                        self.navigationController?.addSubview(container)
                        self.searchContainer = container
                        if let overlay = self.genericView.listOverlay {
                            overlay._change(opacity: 0, animated: animated)
                        } else if let list = self.loomListView {
                            list._change(opacity: 0, animated: animated)
                        }
                        if let sibling = self.searchSiblingController() {
                            sibling.view._change(opacity: 0, animated: animated)
                        }
                        searchSection.didSetReady = true
                    }
                })
            }
            
        }
    }
    
    private func hideSearchController(animated: Bool) {
        
                
        if let searchSection = self.searchSection, let container = searchContainer {
            container.cancelForumTopicIcons()
            
            let animated = animated && searchSection.didSetReady && !searchSection.view.isHidden
            
            searchSection.viewWillDisappear(animated)
            container.layer?.opacity = animated ? 1.0 : 0.0
        
            searchSection.viewDidDisappear(true)
            self.searchSection = nil
            self.searchContainer = nil
            if let overlay = self.genericView.listOverlay {
                overlay._change(opacity: 1, animated: animated)
            } else if let list = self.loomListView {
                list._change(opacity: 1, animated: animated)
            }
            if let sibling = self.searchSiblingController() {
                sibling.view._change(opacity: 1, animated: animated)
            }
        
            container._change(opacity: 0, animated: animated, duration: 0.25, timingFunction: .spring, completion: { [weak container] completed in
                container?.removeFromSuperview()
            })
            if animated {
                container.layer?.animateScaleSpring(from: 1.0, to: 1.05, duration: 0.4, removeOnCompletion: false, bounce: false)
            }

        }
        
        self.searchSection = nil
        self.takeArguments()?.selectSearchTag(.chats)
        
        self.progressDisposable.set(nil)
        self.genericView.searchView.isLoading = false

    }
    
    open override func focusSearch(animated: Bool, text: String? = nil) {
        genericView.searchView.change(state: .Focus, animated)
        if let text = text {
            genericView.searchView.setString(text)
        }
    }
   
    

    
    open override func escapeKeyAction() -> KeyHandlerResult {
        guard context.layout != .minimisize else {
            return .invoked
        }
        if genericView.searchView.state == .None {
            return genericView.searchView.changeResponder() ? .invoked : .rejected
        } else if genericView.searchView.state == .Focus && genericView.searchView.query.length > 0 {
            genericView.searchView.change(state: .None, true)
            return .invoked
        } else if let state = self.state {
            if state.peerTag != nil || state.hashtag != nil {
                self.takeArguments()?.selectSearchTag(.chats)
                return .invoked
            }
        }
        return .rejected
    }
    
    open var currentSearchTags: SearchTags? {
        if let searchSection, let state {
            if let rawValue = Int32(searchSection.sections[searchSection.selectedIndex].title()), let tag = PeerListState.SelectedSearchTag(rawValue: rawValue) {
                return tag.searchTags(state.peerTag?.id, hashtag: state.hashtag)
            } else {
                return nil
            }
        } else {
            return nil
        }
    }
    
    open func open(with entryId: UIChatListEntryId, messageId:MessageId? = nil, initialAction: ChatInitialAction? = nil, close:Bool = true, addition: Bool = false, forceAnimated: Bool = false, threadId: Int64? = nil, openAsTopics: Bool = false, fullWidthTopics: Bool = false, instantSelection: Bool = false) ->Void {
        
        let navigation = context.bindings.rootNavigation()
        let selectionStyle: ViewControllerStyle? = instantSelection ? ViewControllerStyle.none : nil

        var addition = addition
        var close = close
        if let searchTags = self.currentSearchTags {
            if searchTags.peerTag != nil && searchTags.messageTags != nil {
                addition = true
            }
            if !searchTags.isEmpty {
                close = false
            }
        }
        
        switch entryId {
        case let .chatId(type, peerId, _):
            switch type {
            case let .chatList(peerId):
                
                if openAsTopics {
                    ForumUI.open(peerId, addition: false, context: context, threadId: threadId, fullWidth: fullWidthTopics, navigationStyle: selectionStyle)
                } else {
                    if let modalAction = navigation.modalAction as? ChatListForwardAction, peerId == context.peerId {
                        _ = Sender.forwardMessages(messageIds: modalAction.messages.map{$0.id}, context: context, peerId: context.peerId, replyId: nil, threadId: nil).start()
                        _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 1.0).start()
                        modalAction.afterInvoke()
                        navigation.removeModalAction()
                    } else {
                        if mode.isSavedMessages {
                            _ = (ForumUI.openSavedMessages(peerId.toInt64(), context: context, messageId: messageId, initialAction: initialAction, navigationStyle: selectionStyle) |> take(1)).start()
                        } else {
                            if let current = navigation.controller as? ChatController<Context>, peerId == current.chatInteraction.peerId, let messageId = messageId, current.mode == .history {
                                current.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
                            } else {
                                let chatLocation: ChatLocation = .peer(peerId)
                                
                                let animated = context.layout == .single || (forceAnimated && !instantSelection)

                                AppActions.perform(.chatListNavigateToChat, self.context, (navigation, chatLocation, .init(messageId: messageId), initialAction, addition, animated, animated ? .push : ViewControllerStyle.none, instantSelection))
                                
                            }
                        }
                    }
                }
                
                if self.navigationController?.controller !== self {
                    switch entryId {
                    case .chatId(_, _, _):
                        self.navigationController?.back(animated: !instantSelection)
                    default:
                        break
                    }
                }
                
            case let .forum(threadId):
                _ = (ForumUI.openTopic(threadId, peerId: peerId, context: context, messageId: messageId, navigationStyle: selectionStyle) |> take(1)).start()
            }
        case let .groupId(groupId):
            self.navigationController?.push(ChatListController(context, modal: false, mode: .folder(groupId)), !instantSelection)
        case let .forum(peerId):
            let current = navigationController?.controller as? ChatListController<Context>
            if case .forum(peerId, _, _) = current?.mode {
                navigationController?.back(animated: !instantSelection)
            } else {
                if current?.mode.isForum == true {
                    navigationController?.back(animated: !instantSelection)
                }
                self.updateState { current in
                    var current = current
                    current.selectedTag = .chats
                    current.peerTag = nil
                    current.hashtag = nil
                    return current
                }
                self.genericView.searchView.cancelSearch()
                self.genericView.searchView.change(state: .None, !instantSelection)
                ForumUI.open(peerId, addition: false, context: context, threadId: threadId, navigationStyle: selectionStyle)
            }
        case .aiAssistant:
            AppActions.perform(.chatListOpenAIAssistant, context, !instantSelection)
        case let .aiChat(id):
            AppActions.perform(.chatListOpenAIChat, context, (id, !instantSelection))
        case let .htmlDemo(id):
            if let chat = HTMLDemoCatalog.chat(id) {
                let contents = htmlDemoContents.contents(chat: chat, accountPeerId: context.peerId, accountName: (context.myPeer as? TelegramUser)?.firstName ?? "You")
                contents.openDemoRival = { [context] in
                    _ = (context.sharedContext.activeAccountsWithInfo |> take(1) |> deliverOnMainQueue).start(next: { accounts in
                        if let account = accounts.accounts.first(where: { $0.account.id != context.account.id }) {
                            AppActions.perform(.chatListOpenDemoAccount, context, account.account.id)
                        }
                    })
                }
                contents.openExternalLink = { url in
                    ChatHistoryLink.execute(inapp: ChatHistoryLink.external(link: url, true))
                }
                navigation.push(ChatAdditionController(context: context, chatLocation: .peer(context.peerId), mode: .customChatContents(contents: contents)), !instantSelection, clearStack: true)
            }
        case .systemDeprecated, .sharedFolderUpdated, .empty, .loading, .space, .suspicious, .custom, .auction, .birthdays, .grace:
            break
        }
        if close {
            self.genericView.searchView.cancel(!instantSelection)
        }
    }
    
    open func selectionWillChange(row:Int, item:ChatListRow, byClick: Bool) -> Bool {
        return true
    }
    
    open func selectionDidChange(row:Int, item:ChatListRow, byClick:Bool, isNew:Bool) -> Void {
       
    }
    
    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
    }
    
    open func updateScrollerInset(animated: Bool) {
        self.genericView.updateScrollerInset(animated: animated)
    }

    open func customContextMenu() -> ContextMenu? {
        return nil
    }
    

    private var activeLoomSearch: SearchController<Context>? {
        guard genericView.searchView.state == .Focus, let section = searchSection,
              section.sections.indices.contains(section.selectedIndex),
              let search = section.sections[section.selectedIndex].controller as? SearchController<Context>,
              search.hasInteractiveLoomResults else { return nil }
        return search
    }

    open override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        guard isLoaded() else {
            return
        }
        genericView.contentBottomInset = insets.bottom
        searchSection?.updateContainerContentInsets(insets, transition: transition)
    }
    
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        
        if context.layout == .single && animated {
            context.globalPeerHandler.set(.single(nil))
        }
        
        context.window.set(handler: { [weak self] event in
            if let strongSelf = self, let window = strongSelf.window {
                let navigation = strongSelf.context.bindings.rootNavigation()
                if FeatureNavigationHooks.shared.isEmptyChatController(navigation.controller), strongSelf.searchSection == nil, !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.control) {
                    switch strongSelf.mode {
                    case .plain:
                        let isAlphanumeric = event.charactersIgnoringModifiers?.unicodeScalars.first.map {
                              CharacterSet.alphanumerics.contains($0)
                          } ?? false
                        if isAlphanumeric, !hasModals(window), !contextMenuOnScreen() {
                            strongSelf.genericView.searchView.change(state: .Focus, true)
                            return .invokeNext
                        }
                    default:
                        break
                    }
                }
            }
            return .rejected
        }, with: self, for: .All, priority: .supreme)
        
        context.window.set(handler: { [weak self] _ in
            if let strongSelf = self {
                return strongSelf.escapeKeyAction()
            }
            return .invokeNext
        }, with: self, for: .Escape, priority:.low)
        
        context.window.set(handler: { [weak self] _ in
            if let strongSelf = self {
                return strongSelf.returnKeyAction()
            }
            return .invokeNext
        }, with: self, for: .Return, priority:.low)
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let search = self?.activeLoomSearch {
                search.moveLoomSearchSelection(-1, wraps: true)
                return .invoked
            }
            if self?.genericView.searchView.state == .None, self?.moveListSelection?(-1, true) == true {
                return .invoked
            }
            return .invoked
        }, with: self, for: .UpArrow, priority: .medium, modifierFlags: [.option])
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let search = self?.activeLoomSearch {
                search.moveLoomSearchSelection(1, wraps: true)
                return .invoked
            }
            if self?.genericView.searchView.state == .None, self?.moveListSelection?(1, true) == true {
                return .invoked
            }
            return .invoked
        }, with: self, for: .DownArrow, priority:.medium, modifierFlags: [.option])
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let search = self?.activeLoomSearch {
                search.moveLoomSearchSelection(1, wraps: false)
                return .invoked
            }
            if self?.genericView.searchView.state == .None, self?.moveListSelection?(1, false) == true {
                return .invoked
            }
            return .invoked
        }, with: self, for: .Tab, priority: .modal, modifierFlags: [.control])
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let search = self?.activeLoomSearch {
                search.moveLoomSearchSelection(-1, wraps: false)
                return .invoked
            }
            if self?.genericView.searchView.state == .None, self?.moveListSelection?(-1, false) == true {
                return .invoked
            }
            return .invoked
        }, with: self, for: .Tab, priority: .modal, modifierFlags: [.control, .shift])
        
    }
    
    open override var fullSlideAnimation: Bool {
        return !self.mode.isForumLike || self.mode.isFullForum
    }
    
    open override func setToNextController(_ controller: ViewController, style: ViewControllerStyle) {
        switch style {
        case .push:
            swipeState = nil
            self.completeUndefiedStates(animated: style != .none)
            if controller.stake.isCustom {
                appearMode.set(.short)
            } else {
                appearMode.set(.normal)
            }
            
            if let controller = controller as? PeersListController<Context> {
                if case let .forum(peerId, _, _) = controller.mode {
                    self.updateHighlight(peerId)
                } else {
                    self.updateHighlight(context.globalLocationId?.peerId)
                }
            } else {
                self.updateHighlight(context.globalLocationId?.peerId)
            }
        default:
            break
        }
    }
    
    
    open override func setToPreviousController(_ controller: ViewController, style: ViewControllerStyle) {
        switch style {
        case .pop, .none:
            self.swipeState = nil
            self.appearMode.set(.normal)
            self.updateHighlight(context.globalLocationId?.peerId)
            if style == .pop {
                genericView.backgroundView.change(opacity: 0, animated: true)
            } else if isLoaded() {
                genericView.backgroundView.change(opacity: 0, animated: false)
            }
        default:
            break
        }
    }
    
    private func updateHighlight(_ peerId: PeerId?) -> Void {
        switch self.mode {
        case .forum, .savedMessagesChats:
            break
        default:
            self.updateState { current in
                var current = current
                current.selectedForum = peerId
                if peerId == nil {
                    current.forumPeer = nil
                }
                return current
            }
            let context = self.context
            let forumPeer: Signal<PeerListState.ForumData?, NoError>
            if let peerId = peerId {
                forumPeer = context.account.postbox.peerView(id: peerId) |> mapToSignal { view in
                    if let peer = peerViewMainPeer(view) as? TelegramChannel, TelegramUtilsHooks.shared.peerIsForum(peer) {
                        return .single(.init(peer: peer, peerView: view, online: 0))
                    } else {
                        return .single(nil)
                    }
                }
            } else {
                forumPeer = .single(nil)
            }
            self.forumPeerData.set(forumPeer)
        }
    }
    
    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        context.window.removeAllHandlers(for: self)
        switch mode {
        case .forum:
            context.globalForumId.set(nil)
        case .savedMessagesChats:
            context.globalForumId.set(nil)
        default:
            break
        }
        self.searchSection?.view._change(opacity: 0, animated: animated, completion: { [weak self] completed in
            if completed {
                self?.searchSection?.view.isHidden = true
            }
        })
    }
    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        switch mode {
        case let .forum(peerId, _, _):
            context.globalForumId.set(peerId)
        case .savedMessagesChats:
            context.globalForumId.set(context.peerId)
        default:
            break
        }
        self.searchSection?.view.isHidden = false
        self.searchSection?.view._change(opacity: 1, animated: animated)
    }
    
    open override var stake: StakeSettings {
        switch mode {
        case let .forum(_, isFull, parentIsArchive):
            if !isFull {
                return .init(keepLeft: 70, keepTop: { [weak self] in
                    guard let state = self?.state else {
                        return 0
                    }
                    var height: CGFloat = 90
                    if !state.filterData.isEmpty, state.splitState != .minimisize {
                        if !state.filterData.sidebar {
                            if !parentIsArchive {
                                height += 36
                            }
                        }
                    }
                    return height
                }, straightMove: true, keepIn: false)
            }
        case .plain:
            return .init(keepLeft: 0, keepTop: { 0}, straightMove: false, keepIn: false)
        default:
            break
        }
        return super.stake
    }
    
    public private(set) var swipeState: SwipeState?
    
    open func getSwipeProgress() -> CGFloat? {
        if let swipeState = swipeState {
            switch swipeState {
            case .swiping, .success, .start:
                return swipeState.delta / (frame.width - 70)
            default:
                return nil
            }
        }
        return nil
    }
    
    open override func updateSwipingState(_ state: SwipeState, controller: ViewController, isPrevious: Bool) -> Void {
        
        if isPrevious, controller.stake.keepLeft > 0 {
            self.genericView.updateSwipingState(state, controller: controller)
            self.swipeState = state
            

            if let progress = getSwipeProgress() {
                genericView.backgroundView.layer?.opacity = Float(1 - progress)
            }
        }
    }
    
    private var storyInterfaceState: StoryListChatListRowItem.InterfaceState {
        if self.state?.hasStories == false {
            return .empty
        }
        return self.storyReveal.interfaceState
    }

    private let storyReveal = StoryRevealModel()

    var storyRevealBody: StoryRevealBody? {
        didSet { self.storyRevealDriver.table = storyRevealBody }
    }

    private var hasStorySpace: Bool {
        return storyRevealBody?.hasStorySpace ?? false
    }

    private func scrollStoryRevealToTop() {
        storyRevealBody?.revealScroll(to: 0)
    }

    func storyRevealDidEndLiveScroll() {
        self.storyRevealDriver.finishIfPartial()
    }

    private lazy var storyRevealDriver: StoryRevealDriver = {
        let driver = StoryRevealDriver(table: self.storyRevealBody, model: self.storyReveal)
        driver.didChange = { [weak self] previous, tracking in
            self?.storyRevealDidChange(from: previous, tracking: tracking)
        }
        return driver
    }()

    private var storyRevealAllowed: Bool {
        return self.state?.hasStories == true && self.canStoryOverscroll && self.searchSection == nil
    }

    private func storyRevealDidChange(from previous: CGFloat, tracking: Bool) {
        if tracking, self.storyReveal.fraction >= 1, previous < 1 {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .drawCompleted)
        }
        #if DEBUG
        let started = CACurrentMediaTime()
        #endif
        self.relayoutStoryReveal()
        #if DEBUG
        if StoryRevealLabRegistry.isRecording {
            StoryRevealLabRegistry.layoutMs.append((CACurrentMediaTime() - started) * 1000)
        }
        #endif
    }

    private func relayoutStoryReveal() {
        guard let storyRevealBody, storyRevealBody.hasStorySpace else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.genericView.updateLayout(frame.size, transition: .immediate)
        CATransaction.commit()
    }

    private func setStoriesRevealed(_ revealed: Bool, animated: Bool) {
        self.storyRevealDriver.setRevealed(revealed, animated: animated)
    }
    
    open var canStoryOverscroll: Bool {
        if self.state?.splitState == .minimisize {
            return false
        }
        if state?.forumPeer != nil {
            return false
        }
        if state?.appear == .short {
            return false
        }
        return true
    }
    
    func processScroll() {
        guard self.storyRevealAllowed else {
            return
        }
        self.storyRevealDriver.tableDidScroll()
    }

    open func processScroll(_ event: NSEvent) -> Bool {
        #if DEBUG
        let started = CACurrentMediaTime()
        defer {
            if StoryRevealLabRegistry.isRecording {
                StoryRevealLabRegistry.eventMs.append((CACurrentMediaTime() - started) * 1000)
            }
        }
        #endif
        let allowed = self.storyRevealAllowed
        self.storyRevealDriver.setEnabled(allowed)
        guard allowed else {
            return false
        }
        let input = StoryRevealModel.input(event, time: StoryRevealDriver.eventTime(event, now: CACurrentMediaTime()))
        let consumed = self.storyRevealDriver.handle(input)
        #if DEBUG
        StoryRevealLabRegistry.record(input, consumed: consumed)
        #endif
        return consumed
    }
    
    open func toggleStoriesState() {
        
        if case let .forum(peerId, _, _) = self.mode {
            AppActions.perform(.chatListPushPeerInfo, context, (context.bindings.rootNavigation(), peerId))
            return
        }
        
        if searchSection != nil {
            return
        }
        
        guard self.hasStorySpace, storyInterfaceState != .empty else {
            return
        }
        let target = self.storyReveal.spring?.target ?? (self.storyReveal.glide != nil ? 0 : nil)
        let opening = target.map { $0 < 1 } ?? (self.storyReveal.fraction < 1)
        self.scrollStoryRevealToTop()
        self.setStoriesRevealed(opening, animated: true)
    }
    
    @discardableResult open func revealStoriesState() -> Bool {
        guard self.hasStorySpace, storyInterfaceState != .empty else {
            return false
        }
        if self.storyInterfaceState != .revealed {
            self.genericView.searchView.cancel(true)
            self.scrollStoryRevealToTop()
            self.setStoriesRevealed(true, animated: true)
            return true
        }
        return false
    }
    
    open func completeUndefiedStates(animated: Bool) {
        guard self.hasStorySpace, storyInterfaceState != .empty else {
            return
        }
        if self.storyReveal.fraction > 0 || self.storyReveal.isAnimating {
            if (self.storyRevealBody?.revealOffset ?? 0) <= StoryRevealModel.topTolerance {
                self.scrollStoryRevealToTop()
            }
            self.setStoriesRevealed(false, animated: animated)
        }
    }

    open override var backdorColor: NSColor {
        return .clear
    }
        
}

#if DEBUG
struct StoryRevealLabListGeometry {
    var offset: CGFloat
    var visualOffset: CGFloat
    var horizontalOffset: CGFloat
    var spaceHeight: CGFloat
    var firstRowTop: CGFloat?
    var archiveAvatarError: CGFloat? = nil
}

struct StoryRevealLabSnapshot {
    var progress: CGFloat
    var interface: String
    var animating: Bool
    var tracking: Bool
    var tableOffset: CGFloat
    var tableOffsetVisual: CGFloat
    var navigationHeight: CGFloat
    var spaceRowHeight: CGFloat
    var searchBottomVisual: CGFloat
    var firstRowTopVisual: CGFloat?
    var stripOffsetVisual: CGFloat?
    var stripRect: CGRect?
    var driver: String = ""
    var tableOffsetX: CGFloat = 0
    var archiveAvatarError: CGFloat? = nil
    var focusedStoryAvatar: CGRect? = nil
}

protocol StoryRevealLabProbing: AnyObject {
    var storyLabWindow: Window? { get }
    var storyLabHasStories: Bool { get }
    func storyLabSnapshot() -> StoryRevealLabSnapshot
    func storyLabListPoint() -> NSPoint
    func storyLabStripPoint() -> NSPoint?
    func storyLabReset(revealed: Bool)
    func storyLabScrollList(to offset: CGFloat)
}

final class StoryRevealLabRegistry {
    static weak var target: StoryRevealLabProbing?
    static var routing: [String: Int] = [:]
    static var layoutMs: [Double] = []
    static var eventMs: [Double] = []
    static var isRecording: Bool = false

    static func record(_ input: StoryRevealInput, consumed: Bool) {
        let kind = input.momentum != .none ? "momentum.\(input.momentum)" : "\(input.phase)"
        self.routing["\(kind).\(consumed ? "consumed" : "passThrough")", default: 0] += 1
    }
}

extension PeerListContainerView {
    var storyLabStoriesView: ChatListStoriesStrip? {
        return self.storiesStrip
    }
}

extension PeersListController: StoryRevealLabProbing {
    var storyLabWindow: Window? {
        return self.window
    }

    var storyLabHasStories: Bool {
        return self.state?.hasStories == true && self.storyInterfaceState != .empty
    }

    func storyLabSnapshot() -> StoryRevealLabSnapshot {
        let list = (self.storyRevealBody as? ChatListLoomBody)?.storyLabListGeometry() ?? StoryRevealLabListGeometry(offset: 0, visualOffset: 0, horizontalOffset: 0, spaceHeight: 0, firstRowTop: nil)
        let interface = self.storyInterfaceState
        let search = self.genericView.searchView
        let searchLayer = search.layer?.presentation() ?? search.layer
        let searchBottom = searchLayer?.frame.maxY ?? search.frame.maxY
        let strip = self.genericView.storyLabStoriesView
        let stripRect = strip.map { $0.view.convert($0.view.bounds, to: nil) }
        let state: String
        switch interface {
        case .revealed:
            state = "revealed"
        case .concealed:
            state = "concealed"
        case .empty:
            state = "empty"
        case .progress:
            state = "progress"
        }
        var snapshot = StoryRevealLabSnapshot(progress: interface.progress, interface: state, animating: self.storyReveal.isAnimating, tracking: self.storyReveal.isTracking, tableOffset: list.offset, tableOffsetVisual: list.visualOffset, navigationHeight: self.genericView.navigationHeight, spaceRowHeight: list.spaceHeight, searchBottomVisual: searchBottom, firstRowTopVisual: list.firstRowTop, stripOffsetVisual: strip?.debugHorizontalOffset, stripRect: stripRect)
        snapshot.tableOffsetX = list.horizontalOffset
        snapshot.archiveAvatarError = list.archiveAvatarError
        snapshot.focusedStoryAvatar = strip?.debugFocusedAvatarRect(in: self.genericView)
        snapshot.driver = "ticking=\(self.storyRevealDriver.isTicking) ticks=\(self.storyRevealDriver.ticks) spring=\(String(describing: self.storyReveal.spring)) glide=\(self.storyReveal.glide != nil)"
        return snapshot
    }

    func storyLabListPoint() -> NSPoint {
        let list = self.genericView.listOverlay ?? self.genericView
        let rect = list.convert(list.bounds, to: nil)
        return NSMakePoint(rect.midX, rect.minY + rect.height * 0.3)
    }

    func storyLabStripPoint() -> NSPoint? {
        guard let strip = self.genericView.storyLabStoriesView?.view, strip.window != nil, strip.frame.height > 0 else {
            return nil
        }
        let rect = strip.convert(strip.bounds, to: nil)
        return NSMakePoint(rect.midX, rect.midY)
    }

    func storyLabReset(revealed: Bool) {
        self.scrollStoryRevealToTop()
        self.genericView.storyLabStoriesView?.debugResetHorizontalOffset()
        self.setStoriesRevealed(revealed, animated: false)
        self.relayoutStoryReveal()
    }

    func storyLabScrollList(to offset: CGFloat) {
        self.storyRevealBody?.revealScroll(to: offset)
    }
}
#endif

