import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InputView
import AvatarUI
import ChatUI
import EntertainmentUI
import GeneralRows
import InputDataUI
import InputTextView
import Localization
import SelectPeersUI
import ShortPeerRow
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import AppAnalytics
import AlertsUI
import HiddenChats

private final class StoryPreviewHeaderItem : GeneralRowItem {
    fileprivate let context: any AccountContextProtocol
    fileprivate let presentation: TelegramPresentationTheme
    fileprivate let peer: EnginePeer
    fileprivate let nameLayout: TextViewLayout
    init(_ initialSize: NSSize, stableId: AnyHashable, viewType: GeneralViewType, presentation: TelegramPresentationTheme, context: any AccountContextProtocol, peer: EnginePeer) {
        self.context = context
        self.presentation = presentation
        self.peer = peer
        self.nameLayout = .init(.initialize(string: peer._asPeer().displayTitle, color: presentation.colors.listGrayText, font: .normal(.text)))
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }
    
    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        self.nameLayout.measure(width: blockWidth - viewType.innerInset.left - viewType.innerInset.right - 35)
        return true
    }
    
    override func viewClass() -> AnyClass {
        return StoryPreviewHeaderView.self
    }
    
    override var height: CGFloat {
        return 20 + 4
    }

    override var accessibilityLabel: String? {
        return strings().voiceOverChatForwardedFrom(peer._asPeer().displayTitle)
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }
}

private final class StoryPreviewHeaderView : TableRowView {
    private let avatar = AvatarControl(font: .avatar(5))
    private let nameView = TextView()
    private let imageView = ImageView()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        avatar.setFrameSize(NSMakeSize(16, 16))
        addSubview(avatar)
        addSubview(nameView)
        addSubview(imageView)
        nameView.userInteractionEnabled = false
        nameView.isSelectable = false
        nameView.isAccessibilityDecorative = true
        imageView.isAccessibilityDecorative = true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override var backdorColor: NSColor {
        return .clear
    }
    
    override func layout() {
        super.layout()
        guard let item = item as? GeneralRowItem else {
            return
        }
        imageView.setFrameOrigin(NSMakePoint(item.inset.left + item.viewType.innerInset.left, 0))
        avatar.setFrameOrigin(NSMakePoint(imageView.frame.maxX + 4, 0))
        nameView.setFrameOrigin(NSMakePoint(avatar.frame.maxX + 5, 0))
    }
    
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? StoryPreviewHeaderItem else {
            return
        }
        
        imageView.image = item.presentation.icons.story_repost_from_white
        imageView.sizeToFit()
        
        nameView.update(item.nameLayout)
        avatar.setPeer(account: item.context.account, peer: item.peer._asPeer())
        
        needsLayout = true
    }
}

private final class StoryPreviewRowItem : GeneralRowItem {
    fileprivate let story: StoryContentItem?
    fileprivate let context: any AccountContextProtocol
    fileprivate let presentation: TelegramPresentationTheme
    fileprivate let interactions: TextView_Interactions
    fileprivate let state: Updated_ChatTextInputState
    fileprivate let updateState:(Updated_ChatTextInputState)->Void
    fileprivate let showEmojis:(Control)->Void
    init(_ initialSize: NSSize, stableId: AnyHashable, viewType: GeneralViewType, presentation: TelegramPresentationTheme, context: any AccountContextProtocol, story: StoryContentItem? = nil, interactions: TextView_Interactions, state: Updated_ChatTextInputState, updateState:@escaping(Updated_ChatTextInputState)->Void, showEmojis:@escaping(Control)->Void) {
        self.story = story
        self.context = context
        self.presentation = presentation
        self.interactions = interactions
        self.state = state
        self.updateState = updateState
        self.showEmojis = showEmojis
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }
    
    override func viewClass() -> AnyClass {
        return StoryPreviewRowView.self
    }
    
    override var height: CGFloat {
        return 100
    }

    override var accessibilityLabel: String? {
        return strings().voiceOverCommonStory
    }
}

private final class StoryPreviewRowView : GeneralContainableRowView {
    let inputView: UITextView = UITextView(frame: NSMakeRect(0, 0, 100, 50))
    private var storyView: StoryLayoutView?
    
    private let emojiButton = ImageButton()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(inputView)
        addSubview(emojiButton)
        emojiButton.setAccessibilityLabel(strings().voiceOverCommonEmoji)
        inputView.placeholder = strings().previewSenderCaptionPlaceholder
    }
    
    private func inputDidUpdateLayout(animated: Bool) {
        self.updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)

    }
    
    private func set(_ state: Updated_ChatTextInputState) {
        guard let item = item as? StoryPreviewRowItem else {
            return
        }
        
        item.updateState(state)
        
    }
    
    override var backdorColor: NSColor {
        guard let item = item as? StoryPreviewRowItem else {
            return super.backdorColor
        }
        return item.presentation.colors.background
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? StoryPreviewRowItem else {
            return
        }
        inputView.inputTheme = item.presentation.inputTheme
        

        inputView.context = item.context
        
        item.interactions.min_height = 16
        item.interactions.max_height = 90
        
        emojiButton.set(image: item.presentation.icons.chatEntertainment, for: .Normal)
        emojiButton.sizeToFit()
        emojiButton.autohighlight = false
        emojiButton.scaleOnClick = true
        emojiButton.removeAllHandlers()
        emojiButton.set(handler: { [weak item] control in
            item?.showEmojis(control)
        }, for: .Click)


        self.inputView.set(item.interactions.presentation.textInputState())

        self.inputView.interactions = item.interactions
        
        item.interactions.inputDidUpdate = { [weak self] state in
            guard let `self` = self else {
                return
            }
            self.set(state)
            self.inputDidUpdateLayout(animated: true)
        }
 
        if self.storyView == nil, let story = item.story, let peerId = story.peerId {
            let storyView = StoryLayoutView.makeView(for: story.storyItem, isHighQuality: item.context.sharedContext.baseSettings.highQualityStories && item.context.isPremium, peerId: peerId, peer: story.peer?._asPeer(), context: item.context, frame: NSMakeRect(0, 0, 100, 100), arguments: nil)
            storyView.layer?.cornerRadius = 0
            addSubview(storyView)
            self.storyView = storyView
        }
        
        window?.makeFirstResponder(inputView.inputView)
        
    }
    
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }
    
    override var firstResponder: NSResponder? {
        return inputView.inputView
    }
    
    var textWidth: CGFloat {
        guard let item = item as? StoryPreviewRowItem else {
            return frame.width
        }
        return item.blockWidth - 100 - (item.viewType.innerInset.left - 5) - 20
    }
    
    func textViewSize() -> (NSSize, CGFloat) {
        return inputTextViewSize(inputView, width: textWidth)
    }
    
    
    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        
        guard let item = item as? StoryPreviewRowItem else {
            return
        }
        
        let (textSize, textHeight) = textViewSize()
                
        transition.updateFrame(view: inputView, frame: CGRect(origin: CGPoint(x: item.viewType.innerInset.left - 5 + 100, y: 5), size: textSize))
        inputView.updateLayout(size: textSize, textHeight: textHeight, transition: transition)
        
        transition.updateFrame(view: emojiButton, frame: CGRect(origin: CGPoint(x: containerView.frame.width - emojiButton.frame.width - 5, y: containerView.frame.height - emojiButton.frame.height - 5), size: emojiButton.frame.size))
    }
    
}

