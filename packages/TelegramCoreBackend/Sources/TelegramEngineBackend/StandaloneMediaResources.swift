import SwiftSignalKit
import TelegramCore

public extension TelegramEngine.Resources {
    func completeData(_ resource: EngineMediaResource, synchronous: Bool = false) -> Signal<EngineMediaResource.ResourceData, NoError> {
        data(resource: resource, attemptSynchronously: synchronous) |> filter { $0.isComplete } |> take(1)
    }

    func fetchStandalone(_ resource: EngineMediaResource, content: MediaResourceUserContentType = .other, stats: MediaResourceStatsCategory = .generic) -> Signal<EngineFetchResourceSourceType, EngineFetchResourceError> {
        fetch(reference: .standalone(resource: resource._asResource()), userLocation: .other, userContentType: content, statsCategory: stats)
    }
}
