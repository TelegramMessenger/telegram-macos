import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

func ChatThemeSelectorLoomController(context: any AccountContextProtocol, peer: Peer, installed: ChatTheme?, chatTheme: Signal<ChatThemeSelectorLoomLibrary.Preview, NoError>, preview: @escaping (ChatThemeSelectorLoomLibrary.Preview?) -> Void, onResult: @escaping (Value) -> Void) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = ChatThemeSelectorLoomLibrary.make(context: context, peer: peer, installed: installed, chatTheme: chatTheme, preview: preview)
    return LoomScreens.make(.bundled(id: "chat.themeSelector", bundle: .module), environment: environment, account: context, libraries: capabilities.libraries, images: capabilities.images, onResult: onResult) as? LoomScreenController
}
