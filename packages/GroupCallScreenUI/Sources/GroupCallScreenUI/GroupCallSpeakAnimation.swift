import Foundation
import SwiftSignalKit
import TelegramCallsCore
import LottiePlayer
import TelegramMediaResources

enum GroupCallAnimatedSticker: String, Equatable {
    case voice_chat_raise_hand_1
    case voice_chat_raise_hand_2
    case voice_chat_raise_hand_3
    case voice_chat_raise_hand_4
    case voice_chat_raise_hand_5
    case voice_chat_raise_hand_6
    case voice_chat_raise_hand_7
    case voice_chat_hand_on_muted
    case voice_chat_hand_on_unmuted
    case voice_chat_hand_off
    case voice_chat_mute
    case voice_chat_unmute
    case voice_chat_start_chat_to_mute
    case voice_chat_set_reminder
    case voice_chat_set_reminder_to_raise_hand
    case voice_chat_set_reminder_to_mute
    case voice_chat_cancel_reminder_to_raise_hand
    case voice_chat_cancel_reminder
    case voice_chat_cancel_reminder_to_mute
    case group_call_minmax
    case group_call_maxmin
    case cameraon
    case cameraoff
    case screenon
    case screenoff

    private static let cachedData = Atomic<[String: Data]>(value: [:])

    var data: Data? {
        let name = rawValue
        if let data = Self.cachedData.with({ $0[name] }) {
            return data
        }
        if let data = LocalBundleResources.bytes(name: name, ext: "tgs") {
            _ = Self.cachedData.modify { current in
                var current = current
                current[name] = data
                return current
            }
            return data
        }
        return nil
    }
}

struct GroupCallSpeakSnapshot: Equatable {
    var schedule: PresentationGroupCallState.ScheduleState?
    var canManageCall: Bool
    var hasMuteState: Bool
    var raisesHand: Bool
    var isStream: Bool
    var isFullScreen: Bool
    var isMuted: Bool

    init(schedule: PresentationGroupCallState.ScheduleState?, canManageCall: Bool, hasMuteState: Bool, raisesHand: Bool, isStream: Bool, isFullScreen: Bool, isMuted: Bool) {
        self.schedule = schedule
        self.canManageCall = canManageCall
        self.hasMuteState = hasMuteState
        self.raisesHand = raisesHand
        self.isStream = isStream
        self.isFullScreen = isFullScreen
        self.isMuted = isMuted
    }

    init(state: PresentationGroupCallState, isStream: Bool, isFullScreen: Bool, isMuted: Bool) {
        self.init(
            schedule: state.scheduleState,
            canManageCall: state.canManageCall,
            hasMuteState: state.muteState != nil,
            raisesHand: state.muteState?.canUnmute == false,
            isStream: isStream,
            isFullScreen: isFullScreen,
            isMuted: isMuted
        )
    }
}

struct GroupCallSpeakStep: Equatable {
    enum Kind: Equatable {
        case firstFrame
        case lastFrame
        case play
    }

    var kind: Kind
    var animation: GroupCallAnimatedSticker
}

enum GroupCallSpeakAnimation {
    static let raiseHands: [GroupCallAnimatedSticker] = [
        .voice_chat_raise_hand_1,
        .voice_chat_raise_hand_2,
        .voice_chat_raise_hand_3,
        .voice_chat_raise_hand_4,
        .voice_chat_raise_hand_5,
        .voice_chat_raise_hand_6,
        .voice_chat_raise_hand_7,
    ]

    static func initial(_ state: GroupCallSpeakSnapshot) -> GroupCallSpeakStep {
        if state.isStream && state.schedule == nil {
            return GroupCallSpeakStep(kind: .lastFrame, animation: state.isFullScreen ? .group_call_maxmin : .group_call_minmax)
        }
        if let schedule = state.schedule {
            if state.canManageCall {
                return GroupCallSpeakStep(kind: .firstFrame, animation: .voice_chat_start_chat_to_mute)
            }
            return GroupCallSpeakStep(kind: .lastFrame, animation: schedule.subscribed ? .voice_chat_cancel_reminder : .voice_chat_set_reminder)
        }
        if state.raisesHand {
            return GroupCallSpeakStep(kind: .lastFrame, animation: .voice_chat_hand_off)
        }
        return GroupCallSpeakStep(kind: .lastFrame, animation: state.isMuted ? .voice_chat_mute : .voice_chat_unmute)
    }

    static func transition(from previous: GroupCallSpeakSnapshot, to state: GroupCallSpeakSnapshot) -> GroupCallSpeakStep? {
        if state.isStream && state.schedule == nil {
            return GroupCallSpeakStep(kind: .play, animation: state.isFullScreen ? .group_call_maxmin : .group_call_minmax)
        }
        if state.schedule != previous.schedule {
            if state.schedule == nil, let previousSchedule = previous.schedule {
                if state.canManageCall {
                    return play(.voice_chat_start_chat_to_mute)
                }
                if previousSchedule.subscribed {
                    return play(state.raisesHand ? .voice_chat_cancel_reminder_to_raise_hand : .voice_chat_cancel_reminder_to_mute)
                }
                return play(state.raisesHand ? .voice_chat_set_reminder_to_raise_hand : .voice_chat_set_reminder_to_mute)
            }
            if state.schedule?.subscribed != previous.schedule?.subscribed, let subscribed = state.schedule?.subscribed {
                return play(subscribed ? .voice_chat_cancel_reminder : .voice_chat_set_reminder)
            }
            return nil
        }
        if state.raisesHand != previous.raisesHand {
            if state.raisesHand {
                return play(previous.hasMuteState ? .voice_chat_hand_on_muted : .voice_chat_hand_on_unmuted)
            }
            return play(.voice_chat_hand_off)
        }
        if previous.hasMuteState != state.hasMuteState || previous.isMuted != state.isMuted {
            return play(state.isMuted ? .voice_chat_mute : .voice_chat_unmute)
        }
        return nil
    }

    static func changePlayback(_ animation: GroupCallAnimatedSticker, current: GroupCallAnimatedSticker?, currentFrame: Int32?) -> (policy: LottiePlayPolicy, crossfades: Bool) {
        let crossfades = raiseHands.contains(where: { $0.rawValue == current?.rawValue })
        var fromFrame: Int32 = 1
        if current?.rawValue == animation.rawValue {
            fromFrame = currentFrame ?? 1
        }
        return (.toEnd(from: fromFrame), crossfades)
    }

    static func raiseHand(current: GroupCallAnimatedSticker?, currentFrame: Int32?, nextIndex: () -> Int, nextPercent: () -> Int) -> (animation: GroupCallAnimatedSticker, startFrame: Int32) {
        if let current {
            return (current, currentFrame ?? 1)
        }
        var index = nextIndex()
        while index == 5 || index == 4 {
            if nextPercent() == 1 {
                break
            }
            index = nextIndex()
        }
        return (raiseHands[index], 1)
    }

    private static func play(_ animation: GroupCallAnimatedSticker) -> GroupCallSpeakStep {
        GroupCallSpeakStep(kind: .play, animation: animation)
    }
}

enum GroupCallActionIcon: String {
    case video
    case screen

    func animation(hasVideo: Bool, hasScreencast: Bool) -> GroupCallAnimatedSticker {
        switch self {
        case .video:
            return hasVideo ? .cameraon : .cameraoff
        case .screen:
            return hasScreencast ? .screenon : .screenoff
        }
    }

    static func playback(current: GroupCallAnimatedSticker?, animated: Bool) -> LottiePlayPolicy {
        current != nil && animated ? .toEnd(from: 1) : .toEnd(from: .max)
    }
}
