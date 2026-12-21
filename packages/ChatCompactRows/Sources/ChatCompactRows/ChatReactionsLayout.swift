import LoomUI
import InputDataUI
import LoomCore
import ChatCore
import AppAnalytics
import LoomAppKit; import Colors; import FoundationUtils
import TelegramCore
import Postbox
import ChatModeTypes
import AppKit
import SwiftSignalKit
import TelegramMedia
import LocalAnimations
import Strings
import TelegramContext
import InlineStickerLayer
import InputTextView
import TelegramTheme
import TelegramUtils

public final class ChatReactionsLayout {
    
    public struct Theme {
        public let bgColor: NSColor
        public let textColor: NSColor
        public let selectedColor: NSColor
        public let textSelectedColor: NSColor
        public let reactionSize: NSSize
        public let avatarSize: NSSize
        public let insetOuter: CGFloat
        public let insetInner: CGFloat

        public let overlay: Bool

        func tagImage(_ template: NSImage) -> CGImage? {
            template.precomposed(selectedColor, flipVertical: true)
        }

        public static func Current(theme: TelegramPresentationTheme, renderType: ChatItemRenderType, isIncoming: Bool, isOutOfBounds: Bool, hasWallpaper: Bool, isStars: Bool) -> Theme {
            let colors = theme.colors
            let goldBackground = GOLD.withAlphaComponent(0.2)
            let inactiveText = isStars ? GOLD : (colors.isDark ? colors.text : colors.accent)
            let background: NSColor
            let text: NSColor
            let selection: NSColor
            let selectedText: NSColor
            if renderType == .bubble, isOutOfBounds {
                selection = isStars ? GOLD : colors.accent
                if hasWallpaper {
                    background = theme.blurServiceColor
                    text = theme.chatServiceItemTextColor
                    selectedText = isStars ? NSColor(0xffffff) : selection.underTextColor
                } else {
                    background = isStars ? goldBackground : colors.grayIcon.withAlphaComponent(0.3)
                    text = inactiveText
                    selectedText = isStars ? NSColor(0xffffff) : colors.underSelectedColor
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
                selectedText = isStars ? NSColor(0xffffff) : colors.blendedOutgoingColors
            } else {
                background = isStars ? goldBackground : colors.accent.withAlphaComponent(0.15)
                text = inactiveText
                selection = isStars ? GOLD : colors.accent
                selectedText = selection.underTextColor
            }
            return .init(bgColor: background, textColor: text, selectedColor: selection,
                         textSelectedColor: selectedText, reactionSize: CGSize(width: 16, height: 16), avatarSize: CGSize(width: 20, height: 20),
                         insetOuter: 10, insetInner: 5, overlay: renderType == .bubble && isOutOfBounds && hasWallpaper)
        }
    }
    
    public final class Reaction {
        
        public enum Source {
            case builtin(AvailableReactions.Reaction)
            case custom(Int64, TelegramMediaFile?)
            case stars(TelegramMediaFile)
            public var file: TelegramMediaFile? {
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

        public var accessibilityEmoji: String? {
            switch source {
            case .builtin:
                return value.value.string
            case let .custom(_, file):
                return (file?.customEmojiText ?? file?.stickerText)?.fixed
            case .stars:
                return nil
            }
        }

        public var effectFile: TelegramMediaFile? {
            switch source {
            case let .builtin(reaction):
                return reaction.centerAnimation.flatMap(sharedParsedReactionFile)
            case .custom:
                return nil
            case let .stars(file):
                return file
            }
        }

        public func getInlineLayer() -> InlineStickerItemLayer {
            switch source {
            case let .builtin(reaction):
                return .init(account: context.account, file: sharedParsedReactionFile(reaction.centerAnimation ?? reaction.selectAnimation), size: NSMakeSize(presentation.reactionSize.width * 2, presentation.reactionSize.height * 2), playPolicy: .framesCount(1), shimmerColor: .init(color: presentation.bgColor.darker(), circle: true))
            case let .custom(fileId, file):
                let reactionSize = presentation.reactionSize
                let size = NSMakeSize(reactionSize.width + 3, reactionSize.height + 3)
                let textColor = value.isSelected ? presentation.textSelectedColor : presentation.textColor
                return .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, getColors: { file in
                    file.paintToText ? [.init(keyPath: "", color: textColor)] : []
                }, shimmerColor: .init(color: presentation.bgColor.darker(), circle: true))
            case let .stars(file):
                return .init(account: context.account, file: file, size: NSMakeSize(presentation.reactionSize.width + 4, presentation.reactionSize.height + 4), playPolicy: .framesCount(1), shimmerColor: .init(color: presentation.bgColor.darker(), circle: true))
            }
        }

