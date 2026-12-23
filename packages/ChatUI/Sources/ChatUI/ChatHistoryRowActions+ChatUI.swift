import LoomAppKit
import AppAnalytics
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LocalAnimations
import LoomCore
import Postbox
import SwiftSignalKit
import Foundation; import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

public enum ChatReactionSlot {
    private static var active: StickerFrameSource?

    static func reveal(_ source: StickerFrameSource, using show: (ObjectIdentifier) -> Void) {
        precondition(Thread.isMainThread)
        let previous = active
        active = source
        defer { active = previous }
        show(ObjectIdentifier(source.view))
    }

    public static func source(for slot: ObjectIdentifier) -> StickerFrameSource? {
        guard Thread.isMainThread, let active, ObjectIdentifier(active.view) == slot else { return nil }
        return active
    }
}

extension ChatHistoryRowActions {
    private struct ReactionRequest {
        enum Gesture: String {
            case quick
            case large
            case expanded
        }

        let gesture: Gesture
        let value: UpdateMessageReaction
        let sourceRect: NSRect?
        var isLarge = false
        var sticker: TelegramMediaFile?
    }

    private enum ReactionAction: String {
        case savedTagPremium
        case stickerPremium
        case stars
        case react
        case reactWithoutAnalytics
    }

    static func makeReactionMenu(for message: Message, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction) -> Signal<PlatformWindow?, NoError> {
        guard reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: chatInteraction.isPeerSavedMessages) else { return .single(nil) }
        let reactionPermission = self.reactionPermission(for: message, interaction: chatInteraction)
        guard reactionPermission(), let peer = chatInteraction.presentation.mainPeer else { return .single(nil) }
        let reactionMessageAction = self.reactionMessageAction(for: message.id, interaction: chatInteraction, canApplyReaction: reactionPermission)

