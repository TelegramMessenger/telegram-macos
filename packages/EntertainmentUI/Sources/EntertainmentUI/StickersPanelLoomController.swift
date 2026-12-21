import Foundation
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI

public func StickersPanelController(_ context: any AccountContextProtocol, mode: EntertainmentViewControllerMode, chat: StickersPanelChat, bottomInset: CGFloat = 0) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let panel = StickerGridMedia(context: context, mode: mode, chat: chat)
    let libraries = LoomLibraries([LoomTelegramLibraries.app, LoomTelegramLibraries.ui])
    LoomMediaCommand.install(libraries, host: panel)
    let canCreate: Bool
    if #available(macOS 14.0, *) {
        canCreate = true
    } else {
        canCreate = false
    }
    let state: [String: Value] = [
        "mode": .string(mode.rawValue),
        "canCreate": .bool(canCreate),
        "bottomInset": .int(Int(bottomInset)),
    ]
    let controller = LoomScreens.make(.bundled(id: "entertainment.stickers", bundle: .module), environment: environment, account: context, state: state, libraries: libraries, layers: panel.layers, images: panel.avatars) as? LoomScreenController
    if let controller { _ = controller.hostObject("stickerGrid") { panel } }
    controller?.analyticsScreen = panel.analyticsScreen
    controller?.barHeight = 0
    controller?._frameRect = NSMakeRect(0, 0, 350, 350)
    return controller
}
