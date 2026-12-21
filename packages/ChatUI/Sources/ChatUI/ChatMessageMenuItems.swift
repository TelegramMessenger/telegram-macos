import ChatCore
import ImageDecodeXPC
import AppAnalytics
import Cocoa
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import OnDeviceSpeech
import InAppSettings
import InputView
import TelegramMedia
import ChatHistoryModel
import ChatModeTypes
import ChatDrawnRows
import InputDataUI
import InputTextView
import LocalAnimations
import Localization
import LoomCore
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats

private let pollRestrictionDocument = ChatPresentationDocument("chat.poll.restriction", bundle: .module)

private let messageMenuPresentationDocument = ChatPresentationDocument("chat.message.menu.presentation", bundle: .module)

private func messageMenuPresentation(_ fields: [String: Value]) -> Value? {
    messageMenuPresentationDocument.format(.record(fields))
}

func pollVoteRestrictionText(poll: TelegramMediaPoll, chatPeer: Peer?) -> String? {
    guard !poll.countries.isEmpty || poll.restrictToSubscribers else { return nil }
    let names: [String]
    if poll.countries.isEmpty {
        names = []
    } else {
        let locale = appAppearance.locale
        names = poll.countries.map { locale.localizedString(forRegionCode: $0) ?? $0 }
    }
    let peer = names.isEmpty ? chatPeer?.displayTitle ?? "" : ""
    let input: Value = .record(["countries": .list(names.map(Value.string)), "restricted": .bool(poll.restrictToSubscribers), "peer": .string(peer)])
    return pollRestrictionDocument.format(input)?.asString
}

extension ChatMenuItemsData {
    static func selectTargets(message: Message, group: [Message]?, useGroupIfNeeded: Bool) -> [MessageId] {
        guard useGroupIfNeeded, let group, group.count > 1, group.contains(where: { $0.id == message.id }) else { return [message.id] }
        return group.map(\.id)
    }
}

struct ChatMenuItemsData {
    let chatInteraction: ChatInteraction
    let message: Message
    let accountPeer: Peer
    let resourceData: MediaResourceData?
    let chatMode: ChatMode
    let chatLocation: ChatLocation
    let disableSelectAbility: Bool
    let isLogInteraction: Bool
    let canPinMessage: Bool
    let pinnedMessage: ChatPinnedMessage?
    let peer: Peer?
    let peerId: PeerId
    let isStickerSaved: Bool?
    let dialogs: [Peer]
    let recentUsedPeers: [Peer]
    let favoritePeers: [Peer]
    let isGifSaved: Bool
    let updatingMessageMedia: [MessageId: ChatUpdatingMessageMedia]
    let additionalData: MessageEntryAdditionalData
    let file: TelegramMediaFile?
    let image: TelegramMediaImage?
    let textLayout: (ChatDrawnSelectableText?, LinkType?)?
    let availableReactions: AvailableReactions?
    let notifications: NotificationSoundList?
    let cachedData: CachedPeerData?
    let savedStickersCount: Int
    let savedGifsCount: Int
    let groupedMessages: [Message]?
    let folders: [ChatListFilter]
    let folderPeers: (ChatListFilter) -> Signal<[Peer], NoError>
    let isMediaStory: Bool
    let isRead: Bool
    let canViewAuthor: Bool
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

private extension TelegramEngine {
    func setChatFavorite(_ file: TelegramMediaFile, message: Message, gif: Bool, saved: Bool) {
        if gif {
            let reference = FileMediaReference.message(message: MessageReference(message), media: file)
            _ = (saved ? addSavedGif(postbox: account.postbox, fileReference: reference) : removeSavedGif(postbox: account.postbox, mediaId: file.fileId)).start()
        } else if saved {
            _ = addSavedSticker(postbox: account.postbox, network: account.network, file: file).start()
        } else {
            _ = removeSavedSticker(postbox: account.postbox, mediaId: file.fileId).start()
        }
    }

    func savedMediaCounts() -> Signal<(stickers: Int, gifs: Int), NoError> {
        account.postbox.transaction { transaction in
            (transaction.getOrderedListItemIds(collectionId: Namespaces.OrderedItemList.CloudSavedStickers).count,
             transaction.getOrderedListItemIds(collectionId: Namespaces.OrderedItemList.CloudRecentGifs).count)
        }
    }

