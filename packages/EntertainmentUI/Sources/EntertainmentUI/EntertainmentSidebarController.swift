import InputDataUI
import LoomCore
import TelegramContext
import TGUIKit

public func entertainmentSidebarController(context: any AccountContextProtocol, entertainment: ViewController, onAvailabilityUpdated: @escaping () -> Void) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let picker = EntertainmentSidebarLoomLibrary.make(context: context, entertainment: entertainment)
    guard let screen = LoomScreens.make(.bundled(id: "entertainment.sidebar", bundle: .module), environment: environment, account: context, state: ["cornerRadius": .int(EntertainmentSidebarLoomLibrary.cornerRadius)], libraries: picker.libraries, media: picker.media) as? LoomScreenController else { return nil }
    screen.observe("canSendMessages") { _ in onAvailabilityUpdated() }
    return screen
}
