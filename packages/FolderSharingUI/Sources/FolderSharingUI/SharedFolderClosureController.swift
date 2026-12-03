import AppKit
import InputDataUI
import LoomCore
import TelegramContext
import TGUIKit

public func SharedFolderClosureController(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, content: JoinCloudFolderMode) -> ModalViewController? {
    guard let loom = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = FolderSharingLoomLibrary.make(context: context, environment: environment, content: content)
    return LoomScreens.make(
        .bundled(id: "folder.sharing", bundle: .module),
        environment: loom,
        account: context,
        state: ["folder": FolderSharingLoomLibrary.input(content)],
        libraries: config.libraries,
        images: config.images,
        meta: FolderSharingLoomLibrary.presentation(content)
    ) as? ModalViewController
}
