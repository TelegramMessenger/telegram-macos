import Cocoa
import InlineStickerLayer
import LoomAppKit; import Colors
import LoomUI
import Postbox
import TelegramMedia
import TelegramUtils

public struct ChatMediaSendFlightSource {
    public let rect: NSRect
    public let snapshot: CGImage?
    public let cornerRadius: CGFloat
    public let sourceLayer: CALayer?
    private let screenRect: NSRect?

    public init(rect: NSRect, snapshot: CGImage?, cornerRadius: CGFloat = 0, sourceLayer: CALayer? = nil, window: NSWindow? = nil) {
        self.rect = rect
        self.snapshot = snapshot
        self.cornerRadius = cornerRadius
        self.sourceLayer = sourceLayer
        self.screenRect = window?.convertToScreen(rect)
    }

    public init?(view: NSView, rect: NSRect, snapshot: CGImage? = nil, cornerRadius: CGFloat = 0, sourceLayer: CALayer? = nil) {
        guard let window = view.window, rect.width >= 1, rect.height >= 1 else {
            return nil
        }
        var image = snapshot ?? GifPlayerBuffer.snapshot(for: view.layer)
        if image == nil, let sourceLayer, sourceLayer !== view.layer {
            image = LoomLayerSnapshot.image(of: sourceLayer, native: sourceLayer is InlineStickerItemLayer ? (view.backingScaleFactor, deviceColorSpace) : nil)
        }
        if image == nil {
            image = view.snapshotBitmap(in: rect)?.cgImage
        }
        self.init(rect: view.convert(rect, to: nil), snapshot: image, cornerRadius: cornerRadius, sourceLayer: sourceLayer, window: window)
    }

    func windowRect(in window: NSWindow) -> NSRect {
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
              let window = view.window, view.history.documentOffset.y < 20 else {
            return
        }
        view.loomHistoryList.list.flightWillLaunch(ChatSendFlightIds.media, media: mediaId)
        LoomFlights.launch(LoomFlightLaunch(id: ChatSendFlightIds.media, frame: source.windowRect(in: window), cornerRadius: source.cornerRadius,
                                            snapshot: source.snapshot, parks: source.snapshot != nil, timeout: ChatSendFlightIds.handOverTimeout,
                                            conceals: source.sourceLayer), in: window)
    }

    func cancel() {
        LoomFlights.cancel(ChatSendFlightIds.media, in: view?.window, animated: false)
    }
}
