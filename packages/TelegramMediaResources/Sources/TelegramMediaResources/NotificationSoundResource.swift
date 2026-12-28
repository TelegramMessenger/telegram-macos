import Foundation
import SwiftSignalKit
import TelegramCore

func bundledSoundResource(name: String?, type: String) -> TelegramMediaResource? {
    if let name = name, let filePath = Bundle.main.path(forResource: name, ofType: type) {
        let id = Int64.random(in: Int64.min ... Int64.max)
        return LocalFileReferenceMediaResource(localFilePath: filePath, randomId: id)
    }
    return nil
}

public func resolveBundledNotificationSound(_ sound: PeerMessageSound, savedSounds: [NotificationSoundList.NotificationSound]?) -> PeerMessageSound {
    guard case let .cloud(fileId) = sound,
          let (id, category) = getCloudLegacySound(id: fileId),
          savedSounds?.contains(where: { $0.file.fileId.id == fileId }) != true else {
        return sound
    }
    switch category {
    case .modern where (0 ..< 12).contains(id):
        return .bundledModern(id: id)
    case .classic where (0 ..< 8).contains(id):
        return .bundledClassic(id: id)
    default:
        return sound
    }
}

public func fileNameForNotificationSound(engine: TelegramEngine, sound: PeerMessageSound, list: [NotificationSoundList.NotificationSound]? = nil) -> Signal<TelegramMediaResource?, NoError> {
    switch resolveBundledNotificationSound(sound, savedSounds: list) {
    case .none:
        return .single(nil)
    case .`default`:
        return .single(LocalFileReferenceMediaResource(localFilePath: "default", randomId: Int64.random(in: Int64.min ... Int64.max)))
    case let .bundledModern(id):
        return .single(bundledSoundResource(name: "\(id + 100)", type: "m4a"))
    case let .bundledClassic(id):
        return .single(bundledSoundResource(name: "\(id + 2)", type: "m4a"))
    case let .cloud(fileId):
        if let list = list {
            if let file = list.first(where: { $0.file.fileId.id == fileId})?.file {
                _ = engine.resources.fetch(reference: .standalone(resource: file.resource), userLocation: .other, userContentType: .other, ranges: nil, statsCategory: .audio, reportResultStatus: true).start()
                return engine.resources.data(resource: EngineMediaResource(file.resource)) |> filter { $0.isComplete } |> take(1) |> map { _ in
                    return file.resource
                }
            }
        }
        return .single(nil)
    }
}
