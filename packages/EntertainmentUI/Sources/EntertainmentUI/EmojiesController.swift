import Cocoa
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func EmojiesController(
    _ context: any AccountContextProtocol,
    mode: EmojiesControllerMode = .emoji,
    panel: EmojiesPanel,
    presentation: TelegramPresentationTheme? = nil,
    color: NSColor? = nil,
    ignorePremium: Bool = false,
    orderedTags: [RecentReactionItem]? = nil,
    allowedReactions: [ContextReaction]? = nil,
    glass: Bool = false,
    glassSurface: Bool = false,
    bottomInset: CGFloat = 0,
    popupMaterial: String = "",
    defersFullSetUntilShown: Bool = false,
    staticEmojiFilter: ((String) -> Bool)? = nil
) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let options = EmojiesLoomLibrary.Options(
        presentation: presentation,
        color: color,
        ignorePremium: ignorePremium,
        orderedTags: orderedTags,
        allowedReactions: allowedReactions,
        glass: glass,
        glassSurface: glassSurface,
        bottomInset: bottomInset,
        popupMaterial: popupMaterial,
        defersFullSetUntilShown: defersFullSetUntilShown,
        staticEmojiFilter: staticEmojiFilter
    )
    let built = EmojiesLoomLibrary.make(context: context, mode: mode, panel: panel, options: options)
    let controller = LoomScreens.make(.bundled(id: "entertainment.emojies", bundle: .module), environment: environment, account: context, state: built.state, libraries: built.libraries, layers: built.layers, images: built.images, presentation: presentation) as? LoomScreenController
    if let analyticsScreen = built.analyticsScreen {
        controller?.analyticsScreen = analyticsScreen
    }
    controller?.bar = .init(height: 0)
    controller?._frameRect = NSMakeRect(0, 0, popupMaterial.isEmpty ? 350 : 320, 300)
    return controller
}
