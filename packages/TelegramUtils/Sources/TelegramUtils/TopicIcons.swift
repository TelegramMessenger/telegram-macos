import Foundation
import Postbox
import SwiftSignalKit
import LoomUI
import PlatformServices
import LoomCore
import FoundationUtils
import Colors
import TelegramCore
import TelegramMediaResources
import TelegramTheme

public enum TopicIcon {
    private static let colors: [([UInt32], [UInt32])] = [
        ([0x6FB9F0, 0x0261E4], [0x026CB5, 0x064BB7]),
        ([0xFFD67E, 0xFC8601], [0xDA9400, 0xFA5F00]),
        ([0xCB86DB, 0x9338AF], [0x812E98, 0x6F2B87]),
        ([0x8EEE98, 0x02B504], [0x02A01B, 0x009716]),
        ([0xFF93B2, 0xE23264], [0xFC447A, 0xC80C46]),
        ([0xFB6F5F, 0xD72615], [0xDC1908, 0xB61506])
    ]

    public static func file(title: String, iconColor: Int32 = 0, isGeneral: Bool = false) -> TelegramMediaFile {
        isGeneral ? generalFile(color: theme.chatList.badgeMutedBackgroundColor) : letterFile(title: title, iconColor: iconColor).file
    }

    public static func generalFile(color: PlatformColor) -> TelegramMediaFile {
        TelegramMediaFile(fileId: .init(namespace: 0, id: 523134), partialReference: nil, resource: LocalBundleResource(name: "Icon_Topic_General", ext: "", color: color), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
    }

    public static func letterFile(title: String, iconColor: Int32) -> (file: TelegramMediaFile, resourceId: String) {
        let colors = colors.first { $0.0.contains(UInt32(bitPattern: iconColor)) } ?? colors[0]
        let resource = ForumTopicIconResource(title: title.prefix(1), bgColors: colors.0.map { PlatformColor($0) }, strokeColors: colors.1.map { PlatformColor($0) }, iconColor: iconColor)
        let resourceId = resource.id.stringRepresentation
        let id = Int64(resourceId.hashValue)
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/topic", size: nil, attributes: [], alternativeRepresentations: [])
        return (file, resourceId)
    }
}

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
