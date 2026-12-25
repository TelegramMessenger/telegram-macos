import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext

public extension AppAction where Input == (String, MediaId?, (CGFloat) -> Void, (Disposable?) -> Void), Output == Void {
    static var instantPageOpenUrl: Self { .init("instantPage.openUrl") }
}
