import PlatformServices

enum GroupCallCamera {
    static func withoutPicker(saved: String?, chosen: String?, among inputs: [PlatformCaptureInput]) -> PlatformCaptureInput? {
        let cameras = inputs.filter { $0.isConnected && !$0.isSuspended && $0.capturesVideo }
        return cameras.first { $0.uniqueID == saved } ?? cameras.first { $0.uniqueID == chosen } ?? cameras.first
    }
}

enum GroupCallSharingStep {
    case mute
    case share
    case unmute

    static func steps(wantsToSpeak: Bool, isMuted: Bool) -> [GroupCallSharingStep] {
        switch (wantsToSpeak, isMuted) {
        case (false, false): [.mute, .share]
        case (true, true): [.share, .unmute]
        case (true, false), (false, true): [.share]
        }
    }
}

enum GroupCallMicrophoneUse {
    case none
    case whileKeyIsHeld
    case untilMuted

    var needsAccess: Bool { self != .none }

    func starts(whenAnswered isGranted: Bool) -> Bool { isGranted && self == .untilMuted }
}
