import Cocoa
import TGUIKit
import InputDataUI

extension AIAssistantChats {
    public func makeTabController() -> ViewController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let tab = AIAssistantTabLoomLibrary.make(context: context, chats: self)
        let screen = LoomScreens.make(.bundled(id: "ai.sidebar", bundle: .module), environment: environment, account: context, state: tab.state, libraries: tab.libraries, media: tab.media, layers: tab.layers, images: tab.images) as? LoomScreenController
        screen?.isEmbeddedPage = true
        screen?.pageInsets = NSEdgeInsets()
        return screen
    }
}
