import ChatCore
import LoomCore
import Foundation
import Postbox
import PreviewSenderRules
import TelegramContext
import TelegramCore
import TelegramMediaResources
protocol PreviewSenderItem: AnyObject {}
final class MediaPreviewRowItem: PreviewSenderItem {
    let media: Media
    private let context: any AccountContextProtocol
    private let initialSize: CGSize
    private let parameters: ChatMediaLayoutParameters
    let edit: () -> Void
    let paint: () -> Void
    let delete: (() -> Void)?
    let renderingPreview: LoomPixelImage?
    let previewName: String?
    private let maxSingleHeight: CGFloat?
    init(_ initialSize: CGSize, media: Media, context: any AccountContextProtocol, isSpoiler: Bool, payAmount: Int64?, renderingPreview: LoomPixelImage? = nil, maxSingleHeight: CGFloat? = nil, edit: @escaping () -> Void = {}, paint: @escaping () -> Void = {}, delete: (() -> Void)? = nil) {
        self.renderingPreview = renderingPreview
        previewName = renderingPreview.map { _ in "previewRendering:" + UUID().uuidString }
        self.maxSingleHeight = maxSingleHeight
        self.edit = edit
        self.paint = paint
        self.delete = delete
        self.media = media
        self.context = context
        parameters = ChatMediaLayoutParameters(presentation: .empty, media: media)
        (parameters.forceSpoiler, parameters.payAmount) = (isSpoiler || payAmount != nil, payAmount)
        self.initialSize = initialSize
    }
    var facts: PreviewSenderFacts {
        let file = media as? TelegramMediaFile
        let dimensions = (media as? TelegramMediaImage).flatMap { largestImageRepresentation($0.representations)?.dimensions } ?? file?.dimensions
        var facts = PreviewSenderFacts()
        facts.kind = PreviewSenderChatHooks.shared.mediaContentIdentifier(media)
        (facts.width, facts.pixelWidth, facts.pixelHeight, facts.maxHeight) = (initialSize.width, dimensions?.width, dimensions?.height, maxSingleHeight)
        (facts.interactive, facts.probablySticker, facts.image, facts.video) = (media.isInteractiveMedia, media.probablySticker, media is TelegramMediaImage, canEditPreviewVideo(media))
        (facts.preview, facts.deletable) = (previewName, delete != nil)
        if let file {
            (facts.sticker, facts.videoFile, facts.voice, facts.music) = (file.isSticker || file.isAnimatedSticker, file.isVideo, file.isVoice, file.isMusic)
            (facts.fileName, facts.documentBytes) = (file.fileName, file.previewRepresentations.isEmpty ? nil : file.size ?? file.resource.size ?? 0)
        }
        return facts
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
