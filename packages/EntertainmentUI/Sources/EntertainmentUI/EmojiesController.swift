import Cocoa
import InputDataUI
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme

public func EmojiesController(
    _ context: any AccountContextProtocol,
    mode: EmojiesControllerMode = .emoji,
    panel: EmojiesPanel,
    presentation: TelegramPresentationTheme? = nil,
    color: NSColor? = nil,
    ignorePremium: Bool = false,
    orderedTags: [RecentReactionItem]? = nil,
    glass: Bool = false,
    glassSurface: Bool = false,
    bottomInset: CGFloat = 0,
    popupMaterial: String = "",
    defersFullSetUntilShown: Bool = false,
    staticEmojiFilter: ((String) -> Bool)? = nil
) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let options = EmojiesLoomSession.Options(
        presentation: presentation,
        tint: color?.cgColor,
        tintHex: color?.loomSRGBHex,
        ignorePremium: ignorePremium,
        orderedTags: orderedTags,
        glass: glass,
        glassSurface: glassSurface,
        bottomInset: bottomInset,
        popupMaterial: popupMaterial,
        defersFullSetUntilShown: defersFullSetUntilShown,
        staticEmojiFilter: staticEmojiFilter
    )
    let built = EmojiesLoomSession.make(context: context, mode: mode, panel: panel, options: options)
    let controller = LoomScreens.make(.bundled(id: "entertainment.emojies", bundle: .module), environment: environment, account: context, state: built.state, libraries: built.libraries, layers: built.layers, images: built.images, presentation: presentation) as? LoomScreenController
    if let controller { _ = controller.hostObject("emojiWindow") { built.session } }
    if let analyticsScreen = built.analyticsScreen {
        controller?.analyticsScreen = analyticsScreen
    }
    controller?.barHeight = 0
    controller?._frameRect = NSMakeRect(0, 0, popupMaterial.isEmpty ? 350 : 320, 300)
    return controller
}
