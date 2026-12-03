import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public func ShareCloudFolderController(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) -> ModalViewController? {
    guard let loom = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = ShareCloudFolderLoomLibrary.make(context: context, environment: environment, filter: filter, link: link, updated: updated)
    return LoomScreens.make(
        .bundled(id: "folder.sharelink", bundle: .module),
        environment: loom,
        account: context,
        state: config.state,
        libraries: config.libraries,
        images: config.images,
        meta: config.meta,
        onResult: config.onResult
    ) as? ModalViewController
}
