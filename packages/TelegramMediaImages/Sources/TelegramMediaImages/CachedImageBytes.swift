import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramUtils

public func cachedImageBytes(_ representations: [TelegramMediaImageRepresentation], inlineThumbnail: Data?, limit: Int64 = 8 * 1024 * 1024,
                             resourceData: (EngineRawMediaResource) -> Signal<EngineRawMediaResourceData, NoError>) -> Signal<Data?, NoError> {
    let smallestFirst = representations.sorted {
        Int64($0.dimensions.width) * Int64($0.dimensions.height) < Int64($1.dimensions.width) * Int64($1.dimensions.height)
    }
    return combineLatest(smallestFirst.map { resourceData($0.resource) |> take(1) })
        |> map { cached in
            cached.lazy.compactMap { data -> Data? in
                guard data.complete, (1...limit).contains(data.size), let reader = data.reader(),
                      (1...limit).contains(reader.contentSize) else { return nil }
                return reader.readAll()
            }.first ?? inlineThumbnail.flatMap(decodeTinyThumbnail)
        }
}
