import LoomUI
import SwiftSignalKit
import ChatUI
import FeatureScreensUI
import InputDataUI
import ModelPreviewUI
import EntertainmentUI
import TelegramMedia
import GalleryUI

extension ModelPreviewBubbleView: @retroactive ChatModelPreviewView {
    public func open(_ request: ChatModelPreviewOpenRequest) {
        let viewer = ModelViewerRequest(path: request.path, fileName: request.fileName, mimeType: request.mimeType, fileSize: request.fileSize, canOpenExternally: request.canOpenExternally, showInFinder: request.showInFinder, saveAs: request.saveAs)
        _ = LoomModalMorphContext.withSource({ [weak self] in self?.view }) {
            ModelPreviewLoomScreens.open(viewer, for: request.context.window)
        }
    }
}

func installChatModelPreviewHooks() {
    ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { fileName, mimeType, fileSize in
        return ModelPreviewStore.shared.canPreview(fileName: fileName, mimeType: mimeType, fileSize: fileSize)
    }))
}
