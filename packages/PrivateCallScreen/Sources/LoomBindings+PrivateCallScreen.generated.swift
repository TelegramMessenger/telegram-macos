import LoomCore
import LoomTelegram

extension LoomBind {
    var peerCall: PeerCallLibrary { PeerCallLibrary(libraries: libraries) }

    struct PeerCallLibrary {
        let libraries: LoomLibraries

        func mute(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("peerCall.mute", body) }
        func screencast(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("peerCall.screencast", body) }
        func accept(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("peerCall.accept", body) }
        func redial(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("peerCall.redial", body) }
        func end(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("peerCall.end", body) }
        func camera(_ body: @escaping (_ on: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("peerCall.camera", body) }
        func invite(_ body: @escaping (_ title: String, _ call: LoomCall) -> Void) { libraries.bindAction("peerCall.invite", body) }
        func settings(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("peerCall.settings", body) }
        func cameraSettings(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("peerCall.cameraSettings", body) }
    }
}
