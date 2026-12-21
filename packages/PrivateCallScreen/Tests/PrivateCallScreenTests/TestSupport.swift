import Foundation
import InputDataUI
import XCTest
import TelegramCore
import Postbox
import Localization
import LoomCore
import LoomUI
@testable import CallVideoLayer
@testable import PrivateCallScreen

class PeerCallTestCase: XCTestCase {
    let environment = LoomUIEnvironment {
        var context = LoomUIContext(theme: .light, localize: _NSLocalizedString)
        let libraries = LoomLibraries([LoomLibrary(name: "ui", summary: "", functions: [LoomFunction("publish", ["value"], kind: .action, summary: "")])])
        libraries.implementAction("ui.publish") { args, call in
            guard let view = call.origin as? LoomView else { return }
            LoomScreenController.owner(of: view)?.onPublish?(args[0])
        }
        context.libraries = context.libraries.merged(with: libraries)
        return context
    }

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }
}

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

let legacyCallColorSets = [
    ["#568FD6", "#626ED5", "#A667D5", "#7664DA"],
    ["#ACBD65", "#459F8D", "#53A4D1", "#3E917A"],
    ["#C0508D", "#F09536", "#CE5081", "#FC7C4C"],
    ["#18222C", "#1D2935", "#22303E", "#263646"],
]

func legacyCallColors(_ stateIndex: Int) -> [String] {
    legacyCallColorSets[max(0, min(legacyCallColorSets.count - 1, stateIndex))]
}

func startedSecondsAgo(_ seconds: Double) -> Double {
    return CFAbsoluteTimeGetCurrent() - seconds
}

let conferenceMessageId = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9)), namespace: Namespaces.Message.Cloud, id: 42)

extension Arguments {
    convenience init(openSettings: @escaping () -> Void, addMembers: @escaping () -> Void) {
        self.init(openSettings: openSettings, addMembers: { _ in addMembers() })
    }
}

extension PeerCallSurface {
    func update(_ state: PeerCallState, arguments: Arguments, faded: Bool = false, duration: Double = 0, videos: [PeerCallVideoFrames.Video] = []) {
        var state = state
        var videos = videos
        if faded {
            state.mouseInside = false
            let view = MetalCallVideo()
            view.videoMetrics = .init(resolution: CGSize(width: 1280, height: 720), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
            videos = [.init(view: view, isIncoming: true)]
        }
        update(PeerCallSurfaceUpdate(state: state, arguments: arguments, size: frame.size, animated: duration > 0, videos: videos))
    }

    func update(duration: Double, incoming: CallVideo? = nil, outgoing: CallVideo? = nil, conference: Bool = false) {
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), conferenceReference: conference ? conferenceMessageId : nil)
        let state = peerCallState(makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me")), applying: external)
        let videos = [(incoming, true), (outgoing, false)].compactMap { view, isIncoming in view.map { PeerCallVideoFrames.Video(view: $0, isIncoming: isIncoming) } }
        update(PeerCallSurfaceUpdate(state: state, arguments: Arguments(openSettings: {}, addMembers: { _ in }), size: frame.size, animated: duration > 0, videos: videos))
    }

    var videosSwapped: Bool { loomView?.runtime.value(of: "videosSwapped")?.isTruthy == true }
    var previewCorner: String? { loomView?.runtime.value(of: "previewCorner")?.asString }
    var keyShown: Bool { loomView?.runtime.value(of: "keyShown")?.isTruthy == true }
}

extension CallVideo {
    var hostedLayer: CALayer? { (self as? LoomHostedLayer)?.layer }

    var owner: NSView? {
        var layer = hostedLayer
        while let current = layer {
            if let view = current.delegate as? NSView { return view }
            layer = current.superlayer
        }
        return nil
    }

    var frame: NSRect {
        guard let hostedLayer, let owner, let root = owner.layer else { return .zero }
        return hostedLayer.convert(hostedLayer.bounds, to: root)
    }

    func paintOrder(in loomView: LoomView) -> Int? {
        loomView.layer?.paintOrder { $0 === hostedLayer }
    }
}

extension CALayer {
    func paintOrder(_ matches: (CALayer) -> Bool) -> Int? {
        var index = 0
        func visit(_ layer: CALayer) -> Int? {
            if matches(layer) { return index }
            index += 1
            for child in layer.sublayers ?? [] { if let found = visit(child) { return found } }
            return nil
        }
        return visit(self)
    }
}

extension PeerCallPresenter {
    func callTarget(at point: NSPoint) -> AnyObject? {
        guard let content = loomSurface?.view else { return nil }
        let location = content.superview.map { content.convert(point, to: $0) } ?? point
        guard let hit = content.hitTest(location) else { return nil }
        if let loomView = loomSurface?.loomView, hit === loomView, loomView.interactiveElement(at: loomView.convert(point, from: content)) == nil {
            return self
        }
        return hit
    }

    var bounds: NSRect {
        frame.size.bounds
    }

    var subviews: [NSView] {
        guard let content = loomSurface?.view, content.window?.contentView === content else { return [] }
        return [content]
    }
}
