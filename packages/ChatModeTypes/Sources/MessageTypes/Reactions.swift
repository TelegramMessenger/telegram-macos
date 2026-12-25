import TelegramCore
import SwiftSignalKit
import Postbox
import Foundation
import InAppSettings

public final class Reactions {

    private let engine: TelegramEngine

    private let disposable = MetaDisposable()
    private let state: Promise<AvailableReactions?> = Promise()
    private let messageEffectsState: Promise<AvailableMessageEffects?> = Promise()
    private let messageEffectsDisposable = MetaDisposable()
    private let reactable = DisposableDict<MessageId>()
    
    public struct Interactive {
        fileprivate let createdAt: TimeInterval
        public let rect: NSRect?
        public let isLarge: Bool
    }
    public struct InteractiveStatus {
        public let fileId: Int64?
        public let rect: NSRect?
    }
    
    public var checkStarsAmount:((Int, PeerId)->Signal<(Bool, Bool), NoError>)?
    public var failStarsAmount:((Int, MessageId)->Void)?
    public var successStarsAmount:((StarsAmount)->Void)?
    public var starsDisabled:(()->Void)?
    
    public var sentStarReactions: ((MessageId, Int)->Void)? = nil
    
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
    public func emojiCollections(count: Int) -> Signal<ItemCollectionsView, NoError> {
        collections([Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions], count: count)
    }

    public func statusCollections(count: Int) -> Signal<ItemCollectionsView, NoError> {
        collections([Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, Namespaces.OrderedItemList.CloudRecentStatusEmoji, Namespaces.OrderedItemList.CloudUniqueStarGifts], count: count)
    }

    private func collections(_ lists: [Int32], count: Int) -> Signal<ItemCollectionsView, NoError> {
        engine.account.postbox.itemCollectionsView(orderedItemListCollectionIds: lists, namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: count)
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
        let messageId: MessageId
        let reaction: MessageReaction.Reaction
    }

    private let pendingInteractive = Atomic<[InteractiveKey: Interactive]>(value: [:])
    private let interactiveLifetime: TimeInterval = 30

    private func recordInteractive(_ messageId: MessageId, reaction: MessageReaction.Reaction, fromRect: NSRect?, isLarge: Bool) {
        let key = InteractiveKey(messageId: messageId, reaction: reaction)
        let now = ProcessInfo.processInfo.systemUptime
        _ = pendingInteractive.modify { pending in
            var pending = pending.filter { now - $0.value.createdAt < interactiveLifetime }
            pending[key] = Interactive(createdAt: now, rect: fromRect, isLarge: isLarge)
            return pending
        }
    }

    public func takeInteractive(_ messageId: MessageId, reaction: MessageReaction.Reaction) -> Interactive? {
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
    
    public func react(_ messageId: MessageId, reaction: MessageReaction.Reaction, values: [UpdateMessageReaction], fromRect: NSRect? = nil, storeAsRecentlyUsed: Bool = false, isLarge: Bool = false) {
        if values.contains(where: { $0.reaction == reaction }) {
            recordInteractive(messageId, reaction: reaction, fromRect: fromRect, isLarge: isLarge)
        } else {
            _ = takeInteractive(messageId, reaction: reaction)
        }
        reactable.set(updateMessageReactionsInteractively(account: self.engine.account, messageIds: [messageId], reactions: values, isLarge: isLarge, storeAsRecentlyUsed: storeAsRecentlyUsed).start(), forKey: messageId)
    }
    
    public func sendStarsReaction(_ messageId: MessageId, count: Int, privacy: TelegramPaidReactionPrivacy = .default, fromRect: NSRect? = nil) {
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
    
    public func setStatus(_ file: TelegramMediaFile, peer: Peer, timestamp: Int32, timeout: Int32?, fromRect: NSRect?, handleInteractive: Bool = true, starGift: StarGift.UniqueGift? = nil) {
        let emojiStatus: PeerEmojiStatus?
        if let channel = peer as? TelegramChannel {
            emojiStatus = channel.emojiStatus
        } else if let user = peer as? TelegramUser, user.id == self.engine.account.peerId {
            emojiStatus = user.emojiStatus
        } else {
            return
        }

        let expiryDate: Int32?
        if let timeout, timeout != 0 {
            guard timeout > 0, let date = Int32(exactly: Int64(timestamp) + Int64(timeout)) else {
                return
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
            if shouldClear {
                _ = engine.peers.updatePeerEmojiStatus(peerId: channel.id, fileId: nil, expirationDate: nil).start()
            } else if let starGift {
                _ = engine.peers.updatePeerStarGiftStatus(peerId: channel.id, starGift: starGift, expirationDate: expiryDate).start()
            } else {
                _ = engine.peers.updatePeerEmojiStatus(peerId: channel.id, fileId: file.fileId.id, expirationDate: expiryDate).start()
            }
            return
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
        if shouldClear {
            _ = engine.accountData.setEmojiStatus(file: nil, expirationDate: nil).start()
        } else if let starGift {
            _ = engine.accountData.setStarGiftStatus(starGift: starGift, expirationDate: expiryDate).start()
        } else {
            _ = engine.accountData.setEmojiStatus(file: file, expirationDate: expiryDate).start()
        }
        _ = updateSomeSettingsInteractively(postbox: self.engine.account.postbox, { current in
            var current = current
            current.focusIntentStatusFallback = nil
            current.focusIntentStatusEnabled = false
            return current
        }).startStandalone()
    }

    deinit {
        disposable.dispose()
        messageEffectsDisposable.dispose()
        reactable.dispose()
    }
    
}
