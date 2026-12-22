import LoomCore
import Foundation
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaResources
struct PreviewAttachmentRow: Encodable {
    let id: String
    let key: String
    let height: CGFloat?
    let album: Bool
    let canHaveCaption: Bool
    let attachment: MediaPreviewRowItem.Facts?
}
protocol PreviewSenderItem: AnyObject {}
final class MediaPreviewRowItem: PreviewSenderItem {
    let media: Media
    private let context: any AccountContextProtocol
    private let initialSize: CGSize
    private let parameters: (any PreviewSenderMediaParametersHost)?
    let edit: () -> Void
    let paint: () -> Void
    let delete: (() -> Void)?
    let renderingPreview: LoomPixelImage?
    let previewName: String?
    private let maxSingleHeight: CGFloat?
    init(_ initialSize: NSSize, media: Media, context: any AccountContextProtocol, isSpoiler: Bool, payAmount: Int64?, renderingPreview: LoomPixelImage? = nil, maxSingleHeight: CGFloat? = nil, edit: @escaping () -> Void = {}, paint: @escaping () -> Void = {}, delete: (() -> Void)? = nil) {
        self.renderingPreview = renderingPreview
        previewName = renderingPreview.map { _ in "previewRendering:" + UUID().uuidString }
        self.maxSingleHeight = maxSingleHeight
        self.edit = edit
        self.paint = paint
        self.delete = delete
        self.media = media
        self.context = context
        self.parameters = PreviewSenderChatHooks.shared.makeMediaParameters(media, isSpoiler, payAmount)
        self.initialSize = initialSize
    }
    struct Facts: Encodable {
        let kind: String
        let width: CGFloat, pixelWidth: Int32?, pixelHeight: Int32?
        let maxHeight: CGFloat?
        let interactive: Bool
        let probablySticker: Bool
        let sticker: Bool
        let image: Bool
        let video: Bool
        let videoFile: Bool
        let voice: Bool
        let music: Bool
        let fileName: String?, documentBytes: Int64?
        let preview: String?
        let deletable: Bool
    }

    var facts: Facts {
        let file = media as? TelegramMediaFile
        let dimensions = (media as? TelegramMediaImage).flatMap { largestImageRepresentation($0.representations)?.dimensions } ?? file?.dimensions
        return Facts(kind: PreviewSenderChatHooks.shared.mediaContentIdentifier(media), width: initialSize.width, pixelWidth: dimensions?.width, pixelHeight: dimensions?.height, maxHeight: maxSingleHeight, interactive: media.isInteractiveMedia,
                     probablySticker: media.probablySticker, sticker: file?.isSticker == true || file?.isAnimatedSticker == true,
                     image: media is TelegramMediaImage, video: canEditPreviewVideo(media), videoFile: file?.isVideo == true,
                     voice: file?.isVoice == true, music: file?.isMusic == true, fileName: file?.fileName, documentBytes: file.flatMap { $0.previewRepresentations.isEmpty ? nil : $0.size ?? $0.resource.size ?? 0 }, preview: previewName, deletable: delete != nil)
    }

    func makeContent() -> (any PreviewSenderMediaContentViewHost)? {
        PreviewSenderChatHooks.shared.makeMediaContentView(media, context)
    }

    func update(_ content: any PreviewSenderMediaContentViewHost, size: CGSize, thumbnail: Bool = false) {
        if thumbnail, let file = media as? TelegramMediaFile, !file.previewRepresentations.isEmpty {
            let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: file.partialReference, flags: [])
            content.update(with: image, size: size, parameters: nil)
        } else {
            content.update(with: media, size: size, parameters: parameters)
        }
    }
}

func canEditPreviewVideo(_ media: Media) -> Bool {
    guard let file = media as? TelegramMediaFile, file.isVideo, !file.isInstantVideo else { return false }
    return file.resource is LocalFileVideoMediaResource
}
