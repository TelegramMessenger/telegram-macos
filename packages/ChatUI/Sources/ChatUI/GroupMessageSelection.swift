import AppAnalytics
import InputDataUI
import LockdownMode
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class GroupMessageSelection: LoomScreenLibrary {
    private let engine: TelegramEngine
    let channel: TelegramChannel
    let messageIds: [MessageId]
    let allPeers: Set<PeerId>
    let analyticsOrigin: AnalyticsContext

    init(account: any AccountContextProtocol, channel: TelegramChannel, messages: [Message], allPeers: Set<PeerId>, analyticsContext: AnalyticsContext?) {
        self.engine = account.engine
        self.channel = channel
        self.messageIds = messages.map(\.id)
        self.allPeers = allPeers

        let inherited = messages.contains(where: { $0.containsSecretMedia }) ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
        let origin = Analytics.shared.captureContext(engine: account.engine, peerId: channel.id, inherited: inherited)
        let linked = [channel.linkedCommunityId, channel.linkedMonoforumId].compactMap { $0 }
        let restricted = messages.reduce(origin) { current, message in
            let next = current.restricting(peerId: message.id.peerId)
            return message.author.map { next.restricting(peerId: $0.id) } ?? next
        }
        self.analyticsOrigin = allPeers.union(linked).reduce(restricted) { $0.restricting(peerId: $1) }
    }

    public typealias Origin = (begin: () -> AnyObject, observe: (Signal<Value, NoError>) -> Signal<Value, NoError>, run: (Signal<Void, NoError>) -> Void)
    public var binding: (channel: TelegramChannel, messages: [MessageId], targets: Set<PeerId>, allowed: Bool, origin: (PeerId?, [PeerId]) -> Origin, didDelete: (Int) -> Void) {
        (channel, messageIds, allPeers, LockdownMode.effectiveRule(for: .destructiveActions, scope: .extended) != .never, origin, { count in
            Analytics.shared.send(AnalyticsEvents.chatMessageDelete(count: AnalyticsValues.Count(bucketing: count), forEveryone: true))
        })
    }

    private func origin(_ peer: PeerId?, _ ids: [PeerId]) -> Origin {
        let base = peer.map { Analytics.shared.captureContext(engine: engine, peerId: $0, inherited: analyticsOrigin) } ?? analyticsOrigin
        let scope = ids.reduce(base) { $0.restricting(peerId: $1) }
        if scope.isExcluded { analyticsOrigin.scope?.exclude() }
        return ({ scope.beginPresentation() }, scope.preservingPresentation, { _ = scope.preservingPresentation($0).start() })
    }
}
