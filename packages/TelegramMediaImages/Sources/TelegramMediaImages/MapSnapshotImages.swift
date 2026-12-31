import ImageDecodeXPC
import Foundation
import SwiftSignalKit
import TelegramCore
import LoomApp; import LoomCore; import LoomUI
import RangeSet
import FoundationUtils
import TelegramMediaResources
import TelegramUtils
import TelegramTheme

public func chatMapSnapshotImage(account: Account, resource: MapSnapshotMediaResource) -> Signal<ImageDataTransformation, NoError> {
    Signal { subscriber in
        TelegramEngine(account: account).resources.cachedRepresentation(resource: EngineMediaResource(resource), representation: MapSnapshotMediaResourceRepresentation(), complete: true).start(next: { next in
            guard next.availableSize != 0 else { return }
            let data = next.read()
            subscriber.putNext(ImageDataTransformation(data: ImageRenderData(nil, data, data != nil), execute: { arguments, data in
                drawChatMapSnapshotImage(arguments: arguments, data: data)
            }))
        }, error: subscriber.putError, completed: subscriber.putCompletion)
    }
}

func drawChatMapSnapshotImage(arguments: TransformImageArguments, data: ImageRenderData) -> LoomPicture? {
    arguments.picture(scale: arguments.scale) { drawing in
        guard let bytes = data.fullSizeData else { return }
        if let image = decodeFullMediaImage(bytes) {
            if arguments.underfills { drawing.fill(arguments.drawingRect, blend: .copy) }
            drawing.draw(image, in: arguments.centered(snappedToBoundingSize(image.size.aspectFilled(arguments.boundingSize), arguments), scale: System.backingScale), quality: .medium, blend: .copy)
        } else {
            var fill = LoomColor.white
            if case let .color(color)? = arguments.emptyColor { fill = color }
            drawing.fill(arguments.drawingRect, fill, blend: .copy)
        }
    }
}
