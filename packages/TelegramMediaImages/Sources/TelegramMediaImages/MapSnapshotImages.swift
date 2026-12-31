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

func chatMapSnapshotData(account: Account, resource: MapSnapshotMediaResource) -> Signal<Data?, NoError> {
    return Signal<Data?, NoError> { subscriber in
        let dataDisposable = TelegramEngine(account: account).resources.cachedRepresentation(resource: EngineMediaResource(resource), representation: MapSnapshotMediaResourceRepresentation(), complete: true).start(next: { next in
            if next.availableSize != 0 {
                subscriber.putNext(next.availableSize == 0 ? nil : next.read())
            }
        }, error: subscriber.putError, completed: subscriber.putCompletion)
        
        return ActionDisposable {
            dataDisposable.dispose()
        }
    }
}

public func chatMapSnapshotImage(account: Account, resource: MapSnapshotMediaResource) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMapSnapshotData(account: account, resource: resource)
    
    return signal |> map { data in
        return ImageDataTransformation(data: ImageRenderData(nil, data, data != nil), execute: { arguments, data in
            return drawChatMapSnapshotImage(arguments: arguments, data: data)
        })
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
