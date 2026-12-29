import Foundation
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramContext

public extension AppAction {
    static var instantPageOpenUrl: AppAction<(String, EngineMedia.Id?, Bool, PlatformWindow?, (CGFloat) -> Void, (Disposable?) -> Void), Void> { .init("instantPage.openUrl") }
}
