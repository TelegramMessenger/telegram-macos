import ChatHistoryModel
import Foundation
import ImageCanvasUI
import ImageDecodeXPC
import InputDataUI
import PreviewSenderUI
import SwiftSignalKit

func previewSenderEditorHooks() -> PreviewSenderImageEditorHooks {
    var hooks = PreviewSenderImageEditorHooks()
    hooks.originalUrl = { $0.unwrap(as: EditedImageData.self)?.originalUrl }
    hooks.turned = { $0?.unwrap(as: EditedImageData.self)?.makeImage($1, interface: true, applyPainting: false) ?? $1 }
    hooks.paint = makePreviewPaintEditor
    hooks.editVideo = { context, url, edited, analytics, cancelled, completion in
        makeVideoEditor(context: context, url: url, edited: edited as? EditedVideoData, analytics: analytics, onCancelled: cancelled, completion: completion)
    }
    return hooks
}

private func makePreviewPaintEditor(_ request: PreviewSenderPaintRequest) -> LoomScreenModal? {
    let data = request.existingData?.unwrap(as: EditedImageData.self) ?? EditedImageData(originalUrl: request.url)
    let options = EditImageCanvasOptions(
        onCancelled: request.onCancelled,
        exportImage: { updatedPaintings, updatedEntities, isCurrent, completion in
            guard request.beginExport() else { completion(false); return EmptyDisposable }
            var editedData = data
            editedData.drawing = (updatedPaintings, updatedEntities)
            var applied = false, finished = false
            let new = EditedImageData.generateNewUrl(data: editedData, selectedRect: data.selectedPixelRect ?? CGRect(origin: .zero, size: request.image.size), selectedImageSize: request.image.size, allowsAnimation: true) |> deliverOnMainQueue |> afterDisposed {
                Queue.mainQueue().justDispatch {
                    finished = true
                    request.updatePreview(nil)
                    request.finishRendering(applied)
                }
            }
            let subscription = DisposableSet()
            request.setDisposable(subscription)
            request.startRendering { if request.retryEditing() { completion(false) } }
            if editedData.hasAnimatedStickers {
                let preview = Signal<_, NoError>.single(editedData) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { data in
                    data.originalImage.map { data.makeImage($0, interface: false) }
                } |> deliverOnMainQueue
                subscription.add(preview.start(next: { if !finished { request.updatePreview($0) } }))
            }
            subscription.add(request.analyticsContext.preservingPresentation(new).start(next: { result in
                guard case let .success(new) = result, isCurrent() else {
                    if request.retryEditing() { completion(false) }
                    return
                }
                let wrapped = new == data.originalUrl ? nil : OpaqueEditedImageData(editedData)
                guard request.applyResult(new, wrapped) else { return }
                applied = true
                completion(true)
            }))
            return subscription
        },
        alone: true,
        analyticsContext: request.analyticsContext
    )
    return makeImageCanvas(request.image, context: request.context, actions: data.drawing.strokes, entities: data.drawing.entities, options: options) { _, _ in } as? LoomScreenModal
}
