import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct FeatureHiddenChatsVisibility: Equatable {
    public var hiddenPeerIds: Set<PeerId>
    public var privatePeerIds: Set<PeerId>?
    public var addHintDismissed: Bool

    public init(hiddenPeerIds: Set<PeerId>, privatePeerIds: Set<PeerId>?, addHintDismissed: Bool = false) {
        self.hiddenPeerIds = hiddenPeerIds
        self.privatePeerIds = privatePeerIds
        self.addHintDismissed = addHintDismissed
    }

    public static let unfiltered = FeatureHiddenChatsVisibility(hiddenPeerIds: [], privatePeerIds: nil)

    public var isPrivate: Bool {
        return self.privatePeerIds != nil
    }

    public func isVisible(_ peerId: PeerId) -> Bool {
        if let privatePeerIds = self.privatePeerIds {
            return privatePeerIds.contains(peerId)
        }
        return !self.hiddenPeerIds.contains(peerId)
    }

    public func isVisible(_ message: Message) -> Bool {
        return self.isVisible(message.id.peerId)
    }

    public func isVisible(_ message: EngineMessage) -> Bool {
        return self.isVisible(message.id.peerId)
    }

    public func allowsActivity(from peerId: PeerId) -> Bool {
        if !self.hiddenPeerIds.contains(peerId) {
            return true
        }
        return self.privatePeerIds?.contains(peerId) ?? false
    }

    public func allowsActivity(from message: Message) -> Bool {
        guard self.allowsActivity(from: message.id.peerId) else {
            return false
        }
        if let associatedPeerId = message.peers[message.id.peerId]?.associatedPeerId {
            return self.allowsActivity(from: associatedPeerId)
        }
        return true
    }

    public func opensWithoutHistory(_ peerId: PeerId) -> Bool {
        return !self.allowsActivity(from: peerId)
    }

    public func showsAsStranger(_ peer: Peer, query: String) -> Bool {
        guard !self.isPrivate, self.hiddenPeerIds.contains(peer.id), let addressName = peer.addressName else {
            return false
        }
        var username = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if username.hasPrefix("@") {
            username.removeFirst()
        }
        return username.count >= 4 && addressName.lowercased().hasPrefix(username)
    }

    public func apply(to filter: ChatListFilter?) -> ChatListFilter? {
        return FeatureHiddenChatsHooks.applyFilter(self, filter)
    }

    public func apply(to stories: EngineStorySubscriptions) -> EngineStorySubscriptions {
        return FeatureHiddenChatsHooks.applyStories(self, stories)
    }
}

public struct FeatureHiddenChatsContext {
    private let account: Account

    fileprivate init(account: Account) {
        self.account = account
    }

    public var current: FeatureHiddenChatsVisibility {
        return FeatureHiddenChatsHooks.currentProvider(self.account)
    }

    public var visibility: Signal<FeatureHiddenChatsVisibility, NoError> {
        return FeatureHiddenChatsHooks.visibilityProvider(self.account)
    }

    public func releaseFromMain(_ peerId: PeerId) -> Signal<Never, NoError> {
        return FeatureHiddenChatsHooks.releaseFromMainProvider(self.account, peerId)
    }
}

public enum FeatureHiddenChatsHooks {
    public static var currentProvider: (Account) -> FeatureHiddenChatsVisibility = { _ in .unfiltered }
    public static var visibilityProvider: (Account) -> Signal<FeatureHiddenChatsVisibility, NoError> = { _ in .single(.unfiltered) }
    public static var strangerPeerTransform: (Peer) -> Peer = { $0 }
    public static var releaseFromMainProvider: (Account, PeerId) -> Signal<Never, NoError> = { _, _ in .complete() }
    public static var applyFilter: (FeatureHiddenChatsVisibility, ChatListFilter?) -> ChatListFilter? = { _, filter in filter }
    public static var applyStories: (FeatureHiddenChatsVisibility, EngineStorySubscriptions) -> EngineStorySubscriptions = { _, stories in stories }

    public static func context(for account: Account) -> FeatureHiddenChatsContext {
        return FeatureHiddenChatsContext(account: account)
    }

    public static func strangerPeer(_ peer: Peer) -> Peer {
        return strangerPeerTransform(peer)
    }
}
