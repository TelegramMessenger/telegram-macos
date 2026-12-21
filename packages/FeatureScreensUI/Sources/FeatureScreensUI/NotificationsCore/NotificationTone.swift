import ApiCredentials
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources

func getNotificationToneFile(account: Account, sound: PeerMessageSound) -> Signal<String?, NoError> {
    let engine = TelegramEngine(account: account)
    return engine.peers.notificationSoundList() |> take(1) |> mapToSignal { list in
        return fileNameForNotificationSound(postbox: account.postbox, sound: sound, defaultSound: nil, list: list?.sounds) |> map { resource in
            if let resource { return notificationToneFilePath(resourceStoragePath(account.postbox, resource)) ?? "default" } else { return "default" }
        }
    }
}

private func notificationToneFilePath(_ path: String) -> String? {
    if !MediaBoxContent.isProtected(path: path) { return path }
    guard let container = ApiEnvironment.containerURL else { return nil }
    let directory = container.appendingPathComponent("notification-sounds", isDirectory: true).path
    let destination = (directory as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    if FileManager.default.fileExists(atPath: destination) { return destination }
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
    if (try? MediaBoxContent.copyItem(atPath: path, toPath: destination)) != nil { return destination }
    return nil
}

func notificationSoundPaths<S: Sequence>(_ sounds: S, screenLocked: Bool, deviceTone: PeerMessageSound, story: Bool,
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
