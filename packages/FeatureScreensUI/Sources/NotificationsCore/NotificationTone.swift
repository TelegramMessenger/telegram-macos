import ApiCredentials
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources

func getNotificationToneFile(account: Account, sound: PeerMessageSound) -> Signal<String?, NoError> {
    let engine = TelegramEngine(account: account)
    return engine.peers.notificationSoundList() |> take(1) |> mapToSignal { list in
        return fileNameForNotificationSound(engine: engine, sound: sound, list: list?.sounds) |> map { resource in
            resource.flatMap { notificationToneFilePath(($0 as? LocalFileReferenceMediaResource)?.localFilePath ?? engine.resources.resourceStoragePath(resource: EngineMediaResource($0))) } ?? "default"
        }
    }
}

func notificationToneFilePath(_ path: String, container: @autoclosure () -> URL? = ApiEnvironment.containerURL) -> String? {
    if !EngineMediaBoxContent.isProtected(path: path) { return path }
    guard let destination = container()?.appendingPathComponent("notification-sounds", isDirectory: true).appendingPathComponent((path as NSString).lastPathComponent) else { return nil }
    if FileManager.default.fileExists(atPath: destination.path) { return destination.path }
    try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
    return (try? EngineMediaBoxContent.copyItem(atPath: path, toPath: destination.path)) != nil ? destination.path : nil
}
