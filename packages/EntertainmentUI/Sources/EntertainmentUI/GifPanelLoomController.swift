import Cocoa
import TGUIKit
import InputDataUI
import LoomCore
import TelegramContext

func GifKeyboardController(_ context: any AccountContextProtocol, mode: EntertainmentViewControllerMode, chat: GifPanelChat, bottomInset: CGFloat) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let panel = GifPanelLoomLibrary.make(context: context, mode: mode, chat: chat, bottomInset: bottomInset)
    let controller = LoomScreens.make(.bundled(id: "entertainment.gifs", bundle: .module), environment: environment, account: context, state: panel.state, libraries: panel.libraries, media: panel.media) as? LoomScreenController
    controller?.bar = .init(height: 0)
    controller?._frameRect = NSMakeRect(0, 0, 350, 350)
    return controller
}
