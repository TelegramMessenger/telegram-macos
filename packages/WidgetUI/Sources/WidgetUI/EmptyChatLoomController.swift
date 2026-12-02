import InputDataUI
import LoomCore
import TelegramContext
import TGUIKit

public func EmptyChatLoomController(context: some AccountContextProtocol, hiddenSpace: WidgetHiddenSpaceCard? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return makeEmptyChatLoomScreen(context: context, hiddenSpace: hiddenSpace, environment: environment)
}

func makeEmptyChatLoomScreen(context: some AccountContextProtocol, hiddenSpace: WidgetHiddenSpaceCard?, environment: LoomUIEnvironment) -> ViewController? {
    let contents = EmptyChatLoomLibrary.make(context: context, hiddenSpace: hiddenSpace)
    let screen = LoomScreens.make(.bundled(id: "widget.emptychat", bundle: .module), environment: environment, account: context, state: ["hiddenSpace": .bool(hiddenSpace != nil)], libraries: contents.libraries, media: contents.media) as? LoomScreenController
    screen?.isEmbeddedPage = true
    return screen
}
