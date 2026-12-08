import Cocoa
import AlertsUI
import AppAnalytics
import BoostUI
import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import DateUtils
import HTMLBubbles
import InAppSettings
import InlineStickerLayer
import InputTextView
import LocalAnimations
import Localization
import MessageUtils
import ObjcUtils
import Postbox
import PremiumStatusUI
import PremiumUI
import StarsUI
import Strings
import SwiftSignalKit
import TGUIKit
import TelegramContext
import DiceCache
import Reactions
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

struct ChatHistoryRowActions {
    var stableId: AnyHashable
    var timeDifference: TimeInterval
    var isSelectable: Bool
    var sending: Bool
    var isFailed: Bool
    var resendFailed: (MessageId) -> Void
    var reply: () -> Bool
    var edit: () -> Bool
    var forward: () -> Bool
    var react: () -> Bool
    var menuItems: (_ rowWidth: CGFloat, _ local: CGPoint) -> Signal<[ContextMenuItem], NoError>
    var menuAdditionView: () -> Signal<Window?, NoError>
    var menuSideView: () -> Signal<Window?, NoError>
    var menuPresentation: AppMenu.Presentation

    func selectMessage(in row: ChatHistoryMessageRow, selected: Bool? = nil) {
        guard isSelectable, let message = row.message else { return }
        row.chatInteraction.withToggledSelectedMessage { current in
            if let selected, selected == current.isSelectedMessageId(message.id) { return current }
            return current.withToggledSelectedMessage(message.id)
        }
    }
}

extension ChatHistoryRowActions {
    static func attachment(_ row: ChatCompactAttachmentItem, message: Message) -> Self {
        compactMessage(row, message: message, sending: row.sending, isFailed: row.isFailed)
    }

    static func compactMessage(_ row: ChatHistoryMessageRow, message: Message, sending: Bool = false, isFailed: Bool = false) -> Self {
        let interaction = row.chatInteraction
        let context = row.context
        return Self(
            stableId: row.stableId,
            timeDifference: context.timeDifference,
            isSelectable: row.isSelectable,
            sending: sending,
            isFailed: isFailed,
            resendFailed: resend(interaction),
            reply: { [weak interaction] in
                guard let interaction, interaction.presentation.canReplyInRestrictedMode,
                      ChatCompactVisibilityBadge.allowsReply(message, accountPeerId: interaction.interactionContext.peerId) else { return false }
                interaction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
                return true
            },
            edit: { [weak interaction] in
                guard let interaction, interaction.presentation.state == .normal || interaction.presentation.state == .editing,
                      !Namespaces.Message.allEphemeral.contains(message.id.namespace), message.activeEphemeralReplacementMessage == nil,
                      canEditMessage(message, chatInteraction: interaction, context: interaction.interactionContext) else { return false }
                interaction.beginEditingMessage(message)
                return true
            },
            forward: { [weak interaction] in
                guard let interaction, !interaction.presentation.isSelecting,
                      !ChatCompactVisibilityBadge.hasPrivateNamespace(message) || (!sending && !isFailed),
                      canForwardMessage(message, chatInteraction: interaction) else { return false }
                interaction.forwardMessagesObserved([message], analyticsContext: interaction.captureAnalyticsContext(sourcePeerId: message.id.peerId), entry: .rowAction)
                return true
            },
            react: { [weak row] in
                guard let row else { return false }
                return performQuickReaction(for: message, entry: row.entry, interaction: row.chatInteraction)
            },
            menuItems: { [weak row] _, local in row?.menuItems(in: local) ?? .single([]) },
            menuAdditionView: { [weak row] in
                guard let row else { return .single(nil) }
                return reactionMenu(for: message, entry: row.entry, interaction: row.chatInteraction)
            },
            menuSideView: { [weak interaction] in
                guard let interaction else { return .single(nil) }
                return ChatHistoryRowActions.messageSideMenu(message, interaction: interaction)
            },
            menuPresentation: row.menuPresentation
        )
    }
}

extension ChatHistoryRowActions {
    static func openReplyMessage(_ message: Message, interaction chatInteraction: ChatInteraction) {
        ChatHistoryReply.open(message, interaction: chatInteraction)
    }

