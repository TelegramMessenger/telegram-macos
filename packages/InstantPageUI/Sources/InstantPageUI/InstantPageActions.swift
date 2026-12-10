import ChatModeTypes
import CoreGraphics
import InstantPageRendering
import Postbox
import SwiftSignalKit
import TelegramContext
import TGUIKit

public extension AppAction where Input == (PeerId, Bool, MessageId?, ChatInitialAction?), Output == Void {
    static var instantPageOpenPeer: Self { .init("instantPage.openPeer") }
}

public extension AppAction where Input == (String, MediaId?, (CGFloat) -> Void, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, (Disposable?) -> Void), Output == Void {
    static var instantPageOpenUrl: Self { .init("instantPage.openUrl") }
}

public extension AppAction where Input == ([InstantPageMedia], Int, Any?), Output == Void {
    static var instantPageShowGallery: Self { .init("instantPage.showGallery") }
}

public extension AppAction where Input == (String, Window), Output == Void {
    static var instantPageShareLink: Self { .init("instantPage.shareLink") }
}
