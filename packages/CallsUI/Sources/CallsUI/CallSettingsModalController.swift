import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import TelegramCallsCore
import InputDataUI

private final class CallSettingsModal: LoomModalController {
    private let callPresentation: TelegramPresentationTheme

    init(_ screen: LoomScreenController, presentation: TelegramPresentationTheme) {
        self.callPresentation = presentation
        super.init(screen, size: NSMakeSize(340, 300))
        self.presentation = presentation
    }

    override var headerContentInset: CGFloat { 56 }

    override var modalTheme: ModalViewController.Theme {
        .init(text: callPresentation.colors.text, grayText: callPresentation.colors.grayText, background: .clear, border: .clear, accent: callPresentation.colors.accent, grayForeground: .clear, activeBackground: callPresentation.colors.background, activeBorder: callPresentation.colors.border, listBackground: .clear)
    }
}

public func CallSettingsModalController(_ sharedContext: any SharedAccountContextProtocol, presentation: TelegramPresentationTheme = theme, captionSession: PCallSession? = nil) -> ModalViewController? {
    var native: [String: Any] = [:]
    if let captionSession {
        native["captionSession"] = captionSession
    }
    guard let environment = CallSettingsHooks.shared.loomEnvironment(presentation),
          let screen = LoomScreens.controller("calls.settings", environment: environment, account: sharedContext, native: native) as? LoomScreenController else { return nil }
    let modal = CallSettingsModal(screen, presentation: presentation)
    modal.leftModalHeader = ModalHeaderData(image: presentation.icons.modalClose, handler: { [weak modal] in
        modal?.close()
    })
    return modal
}
