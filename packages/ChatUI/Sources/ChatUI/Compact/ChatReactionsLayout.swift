import LoomUI
import InputDataUI; import FeatureNavigation
import LoomCore
import ChatCore
import AppAnalytics
import Colors; import FoundationUtils
import TelegramCore
import ChatModeTypes
import SwiftSignalKit
import TelegramMedia
import LocalAnimations
import Strings
import TelegramContext
import InlineStickerLayer
import Foundation; import InputTextView
import ReactionsLayout
import TelegramTheme
import TelegramUtils

final class ChatReactionsLayout {
    
    struct Theme {
        let bgColor: PlatformColor
        let textColor: PlatformColor
        let selectedColor: PlatformColor
        let textSelectedColor: PlatformColor
        let metrics: ReactionMetrics
        var reactionSize: NSSize { metrics.reactionSize }
        var avatarSize: NSSize { metrics.avatarSize }
        var insetOuter: CGFloat { metrics.insetOuter }
        var insetInner: CGFloat { metrics.insetInner }

        let overlay: Bool

        func tagImage(_ template: LoomImage) -> LoomPixelImage? {
            template.precomposed(selectedColor.cgColor, flipVertical: true)
        }

        static func Current(theme: TelegramPresentationTheme, renderType: ChatItemRenderType, isIncoming: Bool, isOutOfBounds: Bool, hasWallpaper: Bool, isStars: Bool) -> Theme {
            let colors = theme.colors
            let goldBackground = GOLD.withAlphaComponent(0.2)
            let inactiveText = isStars ? GOLD : (colors.isDark ? colors.text : colors.accent)
            let background: PlatformColor
            let text: PlatformColor
            let selection: PlatformColor
            let selectedText: PlatformColor
            if renderType == .bubble, isOutOfBounds {
                selection = isStars ? GOLD : colors.accent
                if hasWallpaper {
                    background = theme.blurServiceColor
                    text = theme.chatServiceItemTextColor
                    selectedText = isStars ? PlatformColor(0xffffff) : colors.underSelectedColor
                } else {
                    background = isStars ? goldBackground : colors.grayIcon.withAlphaComponent(0.3)
                    text = inactiveText
                    selectedText = isStars ? PlatformColor(0xffffff) : colors.underSelectedColor
                }
            } else if renderType == .bubble, !isStars, ChatHistoryMetrics.current.reactionFileTint > 0 {
                let file = isIncoming ? colors.fileActivityBackgroundBubble_incoming : colors.fileActivityBackgroundBubble_outgoing
                background = file.withAlphaComponent(isIncoming ? 0.12 : 0.18)
                text = isIncoming ? colors.chatReplyTitleBubble_incoming : colors.chatReplyTitleBubble_outgoing
                selection = file
                selectedText = isIncoming ? colors.fileActivityForegroundBubble_incoming : colors.fileActivityForegroundBubble_outgoing
            } else if renderType == .bubble, !isIncoming {
                text = theme.chat.bubble(false, true).grayText
                background = text.withAlphaComponent(0.15)
                selection = isStars ? GOLD : text
                selectedText = isStars ? PlatformColor(0xffffff) : colors.blendedOutgoingColors
            } else {
                background = isStars ? goldBackground : colors.accent.withAlphaComponent(0.15)
                text = inactiveText
                selection = isStars ? GOLD : colors.accent
                selectedText = isStars ? PlatformColor(0xffffff) : colors.underSelectedColor
            }
            return .init(bgColor: background, textColor: text, selectedColor: selection,
                         textSelectedColor: selectedText, metrics: .standard, overlay: renderType == .bubble && isOutOfBounds && hasWallpaper)
        }
    }
    
    final class Reaction {
        
        enum Source {
            case builtin(AvailableReactions.Reaction)
            case custom(Int64, TelegramMediaFile?)
            case stars(TelegramMediaFile)
            var file: TelegramMediaFile? {
                switch self {
                case .builtin:
                    return nil
                case let .custom(_, file):
                    return file
                case let .stars(file):
                    return file
                }
            }
        }

        var accessibilityEmoji: String? {
            switch source {
            case .builtin:
                return value.value.string
            case let .custom(_, file):
                return (file?.customEmojiText ?? file?.stickerText)?.fixed
            case .stars:
                return nil
            }
        }

