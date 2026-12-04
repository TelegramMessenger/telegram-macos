import AppKit

final class CallVideoView {
    struct Metrics {
        let displayResolution: CGSize
    }

    let videoMetrics: Metrics?

    init(_ resolution: CGSize?) {
        videoMetrics = resolution.map(Metrics.init)
    }
}

enum PeerCallActionType { case end, redial, accept, mute, screencast, video }

struct PeerCallAction {
    let stableId: PeerCallActionType
    var text: String?
    var active = false
    var activeImage: Bool?
    var interactive = true
    var enabled = true
    var loading = false
    var attract = false
    var action: () -> Void = {}
}

struct PeerId {
    let value: Int64
    func toInt64() -> Int64 { value }
}

struct EnginePeer {
    let id: PeerId
    func _asPeer() -> Self { self }
}

protocol PeerCallParticipantAvatars {
    func update(_ peers: [EnginePeer])
    func imageName(_ id: PeerId, clipped: Bool) -> String
}

struct PeerCallState {
    enum Status { case text(String, Int32?), timer(Double, Int32?) }
    enum KeyState { case concealed, revealed }
    struct External {
        enum Audio { case active, muted }
        var participants: [EnginePeer] = []
        var conferenceReference: Int?
        var supportsConferenceCalls = true
        var isMuted = false
        var remoteAudioState = Audio.active
    }

    var status = Status.text("", nil)
    var actions: [PeerCallAction] = []
    var title: String?
    var compactTitle = ""
    var isActive = false
    var statusTooltip: String?
    var secretKey: String?
    var secretKeyViewState = KeyState.concealed
    var externalState = External()
}

struct FixtureColor { let hexString: String }
struct PeerCallSurfaceAppearance {
    var metal = false
    var colors = [FixtureColor(hexString: "#568fd6"), FixtureColor(hexString: "#626ed5")]
    var avatar = ""
}
enum darkPalette { static let grayIcon = FixtureColor(hexString: "#757676") }
enum System { static let backingScale: CGFloat = 2 }

extension CGFloat {
    static let text: CGFloat = 13
    static let header: CGFloat = 15
}

extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size) }
    static func medium(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
    static func roundTimer(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size) }
}

extension NSAttributedString {
    static func initialize(string: String, color: NSColor = .white, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}