    static func share(_ message: Message, interaction: ChatInteraction) {
        let context = interaction.interactionContext
        let origin = interaction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let modal = ChatHistoryUIHooks.shared.makeShareMessagesModalObserved(context, message, analyticsContext: origin) {
            showModal(with: modal, for: context.window)
        }
    }

    static func authorIsChannel(message: Message, account: Account) -> Bool {
        
        let isCrosspostFromChannel = message.isCrosspostFromChannel(account: account)
        
        var sourceReference: SourceReferenceMessageAttribute?
        for attribute in message.attributes {
            if let attribute = attribute as? SourceReferenceMessageAttribute {
                sourceReference = attribute
                break
            }
        }
        
        var authorIsChannel: Bool = false
        if let peer = message.peers[message.id.peerId] as? TelegramChannel {
            if case .broadcast = peer.info {
                
            } else {
                if isCrosspostFromChannel, let sourceReference = sourceReference, let _ = message.peers[sourceReference.messageId.peerId] as? TelegramChannel {
                    authorIsChannel = true
                }
            }
        } else {
            if isCrosspostFromChannel, let _ = message.forwardInfo?.source as? TelegramChannel {
                authorIsChannel = true
            }
        }
        
        
        return authorIsChannel
    }

    static func reactionPermission(for message: Message, interaction: ChatInteraction) -> () -> Bool {
        { [weak interaction] in
            guard let interaction, interaction.mode != .preview, !message.isScheduledMessage,
                  let peer = interaction.peer.flatMap({ $0.id == message.id.peerId ? $0 : nil }) ?? message.peers[message.id.peerId] else { return false }
            return interaction.presentation.canSendReactions(to: peer)
        }
    }

    static func reactionIsEligible(for message: Message, entry: ChatHistoryEntry, isPeerSavedMessages: Bool) -> Bool {
        guard message.peers[message.id.peerId] != nil, message.activeEphemeralReplacementMessage == nil,
              !entry.isFakeMessage, !isPeerSavedMessages, message.id.namespace == Namespaces.Message.Cloud,
              message.id.peerId.namespace != Namespaces.Peer.SecretChat, message.adAttribute == nil,
              entry.additionalData.updatingMedia == nil, !message.flags.contains(.Unsent),
              !entry.messages.contains(where: { message in
                  message.flags.contains(.Failed) || message.attributes.contains {
                      ($0 as? EphemeralOutgoingMessageAttribute)?.state == .failed
                  }
              }) else { return false }
        if let action = message.media.lazy.compactMap({ $0 as? TelegramMediaAction }).first {
            return serviceReactionIsEligible(action.action, flags: message.flags)
        }
        return true
    }

    static func reactionMessageAction(for messageId: MessageId, interaction chatInteraction: ChatInteraction, canApplyReaction: @escaping () -> Bool) -> (@escaping (Message) -> Void) -> Void {
        let updatingMedia = chatInteraction.interactionContext.account.pendingUpdateMessageManager.updatingMessageMedia
        return { [weak chatInteraction] action in
            guard let chatInteraction, canApplyReaction() else { return }
            _ = (combineLatest(chatInteraction.getMessages([messageId], false), updatingMedia)
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { messages, updatingMedia in
                guard let current = messages.first,
                      canApplyReaction(), updatingMedia[messageId] == nil,
                      !current.flags.contains(.Unsent), !current.flags.contains(.Failed),
                      current.activeEphemeralReplacementMessage == nil,
                      current.adAttribute == nil, !current.containsSecretMedia,
                      !ChatMessageEligibility.isUnsupported(current) else { return }
                if current.extendedMedia is TelegramMediaAction, !current.flags.contains(.ReactionsArePossible) {
                    return
                }
                if let media = current.extendedMedia as? TelegramMediaStory, media.isMention {
                    return
                }
                action(current)
            })
        }
    }

    static func serviceReactionIsEligible(_ action: TelegramMediaActionType, flags: MessageFlags) -> Bool {
        if flags.contains(.ReactionsArePossible) { return true }
        switch action {
        case .unknown, .groupCreated, .channelMigratedFromGroup, .groupMigratedToChannel, .historyCleared, .customText, .botDomainAccessGranted, .botAppAccessGranted, .botSentSecureValues, .phoneNumberRequest, .webViewData, .topicCreated, .attachMenuBotAllowed, .requestedPeer, .giveawayLaunched, .suggestedPostApprovalStatus, .suggestedPostSuccess, .suggestedPostRefund:
            return false
        default:
            return true
        }
    }

