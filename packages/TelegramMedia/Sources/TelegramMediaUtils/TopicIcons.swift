import TelegramMediaImages
import Foundation
import SwiftSignalKit
import LoomUI
import PlatformServices
import LoomCore
import FoundationUtils
import Colors
import TelegramMediaResources
import TelegramTheme

public func makeTopicIcon(_ title: String, _ color: Int32) -> Signal<ImageDataTransformation, NoError> {
    topicIcon(scale: System.backingScale, complete: false) { arguments in
        let side = min(arguments.boundingSize.width, arguments.boundingSize.height)
        let state: [String: Value] = ["title": .string(title), "color": .int(Int(UInt32(bitPattern: color))), "side": .double(side)]
        let image = TelegramThemeInk.topicIcon.renderIfPossible(state: state, theme: .light) { $0.renderedImage(scale: System.backingScale, colorSpace: deviceColorSpace) }
        return (CGSize(width: side, height: side), CGRect(x: 0, y: 0, width: side, height: side), image)
    }
}

private let generalTopicIconLock = NSLock()

public func makeGeneralTopicIcon(_ resource: LocalBundleResource, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    topicIcon(scale: scale, complete: true) { arguments in
        let bounds = arguments.drawingRect
        let size = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
        let frame = CGRect(origin: CGPoint(x: bounds.minX + floorToScreenPixels(scale, (bounds.width - size.width) / 2),
                                           y: bounds.minY + floorToScreenPixels(scale, (bounds.height - size.height) / 2)), size: size)
        generalTopicIconLock.lock()
        defer { generalTopicIconLock.unlock() }
        let image = TelegramVectorIcons.named(resource.name).map { $0.precomposed(resource.color?.cgColor, scale: scale, zoom: size.width / max(1, $0.size.width)) }
        return (arguments.drawingSize, frame, image)
    }
}

private func topicIcon(scale: CGFloat, complete: Bool, _ make: @escaping (TransformImageArguments) -> (size: CGSize, frame: CGRect, image: LoomPixelImage?)) -> Signal<ImageDataTransformation, NoError> {
    .single(ImageDataTransformation(data: .init(nil, nil, complete), execute: { arguments, _ in
        let icon = make(arguments)
        var drawing = LoomPictureDrawing(size: icon.size, scale: scale.isZero ? System.backingScale : scale)
        if let image = icon.image { drawing.draw(image, in: icon.frame) }
        return drawing.render()
    })) |> runOn(.concurrentBackgroundQueue())
}
