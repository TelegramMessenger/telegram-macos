import AppKit
import InputDataUI
import InputView
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public enum StoryPrivacyReason {
    case share(StoryContentItem)
    case upload(Media, EnginePeer)
    case create(StoryCreationSubmission)
    case settings(StoryContentItem)
}

public func StoryPrivacyModalController<Context: AccountContextProtocol>(context: Context, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason, text: String? = nil, initialCaption: Updated_ChatTextInputState? = nil, initialPeriodHours: Int = 24, onPosted: (() -> Void)? = nil, onClosed: (() -> Void)? = nil) -> ModalViewController? {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    let screen = StoryPrivacyLoomLibrary.make(context: context, presentation: presentation, reason: reason, text: text, initialCaption: initialCaption, periodHours: initialPeriodHours)
    return LoomScreens.make(.bundled(id: "stories.privacy", bundle: .module), environment: environment, account: context,
                            state: screen.state, libraries: screen.libraries, images: screen.images,
                            modal: { screen, interactions, size in
                                StoryPrivacyLoomModalController(screen, modalInteractions: interactions, size: size, storyPresentation: presentation)
                            }, buttonTheme: { .init(presentation: presentation) }, meta: screen.meta,
                            onResult: { if $0 == .bool(true) { onPosted?() } }, onClose: onClosed) as? ModalViewController
}

private final class StoryPrivacyLoomModalController: LoomModalController {
    private let storyPresentation: TelegramPresentationTheme

    init(_ screen: LoomScreenController, modalInteractions: ModalInteractions?, size: NSSize, storyPresentation: TelegramPresentationTheme) {
        self.storyPresentation = storyPresentation
        super.init(screen, modalInteractions: modalInteractions, size: size)
    }

    override var modalTheme: ModalViewController.Theme {
        let colors = storyPresentation.colors
        return .init(text: colors.text, grayText: colors.grayText, background: .clear, border: .clear, accent: colors.accent,
                     grayForeground: colors.grayBackground, activeBackground: colors.background, activeBorder: colors.border,
                     listBackground: colors.listBackground)
    }
}