    static func performQuickReaction(for message: Message, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction) -> Bool {
        guard chatInteraction.mode != .preview,
              reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: chatInteraction.isPeerSavedMessages) else { return false }
        let context = chatInteraction.interactionContext
        let value = ChatHistoryUIHooks.shared.reactionSettings(context).quickReaction
        var reaction: MessageReaction.Reaction?
            
        let messageId = message.id
        let builtinEnabled = entry.additionalData.reactions?.enabledValues ?? []
        let allowed = chatInteraction.presentation.allowedReactions
        let isSelected = message.effectiveReactions(isTags: context.peerId == message.id.peerId)?.contains(where: { $0.value == value && $0.isSelected }) == true
        if isSelected, value != .stars {
            reaction = value
        } else if let allowed = allowed {
            switch allowed {
            case .all:
                switch value {
                case .builtin:
                    reaction = value
                case .custom:
                    reaction = context.isPremium ? value : builtinEnabled.first
                case .stars:
                    break
                }
            case let .limited(array):
                if array.contains(value) {
                    reaction = value
                } else {
                    reaction = builtinEnabled.first(where: { array.contains($0) })
                }
            case .empty:
                break
            }
        } else {
            switch value {
            case .custom:
                reaction = context.isPremium ? value : builtinEnabled.first
            case .builtin:
                reaction = value
            case .stars:
                break
            }
        }
        if let reaction = reaction {
            let isRemoving = message.effectiveReactions(isTags: context.peerId == message.id.peerId)?.contains(where: { $0.value == reaction && $0.isSelected }) == true
            guard isRemoving || reactionPermission(for: message, interaction: chatInteraction)() else {
                chatInteraction.showRestrictionToast(L.chat.sendReactionRestricted)
                return false
            }
            if context.isFrozen {
                AppActions.perform(.chatInterfaceFreezeAlert, context)
            } else {
                chatAnalyticsReact(reaction, message: message, isTags: context.peerId == message.id.peerId, via: .click)
                context.reactions.react(messageId, reaction: reaction, values: ChatHistoryUIHooks.shared.messageNewReactions(message, reaction.toUpdate(), context.peerId == message.id.peerId))
            }
        }
        return false
    }

    static func reactionMenu(for message: Message, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction) -> Signal<Window?, NoError> {
        guard reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: chatInteraction.isPeerSavedMessages) else { return .single(nil) }
        let reactionPermission = self.reactionPermission(for: message, interaction: chatInteraction)
        guard reactionPermission() else { return .single(nil) }
        let reactionMessageAction = self.reactionMessageAction(for: message.id, interaction: chatInteraction, canApplyReaction: reactionPermission)
        if let peer = chatInteraction.presentation.mainPeer {
            let context = chatInteraction.interactionContext
            let peerId = chatInteraction.peerId
            let inherited = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
            let origin = inherited.restricting(peerId: peer.id)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let openSavedTagsPremium: () -> Void = {
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: origin)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                prem(with: PremiumBoardingController(context: context, source: .saved_tags, openFeatures: true, analyticsContext: origin), for: context.window)
            }
            
            let builtin = context.reactions.stateValue
            let peerAllowed: Signal<PeerAllowedReactions?, NoError> = getCachedDataView(peerId: peerId, postbox: context.account.postbox)
            |> map { cachedData in
                if let cachedData = cachedData as? CachedGroupData {
                    return cachedData.reactionSettings.knownValue?.allowedReactions
                } else if let cachedData = cachedData as? CachedChannelData {
                    return cachedData.reactionSettings.knownValue?.allowedReactions
                } else {
                    return nil
                }
            }
            |> take(1)
            
            let starsAllowed: Signal<Bool?, NoError> = getCachedDataView(peerId: peerId, postbox: context.account.postbox)
            |> map { cachedData in
                if let cachedData = cachedData as? CachedGroupData {
                    return cachedData.reactionSettings.knownValue?.starsAllowed
                } else if let cachedData = cachedData as? CachedChannelData {
                    return cachedData.reactionSettings.knownValue?.starsAllowed
                } else {
                    return nil
                }
            }
            |> take(1)
            
            let maximumReactionsLimit: Signal<Int32?, NoError> = getCachedDataView(peerId: peerId, postbox: context.account.postbox)
            |> map { cachedData in
                if let cachedData = cachedData as? CachedChannelData {
                    return cachedData.reactionSettings.knownValue?.maxReactionCount
                } else {
                    return nil
                }
            }
            |> take(1)

            
            let isTags = context.peerId == peerId

            
            
            let reactions:Signal<[RecentReactionItem], NoError> = context.diceCache.top_reactions |> map { view in
                
                var recentReactionsView: OrderedItemListView?
                var topReactionsView: OrderedItemListView?
                var defaultTagReactions: OrderedItemListView?
                for orderedView in view.orderedItemListsViews {
                    if orderedView.collectionId == Namespaces.OrderedItemList.CloudRecentReactions {
                        recentReactionsView = orderedView
                    } else if orderedView.collectionId == Namespaces.OrderedItemList.CloudTopReactions {
                        topReactionsView = orderedView
                    } else if orderedView.collectionId == Namespaces.OrderedItemList.CloudDefaultTagReactions {
                        defaultTagReactions = orderedView
                    }
                }
                var recentReactionsItems:[RecentReactionItem] = []
                var topReactionsItems:[RecentReactionItem] = []
                var defaultTagReactionsItems:[RecentReactionItem] = []

                if let recentReactionsView = recentReactionsView {
                    for item in recentReactionsView.items {
                        guard let item = item.contents.get(RecentReactionItem.self) else {
                            continue
                        }
                        recentReactionsItems.append(item)
                    }
                }
                if let defaultTagReactions = defaultTagReactions {
                    for item in defaultTagReactions.items {
                        guard let item = item.contents.get(RecentReactionItem.self) else {
                            continue
                        }
                        defaultTagReactionsItems.append(item)
                    }
                }
                if let topReactionsView = topReactionsView {
                    for item in topReactionsView.items {
                        guard let item = item.contents.get(RecentReactionItem.self) else {
                            continue
                        }
                        topReactionsItems.append(item)
                    }
                }
                if !defaultTagReactionsItems.isEmpty, isTags {
                    return defaultTagReactionsItems
                }
                return topReactionsItems.filter { value in
                    if context.isPremium {
                        return true
                    } else {
                        if case .custom = value.content {
                            return false
                        } else {
                            return true
                        }
                    }
                }
            }
            
            
            let tagsThreadId = chatInteraction.chatLocation.threadId
            let orderedReactions: Signal<[RecentReactionItem], NoError>
            if isTags {
                orderedReactions = reactions |> mapToSignal { defaults -> Signal<[RecentReactionItem], NoError> in
                    return context.engine.data.get(TelegramEngine.EngineData.Item.Messages.SavedMessageTagStats(peerId: context.peerId, threadId: tagsThreadId))
                    |> mapToSignal { stats -> Signal<[RecentReactionItem], NoError> in
                        let used = stats.filter { $0.value > 0 }.sorted(by: { lhs, rhs in
                            if lhs.value != rhs.value {
                                return lhs.value > rhs.value
                            }
                            return lhs.key < rhs.key
                        }).map(\.key)
                        var fileIds: [Int64] = []
                        for reaction in used {
                            if case let .custom(fileId) = reaction, !fileIds.contains(fileId) {
                                fileIds.append(fileId)
                            }
                        }
                        return context.engine.stickers.resolveInlineStickers(fileIds: fileIds)
                        |> map { files -> [RecentReactionItem] in
                            var result: [RecentReactionItem] = []
                            for reaction in used {
                                switch reaction {
                                case let .builtin(emoji):
                                    result.append(RecentReactionItem(.builtin(emoji)))
                                case let .custom(fileId):
                                    if let file = files[fileId] {
                                        result.append(RecentReactionItem(.custom(TelegramMediaFile.Accessor(file))))
                                    }
                                case .stars:
                                    break
                                }
                            }
                            let reactionKey:(RecentReactionItem) -> String = { item in
                                switch item.content {
                                case let .builtin(emoji):
                                    return "b" + emoji
                                case let .custom(file):
                                    return "c\(file.fileId.id)"
                                case .stars:
                                    return "s"
                                }
                            }
                            var existing = Set(result.map(reactionKey))
                            for item in defaults where existing.insert(reactionKey(item)).inserted {
                                result.append(item)
                            }
                            return result
                        }
                    }
                }
            } else {
                orderedReactions = reactions
            }

            let signal = combineLatest(queue: .mainQueue(), builtin, peerAllowed, orderedReactions, maximumReactionsLimit, starsAllowed)
            |> take(1)

            let canApplyReaction: (MessageReaction.Reaction) -> Bool = { value in
                if value != .stars, message.effectiveReactions(isTags: isTags)?.contains(where: { $0.value == value && $0.isSelected }) == true {
                    return true
                }
                return reactionPermission()
            }
            let messageId = message.id
            let applyStarsReaction: (NSRect?) -> Void = { fromRect in
                reactionMessageAction { current in
                    context.reactions.sendStarsReaction(current.id, count: 1, fromRect: fromRect)
                }
            }
            let applyReaction: (UpdateMessageReaction, NSRect?, Bool) -> Void = { [weak chatInteraction] value, fromRect, isLarge in
                guard let chatInteraction, isTags || canApplyReaction(value.reaction) else { return }
                _ = (chatInteraction.getMessages([messageId], false)
                |> take(1)
                |> deliverOnMainQueue).startStandalone(next: { messages in
                    guard let current = messages.first else { return }
                    let isRemoving = value.reaction != .stars && current.effectiveReactions(isTags: isTags)?.contains(where: { $0.value == value.reaction && $0.isSelected }) == true
                    guard isTags || isRemoving || reactionPermission() else { return }
                    let updated = ChatHistoryUIHooks.shared.messageNewReactions(current, value, isTags)
                    context.reactions.react(messageId, reaction: value.reaction, values: updated, fromRect: fromRect, storeAsRecentlyUsed: true, isLarge: isLarge)
                })
            }

            return origin.preservingPresentation(signal) |> map { builtin, peerAllowed, reactions, maximumReactionsLimit, starsAllowed in
                let enabled = builtin?.enabled ?? []

                var available:[ContextReaction] = []
                
                let allowed = peerAllowed
                
                var accessToAll: Bool
                
                let isSelected:(MessageReaction.Reaction)->Bool = { reaction in
                    return message.effectiveReactions(isTags: isTags)?.contains(where: { $0.value == reaction && $0.isSelected }) ?? false
                }

                if isTags {
                    accessToAll = true
                } else if peer.isChannel {
                   accessToAll = false
                } else if let peerAllowed = peerAllowed {
                    switch peerAllowed {
                    case .all:
                        accessToAll = true
                    case .limited, .empty:
                        accessToAll = false
                    }
                } else {
                    accessToAll = true
                }
                
                let topReactions = reactions
                if !accessToAll {
                    if let reactions = builtin {
                        if let allowed = allowed {
                            switch allowed {
                            case .all:
                                available = reactions.enabled.map {
                                    .builtin(value: $0.value, staticFile: $0.staticIcon._parse(), selectFile: $0.selectAnimation._parse(), appearFile: $0.appearAnimation._parse(), isSelected: isSelected($0.value))
                                }
                            case let .limited(array):
                                available = array.compactMap { reaction -> ContextReaction? in
                                    switch reaction {
                                    case .builtin:
                                        if let first = reactions.enabled.first(where: { $0.value == reaction }) {
                                            return .builtin(value: first.value, staticFile: first.staticIcon._parse(), selectFile: first.selectAnimation._parse(), appearFile: first.appearAnimation._parse(), isSelected: isSelected(reaction))
                                        } else {
                                            return nil
                                        }
                                    case let .custom(fileId):
                                        let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                                        let resolvedFile: TelegramMediaFile? = (message.associatedMedia[mediaId] as? TelegramMediaFile) ?? topReactions.compactMap { item -> TelegramMediaFile? in
                                            if case let .custom(file) = item.content, file.fileId.id == fileId {
                                                return file._parse()
                                            }
                                            return nil
                                        }.first
                                        return .custom(value: reaction, fileId: fileId, resolvedFile, isSelected: isSelected(reaction))
                                    case .stars:
                                        return nil
                                    }
                                }
                            case .empty:
                                available = []
                            }
                        } else {
                            available = []
                        }
                    }
                } else {
                    available = reactions.compactMap { value in
                        switch value.content {
                        case let .builtin(emoji):
                            if let generic = enabled.first(where: { $0.value.string == emoji }) {
                                return .builtin(value: generic.value, staticFile: generic.staticIcon._parse(), selectFile: generic.selectAnimation._parse(), appearFile: generic.appearAnimation._parse(), isSelected: isSelected(generic.value))
                            } else {
                                return nil
                            }
                        case let .custom(file):
                            let fileId = file.fileId.id
                            return .custom(value: .custom(fileId), fileId: fileId, file._parse(), isSelected: isSelected(.custom(fileId)))
                        case .stars:
                            return nil
                        }
                    }
                }
                
                var uniqueLimit: Int = .max
                
                if let maximumReactionsLimit = maximumReactionsLimit {
                    uniqueLimit = Int(maximumReactionsLimit)
                } else if let value = context.appConfiguration.data?["reactions_uniq_max"] as? Double {
                    uniqueLimit = Int(value)
                }
                
                            
                if let reactions = message.effectiveReactions(isTags: isTags), reactions.count >= uniqueLimit {
                    available = reactions.compactMap { reaction in
                        switch reaction.value {
                        case let .custom(fileId):
                            let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                            return .custom(value: reaction.value, fileId: fileId, message.associatedMedia[mediaId] as? TelegramMediaFile, isSelected: isSelected(reaction.value))
                        case .builtin:
                            if let generic = enabled.first(where: { $0.value == reaction.value }) {
                                return .builtin(value: generic.value, staticFile: generic.staticIcon._parse(), selectFile: generic.selectAnimation._parse(), appearFile: generic.appearAnimation._parse(), isSelected: isSelected(reaction.value))
                            } else {
                                return nil
                            }
                        case .stars:
                            return nil
                        }
                    }
                    accessToAll = false
                }
                
                if let starsAllowed, starsAllowed {
                    available.insert(.stars(file: LocalAnimatedSticker.premium_reaction_6.file, isSelected: isSelected(.stars)), at: 0)
                }
                
                guard !available.isEmpty else {
                    return nil
                }
                
                
                if isTags, !context.isPremium {
                   accessToAll = false
                }

                let canExpandLimited = !accessToAll && available.count > 7 && !(isTags && !context.isPremium)
                let canExpand = accessToAll || canExpandLimited
                let expandedAllowed: [ContextReaction]? = canExpandLimited ? available.filter { $0.value != .stars } : nil

                if canExpand {
                    available = Array(available.prefix(7))
                }

                let width = ContextAddReactionsListView.width(for: available.count, maxCount: 7, allowToAll: canExpand)
                let aboveText: String?
                if isTags {
                    if context.isPremium {
                        aboveText = L.chatReactions.tagMessage
                    } else {
                        aboveText = L.chatReactions.tagMessagePremium
                    }
                } else {
                    aboveText = nil
                }
                
                let w_width = width + 20 + (accessToAll ? 0 : 0)
                
                let aboveLayout: TextViewLayout?
                if let aboveText = aboveText {
                    let color = theme.colors.darkGrayText.withAlphaComponent(0.8)
                    let link = theme.colors.link.withAlphaComponent(0.8)
                    let attributed = parseMarkdownIntoAttributedString(aboveText, attributes: .init(body: .init(font: .normal(.text), textColor: color), bold: .init(font: .medium(.text), textColor: color), link: .init(font: .normal(.text), textColor: link), linkAttribute: { link in
                        return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                            openSavedTagsPremium()
                        }))
                    })).detectBold(with: .medium(.text))
                    aboveLayout = TextViewLayout(attributed, maximumNumberOfLines: 2, alignment: .center)
                    aboveLayout?.measure(width: w_width - 24)
                    aboveLayout?.interactions = LinkHooks.shared.globalLinkExecutor()
                } else {
                    aboveLayout = nil
                }
                
                let rect = NSMakeRect(0, 0, w_width, 40 + 20 + (aboveLayout != nil ? aboveLayout!.layoutSize.height + 4 : 0))
                
                
                let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
                panel._canBecomeMain = false
                panel._canBecomeKey = false
                panel.level = .popUpMenu
                panel.backgroundColor = .clear
                panel.isOpaque = false
                panel.hasShadow = false
                

                let reveal:((ContextAddReactionsListView & StickerFramesCollector)->Void)?
                let prepareReveal: (() -> Void)?
                
                
                var selectedItems: [ChatHistoryEmojiSelectedItem] = []

                if let reactions = message.effectiveReactions(isTags: isTags) {
                    for reaction in reactions {
                        if reaction.isSelected {
                            switch reaction.value {
                            case let .builtin(emoji):
                                selectedItems.append(.init(source: .builtin(emoji), type: .transparent))
                            case let .custom(fileId):
                                selectedItems.append(.init(source: .custom(fileId), type: .transparent))
                            case .stars:
                                break
                            }
                        }
                    }
                }
                
                let orderedTagItems: [RecentReactionItem]? = isTags ? reactions : nil

                if canExpand {
                    var preparedWindow: ChatHistoryReactionsWindow?
                    let prepareWindow: () -> ChatHistoryReactionsWindow = {
                        if let preparedWindow {
                            return preparedWindow
                        }
                        let react: (StickerPackItem, NSRect?, Bool) -> Void = { sticker, fromRect, isLarge in
                            let parsedFile = sticker.file._parse()
                            let value: UpdateMessageReaction
                            if let bundle = parsedFile.stickerText {
                                value = .builtin(bundle)
                            } else {
                                value = .custom(fileId: parsedFile.fileId.id, file: parsedFile)
                            }
                            guard isTags || canApplyReaction(value.reaction) else { return }
                            var contains: Bool = false
                            for reaction in reactions {
                                switch reaction.content {
                                case let .custom(file):
                                    if file.fileId == parsedFile.fileId {
                                        contains = true
                                        break
                                    }
                                default:
                                    break
                                }
                            }

                            if isTags, !context.isPremium, !isSelected(value.reaction) {
                                openSavedTagsPremium()
                            } else {
                                if case .custom = value, !isSelected(value.reaction), !context.isPremium && parsedFile.isPremiumEmoji, !contains {
                                    showModalText(for: context.window, text: L.customReaction.premiumAlert, callback: { _ in
                                        prem(with: PremiumBoardingController(context: context, source: .premium_stickers), for: context.window)
                                    })
                                } else {
                                    chatAnalyticsReact(value.reaction, message: message, isTags: isTags, via: .rightClick)
                                    applyReaction(value, fromRect, isLarge)
                                }
                            }
                        }
                        let window = ChatHistoryUIHooks.shared.makeReactionsWindow(context, message.id.peerId, selectedItems, orderedTagItems, expandedAllowed, { sticker, fromRect in
                            react(sticker, fromRect, false)
                        }, isTags ? nil : { sticker, fromRect in
                            react(sticker, fromRect, true)
                        })
                        preparedWindow = window
                        return window
                    }
                    prepareReveal = {
                        _ = prepareWindow()
                    }
                    reveal = { view in
                        let window = prepareWindow()
                        preparedWindow = nil
                        window.showChatHistoryReactions(view)
                    }
                } else {
                    prepareReveal = nil
                    reveal = nil
                }
                
                
                let view = ContextAddReactionsListView(frame: rect, context: context, list: available, add: { value, checkPrem, fromRect in
                    guard isTags || canApplyReaction(value) else { return }
                    if isTags, !context.isPremium, !isSelected(value) {
                        openSavedTagsPremium()
                    } else {
                        chatAnalyticsReact(value, message: message, isTags: isTags, via: .rightClick)
                        if value == .stars {
                            applyStarsReaction(fromRect)
                        } else {
                            applyReaction(value.toUpdate(), fromRect, false)
                        }
                    }
                }, addLarge: isTags ? nil : { value, fromRect in
                    guard isTags || canApplyReaction(value) else { return }
                    applyReaction(value.toUpdate(), fromRect, true)
                }, canSendReactions: reactionPermission, radiusLayer: nil, revealReactions: reveal, aboveText: aboveLayout, message: message)
                view.prepareReveal = prepareReveal
                
                
                panel.contentView?.addSubview(view)
                panel.contentView?.wantsLayer = true
                view.autoresizingMask = [.width, .height]
                return panel
            }
        }
        return .single(nil)
    }

    static func messageSideMenu(_ message: Message, interaction chatInteraction: ChatInteraction) -> Signal<Window?, NoError> {
        return shortcutsMenu(for: message, interaction: chatInteraction)
    }

    static func shortcutsMenu(for message: Message, interaction chatInteraction: ChatInteraction) -> Signal<Window?, NoError> {
        let context = chatInteraction.interactionContext
        guard !context.isFrozen else { return .single(nil) }
        let found: [ChatCustomActionChip]?
        if let contents = chatInteraction.mode.customChatContents {
            found = contents.messageActionChips(message)
        } else {
            found = ChatAgentHooks.shared.messageShortcuts?(context, message)
        }
        guard let found, !found.isEmpty else {
            return .single(nil)
        }
        let chips = found.map { chip in
            ChatCustomActionChip(id: chip.id, title: chip.title, icon: chip.icon, iconFileId: chip.iconFileId, style: chip.style, isRunning: chip.isRunning, tap: { view in
                AppMenu.closeAll()
                chip.tap(view)
            })
        }
        return .single(ChatHistoryRowActions.shortcutsPanel(chips, context: context))
    }

    private static func shortcutsPanel(_ chips: [ChatCustomActionChip], context: any AccountContextProtocol) -> Window {
        let inset: CGFloat = 8
        let strip = ChatActionChipsView(frame: NSMakeRect(inset, inset, 10, 10))
        strip.isVertical = true
        strip.solidTint = theme.colors.background.withAlphaComponent(0.88)
        strip.context = context
        strip.update(chips, animated: false)
        let size = strip.contentSize
        let rect = NSMakeRect(0, 0, size.width + inset * 2, size.height + inset * 2)
        strip.frame = NSMakeRect(inset, inset, size.width, size.height)
        let panel = Window(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView?.wantsLayer = true
        panel.contentView?.addSubview(strip)
        return panel
    }
}

