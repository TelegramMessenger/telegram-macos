import LoomAppKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramMedia
import SwiftSignalKit

public extension AppAction where Input == (LoomNavigationHost, PeerId), Output == Void {
    static var channelAdminPushPeerInfo: Self { .init("channelAdmin.pushPeerInfo") }
}

public extension AppAction where Input == (TelegramChannel, Peer, ChannelParticipant?), Output == [ContextMenuItem] {
    static var channelAdminParticipantModerationMenuItems: Self { .init("channelAdmin.participantModerationMenuItems") }
}

public extension AppAction where Input == APController, Output == Void {
    static var channelAdminPlayAudio: Self { .init("channelAdmin.playAudio") }
}

public extension AppAction where Input == (PeerId, String), Output == Signal<(PeerId, ChannelParticipant?)?, NoError> {
    static var channelAdminCandidate: Self { .init("channelAdmin.candidate") }
}
