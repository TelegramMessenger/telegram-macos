import ImageDecodeXPC
import ChatPermissions
import Foundation
import AppAnalytics
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ObjcUtils
import Translate
import InAppSettings
import InputView
import TelegramMedia
import AlertsUI
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import InputTextView
import LocalAnimations
import Localization
import LoomCore
import MessageUtils
import Strings
import TelegramContext
import Reactions
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import HiddenChats

public func pollVoteRestrictionText(poll: TelegramMediaPoll, chatPeer: Peer?) -> String? {
    if !poll.countries.isEmpty {
        let locale = appAppearance.locale
        let names: [String] = poll.countries.map { id in
            locale.localizedString(forRegionCode: id) ?? id
        }
        let formatted: String
        if names.count == 1 {
            formatted = names[0]
        } else {
            var out = ""
            for (i, name) in names.enumerated() {
                out.append(name)
                if i == names.count - 2 {
                    out.append(L.chatMessageMenuItems.andJoiner)
                } else if i < names.count - 2 {
                    out.append(", ")
                }
            }
            formatted = out
        }
        return L.chatMessageMenuItems.onlyUsersFromCountriesCanVote(formatted)
    }
    if poll.restrictToSubscribers {
        let channelName = chatPeer?.displayTitle ?? ""
        if !channelName.isEmpty {
            return L.chatMessageMenuItems.onlySubscribersOfCanVote(channelName)
        }
        return L.chatMessageMenuItems.onlyOldSubscribersCanVote
    }
    return nil
}

extension ChatMenuItemsData {
    static func selectTargets(message: Message, group: [Message]?, useGroupIfNeeded: Bool) -> [MessageId] {
        guard useGroupIfNeeded, let group, group.count > 1, group.contains(where: { $0.id == message.id }) else { return [message.id] }
        return group.map(\.id)
    }
}

public final class ChatMenuItemsData {
    public let chatInteraction: ChatInteraction
    public let message: Message
    public let accountPeer: Peer
    public let resourceData: MediaResourceData?
    public let chatState: ChatState
    public let chatMode: ChatMode
    public let chatLocation: ChatLocation
    public let isLogInteraction: Bool
    public let disableSelectAbility: Bool
    public let canPinMessage: Bool
    public let pinnedMessage: ChatPinnedMessage?
    public let peer: Peer?
    public let peerId: PeerId
    public let fileFinderPath: String?
    public let isStickerSaved: Bool?
    public let savedStickersCount: Int
    public let savedGifsCount: Int
    public let dialogs: [Peer]
    public let recentUsedPeers: [Peer]
    public let favoritePeers: [Peer]
    public let updatingMessageMedia: [MessageId: ChatUpdatingMessageMedia]
    public let recentMedia: [RecentMediaItem]
    public let additionalData: MessageEntryAdditionalData
    public let availableReactions: AvailableReactions?
    public let file: TelegramMediaFile?
    public let image: TelegramMediaImage?
    public let textLayout: (ChatDrawnSelectableText?, LinkType?)?
    public let notifications: NotificationSoundList?
    public let cachedData: CachedPeerData?
    public let groupped:[Message]?
    public let folders: [ChatListFilter]
    public let folderPeers: (ChatListFilter) -> Signal<[Peer], NoError>
    public let isMediaStory: Bool
    public let isRead: Bool
    public let canViewAuthor: Bool
    public init(chatInteraction: ChatInteraction, message: Message, accountPeer: Peer, resourceData: MediaResourceData?, chatState: ChatState, chatMode: ChatMode, chatLocation: ChatLocation, disableSelectAbility: Bool, isLogInteraction: Bool, canPinMessage: Bool, pinnedMessage: ChatPinnedMessage?, peer: Peer?, peerId: PeerId, fileFinderPath: String?, isStickerSaved: Bool?, dialogs: [Peer], recentUsedPeers: [Peer], favoritePeers: [Peer], recentMedia: [RecentMediaItem], updatingMessageMedia: [MessageId: ChatUpdatingMessageMedia], additionalData: MessageEntryAdditionalData, file: TelegramMediaFile?, image: TelegramMediaImage?, textLayout: (ChatDrawnSelectableText?, LinkType?)?, availableReactions: AvailableReactions?, notifications: NotificationSoundList?, cachedData: CachedPeerData?, savedStickersCount: Int, savedGifsCount: Int, groupped: [Message]?, folders: [ChatListFilter], folderPeers: @escaping (ChatListFilter) -> Signal<[Peer], NoError>, isMediaStory: Bool, isRead: Bool, canViewAuthor: Bool) {
        self.chatInteraction = chatInteraction
        self.message = message
        self.accountPeer = accountPeer
        self.resourceData = resourceData
        self.chatState = chatState
        self.chatMode = chatMode
        self.chatLocation = chatLocation
        self.disableSelectAbility = disableSelectAbility
        self.isLogInteraction = isLogInteraction
        self.canPinMessage = canPinMessage
        self.pinnedMessage = pinnedMessage
        self.peer = peer
        self.peerId = peerId
        self.fileFinderPath = fileFinderPath
        self.isStickerSaved = isStickerSaved
        self.dialogs = dialogs
        self.recentUsedPeers = recentUsedPeers
        self.favoritePeers = favoritePeers
        self.recentMedia = recentMedia
        self.updatingMessageMedia = updatingMessageMedia
        self.additionalData = additionalData
        self.file = file
        self.image = image
        self.textLayout = textLayout
        self.availableReactions = availableReactions
        self.notifications = notifications
        self.cachedData = cachedData
        self.savedStickersCount = savedStickersCount
        self.savedGifsCount = savedGifsCount
        self.groupped = groupped
        self.folders = folders
        self.folderPeers = folderPeers
        self.isMediaStory = isMediaStory
        self.isRead = isRead
        self.canViewAuthor = canViewAuthor
    }
}

public enum ChatMenuItemSource {
    case general
    case todo(taskId: Int32)
    case pollOption(opaqueIdentifier: Data)
    case settingsPreview

    func forwardMessageLookup(_ lookup: @escaping ([MessageId], Bool) -> Signal<[Message], NoError>) -> ([MessageId], Bool) -> Signal<[Message], NoError> {
        if case .settingsPreview = self {
            return { _, _ in .single([]) }
        }
        return lookup
    }
}

public func chatMenuItemsData(for message: Message, textLayout: (ChatDrawnSelectableText?, LinkType?)?, entry: ChatHistoryEntry?, chatInteraction: ChatInteraction, source: ChatMenuItemSource = .general) -> Signal<ChatMenuItemsData, NoError> {
    
    let context = chatInteraction.interactionContext
    let account = context.account
    let chatMode = chatInteraction.presentation.chatMode
    let chatLocation = chatInteraction.presentation.chatLocation
    let chatState = chatInteraction.presentation.state
    let disableSelectAbility = chatInteraction.disableSelectAbility
    let isLogInteraction = chatInteraction.isLogInteraction
    let pinnedMessage = chatInteraction.presentation.pinnedMessageId
    let peerId = chatInteraction.peerId
    let peer = chatInteraction.peer
    let canPinMessage = chatInteraction.presentation.canPinMessage && peerId.namespace != Namespaces.Peer.SecretChat
    let additionalData = entry?.additionalData ?? MessageEntryAdditionalData()
    
    var canViewAuthor: Bool = false
    if let channel = chatInteraction.presentation.peer as? TelegramChannel, channel.isMonoForum, channel.groupAccess.canManageDirect {
        let isIncoming: Bool = message.effectivelyIncoming(context.account.peerId)
        if isIncoming, message.author?.id == channel.linkedMonoforumId {
            canViewAuthor = true
        }
    }

    
    let storyMedia = message.media.first as? TelegramMediaStory
    let isMediaStory = storyMedia?.storyId.peerId == context.peerId ? false : storyMedia != nil
    
    
    let incoming: Bool = message.isIncoming(context.account, false)
    let isRead: Bool
    if case let .MessageEntry(_, _, _isRead, _, _, _, _) = entry {
        isRead = _isRead || incoming
    } else if case let .groupedPhotos(entries, _) = entry, case let .MessageEntry(_, _, _isRead, _, _, _, _) = entries.first {
        isRead = _isRead || incoming
    } else {
        isRead = incoming
    }
    
    var file: TelegramMediaFile? = nil
    var image: TelegramMediaImage? = nil
    if let media = message.anyMedia as? TelegramMediaFile {
        file = media
    } else if let media = message.anyMedia as? TelegramMediaImage {
        image = media
    } else if let media = message.anyMedia as? TelegramMediaWebpage {
        switch media.content {
        case let .Loaded(content):
            file = content.file
            if file == nil {
                image = content.image
            }
        default:
            break
        }
    }
    
    let hiddenChats = HiddenChatsContext.context(for: account)
    let request:(ChatListFilterPredicate?)->Signal<[Peer], NoError> = { predicate in
        return account.postbox.tailChatListView(groupId: .root, filterPredicate: predicate, count: 25, summaryComponents: .init())
            |> take(1) |> map { view in
                let visibility = hiddenChats.current
                return view.0.entries.compactMap { entry in
                    switch entry {
                    case let .MessageEntry(data):
                        guard visibility.isVisible(data.renderedPeer.peerId) else {
                            return nil
                        }
                        return data.renderedPeer.peer
                    default:
                        return nil
                    }
                }
            }
    }

    let _dialogs: Signal<[Peer], NoError> = request(nil)
    
    let _folders: Signal<[ChatListFilter], NoError> = chatListFilterPreferences(engine: context.engine)
    |> take(1)
    |> map { value in
        return value.list.filter { !ChatHistoryUIHooks.shared.chatListFilterIsAllChats($0) }
    }

    let folderPeers: (ChatListFilter) -> Signal<[Peer], NoError> = { item in
        return ChatHistoryUIHooks.shared.communityFilterCategories(account)
        |> take(1)
        |> mapToSignal { communityCategories in
            return request(ChatHistoryUIHooks.shared.chatListFilterPredicate(item, communityCategories))
        }
    }
    
    
    let _recentUsedPeers: Signal<[Peer], NoError> = context.recentlyUserPeerIds |> mapToSignal { ids in
        return account.postbox.transaction { transaction in
            let visibility = hiddenChats.current
            let peers = ids.filter { visibility.isVisible($0) }.compactMap { transaction.getPeer($0) }
            return Array(peers.map { $0 })
        }
    }
    let _favoritePeers: Signal<[Peer], NoError> = context.engine.peers.recentPeers() |> map { recent in
        switch recent {
        case .disabled:
            return []
        case let .peers(peers):
            let visibility = hiddenChats.current
            return Array(peers.filter { visibility.isVisible($0.id) }.map { $0 })
        }
    }
    
    let _accountPeer = account.postbox.loadedPeerWithId(context.peerId) |> deliverOnMainQueue
    
    var _resourceData: Signal<MediaResourceData?, NoError> = .single(nil)
    var _fileFinderPath: Signal<String?, NoError> = .single(nil)
    var _getIsStickerSaved: Signal<Bool?, NoError> = .single(nil)
    var _recentMedia: Signal<[RecentMediaItem], NoError> = .single([])
    
    let _savedStickersCount: Signal<Int, NoError> = account.postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudSavedStickers], namespaces: [Namespaces.ItemCollection.CloudStickerPacks], aroundIndex: nil, count: 100) |> take(1) |> map {
        $0.orderedItemListsViews[0].items.count
    }
    
    let _savedGifsCount: Signal<Int, NoError> = context.account.postbox.combinedView(keys: [.orderedItemList(id: Namespaces.OrderedItemList.CloudRecentGifs)]) |> take(1) |> map {
        return ($0.views[.orderedItemList(id: Namespaces.OrderedItemList.CloudRecentGifs)] as! OrderedItemListView).items.count
    }

    
    let _updatingMessageMedia = account.pendingUpdateMessageManager.updatingMessageMedia
        
    if let media = file {
        _resourceData = account.postbox.mediaBox.resourceData(media.resource) |> map(Optional.init)
        
        if media.isSticker {
            _getIsStickerSaved = account.postbox.transaction { transaction -> Bool? in
                return getIsStickerSaved(transaction: transaction, fileId: media.fileId)
            }
        }
        
        if media.isAnimated && media.isVideo {
            _recentMedia = account.postbox.transaction { transaction -> [RecentMediaItem] in
                transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs).compactMap { $0.contents.get(RecentMediaItem.self) }
            }
        }
        
        _fileFinderPath = fileFinderPath(media, account.postbox)
        
    } else if let media = image {
        if let resource = media.representations.last?.resource {
            _resourceData = account.postbox.mediaBox.resourceData(resource) |> map(Optional.init)
        }
    }
    
    let _groupped: Signal<[Message]?, NoError> = context.account.postbox.transaction { transaction in
        return transaction.getMessageGroup(message.id)
    }
    
    let cachedData = getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> take(1)
    
    let combined = combineLatest(queue: .mainQueue(), _dialogs, _recentUsedPeers, _favoritePeers, _accountPeer, _resourceData, _fileFinderPath, _getIsStickerSaved, _recentMedia, _updatingMessageMedia, context.reactions.stateValue, context.engine.peers.notificationSoundList(), cachedData, _savedStickersCount, _savedGifsCount, _groupped, _folders)
    |> take(1)
    
    
    
    return combined |> map { dialogs, recentUsedPeers, favoritePeers, accountPeer, resourceData, fileFinderPath, isStickerSaved, recentMedia, updatingMessageMedia, availableReactions, notifications, cachedData, savedStickersCount, savedGifsCount, groupped, folders in
        return .init(chatInteraction: chatInteraction, message: message, accountPeer: accountPeer, resourceData: resourceData, chatState: chatState, chatMode: chatMode, chatLocation: chatLocation, disableSelectAbility: disableSelectAbility, isLogInteraction: isLogInteraction, canPinMessage: canPinMessage, pinnedMessage: pinnedMessage, peer: peer, peerId: peerId, fileFinderPath: fileFinderPath, isStickerSaved: isStickerSaved, dialogs: dialogs, recentUsedPeers: recentUsedPeers, favoritePeers: favoritePeers, recentMedia: recentMedia, updatingMessageMedia: updatingMessageMedia, additionalData: additionalData, file: file, image: image, textLayout: textLayout, availableReactions: availableReactions, notifications: notifications, cachedData: cachedData, savedStickersCount: savedStickersCount, savedGifsCount: savedGifsCount, groupped: groupped, folders: folders, folderPeers: folderPeers, isMediaStory: isMediaStory, isRead: isRead, canViewAuthor: canViewAuthor)
    }
}

