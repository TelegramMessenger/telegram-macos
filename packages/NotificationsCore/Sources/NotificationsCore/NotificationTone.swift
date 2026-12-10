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
            if let resource = resource {
                return notificationToneFilePath(resourceStoragePath(account.postbox, resource)) ?? "default"
            } else {
                return "default"
            }
        }
    }
}

private func notificationToneFilePath(_ path: String) -> String? {
    if !MediaBoxContent.isProtected(path: path) {
        return path
    }
    guard let container = ApiEnvironment.containerURL else {
        return nil
    }
    let directory = container.appendingPathComponent("notification-sounds", isDirectory: true).path
    let destination = (directory as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    if FileManager.default.fileExists(atPath: destination) {
        return destination
    }
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
    if (try? MediaBoxContent.copyItem(atPath: path, toPath: destination)) != nil {
        return destination
    }
    return nil
}
