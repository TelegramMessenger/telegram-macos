import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext

public extension AppAction {
    static var instantPageOpenUrl: AppAction<(String, MediaId?, Bool, PlatformWindow?, (CGFloat) -> Void, (Disposable?) -> Void), Void> { .init("instantPage.openUrl") }
}