private func copyImageToPasteboard(path: String, completion: @escaping (Bool) -> Void) {
    let pasteboardChange = NSPasteboard.general.changeCount
    ImageDecodeClient.synchronousQueue.async {
        guard let path = MediaBoxContent.temporaryCopy(path: path, fileName: (path as NSString).lastPathComponent + ".jpg") else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        let url = NSURL(fileURLWithPath: path)
        let image = NSImage(isolatedContentsOf: url as URL)
        DispatchQueue.main.async {
            let pasteboard = NSPasteboard.general
            guard pasteboard.changeCount == pasteboardChange else {
                completion(false)
                return
            }
            pasteboard.clearContents()
            completion(pasteboard.writeObjects([url, image].compactMap { $0 }))
        }
    }
}

private func copyRichTextMessage(_ message: Message, text: String, page: InstantPage, isTranslated: Bool) {
    copyToClipboard(text)
    guard !isTranslated else {
        return
    }
    if let data = try? JSONEncoder().encode(richTextDocument(from: message)) {
        NSPasteboard.general.addTypes([.kRichTextMessage], owner: nil)
        NSPasteboard.general.setData(data, forType: .kRichTextMessage)
    }
    if !page.media.isEmpty {
        let ref = "\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
        if let data = ref.data(using: .utf8) {
            NSPasteboard.general.addTypes([.kRichTextMessageRef], owner: nil)
            NSPasteboard.general.setData(data, forType: .kRichTextMessageRef)
        }
    }
}

private func messageTranslationAnalyticsContext(_ message: Message, chatInteraction: ChatInteraction, inherited: AnalyticsContext? = nil) -> AnalyticsContext {
    let origin = inherited.map { chatInteraction.captureAnalyticsContext(inherited: $0) } ?? chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
    let restricted = origin.restricting(peerId: message.id.peerId)
    if message.containsSecretMedia || restricted.isExcluded {
        origin.scope?.exclude()
        return Analytics.shared.unresolvedContext()
    }
    return restricted
}

public func messageFileSaveMenuItem(file: TelegramMediaFile, context: any AccountContextProtocol, message: Message, title: String, keyEquivalent: ContextMenuItem.KeyEquiavalent = .none) -> ContextMenuItem {
    if isHLSVideo(file: file), let quality = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) {
        let download = ContextMenuItem(L.gallery.contextSaveVideo, itemImage: MenuAnimation.menu_save_as.value)
        let downloadMenu = ContextMenu()
        let downloadOrShow: (TelegramMediaFile) -> Void = { file in
            let status = chatMessageFileStatus(context: context, message: message, file: file)
            |> take(1)
            |> deliverOnMainQueue

            _ = status.startStandalone(next: { status in
                let text: String
                if status == .Local {
                    text = L.gallery.contextAlertDownloaded
                } else {
                    _ = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: MessageReference(message), file: file, userInitiated: true).startStandalone()
                    text = L.gallery.contextAlertDownloading
                }
                showModalText(for: context.window, text: text, callback: { _ in
                    if status == .Local {
                        showInFinder(file, account: context.account)
                    } else {
                        ChatHistoryUIHooks.shared.makeDownloadSearch(context)
                    }
                })
            })
        }
        if context.isPremium, let size = file.size {
            downloadMenu.addItem(ContextMenuItem(L.gallery.contextOriginal + " (\(String.prettySized(with: size)))", handler: {
                downloadOrShow(file)
            }))
        }
        for (key, value) in quality.qualityFiles.sorted(by: { $0.key < $1.key }) {
            let quality = "\(ChatNavigationHooks.shared.roundToStandardQuality(key))p"
            if let size = value.media.size {
                downloadMenu.addItem(ContextMenuItem(quality + " (\(String.prettySized(with: size)))", handler: {
                    downloadOrShow(value.media)
                }))
            }
        }
        download.submenu = downloadMenu
        return download
    }
    return ContextMenuItem(title, handler: {
        saveAs(file, context: context, message: message)
    }, itemImage: MenuAnimation.menu_save_as.value, keyEquivalent: keyEquivalent)
}

func messageTextRange(of range: NSRange, in shown: NSAttributedString, message: Message) -> NSRange? {
    let shownText = shown.string as NSString
    let text = message.text as NSString
    var replaced: [Int: Int] = [:]
    for entity in message.textEntities?.entities ?? [] {
        switch entity.type {
        case .CustomEmoji, .FormattedDate:
            replaced[entity.range.lowerBound] = entity.range.count
        default:
            break
        }
    }
    var index = 0
    var location = 0
    var lower: Int?
    while index < NSMaxRange(range) {
        guard index < shownText.length else {
            return nil
        }
        var run = NSRange(location: NSNotFound, length: 0)
        let rest = NSMakeRange(index, shownText.length - index)
        let step: (shown: Int, text: Int)
        if let length = replaced[location], shown.attribute(TextInputAttributes.customEmoji, at: index, longestEffectiveRange: &run, in: rest) != nil || shown.attribute(TextInputAttributes.formattedDate, at: index, longestEffectiveRange: &run, in: rest) != nil {
            step = (NSMaxRange(run) - index, length)
        } else if location < text.length, shownText.character(at: index) == text.character(at: location) {
            step = (1, 1)
        } else if shownText.character(at: index) == 0x0A {
            step = (1, 0)
        } else if location < text.length, let scalar = Unicode.Scalar(text.character(at: location)), CharacterSet.newlines.contains(scalar) {
            step = (0, 1)
        } else {
            return nil
        }
        if lower == nil, step.shown > 0, range.location < index + step.shown {
            lower = location
        }
        index += step.shown
        location += step.text
    }
    guard let lower, location <= text.length else {
        return nil
    }
    return NSMakeRange(lower, location - lower)
}

public func chatMenuItems(for message: Message, entry: ChatHistoryEntry?, textLayout: (ChatDrawnSelectableText?, LinkType?)?, chatInteraction: ChatInteraction, useGroupIfNeeded: Bool = true, fromAdPromo: Bool = false, source: ChatMenuItemSource = .general) -> Signal<[ContextMenuItem], NoError> {
    
    if chatInteraction.interactionContext.isFrozen {
        return .complete()
    }

    if message.id.namespace == Namespaces.Message.Local, message.attributes.contains(where: { $0 is TypingDraftMessageAttribute }) {
        return .complete()
    }

    let translationOrigin = messageTranslationAnalyticsContext(message, chatInteraction: chatInteraction)
    let selectedIds = chatInteraction.presentation.selectionState?.selectedIds ?? []
    let selectedMessages: Signal<[Message], NoError>
    if selectedIds.count > 1, selectedIds.contains(message.id) {
        selectedMessages = chatInteraction.getMessages(Array(selectedIds), false) |> take(1)
    } else {
        selectedMessages = .single([])
    }

    let menuData: Signal<ChatMenuItemsData, NoError> = chatMenuItemsData(for: message, textLayout: textLayout, entry: entry, chatInteraction: chatInteraction, source: source)
    let combined: Signal<(ChatMenuItemsData, [Message]), NoError> = combineLatest(queue: .mainQueue(), menuData, selectedMessages)
    return combined |> map { [chatInteraction] (data: ChatMenuItemsData, selectedMessages: [Message]) -> [ContextMenuItem] in
        return buildChatMenuItems(
            data: data,
            selectedMessages: selectedMessages,
            message: message,
            entry: entry,
            textLayout: textLayout,
            chatInteraction: chatInteraction,
            useGroupIfNeeded: useGroupIfNeeded,
            fromAdPromo: fromAdPromo,
            source: source,
            translationOrigin: translationOrigin
        )
    }
}

