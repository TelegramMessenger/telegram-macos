import ChatPermissions
import Postbox
import SwiftSignalKit
import TelegramCore

typealias StoryPeerSnapshot = (EnginePeer?, Bool, Bool, Bool, Int32?, Int32?, Int32?, Int32?, StarsAmount?)

func subscribeStoryPeer(_ data: TelegramEngine.EngineData, peerId: PeerId) -> Signal<StoryPeerSnapshot, NoError> {
    typealias Item = TelegramEngine.EngineData.Item
    return data.subscribe(
        Item.Peer.Peer(id: peerId),
        Item.Peer.AreVoiceMessagesAvailable(id: peerId),
        Item.Peer.CanViewStats(id: peerId),
        Item.Peer.IsPremiumRequiredForMessaging(id: peerId),
        Item.Peer.SlowmodeTimeout(id: peerId),
        Item.Peer.SlowmodeValidUntilTimeout(id: peerId),
        Item.Peer.BoostsToUnrestrict(id: peerId),
        Item.Peer.AppliedBoosts(id: peerId),
        Item.Peer.SendPaidMessageStars(id: peerId)
    )
}

func storyPeerData(_ snapshot: StoryPeerSnapshot, preferHighQualityStories: Bool, restrictPremium: Bool) -> (EnginePeer, StoryContentContextState.AdditionalPeerData)? {
    let (peer, voiceMessages, canViewStats, premiumRequired,
         slowmodeTimeout, slowmodeValidUntilTimeout, boostsToUnrestrict, appliedBoosts, paidMessage) = snapshot
    guard let peer else { return nil }
    return (peer, .init(
        areVoiceMessagesAvailable: voiceMessages,
        canViewStats: canViewStats,
        premiumRequired: restrictPremium && premiumRequired,
        preferHighQualityStories: preferHighQualityStories,
        slowModeTimeout: slowmodeTimeout,
        slowModeValidUntilTimestamp: slowmodeValidUntilTimeout,
        canAvoidRestrictions: ChatBoosts(required: boostsToUnrestrict, applied: appliedBoosts)?.isEnough == true,
        paidMessage: paidMessage
    ))
}