private final class Arguments {
    let context: any AccountContextProtocol
    let presentation: TelegramPresentationTheme
    let reason: StoryPrivacyReason
    let interactions: TextView_Interactions
    let togleCategory:(EngineStoryPrivacy.Base)->Void
    let toggleOption:(OptionId)->Void
    var toggleAlbum: ((Int64) -> Void)?
    let selectUsers:(EngineStoryPrivacy.Base)->Void
    let reveal:()->Void
    let updateState:(Updated_ChatTextInputState)->Void
    let showSendAs:()->Void
    let updateBlockList:()->Void
    let showEmojis:(Control)->Void
    init(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason, interactions: TextView_Interactions, togleCategory:@escaping(EngineStoryPrivacy.Base)->Void, toggleOption:@escaping(OptionId)->Void, selectUsers:@escaping(EngineStoryPrivacy.Base)->Void, reveal:@escaping()->Void, updateState:@escaping(Updated_ChatTextInputState)->Void, showSendAs:@escaping()->Void, updateBlockList:@escaping()->Void, showEmojis:@escaping(Control)->Void) {
        self.context = context
        self.presentation = presentation
        self.reason = reason
        self.interactions = interactions
        self.togleCategory = togleCategory
        self.toggleOption = toggleOption
        self.selectUsers = selectUsers
        self.reveal = reveal
        self.updateState = updateState
        self.showSendAs = showSendAs
        self.updateBlockList = updateBlockList
        self.showEmojis = showEmojis
    }
}

private enum OptionId: Int, Hashable {
    case screenshot = 0
    case pin = 1
}


private struct State : Equatable {
    var privacy: StoryPosterResultPrivacy
    var periodHours = 24
    var albums: [StoryListContextState.Folder] = []
    var selectedAlbums: Set<Int64> = []
    var initited: Bool = false
    var privacyLoaded = false
    var peers: [EnginePeer.Id : EnginePeer] = [:]
    var sendAsPeers: [SendAsPeer] = []
    var blockedPeers:[RenderedPeer] = []
    var reveal: Bool = false
    var textState:Updated_ChatTextInputState = .init(inputText: .init())
    var friends: [EnginePeer] = []
    var hiddenFriendIds: [EnginePeer.Id] = []
    var hiddenPeerIds: Set<EnginePeer.Id> = []
    
    func find(_ category: EngineStoryPrivacy.Base) -> EngineStoryPrivacy {
        switch category {
        case .everyone:
            return privacy.privacyEveryone
        case .contacts:
            return privacy.privacyContacts
        case .closeFriends:
            return privacy.privacyFriends
        case .nobody:
            return privacy.privacyNobody
        }
    }
    
    func text(for category: EngineStoryPrivacy.Base) -> String {
        let privacy = find(category)
        let includePeers = privacy.additionallyIncludePeers.filter { !self.hiddenPeerIds.contains($0) }
        let peersText = includePeers.compactMap { self.peers[$0] }.map { $0._asPeer().compactDisplayTitle }.joined(separator: ", ")

        switch category {
        case .everyone, .contacts:
            if includePeers.isEmpty {
                return strings().storyPrivacyExcludePeople
            } else {
                return strings().storyPrivacyExceptPeople(peersText)
            }
        case .closeFriends:
            if friends.isEmpty {
                return strings().storyPrivacyEditList
            } else {
                if friends.count > 2 {
                    return strings().storyPrivacyPeopleListOther(friends.count)
                } else {
                    return friends.map { $0._asPeer().compactDisplayTitle }.joined(separator: ", ")
                }
            }
        case .nobody:
            if privacy.additionallyIncludePeers.isEmpty {
                return strings().storyPrivacyChoose
            } else {
                return peersText
            }
        }
    }
    
    var sendAsPeerId: PeerId? {
        if let peerId = privacy.sendAsPeerId {
            let found = sendAsPeers.first(where: { $0.peer.id == peerId }) != nil
            if found {
                return peerId
            }
        }
        return nil
    }
}

private let _id_header = InputDataIdentifier("_id_header")
private let _id_preview = InputDataIdentifier("_id_preview")
private let _id_preview_header = InputDataIdentifier("_id_preview_header")

private let _id_show_settings = InputDataIdentifier("_id_show_settings")

private let _id_privacy_everyone = InputDataIdentifier("_id_privacy_everyone")
private let _id_privacy_my_contacts = InputDataIdentifier("_id_privacy_my_contacts")
private let _id_privacy_close_friends = InputDataIdentifier("_id_privacy_close_friends")
private let _id_privacy_select_users = InputDataIdentifier("_id_privacy_select_users")
private let storyAudienceIcons: [String: CGImage] = Dictionary(uniqueKeysWithValues:
    ["Everyone", "Contacts", "CloseFriends", "SelectedUsers"].compactMap { name in
        NSImage(named: "Icon_StoryEditorPrivacy" + name).map { (name, $0.precomposed(flipVertical: true, zoom: 30.0 / 36.0)) }
    }
)

private let _id_privacy_allow_screenshot = InputDataIdentifier("_id_privacy_allow_screenshot")
private let _id_albums = InputDataIdentifier("_id_albums")
private let _id_privacy_post_to_profile = InputDataIdentifier("_id_privacy_post_to_profile")


