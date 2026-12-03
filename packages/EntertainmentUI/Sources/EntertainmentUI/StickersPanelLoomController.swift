import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import LoomCore

public func StickersPanelController(_ context: any AccountContextProtocol, mode: EntertainmentViewControllerMode, chat: StickersPanelChat, bottomInset: CGFloat = 0) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let panel = StickersPanelLoomLibrary.make(context: context, mode: mode, chat: chat, bottomInset: bottomInset)
    let controller = LoomScreens.make(.bundled(id: "entertainment.stickers", bundle: .module), environment: environment, account: context, state: panel.state, libraries: panel.libraries, media: panel.media, images: panel.images) as? LoomScreenController
    controller?.analyticsScreen = panel.analyticsScreen
    controller?.bar = .init(height: 0)
    controller?._frameRect = NSMakeRect(0, 0, 350, 350)
    return controller
}
