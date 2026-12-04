import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI

public func TermsModalController(_ context: any AccountContextProtocol, terms: TermsOfServiceUpdate) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "auth.terms", bundle: .module), environment: environment, account: context, libraries: TermsLoomLibrary.make(context: context, content: TermsLoomContent(terms)), modal: { screen, _, size in
        TermsLoomLibrary.makeModal(screen, size: size)
    }) as? ModalViewController
}
