import LoomCore
import Postbox
import SwiftSignalKit
import TelegramUtils

extension GroupCallContext {
    public var navigationHeaderFacts: Signal<LoomRecord, NoError> {
        let summary = call.summaryState |> filter { $0 != nil } |> map { $0! }
        return combineLatest(queue: .mainQueue(), call.state, call.isMuted, summary, Signal<Peer?, NoError>.single(call.peer), call.members) |> map { state, isMuted, summary, peer, members -> LoomRecord in
            let top: [Value] = summary.topParticipants.compactMap(\.peer).map { peer in
                .record(["name": .string(peer._asPeer().compactDisplayTitle), "speaking": .bool(members?.speakingParticipants.contains(peer.id) ?? false)])
            }
            return [
                "group": true,
                "callTitle": state.title.map(Value.string) ?? .null,
                "chatTitle": peer.map { .string($0.displayTitle) } ?? .null,
                "connected": .bool(state.networkState == .connected),
                "schedule": state.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
                "top": .list(top),
                "count": .int(summary.participantCount),
                "isStream": .bool(state.isStream),
                "muted": .bool(isMuted),
                "canUnmute": .bool(state.muteState?.canUnmute ?? true),
            ]
        }
    }

    public var navigationHeaderAudioLevel: Signal<Float, NoError> {
        let isVisible = window.window.takeOcclusionState |> map { $0.contains(.visible) }
        return combineLatest(isVisible, .single([]) |> then(call.audioLevels))
            |> map { isVisible, audioLevels -> Float in
                guard isVisible, !audioLevels.isEmpty else { return 0 }
                let level = audioLevels.reduce(0) { $0 + $1.2 } / Float(audioLevels.count)
                return (level * 50).rounded() / 50
            }
            |> distinctUntilChanged
    }
}
