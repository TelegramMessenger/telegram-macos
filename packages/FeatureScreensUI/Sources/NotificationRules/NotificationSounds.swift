import Postbox
import SwiftSignalKit
import TelegramCore

public func notificationSoundPaths<S: Sequence>(_ sounds: S, screenLocked: Bool, deviceTone: PeerMessageSound, story: Bool,
                                         load: (PeerMessageSound) -> Signal<String?, NoError>) -> Signal<[(PeerMessageSound, String?)], NoError> where S.Element == PeerMessageSound {
    guard #available(macOS 10.14, *), !screenLocked, deviceTone != .none else { return .single([]) }
    var distinct: [PeerMessageSound] = []
    for sound in sounds where !distinct.contains(sound) { distinct.append(sound) }
    lazy var fallback: Signal<String?, NoError> = {
        let path = load(deviceTone)
        guard story else { return path }
        return path |> timeout(3.0, queue: Queue.concurrentDefaultQueue(), alternate: .single("default"))
    }()
    func path(_ sound: PeerMessageSound) -> Signal<String?, NoError> {
        switch sound {
        case .none: return .single(nil)
        case .default: return fallback
        default: return load(sound) |> timeout(3.0, queue: Queue.concurrentDefaultQueue(), alternate: fallback)
        }
    }
    if distinct.count == 1 {
        let sound = distinct[0]
        return path(sound) |> map { [(sound, $0)] }
    }
    return combineLatest(distinct.map { sound in path(sound) |> map { (sound, $0) } })
}