        var effectFile: TelegramMediaFile? {
            switch source {
            case let .builtin(reaction):
                return reaction.centerAnimation.flatMap(sharedParsedReactionFile)
            case .custom:
                return nil
            case let .stars(file):
                return file
            }
        }

        func getInlineLayer() -> InlineStickerItemLayer {
            switch source {
            case let .builtin(reaction):
                return .init(account: context.account, file: sharedParsedReactionFile(reaction.centerAnimation ?? reaction.selectAnimation), size: NSMakeSize(presentation.reactionSize.width * 2, presentation.reactionSize.height * 2), playPolicy: .framesCount(1), shimmerColor: .init(color: presentation.bgColor.darker()))
            case let .custom(fileId, file):
                let reactionSize = presentation.reactionSize
                let size = NSMakeSize(reactionSize.width + 3, reactionSize.height + 3)
                let textColor = value.isSelected ? presentation.textSelectedColor : presentation.textColor
                return .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, getColors: { file in
                    file.paintToText ? [.init(keyPath: "", color: textColor)] : []
                }, shimmerColor: .init(color: presentation.bgColor.darker()))
            case let .stars(file):
                return .init(account: context.account, file: file, size: NSMakeSize(presentation.reactionSize.width + 4, presentation.reactionSize.height + 4), playPolicy: .framesCount(1), shimmerColor: .init(color: presentation.bgColor.darker()))
            }
        }

        let value: MessageReaction
        let text: ReactionText?
        let presentation: Theme
        
        let source: Source
        
        let mode: ChatReactionsLayout.Mode
        let currentTag: MessageReaction.Reaction?
        let disposable: MetaDisposable = MetaDisposable()
        let action:(MessageReaction.Reaction, Bool)->Void
        let context: any AccountContextProtocol
        let message: EngineRawMessage
        let openInfo: (EnginePeer.Id)->Void
        let runEffect:(MessageReaction.Reaction, Bool)->Void
        let canViewList: Bool
        let avatars: [EngineRawPeer]
        var rect: CGRect = .zero
        let analyticsContext: AnalyticsContext
        let starReact:()->Void
        