        let context = chatInteraction.interactionContext
        let peerId = chatInteraction.peerId
        let isTags = context.peerId == peerId
        let inherited = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        let origin = inherited.restricting(peerId: peer.id)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }

        let openSavedTagsPremium: () -> Void = {
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: origin)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .savedTags, true, nil, origin))
        }

        let settings = peerReactionSettings(peerId: peerId, postbox: context.account.postbox)
        let orderedReactions = orderedReactionItems(context: context, isTags: isTags, threadId: chatInteraction.chatLocation.threadId)
        let signal = combineLatest(queue: .mainQueue(), context.reactions.stateValue, settings, orderedReactions) |> take(1)

        let messageReactions = message.effectiveReactions(isTags: isTags)
        let selectedValues = Set((messageReactions ?? []).lazy.filter(\.isSelected).map(\.value))
        let canApplyReaction: (MessageReaction.Reaction) -> Bool = { ($0 != .stars && selectedValues.contains($0)) || reactionPermission() }
        let messageId = message.id
        let applyStarsReaction: (NSRect?) -> Void = { fromRect in
            reactionMessageAction { context.reactions.sendStarsReaction($0.id, count: 1, fromRect: fromRect) }
        }
        let applyReaction: (UpdateMessageReaction, NSRect?, Bool) -> Void = { [weak chatInteraction] value, fromRect, isLarge in
            guard let chatInteraction, isTags || canApplyReaction(value.reaction) else { return }
            _ = (chatInteraction.getMessages([messageId], false) |> take(1) |> deliverOnMainQueue).startStandalone(next: { messages in
                guard let current = messages.first else { return }
                let isRemoving = value.reaction != .stars && current.effectiveReactions(isTags: isTags)?.contains(where: { $0.value == value.reaction && $0.isSelected }) == true
                guard isTags || isRemoving || reactionPermission() else { return }
                let updated = ChatHistoryUIHooks.shared.messageNewReactions(current, value, isTags)
                context.reactions.react(messageId, reaction: value.reaction, values: updated, fromRect: fromRect, storeAsRecentlyUsed: true, isLarge: isLarge)
            })
        }

        return origin.preservingPresentation(signal) |> map { builtin, settings, reactions in
            let (available, accessToAll) = resolveReactionList(builtin: builtin, peerAllowed: settings.allowed, reactions: reactions, maxLimit: settings.maxLimit, starsAllowed: settings.starsAllowed, peer: peer, message: message, messageReactions: messageReactions, isTags: isTags, context: context, selected: selectedValues)
            guard !available.isEmpty else { return nil }

            let compact = LoomSkinHost.token("messageMenuLayout", screen: "chat.message.menu") == 1
            let menuInput: Value = .record(["tags": .bool(isTags), "premium": .bool(context.isPremium)])
            guard case let .record(menu)? = reactionPalette.format(menuInput) else { return nil }

            let width = compact ? 269 : ContextAddReactionsListView.width(for: available.count, maxCount: 7, allowToAll: accessToAll) + 20
            let aboveText = menu["tagHint"]?.asString.map { ContextAddReactionsListView.premiumHint($0, width: width, compact: compact, openPremium: openSavedTagsPremium) }
            let rect = NSMakeRect(0, 0, width, 60 + (aboveText.map { $0.frame.height + (compact ? 5 : 4) } ?? 0))
            let panel = makePopupPanel(rect)
            let recentCustomIds = reactions.compactMap { item -> Value? in
                guard case let .custom(file) = item.content else { return nil }
                return reactionMediaId(file.fileId)
            }
            let submit: (ReactionRequest) -> Void = { request in
                let reaction = request.value.reaction
                guard (request.gesture != .large && isTags) || canApplyReaction(reaction) else { return }
                let custom = if case .custom = reaction { true } else { false }
                let facts: Value = .record([
                    "source": .string(request.gesture.rawValue), "tags": .bool(isTags), "premium": .bool(context.isPremium),
                    "selected": .bool(selectedValues.contains(reaction)), "custom": .bool(custom), "stars": .bool(reaction == .stars),
                    "premiumEmoji": .bool(request.sticker?.isPremiumEmoji == true),
                    "stickerId": request.sticker.map { reactionMediaId($0.fileId) } ?? .null, "recent": .list(recentCustomIds)
                ])
                guard let result = reactionPresentation("action", [facts])?.asString, let action = ReactionAction(rawValue: result) else { return }
                switch action {
                case .savedTagPremium:
                    openSavedTagsPremium()
                case .stickerPremium:
                    guard let text = reactionPalette.format(.string("premiumSticker"))?.asString else { return }
                    LoomAppUI.toast(text, for: context.window, callback: { _ in
                        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, nil, nil))
                    })
                case .stars:
                    chatAnalyticsReact(reaction, message: message, isTags: isTags, via: .rightClick)
                    applyStarsReaction(request.sourceRect)
                case .react, .reactWithoutAnalytics:
                    if action == .react {
                        chatAnalyticsReact(reaction, message: message, isTags: isTags, via: .rightClick)
                    }
                    applyReaction(request.value, request.sourceRect, request.isLarge)
                }
            }
            let revealHandlers = accessToAll ? makeRevealHandlers(context: context, message: message, isTags: isTags, reactions: reactions, messageReactions: messageReactions ?? [], submit: submit) : nil
            let allowLarge = menu["allowLarge"]?.isTruthy == true
            let view = ContextAddReactionsListView.make(frame: rect, context: context, list: available, add: { value, _, fromRect in
                submit(.init(gesture: .quick, value: value.toUpdate(), sourceRect: fromRect))
            }, addLarge: allowLarge ? { value, fromRect in
                submit(.init(gesture: .large, value: value.toUpdate(), sourceRect: fromRect, isLarge: true))
            } : nil, canSendReactions: reactionPermission, revealReactions: revealHandlers?.reveal, prepareReveal: revealHandlers?.prepare, aboveText: aboveText, message: message)
            view.autoresizingMask = [.width, .height]
            panel.contentView?.addSubview(view)
            return panel
        }
    }

    static func makeShortcutsPanel(_ chips: [ChatCustomActionChip], context: any AccountContextProtocol) -> Window {
        configurePopupPanel(ChatActionChipsLoom.popup(chips: chips, context: context))
    }

    static func makePopupPanel(_ rect: NSRect) -> MenuPanelWindow {
        configurePopupPanel(MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false))
    }

    private static func configurePopupPanel<W: Window>(_ panel: W) -> W {
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView?.wantsLayer = true
        return panel
    }

    private static func peerReactionSettings(peerId: PeerId, postbox: Postbox) -> Signal<(allowed: PeerAllowedReactions?, maxLimit: Int32?, starsAllowed: Bool?), NoError> {
        getCachedDataView(peerId: peerId, postbox: postbox) |> map { cachedData in
            if let group = cachedData as? CachedGroupData {
                let settings = group.reactionSettings.knownValue
                return (settings?.allowedReactions, nil, settings?.starsAllowed)
            }
            if let channel = cachedData as? CachedChannelData {
                let settings = channel.reactionSettings.knownValue
                return (settings?.allowedReactions, settings?.maxReactionCount, settings?.starsAllowed)
            }
            return (nil, nil, nil)
        } |> take(1)
    }

    private static let reactionPalette = ChatPresentationDocument("chat.history.reaction-palette", bundle: .module)

    private static func reactionPresentation(_ handler: String, _ arguments: [Value]) -> Value? {
        reactionPalette.value(handler, arguments, slot: "output")
    }

    private static func reactionRecord(_ reaction: MessageReaction.Reaction, source: String, index: Int) -> LoomRecord {
        let fields: (kind: String, key: String, value: Value)
        switch reaction {
        case let .builtin(emoji): fields = ("builtin", "b" + emoji, .string(emoji))
        case let .custom(id): fields = ("custom", "c\(id)", .int(Int(id)))
        case .stars: fields = ("stars", "s", .null)
        }
        return LoomRecord(["kind": .string(fields.kind), "key": .string(fields.key), "value": fields.value,
                           "display": .string(reaction.string), "source": .string(source), "index": .int(index)])
    }

    private static func recentReaction(_ item: RecentReactionItem) -> MessageReaction.Reaction {
        switch item.content {
        case let .builtin(emoji): return .builtin(emoji)
        case let .custom(file): return .custom(file.fileId.id)
        case .stars: return .stars
        }
    }

    private static func reactionRecords(_ values: [MessageReaction.Reaction], source: String) -> Value {
        .list(values.enumerated().map { .record(reactionRecord($0.element, source: source, index: $0.offset)) })
    }

    private static func pick<T>(_ values: [T], at plan: Value?) -> [T] {
        plan?.asList?.compactMap { value in
            guard let index = value.asInt, values.indices.contains(index) else { return nil }
            return values[index]
        } ?? []
    }

    private static func orderedReactionItems(context: any AccountContextProtocol, isTags: Bool, threadId: Int64?) -> Signal<[RecentReactionItem], NoError> {
        let base: Signal<[RecentReactionItem], NoError> = context.diceCache.top_reactions |> map { view in
            func items(for collectionId: Int32) -> [RecentReactionItem] {
                view.orderedItemListsViews.first(where: { $0.collectionId == collectionId })?.items.compactMap { $0.contents.get(RecentReactionItem.self) } ?? []
            }
            let defaults = items(for: Namespaces.OrderedItemList.CloudDefaultTagReactions)
            let top = items(for: Namespaces.OrderedItemList.CloudTopReactions)
            let allItems = defaults + top
            let allRecords = allItems.enumerated().map { Value.record(reactionRecord(recentReaction($0.element), source: "recent", index: $0.offset)) }
            let raw: Value = .record(["tags": .bool(isTags), "premium": .bool(context.isPremium),
                                       "defaults": .list(Array(allRecords.prefix(defaults.count))), "top": .list(Array(allRecords.dropFirst(defaults.count)))])
            return pick(allItems, at: reactionPresentation("defaults", [raw]))
        }
        guard isTags else { return base }
        return base |> mapToSignal { defaults in
            context.engine.data.get(TelegramEngine.EngineData.Item.Messages.SavedMessageTagStats(peerId: context.peerId, threadId: threadId))
            |> mapToSignal { stats in
                let entries = Array(stats)
                let records: [Value] = entries.enumerated().map { index, entry in
                    var record = reactionRecord(entry.key, source: "used", index: index)
                    record["count"] = .int(Int(entry.value))
                    return .record(record)
                }
                let used = pick(entries, at: reactionPresentation("order", [.list(records)])).map(\.key)
                let fileIds = used.compactMap { reaction -> Int64? in
                    if case let .custom(fileId) = reaction { return fileId }
                    return nil
                }
                return context.engine.stickers.resolveInlineStickers(fileIds: fileIds) |> map { files in
                    let result: [RecentReactionItem] = used.compactMap { reaction in
                        switch reaction {
                        case let .builtin(emoji): return RecentReactionItem(.builtin(emoji))
                        case let .custom(fileId): return files[fileId].map { RecentReactionItem(.custom(.init($0))) }
                        case .stars: return nil
                        }
                    }
                    let usedKeys = result.map { reactionRecord(recentReaction($0), source: "used", index: 0)["key"] ?? .null }
                    let defaultRecords = reactionRecords(defaults.map(recentReaction), source: "recent")
                    return result + pick(defaults, at: reactionPresentation("merge", [.list(usedKeys), defaultRecords]))
                }
            }
        }
    }

    private static func contextBuiltin(_ item: AvailableReactions.Reaction, selected: Set<MessageReaction.Reaction>) -> ContextReaction {
        .builtin(value: item.value, staticFile: item.staticIcon._parse(), selectFile: item.selectAnimation._parse(), appearFile: item.appearAnimation._parse(), isSelected: selected.contains(item.value))
    }

    private static func resolveReactionList(builtin: AvailableReactions?, peerAllowed: PeerAllowedReactions?, reactions: [RecentReactionItem], maxLimit: Int32?, starsAllowed: Bool?, peer: Peer, message: Message, messageReactions: [MessageReaction]?, isTags: Bool, context: any AccountContextProtocol, selected: Set<MessageReaction.Reaction>) -> ([ContextReaction], Bool) {
        let enabled = builtin?.enabled ?? []
        let allowedKind: Value
        let allowed: [MessageReaction.Reaction]
        switch peerAllowed {
        case .all?: (allowedKind, allowed) = (.string("all"), [])
        case let .limited(reactions)?: (allowedKind, allowed) = (.string("limited"), reactions)
        case .empty?: (allowedKind, allowed) = (.string("empty"), [])
        case nil: (allowedKind, allowed) = (.null, [])
        }
        let uniqueLimit = maxLimit.map(Int.init) ?? (context.appConfiguration.data?["reactions_uniq_max"] as? Double).map(Int.init)
        let raw: Value = .record([
            "tags": .bool(isTags), "channel": .bool(peer.isChannel), "premium": .bool(context.isPremium), "catalog": .bool(builtin != nil),
            "stars": .bool(starsAllowed == true), "allowedKind": allowedKind, "limit": uniqueLimit.map(Value.int) ?? .null,
            "enabled": reactionRecords(enabled.map(\.value), source: "enabled"), "recent": reactionRecords(reactions.map(recentReaction), source: "recent"),
            "allowed": reactionRecords(allowed, source: "allowed"), "onMessage": messageReactions.map { reactionRecords($0.map(\.value), source: "message") } ?? .null,
        ])
        guard case let .record(plan)? = reactionPresentation("palette", [raw]) else { return ([], false) }
        let available: [ContextReaction] = (plan["choices"]?.asList ?? []).compactMap { entry in
            guard case let .record(choice) = entry, let source = choice["source"]?.asString else { return nil }
            switch source {
            case "enabled":
                guard let index = choice["index"]?.asInt, enabled.indices.contains(index) else { return nil }
                return contextBuiltin(enabled[index], selected: selected)
            case "recent":
                guard let index = choice["index"]?.asInt, reactions.indices.contains(index), case let .custom(file) = reactions[index].content else { return nil }
                let reaction = MessageReaction.Reaction.custom(file.fileId.id)
                return .custom(value: reaction, fileId: file.fileId.id, file._parse(), isSelected: selected.contains(reaction))
            case "allowed", "message":
                guard let id = choice["value"]?.asInt else { return nil }
                let fileId = Int64(id)
                let reaction = MessageReaction.Reaction.custom(fileId)
                let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                let file = source == "message" ? message.associatedMedia[mediaId] as? TelegramMediaFile : nil
                return .custom(value: reaction, fileId: fileId, file, isSelected: selected.contains(reaction))
            case "stars":
                return .stars(file: LocalAnimatedSticker.premium_reaction_6.file, isSelected: selected.contains(.stars))
            default:
                return nil
            }
        }
        return (available, plan["more"]?.isTruthy == true)
    }

    private static func reactionMediaId(_ id: MediaId) -> Value {
        .list([.int(Int(id.namespace)), .int(Int(id.id))])
    }

    private static func makeRevealHandlers(context: any AccountContextProtocol, message: Message, isTags: Bool, reactions: [RecentReactionItem], messageReactions: [MessageReaction], submit: @escaping (ReactionRequest) -> Void) -> (prepare: () -> Void, reveal: (StickerFrameSource) -> Void)? {
        let records: [Value] = messageReactions.enumerated().map { index, reaction in
            var record = reactionRecord(reaction.value, source: "message", index: index)
            record["selected"] = .bool(reaction.isSelected)
            return .record(record)
        }
        let facts: Value = .record(["tags": .bool(isTags), "reactions": .list(records)])
        guard case let .record(picker)? = reactionPresentation("picker", [facts]) else { return nil }
        let selectedItems: [ChatHistoryEmojiSelectedItem] = pick(messageReactions, at: picker["selected"]).compactMap { reaction in
            switch reaction.value {
            case let .builtin(emoji): return .init(source: .builtin(emoji), type: .transparent)
            case let .custom(fileId): return .init(source: .custom(fileId), type: .transparent)
            case .stars: return nil
            }
        }
        let orderedTagItems = picker["usesSavedTagDefaults"]?.isTruthy == true ? reactions : nil
        let allowLarge = picker["allowLarge"]?.isTruthy == true
        var preparedWindow: ((ObjectIdentifier) -> Void)?
        let prepareWindow: () -> (ObjectIdentifier) -> Void = {
            if let preparedWindow { return preparedWindow }
            let react: (StickerPackItem, NSRect?, Bool) -> Void = { sticker, fromRect, isLarge in
                let parsedFile = sticker.file._parse()
                let value: UpdateMessageReaction = parsedFile.stickerText.map { .builtin($0) } ?? .custom(fileId: parsedFile.fileId.id, file: parsedFile)
                submit(.init(gesture: .expanded, value: value, sourceRect: fromRect, isLarge: isLarge, sticker: parsedFile))
            }
            let window = ChatHistoryUIHooks.shared.makeReactionsWindow(context, message.id.peerId, selectedItems, .reactions(orderedTagItems), { react($0, $1, false) }, allowLarge ? { react($0, $1, true) } : nil)
            preparedWindow = window
            return window
        }
        return (prepare: { _ = prepareWindow() }, reveal: { source in
            let show = prepareWindow()
            preparedWindow = nil
            ChatReactionSlot.reveal(source, using: show)
        })
    }
}
