import LoomCore

struct PeerId {
    var value: Int64

    func toInt64() -> Int64 { value }
}

struct Peer {
    struct GroupAccess {
        var isCreator = false
    }

    var id = PeerId(value: 10)
    var displayTitle = "Alice"
    var isChannel = false
    var isGigagroup = false
    var isSupergroup = false
    var isGroup = false
    var groupAccess = GroupAccess()
    var compactDisplayTitle: String { displayTitle }
    var isScam: Bool { false }
    var isFake: Bool { false }
    var isVerified: Bool { false }
    var verificationIconFileId: Int64? { nil }

    func _asPeer() -> Peer { self }
}

enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "peer:\(id.toInt64())" }
}

struct FoundPeer {
    var peer: Peer
    var subscribers: Int32? = nil
}

struct GroupCallUIState {
    enum ParticipantMuteState {
        case muted
        case unmuted
    }

    struct Messages {
        var isEnabled = false
        var canChange = true
    }

    struct Call {
        var title: String? = nil
        var canManageCall = true
        var isStream = false
        var scheduleTimestamp: Int32? = nil
        var recordingStartTimestamp: Int32? = nil
        var defaultParticipantMuteState: ParticipantMuteState? = .unmuted
        var messagesEnabled: Messages? = Messages()
    }

    enum VideoMode {
        case list
    }

    var state = Call()
    var peer: Peer? = Peer(isGroup: true)
    var videoCount = 0

    func videoActive(_ mode: VideoMode) -> [Int] { Array(0..<videoCount) }
}

enum VoiceChatInputMode {
    case none
    case always
    case pushToTalk
}

struct VoiceCallSettings {
    struct Shortcut {
        var string: String
    }

    var mode: VoiceChatInputMode = .none
    var pushToTalk: Shortcut? = nil
    var noiseSuppression = true
}

struct GroupCallStreamCredentials {
    var url = "rtmps://example.test/live"
    var streamKey = "sample-key-1234"
}

struct CaptionsState {
    var isEnabled: Bool
}