        public let value: MessageReaction
        public let text: TelegramTextLayout?
        public let presentation: Theme
        
        public let source: Source
        
        public let mode: ChatReactionsLayout.Mode
        public let currentTag: MessageReaction.Reaction?
        public let disposable: MetaDisposable = MetaDisposable()
        public let action:(MessageReaction.Reaction, Bool)->Void
        public let context: any AccountContextProtocol
        public let message: Message
        public let openInfo: (PeerId)->Void
        public let runEffect:(MessageReaction.Reaction, Bool)->Void
        public let canViewList: Bool
        public let avatars: [Peer]
        public var rect: CGRect = .zero
        public let analyticsContext: AnalyticsContext
        public let starReact:()->Void
        
        public init(value: MessageReaction, recentPeers:[Peer], canViewList: Bool, message: Message, savedMessageTags: SavedMessageTags?, currentTag: MessageReaction.Reaction?, context: any AccountContextProtocol, mode: ChatReactionsLayout.Mode, source: Source, presentation: Theme, action:@escaping(MessageReaction.Reaction, Bool)->Void, openInfo: @escaping (PeerId)->Void, runEffect:@escaping(MessageReaction.Reaction, Bool)->Void, starReact: @escaping()->Void, analyticsContext: AnalyticsContext? = nil) {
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
            let title = savedMessageTags?.tags.first(where: { $0.reaction == value.value })?.title
                ?? (peers.isEmpty && mode != .tag ? Int(value.count).prettyNumber : nil)
            self.text = value.value.isEmpty ? nil : title.map {
                TelegramTextLayout(LoomCoreTextBackend.Label($0, font: .normal(.text), color: value.isSelected ? presentation.textSelectedColor : presentation.textColor))
            }
        }

        fileprivate var chip: Value {
            let builtin: Bool
            if case .builtin = value.value { builtin = true } else { builtin = false }
            return ["text": text.map { .double($0.layoutSize.width) } ?? .null, "avatars": .int(avatars.count),
                    "builtin": .bool(builtin), "tag": .bool(mode == .tag), "empty": .bool(value.value.isEmpty)]
        }

        private var menu: LoomMenuHost?
        
        private var reactions: EngineMessageReactionListContext?
        private let avatarDisposable = MetaDisposable()
        
        public func cancelMenu() {
            disposable.set(nil)
        }
        
