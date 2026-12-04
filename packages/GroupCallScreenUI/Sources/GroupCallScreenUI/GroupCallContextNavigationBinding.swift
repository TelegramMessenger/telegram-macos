import Cocoa
import Foundation
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import CallsUI
import Localization
import TelegramCallsCore
import TelegramTheme
import TelegramUtils
import Strings
import InAppSettings

extension GroupCallContext {
    public var navigationLoomBinding: CallNavigationLoomView.Binding {
        let state = navigationHeaderState |> map { model in
            CallNavigationLoomView.State(title: model.title, status: model.status, isMuted: model.isMuted,
                                         isSpeaking: model.speaking.0, isConnected: model.speaking.1, canUnmute: model.speaking.2)
        }
        return CallNavigationLoomView.Binding(state: state, audioLevel: navigationHeaderAudioLevel,
                                              canBeRemoved: call.canBeRemoved, isFlat: call.sharedContext.isLite(.blur),
                                              endLabel: { L.voiceOver.commonEndCall }, open: { [weak self] in self?.present() },
                                              mute: { [weak self] in self?.call.toggleIsMuted() }, leave: { [weak self] in self?.leave() })
    }

    fileprivate var navigationHeaderState: Signal<GroupCallHeaderModel, NoError> {
        let peerId = call.peerId

        let data = call.summaryState
        |> filter { $0 != nil }
        |> map { $0! }
        |> map { summary -> GroupCallPanelData in
            return GroupCallPanelData(
                peerId: peerId,
                isChannel: summary.callState.isChannel,
                info: summary.info,
                topParticipants: summary.topParticipants,
                participantCount: summary.participantCount,
                activeSpeakers: summary.activeSpeakers,
                groupCall: nil
            )
        }

        let signal = Signal<Peer?, NoError>.single(call.peer)

        return combineLatest(queue: .mainQueue(), call.state, call.isMuted, data, signal, appearanceSignal, call.members) |> map { state, isMuted, data, peer, _, members in
            let title: String
            if let custom = state.title, !custom.isEmpty {
                title = custom
            } else {
                title = peer?.displayTitle ?? L.call.groupCall
            }
            return GroupCallHeaderModel(title: title, state: state, isMuted: isMuted, data: data, members: members, theme: theme)
        }
    }

    fileprivate var navigationHeaderAudioLevel: Signal<Float, NoError> {
        let isVisible = window.window.takeOcclusionState |> map { $0.contains(.visible) }
        let isConnected = call.state |> map { state -> Bool in
            if case .connected = state.networkState {
                return true
            }
            return false
        } |> distinctUntilChanged
        return combineLatest(isVisible, .single([]) |> then(call.audioLevels), isConnected)
        |> map { isVisible, audioLevels, isConnected -> Float in
            guard isVisible, isConnected, !audioLevels.isEmpty else {
                return 0
            }
            let level = audioLevels.reduce(0, { $0 + $1.2 }) / Float(audioLevels.count)
            return (level * 50).rounded() / 50
        }
        |> distinctUntilChanged
    }
}

private struct GroupCallHeaderModel: Equatable {
    let title: String
    let status: CallControllerStatusValue
    let speaking: (Bool, Bool, Bool)
    let isMuted: Bool
    let theme: ObjectIdentifier

    init(title: String, state: PresentationGroupCallState, isMuted: Bool, data: GroupCallPanelData, members: PresentationGroupCallMembers?, theme: TelegramPresentationTheme) {
        self.title = title
        self.isMuted = isMuted
        self.theme = ObjectIdentifier(theme)
        let isConnected: Bool
        switch state.networkState {
        case .connecting:
            if let scheduleTimestamp = state.scheduleTimestamp {
                self.status = .startsIn(Int(scheduleTimestamp))
                isConnected = true
            } else {
                self.status = .text(L.voiceChat.statusConnecting, nil)
                isConnected = false
            }
        case .connected:
            if let first = data.topParticipants.first(where: { value in
                if let peer = value.peer {
                    return members?.speakingParticipants.contains(peer.id) ?? false
                } else {
                    return false
                }
            }) {
                self.status = .text(first.peer!._asPeer().compactDisplayTitle.prefixWithDots(12), nil)
            } else if state.isStream, data.participantCount == 0 {
                self.status = .text(L.voiceChat.statusStream.lowercased(), nil)
            } else {
                self.status = .text(L.voiceChat.statusMembers(data.participantCount), nil)
            }
            isConnected = true
        }
        if state.scheduleTimestamp != nil {
            self.speaking = (true, true, false)
        } else {
            self.speaking = (isConnected && !isMuted, isConnected, state.muteState?.canUnmute ?? true)
        }
    }

    static func ==(lhs: GroupCallHeaderModel, rhs: GroupCallHeaderModel) -> Bool {
        return lhs.title == rhs.title && lhs.status == rhs.status && lhs.speaking == rhs.speaking && lhs.isMuted == rhs.isMuted && lhs.theme == rhs.theme
    }
}
