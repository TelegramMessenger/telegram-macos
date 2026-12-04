import SecureIdUtils
import TGUIKit
import TelegramContext

public extension AppAction where Input == ([SecureIdDocumentValue], Int, InteractionContentViewProtocol?), Output == Void {
    static var passportShowDocumentsGallery: Self { .init("passport.showDocumentsGallery") }
}
