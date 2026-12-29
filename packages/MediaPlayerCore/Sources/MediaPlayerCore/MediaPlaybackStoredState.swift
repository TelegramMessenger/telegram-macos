import TelegramCore
import SwiftSignalKit

public final class MediaPlaybackStoredState: Codable {
    public let timestamp: Double
    
    public init(timestamp: Double) {
        self.timestamp = timestamp
    }
}

public func updateMediaPlaybackStoredStateInteractively(engine: TelegramEngine, messageId: EngineMessage.Id, state: MediaPlaybackStoredState?) -> Signal<Never, NoError> {
    return engine.messages.updateLocallyDerivedData(messageId: messageId, update: { data in
        var data = data
        if let state, let entry = EngineCodableEntry(state) {
            data["mps"] = entry
        } else {
            data.removeValue(forKey: "mps")
        }
        return data
    })
}
