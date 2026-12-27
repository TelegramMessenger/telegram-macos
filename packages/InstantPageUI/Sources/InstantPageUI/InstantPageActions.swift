import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext

public extension AppAction {
    static var instantPageOpenUrl: AppAction<(String, MediaId?, (CGFloat) -> Void, (Disposable?) -> Void), Void> { .init("instantPage.openUrl") }
}
