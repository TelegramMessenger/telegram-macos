import LoomAppKit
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

private func mapChatMediaStickerPackPreviewSource(_ source: ChatMediaStickerPackPreviewSource) -> StickerPackPreviewSource {
    switch source {
    case let .stickers(reference):
        return .stickers(reference)
    case let .emoji(reference):
        return .emoji(reference)
    }
}

func installChatMediaUIHooks() {
    let hooks = ChatMediaUIHooks(showQuickLookPreview: { context, media, stableId, delegate in
        #if DEBUG
        if LoomDebugPreview.canOpen(media), let context = context as? AccountContext {
            LoomDebugPreview.open(context: context, media: media)
            return
        }
        #endif
        QuickLookPreview.current.show(context: context as! AccountContext, with: media, stableId: stableId, delegate)
    }, presentStickerPack: { context, peerId, references, origin in
        guard let preview = stickerSetScreen(context: context, references.map(mapChatMediaStickerPackPreviewSource), peerId: peerId, analyticsContext: origin) else { return false }
        if let origin { preview.analyticsContext = origin }
        LoomScreens.present(preview, for: context.window)
        return true
    })
    ChatMediaUIHooks.install(hooks)
    ChatComponentsHooks.detachedWindowReservedWidth = DetachedWindowControls.reservedWidth(in:)
    ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { fileName, mimeType, fileSize in
        return ModelPreviewStore.shared.canPreview(fileName: fileName, mimeType: mimeType, fileSize: fileSize)
    }))
}
