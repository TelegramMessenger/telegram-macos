import TelegramCore
import SwiftSignalKit
import Foundation
import InAppSettings

public enum ReactionHooks {
    public typealias Collections = (items: () -> [EngineItemCollectionId: [StickerPackItem]], packs: [StickerPackCollectionInfo], lists: [(Int32, [EngineCodableEntry])])
    public static var collections: (TelegramEngine, [Int32], Int) -> Signal<Collections, NoError> = { _, _, _ in .single(({ [:] }, [], [])) }
}

public final class Reactions {

    private let engine: TelegramEngine

    private let disposable = MetaDisposable()
    private let state: Promise<AvailableReactions?> = Promise()
    private let messageEffectsState: Promise<AvailableMessageEffects?> = Promise()
    private let messageEffectsDisposable = MetaDisposable()
    private let reactable = DisposableDict<EngineMessage.Id>()
    
    public struct Interactive {
        fileprivate let createdAt: TimeInterval
        public let rect: NSRect?
        public let isLarge: Bool
    }
    public struct InteractiveStatus {
        public let fileId: Int64?
        public let rect: NSRect?
    }
    
    public var checkStarsAmount:((Int, EnginePeer.Id)->Signal<(Bool, Bool), NoError>)?
    public var failStarsAmount:((Int, EngineMessage.Id)->Void)?
    public var successStarsAmount:((StarsAmount)->Void)?
    public var starsDisabled:(()->Void)?
    
    public var sentStarReactions: ((EngineMessage.Id, Int)->Void)? = nil
    
    public var forceSendStarReactions: (()->Void)? = nil

    
    private var _available: AvailableReactions?
    public var available: AvailableReactions? {
        ensureLoaded()
        return _available
    }

    public var stateValue: Signal<AvailableReactions?, NoError> {
        ensureLoaded()
        return state.get() |> distinctUntilChanged |> deliverOnMainQueue
    }

    private var _availableMessageEffects: AvailableMessageEffects?
    public func emojiCollections(count: Int, status: Bool = false) -> Signal<ReactionHooks.Collections, NoError> {
        let lists = status
            ? [Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, Namespaces.OrderedItemList.CloudRecentStatusEmoji, Namespaces.OrderedItemList.CloudUniqueStarGifts]
            : [Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions]
        return ReactionHooks.collections(engine, lists, count)
    }

    public static func recentItems(_ list: (Int32, [EngineCodableEntry])?) -> [RecentReactionItem] {
        list?.1.compactMap { $0.get(RecentReactionItem.self) } ?? []
    }

    public var availableMessageEffects: AvailableMessageEffects? {
        ensureLoaded()
        return _availableMessageEffects
    }

    public var messageEffectsValue: Signal<AvailableMessageEffects?, NoError> {
        ensureLoaded()
        return messageEffectsState.get() |> distinctUntilChanged |> deliverOnMainQueue
    }

    private struct InteractiveKey: Hashable {
        let messageId: EngineMessage.Id
        let reaction: MessageReaction.Reaction
    }

    private let pendingInteractive = Atomic<[InteractiveKey: Interactive]>(value: [:])
    private let interactiveLifetime: TimeInterval = 30

    private func recordInteractive(_ messageId: EngineMessage.Id, reaction: MessageReaction.Reaction, fromRect: NSRect?, isLarge: Bool) {
        let key = InteractiveKey(messageId: messageId, reaction: reaction)
        let now = ProcessInfo.processInfo.systemUptime
        _ = pendingInteractive.modify { pending in
            var pending = pending.filter { now - $0.value.createdAt < interactiveLifetime }
            pending[key] = Interactive(createdAt: now, rect: fromRect, isLarge: isLarge)
            return pending
        }
    }

    public func takeInteractive(_ messageId: EngineMessage.Id, reaction: MessageReaction.Reaction) -> Interactive? {
        let key = InteractiveKey(messageId: messageId, reaction: reaction)
        var interactive: Interactive?
        _ = pendingInteractive.modify { pending in
            var pending = pending
            interactive = pending.removeValue(forKey: key)
            return pending
        }
        guard let interactive, ProcessInfo.processInfo.systemUptime - interactive.createdAt < interactiveLifetime else {
            return nil
        }
        return interactive
    }
    
    private let _interactiveStatus = Atomic<InteractiveStatus?>(value: nil)
    public var interactiveStatus: InteractiveStatus? {
        return _interactiveStatus.swap(nil)
    }
    
    public init(_ engine: TelegramEngine) {
        self.engine = engine
    }

    private var hasLoaded = false