        public func loadMenu() -> LoomMenuHost? {
            
            let context = self.context
            let tag = self.value.value
            let label = self.text?.value.string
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
                        ChatNavigationHooks.shared.showEditTagLabelObserved(context, tag, label, context.window, analyticsContext: origin, entry: .reactionMenu)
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
        public func applyState(_ state: EngineMessageReactionListContext.State) {
            let origin = Analytics.shared.captureContext(engine: self.context.engine, peerId: self.message.id.peerId, inherited: self.analyticsContext)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            canLoadMore = state.canLoadMore
            let account = self.context.account
            let context = self.context
            let source = self.source
            weak let weakSelf = self
            let message = self.message
            let reactionValue = self.value.value
            let avatarDisposables = DisposableSet()
            self.avatarDisposable.set(avatarDisposables)
            let makeItem: (Peer, Int32?, String) -> ContextMenuItem = { peer, readTimestamp, title in
                let peerOrigin = origin.restricting(peerId: peer.id)
                let presentation = peerOrigin.beginPresentation()
                defer { presentation.end() }
                let item = ChatCompactRowsHooks.shared.makeReactionPeerMenuItem(title, {
                    let presentation = peerOrigin.beginPresentation()
                    defer { presentation.end() }
                    weakSelf?.openInfo(peer.id)
                }, peer, context, source, readTimestamp, message, reactionValue, peerOrigin)
                
                let signal:Signal<(CGImage?, Bool), NoError>
                signal = peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: NSMakeSize(18 * System.backingScale, 18 * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false) |> deliverOnMainQueue
                avatarDisposables.add(peerOrigin.preservingPresentation(signal).start(next: { [weak item] image, _ in
                    if let image = image {
                        item?.image = NSImage(cgImage: image, size: NSMakeSize(18, 18))
                    }
                }))
                return item
            }
            menu?.loadMore = { [weak self] in
                guard let self, self.canLoadMore else { return }
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                self.reactions?.loadMore()
            }
            
            let reference: StickerPackReference?
            if case let .custom(_, file) = source { reference = file?.emojiReference } else { reference = nil }
            let data: Value = .record(["names": .list(state.items.map { .string($0.peer._asPeer().displayTitle) }), "pack": .bool(reference != nil)])
            let items = LoomMenuHost.items("chat.reaction.menu", bundle: .module, data: data, handler: "people", custom: { fields in
                let title = fields["title"]?.text ?? ""
                if let index = fields["index"]?.asInt, state.items.indices.contains(index) {
                    let entry = state.items[index]
                    return [makeItem(entry.peer._asPeer(), entry.timestamp, title)]
                }
                guard fields["custom"]?.text == "pack", let reference else { return [] }
                return [ChatCompactRowsHooks.shared.makeMessageContainsPacksMenuItem(title, {
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    ChatMediaUIHooks.shared.showStickerPack(context, message.id.peerId, [.emoji(reference)], analyticsContext: origin)
                }, [reference], context)]
            }, pick: { _ in })
            menu?.items = items
        }

        deinit {
            disposable.dispose()
            avatarDisposable.dispose()
        }
    }
    public let presentation: Theme
    
    public private(set) var size: NSSize = .zero
    public let reactions: [Reaction]
    public private(set) var oneLine = false
    
    public enum Mode {
        case full
        case tag
    }
    
