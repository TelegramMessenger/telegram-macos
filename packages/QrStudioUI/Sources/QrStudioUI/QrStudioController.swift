import AppAnalytics
import Cocoa
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import ThemeSettings
import TGUIKit

public extension AppAction where Input == Void, Output == Void {
    static var qrStudioOpenPremium: Self { .init("qrStudio.openPremium") }
    static var qrStudioOpenGiftShop: Self { .init("qrStudio.openGiftShop") }
}

public extension AppAction where Input == (String, String, NSWindow), Output == Void {
    static var qrStudioShareImage: Self { .init("qrStudio.shareImage") }
}

public extension AppAction where Input == Void, Output == Signal<[String: StickerPackItem], NoError> {
    static var qrStudioAnimatedEmojies: Self { .init("qrStudio.animatedEmojies") }
}

public extension AppAction where Input == TelegramMediaFile, Output == CGImage? {
    static var qrStudioCachedPatternGlyph: Self { .init("qrStudio.cachedPatternGlyph") }
}

public extension AppAction where Input == TelegramMediaFile, Output == Signal<CGImage, NoError> {
    static var qrStudioLoadPatternGlyph: Self { .init("qrStudio.loadPatternGlyph") }
}

public extension AppAction where Input == StarGift.UniqueGift, Output == LoomHostedLayer? {
    static var qrStudioMakeGiftBackdropLayer: Self { .init("qrStudio.makeGiftBackdropLayer") }
}

public extension AppAction where Input == Wallpaper, Output == Signal<Wallpaper, NoError> {
    static var qrStudioMoveWallpaperToCache: Self { .init("qrStudio.moveWallpaperToCache") }
}

public func QrStudioController(context: any AccountContextProtocol, peer: EnginePeer, temporary: Bool, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = QrStudioLoomLibrary.make(context: context, peer: peer, temporary: temporary, analyticsContext: analyticsContext)
    return LoomScreens.make(
        .bundled(id: "qr.studio", bundle: .module),
        environment: environment,
        account: context,
        libraries: screen.libraries,
        media: screen.media,
        layers: screen.layers,
        images: screen.images,
        hostTextRegistry: screen.hostText,
        meta: screen.meta,
        onClose: screen.onClose
    ) as? ModalViewController
}

public func showQrStudio(context: any AccountContextProtocol, peerId: PeerId, morphSource: (() -> NSView?)? = nil) {
    showQrStudio(context: context, peerId: peerId, morphSource: morphSource, analyticsContext: Analytics.shared.unresolvedContext())
}

public func showQrStudio(context: any AccountContextProtocol, peerId: PeerId, morphSource: (() -> NSView?)?, analyticsContext: AnalyticsContext) {
    QrStudioLoomLibrary.show(context: context, peerId: peerId, morphSource: morphSource, analyticsContext: analyticsContext)
}