    public func installAvailable(_ value: AvailableReactions) {
        hasLoaded = true
        _available = value
        state.set(.single(value))
    }
    private func ensureLoaded() {
        if hasLoaded { return }
        hasLoaded = true

        self.restartState()
        self.restartMessageEffectsState()

        disposable.set((state.get() |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] state in
            self?._available = state
            if state == nil {
                Queue.mainQueue().after(5.0, {
                    self?.restartState()
                })
            }
        }))

        messageEffectsDisposable.set((messageEffectsState.get() |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] state in
            self?._availableMessageEffects = state
            if state == nil {
                Queue.mainQueue().after(5.0, {
                    self?.restartMessageEffectsState()
                })
            }
        }))
    }

    private func restartState() {
        state.set(((engine.stickers.availableReactions() |> then(.complete() |> suspendAwareDelay(1 * 60 * 60, queue: .concurrentDefaultQueue()))) |> restart) |> distinctUntilChanged)
    }

    private func restartMessageEffectsState() {
        messageEffectsState.set(((engine.stickers.availableMessageEffects() |> then(.complete() |> suspendAwareDelay(1 * 60 * 60, queue: .concurrentDefaultQueue()))) |> restart) |> distinctUntilChanged)
    }
    
    public func react(_ messageId: EngineMessage.Id, reaction: MessageReaction.Reaction, values: [UpdateMessageReaction], fromRect: NSRect? = nil, storeAsRecentlyUsed: Bool = false, isLarge: Bool = false) {
        if values.contains(where: { $0.reaction == reaction }) {
            recordInteractive(messageId, reaction: reaction, fromRect: fromRect, isLarge: isLarge)
        } else {
            _ = takeInteractive(messageId, reaction: reaction)
        }
        reactable.set(updateMessageReactionsInteractively(account: self.engine.account, messageIds: [messageId], reactions: values, isLarge: isLarge, storeAsRecentlyUsed: storeAsRecentlyUsed).start(), forKey: messageId)
    }
    
    public func sendStarsReaction(_ messageId: EngineMessage.Id, count: Int, privacy: TelegramPaidReactionPrivacy = .default, fromRect: NSRect? = nil) {
        if let signal = checkStarsAmount?(count, messageId.peerId) {
            _ = signal.start(next: { [weak self] value, starsAllowed in
                if value && starsAllowed {
                    self?.recordInteractive(messageId, reaction: .stars, fromRect: fromRect, isLarge: false)
                    _ = self?.engine.messages.sendStarsReaction(id: messageId, count: count, privacy: privacy).startStandalone()
                    self?.successStarsAmount?(.init(value: -Int64(count), nanos: 0))
                    self?.sentStarReactions?(messageId, count)
                } else {
                    if !value {
                        self?.failStarsAmount?(count, messageId)
                    } else {
                        self?.starsDisabled?()
                    }
                }
            })
        }
    }
    
    public func updateQuick(_ value: MessageReaction.Reaction) {
        _ = self.engine.stickers.updateQuickReaction(reaction: value).start()
    }
    
    public func setStatus(_ file: TelegramMediaFile, peer: EngineRawPeer, timestamp: Int32, timeout: Int32?, fromRect: NSRect?, handleInteractive: Bool = true, starGift: StarGift.UniqueGift? = nil) -> Signal<Never, Void> {
        let emojiStatus: PeerEmojiStatus?
        if let channel = peer as? TelegramChannel {
            emojiStatus = channel.emojiStatus
        } else if let user = peer as? TelegramUser, user.id == self.engine.account.peerId {
            emojiStatus = user.emojiStatus
        } else {
            return .complete()
        }

        let expiryDate: Int32?
        if let timeout, timeout != 0 {
            guard timeout > 0, let date = Int32(exactly: Int64(timestamp) + Int64(timeout)) else {
                return .complete()
            }
            expiryDate = date
        } else {
            expiryDate = nil
        }

        let isSameStatus: Bool
        if let starGift {
            if case let .starGift(id, _, _, _, _, _, _, _, _)? = emojiStatus?.content {
                isSameStatus = id == starGift.id
            } else {
                isSameStatus = false
            }
        } else if case let .emoji(fileId)? = emojiStatus?.content {
            isSameStatus = fileId == file.fileId.id
        } else {
            isSameStatus = false
        }
        let isClearItem = starGift == nil && file.mimeType.hasPrefix("bundle")
        let shouldClear = isClearItem || isSameStatus

        if let channel = peer as? TelegramChannel {
            if let starGift, !shouldClear {
                return engine.peers.updatePeerStarGiftStatus(peerId: channel.id, starGift: starGift, expirationDate: expiryDate) |> mapError { _ in }
            }
            return engine.peers.updatePeerEmojiStatus(peerId: channel.id, fileId: shouldClear ? nil : file.fileId.id, expirationDate: shouldClear ? nil : expiryDate) |> mapError { _ in }
        }

        if handleInteractive {
            if shouldClear {
                if isClearItem, emojiStatus != nil {
                    _ = _interactiveStatus.swap(.init(fileId: nil, rect: fromRect))
                } else {
                    _ = _interactiveStatus.swap(nil)
                }
            } else {
                _ = _interactiveStatus.swap(.init(fileId: file.fileId.id, rect: fromRect))
            }
        }
        _ = updateSomeSettingsInteractively(postbox: self.engine.account.postbox, { current in
            var current = current
            current.focusIntentStatusFallback = nil
            current.focusIntentStatusEnabled = false
            return current
        }).startStandalone()
        let request = starGift.flatMap { shouldClear ? nil : engine.accountData.setStarGiftStatusWithResult(starGift: $0, expirationDate: expiryDate) }
            ?? engine.accountData.setEmojiStatusWithResult(file: shouldClear ? nil : file, expirationDate: shouldClear ? nil : expiryDate)
        return request |> mapError { [_interactiveStatus] _ in _ = _interactiveStatus.swap(nil) }
    }

    deinit {
        disposable.dispose()
        messageEffectsDisposable.dispose()
        reactable.dispose()
    }
    
}