        init(value: MessageReaction, recentPeers:[EngineRawPeer], canViewList: Bool, message: EngineRawMessage, savedMessageTags: SavedMessageTags?, currentTag: MessageReaction.Reaction?, context: any AccountContextProtocol, mode: ChatReactionsLayout.Mode, source: Source, presentation: Theme, action:@escaping(MessageReaction.Reaction, Bool)->Void, openInfo: @escaping (EnginePeer.Id)->Void, runEffect:@escaping(MessageReaction.Reaction, Bool)->Void, starReact: @escaping()->Void, analyticsContext: AnalyticsContext? = nil) {
            let inherited = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
            self.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: inherited)
            self.value = value
            self.message = message
            self.canViewList = canViewList
            self.action = action
            self.source = source
            self.context = context
            self.currentTag = currentTag
            self.presentation = presentation
            self.mode = mode
            self.openInfo = openInfo
            self.runEffect = runEffect
            self.starReact = starReact
            let peers = value.value.isEmpty ? [] : recentPeers
            self.avatars = peers
            self.text = ReactionText(value.facts, tagTitle: savedMessageTags?.tags.first(where: { $0.reaction == value.value })?.title,
                                     avatars: peers.count, mode: mode, font: .normal(.text),
                                     color: (value.isSelected ? presentation.textSelectedColor : presentation.textColor).cgColor, counter: \.prettyNumber)
        }

        fileprivate var chip: ReactionChip {
            ReactionChip(value.facts, textWidth: text?.size.width, avatars: avatars.count, mode: mode)
        }

        private var menu: LoomMenuHost?
        
        private var reactions: EngineMessageReactionListContext?
        
        func cancelMenu() {
            disposable.set(nil)
        }
        
        func loadMenu() -> LoomMenuHost? {
            
            let context = self.context
            let tag = self.value.value
            let label = self.text?.string
            let origin = self.analyticsContext
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            if let menu { return menu }
            if message.id.peerId == context.peerId {
                let data: Value = ["premium": .bool(context.isPremium), "current": .bool(tag == currentTag), "label": label.map(Value.string) ?? .null]
                let items = LoomMenuHost.items("chat.reaction.menu", bundle: .module, data: data, handler: "tag") { [weak self] id in
                    switch id.text {
                    case "filter": self?.action(tag, false)
                    case "rename":
                        ChatNavigationHooks.showEditTagLabelObserved(context, tag, label, analyticsContext: origin, entry: .reactionMenu)
                    case "remove": self?.action(tag, true)
                    default: break
                    }
                }
                menu = LoomMenuHost.menu(items)
            } else {
                guard canViewList else { return nil }
                if let peer = message.peers[message.id.peerId], !peer.isGroup && !peer.isSupergroup { return nil }
                menu = LoomMenuHost.menu([])
                let current = context.engine.messages.messageReactionList(message: .init(message), readStats: nil, reaction: tag)
                reactions = current
                disposable.set(origin.preservingPresentation(current.state |> deliverOnMainQueue).start(next: { [weak self] state in
                    self?.applyState(state)
                }))
            }
            return menu
        }

        private var canLoadMore = false
        func applyState(_ state: EngineMessageReactionListContext.State) {
            let origin = Analytics.shared.captureContext(engine: self.context.engine, peerId: self.message.id.peerId, inherited: self.analyticsContext)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            canLoadMore = state.canLoadMore
            let context = self.context
            let artwork: ChatPeerMenuItem.Reaction = switch source {
            case let .builtin(reaction): .builtin(reaction.staticIcon._parse())
            case let .custom(fileId, file): .custom(fileId, file)
            case let .stars(file): .custom(file.fileId.id, file)
            }
            let message = self.message
            let reactionValue = self.value.value
            func makeItem(_ entry: EngineMessageReactionListContext.Item) -> ContextMenuItem {
                let peer = entry.peer._asPeer()
                let peerOrigin = origin.restricting(peerId: peer.id)
                return peerOrigin.withPresentation {
                    ChatPeerMenuItem(peer, context: context, artwork: artwork, reaction: reactionValue, time: entry.timestamp, message: message, analyticsContext: peerOrigin) { [weak self] in
                        peerOrigin.withPresentation { self?.openInfo(peer.id) }
                    }
                }
            }
            menu?.loadMore = { [weak self] in
                guard let self, self.canLoadMore else { return }
                origin.withPresentation { self.reactions?.loadMore() }
            }
            
            let reference: StickerPackReference?
            if case let .custom(_, file) = source { reference = file?.emojiReference } else { reference = nil }
            let data: Value = .record(["count": .int(state.items.count), "pack": .bool(reference != nil)])
            let items = LoomMenuHost.items("chat.reaction.menu", bundle: .module, data: data, handler: "people", custom: { fields in
                guard let index = fields["index"]?.asInt, state.items.indices.contains(index) else { return [] }
                return [makeItem(state.items[index])]
            }, pick: { _ in
                guard let reference else { return }
                origin.withPresentation { context.showStickerPacks([.emoji(reference)], peerId: message.id.peerId, analyticsContext: origin) }
            })
            menu?.items = items
        }

        deinit {
            disposable.dispose()
        }
    }
    let presentation: Theme
    
    private var rows = ReactionRows.unmeasured
    var size: NSSize { rows.size }
    var oneLine: Bool { rows.oneLine }
    var lastLineSize: NSSize { rows.lastLineSize }
    let reactions: [Reaction]
    
    typealias Mode = ReactionsMode
    
    init(context: any AccountContextProtocol, message: EngineRawMessage, available: AvailableReactions?, savedMessageTags: SavedMessageTags?, engine:Reactions, theme: TelegramPresentationTheme, renderType: ChatItemRenderType, currentTag: MessageReaction.Reaction?, isIncoming: Bool, isOutOfBounds: Bool, hasWallpaper: Bool, canSendReactions: @escaping () -> Bool, sendStars: @escaping () -> Void, openInfo:@escaping(EnginePeer.Id)->Void, runEffect: @escaping(MessageReaction.Reaction, Bool)->Void, tagAction:@escaping(MessageReaction.Reaction)->Void, starReact:@escaping()->Void, reactionsDisabled:@escaping()->Void = {}, analyticsContext: AnalyticsContext? = nil, isReadOnly: Bool = false) {
        
        let inherited = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: inherited)
        let mode: Mode = message.id.peerId == context.peerId ? .tag : .full
        func palette(stars: Bool) -> Theme {
            .Current(theme: theme, renderType: renderType, isIncoming: isIncoming, isOutOfBounds: isOutOfBounds, hasWallpaper: hasWallpaper, isStars: stars)
        }
        let standard = palette(stars: false)
        self.presentation = standard
        let reactions = message.effectiveReactions(context.peerId, isTags: mode == .tag)!
        let chatPeer = message.peers[message.id.peerId]
        let isDirect = message.id.peerId.namespace == Namespaces.Peer.CloudUser
        let audience = ReactionAudience<MessageReaction.Reaction, EngineRawPeer>(
            mode: mode, isDirect: isDirect, isChannel: chatPeer?.isChannel == true, own: context.myPeer, partner: chatPeer,
            counts: reactions.reactions.map(\.count),
            recent: reactions.recentPeers.compactMap { recent in message.peers[recent.peerId].map { (reaction: recent.value, peer: $0) } })
        self.reactions = Self.ordered(reactions.reactions).compactMap { reaction in
            let source: Reaction.Source
            switch reaction.value {
            case let .custom(fileId):
                let mediaId = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)
                source = .custom(fileId, message.associatedMedia[mediaId] as? TelegramMediaFile)
            case .builtin:
                guard let current = available.flatMap({ reaction.facts.artwork(in: $0.reactions, id: \.value) }) else { return nil }
                source = .builtin(current)
            case .stars:
                source = .stars(LocalAnimatedSticker.premium_reaction_6.file)
            }

            let presentation = reaction.value == .stars ? palette(stars: true) : standard
            return .init(value: reaction, recentPeers: audience.avatars(reaction.facts), canViewList: reactions.canViewList, message: message, savedMessageTags: savedMessageTags, currentTag: currentTag, context: context, mode: mode, source: source, presentation: presentation, action: { value, isFilterTag in
                guard !isReadOnly else { return }
                if message.id.peerId == context.peerId, !isFilterTag, mode == .tag {
                    tagAction(value)
                } else {
                    let isRemoving = value != .stars && reaction.isSelected
                    guard isRemoving || canSendReactions() else {
                        reactionsDisabled()
                        return
                    }
                    chatAnalyticsReact(value, message: EngineMessage(message), isTags: mode == .tag, via: .click)
                    if value == .stars {
                        sendStars()
                    } else {
                        engine.react(message.id, reaction: value, values: message.newReactions(with: value.toUpdate(source.file), isTags: context.peerId == message.id.peerId))
                    }
                }
            }, openInfo: openInfo, runEffect: runEffect, starReact: starReact, analyticsContext: origin)
        }
    }

    private static let document = ChatPresentationDocument("chat.reaction.layout", bundle: .module)
    private static let rules = ReactionRules { document.value($0, $1, slot: "plan") }

    static func ordered(_ reactions: [MessageReaction]) -> [MessageReaction] {
        rules.order(reactions.map(\.facts)).map { reactions[$0] }
    }

    func measure(for width: CGFloat) {
        guard let rows = Self.rules.rows(reactions.map(\.chip), metrics: presentation.metrics, width: width) else { return }
        for (reaction, frame) in zip(reactions, rows.frames) {
            reaction.rect = frame
        }
        self.rows = rows
    }
}

private extension MessageReaction {
    var facts: ReactionFacts<Reaction> {
        let kind: ReactionFacts<Reaction>.Kind
        switch value {
        case .builtin: kind = .builtin
        case .custom: kind = .custom
        case .stars: kind = .stars
        }
        return ReactionFacts(id: value, kind: kind, isEmpty: value.isEmpty, count: count, chosenOrder: chosenOrder)
    }
}

private let parsedReactionFiles: Atomic<[EngineMedia.Id: (TelegramMediaFile.Accessor, TelegramMediaFile)]> = Atomic(value: [:])

func sharedParsedReactionFile(_ accessor: TelegramMediaFile.Accessor) -> TelegramMediaFile {
    let fileId = accessor.fileId
    if let cached = parsedReactionFiles.with({ $0[fileId] }), cached.0 == accessor {
        return cached.1
    }
    let file = accessor._parse()
    _ = parsedReactionFiles.modify { current in
        var current = current
        if current.count >= 512 {
            current.removeAll()
        }
        current[fileId] = (accessor, file)
        return current
    }
    return file
}