private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries:[InputDataEntry] = []
    
    var sectionId:Int32 = 0
    var index: Int32 = 0
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    
    let presentation = arguments.presentation
    let rowTheme = GeneralRowItem.Theme.initialize(presentation)
    let isCreating: Bool
    if case .create = arguments.reason {
        isCreating = true
    } else {
        isCreating = false
    }
    
    
    switch arguments.reason {
    case .share(let storyContentItem):
        if let peer = storyContentItem.peer {
            entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_preview_header, equatable: .init(state), comparable: nil, item: { initialSize, stableId in
                return StoryPreviewHeaderItem(initialSize, stableId: stableId, viewType: .textTopItem, presentation: presentation, context: arguments.context, peer: peer)
            }))
        }
        
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_preview, equatable: .init(state), comparable: nil, item: { initialSize, stableId in
            return StoryPreviewRowItem(initialSize, stableId: stableId, viewType: .singleItem, presentation: presentation, context: arguments.context, story: storyContentItem, interactions: arguments.interactions, state: state.textState, updateState: arguments.updateState, showEmojis: arguments.showEmojis)
        }))
        
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
    case let .upload(media, peer):
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_preview_header, equatable: .init(state), comparable: nil, item: { initialSize, stableId in
            return StoryPreviewHeaderItem(initialSize, stableId: stableId, viewType: .textTopItem, presentation: presentation, context: arguments.context, peer: peer)
        }))
        
        let storyContentItem = StoryContentItem(position: nil, dayCounters: nil, peer: peer, storyItem: .init(id: 0, timestamp: 0, expirationTimestamp: 0, media: .init(media), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: false, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: []), entityFiles: [:], itemPeer: nil)
        
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_preview, equatable: .init(state), comparable: nil, item: { initialSize, stableId in
            return StoryPreviewRowItem(initialSize, stableId: stableId, viewType: .singleItem, presentation: presentation, context: arguments.context, story: storyContentItem, interactions: arguments.interactions, state: state.textState, updateState: arguments.updateState, showEmojis: arguments.showEmojis)
        }))
        
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
    case .create, .settings:
        break
    }

    switch arguments.reason {
    case .share, .upload, .create:
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().storyPrivacyPostStoryAs), data: .init(color: presentation.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let sendAs = state.privacy.sendAsPeerId ?? arguments.context.peerId
        
        let sendAsPeer = state.sendAsPeers.first(where: { $0.peer.id == sendAs })?.peer._asPeer() ?? state.peers[arguments.context.peerId]?._asPeer()
        if let peer = sendAsPeer {
            entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: .init(state), comparable: nil, item: { initialSize, stableId in
                return ShortPeerRowItem(initialSize, peer: peer, account: arguments.context.account, context: arguments.context, stableId: stableId, titleStyle: ControlStyle(font: .medium(.title), foregroundColor: presentation.colors.text, highlightColor: .white), statusStyle: ControlStyle(font: .normal(.text), foregroundColor: presentation.colors.grayText), status: strings().storyPrivacyPersonalAccount, inset: NSEdgeInsets(left: 20, right: 20), generalType: .next, viewType: .singleItem, action: arguments.showSendAs, customTheme: rowTheme)
            }))
            
            entries.append(.sectionId(sectionId, type: .normal))
            sectionId += 1
        }
    case .settings:
        break
    }
    
    if state.reveal {

        if state.sendAsPeerId == arguments.context.peerId || state.sendAsPeerId == nil {
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().storyPrivacyWhoCanViewStory), data: .init(color: presentation.colors.listGrayText, viewType: .textTopItem)))
            index += 1
            
            let categories: [(EngineStoryPrivacy.Base, InputDataIdentifier, String, String)] = [
                (.everyone, _id_privacy_everyone, strings().storyPrivacyEveryone, "Everyone"),
                (.contacts, _id_privacy_my_contacts, strings().storyPrivacyContacts, "Contacts"),
                (.closeFriends, _id_privacy_close_friends, strings().storyPrivacyCloseFriends, "CloseFriends"),
                (.nobody, _id_privacy_select_users, strings().storyPrivacySelectUsers, "SelectedUsers"),
            ]
            for (offset, category) in categories.enumerated() {
                let (base, id, title, icon) = category
                let description = state.text(for: base)
                let viewType = bestGeneralViewType(categories, for: offset)
                let nameAttributed: NSAttributedString? = isCreating
                    ? .initialize(string: title, color: presentation.colors.text, font: .medium(.title))
                    : nil
                entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: id, data: .init(
                    name: title, color: presentation.colors.text, icon: isCreating ? storyAudienceIcons[icon] : nil,
                    type: .selectableLeft(state.privacy.selectedPrivacy == base),
                    viewType: isCreating ? viewType.withUpdatedInsets(NSEdgeInsetsMake(8, 14, 8, 14)) : viewType,
                    description: isCreating ? description + " ›" : description, descTextColor: presentation.colors.accent,
                    action: { arguments.togleCategory(base) }, descClick: { arguments.selectUsers(base) },
                    theme: rowTheme, nameAttributed: nameAttributed
                )))
                index += 1
            }

            let grayListText: String
            if state.blockedPeers.isEmpty {
                grayListText = strings().storyPrivacyGrayListPart1
            } else {
                grayListText = strings().storyPrivacyGrayListPersonOther(state.blockedPeers.count)
            }

            entries.append(.desc(sectionId: sectionId, index: index, text: .markdown(strings().storyPrivacyGrayListMain(grayListText), linkHandler: { link in
                arguments.updateBlockList()
            }), data: .init(color: presentation.colors.listGrayText, viewType: .textBottomItem, linkColor: presentation.colors.link)))
            index += 1

        }
       
       
        
        switch arguments.reason {
        case .share, .upload, .create:
            entries.append(.sectionId(sectionId, type: .normal))
            sectionId += 1
            
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_privacy_allow_screenshot, data: .init(name: strings().storyPrivacyAllowScreenshot, color: presentation.colors.text, type: .switchable(!state.privacy.isForwardingDisabled), viewType: .firstItem, action: {
                arguments.toggleOption(.screenshot)
            }, theme: rowTheme)))
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_privacy_post_to_profile, data: .init(name: strings().storyPrivacyPostToMyProfile, color: presentation.colors.text, type: .switchable(state.privacy.pin), viewType: .lastItem, action: {
                arguments.toggleOption(.pin)
            }, theme: rowTheme)))

            if isCreating {
                let profileInfo = state.periodHours == 24 ? strings().storyPrivacyBasicInfo
                    : strings().storyPrivacyModalControllerKeepOnProfile(strings().timerHoursOther(state.periodHours))
                index += 1
                entries.append(.desc(sectionId: sectionId, index: index, text: .plain(profileInfo), data: .init(color: presentation.colors.listGrayText, viewType: .textBottomItem)))
                if state.privacy.pin, !state.albums.isEmpty {
                    entries.append(.sectionId(sectionId, type: .normal))
                    sectionId += 1
                    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().storyMediaAlbumContextMenuAddToAlbum), data: .init(color: presentation.colors.listGrayText, viewType: .textTopItem)))
                    index += 1
                    for (albumIndex, album) in state.albums.enumerated() {
                        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: InputDataIdentifier("\(_id_albums)_\(album.id)"), data: .init(name: album.title, color: presentation.colors.text, type: .selectableLeft(state.selectedAlbums.contains(album.id)), viewType: bestGeneralViewType(state.albums, for: albumIndex), action: {
                            arguments.toggleAlbum?(album.id)
                        }, theme: rowTheme)))
                        index += 1
                    }
                }
            } else {
                entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().storyPrivacyBasicInfo), data: .init(color: presentation.colors.listGrayText, viewType: .textBottomItem)))
            }
            index += 1
        case .settings:
            break
        }
        
    } else {
        
        let privacyText: String
        let current = state.find(state.privacy.selectedPrivacy)
        switch state.privacy.selectedPrivacy {
        case .closeFriends:
            privacyText = strings().storyPrivacyCloseFriends
        case .contacts:
            privacyText = strings().storyPrivacyContacts
        case .everyone:
            privacyText = strings().storyPrivacyEveryone
        case .nobody:
            let includePeers = current.additionallyIncludePeers.filter { !state.hiddenPeerIds.contains($0) }
            if includePeers.isEmpty {
                privacyText = ""
            } else {
                if includePeers.count > 3 {
                    privacyText = strings().storyPrivacyPeopleListOther(includePeers.count)
                } else {
                    privacyText = includePeers.compactMap { state.peers[$0] }.map { $0._asPeer().compactDisplayTitle }.joined(separator: ", ")
                }
            }
        }
        
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_show_settings, data: .init(name: strings().storyPrivacyRevealTitle, color: presentation.colors.text, type: .nextContext(privacyText), viewType: .singleItem, action: arguments.reveal, theme: rowTheme)))
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().storyPrivacyRevealInfo), data: .init(color: presentation.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

    }
    
   
    // entries
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    
    return entries
}