extension ChatHistoryRowActions {
    static func adminBadgeInteraction(_ view: NSView, context: any AccountContextProtocol, chatInteraction: ChatInteraction, message: Message?, authorId adminBadgeAuthorId: PeerId?,
                                      canEdit adminBadgeCanEdit: Bool, tag: String, rankType adminBadgeRankType: AdminBadgeType) {
        let origin: AnalyticsContext
        if let message, !message.containsSecretMedia {
            origin = chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId).restricting(peerId: message.author?.id ?? message.id.peerId).restricting(peerId: adminBadgeAuthorId ?? message.id.peerId)
        } else {
            origin = Analytics.shared.unresolvedContext()
        }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if adminBadgeCanEdit, let authorId = adminBadgeAuthorId, let channel = chatInteraction.peer as? TelegramChannel {
            let peerId = channel.id
            let targetOrigin = origin.restricting(peerId: peerId).restricting(peerId: authorId)
            let presentation = targetOrigin.beginPresentation()
            defer { presentation.end() }
            let fetchParticipant = context.peerChannelMemberCategoriesContextsManager.fetchParticipant(peerId: peerId, participantId: authorId)
            _ = targetOrigin.preservingPresentation(showModalProgress(signal: fetchParticipant, for: context.window)).start(next: { [weak view] rendered in
                guard let rendered = rendered else { return }
                let deliveredOrigin = targetOrigin.restricting(peerId: rendered.peer.id).restricting(peerId: rendered.participant.peerId)
                let presentation = deliveredOrigin.beginPresentation()
                defer { presentation.end() }
                if let controller = ChatHistoryUIHooks.shared.makeChannelParticipantControllerObserved(context, peerId, rendered, analyticsContext: deliveredOrigin) {
                    showModal(with: controller, for: context.window, morphSource: { [weak view] in view })
                }
            })
        } else {
            let authorName = message?.author?.compactDisplayTitle ?? ""
            let groupName = chatInteraction.peer?.compactDisplayTitle ?? ""
            ChatNavigationHooks.shared.showUserTagInfoObserved(context, tag, authorName, groupName, adminBadgeRankType, context.window, analyticsContext: origin)
        }
    }
}
