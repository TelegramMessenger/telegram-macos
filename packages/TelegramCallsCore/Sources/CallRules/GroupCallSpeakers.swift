import Foundation
import SwiftSignalKit
import TelegramCore

package struct GroupCallSsrcMapping: Equatable {
    package var peerId: EnginePeer.Id
    package var isPresentation: Bool

    package init(peerId: EnginePeer.Id, isPresentation: Bool) {
        self.peerId = peerId
        self.isPresentation = isPresentation
    }
}

package extension [UInt32: GroupCallSsrcMapping] {
    mutating func record(_ participant: GroupCallParticipantsContext.Participant) {
        guard let participantPeer = participant.peer else { return }
        if let ssrc = participant.ssrc {
            self[ssrc] = GroupCallSsrcMapping(peerId: participantPeer.id, isPresentation: false)
        }
        if let presentationSsrc = participant.presentationDescription?.audioSsrc {
            self[presentationSsrc] = GroupCallSsrcMapping(peerId: participantPeer.id, isPresentation: true)
        }
    }
}

package func groupCallUsers(of ssrcs: Set<UInt32>, in participants: [GroupCallParticipantsContext.Participant]) -> [UInt32: Int64] {
    var result: [UInt32: Int64] = [:]
    for participant in participants {
        guard let audioSsrc = participant.ssrc, let peer = participant.peer else { continue }
        for ssrc in [audioSsrc, participant.presentationDescription?.audioSsrc].compactMap({ $0 }) where ssrcs.contains(ssrc) && result[ssrc] == nil {
            result[ssrc] = peer.id.id._internalGetInt64Value()
        }
    }
    return result
}

package final class SpeakingParticipantsContext {
    private var participants: [EnginePeer.Id: (ssrc: UInt32, timestamp: Int32)] = [:]
    private let speakingParticipants = ValuePromise<[EnginePeer.Id: UInt32]>(ignoreRepeated: true)
    private let audioLevels = Promise<[(EnginePeer.Id, UInt32, Float, Bool)]>()

    package init() {}

    package func update(levels: [(EnginePeer.Id, UInt32, Float, Bool)], at timestamp: Int32 = Int32(Date.timeIntervalSinceReferenceDate)) {
        let heard = Set(levels.map(\.0))
        var speakers: [EnginePeer.Id: (ssrc: UInt32, timestamp: Int32)] = [:]
        for (peerId, ssrc, level, hasVoice) in levels where level > 0.1 && hasVoice {
            speakers[peerId] = (ssrc, timestamp)
        }
        for (peerId, participant) in self.participants where speakers[peerId] == nil && timestamp - participant.timestamp < (heard.contains(peerId) ? 2 : 3) {
            speakers[peerId] = participant
        }
        self.participants = speakers
        self.speakingParticipants.set(speakers.mapValues(\.ssrc))
        self.audioLevels.set(.single(levels.filter { $0.2 > 0.001 }))
    }

    package func get() -> Signal<[EnginePeer.Id: UInt32], NoError> {
        return self.speakingParticipants.get()
    }

    package func getAudioLevels() -> Signal<[(EnginePeer.Id, UInt32, Float, Bool)], NoError> {
        return self.audioLevels.get() |> distinctUntilChanged(isEqual: { $0.elementsEqual($1, by: ==) })
    }
}

package func collectSpeakingParticipantsToReport(
    speakingParticipants: [EnginePeer.Id: UInt32],
    previousTimestamps: inout [EnginePeer.Id: Double],
    now: Double
) -> [EnginePeer.Id: UInt32] {
    var report: [EnginePeer.Id: UInt32] = [:]
    for (peerId, ssrc) in speakingParticipants {
        if let previous = previousTimestamps[peerId], previous + 1.0 >= now {
            continue
        }
        previousTimestamps[peerId] = now
        report[peerId] = ssrc
    }
    return report
}

package func participantAudioVolume(volume: Int32?, mutedByYou: Bool?) -> Double? {
    if let volume {
        return Double(volume) / 10000.0
    } else if mutedByYou == true {
        return 0.0
    }
    return nil
}

package func filteredSelfMuteState(
    _ muteState: GroupCallParticipantsContext.Participant.MuteState?,
    isReconnectingAsSpeaker: Bool,
    isRtcConnection: Bool
) -> GroupCallParticipantsContext.Participant.MuteState? {
    if isReconnectingAsSpeaker || !isRtcConnection {
        return GroupCallParticipantsContext.Participant.MuteState(canUnmute: false, mutedByYou: false)
    }
    return muteState
}
