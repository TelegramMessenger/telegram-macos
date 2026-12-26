import ChatCore
import LoomUI
import ModelPreviewUI

extension ModelPreviewBubbleView: @retroactive ChatModelPreviewView {
    public func open(_ request: ChatModelPreviewOpenRequest) {
        let viewer = ModelViewerRequest(path: request.path, fileName: request.fileName, mimeType: request.mimeType, fileSize: request.fileSize, canOpenExternally: request.canOpenExternally, showInFinder: request.showInFinder, saveAs: request.saveAs)
        _ = LoomModalMorphContext.withSource({ [weak self] in self?.view }) {
            ModelPreviewLoomScreens.open(viewer, for: request.context.window)
        }
    }
}

func installModelPreviews() {
    ModelPreviewLoomScreens.register()
    ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { ModelPreviewStore.shared.canPreview(fileName: $0, mimeType: $1, fileSize: $2) }))
}
