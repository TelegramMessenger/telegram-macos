import Foundation
import InlineStickerLayer
import PlatformServices; import Colors
import LoomCore
import LoomUI
import Postbox
import TelegramMedia
import TelegramUtils

public struct ChatMediaSendFlightSource {
    public let rect: NSRect
    public let snapshot: LoomPixelImage?
    public let cornerRadius: CGFloat
    public let sourceLayer: LoomHostLayer?
    private let screenRect: NSRect?

    public init(rect: NSRect, snapshot: LoomPixelImage?, cornerRadius: CGFloat = 0, sourceLayer: LoomHostLayer? = nil, window: PlatformWindow? = nil) {
        self.rect = rect
        self.snapshot = snapshot
        self.cornerRadius = cornerRadius
        self.sourceLayer = sourceLayer
        self.screenRect = window?.convertToScreen(rect)
    }

    public init?(view: PlatformHost, rect: NSRect, sourceLayer: LoomHostLayer?, isOwnLayer: Bool = false, capture: @autoclosure () -> LoomPixelImage?) {
        guard let window = view.hostWindow, rect.width >= 1, rect.height >= 1 else { return nil }
        let content = sourceLayer?.appKitLayer
        var image = GifPlayerBuffer.snapshot(for: content)
        if image == nil, !isOwnLayer, let content {
            image = LoomLayerSnapshot.image(of: content, native: content is InlineStickerItemLayer ? (window.backingScaleFactor, deviceColorSpace) : nil)
        }
        self.init(rect: view.rect(rect, toHost: nil), snapshot: image ?? capture(), sourceLayer: sourceLayer, window: window)
    }

    func windowRect(in window: PlatformWindow) -> NSRect {
        screenRect.map { window.convertFromScreen($0) } ?? rect
    }
}

public final class ChatMediaSendFlight {
    private weak var view: ChatControllerView?
    private let canLaunch: () -> Bool

    init(view: ChatControllerView, canLaunch: @escaping () -> Bool) {
        self.view = view
        self.canLaunch = canLaunch
    }

    public func launch(_ source: ChatMediaSendFlightSource, mediaId: MediaId? = nil) {
        guard !TelegramUtilsHooks.shared.isLite(.animations), self.canLaunch(), let view = self.view, view.chatTheme?.bubbled == true,
              let window = view.view.window, view.history.documentOffset.y < 20 else {
            return
        }
        view.loomHistoryList.list.flightWillLaunch(ChatSendFlightIds.media, media: mediaId)
        LoomFlights.launch(LoomFlightLaunch(id: ChatSendFlightIds.media, frame: source.windowRect(in: window), cornerRadius: source.cornerRadius,
                                            snapshot: source.snapshot, parks: source.snapshot != nil, timeout: ChatSendFlightIds.handOverTimeout,
                                            conceals: source.sourceLayer?.appKitLayer), in: window)
    }

    func cancel() {
        LoomFlights.cancel(ChatSendFlightIds.media, in: view?.view.window, animated: false)
    }
}
