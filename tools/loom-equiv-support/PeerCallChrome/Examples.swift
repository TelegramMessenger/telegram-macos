import Foundation
import LoomCore
import LoomTelegram
@testable import PeerCallChromeFixture

func peerCallChromeExamples() -> [ScreenExample] {
    func example(_ name: String, _ state: PeerCallState, elapsed: Int = 0, hide: Bool = false,
                 large: PeerCallVideoLoomLibrary.Video? = nil, small: PeerCallVideoLoomLibrary.Video? = nil,
                 corner: String = "bottomRight", duration: Double = 0) -> ScreenExample {
        ScreenExample(name: name, functions: [
            "peerCallChrome.elapsed": .double(Double(elapsed)), "peerCallChrome.captions": "",
            "peerCallChrome.captionLayout": .null,
            "peerCallChrome.participantTextSize": .record(["width": 77, "height": 16]),
        ], presentationFunctions: ["peerCallChrome.duration", "peerCallChrome.secretKeyInfo"], makeLibrary: { observations in
            let libraries = LoomLibraries([LoomTelegramLibraries.peerCallChrome, LoomTelegramLibraries.peerCallVideo])
            PeerCallChromeLoomLibrary.installFormatting(libraries)
            let size = CGSize(width: 720, height: 560)
            var actions: [String: () -> Void] = [:]
            var starts: [String: Double] = [:]
            var record = PeerCallChromeLoomLibrary.record(state, size: size, hideOutside: hide,
                largeVideo: large != nil, keyAnimationDuration: 0, appearance: .init(), actions: &actions, attractionStarts: &starts, updateTime: 20)
            record["settingsWidth"] = 20
            record["settingsHeight"] = 20
            record["inviteWidth"] = 20
            record["inviteHeight"] = 20
            record["microWidth"] = 24
            record["microHeight"] = 24
            libraries.implementSource("peerCallChrome.state") { _, _, update in
                update(.record(record))
                return {}
            }
            libraries.implementAction("peerCallChrome.action") { args, _ in
                if let id = args.first?.asString, actions[id] != nil { observations.effect("button", args) }
            }
            let video = PeerCallVideoLoomLibrary()
            observations.finish = { withExtendedLifetime(video) {} }
            video.onSwap = { [weak observations] incoming in observations?.effect("videoSwap", [.bool(incoming)]) }
            video.install(into: libraries)
            video.update(size: size, duration: duration, corner: corner, large: large, small: small, force: false)
            return libraries
        })
    }
    func video(_ resolution: CGSize?, incoming: Bool = false) -> PeerCallVideoLoomLibrary.Video {
        .init(view: CallVideoView(resolution), isIncoming: incoming)
    }
    var ringing = PeerCallState()
    ringing.title = FixtureDomain.strings[2]
    ringing.status = .text("Ringing", nil)
    ringing.actions = [.init(stableId: .end, text: "End"), .init(stableId: .accept, text: "Accept", attract: true)]
    var active = PeerCallState()
    active.title = FixtureDomain.strings[3]
    active.compactTitle = FixtureDomain.strings[3]
    active.isActive = true
    active.secretKey = "🔑"
    active.externalState.isMuted = true
    active.externalState.remoteAudioState = .muted
    active.actions = [.init(stableId: .mute, text: "", active: true, activeImage: true)]
    active.status = .timer(10000 - 65.25, nil)
    active.externalState.participants = [.init(id: .init(value: 9))]
    var conference = active
    conference.status = .timer(6400, -1)
    conference.compactTitle = FixtureDomain.strings[3] + "**A****B**C**"
    conference.secretKeyViewState = .revealed
    conference.externalState.conferenceReference = 1
    conference.externalState.participants += [1, 2, 3, 4].map { .init(id: .init(value: $0)) }
    conference.actions += [
        .init(stableId: .video, text: FixtureDomain.strings[3], active: true),
        .init(stableId: .screencast, text: nil, active: true, activeImage: true, interactive: false),
        .init(stableId: .redial, text: "Redial", enabled: false),
        .init(stableId: .end, text: "End", loading: true),
    ]
    var unknown = active
    unknown.secretKey = ""
    unknown.secretKeyViewState = .revealed
    unknown.status = .timer(10001, 9)
    unknown.externalState.supportsConferenceCalls = false
    let landscape = video(CGSize(width: 1280, height: 720), incoming: true)
    let portrait = video(CGSize(width: 720, height: 1280))
    return [
        ScreenExample(name: "awaiting-state", functions: [
            "peerCallChrome.elapsed": 0, "peerCallChrome.captions": "", "peerCallChrome.captionLayout": .null,
        ], makeLibrary: { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.peerCallChrome, LoomTelegramLibraries.peerCallVideo])
            for source in ["peerCallChrome.state", "peerCallVideo.state"] {
                libraries.implementSource(source) { _, _, _ in {} }
            }
            return libraries
        }),
        example("empty", .init()), example("ringing", ringing), example("one", active, elapsed: 65),
        example("conference", conference, elapsed: 3600, large: landscape, small: portrait),
        example("hidden", conference, elapsed: 3599, hide: true, large: portrait, small: landscape, corner: "topLeft", duration: 0.35),
        example("unknown", unknown, elapsed: 0),
        example("full-window-only", active, large: landscape),
        example("small-only-unknown-resolution", active, small: video(nil), corner: "bottomLeft"),
        example("zero-resolution", ringing, large: portrait, small: video(.zero), corner: "topRight"),
        example("square-preview", active, large: landscape, small: video(CGSize(width: 640, height: 640))),
        example("fractional-resolution-unknown-corner", active, large: landscape, small: video(CGSize(width: 0.75, height: 0.5)), corner: "unknown"),
    ]
}