private func buildChatMenuItems(
    data: ChatMenuItemsData,
    selectedMessages: [Message],
    message: Message,
    entry: ChatHistoryEntry?,
    textLayout: (ChatDrawnSelectableText?, LinkType?)?,
    chatInteraction: ChatInteraction,
    useGroupIfNeeded: Bool,
    fromAdPromo: Bool,
    source: ChatMenuItemSource,
    translationOrigin: AnalyticsContext
) -> [ContextMenuItem] {
        
        let peer = data.message.peers[data.message.id.peerId]
        let isNotFailed = !message.flags.contains(.Failed) && !message.flags.contains(.Unsent) && !data.message.flags.contains(.Sending)
        let protected = data.message.containsSecretMedia || data.message.isCopyProtected(cachedData: data.chatInteraction.presentation.cachedData)
        let peerId = data.peerId
        let messageId = data.message.id
        let appConfiguration = data.chatInteraction.interactionContext.appConfiguration
        let context = data.chatInteraction.interactionContext
        let account = context.account
        let mode = chatInteraction.mode
        let isIncoming = data.message.isIncoming(context.account, false)
        let translateConfig = AppConfigTranslateState(rawValue: context.appConfiguration.getStringValue("translations_manual_enabled", orElse: "enabled")) ?? .disabled
        var isService = data.message.extendedMedia is TelegramMediaAction || mode.isSavedMode || mode == .preview || chatInteraction.isLogInteraction
        

        if !isService, let story = data.message.media.first as? TelegramMediaStory {
            isService = story.isMention
        }

        // An ephemeral-namespace message exists only for this account, so it can be neither selected
        // (a selection acts on ids the server does not have) nor pinned. Replying is allowed for the
        // one case iOS permits: an incoming EphemeralLocal message.
        let isEphemeralNamespace = Namespaces.Message.allEphemeral.contains(data.message.id.namespace)
        let canReplyToEphemeral = ChatCompactVisibilityBadge.allowsReply(data.message, accountPeerId: context.peerId)
        let isNonReplyableEphemeral = isEphemeralNamespace && !canReplyToEphemeral

        if let replacementMessage = data.message.activeEphemeralReplacementMessage {
            var items: [ContextMenuItem] = []

            if !protected {
                if let textLayout = data.textLayout?.0, !textLayout.attributedString.string.isEmpty {
                    items.append(ContextMenuItem(L.chat.contextCopyText, handler: { [weak textLayout] in
                        guard let textLayout else {
                            return
                        }
                        let attributedString: NSAttributedString
                        if textLayout.selectedRange.hasSelectText, let range = textLayout.attributedString.range.intersection(textLayout.selectedRange.range) {
                            attributedString = textLayout.attributedString.attributedSubstring(from: range)
                        } else {
                            attributedString = textLayout.attributedString
                        }
                        if !LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString) {
                            copyToClipboard(attributedString.string)
                        }
                    }, itemImage: MenuAnimation.menu_copy.value))
                } else if let richAttribute = data.message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
                    let (text, _) = richTextPlainPreview(from: richAttribute.instantPage)
                    if !text.isEmpty {
                        items.append(ContextMenuItem(L.chat.contextCopyText, handler: {
                            copyToClipboard(text)
                        }, itemImage: MenuAnimation.menu_copy.value))
                    }
                } else if !data.message.text.isEmpty {
                    items.append(ContextMenuItem(L.chat.contextCopyText, handler: {
                        copyToClipboard(data.message.text)
                    }, itemImage: MenuAnimation.menu_copy.value))
                } else if data.image != nil, let resourceData = data.resourceData, resourceData.complete {
                    items.append(ContextMenuItem(L.chat.contextCopyMedia, handler: {
                        copyImageToPasteboard(path: resourceData.storagePath) { copied in
                            if copied {
                                showModalText(for: context.window, text: L.context.alertCopied)
                            }
                        }
                    }, itemImage: MenuAnimation.menu_copy_media.value, keyEquivalent: .cmdc))
                }
            }

            if canForwardMessage(replacementMessage, chatInteraction: data.chatInteraction) {
                let forwardingAction = ChatForwardMenuAction(chatInteraction: data.chatInteraction, sources: [data.message, replacementMessage])
                items.append(ContextMenuItem(L.message.contextForward, handler: {
                    forwardingAction.openPicker(messages: [replacementMessage], entry: .replacementMenu)
                }, itemImage: MenuAnimation.menu_forward.value))
            }

            let revertTitle = NSMutableAttributedString()
            revertTitle.append(.initialize(string: L.chat.ephemeralMessageRevert, color: theme.colors.redUI, font: .medium(.text)))
            revertTitle.append(.initialize(string: "\n" + L.chat.ephemeralMessageRevertInfo, color: theme.colors.redUI, font: .normal(.short)))
            let revertItem = ContextMenuItem(L.chat.ephemeralMessageRevert, handler: {
                let _ = context.engine.messages.revertAnchoredEphemeralMessage(messageId: data.message.id).startStandalone()
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_reload.value, removeTail: false, attributedTitle: revertTitle)
            revertItem.attributedTitle = revertTitle
            items.append(revertItem)

            for item in items {
                item.contextObject = data
            }
            return items
        }
        
        if mode.customChatContents?.kind == .welcomeMessages {
            var items: [ContextMenuItem] = []
            if !protected, let textLayout = data.textLayout?.0 {
                items.append(ContextMenuItem(L.chat.contextCopyText, handler: { [weak textLayout] in
                    if let textLayout = textLayout {
                        if !LinkHooks.shared.globalLinkExecutor().copyAttributedString(textLayout.attributedString) {
                            copyToClipboard(textLayout.attributedString.string)
                        }
                    }
                }, itemImage: MenuAnimation.menu_copy.value))
            }
            if canDeleteMessage(data.message, account: account, chatLocation: data.chatLocation, mode: data.chatMode) {
                items.append(ContextMenuItem(L.message.contextDelete, handler: {
                    data.chatInteraction.deleteMessages([data.message.id], nil)
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
            }
            for item in items {
                item.contextObject = data
            }
            return items
        }

        var items:[ContextMenuItem] = []
        var zeroBlock:[ContextMenuItem] = []
        var firstBlock:[ContextMenuItem] = []
        var secondBlock:[ContextMenuItem] = []
        var add_secondBlock:[ContextMenuItem] = []
        var thirdBlock:[ContextMenuItem] = []
        var fourthBlock:[ContextMenuItem] = []
        var fifthBlock:[ContextMenuItem] = []
        var sixBlock:[ContextMenuItem] = []
        var sevenBlock:[ContextMenuItem] = []
        
        

        switch source {
        case let .todo(taskId):
            if let todo = message.media.first as? TelegramMediaTodo {
                
                var items = todo.items

                let taskText = todo.items.first(where: { $0.id == taskId })?.text
                let item = ContextMenuItem(taskText ?? L.chat.contextTodoTaskFallback, handler: {}, itemImage: MenuAnimation.menu_more.value)

                let submenu = ContextMenu()

                let completed = todo.completions.map { $0.id }
                let isCompleted = completed.contains(taskId)

                if let completed = todo.completions.first(where: { $0.id == taskId }), todo.flags.contains(.othersCanComplete) {
                    submenu.addItem(ContextMenuItem(stringForFullDate(timestamp: completed.date), handler: {}, itemImage: MenuAnimation.menu_check_selected.value))
                    submenu.addItem(ContextSeparatorItem())
                }

                if !data.isLogInteraction, todo.flags.contains(.othersCanComplete) || message.author?.id == context.peerId {
                    submenu.addItem(ContextMenuItem(
                        isCompleted ? L.chat.contextTodoUncheck : L.chat.contextTodoCheck,
                        handler: {
                            _ = context.engine.messages.requestUpdateTodoMessageItems(
                                messageId: message.id,
                                completedIds: !isCompleted ? [taskId] : [],
                                incompletedIds: isCompleted ? [taskId] : []
                            ).start()
                        },
                        itemImage: !isCompleted ? MenuAnimation.menu_check.value : MenuAnimation.menu_uncheck.value
                    ))
                }

                submenu.addItem(ContextMenuItem(L.context.copy, handler: {
                    copyToClipboard(taskText ?? "")
                    showModalText(for: context.window, text: L.share.linkCopied)
                }, itemImage: MenuAnimation.menu_copy.value))

                if canEditMessage(message, chatInteraction: chatInteraction, context: context) {
                    submenu.addItem(ContextMenuItem(L.chat.contextTodoEdit, handler: { [weak chatInteraction] in
                        if let chatInteraction {
                            ChatNavigationHooks.shared.showNewTodo(chatInteraction, .edit(message, taskId: taskId), context.window, nil)
                        }
                    }, itemImage: MenuAnimation.menu_edit.value))
                }

                if canEditMessage(message, chatInteraction: chatInteraction, context: context) {
                    submenu.addItem(ContextSeparatorItem())

                    submenu.addItem(ContextMenuItem(L.chat.contextTodoDelete, handler: {
                        items.removeAll(where: { $0.id == taskId })
                        let mediaUpdated = todo.withUpdated(items: items)

                        if items.isEmpty {
                            data.chatInteraction.deleteMessages([data.message.id], nil)
                        } else {
                            verifyAlert(
                                for: context.window,
                                information: L.chat.contextTodoDeleteConfirm,
                                successHandler: { _ in
                                    context.account.pendingUpdateMessageManager.add(
                                        messageId: message.id,
                                        text: "",
                                        media: .update(.message(message: MessageReference(message), media: mediaUpdated)),
                                        entities: nil,
                                        richText: nil,
                                        inlineStickers: [:]
                                    )
                                }
                            )
                        }
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                }
                
                
                item.submenu = submenu
                
                zeroBlock.append(item)
            }
            
        default:
            break
        }
       
        
        if data.canViewAuthor {
            zeroBlock.append(MessageAuthorMenuItem(handler: { [weak chatInteraction] peerId in
                chatInteraction?.openInfo(peerId, false, nil, nil)
            }, messageId: data.message.id, context: context))
        }
        
        if let layout = textLayout?.0, layout.selectedRange.range.location != NSNotFound, layout.selectedRange.range.length > 0, NSMaxRange(layout.selectedRange.range) <= layout.attributedString.length, mode != .pinned, mode != .scheduled, !mode.isSavedMode, mode.customChatContents == nil, entry?.additionalData.translate == nil, entry?.additionalData.summarize == nil, !data.isLogInteraction {
            let selectedRange = layout.selectedRange.range
            firstBlock.append(ContextMenuItem(L.chat.messageContextQuote, handler: {

                let quote_length_max = context.appConfiguration.getGeneralValue("quote_length_max", orElse: 1024)
                guard let textRange = messageTextRange(of: selectedRange, in: layout.attributedString, message: message) else {
                    chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
                    return
                }
                guard textRange.length <= quote_length_max else {
                    alert(for: context.window, info: L.chat.messageContextQuoteLimitExceed)
                    return
                }
                let quoteText = message.text.nsstring.substring(with: textRange)
                let trimmed = trimStringWithEntities(string: quoteText, entities: messageTextEntitiesInRange(entities: message.textEntities?.entities ?? [], range: textRange, onlyQuoteable: true), maxLength: Int(quote_length_max))
                let leading = quoteText.utf16.prefix(while: { $0 == 0x20 || $0 == 0x0A }).count
                let quote = EngineMessageReplyQuote(text: trimmed.string, offset: textRange.location + leading, entities: trimmed.entities, media: message.media.first)
                chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: trimmed.string.isEmpty ? nil : quote, innerSubject: nil))

            }, itemImage: MenuAnimation.menu_quote.value))
        }

        if let adAttribute = data.message.adAttribute {
            
            if adAttribute.sponsorInfo != nil || adAttribute.additionalInfo != nil {
                
                
                let submenu = ContextMenu()
                let subItem = ContextMenuItem(L.chat.messageSponsoredAdvertiser, itemImage: MenuAnimation.menu_channel.value)
                
                if let text = adAttribute.sponsorInfo {
                    submenu.addItem(ContextMenuItem(text, handler: {
                        copyToClipboard(text)
                        showModalText(for: context.window, text: L.context.alertCopied)
                    }, removeTail: false))
                }
                if let text = adAttribute.additionalInfo {
                    if !submenu.items.isEmpty {
                        submenu.addItem(ContextSeparatorItem())
                    }
                    submenu.addItem(ContextMenuItem(text, handler: {
                        copyToClipboard(text)
                        showModalText(for: context.window, text: L.context.alertCopied)
                    }, removeTail: false))
                }
                
             
                
                subItem.submenu = submenu
                
                items.append(subItem)
                
                items.append(ContextSeparatorItem())

            }
            
            if adAttribute.canReport {
                
                if !fromAdPromo {
                    items.append(ContextMenuItem(L.chatMessage.sponsoredAbout, handler: {
                        if let modal = ChatHistoryUIHooks.shared.makeFragmentAdsInfoController(context, message, chatInteraction) {
                            showModal(with: modal, for: context.window)
                        }
                    }, itemImage: MenuAnimation.menu_show_info.value))
                    
                    items.append(ContextSeparatorItem())
                }
               
                
                items.append(ContextMenuItem(L.chatMessage.sponsoredReport, handler: {
                    
                    
                    if fromAdPromo {
                        closeAllModals(window: context.window)
                    }
                    
                    ChatNavigationHooks.shared.reportSponsoredAd(context, adAttribute.opaqueId, {
                        chatInteraction.removeAd(adAttribute.opaqueId)
                    }, context.window)
                }, itemImage: MenuAnimation.menu_restrict.value))
            } else {
                items.append(ContextMenuItem(L.chat.messageSponsoredWhat, handler: {
                    let link = L.chat.messageAdUrl
                    let text = L.chat.messageMenuItemsSponsoredInfo
                    let info = text.replacingOccurrences(of: "[url]", with: "[\(link)](\(link))")
                    let data = ModalAlertData(title: L.chat.messageSponsoredWhat, info: info, alignment: .left, width: 400, showCloseButton: true)
                    showModalAlert(for: context.window, data: data, completion: { _ in })
                }, itemImage: MenuAnimation.menu_report.value))

            }
            
            if !context.premiumIsBlocked {
                items.append(ContextMenuItem(L.chat.contextHideAd, handler: {
                    if context.isPremium, let opaqueId = message.adAttribute?.opaqueId {
                        _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
                        chatInteraction.removeAd(opaqueId)
                        showModalText(for: context.window, text: L.chat.disableAdTooltip)
                    } else {
                        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
                    }
                }, itemImage: MenuAnimation.menu_clear_history.value))
            }
            
             
            
            
            return items
        }
        
        if data.disableSelectAbility, data.chatState == .selecting {
            return []
        }
        
        if messageId.peerId == repliesPeerId, let author = data.message.chatPeer(context.peerId), author.id != context.peerId, !isService {
            let text = author.isUser ? L.chat.contextBlockUser : L.chat.contextBlockGroup
            firstBlock.append(ContextMenuItem(text, handler: {
                let header = author.isUser ? L.chat.contextBlockUserHeader : L.chat.contextBlockGroupHeader
                let info = author.isUser ? L.chat.contextBlockUserInfo(author.displayTitle) : L.chat.contextBlockGroupInfo(author.displayTitle)
                let third = author.isUser ? L.chat.contextBlockUserThird : L.chat.contextBlockGroupThird
                let ok = author.isUser ? L.chat.contextBlockUserOK : L.chat.contextBlockGroupOK
                let cancel = author.isUser ? L.chat.contextBlockUserCancel : L.chat.contextBlockGroupCancel

                verifyAlert(for: context.window, header: header, information: info, ok: ok, cancel: cancel, option: third, optionIsSelected: true, successHandler: { result in
                    switch result {
                    case .thrid:
                        let block: Signal<Never, NoError> = context.blockedPeersContext.add(peerId: author.id) |> `catch` { _ in return .complete() }
                        _ = showModalProgress(signal: combineLatest(context.engine.peers.reportPeerMessages(messageIds: [messageId], reason: .spam, message: ""), block), for: context.window).start()
                    case .basic:
                        _ = showModalProgress(signal: context.blockedPeersContext.add(peerId: author.id), for: context.window).start()
                    }
                })
            }, itemImage: MenuAnimation.menu_restrict.value))
        }

        if data.message.id.namespace == Namespaces.Message.ScheduledCloud, let peer = data.peer, !isService  {
            firstBlock.append(ContextMenuItem(L.chat.contextScheduledSendNow, handler: {
                if data.message.pendingProcessingAttribute != nil {
                    verifyAlert(for: context.window, header: L.chat.videoProccessingSendNowHeader, information: L.chat.videoProccessingSendNowInfo, ok: L.chat.videoProccessingSendNowOK, successHandler: { _ in
                        _ = context.engine.messages.sendScheduledMessageNowInteractively(messageId: messageId).start()
                    })
                } else {
                    _ = context.engine.messages.sendScheduledMessageNowInteractively(messageId: messageId).start()
                }
            }, itemImage: MenuAnimation.menu_send_now.value))

            if data.message.pendingProcessingAttribute == nil {
                firstBlock.append(ContextMenuItem(L.chat.contextScheduledReschedule, handler: {
                    showDateSelector(chatDateSelector(context: context, defaultDate: message.timestamp == scheduleWhenOnlineTimestamp ? Date() : Date(timeIntervalSince1970: TimeInterval(message.timestamp)), repeatPeriod: data.message.scheduleRepeatPeriod, mode: .schedule(peer.id), selectedAt: { date, repeatPeriod in
                        
                        let schedule = Int32(min(date.timeIntervalSince1970, Double(scheduleWhenOnlineTimestamp)))
                        
                        _ = showModalProgress(signal: context.engine.messages.requestEditMessage(messageId: messageId, text: data.message.text, media: .keep, entities: data.message.textEntities, richText: nil, inlineStickers: data.message.associatedMedia, scheduleInfoAttribute: .init(scheduleTime: schedule, repeatPeriod: repeatPeriod)), for: context.window).start()
                   }), for: context.window)
                }, itemImage: MenuAnimation.menu_schedule_message.value))
            }
        }
        
        
        if canReplyMessage(data.message, peerId: data.peerId, chatLocation: data.chatLocation, mode: data.chatMode, threadData: chatInteraction.presentation.threadInfo) && !data.isLogInteraction && !isNonReplyableEphemeral {
            
            let innerSubject: EngineMessageReplyInnerSubject?
            switch source {
            case let .todo(taskId):
                innerSubject = .todoItem(taskId)
            case let .pollOption(opaqueIdentifier):
                innerSubject = .pollOption(opaqueIdentifier)
            default:
                innerSubject = nil
            }

            let replyTitle: String
            if case .pollOption = source {
                replyTitle = L.chatMenu.replyToOption
            } else {
                replyTitle = L.message.contextReply1
            }
            firstBlock.append(ContextMenuItem(replyTitle, handler: {
                data.chatInteraction.setupReplyMessage(data.message, .init(messageId: data.message.id, quote: nil, innerSubject: innerSubject))
            }, itemImage: MenuAnimation.menu_reply.value, keyEquivalent: .cmdr))
        }

        if let action = data.message.media.first as? TelegramMediaAction, case .starGift = action.action {
            firstBlock.append(ContextMenuItem(isIncoming ? L.chat.serviceSendGift(message.peers[message.id.peerId]?.displayTitle ?? "") : L.chat.serviceSendAnother, handler: {
                if let gifting = AppActions.perform(.featureMakeGiftingModal, context, (message.id.peerId, false)) ?? nil {
                    showModal(with: gifting, for: context.window)
                }
            }, itemImage: MenuAnimation.menu_gift.value))
        }

        if #available(macOS 10.15, *), let action = data.message.media.first as? TelegramMediaAction, case let .gramTransfer(_, peerAddress, _, _, _, _) = action.action, context.appConfiguration.getBoolValue("wallet_available", orElse: false), let recipient = chatWalletTransferRecipient(chatPeer: message.peers[message.id.peerId], accountPeerId: context.peerId, peerAddress: peerAddress, normalizeAddress: ChatInputUIHooks.shared.walletHooks.normalizeTransferAddress) {
            firstBlock.append(ContextMenuItem(L.chat.messageMenuItemsSendMoney, handler: {
                showWalletSendMoney(chatInteraction: data.chatInteraction, recipient: recipient, flyIntoChat: false)
            }, itemImage: MenuAnimation.menu_gram.value))
        }
        
        
        if let poll = data.message.anyMedia as? TelegramMediaPoll {
            if !poll.isClosed && isNotFailed {
                if let _ = poll.results.voters?.first(where: {$0.selected}), !poll.isQuiz, !poll.revotingDisabled {
                    let isLoading = data.additionalData.pollStateData.isLoading
                    add_secondBlock.append(ContextMenuItem(L.chat.pollUnvote, handler: {
                        if !isLoading, isNotFailed {
                            data.chatInteraction.vote(messageId, [], true)
                        }
                    }, itemImage: MenuAnimation.menu_retract_vote.value))
                }
                if data.message.forwardInfo == nil {
                    let canClose: Bool = canEditMessage(data.message, chatInteraction: data.chatInteraction, context: context, ignorePoll: true)
                    if canClose {
                        add_secondBlock.append(ContextMenuItem(poll.isQuiz ? L.chat.quizStop : L.chat.pollStop, handler: { [weak chatInteraction] in
                            verifyAlert_button(for: context.window, header: poll.isQuiz ? L.chat.quizStopConfirmHeader : L.chat.pollStopConfirmHeader, information: poll.isQuiz ? L.chat.quizStopConfirmText : L.chat.pollStopConfirmText, ok: L.alert.confirmStop, successHandler: { [weak chatInteraction] _ in
                                chatInteraction?.closePoll(messageId)
                            })
                        }, itemImage: MenuAnimation.menu_stop_poll.value))
                    }
                }
            }
            if poll.results.canViewStats {
                add_secondBlock.append(ContextMenuItem(L.chatMessageMenuItems.viewStats, handler: {
                    LoomScreens.open("message.pollstats", context: context, state: [
                        "peerId": .int(Int(messageId.peerId.toInt64())),
                        "namespace": .int(Int(messageId.namespace)),
                        "id": .int(Int(messageId.id)),
                    ], presentation: .push)
                }, itemImage: MenuAnimation.menu_statistics.value))
            }
//            if let restriction = pollVoteRestrictionMenuText(poll: poll, chatPeer: peer) {
//                sevenBlock.append(ContextMenuItem(restriction, handler: nil, itemImage: MenuAnimation.menu_show_info.value, removeTail: false, overrideWidth: 200))
//            }
            if case let .pollOption(opaqueIdentifier) = source {
                if let option = poll.options.first(where: { $0.opaqueIdentifier == opaqueIdentifier }), let date = option.date {
                    let isPollAuthor = poll.isCreator
                    let isOptionAuthor = option.addedBy == context.peerId
                    let deletePeriod = context.appConfiguration.getGeneralValue("poll_answer_delete_period", orElse: 300)
                    let canOptionAuthorDelete = isOptionAuthor && (context.timestamp - date) < deletePeriod
                    if isPollAuthor || canOptionAuthorDelete {
                        add_secondBlock.append(ContextMenuItem(L.chatMenu.deleteOption, handler: { [weak chatInteraction] in
                            chatInteraction?.deletePollOption(messageId, opaqueIdentifier)
                        }, itemMode: .normal, itemImage: MenuAnimation.menu_delete.value))
                    }
                }
            }
        }
        
        if data.chatLocation.threadMsgId == nil, let peer = peer, peer.isSupergroup {
            if let attr = data.message.threadAttr, attr.count > 0, mode != .scheduled {
                var messageId: MessageId = message.id
                var modeIsReplies = true
                if let source = message.sourceReference {
                    messageId = source.messageId
                    if let peer = message.peers[source.messageId.peerId] {
                        if peer.isChannel {
                            modeIsReplies = false
                        }
                    }
                }
                let text = modeIsReplies ? L.message.contextViewReplies(Int(attr.count)) : L.message.contextViewComments(Int(attr.count))
                secondBlock.append(ContextMenuItem(text, handler: {
                    data.chatInteraction.openReplyThread(messageId, !modeIsReplies, true, modeIsReplies ? .replies(origin: messageId) : .comments(origin: messageId))
                }, itemImage: MenuAnimation.menu_view_replies.value))
            }
        }
        
        var muteTranslate = false
        if let translate = entry?.additionalData.translate {
            switch translate {
            case .loading:
                break
            case let .complete(toLang):
                if let _ = message.translationAttribute(toLang: toLang) {
                    muteTranslate = true
                }
            }
        }
        
        if let richAttribute = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first, mode.customChatContents == nil {
            let (text, entities) = richTextPlainPreview(from: richAttribute.instantPage)
            let language = Translate.detectLanguage(for: text)
            let toLang = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
            if !text.isEmpty, language == nil || !toLang.contains(language!), !muteTranslate, !isService, translateConfig.canTranslate {
                thirdBlock.append(ContextMenuItem(L.chat.contextTranslate, handler: {
                    let translationContext = messageTranslationAnalyticsContext(data.message, chatInteraction: data.chatInteraction, inherited: translationOrigin)
                    let presentation = translationContext.beginPresentation()
                    defer { presentation.end() }
                    if let modal = ChatHistoryUIHooks.shared.makeTranslateModalObserved(context, language, appAppearance.languageCode, text, entities, source: .richMessage(message.id, richAttribute.instantPage), analyticsContext: translationContext, onToneChanged: { tone in
                        data.chatInteraction.setTranslateTone(tone)
                    }, translateEntireChat: {
                        data.chatInteraction.translateTo(appAppearance.languageCode)
                    }) {
                        showModal(with: modal, for: context.window)
                    }
                    data.chatInteraction.enableTranslatePaywall()
                }, itemImage: MenuAnimation.menu_translate.value))
            }
        }

        if let poll = message.media.first as? TelegramMediaPoll, mode.customChatContents == nil, data.textLayout?.0?.selectedRange.hasSelectText != true {
            var text = poll.text
            var entities: [MessageTextEntity] = []
            entities.append(contentsOf: poll.textEntities)
            text += "\n"
            
            for option in poll.options {
                text += "\n🔘 \(option.text)"
                for entity in option.entities {
                    var current = entity
                    current.range = entity.range.lowerBound + text.length - option.text.length ..< entity.range.upperBound + text.length - option.text.length
                    entities.append(current)
                }
            }
            let language = Translate.detectLanguage(for: text)
                        
            let toLang = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
            if language == nil || !toLang.contains(language!), !muteTranslate, !isService, translateConfig.canTranslate {
                _ = peer?.canSendMessage(data.chatMode.isThreadMode) == true
                thirdBlock.append(ContextMenuItem(L.chat.contextTranslate, handler: {
                    let translationContext = messageTranslationAnalyticsContext(data.message, chatInteraction: data.chatInteraction, inherited: translationOrigin)
                    let presentation = translationContext.beginPresentation()
                    defer { presentation.end() }
                    if let modal = ChatHistoryUIHooks.shared.makeTranslateModalObserved(context, language, appAppearance.languageCode, text, entities, source: .poll(message.id), analyticsContext: translationContext, onToneChanged: { tone in
                        data.chatInteraction.setTranslateTone(tone)
                    }, translateEntireChat: {
                        data.chatInteraction.translateTo(appAppearance.languageCode)
                    }) {
                        showModal(with: modal, for: context.window)
                    }
                    data.chatInteraction.enableTranslatePaywall()
                }, itemImage: MenuAnimation.menu_translate.value))
            }
        }

    //    if !data.message.isCopyProtected() {
        if let textLayout = data.textLayout?.0, (mode.customChatContents == nil || mode.customChatContents?.kind.allowsTextCopy == true), data.peer?.isSecretChat == false {
            
            if !textLayout.selectedRange.hasSelectText {
                let text = message.text
                let entities = message.textEntities?.entities ?? []
                let language = Translate.detectLanguage(for: text)

                let toLang = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
                // Rich messages get their own Translate item above (flattened preview + translateRichMessage) —
                // skip the plain-text item so the menu doesn't offer two.
                let isRichMessage = message.attributes.contains(where: { $0 is RichTextMessageAttribute })
                if !isRichMessage, !(message.media.first is TelegramMediaPoll), language == nil || !toLang.contains(language!), !muteTranslate, !isService, translateConfig.canTranslate {
                    thirdBlock.append(ContextMenuItem(L.chat.contextTranslate, handler: {
                        let translationContext = messageTranslationAnalyticsContext(data.message, chatInteraction: data.chatInteraction, inherited: translationOrigin)
                        let presentation = translationContext.beginPresentation()
                        defer { presentation.end() }
                        if let modal = ChatHistoryUIHooks.shared.makeTranslateModalObserved(context, language, appAppearance.languageCode, text, entities, source: .message(messageId), analyticsContext: translationContext, onToneChanged: { tone in
                            data.chatInteraction.setTranslateTone(tone)
                        }, translateEntireChat: {
                            data.chatInteraction.translateTo(appAppearance.languageCode)
                        }) {
                            showModal(with: modal, for: context.window)
                        }
                        data.chatInteraction.enableTranslatePaywall()
                    }, itemImage: MenuAnimation.menu_translate.value))
                }

                if let entry {
                    for message in entry.messages {
                        if let _ = message.summarizeAttribute {
                            if entry.additionalData.summarize == nil {
                                thirdBlock.append(ContextMenuItem(L.chat.contextSummarize, handler: {
                                    data.chatInteraction.summarize(message)
                                }, itemImage: MenuAnimation.menu_collapse.value))
                            }
                            break
                        }
                    }
                }
                
                
                if !protected {
                    if let richAttribute = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first {
                        var translatedPage: InstantPage?
                        if let translate = entry?.additionalData.translate, case let .complete(toLang) = translate {
                            translatedPage = message.translationAttribute(toLang: toLang)?.instantPage
                        }
                        let page = translatedPage ?? richAttribute.fullInstantPage ?? richAttribute.instantPage
                        let (richText, _) = richTextPlainPreview(from: page)
                        if !richText.isEmpty {
                            let isTranslated = translatedPage != nil
                            thirdBlock.append(ContextMenuItem(L.chat.contextCopyText, handler: {
                                copyRichTextMessage(message, text: richText, page: page, isTranslated: isTranslated)
                            }, itemImage: MenuAnimation.menu_copy.value, keyEquivalent: .cmdc))
                        }
                    } else {
                        thirdBlock.append(ContextMenuItem(L.chat.contextCopyText, handler: { [weak textLayout] in
                            if let textLayout = textLayout {
                                if !LinkHooks.shared.globalLinkExecutor().copyAttributedString(textLayout.attributedString) {
                                    copyToClipboard(textLayout.attributedString.string)
                                }
                            }
                        }, itemImage: MenuAnimation.menu_copy.value, keyEquivalent: .cmdc))
                    }
                }
                
                
            } else {
                if !protected, data.textLayout?.1 != nil, let entry,
                   let targets = ChatTranslatedHashtags.copyTargets(in: textLayout.attributedString, range: textLayout.selectedRange.range, message: message, entry: entry) {
                    let title = ChatHistoryLink.copyContextText(from: .hashtag)
                    if targets.count == 1 {
                        thirdBlock.append(ContextMenuItem(title, handler: { copyToClipboard(targets[0]) }, itemImage: MenuAnimation.menu_copy.value))
                    } else {
                        let item = ContextMenuItem(title, itemImage: MenuAnimation.menu_copy.value)
                        item.submenu = ChatTranslatedHashtags.menu(targets, action: copyToClipboard)
                        thirdBlock.append(item)
                    }
                } else if let linkType = data.textLayout?.1, !protected {
                    let text = ChatHistoryLink.copyContextText(from: linkType)
                    thirdBlock.append(ContextMenuItem(text, handler: { [weak textLayout] in
                        if let textLayout = textLayout, let range = textLayout.attributedString.range.intersection(textLayout.selectedRange.range), range.length > 0 {
                            let attr = textLayout.attributedString.mutableCopy() as! NSMutableAttributedString

                            var effectiveRange = range
                            let selectedText = attr.attributedSubstring(from: range)
                            
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.declareTypes([.string], owner: textLayout)
                            let attribute = selectedText.attribute(TextInputAttributes.textUrl, at: 0, effectiveRange: &effectiveRange)
                            if let attribute = attribute as? TextInputTextUrlAttribute {
                                pb.setString(attribute.url.isEmpty ? selectedText.string : attribute.url, forType: .string)
                            } else {
                                pb.setString(selectedText.string, forType: .string)
                            }
                        }
                        
                    }, itemImage: MenuAnimation.menu_copy.value))
                } else if !protected {
                    let attr = textLayout.attributedString.mutableCopy() as! NSMutableAttributedString
                    attr.enumerateAttributes(in: attr.range, options: [], using: { data, range, _ in
                        if let value = data[TextInputAttributes.embedded] as? InlineStickerItem {
                            switch value.source {
                            case let .attribute(value):
                                attr.replaceCharacters(in: range, with: value.emoji)
                            default:
                                break
                            }
                        }
                    })
                    if let range = attr.range.intersection(textLayout.selectedRange.range) {
                        let selectedText = attr.attributedSubstring(from: range)
                        
                        let state = ChatTextInputState(attributedText: selectedText, selectionRange: 0..<0)
                        let entities = state.messageTextEntities()

                        let text = state.inputText
                        let language = Translate.detectLanguage(for: text)
                        let toLang = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
                        
                        
                        if language == nil || !toLang.contains(language!), !muteTranslate, !isService, translateConfig.canTranslate {
                            _ = peer?.canSendMessage(data.chatMode.isThreadMode) == true
                            thirdBlock.append(ContextMenuItem(L.chat.contextTranslate, handler: {
                                let translationContext = messageTranslationAnalyticsContext(data.message, chatInteraction: data.chatInteraction, inherited: translationOrigin)
                                let presentation = translationContext.beginPresentation()
                                defer { presentation.end() }
                                if let modal = ChatHistoryUIHooks.shared.makeTranslateModalObserved(context, language, appAppearance.languageCode, text, entities, source: .selectedText, analyticsContext: translationContext, onToneChanged: { tone in
                                    data.chatInteraction.setTranslateTone(tone)
                                }, translateEntireChat: {
                                    data.chatInteraction.translateTo(appAppearance.languageCode)
                                }) {
                                    showModal(with: modal, for: context.window)
                                }
                                data.chatInteraction.enableTranslatePaywall()
                            }, itemImage: MenuAnimation.menu_translate.value))
                        }
                        thirdBlock.append(ContextMenuItem(L.chat.copySelectedText, handler: { [weak textLayout] in
                            if let textLayout = textLayout, let range = textLayout.attributedString.range.intersection(textLayout.selectedRange.range), range.length > 0 {
                                let attr = textLayout.attributedString
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.declareTypes([.string], owner: textLayout)
                                var effectiveRange = range
                                let selectedText = attr.attributedSubstring(from: range)
                                let isCopied = LinkHooks.shared.globalLinkExecutor().copyAttributedString(selectedText)
                                if !isCopied {
                                    let attribute = attr.attribute(NSAttributedString.Key.link, at: range.location, effectiveRange: &effectiveRange)
                                    if let attribute = attribute as? ChatHistoryInAppLinkValue {
                                        pb.setString(attribute.link.isEmpty ? selectedText.string : attribute.link, forType: .string)
                                    } else {
                                        pb.setString(selectedText.string, forType: .string)
                                    }
                                }
                            }
                        }, itemImage: MenuAnimation.menu_copy.value, keyEquivalent: .cmdc))

                    }
                }
            }
        }
        if let state = data.message.audioTranscription {
            if !state.text.isEmpty && !state.isPending {
                let text = state.text
                let language = Translate.detectLanguage(for: text)
                let toLang = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
                if language == nil || !toLang.contains(language!), !isService, translateConfig.canTranslate {
                    _ = peer?.canSendMessage(data.chatMode.isThreadMode) == true
                    thirdBlock.append(ContextMenuItem(L.chat.contextTranslate, handler: {
                        let translationContext = messageTranslationAnalyticsContext(data.message, chatInteraction: data.chatInteraction, inherited: translationOrigin)
                        let presentation = translationContext.beginPresentation()
                        defer { presentation.end() }
                        if let modal = ChatHistoryUIHooks.shared.makeTranslateModalObserved(context, language, appAppearance.languageCode, text, [], source: .transcription(messageId), analyticsContext: translationContext, onToneChanged: { tone in
                            data.chatInteraction.setTranslateTone(tone)
                        }, translateEntireChat: {
                            data.chatInteraction.translateTo(appAppearance.languageCode)
                        }) {
                            showModal(with: modal, for: context.window)
                        }
                        data.chatInteraction.enableTranslatePaywall()
                    }, itemImage: MenuAnimation.menu_translate.value))
                }
            }
        }

        if let copyLinkKind = chatMessageCopyLinkKind(messageId: messageId, peer: peer, getPeer: { message.peers[$0] }, isService: isService), isNotFailed, !message.isScheduledMessage {
            thirdBlock.append(ContextMenuItem(L.messageContext.copyMessageLink1, handler: {
                let isThread = copyLinkKind != .directMessages && data.chatLocation.threadMsgId != nil
                _ = showModalProgress(signal: context.engine.messages.exportMessageLink(peerId: messageId.peerId, messageId: messageId, isThread: isThread), for: context.window).start(next: { exportedLink in
                    guard var link = chatMessageCopyLink(exportedLink: exportedLink, messageId: messageId, kind: copyLinkKind) else {
                        return
                    }
                    if case let .pollOption(opaqueIdentifier) = source {
                        let optionBase64 = opaqueIdentifier.base64EncodedString().trimmingCharacters(in: CharacterSet(charactersIn: "="))
                        link += link.contains("?") ? "&option=\(optionBase64)" : "?option=\(optionBase64)"
                    }
                    copyToClipboard(link)
                    data.chatInteraction.reportFeedEvent?(messageId, .forward(.copyLink))
                    if copyLinkKind == .directMessages {
                        showModalText(for: context.window, text: L.context.alertCopyPrivate)
                    } else {
                        showSuccess(window: context.window)
                    }
                })
            }, itemImage: MenuAnimation.menu_copy_link.value))
        }
        
        if canEditMessage(data.message, chatInteraction: data.chatInteraction, context: context), !isService {
            let edit = ContextMenuItem(L.message.contextEdit, handler: {
                data.chatInteraction.beginEditingMessage(data.message)
            }, itemImage: MenuAnimation.menu_edit.value, keyEquivalent: .cmde)
            
            if let groupped = data.groupped, groupped.count > 1, let media = message.media.first as? TelegramMediaFile {
                if !media.isVideo {
                    let menu = ContextMenu()
                    for message in groupped {
                        if let fileName = message.file?.fileName {
                            menu.addItem(ContextMenuItem(fileName, handler: {
                                data.chatInteraction.beginEditingMessage(message)
                            }))
                        }
                    }
                    edit.submenu = menu
                }
            }
            
            secondBlock.append(edit)
            
            
        }
        
        if let media = data.message.media.first as? TelegramMediaTodo {
            let optionsLimit = Int(context.appConfiguration.getGeneralValue("todo_items_max", orElse: 30))
            if data.message.author?.id == context.peerId || media.flags.contains(.othersCanAppend), media.items.count < optionsLimit {
                secondBlock.append(ContextMenuItem(L.chat.contextMenuAddTask, handler: {
                    data.chatInteraction.appendTask(data.message)
                }, itemImage: MenuAnimation.menu_add.value, locked: !context.isPremium))
            }
        }
        
        if !data.message.isScheduledMessage, let peer = peer, !peer.isDeleted, isNotFailed, data.peerId == data.message.id.peerId, !isService, mode.customChatContents == nil, !isNonReplyableEphemeral {

            let needUnpin = data.message.tags.contains(.pinned)
            let pinAndOld: Bool
            if let pinnedMessage = data.pinnedMessage, let last = pinnedMessage.others.last {
                pinAndOld = last > data.message.id
            } else {
                pinAndOld = false
            }
            let pinText = data.message.tags.contains(.pinned) ? L.message.contextUnpin : L.message.contextPin
            
            let pinImage = data.message.tags.contains(.pinned) ? MenuAnimation.menu_unpin.value : MenuAnimation.menu_pin.value
            
            let canSendMessage = peer.canSendMessage(data.chatMode.isThreadMode || data.chatMode.isTopicMode, media: data.message.media.first, threadData: data.chatInteraction.presentation.threadInfo)

            if let peer = peer as? TelegramChannel, peer.hasPermission(.pinMessages) || (peer.isChannel && peer.hasPermission(.editAllMessages)), canSendMessage {
                if isNotFailed {
                    if !data.chatMode.isThreadMode, (needUnpin || data.chatMode != .pinned) {
                        secondBlock.append(ContextMenuItem(pinText, handler: {
                            if peer.isSupergroup, !needUnpin {
                                let info = pinAndOld ? L.chat.confirmPinOld : L.message.contextConfirmPin1
                                
                                verifyAlert(for: context.window, information: info, ok:  L.message.contextPin, option: pinAndOld ? nil : L.message.contextConfirmNotifyPin, successHandler: { result in
                                    data.chatInteraction.updatePinned(data.message.id, needUnpin, result != .thrid, false)
                                })
                            } else {
                                data.chatInteraction.updatePinned(data.message.id, needUnpin, true, false)
                            }
                        }, itemImage: pinImage))
                    }
                }
            } else if data.message.id.peerId == context.peerId {
                secondBlock.append(ContextMenuItem(pinText, handler: {
                    data.chatInteraction.updatePinned(data.message.id, needUnpin, true, false)
                }, itemImage: pinImage))
            } else if let peer = peer as? TelegramGroup, peer.canPinMessage, (needUnpin || data.chatMode != .pinned) {
                secondBlock.append(ContextMenuItem(pinText, handler: {
                    if !needUnpin {
                        verifyAlert(for: context.window, information: pinAndOld ? L.chat.confirmPinOld : L.message.contextConfirmPin1, ok: L.message.contextPin, option: pinAndOld ? nil : L.message.contextConfirmNotifyPin, successHandler: { result in
                            data.chatInteraction.updatePinned(data.message.id, needUnpin, result == .thrid, false)
                        })
                    } else {
                        data.chatInteraction.updatePinned(data.message.id, needUnpin, false, false)
                    }
                }, itemImage: pinImage))
            } else if data.canPinMessage, let peer = data.peer, (needUnpin || data.chatMode != .pinned) {
                secondBlock.append(ContextMenuItem(pinText, handler: {
                    if !needUnpin {
                        verifyAlert(for: context.window, information: pinAndOld ? L.chat.confirmPinOld : L.message.contextConfirmPin1, ok: L.message.contextPin, option: L.chat.confirmPinFor(peer.displayTitle), optionIsSelected: false, successHandler: { result in
                            data.chatInteraction.updatePinned(data.message.id, needUnpin, false, result != .thrid)
                        })
                    } else {
                        data.chatInteraction.updatePinned(data.message.id, needUnpin, false, false)
                    }
                }, itemImage: pinImage))
            }
        }
        
        if canForwardMessage(data.message, chatInteraction: data.chatInteraction), !isService {
            let msgs = useGroupIfNeeded ? (data.groupped ?? [data.message]) : [data.message]
            let forwardingAction = ChatForwardMenuAction(chatInteraction: chatInteraction, sources: [data.message] + msgs)
            let forwardItem = ContextMenuItem(L.message.contextForward, handler: {
                forwardingAction.openPicker(messages: msgs, entry: .messageMenu)
            }, itemImage: MenuAnimation.menu_forward.value)
            let forwardMenu = ContextMenu()
            let lookup = source.forwardMessageLookup(chatInteraction.getMessages)
            let forwardObject = ChatHistoryUIHooks.shared.makeForwardMessagesObjectObserved(context, [data.message], useGroupIfNeeded, lookup, analyticsContext: forwardingAction.analyticsContext)

            let recent = data.recentUsedPeers.filter {
                $0.id != context.peerId && $0.canSendMessage(media: message.media.first) && !$0.isDeleted
            }.prefix(5)
            let recentIds = Set(recent.map { $0.id })

            let favorite = data.favoritePeers.filter {
                !recentIds.contains($0.id)
                && $0.id != context.peerId
                && $0.canSendMessage(media: message.media.first)
                && !$0.isDeleted
            }.prefix(5)
            let excludedIds = recentIds.union(favorite.map { $0.id })

            let dialogs = data.dialogs.reversed().filter {
                !excludedIds.contains($0.id)
                    && $0.id != context.peerId
                    && $0.canSendMessage(media: message.media.first)
                    && !$0.isDeleted
            }.prefix(5)
            
            var items:[ContextMenuItem] = []
            
            
            func makeItem(_ peer: Peer) -> ContextMenuItem {
                let title = peer.id == context.peerId ? L.peer.savedMessages : peer.displayTitle.prefixWithDots(20)
                let item = ReactionPeerMenu(title: title, handler: {
                    if !peer.isCommunity {
                        forwardingAction.forward(forwardObject, peerId: peer.id, threadId: nil)
                    }
                }, peer: peer, context: context, reaction: nil, message: message, destination: .forward(callback: { destinationPeerId, threadId in
                    forwardingAction.forward(forwardObject, peerId: destinationPeerId, threadId: threadId)
                }, canSelect: { destinationPeer in
                    return !destinationPeer.isCommunity && forwardObject.possibilityPerformTo(destinationPeer)
                }))

                
                return item
            }
            
            
            items.append(makeItem(data.accountPeer))
            if !recent.isEmpty || !dialogs.isEmpty || !favorite.isEmpty {
                items.append(ContextSeparatorItem())
            }
            for peer in recent {
                if peer.id.namespace != Namespaces.Peer.SecretChat {
                    items.append(makeItem(peer))
                }
            }
            if !recent.isEmpty {
                items.append(ContextSeparatorItem())
            }
            for peer in favorite {
                items.append(makeItem(peer))
            }
            if (!favorite.isEmpty || !recent.isEmpty) && !dialogs.isEmpty {
                items.append(ContextSeparatorItem())
            }
            for peer in dialogs {
                if peer.id.namespace != Namespaces.Peer.SecretChat {
                    items.append(makeItem(peer))
                }
            }
            if !items.isEmpty {
                
                if !data.folders.isEmpty {
                    items.append(ContextSeparatorItem())
                    let folders = ContextMenuItem(L.chat.contextFolders, itemImage: MenuAnimation.menu_folder.value)
                    
                    let folderSubmenu = ContextMenu()
                    for folder in data.folders {
                        let item = ContextMenuItem(ChatHistoryUIHooks.shared.chatListFilterTitle(folder), itemImage: ChatHistoryUIHooks.shared.folderEmoticonDrawable(FolderIcon(folder).emoticon).value)
                        let submenu = ContextMenu()
                        submenu.asyncItemsProvider = { [weak item] completion in
                            return (data.folderPeers(folder) |> deliverOnMainQueue).start(next: { peers in
                                if peers.isEmpty, let item {
                                    item.submenu = nil
                                    item.redraw?()
                                }
                                completion(peers.map { makeItem($0) })
                            })
                        }
                        item.submenu = submenu
                        folderSubmenu.addItem(item)
                    }
                    folders.submenu = folderSubmenu
                    items.append(folders)
                }
                
                let more = ContextMenuItem(L.chat.contextForwardMore, handler: {
                    forwardingAction.openPicker(messages: msgs, entry: .moreMenu)
                }, itemImage: MenuAnimation.menu_more.value)
                items.append(more)
            }
            for item in items {
                forwardMenu.addItem(item)
            }
           
            if data.chatInteraction.mode.customChatContents?.canForwardMessages != true {
                forwardItem.submenu = forwardMenu
            }
            secondBlock.append(forwardItem)
        }
        /*
         else if data.message.id.peerId.namespace == Namespaces.Peer.SecretChat, !data.message.containsSecretMedia {
             secondBlock.append(ContextMenuItem(strings().messageContextShare, handler: {
                 if let data = data {
                     data.chatInteraction.forwardMessages([data.message.id])
                 }
             }))
         }
         */

        
        
        if data.chatLocation.threadMsgId != data.message.id, !isService, message.pendingProcessingAttribute == nil, !isEphemeralNamespace {
            secondBlock.append(ContextMenuItem(L.message.contextSelect, handler: {
                let targetIds = ChatMenuItemsData.selectTargets(message: data.message, group: entry?.messages, useGroupIfNeeded: useGroupIfNeeded)
                data.chatInteraction.withToggledSelectedMessage({
                    $0.withSelectedMessages(targetIds)
                })
            }, itemImage: MenuAnimation.menu_select_messages.value))
        }
        
        if let channel = data.message.peers[message.id.peerId] as? TelegramChannel, channel.isChannel, !isService {
            var views: Int = 0
            for attribute in message.attributes {
                if let attribute = attribute as? ViewCountMessageAttribute {
                    views = attribute.count
                }
            }
            
            if let cachedData = data.cachedData as? CachedChannelData, views >= 100 {
                if cachedData.flags.contains(.canViewStats) {
                    thirdBlock.append(ContextMenuItem.init(L.chat.contextViewStatistics, handler: {
                        let origin = chatInteraction.captureAnalyticsContext(sourcePeerId: messageId.peerId)
                        ChatNavigationHooks.shared.pushMessageStatsObserved(context, data.message, analyticsContext: origin)
                    }, itemImage: MenuAnimation.menu_statistics.value))
                }
            }
        }
        
     
        
        let photoMessages = selectedMessages.isEmpty ? data.groupped ?? [] : selectedMessages
        let photos = ChatPhotoSaveAction.items(from: photoMessages, cachedData: data.cachedData)
        if photos.count > 1 {
            let title = selectedMessages.isEmpty ? L.chat.contextSaveAllPhotos : L.chat.contextSaveSelectedPhotos
            thirdBlock.append(ContextMenuItem(title, handler: {
                ChatPhotoSaveAction.save(photos.map { $0.message }, chatInteraction: chatInteraction)
            }, itemImage: MenuAnimation.menu_save_as.value))
        }

        if let resourceData = data.resourceData, !protected {
            if let file = data.file {
                if file.isVideo && file.isAnimated {
                    if data.recentMedia.contains(where: {$0.media.id == file.fileId}) {
                        thirdBlock.append(ContextMenuItem(L.message.contextRemoveGif, handler: {
                            showModalText(for: context.window, text: L.chat.contextGifRemoved)
                            _ = removeSavedGif(postbox: account.postbox, mediaId: file.fileId).start()
                        }, itemImage: MenuAnimation.menu_remove_gif.value))
                    } else {
                        thirdBlock.append(ContextMenuItem(L.message.contextSaveGif, handler: {
                            
                            let limit = context.isPremium ? context.premiumLimits.saved_gifs_limit_premium : context.premiumLimits.saved_gifs_limit_default
                            if limit <= data.savedGifsCount, !context.isPremium, !context.premiumIsBlocked {
                                showModalText(for: context.window, text: L.chat.contextFavoriteGifsLimitInfo("\(context.premiumLimits.saved_gifs_limit_premium)"), title: L.chat.contextFavoriteGifsLimitTitle, callback: { value in
                                    AppActions.perform(.featureShowPremiumLimit, context, (.savedGifs, nil))
                                })
                            } else {
                                showModalText(for: context.window, text: L.chat.contextGifAdded)
                            }
                            _ = addSavedGif(postbox: account.postbox, fileReference: FileMediaReference.message(message: MessageReference(data.message), media: file)).start()
                        }, itemImage: MenuAnimation.menu_add_gif.value))
                    }
                }
                if file.isSticker, let saved = data.isStickerSaved {
                    
                    if let reference = file.stickerReference {
                        thirdBlock.append(ContextMenuItem(L.context.viewStickerSet, handler: {
                            if let preview = ChatMediaUIHooks.shared.makeStickerPackPreview(context, peerId, [.stickers(reference)]) {
                                showModal(with: preview, for: context.window)
                            }
                        }, itemImage: MenuAnimation.menu_view_sticker_set.value))
                    }
                    
                    let image = saved ? MenuAnimation.menu_remove_from_favorites.value : MenuAnimation.menu_add_to_favorites.value
                    thirdBlock.append(ContextMenuItem(!saved ? L.chat.contextAddFavoriteSticker : L.chat.contextRemoveFavoriteSticker, handler: {
                        if !saved {
                            let limit = context.isPremium ? context.premiumLimits.stickers_faved_limit_premium : context.premiumLimits.stickers_faved_limit_default
                            if limit <= data.savedStickersCount, !context.isPremium, !context.premiumIsBlocked {
                                showModalText(for: context.window, text: L.chat.contextFavoriteStickersLimitInfo("\(context.premiumLimits.stickers_faved_limit_premium)"), title: L.chat.contextFavoriteStickersLimitTitle, callback: { value in
                                    AppActions.perform(.featureShowPremiumLimit, context, (.faveStickers, nil))
                                })
                            } else {
                                showModalText(for: context.window, text: L.chat.contextStickerAddedToFavorites)
                            }
                            _ = addSavedSticker(postbox: account.postbox, network: account.network, file: file).start()
                        } else {
                            showModalText(for: context.window, text: L.chat.contextStickerRemovedFromFavorites)
                            _ = removeSavedSticker(postbox: account.postbox, mediaId: file.fileId).start()
                        }
                    }, itemImage: image))
                }
                
                if resourceData.complete {
                    if let file = data.file, file.isMusic || file.isVoice, let list = data.notifications {
                        let settings = NotificationSoundSettings.extract(from: context.appConfiguration)
                        let size = file.size ?? 0
                        let contains = list.sounds.contains(where: { $0.file.fileId.id == file.fileId.id })
                        let duration = file.duration ?? 0
                        if size < settings.maxSize, Int(duration) < settings.maxDuration, list.sounds.count < settings.maxSavedCount, !contains {
                            thirdBlock.append(ContextMenuItem(L.chat.contextSaveRingtoneAdd, handler: {
                                let signal = context.engine.peers.saveNotificationSound(file: .message(message: .init(message), media: file))
                                _ = showModalProgress(signal: signal, for: context.window).start(error: { error in
                                    alert(for: context.window, info: L.unscoped.unknownError)
                                }, completed: {
                                    showModalText(for: context.window, text: L.chat.contextSaveRingtoneAddSuccess)
                                })
                                
                            }, itemImage: MenuAnimation.menu_note_download.value))
                        } else if contains {
                            thirdBlock.append(ContextMenuItem(L.chat.contextSaveRingtoneRemove, handler: {
                                let signal = context.engine.peers.removeNotificationSound(file: .message(message: .init(message), media: file))
                                _ = showModalProgress(signal: signal, for: context.window).start(error: { error in
                                    alert(for: context.window, info: L.unscoped.unknownError)
                                }, completed: {
                                    showModalText(for: context.window, text: L.chat.contextSaveRingtoneRemoveSuccess)
                                })

                            }, itemImage: MenuAnimation.menu_note_slash.value))
                        }
                    }
                }

                if !data.isMediaStory, data.message.pendingProcessingAttribute == nil {
                    thirdBlock.append(messageFileSaveMenuItem(file: file, context: context, message: message, title: L.chat.contextSaveMedia, keyEquivalent: .cmds))
                }

            } else if let image = data.image, !data.isMediaStory {
                if let resourceData = data.resourceData, resourceData.complete {
                    let text = L.chat.contextCopyMedia
                    thirdBlock.append(ContextMenuItem(text, handler: {
                        copyImageToPasteboard(path: resourceData.storagePath) { copied in
                            if copied {
                                showModalText(for: context.window, text: L.context.alertCopied)
                            }
                        }
                    }, itemImage: MenuAnimation.menu_copy_media.value, keyEquivalent: .cmdc))
                }
                thirdBlock.append(ContextMenuItem(L.chat.contextSaveMedia, handler: {
                    saveImageAs(image, context: context, message: message)
                }, itemImage: MenuAnimation.menu_save_as.value, keyEquivalent: .cmds))
            }
        }
        
        if (MessageReadMenuItem.canViewReadStats(message: data.message, chatInteraction: data.chatInteraction, appConfig: appConfiguration)), data.isRead, !data.isLogInteraction {
            fourthBlock.append(MessageReadMenuItem(context: context, chatInteraction: data.chatInteraction, message: message, availableReactions: data.availableReactions))
        }
        
        
        if let peer = peer, peer.isChannel, !peer.isAdmin {
            let userCanFactCheck = context.appConfiguration.getBoolValue("can_edit_factcheck", orElse: false)
            
            if canFactCheck(message), userCanFactCheck {
                fifthBlock.append(ContextMenuItem(L.factCheck.contextEdit, handler: {
                    LoomScreens.open(
                        "chat.fact_check",
                        context: context,
                        state: FactCheckLoomLibrary.state(context: context, message: message),
                        native: ["messageId": message.id],
                        presentation: .modal
                    )
                }, itemImage: MenuAnimation.menu_verification.value))
            }
        }
        
        if canReportMessage(data.message, context), data.chatMode != .pinned, !data.isLogInteraction {
            
            let reportItem = ContextMenuItem(L.message.contextReport, handler: {
                let isBotInvite = message.media.contains(where: {
                    if let action = $0 as? TelegramMediaAction, case .botInvite = action.action {
                        return true
                    }
                    return false
                })
                if isBotInvite, let settings = chatInteraction.presentation.peerStatus?.peerStatusSettings, settings.botInviterId != nil, settings.flags.contains(.canReport) {
                    chatInteraction.reportBotInvitationSpam()
                } else {
                    ChatNavigationHooks.shared.reportMessages(context, [message.id], L.report.complicatedMessageTitle)
                }
            }, itemImage: MenuAnimation.menu_report.value)
                        
            fifthBlock.append(reportItem)
        }
        if chatInteraction.isLogInteraction, let channel = chatInteraction.peer as? TelegramChannel, let author = message.author ?? message.effectiveAuthor {
            fifthBlock.append(contentsOf: ChatHistoryUIHooks.shared.participantModerationMenuItems(context, channel, author, nil))
        }
        
        if data.updatingMessageMedia[messageId] != nil {
            fifthBlock.append(ContextMenuItem(L.chat.contextCancelEditing, handler: {
                account.pendingUpdateMessageManager.cancel(messageId: messageId)
            }, itemImage: MenuAnimation.menu_clear_history.value))
        }

        if canDeleteMessage(data.message, account: account, chatLocation: data.chatLocation, mode: data.chatMode), !data.isLogInteraction {
            fifthBlock.append(ContextMenuItem(L.message.contextDelete, handler: {
                data.chatInteraction.deleteMessages([data.message.id], nil)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        }
        
        if data.isLogInteraction {
            if let adminLog = entry?.additionalData.eventLog {
                let config = ChatHistoryUIHooks.shared.antiSpamBotConfiguration(context.appConfiguration)
                if adminLog.peerId == config.antiSpamBotId {
                    firstBlock.append(ContextMenuItem(L.chat.contextReportFalsePositive, handler: {
                        
                        _ = context.engine.peers.reportAntiSpamFalsePositive(peerId: message.id.peerId, messageId: message.id).start()
                        
                        showModalText(for: context.window, text: L.chat.contextReportFalsePositiveThanks)
                        
                    }, itemImage: MenuAnimation.menu_report_false_positive.value))
                }
            }
        }
        
        #if BETA || DEBUG
        if let mediaId = message.media.first?.id, !data.isLogInteraction {
            fifthBlock.append(ContextSeparatorItem())
            fifthBlock.append(ContextMenuItem("Copy Media Id (dev)", handler: {
                copyToClipboard("\(mediaId.id)")
                showModalText(for: context.window, text: "Copied")
            }, itemMode: .normal, itemImage: MenuAnimation.menu_copy.value))
            
            
           
        }
        #endif
        
        
        if let attr = message.textEntities, !isService {
            var references: [StickerPackReference] = attr.entities.compactMap({ value in
                if case let .CustomEmoji(reference, _) = value.type {
                    return reference
                } else {
                    return nil
                }
            })
            
            references += message.associatedMedia.compactMap {
                ($0.value as? TelegramMediaFile)?.emojiReference
            }
            references = references.uniqueElements
            
            let sources: [ChatMediaStickerPackPreviewSource] = references.map {
                .emoji($0)
            }
            
            if !sources.isEmpty {
                
                let text = L.chat.contextMessageContainsEmoji(sources.count)
                
                let item = MessageContainsPacksMenuItem(title: text, handler: {
                    if let preview = ChatMediaUIHooks.shared.makeStickerPackPreview(context, peerId, sources) {
                        showModal(with: preview, for: context.window)
                    }
                }, packs: references, context: context)
                
                sixBlock.append(item)
            }
        }
        
        if !isService, let edited = message.editedAttribute {
            
            let message_primary_edited_date = context.appConfiguration.getBoolValue("message_primary_edited_date", orElse: false)
            
            let string: String
            let result: String
            if message_primary_edited_date {
                string = stringForRelativeTimestamp(relativeTimestamp: message.timestamp, relativeTo: context.timestamp)
                result = L.chatMessageMenu.sentAt(string)
            } else {
                string = stringForRelativeTimestamp(relativeTimestamp: edited.date, relativeTo: context.timestamp)
                result = L.chat.contextEditedAt(string)
            }
            sevenBlock.append(ContextMenuItem(result, itemImage: MenuAnimation.menu_edited.value))
        }
        
        
        if message.pendingProcessingAttribute != nil {
            sevenBlock.append(ContextMenuItem(L.chat.videoProccessingContext, removeTail: false))
        }

        if case let .pollOption(opaqueIdentifier) = source, let poll = data.message.anyMedia as? TelegramMediaPoll {
            if let option = poll.options.first(where: { $0.opaqueIdentifier == opaqueIdentifier }), let addedBy = option.addedBy, let date = option.date, let peer = data.message.peers[addedBy] {
                let dateString = stringForFullDate(timestamp: date)
                let name = addedBy == context.peerId ? L.chatMenu.addedByYou : peer.displayTitle
                let title = L.chatMenu.addedBy(name, dateString)
                sevenBlock.append(ReactionPeerMenu(title: title, handler: { [weak chatInteraction] in
                    chatInteraction?.openInfo(addedBy, false, nil, nil)
                }, peer: peer, context: context, reaction: nil, removeTail: false, overrideWidth: 200, selfSaved: false))
            }
        }

        var timeBlock:[ContextMenuItem] = []
        if chatInteraction.assistantLayout, !isService {
            var title = L.chatMessageMenu.sentAt(stringForRelativeTimestamp(relativeTimestamp: message.timestamp, relativeTo: context.timestamp))
            if !isIncoming {
                if message.flags.contains(.Failed) {
                    title += L.chat.messageMenuItemsNotSent
                } else if message.flags.contains(.Unsent) || message.flags.contains(.Sending) {
                    title += L.chat.messageMenuItemsSending
                }
            }
            timeBlock.append(ContextMenuItem(title, itemImage: MenuAnimation.menu_seen.value))
            timeBlock.append(contentsOf: mode.customChatContents?.messageMenuItems(message) ?? [])
        }

        let blocks:[[ContextMenuItem]] = [timeBlock, zeroBlock, firstBlock,
                                          add_secondBlock,
                                          thirdBlock,
                                          secondBlock,
                                          fourthBlock,
                                          fifthBlock,
                                          sixBlock, sevenBlock].filter { !$0.isEmpty }
        
        for (i, block) in blocks.enumerated() {
            if i == 0 {
                items.append(contentsOf: block)
            } else {
                items.append(ContextSeparatorItem())
                items.append(contentsOf: block)
            }
        }
        if !protected, !isEphemeralNamespace, !isService, !fromAdPromo, isNotFailed,
           let plugins = ChatPluginHooks.messageMenu?(context, messageId), !plugins.isEmpty {
            if !items.isEmpty { items.append(ContextSeparatorItem()) }
            items.append(contentsOf: plugins)
        }
        for item in items {
            item.contextObject = data
        }
        return items
}