    public init(context: any AccountContextProtocol, message: Message, available: AvailableReactions?, savedMessageTags: SavedMessageTags?, engine:Reactions, theme: TelegramPresentationTheme, renderType: ChatItemRenderType, currentTag: MessageReaction.Reaction?, isIncoming: Bool, isOutOfBounds: Bool, hasWallpaper: Bool, canSendReactions: @escaping () -> Bool, sendStars: @escaping () -> Void, openInfo:@escaping(PeerId)->Void, runEffect: @escaping(MessageReaction.Reaction, Bool)->Void, tagAction:@escaping(MessageReaction.Reaction)->Void, starReact:@escaping()->Void, reactionsDisabled:@escaping()->Void = {}, analyticsContext: AnalyticsContext? = nil, isReadOnly: Bool = false) {
        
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
        let allowsRecentAvatars = mode == .full && !isDirect && chatPeer?.isChannel != true
            && reactions.reactions.reduce(0) { $0 + $1.count } <= 3
        self.reactions = Self.ordered(reactions.reactions).compactMap { reaction in
            let source: Reaction.Source
            switch reaction.value {
            case let .custom(fileId):
                let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                source = .custom(fileId, message.associatedMedia[mediaId] as? TelegramMediaFile)
            case .builtin:
                guard let current = available?.reactions.first(where: { $0.value == reaction.value || reaction.value.isEmpty }) else { return nil }
                source = .builtin(current)
            case .stars:
                source = .stars(LocalAnimatedSticker.premium_reaction_6.file)
            }

            var recentPeers: [Peer] = []
            if mode == .full && isDirect {
                if reaction.isSelected, let myPeer = context.myPeer {
                    recentPeers.append(myPeer)
                }
                if (!reaction.isSelected || reaction.count > 1), let chatPeer {
                    recentPeers.append(chatPeer)
                }
            } else if allowsRecentAvatars {
                let peers = reactions.recentPeers.compactMap { recent in
                    recent.value == reaction.value ? message.peers[recent.peerId] : nil
                }
                if peers.count >= reaction.count { recentPeers = peers }
            }

            let presentation = reaction.value == .stars ? palette(stars: true) : standard
            return .init(value: reaction, recentPeers: recentPeers, canViewList: reactions.canViewList, message: message, savedMessageTags: savedMessageTags, currentTag: currentTag, context: context, mode: mode, source: source, presentation: presentation, action: { value, isFilterTag in
                guard !isReadOnly else { return }
                if message.id.peerId == context.peerId, !isFilterTag, mode == .tag {
                    tagAction(value)
                } else {
                    let isRemoving = value != .stars && reaction.isSelected
                    guard isRemoving || canSendReactions() else {
                        reactionsDisabled()
                        return
                    }
                    chatAnalyticsReact(value, message: message, isTags: mode == .tag, via: .click)
                    if value == .stars {
                        sendStars()
                    } else {
                        engine.react(message.id, reaction: value, values: ChatHistoryUIHooks.shared.messageNewReactions(message, value.toUpdate(source.file), context.peerId == message.id.peerId))
                    }
                }
            }, openInfo: openInfo, runEffect: runEffect, starReact: starReact, analyticsContext: origin)
        }
    }

    public var lastLineSize: NSSize {
        guard let lastItem = reactions.last else { return .zero }
        return CGSize(width: lastItem.rect.maxX, height: lastItem.rect.height)
    }

    private static let layout = ChatPresentationDocument("chat.reaction.layout", bundle: .module)

    public static func ordered(_ reactions: [MessageReaction]) -> [MessageReaction] {
        guard reactions.count > 1 else { return reactions }
        let facts: [Value] = reactions.enumerated().map { index, reaction in
            ["index": .int(index), "stars": .bool(reaction.value == .stars), "count": .int(Int(reaction.count)),
             "order": reaction.chosenOrder.map { .int(Int($0)) } ?? .null]
        }
        guard let indices = layout.value("order", [.list(facts)], slot: "plan")?.asList?.compactMap(\.asInt),
              indices.count == reactions.count, Set(indices) == Set(reactions.indices) else { return reactions }
        return indices.map { reactions[$0] }
    }

    public func measure(for width: CGFloat) {
        let metrics: Value = ["width": .double(width), "gap": .double(presentation.insetInner), "edge": .double(presentation.insetOuter),
                              "icon": .double(presentation.reactionSize.width), "height": .double(presentation.reactionSize.height + 2 * presentation.insetInner)]
        guard case let .record(plan)? = Self.layout.value("measure", [.list(reactions.map(\.chip)), metrics], slot: "plan"),
              case let .list(frames)? = plan["frames"], frames.count == reactions.count else { return }
        for (reaction, frame) in zip(reactions, frames) {
            reaction.rect = ChatHistoryStatus.rect(frame) ?? .zero
        }
        oneLine = plan["oneLine"]?.isTruthy == true
        size = CGSize(width: plan["w"]?.asFiniteDouble ?? 0, height: plan["h"]?.asFiniteDouble ?? 0)
    }
}

private let parsedReactionFiles: Atomic<[MediaId: (TelegramMediaFile.Accessor, TelegramMediaFile)]> = Atomic(value: [:])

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

