import LoomCore
import LoomTelegram

extension LoomBind {
    var audioPlayer: AudioPlayerLibrary { AudioPlayerLibrary(libraries: libraries) }

    struct AudioPlayerLibrary {
        let libraries: LoomLibraries

        func playback(_ body: @escaping (_ emit: LoomEmit) -> () -> Void) { libraries.bindSource("audioPlayer.playback", body) }
        func host(_ body: @escaping (_ emit: LoomEmit) -> () -> Void) { libraries.bindSource("audioPlayer.host", body) }
        func play(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.play", body) }
        func previous(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.previous", body) }
        func next(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.next", body) }
        func seek(_ body: @escaping (_ progress: Double, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.seek", body) }
        func setRate(_ body: @escaping (_ rate: Double, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.setRate", body) }
        func boost(_ body: @escaping (_ rate: Double?, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.boost", body) }
        func setVolume(_ body: @escaping (_ volume: Double, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.setVolume", body) }
        func setOrder(_ body: @escaping (_ order: String, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.setOrder", body) }
        func cycleRepeat(_ body: @escaping (_ oneFirst: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.cycleRepeat", body) }
        func close(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.close", body) }
        func end(_ body: @escaping (_ animated: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.end", body) }
        func openMessage(_ body: @escaping (_ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.openMessage", body) }
        func present(_ body: @escaping (_ screen: String, _ anchor: String?, _ state: LoomRecord, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.present", body) }
        func dismiss(_ body: @escaping (_ anchor: String, _ animated: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.dismiss", body) }
        func sync(_ body: @escaping (_ anchor: String, _ value: Double, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.sync", body) }
        func setHeight(_ body: @escaping (_ height: Double, _ realHeight: Double, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.setHeight", body) }
        func holdWindow(_ body: @escaping (_ held: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("audioPlayer.holdWindow", body) }
    }
}
