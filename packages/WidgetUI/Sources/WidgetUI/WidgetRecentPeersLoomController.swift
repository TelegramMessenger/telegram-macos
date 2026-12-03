import InputDataUI
import TGUIKit
import TelegramContext

func WidgetRecentPeersLoomController(_ context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = WidgetRecentPeersLoomLibrary.make(context: context)
    return LoomScreens.make(.bundled(id: "widget.recentpeers", bundle: .module), environment: environment, account: context, libraries: screen.libraries, images: screen.images)
}
