import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI

public func SelectStoryModalController(context: any AccountContextProtocol, window: NSWindow? = nil, folderId: Int64, peerId: PeerId, listContext: PeerStoryListContext?, albumContext: PeerStoryListContext? = nil, callback: @escaping ([EngineStoryItem], [EngineStoryItem]) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = SelectStoryLoomLibrary.make(context: context, window: window ?? context.window, folderId: folderId, peerId: peerId, listContext: listContext, albumContext: albumContext, callback: callback)
    return LoomScreens.make(.bundled(id: "stories.select", bundle: .module), environment: environment, account: context, libraries: capabilities.libraries, images: capabilities.images) as? ModalViewController
}
