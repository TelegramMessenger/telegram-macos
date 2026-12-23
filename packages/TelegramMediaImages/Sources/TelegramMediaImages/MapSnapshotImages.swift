import ImageDecodeXPC
import Foundation
import SwiftSignalKit
import TelegramCore
import LoomUI
import RangeSet
import FoundationUtils
import TelegramMediaResources
import TelegramUtils
import TelegramTheme

func chatMapSnapshotData(account: Account, resource: MapSnapshotMediaResource) -> Signal<Data?, NoError> {
    return Signal<Data?, NoError> { subscriber in
        let dataDisposable = account.postbox.mediaBox.cachedResourceRepresentation(resource, representation: MapSnapshotMediaResourceRepresentation(), complete: true).start(next: { next in
            if next.size != 0 {
                subscriber.putNext(next.size == 0 ? nil : next.read())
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

func drawChatMapSnapshotImage(arguments: TransformImageArguments, data: ImageRenderData) -> CGContext? {
    arguments.bitmap(scale: arguments.scale) { context in
        guard let bytes = data.fullSizeData else { return }
        context.setBlendMode(.copy)
        if let image = decodeFullMediaImage(bytes) {
            if arguments.underfills { context.fill(arguments.drawingRect) }
            context.interpolationQuality = .medium
            context.draw(image, in: arguments.centered(snappedToBoundingSize(image.size.aspectFilled(arguments.boundingSize), arguments), scale: System.backingScale))
        } else {
            if case let .color(color)? = arguments.emptyColor { context.setFillColor(color) } else { context.setFillColor(.white) }
            context.fill(arguments.drawingRect)
        }
    }
}
