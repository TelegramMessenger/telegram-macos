import Foundation
import LoomUI
import LoomTelegram
import TelegramCore
import InputDataUI
import LoomCore

public struct PeerCallCaption: Equatable, LoomEncodableRecord {
    public let id: Int64
    public let speaker: UInt32
    public let name: String
    public let text: String

    public init(id: Int64, speaker: UInt32, name: String, text: String) {
        self.id = id
        self.speaker = speaker
        self.name = name
        self.text = text
    }
}

enum PeerCallCommand {
    case end, redial, accept, mute, screencast
}

final class PeerCallChrome {
    private var arguments: Arguments?
    weak var screen: LoomScreenController?
    private var captions: [PeerCallCaption] = []
    private var snapshot: Value?

    func bindings() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.library("peerCall")])
        libraries.bind.peerCall.mute { [weak self] _ in self?.arguments?.performAction(.mute) }
        libraries.bind.peerCall.screencast { [weak self] _ in self?.arguments?.performAction(.screencast) }
        libraries.bind.peerCall.accept { [weak self] _ in self?.arguments?.performAction(.accept) }
        libraries.bind.peerCall.redial { [weak self] _ in self?.arguments?.performAction(.redial) }
        libraries.bind.peerCall.end { [weak self] _ in self?.arguments?.performAction(.end) }
        libraries.bind.peerCall.camera { [weak self] on, _ in self?.arguments?.setCamera(on) }
        libraries.bind.peerCall.invite { [weak self] title, _ in self?.arguments?.addMembers(title) }
        libraries.bind.peerCall.settings { [weak self] _ in self?.arguments?.openSettings() }
        libraries.bind.peerCall.cameraSettings { [weak self] _ in self?.arguments?.openCameraSettings() }
        return libraries
    }

    func setCaptions(_ lines: [PeerCallCaption]) {
        guard captions != lines else { return }
        captions = lines
        screen?.set("captions", lines.loomValue)
    }

    func update(_ state: PeerCallState, arguments: Arguments, size: CGSize, animated: Bool, appearance: PeerCallSurfaceAppearance, videos: [CallVideoRecord] = []) {
        self.arguments = arguments
        let next = CallFacts(state, size: size, scale: System.backingScale, animated: animated, appearance: appearance, videos: videos).loomValue
        guard snapshot != next else { return }
        snapshot = next
        screen?.handle("callChanged", [next])
    }
}
