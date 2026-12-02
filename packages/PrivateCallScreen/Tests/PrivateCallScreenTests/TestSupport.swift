import Foundation
import XCTest
import TelegramCore
import Postbox
import Localization
@testable import PrivateCallScreen

enum TestStrings {
    static let loaded: Bool = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings")
        guard let dict = NSDictionary(contentsOf: url) as? [String: String] else {
            return false
        }
        let entries = dict.map { LocalizationEntry.string(key: $0.key, value: $0.value) }
        let localization = TelegramCore.Localization(version: 0, entries: entries)
        let component = LocalizationComponent(languageCode: "en", localizedName: "English", localization: localization, customPluralizationCode: nil)
        applyUILocalization(LocalizationSettings(primaryComponent: component, secondaryComponent: nil))
        return true
    }()
}

func makeUser(id: Int64 = 1, firstName: String?, lastName: String? = nil, username: String? = nil) -> EnginePeer {
    return .user(TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: firstName, lastName: lastName, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

func makeExternal(
    _ state: ExternalPeerCallState.State,
    videoState: ExternalPeerCallState.VideoState = .notAvailable,
    remoteVideoState: ExternalPeerCallState.RemoteVideoState = .inactive,
    isMuted: Bool = false,
    remoteAudioState: ExternalPeerCallState.RemoteAudioState = .active,
    remoteBatteryLevel: ExternalPeerCallState.RemoteBatteryLevel = .normal,
    isScreenCapture: Bool = false,
    canBeRemoved: Bool = false,
    conferenceReference: MessageId? = nil
) -> ExternalPeerCallState {
    return ExternalPeerCallState(state: state, videoState: videoState, remoteVideoState: remoteVideoState, isMuted: isMuted, isOutgoingVideoPaused: false, remoteAspectRatio: 1.0, remoteAudioState: remoteAudioState, remoteBatteryLevel: remoteBatteryLevel, isScreenCapture: isScreenCapture, canBeRemoved: canBeRemoved, participants: [], conferenceReference: conferenceReference, supportsConferenceCalls: true)
}

func makeState(_ external: ExternalPeerCallState, peer: EnginePeer? = nil, accountPeer: EnginePeer? = nil) -> PeerCallState {
    var state = PeerCallState()
    state.externalState = external
    state.peer = peer
    state.accountPeer = accountPeer
    return state
}

func startedSecondsAgo(_ seconds: Double) -> Double {
    return CFAbsoluteTimeGetCurrent() - seconds
}

let conferenceMessageId = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9)), namespace: Namespaces.Message.Cloud, id: 42)

extension PeerCallSurfaceHost {
    func update(_ state: PeerCallState, arguments: Arguments, hideOutside: Bool = false, largeVideo: Bool = false, keyAnimationDuration: Double = 0, corner: String = "bottomRight", large: PeerCallVideoLoomLibrary.Video? = nil, small: PeerCallVideoLoomLibrary.Video? = nil, force: Bool = false) {
        update(PeerCallSurfaceUpdate(state: state, arguments: arguments, size: frame.size, hideOutside: hideOutside, largeVideo: largeVideo, keyAnimationDuration: keyAnimationDuration, corner: corner, large: large, small: small, forceVideo: force))
    }

    func update(duration: Double, corner: String, large: PeerCallVideoLoomLibrary.Video?, small: PeerCallVideoLoomLibrary.Video?, force: Bool = false) {
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        let state = makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me"))
        update(PeerCallSurfaceUpdate(state: state, arguments: Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {}), size: frame.size, hideOutside: false, largeVideo: large != nil, keyAnimationDuration: duration, corner: corner, large: large, small: small, forceVideo: force))
    }
}