public enum StoryPrivacyReason {
    case share(StoryContentItem)
    case upload(Media, EnginePeer)
    case create(StoryCreationSubmission)
    case settings(StoryContentItem)
}

private func storyPrivacyBlockedPeerIds(_ context: BlockedPeersContext) -> Signal<[PeerId]?, NoError> {
    return context.state
    |> deliverOnMainQueue
    |> filter { state in
        if !state.isLoadingMore, state.canLoadMore {
            context.loadMore()
        }
        return !state.isLoadingMore && !state.canLoadMore
    }
    |> take(1)
    |> map { state -> [PeerId]? in
        guard state.totalCount == state.peers.count else { return nil }
        return state.peers.map { $0.peerId }
    }
}

public func StoryPrivacyModalController<Context: AccountContextProtocol>(context: Context, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason, text: String? = nil, initialCaption: Updated_ChatTextInputState? = nil, initialPeriodHours: Int = 24, onPosted: (() -> Void)? = nil, onClosed: (() -> Void)? = nil) -> InputDataModalController {

    let actionsDisposable = DisposableSet()
    
    var close:(()->Void)? = nil
    var getController:(()->InputDataController?)? = nil
    
    var window: Window {
        get {
            return bestWindow(context, getController?())
        }
    }
    
    let reveal: Bool
    var initialPrivacy: StoryPosterResultPrivacy = .init(sendAsPeerId: context.peerId, privacyEveryone: .init(base: .everyone, additionallyIncludePeers: []), privacyContacts: .init(base: .contacts, additionallyIncludePeers: []), privacyFriends: .init(base: .closeFriends, additionallyIncludePeers: []), privacyNobody: .init(base: .nobody, additionallyIncludePeers: []), selectedPrivacy: .everyone, isForwardingDisabled: false, pin: true)
    
    switch reason {
    case let  .settings(item):
        reveal = true
        if let privacy = item.storyItem.privacy {
            initialPrivacy.selectedPrivacy = privacy.base
        }
    case .share:
        reveal = false
    case .upload:
        reveal = false
    case .create:
        reveal = true
    }
    
    let textInput: Updated_ChatTextInputState
    if let initialCaption {
        textInput = initialCaption
    } else if let text {
        textInput = .init(inputText: .initialize(string: text))
    } else {
        textInput = .init()
    }

    let initialState = State(privacy: initialPrivacy, periodHours: initialPeriodHours, reveal: reveal, textState: textInput)
    var captionLimit = Int(EngineConfiguration.UserLimits.defaultValue.maxStoryCaptionLength)
    if case .create = reason {
        actionsDisposable.add((context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: context.isPremium))
        |> deliverOnMainQueue).start(next: { limits in
            captionLimit = Int(limits.maxStoryCaptionLength)
        }))
    }
    
    let statePromise = ValuePromise<State>(ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify (f))
    }
        
    
    let initialPrivacySignal = storyPosterState(engine: context.engine) |> take(1) |> deliverOnMainQueue
    actionsDisposable.add(initialPrivacySignal.start(next: { value in
        updateState { current in
            var current = current
            var privacy = value?.privacy ?? current.privacy
            if case let .settings(story) = reason {
                privacy.sendAsPeerId = nil
                if let storyPrivacy = story.storyItem.privacy {
                    privacy.selectedPrivacy = storyPrivacy.base
                    switch storyPrivacy.base {
                    case .everyone:
                        privacy.privacyEveryone = storyPrivacy
                    case .contacts:
                        privacy.privacyContacts = storyPrivacy
                    case .closeFriends:
                        privacy.privacyFriends = storyPrivacy
                    case .nobody:
                        privacy.privacyNobody = storyPrivacy
                    }
                }
            }
            current.privacy = privacy
            current.privacyLoaded = true
            return current
        }
    }))

    var peerIds: [EnginePeer.Id] = []
    var peerGeneration: UInt64 = 0
    var lastSavedPrivacy: StoryPosterResultPrivacy?
    let peerDisposable = MetaDisposable()
    let blockListDisposable = MetaDisposable()
    let submissionDisposable = MetaDisposable()
    let audienceDisposable = MetaDisposable()
    var submissionId: UUID?
    var submissionCommitted = false
    var audienceOperationId: UUID?
    var blockListOperationId: UUID?
    actionsDisposable.add(peerDisposable)
    actionsDisposable.add(blockListDisposable)
    actionsDisposable.add(submissionDisposable)
    actionsDisposable.add(audienceDisposable)

    if case .create = reason {
        let albumDisposable = MetaDisposable()
        actionsDisposable.add(albumDisposable)
        let postingPeer = statePromise.get()
        |> filter { $0.initited && $0.privacyLoaded }
        |> map { $0.sendAsPeerId ?? context.peerId }
        |> distinctUntilChanged
        |> deliverOnMainQueue
        actionsDisposable.add(postingPeer.start(next: { peerId in
            updateState { current in
                var current = current
                current.albums = []
                current.selectedAlbums = []
                return current
            }
            let list = PeerStoryListContext(account: context.account, peerId: peerId, isArchived: false, folderId: nil)
            albumDisposable.set((list.state |> deliverOnMainQueue).start(next: { state in
                _ = list
                updateState { current in
                    guard (current.sendAsPeerId ?? context.peerId) == peerId else { return current }
                    var current = current
                    current.albums = state.availableFolders
                    current.selectedAlbums.formIntersection(state.availableFolders.map(\.id))
                    return current
                }
            }))
        }))
    }

    let selectPeers: (EngineStoryPrivacy)->Void = { privacy in
        guard stateValue.with({ $0.privacyLoaded && $0.initited }), !submissionCommitted, submissionId == nil, blockListOperationId == nil, audienceOperationId == nil else { return }
        let operationId = UUID()
        audienceOperationId = operationId
        let finish = {
            if audienceOperationId == operationId { audienceOperationId = nil }
        }
        let requestDisposable = MetaDisposable()
        audienceDisposable.set(requestDisposable)
        let title: String
        switch privacy.base {
        case .closeFriends:
            title = strings().storyPrivacySelectTitleCloseFriends
        case .contacts:
            title = strings().storyPrivacySelectTitleContacts
        case .everyone:
            title = strings().storyPrivacySelectTitleContacts
        case .nobody:
            title = strings().storyPrivacySelectTitleNobody
        }
        
        let selectedPeerIds:[EnginePeer.Id]
        let keptHiddenPeerIds: [EnginePeer.Id]
        switch privacy.base {
        case .closeFriends:
            selectedPeerIds = stateValue.with { $0.friends.map { $0.id } }
            keptHiddenPeerIds = stateValue.with { $0.hiddenFriendIds }
        default:
            let hiddenPeerIds = stateValue.with { $0.hiddenPeerIds }
            selectedPeerIds = privacy.additionallyIncludePeers.filter { !hiddenPeerIds.contains($0) }
            keptHiddenPeerIds = privacy.additionallyIncludePeers.filter { hiddenPeerIds.contains($0) }
        }
        
        let behaviour = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], customTheme: { GeneralRowItem.Theme.initialize(presentation) })
        let operation = selectModalPeers(window: window, context: context, title: title, behavior: behaviour, selectedPeerIds: Set(selectedPeerIds))
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { pickedPeerIds -> Signal<Never, NoError> in
            let updatedPeerIds = pickedPeerIds + keptHiddenPeerIds.filter { !pickedPeerIds.contains($0) }
            guard audienceOperationId == operationId, !submissionCommitted else { return .complete() }
            if case .closeFriends = privacy.base {
                let save = context.engine.privacy.updateCloseFriends(peerIds: updatedPeerIds)
                |> deliverOnMainQueue
                |> afterDisposed { finish() }
                return showModalProgress(signal: save, for: window)
                |> `catch` { _ -> Signal<Never, NoError> in
                    if audienceOperationId == operationId, !submissionCommitted {
                        alert(for: window, info: strings().unknownError)
                    }
                    return .complete()
                }
            }
            updateState { current in
                var current = current
                switch privacy.base {
                case .everyone:
                    current.privacy.privacyEveryone.additionallyIncludePeers = updatedPeerIds
                case .contacts:
                    current.privacy.privacyContacts.additionallyIncludePeers = updatedPeerIds
                case .nobody:
                    current.privacy.privacyNobody.additionallyIncludePeers = updatedPeerIds
                default:
                    break
                }
                return current
            }
            return .complete()
        }
        requestDisposable.set(operation.start(completed: finish))
    }

    actionsDisposable.add((statePromise.get() |> deliverOnMainQueue).start(next: { state in
        guard state.privacyLoaded else { return }
    
        var currentIds:[EnginePeer.Id] = state.privacy.privacyEveryone.additionallyIncludePeers + state.privacy.privacyContacts.additionallyIncludePeers + state.privacy.privacyNobody.additionallyIncludePeers
        
        if let sendAs = state.privacy.sendAsPeerId {
            currentIds.append(sendAs)
        }
        currentIds.append(context.peerId)
        
        if currentIds != peerIds {
            peerIds = currentIds
            peerGeneration &+= 1
            let generation = peerGeneration
            let requestDisposable = MetaDisposable()
            peerDisposable.set(requestDisposable)
            let peers: Signal<[EnginePeer.Id: EnginePeer], NoError> = context.account.postbox.transaction { transaction in
                var peers:[EnginePeer.Id: EnginePeer] = [:]
                for currentId in currentIds {
                    if let peer = transaction.getPeer(currentId) {
                        peers[peer.id] = .init(peer)
                    }
                }
                return peers
            } |> deliverOnMainQueue
            
            requestDisposable.set(peers.start(next: { peers in
                guard peerGeneration == generation else { return }
                updateState { current in
                    var current = current
                    current.peers = peers
                    current.initited = true
                    return current
                }
            }))
        }
        guard stateValue.with({ $0.privacy }) == state.privacy else { return }
        switch reason {
        case .share, .upload, .create:
            guard lastSavedPrivacy != state.privacy else { return }
            lastSavedPrivacy = state.privacy
            _ = updateStoryPosterStateInteractively(engine: context.engine, { _ in
                return .init(privacy: state.privacy)
            }).start()
        case .settings:
            break
        }
    }))
    
    let adminedChannelsWithParticipants: Signal<[SendAsPeer], NoError> = context.engine.peers.channelsForStories()
    |> mapToSignal { peers -> Signal<[SendAsPeer], NoError> in
        return context.engine.data.subscribe(
            EngineDataMap(peers.map(\.id).map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init))
        )
        |> map { participantCountMap -> [SendAsPeer] in
            return peers.map({ .init(peer: $0, subscribers: participantCountMap[$0.id]?.flatMap { Int32($0) }, isPremiumRequired: false) })
        }
    }

    let blockedContext = BlockedPeersContext(account: context.account, subject: .stories)
    
    actionsDisposable.add((combineLatest(adminedChannelsWithParticipants, blockedContext.state, context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.CloseFriends()), HiddenChatsContext.context(for: context.account).visibility) |> deliverOnMainQueue).start(next: { peers, blocked, friends, visibility in
        updateState { current in
            var current = current
            current.sendAsPeers = peers.filter { visibility.isVisible($0.peer.id) }
            current.blockedPeers = blocked.peers.filter { visibility.allowsActivity(from: $0.peerId) }
            current.friends = friends.filter { visibility.allowsActivity(from: $0.id) }
            current.hiddenFriendIds = friends.filter { !visibility.allowsActivity(from: $0.id) }.map { $0.id }
            current.hiddenPeerIds = visibility.hiddenPeerIds.subtracting(visibility.privatePeerIds ?? [])
            return current
        }
    }))
    
    let textInteractions = TextView_Interactions(presentation: textInput)
    let emoji = EmojiesController(context, presentation: presentation)
    emoji.showsGlassSurface = true
    
    let contextChatInteraction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)

    let interactions = EntertainmentInteractions(.emoji, peerId: contextChatInteraction.peerId)
    
    interactions.sendEmoji = { emoji, fromRect in
//        _ = self?.window?.makeFirstResponder(self?.genericView.textView.inputView)
        let updated = textInteractions.insertText(.initialize(string: emoji))
        textInteractions.update { _ in
            updated
        }
    }
    interactions.sendAnimatedEmoji = { sticker, _, _, _, fromRect in
        let text = (sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? clown).fixed
        let updated = textInteractions.insertText(.makeAnimated(sticker.file._parse(), text: text))
        textInteractions.update { _ in
            updated
        }
    }
    
    emoji.update(with: interactions, chatInteraction: contextChatInteraction)

    
    
    textInteractions.processEnter = { event in
        return false
    }
    textInteractions.processAttriburedCopy = { attributedString in
        return LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
    }
    textInteractions.processPaste = { [weak textInteractions] pasteboard in
        guard let textInteractions = textInteractions else {
            return false
        }
        if let data = pasteboard.data(forType: .kInApp) {
            let decoder = AdaptedPostboxDecoder()
            if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                let state = decoded.unique(isPremium: true)
                textInteractions.update { _ in
                    return textInteractions.insertText(state.attributedString())
                }
                return true
            }
        }
        return false
    }
    
    let arguments = Arguments(context: context, presentation: presentation, reason: reason, interactions: textInteractions, togleCategory: { privacy in
        let same = stateValue.with { $0.privacy.selectedPrivacy == privacy }
        updateState { current in
            var current = current
            current.privacy.selectedPrivacy = privacy
            return current
        }
        if same {
            selectPeers(stateValue.with { $0.find(privacy) })
        }
    }, toggleOption: { option in
        updateState { current in
            var current = current
            if option == .pin {
                current.privacy.pin = !current.privacy.pin
            } else if option == .screenshot {
                current.privacy.isForwardingDisabled = !current.privacy.isForwardingDisabled
            }
            return current
        }
    }, selectUsers: { privacy in
        selectPeers(stateValue.with { $0.find(privacy) })
    }, reveal: {
        updateState { current in
            var current = current
            current.reveal = true
            return current
        }
    }, updateState: { state in
        textInteractions.update { _ in
            return state
        }
        updateState { current in
            var current = current
            current.textState = state
            return current
        }
    }, showSendAs: {
        if let event = Control.currentInteractionEvent {
            let menu = ContextMenu(presentation: .init(colors: presentation.colors), betterInside: true)
            
            
            let currentPeerId = stateValue.with { $0.privacy.sendAsPeerId }
                        
            let myPeer = stateValue.with { $0.peers[context.peerId] }
            
            var items:[ContextMenuItem] = []
            
            var peers = stateValue.with { $0.sendAsPeers }
            
            if let myPeer = myPeer {
                peers.insert(.init(peer: myPeer, subscribers: nil, isPremiumRequired: false), at: 0)
            }
            
            if let index = peers.firstIndex(where: { $0.peer.id == currentPeerId }) {
                peers.move(at: index, to: 0)
            }
            let header = ContextMenuItem(strings().storyPrivacyContextPostAs)
            header.isEnabled = false
            items.append(header)
            
            for (i, peer) in peers.enumerated() {
                items.append(ContextSendAsMenuItem(peer: peer, context: context, isSelected: i == 0, handler: {
                    if peer.peer._asPeer().isChannel {
                        let peerId = peer.peer.id
                        let check = context.engine.messages.checkStoriesUploadAvailability(target: .peer(peerId)) |> deliverOnMainQueue
                        actionsDisposable.add(check.start(next: { availability in
                            switch availability {
                            case .available:
                                updateState { current in
                                    var current = current
                                    current.privacy.sendAsPeerId = peerId
                                    return current
                                }
                            case .channelBoostRequired:
                                let signal = showModalProgress(signal: combineLatest(context.engine.peers.getChannelBoostStatus(peerId: peerId), context.engine.peers.getMyBoostStatus()), for: window)
                                _ = signal.start(next: { stats, myStatus in
                                    if let stats = stats {
                                        FeatureNavigationHooks.shared.showBoostInfo(context, window, peer.peer._asPeer(), stats, myStatus, .story, nil)
                                    }
                                })
                            default:
                                break
                            }
                        }))

                    } else {
                        updateState { current in
                            var current = current
                            current.privacy.sendAsPeerId = peer.peer.id
                            return current
                        }
                    }
                }))
            }
                    
            for item in items {
                menu.addItem(item)
            }
            if let controller = getController?() {
                let view = controller.tableView.item(stableId: InputDataEntryId.custom(_id_header))?.view
                if let view = view {
                    AppMenu.show(menu: menu, event: event, for: view)
                }
            }
        }
    }, updateBlockList: {
        guard !submissionCommitted, submissionId == nil, audienceOperationId == nil, blockListOperationId == nil else { return }
        let operationId = UUID()
        blockListOperationId = operationId
        let finish = {
            if blockListOperationId == operationId {
                blockListOperationId = nil
            }
        }
        let requestDisposable = MetaDisposable()
        blockListDisposable.set(requestDisposable)
        var receivedList = false
        let load = storyPrivacyBlockedPeerIds(blockedContext)
        |> map { ids -> [PeerId]? in
            receivedList = true
            return ids
        }
        |> afterDisposed {
            if !receivedList { finish() }
        }
        let operation = showModalProgress(signal: load, for: window)
        |> mapToSignal { ids -> Signal<[PeerId], NoError> in
            guard let ids else {
                alert(for: window, info: strings().unknownError)
                return .complete()
            }
            let behaviour = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], customTheme: { GeneralRowItem.Theme.initialize(presentation) })
            let visibility = HiddenChatsContext.context(for: context.account).current
            let keptHiddenPeerIds = ids.filter { !visibility.allowsActivity(from: $0) }
            return selectModalPeers(window: window, context: context, title: strings().storyPrivacySelectHideFrom, behavior: behaviour, selectedPeerIds: Set(ids.filter { visibility.allowsActivity(from: $0) }))
            |> map { picked in
                return picked + keptHiddenPeerIds.filter { !picked.contains($0) }
            }
        }
        |> take(1)
        |> mapToSignal { updatedPeerIds -> Signal<Never, NoError> in
            let save = blockedContext.updatePeerIds(updatedPeerIds) |> afterDisposed { finish() }
            return showModalProgress(signal: save, for: window)
            |> `catch` { _ -> Signal<Never, NoError> in
                alert(for: window, info: strings().unknownError)
                return .complete()
            }
        }
        requestDisposable.set(operation.start(completed: finish))
    }, showEmojis: { [weak emoji] control in
        if let emoji = emoji {
            showPopover(for: control, with: emoji)
        }
    })
    
    
    arguments.toggleAlbum = { id in
        updateState { current in
            var current = current
            if current.selectedAlbums.contains(id) {
                current.selectedAlbums.remove(id)
            } else {
                current.selectedAlbums.insert(id)
            }
            return current
        }
    }
    let signal = statePromise.get() |> filter { $0.initited && $0.privacyLoaded } |> deliverOnMainQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }
    let title: String
    switch reason {
    case .share:
        title = strings().storyPrivacyTitleRepost
    case .upload:
        title = strings().storyPrivacyTitleRepost
    case .create:
        title = strings().storyPrivacyModalControllerShareStory
    case .settings:
        title = strings().storyPrivacyTitlePrivacy
    }
    
    let controller = InputDataController(dataSignal: signal, title: title)
    switch reason {
    case .share, .upload, .create:
        controller.analyticsScreen = .storiesPost
    case .settings:
        controller.analyticsScreen = .storiesPrivacy
    }
    
    controller.onDeinit = { [weak controller] in
        actionsDisposable.dispose()
        if let controller = controller {
            window.removeObserver(for: controller)
        }
        _ = blockedContext
        _ = emoji
    }

    let acceptTitle: String
    if case .create = reason {
        acceptTitle = strings().storyPrivacyModalControllerPostStory
    } else {
        acceptTitle = strings().modalDone
    }
    let modalInteractions = ModalInteractions(acceptTitle: acceptTitle, accept: { [weak controller] in
        _ = controller?.returnKeyAction()
    }, singleButton: true, customTheme: {
        .init(presentation: presentation)
    })
    
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(380, 300), presentation: presentation)
    
    modalController.getModalTheme = {
        .init(text: presentation.colors.text, grayText: presentation.colors.grayText, background: .clear, border: .clear,
            accent: presentation.colors.accent, grayForeground: presentation.colors.grayBackground,
            activeBackground: presentation.colors.background, activeBorder: presentation.colors.border,
            listBackground: presentation.colors.listBackground)
    }

    controller.leftModalHeader = ModalHeaderData(handler: { [weak modalController] in
        modalController?.close()
    })
    
    controller.getBackgroundColor = {
        presentation.colors.listBackground
    }

    controller.didDisappear = { _ in onClosed?() }
    controller.willDisappear = { _ in
        submissionId = nil
        submissionCommitted = true
        audienceOperationId = nil
        blockListOperationId = nil
        submissionDisposable.set(nil)
        audienceDisposable.set(nil)
        blockListDisposable.set(nil)
    }
    
    controller.validateData = { _ in
        guard stateValue.with({ $0.privacyLoaded && $0.initited }), submissionId == nil, !submissionCommitted, blockListOperationId == nil, audienceOperationId == nil else { return .none }
        let operationId = UUID()
        submissionId = operationId
        let finish = {
            if submissionId == operationId {
                submissionId = nil
                modalInteractions.updateEnables(true)
                modalInteractions.updateDone { $0.set(text: acceptTitle, for: .Normal) }
            }
        }
        let requestDisposable = MetaDisposable()
        let preparationDisposable = MetaDisposable()
        let requests = DisposableSet()
        requests.add(requestDisposable)
        requests.add(preparationDisposable)
        submissionDisposable.set(requests)
        let textState = stateValue.with { $0.textState.textInputState() }
        let privacy = stateValue.with { $0.privacy }
        let selectedPrivacy = stateValue.with { $0.find($0.privacy.selectedPrivacy) }
        let sendAs: PeerId? = stateValue.with { $0.sendAsPeerId }
        switch reason {
        case let .share(story):
            let forwardInfo: Stories.PendingForwardInfo? = story.peerId.flatMap {
                .init(peerId: $0, storyId: story.storyItem.id, isModified: false)
            }
            let target: Stories.PendingTarget
            if let sendAs = sendAs {
                target = .peer(sendAs)
            } else {
                target = .myStories
            }
            
            requestDisposable.set((context.engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue).start(next: { availability in
                guard submissionId == operationId, !submissionCommitted else { return }
                
                switch availability {
                case .available:
                    submissionCommitted = true
                    storyAgentCaption(context: context, target: target, textState: textState) { text in
                        _ = context.engine.messages.uploadStory(target: target, media: .existing(media: story.storyItem.media._asMedia()), mediaAreas: [], text: text, entities: textState.messageTextEntities(), pin: privacy.pin, privacy: selectedPrivacy, isForwardingDisabled: privacy.isForwardingDisabled, period: 24 * 60 * 60, randomId: arc4random64(), forwardInfo: forwardInfo, folders: [], music: story.storyItem.music?._asMedia() as? TelegramMediaFile).start()
                    }
                    showModalText(for: window, text: strings().storyPrivacySaveRepost)
                    close?()
                case .premiumRequired:
                    finish()
                    FeatureNavigationHooks.shared.showPremiumBoarding(context, window, nil, false, nil)
                default:
                    finish()
                    alert(for: window, info: strings().unknownError)
                }
                
            }, completed: finish))
        case let .upload(media, _):
            
            let target: Stories.PendingTarget
            if let sendAs = sendAs {
                target = .peer(sendAs)
            } else {
                target = .myStories
            }
            
            var inputMedia: EngineStoryInputMedia? = nil
            if let media = media as? TelegramMediaImage, let rep = media.representations.last, let resource = rep.resource as? LocalFileReferenceMediaResource {
                if let data = try? Data.init(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
                    inputMedia = .image(dimensions: rep.dimensions, data: data, stickers: [])
                }
            } else if let media = media as? TelegramMediaFile {
                inputMedia = .video(dimensions: media.dimensions ?? .init(.zero), duration: media.duration ?? 0, resource: media.resource, firstFrameFile: nil, stickers: [], coverTime: nil)
            }
            if let inputMedia {
                requestDisposable.set((context.engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue).start(next: { availability in
                    guard submissionId == operationId, !submissionCommitted else { return }
                    switch availability {
                    case .available:
                        submissionCommitted = true
                        storyAgentCaption(context: context, target: target, textState: textState) { text in
                            _ = context.engine.messages.uploadStory(target: target, media: inputMedia, mediaAreas: [], text: text, entities: textState.messageTextEntities(), pin: privacy.pin, privacy: selectedPrivacy, isForwardingDisabled: privacy.isForwardingDisabled, period: 24 * 60 * 60, randomId: arc4random64(), forwardInfo: nil, folders: [], music: nil).start()
                        }
                        showModalText(for: window, text: strings().storyPrivacySaveRepost)
                        close?()
                    case .premiumRequired:
                        finish()
                        FeatureNavigationHooks.shared.showPremiumBoarding(context, window, nil, false, nil)
                    default:
                        finish()
                        alert(for: window, info: strings().unknownError)
                    }
                }, completed: finish))
            } else {
                finish()
                alert(for: window, info: strings().unknownError)
            }
        case let .create(submission):
            let count = submission.captions.count
            guard textState.inputText.utf16.count <= captionLimit,
                  submission.captions.dropFirst().allSatisfy({ ($0 ?? "").utf16.count <= captionLimit }) else {
                finish()
                alert(for: window, info: strings().storyPrivacyModalControllerCaptionLimitOther(captionLimit))
                return .none
            }
            if (sendAs == nil || sendAs == context.peerId), selectedPrivacy.base == .nobody, selectedPrivacy.additionallyIncludePeers.isEmpty {
                finish()
                selectPeers(selectedPrivacy)
                return .none
            }
            let target: Stories.PendingTarget = sendAs.flatMap { $0 == context.peerId ? nil : .peer($0) } ?? .myStories
            let period = stateValue.with { $0.periodHours } * 3600
            let folders = privacy.pin ? stateValue.with { $0.selectedAlbums.sorted() } : []
            modalInteractions.updateEnables(false)
            modalInteractions.updateDone { $0.set(text: strings().storyPrivacyModalControllerPreparingStory, for: .Normal) }
            requestDisposable.set((context.engine.messages.checkStoriesUploadAvailability(target: target)
            |> take(1)
            |> deliverOnMainQueue).start(next: { availability in
                guard submissionId == operationId, !submissionCommitted else { return }
                switch availability {
                case let .available(remainingCount) where remainingCount >= count:
                    let prepared = submission.render() |> mapToSignal { media -> Signal<([StoryCreationMedia], [EngineStoryInputMedia?])?, NoError> in
                        guard let media, media.count == count, !media.isEmpty else { return .single(nil) }
                        return combineLatest(media.map { $0.prepareUpload(account: context.account) }) |> map { (media, $0) }
                    }
                    preparationDisposable.set((prepared |> deliverOnMainQueue).start(next: { result in
                        guard submissionId == operationId, !submissionCommitted else { return }
                        guard let (media, preparedMedia) = result, preparedMedia.allSatisfy({ $0 != nil }) else {
                            finish()
                            alert(for: window, info: strings().storyPrivacyModalControllerMediaPreparationFailed)
                            return
                        }
                        let inputMedia = preparedMedia.compactMap { $0 }
                        submissionCommitted = true
                        let groupId = Int32.random(in: 2000000 ..< Int32.max)
                        let uploads = inputMedia.enumerated().map { index, input in
                            let uploadInfo = media.count > 1 ? StoryUploadInfo(groupingId: groupId, index: Int32(index), total: Int32(media.count)) : nil
                            let caption = index == 0 ? textState.inputText : (media[index].caption ?? "")
                            let existingEntities = index == 0 ? textState.messageTextEntities() : []
                            let mentions = generateTextEntities(caption, enabledTypes: [.mention]).filter { mention in
                                StoryCaptionMention.isWholeUsername(in: caption, range: mention.range)
                                    && !existingEntities.contains { $0.range.overlaps(mention.range) }
                            }
                            let entities = existingEntities + mentions
                            return context.engine.messages.uploadStory(target: target, media: input, mediaAreas: media[index].mediaAreas, text: caption, entities: entities, pin: privacy.pin, privacy: selectedPrivacy, isForwardingDisabled: privacy.isForwardingDisabled, period: period, randomId: arc4random64(), forwardInfo: nil, folders: folders, music: nil, uploadInfo: uploadInfo)
                        }
                        _ = (combineLatest(uploads) |> deliverOnMainQueue).startStandalone(next: { _ in
                            showModalText(for: window, text: strings().storyPrivacyModalControllerUploadingStory)
                            close?()
                            onPosted?()
                        })
                    }))
                case .premiumRequired:
                    finish()
                    FeatureNavigationHooks.shared.showPremiumBoarding(context, window, nil, false, presentation)
                case .weeklyLimit:
                    finish()
                    alert(for: window, info: strings().storyPrivacyModalControllerWeeklyLimitReached)
                case .monthlyLimit:
                    finish()
                    alert(for: window, info: strings().storyPrivacyModalControllerMonthlyLimitReached)
                case let .available(remainingCount) where remainingCount > 0:
                    finish()
                    alert(for: window, info: strings().storyPrivacyModalControllerRemainingStoriesOther(Int(remainingCount)))
                case .expiringLimit, .available:
                    finish()
                    alert(for: window, info: strings().storyPrivacyModalControllerActiveLimitReached)
                case .channelBoostRequired, .unknownLimit:
                    finish()
                    alert(for: window, info: strings().unknownError)
                }
            }))
        case let .settings(story):
            guard story.peerId == nil || story.peerId == context.peerId else {
                finish()
                alert(for: window, info: strings().unknownError)
                return .none
            }
            requestDisposable.set((context.engine.messages.editStoryPrivacy(id: story.storyItem.id, privacy: selectedPrivacy) |> deliverOnMainQueue).start(error: { _ in
                guard submissionId == operationId else { return }
                finish()
                alert(for: window, info: strings().unknownError)
            }, completed: {
                guard submissionId == operationId, !submissionCommitted else { return }
                submissionCommitted = true
                showModalText(for: window, text: strings().storyPrivacySavePrivacy)
                close?()
            }))
        }
        return .none
    }
    
    controller.didAppear = { controller in
        
        window.set(handler: { [weak controller] _ -> KeyHandlerResult in
            let view = controller?.tableView.item(stableId: InputDataEntryId.custom(_id_preview))?.view as? StoryPreviewRowView
            view?.inputView.inputApplyTransform(.attribute(TextInputAttributes.bold))
            return .invoked
        }, with: controller, for: .B, priority: .modal, modifierFlags: [.command])

        
        window.set(handler: { [weak controller] _ -> KeyHandlerResult in
            let view = controller?.tableView.item(stableId: InputDataEntryId.custom(_id_preview))?.view as? StoryPreviewRowView
            view?.inputView.inputApplyTransform(.attribute(TextInputAttributes.underline))
            return .invoked
        }, with: controller, for: .U, priority: .modal, modifierFlags: [.shift, .command])
        
        window.set(handler: { [weak controller] _ -> KeyHandlerResult in
            let view = controller?.tableView.item(stableId: InputDataEntryId.custom(_id_preview))?.view as? StoryPreviewRowView
            view?.inputView.inputApplyTransform(.attribute(TextInputAttributes.spoiler))
            return .invoked
        }, with: controller, for: .P, priority: .modal, modifierFlags: [.shift, .command])
        
        window.set(handler: { [weak controller] _ -> KeyHandlerResult in
            let view = controller?.tableView.item(stableId: InputDataEntryId.custom(_id_preview))?.view as? StoryPreviewRowView
            view?.inputView.inputApplyTransform(.attribute(TextInputAttributes.strikethrough))
            return .invoked
        }, with: controller, for: .X, priority: .modal, modifierFlags: [.shift, .command])
        
        window.set(handler: { [weak controller] _ -> KeyHandlerResult in
            let view = controller?.tableView.item(stableId: InputDataEntryId.custom(_id_preview))?.view as? StoryPreviewRowView
            view?.inputView.inputApplyTransform(.clear)
            return .invoked
        }, with: controller, for: .Backslash, priority: .modal, modifierFlags: [.command])
        
        window.set(handler: { [weak controller] _ -> KeyHandlerResult in
            let view = controller?.tableView.item(stableId: InputDataEntryId.custom(_id_preview))?.view as? StoryPreviewRowView
            view?.inputView.inputApplyTransform(.url)
            return .invoked
        }, with: controller, for: .U, priority: .modal, modifierFlags: [.command])
        
        window.set(handler: { [weak controller] _ -> KeyHandlerResult in
            let view = controller?.tableView.item(stableId: InputDataEntryId.custom(_id_preview))?.view as? StoryPreviewRowView
            view?.inputView.inputApplyTransform(.attribute(TextInputAttributes.italic))
            return .invoked
        }, with: controller, for: .I, priority: .modal, modifierFlags: [.command])
    }
    
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    getController = { [weak controller] in
        return controller
    }
    
    return modalController
}

private func storyAgentCaption(context: any AccountContextProtocol, target: Stories.PendingTarget, textState: ChatTextInputState, upload: @escaping (String) -> Void) {
    let peerId: PeerId
    switch target {
    case let .peer(id):
        peerId = id
    default:
        peerId = context.peerId
    }
    guard textState.messageTextEntities().isEmpty, !textState.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let rewrite = ChatAgentHooks.shared.transform?(peerId, .story, textState.inputText) else {
        upload(textState.inputText)
        return
    }
    _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: { text in
        upload(text)
    })
}
