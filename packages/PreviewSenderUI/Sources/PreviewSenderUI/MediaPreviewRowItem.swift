import ChatCore
import LoomCore
import Foundation
import PreviewSenderRules
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramMediaImages
extension EngineMedia {
    var previewImage: TelegramMediaImage? { if case let .image(image) = self { image } else { nil } }
    var previewFile: TelegramMediaFile? { if case let .file(file) = self { file } else { nil } }
}
protocol PreviewSenderItem: AnyObject {}
final class MediaPreviewRowItem: PreviewSenderItem {
    let media: EngineMedia
    private let context: any AccountContextProtocol
    private let initialSize: CGSize
    private let parameters: ChatMediaLayoutParameters
    let edit: () -> Void
    let paint: () -> Void
    let delete: (() -> Void)?
    let renderingPreview: LoomPixelImage?
    let previewName: String?
    private let maxSingleHeight: CGFloat?
    init(_ initialSize: CGSize, media: EngineMedia, context: any AccountContextProtocol, isSpoiler: Bool, payAmount: Int64?, renderingPreview: LoomPixelImage? = nil, maxSingleHeight: CGFloat? = nil, edit: @escaping () -> Void = {}, paint: @escaping () -> Void = {}, delete: (() -> Void)? = nil) {
        self.renderingPreview = renderingPreview
        previewName = renderingPreview.map { _ in "previewRendering:" + UUID().uuidString }
        self.maxSingleHeight = maxSingleHeight
        self.edit = edit
        self.paint = paint
        self.delete = delete
        self.media = media
        self.context = context
        parameters = ChatMediaLayoutParameters(presentation: .empty, media: media._asMedia())
        (parameters.forceSpoiler, parameters.payAmount) = (isSpoiler || payAmount != nil, payAmount)
        self.initialSize = initialSize
    }
    var facts: PreviewSenderFacts {
        let file = media.previewFile
        let dimensions = media.previewImage.flatMap { largestImageRepresentation($0.representations)?.dimensions } ?? file?.dimensions
        var facts = PreviewSenderFacts()
        facts.kind = PreviewSenderChatHooks.shared.mediaContentIdentifier(media)
        (facts.width, facts.pixelWidth, facts.pixelHeight, facts.maxHeight) = (initialSize.width, dimensions?.width, dimensions?.height, maxSingleHeight)
        (facts.interactive, facts.probablySticker, facts.image, facts.video) = (parameters.media.isInteractiveMedia, parameters.media.probablySticker, media.previewImage != nil, canEditPreviewVideo(media))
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
        if thumbnail, let file = media.previewFile, !file.previewRepresentations.isEmpty {
            let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: file.partialReference, flags: [])
            content.update(with: .image(image), size: size, parameters: nil)
        } else {
            content.update(with: media, size: size, parameters: parameters)
        }
    }
}

func canEditPreviewVideo(_ media: EngineMedia) -> Bool {
    guard let file = media.previewFile, file.isVideo, !file.isInstantVideo else { return false }
    return file.resource is LocalFileVideoMediaResource
}