    func forwardingPeers(_ filter: ChatListFilterPredicate?, visibility: HiddenChatsContext) -> Signal<[Peer], NoError> {
        account.postbox.tailChatListView(groupId: .root, filterPredicate: filter, count: 25, summaryComponents: .init())
            |> take(1) |> map { view, _ in
                let visible = visibility.current
                return view.entries.compactMap { entry in
                    guard case let .MessageEntry(data) = entry, visible.isVisible(data.renderedPeer.peerId) else { return nil }
                    return data.renderedPeer.peer
                }
            }
    }
}

private func chatMenuItemsData(for message: Message, textLayout: (ChatDrawnSelectableText?, LinkType?)?, entry: ChatHistoryEntry?, chatInteraction: ChatInteraction) -> Signal<ChatMenuItemsData, NoError> {
    
    let context = chatInteraction.interactionContext
    let account = context.account
    let chatMode = chatInteraction.presentation.chatMode
    let chatLocation = chatInteraction.presentation.chatLocation
    let disableSelectAbility = chatInteraction.disableSelectAbility
    let isLogInteraction = chatInteraction.isLogInteraction
    let pinnedMessage = chatInteraction.presentation.pinnedMessageId
    let peerId = chatInteraction.peerId
    let peer = chatInteraction.peer
    let canPinMessage = chatInteraction.presentation.canPinMessage && peerId.namespace != Namespaces.Peer.SecretChat
    let additionalData = entry?.additionalData ?? MessageEntryAdditionalData()
    
    var canViewAuthor: Bool = false
    if let channel = chatInteraction.presentation.peer as? TelegramChannel, channel.isMonoForum, channel.groupAccess.canManageDirect {
        canViewAuthor = message.effectivelyIncoming(context.account.peerId) && message.author?.id == channel.linkedMonoforumId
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
    
    let file: TelegramMediaFile?
    let image: TelegramMediaImage?
    if let page = message.anyMedia as? TelegramMediaWebpage, case let .Loaded(content) = page.content {
        file = content.file
        image = file == nil ? content.image : nil
    } else {
        file = message.anyMedia as? TelegramMediaFile
        image = message.anyMedia as? TelegramMediaImage
    }

    let hiddenChats = HiddenChatsContext.context(for: account)
    let engine = context.engine
    let _dialogs = engine.forwardingPeers(nil, visibility: hiddenChats)
    let _folders: Signal<[ChatListFilter], NoError> = chatListFilterPreferences(engine: context.engine)
    |> take(1)
    |> map { value in
        return value.list.filter { !$0.isAllChats }
    }

    let folderPeers: (ChatListFilter) -> Signal<[Peer], NoError> = { item in
        return communityFilterCategories(account: account)
        |> take(1)
        |> mapToSignal { communityCategories in
            return engine.forwardingPeers(chatListFilterPredicate(for: item, communityCategories: communityCategories), visibility: hiddenChats)
        }
    }
    
    
    let _recentUsedPeers: Signal<[Peer], NoError> = context.recentlyUserPeerIds |> mapToSignal { ids in
        guard !ids.isEmpty else { return .single([]) }
        return engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { peers in
            let visibility = hiddenChats.current
            return ids.filter { visibility.isVisible($0) }.compactMap { (peers[$0] ?? nil)?._asPeer() }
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
    
    let _accountPeer = engine.loadedChatPeer(context.peerId) |> deliverOnMainQueue
    
    let resource = file?.resource ?? image?.representations.last?.resource
    let resourceData = resource.map { account.postbox.mediaBox.resourceData($0) |> map(Optional.init) } ?? .single(nil)
    let savedSticker: Signal<Bool?, NoError> = file.flatMap { $0.isSticker ? engine.stickers.isStickerSaved(id: $0.fileId) |> map(Optional.init) : nil } ?? .single(nil)
    let gifSaved = file.flatMap { $0.isAnimated && $0.isVideo ? engine.stickers.isGifSaved(id: $0.fileId) : nil } ?? .single(false)
    let counts = engine.savedMediaCounts()
    let updating = account.pendingUpdateMessageManager.updatingMessageMedia

    let group = engine.data.get(TelegramEngine.EngineData.Item.Messages.MessageGroup(id: message.id))
        |> map { messages -> [Message]? in messages.isEmpty ? nil : messages.map { $0._asMessage() } }
    let cachedData = engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))

    let combined = combineLatest(queue: .mainQueue(), _dialogs, _recentUsedPeers, _favoritePeers, _accountPeer, resourceData, savedSticker, gifSaved, updating, context.reactions.stateValue, context.engine.peers.notificationSoundList(), cachedData, counts, group, _folders)
    |> take(1)

    return combined |> map { dialogs, recentUsedPeers, favoritePeers, accountPeer, resourceData, isStickerSaved, isGifSaved, updatingMessageMedia, availableReactions, notifications, cachedData, counts, groupedMessages, folders in
        return .init(chatInteraction: chatInteraction, message: message, accountPeer: accountPeer, resourceData: resourceData, chatMode: chatMode, chatLocation: chatLocation, disableSelectAbility: disableSelectAbility, isLogInteraction: isLogInteraction, canPinMessage: canPinMessage, pinnedMessage: pinnedMessage, peer: peer, peerId: peerId, isStickerSaved: isStickerSaved, dialogs: dialogs, recentUsedPeers: recentUsedPeers, favoritePeers: favoritePeers, isGifSaved: isGifSaved, updatingMessageMedia: updatingMessageMedia, additionalData: additionalData, file: file, image: image, textLayout: textLayout, availableReactions: availableReactions, notifications: notifications, cachedData: cachedData, savedStickersCount: counts.stickers, savedGifsCount: counts.gifs, groupedMessages: groupedMessages, folders: folders, folderPeers: folderPeers, isMediaStory: isMediaStory, isRead: isRead, canViewAuthor: canViewAuthor)
    }
}

private func copyImageToPasteboard(path: String, completion: @escaping (Bool) -> Void) {
    let pasteboardChange = Platform.current.pasteboard.changeCount
    ImageDecodeClient.synchronousQueue.async {
        guard let path = MediaBoxContent.temporaryCopy(path: path, fileName: (path as NSString).lastPathComponent + ".jpg") else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        let url = NSURL(fileURLWithPath: path)
        let image = NSImage(isolatedContentsOf: url as URL)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        DispatchQueue.main.async {
            let pasteboard = Platform.current.pasteboard
            guard pasteboard.changeCount == pasteboardChange else {
                completion(false)
                return
            }
            completion(pasteboard.write(fileURLs: [url as URL], images: image.map { [$0] } ?? []))
        }
    }
}

private func copyLayoutText(_ layout: ChatDrawnSelectableText, range: NSRange) -> Bool {
    layout.value.copy(range, trims: false, linkURL: LinkHooks.shared.copiedLinkURL)?.write() == true
}

private func copyAttributedText(_ layout: ChatDrawnSelectableText, range: NSRange) {
    if !copyLayoutText(layout, range: range), let text = layout.value.substring(range) {
        Platform.current.pasteboard.copy(text)
    }
}

private func copyRichTextMessage(_ message: Message, text: String, page: InstantPage, isTranslated: Bool) {
    Platform.current.pasteboard.copy(text)
    guard !isTranslated else {
        return
    }
    if let data = try? JSONEncoder().encode(richTextDocument(from: message)) {
        Platform.current.pasteboard.addTypes([PlatformPasteboardType("TelegramRichTextMessagePboardType")])
        Platform.current.pasteboard.setData(data, forType: PlatformPasteboardType("TelegramRichTextMessagePboardType"))
    }
    if !page.media.isEmpty {
        let ref = "\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
        if let data = ref.data(using: .utf8) {
            Platform.current.pasteboard.addTypes([PlatformPasteboardType("TelegramRichTextMessageRefPboardType")])
            Platform.current.pasteboard.setData(data, forType: PlatformPasteboardType("TelegramRichTextMessageRefPboardType"))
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

func messageTextRange(of range: NSRange, in shown: ChatTextValue, message: Message) -> NSRange? {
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
        let step: (shown: Int, text: Int)
        if let length = replaced[location], let run = shown.substitutionRange(at: index) {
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
    if chatInteraction.interactionContext.isFrozen { return .complete() }
    if message.id.namespace == Namespaces.Message.Local, message.attributes.contains(where: { $0 is TypingDraftMessageAttribute }) {
        return .complete()
    }

    let translationOrigin = messageTranslationAnalyticsContext(message, chatInteraction: chatInteraction)
    let selectedIds = chatInteraction.presentation.selectionState?.selectedIds
    let selectedMessages: Signal<[Message], NoError>
    if let selectedIds {
        guard selectedIds.contains(message.id), chatInteraction.presentation.reportMode == nil else { return .single([]) }
        selectedMessages = selectedIds.count == 1
            ? .single([message])
            : chatInteraction.getMessages(Array(selectedIds), false) |> take(1)
    } else {
        selectedMessages = .single([])
    }

    let menuData = chatMenuItemsData(for: message, textLayout: textLayout, entry: entry, chatInteraction: chatInteraction)
    return combineLatest(queue: .mainQueue(), menuData, selectedMessages) |> map { data, selectedMessages -> [ContextMenuItem] in
        guard chatInteraction.presentation.selectionState?.selectedIds == selectedIds else { return [] }
        return buildChatMenuItems(data: data, selectedMessages: selectedMessages, entry: entry, textLayout: textLayout,
            useGroupIfNeeded: useGroupIfNeeded, fromAdPromo: fromAdPromo, source: source, translationOrigin: translationOrigin)
    }
}

private func chatMenuKey(_ id: Value) -> String {
    if let list = id.asList { return list.map { $0.text }.joined(separator: ":") }
    return id.text
}

func chatContentsName(_ kind: ChatCustomContentsKind) -> String {
    switch kind {
    case .greetingMessageInput: return "greetingMessageInput"
    case .awayMessageInput: return "awayMessageInput"
    case .quickReplyMessageInput: return "quickReplyMessageInput"
    case .welcomeMessages: return "welcomeMessages"
    case .searchHashtag: return "searchHashtag"
    case .htmlDemo: return "htmlDemo"
    case .aiAssistant: return "aiAssistant"
    }
}

private func buildChatMenuItems(
    data: ChatMenuItemsData,
    selectedMessages: [Message],
    entry: ChatHistoryEntry?,
    textLayout: (ChatDrawnSelectableText?, LinkType?)?,
    useGroupIfNeeded: Bool,
    fromAdPromo: Bool,
    source: ChatMenuItemSource,
    translationOrigin: AnalyticsContext
) -> [ContextMenuItem] {
    let message = data.message
    let chatInteraction = data.chatInteraction
    let peer = data.message.peers[data.message.id.peerId]
    let protected = data.message.containsSecretMedia || data.message.isCopyProtected(cachedData: data.chatInteraction.presentation.cachedData)
    let messageId = data.message.id
    let context = data.chatInteraction.interactionContext
    let account = context.account
    let mode = chatInteraction.mode
    let isIncoming = data.message.isIncoming(context.account, false)
    let translateConfig = AppConfigTranslateState(rawValue: context.appConfiguration.getStringValue("translations_manual_enabled", orElse: "enabled")) ?? .disabled
    let storyMention = (data.message.media.first as? TelegramMediaStory)?.isMention == true
    let isService = data.message.extendedMedia is TelegramMediaAction || mode.isSavedMode || mode == .preview || chatInteraction.isLogInteraction || storyMention
    let isEphemeralNamespace = Namespaces.Message.allEphemeral.contains(data.message.id.namespace)
    let canReplyToEphemeral = ChatCompactVisibilityBadge.allowsReply(data.message, accountPeerId: context.peerId)
    let copyLinkKind = chatMessageCopyLinkKind(messageId: messageId, peer: peer, getPeer: { message.peers[$0] }, isService: isService)

    var facts: [String: Value] = [
        "messageMenuLayout": .bool(LoomSkinHost.token("messageMenuLayout", screen: "chat.message.menu") == 1),
        "action": .bool(data.message.extendedMedia is TelegramMediaAction),
        "saved": .bool(mode.isSavedMode),
        "preview": .bool(mode == .preview),
        "log": .bool(data.isLogInteraction),
        "storyMention": .bool(storyMention),
        "mode": .string(ChatModePolicy.modeName(mode)),
        "chatMode": .string(ChatModePolicy.modeName(data.chatMode)),
        "threadMode": .bool(data.chatMode.isThreadMode),
        "customContents": mode.customChatContents.map { Value.string(chatContentsName($0.kind)) } ?? .null,
        "textCopyAllowed": .bool(mode.customChatContents == nil || mode.customChatContents?.kind.allowsTextCopy == true),
        "failed": .bool(message.flags.contains(.Failed)),
        "unsent": .bool(message.flags.contains(.Unsent)),
        "sending": .bool(data.message.flags.contains(.Sending)),
        "incoming": .bool(isIncoming),
        "protected": .bool(protected),
        "scheduled": .bool(data.message.isScheduledMessage),
        "scheduledCloud": .bool(data.message.id.namespace == Namespaces.Message.ScheduledCloud),
        "processing": .bool(data.message.pendingProcessingAttribute != nil),
        "hasPeer": .bool(data.peer != nil),
        "peerAlive": .bool(peer.map { !$0.isDeleted } ?? false),
        "sameChat": .bool(data.peerId == data.message.id.peerId),
        "ephemeral": .bool(isEphemeralNamespace),
        "ephemeralNoReply": .bool(isEphemeralNamespace && !canReplyToEphemeral),
        "canReply": .bool(canReplyMessage(data.message, peerId: data.peerId, chatLocation: data.chatLocation, mode: data.chatMode, threadData: chatInteraction.presentation.threadInfo)),
        "pollOption": .bool({ if case .pollOption = source { return true } else { return false } }()),
        "linkKind": copyLinkKind.map { Value.string("\($0)") } ?? .null,
        "canDelete": .bool(canDeleteMessage(data.message, account: account, chatLocation: data.chatLocation, mode: data.chatMode)),
        "canEdit": .bool(canEditMessage(data.message, chatInteraction: data.chatInteraction, context: context)),
        "textLayout": .bool(data.textLayout?.0 != nil),
        "premium": .bool(context.isPremium),
        "premiumBlocked": .bool(context.premiumIsBlocked),
        "fromAdPromo": .bool(fromAdPromo),
    ]
    var actions: [String: () -> Void] = [:]
    var customRows: [String: (LoomRecord) -> [ContextMenuItem]] = [:]

    let innerSubject: EngineMessageReplyInnerSubject?
    switch source {
    case let .todo(taskId):
        innerSubject = .todoItem(taskId)
    case let .pollOption(opaqueIdentifier):
        innerSubject = .pollOption(opaqueIdentifier)
    default:
        innerSubject = nil
    }
    actions["reply"] = {
        data.chatInteraction.setupReplyMessage(data.message, .init(messageId: data.message.id, quote: nil, innerSubject: innerSubject))
    }
    if let copyLinkKind {
        actions["copyLink"] = {
            let isThread = copyLinkKind != .directMessages && data.chatLocation.threadMsgId != nil
            _ = data.chatInteraction.messageWait(context.engine.messages.exportMessageLink(peerId: messageId.peerId, messageId: messageId, isThread: isThread), on: messageId)?.start(next: { exportedLink in
                guard var link = chatMessageCopyLink(exportedLink: exportedLink, messageId: messageId, kind: copyLinkKind) else {
                    return
                }
                if case let .pollOption(opaqueIdentifier) = source {
                    let optionBase64 = opaqueIdentifier.base64EncodedString().trimmingCharacters(in: CharacterSet(charactersIn: "="))
                    link += link.contains("?") ? "&option=\(optionBase64)" : "?option=\(optionBase64)"
                }
                Platform.current.pasteboard.copy(link)
                data.chatInteraction.reportFeedEvent?(messageId, .forward(.copyLink))
                if copyLinkKind == .directMessages {
                    LoomAppUI.toast(L.context.alertCopyPrivate, for: context.window)
                } else {
                    LoomAppUI.success(for: context.window, seconds: 2.0)
                }
            })
        }
    }
    if let resourceData = data.resourceData {
        actions["copyMedia"] = {
            copyImageToPasteboard(path: resourceData.storagePath) { copied in
                if copied {
                    LoomAppUI.toast(L.context.alertCopied, for: context.window)
                }
            }
        }
    }
    if let textLayout = data.textLayout?.0 {
        actions["copyLayout"] = { [weak textLayout] in
            if let textLayout {
                copyAttributedText(textLayout, range: NSRange(location: 0, length: textLayout.value.length))
            }
        }
    }
    actions["delete"] = { data.chatInteraction.deleteMessages([data.message.id], nil) }

    let selectionIds = chatInteraction.presentation.selectionState?.selectedIds
    if let selectedIds = selectionIds {
        let loadedSelection = !selectedIds.isEmpty && selectedMessages.count == selectedIds.count && Set(selectedMessages.map(\.id)) == selectedIds
        let canDeleteSelection = { loadedSelection && !context.isFrozen && selectedMessages.allSatisfy {
            canDeleteMessage($0, account: account, chatLocation: data.chatLocation, mode: mode)
        } }
        let canCopySelection = { loadedSelection && selectedMessages.allSatisfy {
            !$0.containsSecretMedia && !$0.isCopyProtected(cachedData: chatInteraction.presentation.cachedData)
        } }
        let canForwardSelection = {
            loadedSelection && chatInteraction.presentation.canInvokeBasicActions.forward &&
                selectedMessages.allSatisfy { canForwardMessage($0, chatInteraction: chatInteraction) }
        }
        let ordered = selectedMessages.sorted { $0.index < $1.index }
        let selectedText = canCopySelection() ? ordered
            .map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n") : ""
        let photos = ChatPhotoSaveAction.items(from: selectedMessages, cachedData: data.cachedData)
        facts["selection"] = .record([
            "disabled": .bool(data.disableSelectAbility),
            "copyText": .bool(!selectedText.isEmpty),
            "forward": .bool(canForwardSelection()), "delete": .bool(canDeleteSelection()),
            "count": .int(selectedIds.count), "sendNow": .bool(loadedSelection && chatInteraction.presentation.canSendSelectionNow),
            "reschedule": .bool(loadedSelection && selectedMessages.allSatisfy { $0.pendingProcessingAttribute == nil }),
            "photos": .int(photos.count),
        ])
        actions["selectionReschedule"] = { rescheduleMessages(ordered, selection: selectedIds, interaction: chatInteraction) }
        actions["selectionReply"] = {
            chatInteraction.update { $0.withoutSelectionState() }
            data.chatInteraction.setupReplyMessage(data.message, .init(messageId: data.message.id, quote: nil, innerSubject: innerSubject))
        }
        actions["selectionCopy"] = {
            guard chatInteraction.presentation.selectionState?.selectedIds == selectedIds, canCopySelection() else { return }
            Platform.current.pasteboard.copy(selectedText)
            LoomAppUI.toast(L.context.alertCopied, for: context.window)
        }
        actions["selectionForward"] = { if canForwardSelection() { chatInteraction.forwardSelectedMessages() } }
        actions["selectionSavePhotos"] = { ChatPhotoSaveAction.save(photos.map { $0.message }, chatInteraction: chatInteraction) }
        actions["selectionDelete"] = { if canDeleteSelection() { chatInteraction.deleteSelectedMessages() } }
        actions["selectionDone"] = { chatInteraction.update { $0.withoutSelectionState() } }
    } else if let replacementMessage = data.message.activeEphemeralReplacementMessage {
        var copy: Value = .null
        if let textLayout = data.textLayout?.0, !textLayout.value.string.isEmpty {
            copy = .string("text")
            actions["replacementCopy"] = { [weak textLayout] in
                guard let textLayout else {
                    return
                }
                if textLayout.hasSelectText, let range = NSRange(location: 0, length: textLayout.value.length).intersection(textLayout.selectedRange.range) {
                    copyAttributedText(textLayout, range: range)
                } else {
                    copyAttributedText(textLayout, range: NSRange(location: 0, length: textLayout.value.length))
                }
            }
        } else if let richAttribute = data.message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute, !richTextPlainPreview(from: richAttribute.instantPage).0.isEmpty {
            let (text, _) = richTextPlainPreview(from: richAttribute.instantPage)
            copy = .string("text")
            actions["replacementCopy"] = { Platform.current.pasteboard.copy(text) }
        } else if !data.message.text.isEmpty {
            copy = .string("text")
            actions["replacementCopy"] = { Platform.current.pasteboard.copy(data.message.text) }
        } else if data.image != nil, let resourceData = data.resourceData, resourceData.complete {
            copy = .string("media")
        }
        let canForwardReplacement = canForwardMessage(replacementMessage, chatInteraction: data.chatInteraction)
        if canForwardReplacement {
            let forwardingAction = ChatForwardMenuAction(chatInteraction: data.chatInteraction, sources: [data.message, replacementMessage])
            actions["replacementForward"] = { forwardingAction.openPicker(messages: [replacementMessage], entry: .replacementMenu) }
        }
        actions["revert"] = {
            let _ = context.engine.messages.revertAnchoredEphemeralMessage(messageId: data.message.id).startStandalone()
        }
        facts["replacement"] = .record(["copy": copy, "forward": .bool(canForwardReplacement)])
    } else if mode.customChatContents?.kind != .welcomeMessages, let adAttribute = data.message.adAttribute {
        facts["ad"] = .record([
            "sponsorInfo": adAttribute.sponsorInfo.map(Value.string) ?? .null,
            "additionalInfo": adAttribute.additionalInfo.map(Value.string) ?? .null,
            "canReport": .bool(adAttribute.canReport),
            "fromAdPromo": .bool(fromAdPromo),
        ])
        for (key, text) in [("sponsor", adAttribute.sponsorInfo), ("additional", adAttribute.additionalInfo)] {
            guard let text else { continue }
            actions["adCopy:" + key] = {
                Platform.current.pasteboard.copy(text)
                LoomAppUI.toast(L.context.alertCopied, for: context.window)
            }
        }
        actions["adAbout"] = {
            ChatHistoryUIHooks.shared.showFragmentAdsInfo(context, message, chatInteraction, .automatic)
        }
        actions["adReport"] = {
            if fromAdPromo {
                LoomModals.closeAll(in: context.window)
            }
            ChatNavigationHooks.shared.reportSponsoredAd(context, adAttribute.opaqueId, {
                chatInteraction.removeAd(adAttribute.opaqueId)
            }, context.window)
        }
        actions["adWhat"] = {
            let link = L.chat.messageAdUrl
            let text = L.chat.messageMenuItemsSponsoredInfo
            let info = text.replacingOccurrences(of: "[url]", with: "[\(link)](\(link))")
            let data = ModalAlertData(title: L.chat.messageSponsoredWhat, info: info, alignment: .left, width: 400, showCloseButton: true)
            showModalAlert(for: context.window, data: data, completion: { _ in })
        }
        actions["hideAd"] = {
            if context.isPremium, let opaqueId = message.adAttribute?.opaqueId {
                _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
                chatInteraction.removeAd(opaqueId)
                LoomAppUI.toast(L.chat.disableAdTooltip, for: context.window)
            } else {
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
            }
        }
    } else if mode.customChatContents?.kind != .welcomeMessages {
        buildChatMenuGeneralFacts(&facts, actions: &actions, customRows: &customRows, data: data, message: message, entry: entry, textLayout: textLayout, chatInteraction: chatInteraction, useGroupIfNeeded: useGroupIfNeeded, source: source, fromAdPromo: fromAdPromo, translationOrigin: translationOrigin, isService: isService, protected: protected, translateConfig: translateConfig)
    }

    var scheduledTargets: Set<MessageId>?
    if selectionIds == nil, chatInteraction.canSendScheduledMessage(data.message), data.updatingMessageMedia[messageId] == nil {
        facts["canReschedule"] = .bool(true)
        actions["rescheduleScheduled"] = { rescheduleMessages([message], selection: nil, interaction: chatInteraction) }
        let group = data.groupedMessages ?? entry?.messages ?? []
        let targets = useGroupIfNeeded && message.groupingKey != nil && !group.isEmpty ? group : [message]
        let ids = Set(targets.map(\.id))
        if ids.contains(messageId), ids.count == targets.count, ids.isDisjoint(with: data.updatingMessageMedia.keys),
           targets.allSatisfy({ $0.groupingKey == message.groupingKey && chatInteraction.canSendScheduledMessage($0) }) {
            scheduledTargets = ids
            facts["scheduledCount"] = .int(ids.count)
        }
    }
    let items = LoomMenuHost.items("chat.message.menu", bundle: .module, data: .record(LoomRecord(facts)), custom: { fields in
        customRows[fields["custom"]?.text ?? ""]?(fields) ?? []
    }, pick: { id in
        if selectionIds != nil && (chatInteraction.presentation.selectionState?.selectedIds != selectionIds || chatInteraction.presentation.reportMode != nil) { return }
        if let args = id.asList, args.count == 4, args[0].asString == (selectionIds == nil ? "sendScheduled" : "selectionSendNow") {
            chatInteraction.confirmSendSelectionNow(args[1].text, ok: args[2].text, failure: args[3].text, targets: scheduledTargets)
            return
        }
        actions[chatMenuKey(id)]?()
    })
    if facts["ad"] == nil {
        for item in items { item.contextObject = data }
    }
    return items
}

private func rescheduleMessages(_ targets: [Message], selection: Set<MessageId>?, interaction: ChatInteraction) {
    guard let first = targets.first, targets.count <= 20, selection == nil || interaction.presentation.canSendSelectionNow else { return }
    let ids = selection ?? [first.id]
    let initial = first.timestamp == scheduleWhenOnlineTimestamp ? nil : Date(timeIntervalSince1970: TimeInterval(first.timestamp))
    showDateSelector(context: interaction.context, defaultDate: initial, repeatPeriod: first.scheduleRepeatPeriod, mode: .schedule(first.id.peerId)) { [weak interaction] date, period in
        guard let interaction, interaction.presentation.selectionState?.selectedIds == selection else { return }
        let prepare = interaction.context.engine.messages.prepareScheduledRichText(targets)
        _ = (prepare |> deliverOnMainQueue |> mapToSignal { interaction.selectionMessages(ids) } |> take(1) |> deliverOnMainQueue).start(next: { [weak interaction] messages, allowed in
            guard allowed, let interaction, interaction.presentation.selectionState?.selectedIds == selection,
                  interaction.presentation.reportMode == nil, selection == nil || interaction.presentation.canSendSelectionNow,
                  messages.allSatisfy({ $0.pendingProcessingAttribute == nil }) else { return }
            var groups = Set<Int64>()
            let ordered = messages.sorted { $0.index < $1.index }.filter { message in
                guard let key = message.groupingKey else { return true }
                return groups.insert(key).inserted
            }
            let time = min(date.timeIntervalSince1970, Double(scheduleWhenOnlineTimestamp))
            guard time == Double(scheduleWhenOnlineTimestamp) || (time > 0 && time + Double(ordered.count) <= Double(scheduleWhenOnlineTimestamp)) else { return }
            var edits: [Signal<RequestEditMessageResult, RequestEditMessageError>] = []
            for message in ordered {
                let attrs = message.attributes
                let rich = attrs.compactMap { $0 as? RichTextMessageAttribute }.first
                guard (rich?.fullInstantPage ?? rich?.instantPage)?.isComplete != false else { interaction.showRestrictionToast(L.unscoped.unknownError); return }
                let scheduled = time == Double(scheduleWhenOnlineTimestamp) ? scheduleWhenOnlineTimestamp : Int32(time) + Int32(edits.count)
                let edit = interaction.context.engine.messages.requestEditMessage(messageId: message.id, text: message.text, media: .keep,
                    entities: message.textEntities, richText: rich?.fullInstantPage.map { RichTextMessageAttribute(instantPage: $0, fullInstantPage: $0) } ?? rich, inlineStickers: message.associatedMedia,
                    webpagePreviewAttribute: attrs.compactMap { $0 as? WebpagePreviewMessageAttribute }.first,
                    invertMediaAttribute: attrs.compactMap { $0 as? InvertMediaMessageAttribute }.first,
                    disableUrlPreview: !message.media.contains { $0 is TelegramMediaWebpage },
                    scheduleInfoAttribute: .init(scheduleTime: scheduled, repeatPeriod: period))
                guard let work = interaction.messageWait(edit, on: message.id) else { return }
                edits.append(work)
            }
            if selection != nil { interaction.update { $0.withoutSelectionState() } }
            for edit in edits {
                _ = (edit |> deliverOnMainQueue).start(error: { [weak interaction] _ in interaction?.showRestrictionToast(L.unscoped.unknownError) })
            }
        })
    }
}

private func buildChatMenuGeneralFacts(
    _ facts: inout [String: Value],
    actions: inout [String: () -> Void],
    customRows: inout [String: (LoomRecord) -> [ContextMenuItem]],
    data: ChatMenuItemsData,
    message: Message,
    entry: ChatHistoryEntry?,
    textLayout: (ChatDrawnSelectableText?, LinkType?)?,
    chatInteraction: ChatInteraction,
    useGroupIfNeeded: Bool,
    source: ChatMenuItemSource,
    fromAdPromo: Bool,
    translationOrigin: AnalyticsContext,
    isService: Bool,
    protected: Bool,
    translateConfig: AppConfigTranslateState
) {
    let peer = data.message.peers[data.message.id.peerId]
    let peerId = data.peerId
    let messageId = data.message.id
    let appConfiguration = data.chatInteraction.interactionContext.appConfiguration
    let context = data.chatInteraction.interactionContext
    let account = context.account
    let mode = chatInteraction.mode
    let isIncoming = data.message.isIncoming(context.account, false)

    facts["assistantLayout"] = .bool(chatInteraction.assistantLayout)
    if chatInteraction.assistantLayout {
        facts["sentAt"] = .int(Int(message.timestamp))
    }
    facts["now"] = .int(Int(context.timestamp))
    facts["canViewAuthor"] = .bool(data.canViewAuthor)
    facts["showsPinnedSource"] = .bool(chatInteraction.showsPinnedMessageSource)
    facts["translating"] = .bool(entry?.additionalData.translate != nil)
    facts["summarizing"] = .bool(entry?.additionalData.summarize != nil)
    if chatInteraction.assistantLayout {
        customRows["contents"] = { _ in mode.customChatContents?.messageMenuItems(message) ?? [] }
    }

    if case let .todo(taskId) = source, let todo = message.media.first as? TelegramMediaTodo {
        let taskText = todo.items.first(where: { $0.id == taskId })?.text
        let isCompleted = todo.completions.contains(where: { $0.id == taskId })
        facts["todo"] = .record([
            "text": taskText.map(Value.string) ?? .null,
            "completedAt": todo.completions.first(where: { $0.id == taskId }).map { Value.int(Int($0.date)) } ?? .null,
            "othersCanComplete": .bool(todo.flags.contains(.othersCanComplete)),
            "mine": .bool(message.author?.id == context.peerId),
            "completed": .bool(isCompleted),
        ])
        actions["noop"] = {}
        actions["todoToggle"] = {
            _ = context.engine.messages.requestUpdateTodoMessageItems(
                messageId: message.id,
                completedIds: !isCompleted ? [taskId] : [],
                incompletedIds: isCompleted ? [taskId] : []
            ).start()
        }
        actions["todoCopy"] = {
            Platform.current.pasteboard.copy(taskText ?? "")
            LoomAppUI.toast(L.share.linkCopied, for: context.window)
        }
        actions["todoEdit"] = { [weak chatInteraction] in
            if let chatInteraction {
                ChatNavigationHooks.shared.showNewTodo(chatInteraction, .edit(message, taskId: taskId), context.window, nil)
            }
        }
        actions["todoDelete"] = {
            var items = todo.items
            items.removeAll(where: { $0.id == taskId })
            let mediaUpdated = todo.withUpdated(items: items)
            if items.isEmpty {
                data.chatInteraction.deleteMessages([data.message.id], nil)
            } else {
                LoomAppUI.ask(L.chat.contextTodoDeleteConfirm, for: context.window) { answer in
                    guard answer.ok else { return }
                    context.account.pendingUpdateMessageManager.add(
                        messageId: message.id,
                        text: "",
                        media: .update(.message(message: MessageReference(message), media: mediaUpdated)),
                        entities: nil,
                        richText: nil,
                        inlineStickers: [:]
                    )
                }
            }
        }
    }

    if data.canViewAuthor {
        customRows["author"] = { _ in
            [MessageAuthorMenuItem(handler: { [weak chatInteraction] peerId in
                chatInteraction?.openInfo(peerId, false, nil, nil)
            }, messageId: data.message.id, context: context)]
        }
    }

    let selectedRange = textLayout?.0?.selectedRange.range
    let textSelected = selectedRange.map { $0.location != NSNotFound && $0.length > 0 && NSMaxRange($0) <= (textLayout?.0?.value.length ?? 0) } ?? false
    facts["textSelected"] = .bool(textSelected)
    if textSelected, let layout = textLayout?.0, let selectedRange {
        actions["quote"] = {
            let quote_length_max = context.appConfiguration.getGeneralValue("quote_length_max", orElse: 1024)
            guard let textRange = messageTextRange(of: selectedRange, in: layout.value, message: message) else {
                chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
                return
            }
            guard textRange.length <= quote_length_max else {
                LoomAppUI.info(L.chat.messageContextQuoteLimitExceed, for: context.window)
                return
            }
            let quoteText = message.text.nsstring.substring(with: textRange)
            let trimmed = trimStringWithEntities(string: quoteText, entities: messageTextEntitiesInRange(entities: message.textEntities?.entities ?? [], range: textRange, onlyQuoteable: true), maxLength: Int(quote_length_max))
            let leading = quoteText.utf16.prefix(while: { $0 == 0x20 || $0 == 0x0A }).count
            let quote = EngineMessageReplyQuote(text: trimmed.string, offset: textRange.location + leading, entities: trimmed.entities, media: message.media.first)
            chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: trimmed.string.isEmpty ? nil : quote, innerSubject: nil))
        }
    }

    actions["showMessage"] = { chatInteraction.showPinnedMessage(messageId) }

    if messageId.peerId == repliesPeerId, let author = data.message.chatPeer(context.peerId), author.id != context.peerId {
        facts["repliesAuthor"] = .string(author.isUser ? "user" : "group")
        actions["blockAuthor"] = {
            let spec = messageMenuPresentation(["kind": .string("blockAuthor"), "user": .bool(author.isUser), "name": .string(author.displayTitle)])
            ChatSendPresentation.present(spec, for: context.window) { answer in
                if answer.selected[0] == true {
                    let block: Signal<Never, NoError> = context.blockedPeersContext.add(peerId: author.id) |> `catch` { _ in return .complete() }
                    _ = data.chatInteraction.messageWait(combineLatest(context.engine.peers.reportPeerMessages(messageIds: [messageId], reason: .spam, message: ""), block), on: messageId)?.start()
                } else {
                    _ = data.chatInteraction.messageWait(context.blockedPeersContext.add(peerId: author.id), on: messageId)?.start()
                }
            }
        }
    }

    actions["sendNow"] = {
        if data.message.pendingProcessingAttribute != nil {
            ChatSendPresentation.present(messageMenuPresentation(["kind": .string("sendNow")]), for: context.window) { _ in
                _ = context.engine.messages.sendScheduledMessageNowInteractively(messageId: messageId).start()
            }
        } else {
            _ = context.engine.messages.sendScheduledMessageNowInteractively(messageId: messageId).start()
        }
    }
    if let peer = data.peer {
        actions["reschedule"] = {
            showDateSelector(context: context, defaultDate: message.timestamp == scheduleWhenOnlineTimestamp ? Date() : Date(timeIntervalSince1970: TimeInterval(message.timestamp)), repeatPeriod: data.message.scheduleRepeatPeriod, mode: .schedule(peer.id), selectedAt: { date, repeatPeriod in
                let schedule = Int32(min(date.timeIntervalSince1970, Double(scheduleWhenOnlineTimestamp)))
                _ = data.chatInteraction.messageWait(context.engine.messages.requestEditMessage(messageId: messageId, text: data.message.text, media: .keep, entities: data.message.textEntities, richText: nil, inlineStickers: data.message.associatedMedia, scheduleInfoAttribute: .init(scheduleTime: schedule, repeatPeriod: repeatPeriod)), on: messageId)?.start()
            })
        }
    }

    if let action = data.message.media.first as? TelegramMediaAction, case .starGift = action.action {
        facts["starGift"] = .bool(true)
        facts["chatTitle"] = .string(message.peers[message.id.peerId]?.displayTitle ?? "")
        actions["sendGift"] = {
            if let gifting = LoomScreens.modal("stars.gifting", context: context, state: ["recipient": .string(String(message.id.peerId.toInt64()))]) {
                LoomScreens.present(gifting, for: context.window)
            }
        }
    }

    if #available(macOS 10.15, *), let action = data.message.media.first as? TelegramMediaAction, case let .gramTransfer(_, peerAddress, _, _, _, _) = action.action, context.appConfiguration.getBoolValue("wallet_available", orElse: false), let recipient = chatWalletTransferRecipient(chatPeer: message.peers[message.id.peerId], accountPeerId: context.peerId, peerAddress: peerAddress, normalizeAddress: ChatInputUIHooks.shared.walletHooks.normalizeTransferAddress) {
        facts["sendMoney"] = .bool(true)
        actions["sendMoney"] = {
            showWalletSendMoney(chatInteraction: data.chatInteraction, recipient: recipient, flyIntoChat: false)
        }
    }

    if data.isLogInteraction, let adminLog = entry?.additionalData.eventLog,
       adminLog.peerId == ChatHistoryUIHooks.shared.antiSpamBotConfiguration(context.appConfiguration).antiSpamBotId {
        facts["antiSpamEvent"] = .bool(true)
        actions["reportFalsePositive"] = {
            _ = context.engine.peers.reportAntiSpamFalsePositive(peerId: message.id.peerId, messageId: message.id).start()
            LoomAppUI.toast(L.chat.contextReportFalsePositiveThanks, for: context.window)
        }
    }

    if let poll = data.message.anyMedia as? TelegramMediaPoll {
        var canDeleteOption = false
        if case let .pollOption(opaqueIdentifier) = source,
           let option = poll.options.first(where: { $0.opaqueIdentifier == opaqueIdentifier }), let date = option.date {
            let deletePeriod = context.appConfiguration.getGeneralValue("poll_answer_delete_period", orElse: 300)
            canDeleteOption = poll.isCreator || (option.addedBy == context.peerId && (context.timestamp - date) < deletePeriod)
            actions["deleteOption"] = { [weak chatInteraction] in
                chatInteraction?.deletePollOption(messageId, opaqueIdentifier)
            }
        }
        facts["poll"] = .record([
            "closed": .bool(poll.isClosed),
            "quiz": .bool(poll.isQuiz),
            "voted": .bool(poll.results.voters?.contains(where: { $0.selected }) == true),
            "revotingDisabled": .bool(poll.revotingDisabled),
            "canStop": .bool(data.message.forwardInfo == nil && canEditMessage(data.message, chatInteraction: data.chatInteraction, context: context, ignorePoll: true)),
            "canViewStats": .bool(poll.results.canViewStats),
            "canDeleteOption": .bool(canDeleteOption),
        ])
        let isLoading = data.additionalData.pollStateData.isLoading
        let isNotFailed = !message.flags.contains(.Failed) && !message.flags.contains(.Unsent) && !data.message.flags.contains(.Sending)
        actions["unvote"] = {
            if !isLoading, isNotFailed {
                data.chatInteraction.vote(messageId, [], true)
            }
        }
        actions["stopPoll"] = { [weak chatInteraction] in
            let spec = messageMenuPresentation(["kind": .string("stopPoll"), "quiz": .bool(poll.isQuiz)])
            ChatSendPresentation.present(spec, for: context.window) { [weak chatInteraction] _ in
                chatInteraction?.closePoll(messageId)
            }
        }
        actions["pollStats"] = {
            LoomScreens.open("message.pollstats", context: context, state: [
                "peerId": .int(Int(messageId.peerId.toInt64())),
                "namespace": .int(Int(messageId.namespace)),
                "id": .int(Int(messageId.id)),
            ], presentation: .push)
        }
    }

    if data.chatLocation.threadMsgId == nil, let peer = peer, peer.isSupergroup, let attr = data.message.threadAttr, attr.count > 0 {
        var threadMessageId: MessageId = message.id
        var modeIsReplies = true
        if let source = message.sourceReference {
            threadMessageId = source.messageId
            modeIsReplies = message.peers[source.messageId.peerId]?.isChannel != true
        }
        facts["thread"] = .record(["count": .int(Int(attr.count)), "comments": .bool(!modeIsReplies)])
        actions["viewReplies"] = {
            data.chatInteraction.openReplyThread(threadMessageId, !modeIsReplies, true, modeIsReplies ? .replies(origin: threadMessageId) : .comments(origin: threadMessageId))
        }
    }

    buildChatMenuTranslationFacts(&facts, actions: &actions, data: data, message: message, entry: entry, translationOrigin: translationOrigin, protected: protected, translateConfig: translateConfig)

    if let channel = data.message.peers[message.id.peerId] as? TelegramChannel, channel.isChannel {
        facts["channelPost"] = .bool(true)
        facts["views"] = .int(message.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.last ?? 0)
        facts["canViewStats"] = .bool((data.cachedData as? CachedChannelData)?.flags.contains(.canViewStats) == true)
        actions["viewStatistics"] = {
            let origin = chatInteraction.captureAnalyticsContext(sourcePeerId: messageId.peerId)
            ChatNavigationHooks.shared.pushMessageStatsObserved(context, data.message, analyticsContext: origin)
        }
    }

    let photos = ChatPhotoSaveAction.items(from: data.groupedMessages ?? [], cachedData: data.cachedData)
    facts["groupPhotos"] = .int(photos.count)
    actions["saveAllPhotos"] = { ChatPhotoSaveAction.save(photos.map { $0.message }, chatInteraction: chatInteraction) }

    buildChatMenuMediaFacts(&facts, actions: &actions, data: data, message: message)

    if let groupped = data.groupedMessages, groupped.count > 1, let media = message.media.first as? TelegramMediaFile, !media.isVideo {
        let files = groupped.compactMap { message in message.file?.fileName.map { (message, $0) } }
        facts["editFiles"] = .list(files.map { Value.string($0.1) })
        for (index, file) in files.enumerated() {
            actions["editGroup:\(index)"] = {
                data.chatInteraction.beginEditingMessage(file.0)
            }
        }
    } else {
        facts["editFiles"] = .list([])
    }
    actions["edit"] = { data.chatInteraction.beginEditingMessage(data.message) }

    if let media = data.message.media.first as? TelegramMediaTodo {
        let optionsLimit = Int(context.appConfiguration.getGeneralValue("todo_items_max", orElse: 30))
        facts["addTask"] = .bool((data.message.author?.id == context.peerId || media.flags.contains(.othersCanAppend)) && media.items.count < optionsLimit)
        actions["addTask"] = { data.chatInteraction.appendTask(data.message) }
    }

    buildChatMenuPinFacts(&facts, actions: &actions, data: data, peer: peer, isService: isService)

    if canForwardMessage(data.message, chatInteraction: data.chatInteraction), !isService {
        buildChatMenuForwardFacts(&facts, actions: &actions, customRows: &customRows, data: data, message: message, chatInteraction: chatInteraction, useGroupIfNeeded: useGroupIfNeeded, source: source)
    }

    facts["threadRoot"] = .bool(data.chatLocation.threadMsgId == data.message.id)
    actions["select"] = {
        let targetIds = ChatMenuItemsData.selectTargets(message: data.message, group: entry?.messages, useGroupIfNeeded: useGroupIfNeeded)
        data.chatInteraction.withToggledSelectedMessage({
            $0.withSelectedMessages(targetIds)
        })
    }

    facts["readStats"] = .bool(MessageReadMenuItem.canViewReadStats(message: data.message, chatInteraction: data.chatInteraction, appConfig: appConfiguration))
    facts["isRead"] = .bool(data.isRead)
    customRows["read"] = { _ in
        [MessageReadMenuItem(context: context, chatInteraction: data.chatInteraction, message: message, availableReactions: data.availableReactions)]
    }

    facts["channelNotAdmin"] = .bool(peer.map { $0.isChannel && !$0.isAdmin } ?? false)
    facts["factCheck"] = .bool(message.id.namespace == Namespaces.Message.Cloud && canFactCheck(message) && context.appConfiguration.getBoolValue("can_edit_factcheck", orElse: false))
    actions["factCheck"] = {
        LoomScreens.open("chat.fact_check", context: context, state: ["peerId": .string(String(message.id.peerId.toInt64())), "id": .int(Int(message.id.id))], presentation: .modal)
    }

    facts["canReport"] = .bool(canReportMessage(data.message, context))
    actions["report"] = {
        let isBotInvite = message.media.contains(where: {
            if case .botInvite = ($0 as? TelegramMediaAction)?.action { true } else { false }
        })
        if isBotInvite, let settings = chatInteraction.presentation.peerStatus?.peerStatusSettings, settings.botInviterId != nil, settings.flags.contains(.canReport) {
            chatInteraction.reportBotInvitationSpam()
        } else {
            AppActions.perform(.featureReportContent, context, (.messages([message.id]), L.report.complicatedMessageTitle))
        }
    }

    if chatInteraction.isLogInteraction, let channel = chatInteraction.peer as? TelegramChannel, let author = message.author ?? message.effectiveAuthor {
        let moderation = ChatHistoryUIHooks.shared.participantModerationMenuItems(context, channel, author, nil)
        facts["moderation"] = .bool(!moderation.isEmpty)
        customRows["moderation"] = { _ in moderation }
    }

    facts["updatingMedia"] = .bool(data.updatingMessageMedia[messageId] != nil)
    actions["cancelEditing"] = { account.pendingUpdateMessageManager.cancel(messageId: messageId) }

    #if BETA || DEBUG
    if let mediaId = message.media.first?.id {
        facts["devMediaId"] = .bool(true)
        actions["copyMediaId"] = {
            Platform.current.pasteboard.copy("\(mediaId.id)")
            LoomAppUI.toast("Copied", for: context.window)
        }
    }
    #endif

    if let attr = message.textEntities {
        var references: [StickerPackReference] = attr.entities.compactMap({ value in
            guard case let .CustomEmoji(reference, _) = value.type else { return nil }
            return reference
        })
        references += message.associatedMedia.compactMap { ($0.value as? TelegramMediaFile)?.emojiReference }
        references = references.uniqueElements
        let sources: [ChatMediaStickerPackPreviewSource] = references.map { .emoji($0) }
        facts["emojiPacks"] = .int(sources.count)
        customRows["packs"] = { fields in
            [MessageContainsPacksMenuItem(title: fields["title"]?.text ?? "", handler: {
                ChatMediaUIHooks.shared.showStickerPack(context, peerId, sources)
            })]
        }
    }

    if let edited = message.editedAttribute {
        let primary = context.appConfiguration.getBoolValue("message_primary_edited_date", orElse: false)
        let date = primary ? message.timestamp : edited.date
        facts["edited"] = .record([
            "date": .int(Int(date)),
            "primary": .bool(primary),
        ])
    }

    if case let .pollOption(opaqueIdentifier) = source, let poll = data.message.anyMedia as? TelegramMediaPoll,
       let option = poll.options.first(where: { $0.opaqueIdentifier == opaqueIdentifier }), let addedBy = option.addedBy, let date = option.date, let addedPeer = data.message.peers[addedBy] {
        facts["addedBy"] = .record([
            "you": .bool(addedBy == context.peerId),
            "name": .string(addedPeer.displayTitle),
            "date": .int(Int(date)),
        ])
        customRows["addedBy"] = { fields in
            [ReactionPeerMenu(title: fields["title"]?.text ?? "", handler: { [weak chatInteraction] in
                chatInteraction?.openInfo(addedBy, false, nil, nil)
            }, peer: addedPeer, context: context, reaction: nil, removeTail: false, overrideWidth: 200, selfSaved: false)]
        }
    }

    let isNotFailed = !message.flags.contains(.Failed) && !message.flags.contains(.Unsent) && !data.message.flags.contains(.Sending)
    if !protected, !Namespaces.Message.allEphemeral.contains(messageId.namespace), !isService, !fromAdPromo, isNotFailed,
       let plugins = ChatPluginHooks.messageMenu?(context, messageId), !plugins.isEmpty {
        facts["plugins"] = .bool(true)
        customRows["plugins"] = { _ in plugins }
    }
}

private func buildChatMenuTranslationFacts(
    _ facts: inout [String: Value],
    actions: inout [String: () -> Void],
    data: ChatMenuItemsData,
    message: Message,
    entry: ChatHistoryEntry?,
    translationOrigin: AnalyticsContext,
    protected: Bool,
    translateConfig: AppConfigTranslateState
) {
    let context = data.chatInteraction.interactionContext
    let messageId = data.message.id
    var muteTranslate = false
    if case let .complete(toLang) = entry?.additionalData.translate {
        muteTranslate = message.translationAttribute(toLang: toLang) != nil
    }
    let untranslatedLanguages = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
    facts["muteTranslate"] = .bool(muteTranslate)
    facts["translateEnabled"] = .bool(translateConfig.canTranslate)
    facts["untranslated"] = .list(untranslatedLanguages.sorted().map(Value.string))

    var translations: [String: Value] = [:]
    func candidate(_ key: String, text: String, entities: [MessageTextEntity], source: ChatHistoryTranslationSource) {
        let language = Translate.detectLanguage(for: text)
        translations[key] = .record(["lang": language.map(Value.string) ?? .null])
        actions["translate:" + key] = {
            let translationContext = messageTranslationAnalyticsContext(data.message, chatInteraction: data.chatInteraction, inherited: translationOrigin)
            let presentation = translationContext.beginPresentation()
            defer { presentation.end() }
            ChatHistoryUIHooks.shared.showTranslateModalObserved(context, language, appAppearance.languageCode, text, entities, source: source, analyticsContext: translationContext, onToneChanged: { tone in
                data.chatInteraction.setTranslateTone(tone)
            }, translateEntireChat: {
                data.chatInteraction.translateTo(appAppearance.languageCode)
            })
            data.chatInteraction.enableTranslatePaywall()
        }
    }

    let richAttribute = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first
    facts["rich"] = .bool(richAttribute != nil)
    if let richAttribute {
        let (text, entities) = richTextPlainPreview(from: richAttribute.instantPage)
        if !text.isEmpty {
            candidate("rich", text: text, entities: entities, source: .richMessage(message.id, richAttribute.instantPage))
        }
    }

    let poll = message.media.first as? TelegramMediaPoll
    facts["isPoll"] = .bool(poll != nil)
    if let poll {
        var text = poll.text
        var entities: [MessageTextEntity] = poll.textEntities
        text += "\n"
        for option in poll.options {
            text += "\n🔘 \(option.text)"
            for entity in option.entities {
                var current = entity
                current.range = entity.range.lowerBound + text.length - option.text.length ..< entity.range.upperBound + text.length - option.text.length
                entities.append(current)
            }
        }
        candidate("poll", text: text, entities: entities, source: .poll(message.id))
    }

    facts["knownPlainPeer"] = .bool(data.peer?.isSecretChat == false)
    if let textLayout = data.textLayout?.0 {
        let hasSelectText = textLayout.hasSelectText
        facts["selectedText"] = .bool(hasSelectText)
        if !hasSelectText {
            candidate("message", text: message.text, entities: message.textEntities?.entities ?? [], source: .message(messageId))
            if let entry, let summarized = entry.messages.first(where: { $0.summarizeAttribute != nil }) {
                facts["summarize"] = .bool(entry.additionalData.summarize == nil)
                actions["summarize"] = { data.chatInteraction.summarize(summarized) }
            }
            if let richAttribute {
                var translatedPage: InstantPage?
                if let translate = entry?.additionalData.translate, case let .complete(toLang) = translate {
                    translatedPage = message.translationAttribute(toLang: toLang)?.instantPage
                }
                let page = translatedPage ?? richAttribute.fullInstantPage ?? richAttribute.instantPage
                let (richText, _) = richTextPlainPreview(from: page)
                facts["richCopy"] = .bool(!richText.isEmpty)
                let isTranslated = translatedPage != nil
                actions["copyRich"] = { copyRichTextMessage(message, text: richText, page: page, isTranslated: isTranslated) }
            }
        } else {
            if let linkType = data.textLayout?.1 {
                facts["linkCopyTitle"] = .string(ChatHistoryLink.copyContextText(from: linkType))
                actions["copySelectedLink"] = { [weak textLayout] in
                    if let textLayout = textLayout, let range = NSRange(location: 0, length: textLayout.value.length).intersection(textLayout.selectedRange.range), range.length > 0,
                       let selectedText = textLayout.value.substring(range) {
                        let pb = Platform.current.pasteboard
                        pb.clearContents()
                        pb.declareTypes([.string])
                        let url = textLayout.value.textUrl(at: range.location)
                        pb.setString(url.flatMap { $0.isEmpty ? nil : $0 } ?? selectedText, forType: .string)
                    }
                }
            } else if !protected {
                if let range = NSRange(location: 0, length: textLayout.value.length).intersection(textLayout.selectedRange.range),
                   let state = textLayout.value.copy(range, trims: false, linkURL: { _ in nil })?.state {
                    facts["selectionInRange"] = .bool(true)
                    candidate("selected", text: state.inputText, entities: state.messageTextEntities(), source: .selectedText)
                    actions["copySelected"] = { [weak textLayout] in
                        if let textLayout = textLayout, let range = NSRange(location: 0, length: textLayout.value.length).intersection(textLayout.selectedRange.range), range.length > 0,
                           let selectedText = textLayout.value.substring(range) {
                            let pb = Platform.current.pasteboard
                            pb.clearContents()
                            pb.declareTypes([.string])
                            if !copyLayoutText(textLayout, range: range) {
                                let link = (textLayout.value.link(at: range.location)?.value as? ChatHistoryInAppLinkValue)?.link
                                pb.setString(link.flatMap { $0.isEmpty ? nil : $0 } ?? selectedText, forType: .string)
                            }
                        }
                    }
                }
            }
        }
    }

    if let state = data.message.audioTranscription, !state.text.isEmpty, !state.isPending {
        candidate("transcription", text: state.text, entities: [], source: .transcription(messageId))
    }
    facts["translations"] = .record(LoomRecord(translations))
}

private func buildChatMenuMediaFacts(_ facts: inout [String: Value], actions: inout [String: () -> Void], data: ChatMenuItemsData, message: Message) {
    let context = data.chatInteraction.interactionContext
    let peerId = data.peerId
    facts["mediaStory"] = .bool(data.isMediaStory)
    guard let resourceData = data.resourceData else { return }
    if let file = data.file {
        func toggleFavorite(gif: Bool, removing: Bool) {
            defer { context.engine.setChatFavorite(file, message: data.message, gif: gif, saved: !removing) }
            let limits = context.premiumLimits
            guard case let .record(feedback)? = messageMenuPresentation([
                "kind": .string("mediaFavoriteFeedback"), "media": .string(gif ? "gif" : "sticker"), "removed": .bool(removing),
                "premium": .bool(context.isPremium), "premiumBlocked": .bool(context.premiumIsBlocked),
                "count": .int(gif ? data.savedGifsCount : data.savedStickersCount),
                "defaultLimit": .int(gif ? limits.saved_gifs_limit_default : limits.stickers_faved_limit_default),
                "premiumLimit": .int(gif ? limits.saved_gifs_limit_premium : limits.stickers_faved_limit_premium)
            ]), let text = feedback["text"]?.asString else { return }
            if let title = feedback["title"]?.asString {
                LoomAppUI.toast(text, title: title, for: context.window, callback: { _ in
                    AppActions.perform(.featureShowPremiumLimit, context, (gif ? .savedGifs : .faveStickers, nil))
                })
            } else {
                LoomAppUI.toast(text, for: context.window)
            }
        }

        var media: [String: Value] = ["kind": .string("file")]
        if file.isVideo && file.isAnimated {
            let saved = data.isGifSaved
            media["gif"] = .string(saved ? "saved" : "unsaved")
            actions[saved ? "removeGif" : "saveGif"] = { toggleFavorite(gif: true, removing: saved) }
        }
        if file.isSticker, let saved = data.isStickerSaved {
            media["sticker"] = .record(["set": .bool(file.stickerReference != nil), "saved": .bool(saved)])
            if let reference = file.stickerReference {
                actions["stickerSet"] = { ChatMediaUIHooks.shared.showStickerPack(context, peerId, [.stickers(reference)]) }
            }
            actions["faveSticker"] = { toggleFavorite(gif: false, removing: saved) }
        }
        if resourceData.complete, file.isMusic || file.isVoice, let list = data.notifications {
            let settings = NotificationSoundSettings.extract(from: context.appConfiguration)
            let contains = list.sounds.contains(where: { $0.file.fileId.id == file.fileId.id })
            if let action = messageMenuPresentation([
                "kind": .string("ringtone"), "saved": .bool(contains),
                "size": .int(Int(file.size ?? 0)), "maxSize": .int(settings.maxSize),
                "duration": .int(Int(file.duration ?? 0)), "maxDuration": .int(settings.maxDuration),
                "count": .int(list.sounds.count), "maxCount": .int(settings.maxSavedCount)
            ])?.asString {
                media["ringtone"] = .string(action)
                actions["ringtone"] = {
                    let reference: FileMediaReference = .message(message: .init(message), media: file)
                    let signal = contains ? context.engine.peers.removeNotificationSound(file: reference) : context.engine.peers.saveNotificationSound(file: reference)
                    _ = data.chatInteraction.messageWait(signal, on: message.id)?.start(error: { error in
                        LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                    }, completed: {
                        if let text = messageMenuPresentation(["kind": .string("ringtoneFeedback"), "removed": .bool(contains)])?.asString {
                            LoomAppUI.toast(text, for: context.window)
                        }
                    })
                }
            }
        }
        if isHLSVideo(file: file), let quality = HLSQualitySet(baseFile: .message(message: MessageReference(message), media: file)) {
            let downloadOrShow: (TelegramMediaFile) -> Void = { file in
                let status = chatMessageFileStatus(context: context, message: message, file: file)
                |> take(1)
                |> deliverOnMainQueue
                _ = status.startStandalone(next: { status in
                    if status != .Local {
                        _ = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: MessageReference(message), file: file, userInitiated: true).startStandalone()
                    }
                    guard let text = messageMenuPresentation(["kind": .string("downloadFeedback"), "local": .bool(status == .Local)])?.asString else { return }
                    LoomAppUI.toast(text, for: context.window, callback: { _ in
                        if status == .Local {
                            showInFinder(file, account: context.account)
                        } else {
                            ChatHistoryUIHooks.shared.makeDownloadSearch(context)
                        }
                    })
                })
            }
            let variants = quality.qualityFiles.map { key, value -> Value in
                if value.media.size != nil { actions["hls:\(key)"] = { downloadOrShow(value.media) } }
                return .record([
                    "key": .int(key), "quality": .int(ChatNavigationHooks.shared.roundToStandardQuality(key)),
                    "size": value.media.size.map { .string(String.prettySized(with: $0)) } ?? .null
                ])
            }
            if context.isPremium, file.size != nil { actions["hls:original"] = { downloadOrShow(file) } }
            media["hls"] = messageMenuPresentation([
                "kind": .string("videoDownload"), "premium": .bool(context.isPremium),
                "originalSize": file.size.map { .string(String.prettySized(with: $0)) } ?? .null, "variants": .list(variants)
            ])
        } else {
            actions["saveFile"] = { saveAs(file, context: context, message: message) }
        }
        facts["media"] = .record(LoomRecord(media))
    } else if let image = data.image {
        facts["media"] = .record(["kind": .string("image"), "complete": .bool(resourceData.complete)])
        actions["saveImage"] = { saveImageAs(image, context: context, message: message) }
    }
}

private func buildChatMenuPinFacts(_ facts: inout [String: Value], actions: inout [String: () -> Void], data: ChatMenuItemsData, peer: Peer?, isService: Bool) {
    let context = data.chatInteraction.interactionContext
    guard let peer else { return }
    let messageId = data.message.id
    let channel = peer as? TelegramChannel
    let group = peer as? TelegramGroup
    let presentation = messageMenuPresentation([
        "scheduled": .bool(data.message.isScheduledMessage),
        "deleted": .bool(peer.isDeleted),
        "sent": .bool(!data.message.flags.contains(.Failed) && !data.message.flags.contains(.Unsent) && !data.message.flags.contains(.Sending)),
        "samePeer": .bool(data.peerId == messageId.peerId),
        "service": .bool(isService),
        "custom": .bool(data.chatInteraction.mode.customChatContents != nil),
        "ephemeralNoReply": facts["ephemeralNoReply"] ?? .bool(false),
        "pinned": .bool(data.message.tags.contains(.pinned)),
        "older": .bool(data.pinnedMessage?.others.last.map { $0 > data.message.id } ?? false),
        "channelCanPin": .bool(channel.map { $0.hasPermission(.pinMessages) || ($0.isChannel && $0.hasPermission(.editAllMessages)) } ?? false),
        "supergroup": .bool(channel?.isSupergroup == true),
        "canSend": .bool(peer.canSendMessage(data.chatMode.isThreadMode || data.chatMode.isTopicMode, media: data.message.media.first, threadData: data.chatInteraction.presentation.threadInfo)),
        "thread": .bool(data.chatMode.isThreadMode),
        "pinnedMode": .bool(data.chatMode == .pinned),
        "isSelf": .bool(messageId.peerId == context.peerId),
        "groupCanPin": .bool(group?.canPinMessage == true),
        "dialogCanPin": .bool(data.canPinMessage),
        "hasDialogPeer": .bool(data.peer != nil),
        "peerTitle": .string(data.peer?.displayTitle ?? "")
    ])
    guard case let .record(plan)? = presentation else { return }
    let unpin = plan["unpin"] == .bool(true)
    facts["pinned"] = .bool(unpin)
    facts["pinRule"] = plan["rule"]
    actions["pin"] = {
        guard case .record? = plan["spec"] else {
            data.chatInteraction.updatePinned(messageId, unpin, plan["silent"] == .bool(true), false)
            return
        }
        ChatSendPresentation.present(plan["spec"], for: context.window) { response in
            let key = response.selected[0] == true ? "checked" : "unchecked"
            guard case let .record(choice)? = plan[key] else { return }
            data.chatInteraction.updatePinned(messageId, unpin, choice["silent"] == .bool(true), choice["peerOnly"] == .bool(true))
        }
    }
}

private func buildChatMenuForwardFacts(
    _ facts: inout [String: Value],
    actions: inout [String: () -> Void],
    customRows: inout [String: (LoomRecord) -> [ContextMenuItem]],
    data: ChatMenuItemsData,
    message: Message,
    chatInteraction: ChatInteraction,
    useGroupIfNeeded: Bool,
    source: ChatMenuItemSource
) {
    let context = data.chatInteraction.interactionContext
    let msgs = useGroupIfNeeded ? (data.groupedMessages ?? [data.message]) : [data.message]
    let forwardingAction = ChatForwardMenuAction(chatInteraction: chatInteraction, sources: [data.message] + msgs)
    actions["forward"] = { forwardingAction.openPicker(messages: msgs, entry: .messageMenu) }
    actions["forwardMore"] = { forwardingAction.openPicker(messages: msgs, entry: .moreMenu) }
    let lookup = source.forwardMessageLookup(chatInteraction.getMessages)
    let forwardObject = ChatHistoryUIHooks.shared.makeForwardMessagesObjectObserved(context, [data.message], useGroupIfNeeded, lookup, analyticsContext: forwardingAction.analyticsContext)
    guard data.chatInteraction.mode.customChatContents?.canForwardMessages != true else {
        facts["forward"] = .record(["submenu": .bool(false)])
        return
    }

    func makeItem(_ peer: Peer) -> ContextMenuItem {
        let title = messageMenuPresentation(["kind": .string("forwardTitle"), "isSelf": .bool(peer.id == context.peerId), "title": .string(peer.displayTitle)])?.asString ?? peer.displayTitle
        return ReactionPeerMenu(title: title, handler: {
            if !peer.isCommunity {
                forwardingAction.forward(forwardObject, peerId: peer.id, threadId: nil)
            }
        }, peer: peer, context: context, reaction: nil, message: message, destination: .forward(callback: { destinationPeerId, threadId in
            forwardingAction.forward(forwardObject, peerId: destinationPeerId, threadId: threadId)
        }, canSelect: { destinationPeer in
            return !destinationPeer.isCommunity && forwardObject.possibilityPerformTo(destinationPeer)
        }))
    }

    var peers: [PeerId: Peer] = [data.accountPeer.id: data.accountPeer]
    func row(_ peer: Peer) -> Value {
        peers[peer.id] = peer
        return .record([
            "id": .int(Int(peer.id.toInt64())),
            "accepts": .bool(peer.id != context.peerId && peer.canSendMessage(media: message.media.first) && !peer.isDeleted),
            "secret": .bool(peer.id.namespace == Namespaces.Peer.SecretChat),
        ])
    }
    facts["forward"] = .record([
        "submenu": .bool(true),
        "me": row(data.accountPeer),
        "recent": .list(data.recentUsedPeers.map(row)),
        "favorite": .list(data.favoritePeers.map(row)),
        "dialogs": .list(data.dialogs.map(row)),
        "folders": .list(data.folders.map { Value.string($0.title) }),
    ])
    let folders = data.folders
    customRows["peer"] = { fields in
        guard let id = fields["peer"]?.asInt, let peer = peers[PeerId(Int64(id))] else { return [] }
        return [makeItem(peer)]
    }
    customRows["folder"] = { fields in
        guard let index = fields["folder"]?.asInt, index >= 0, index < folders.count else { return [] }
        let folder = folders[index]
        let item = ContextMenuItem(folder.title, itemImage: FolderIcon(folder).emoticon.drawable.rawValue)
        let submenu = LoomMenuHost.menu([])
        submenu.asyncItemsProvider = { [weak item] completion in
            return (data.folderPeers(folder) |> deliverOnMainQueue).start(next: { peers in
                if peers.isEmpty, let item {
                    item.documentSubmenu = nil
                    item.redraw()
                }
                completion(peers.map { makeItem($0) })
            })
        }
        item.documentSubmenu = submenu
        return [item]
    }
}
