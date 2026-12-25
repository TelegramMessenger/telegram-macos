import AppAnalytics
import InputDataUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore

public enum StickerPackPreviewSource: Hashable {
    case stickers(StickerPackReference)
    case emoji(StickerPackReference)

    public var reference: StickerPackReference {
        switch self {
        case let .stickers(reference), let .emoji(reference): return reference
        }
    }
}

public enum StickerPackPreviewMode: String {
    case install, groupSet, groupRemove
}

public extension AccountContextProtocol {
    @discardableResult
    func showStickerPacks(_ packs: [StickerPackPreviewSource], peerId: PeerId? = nil, mode: StickerPackPreviewMode = .install, in window: PlatformWindow? = nil, analyticsContext: AnalyticsContext? = nil, confirmed: (() -> Void)? = nil) -> Bool {
        let origin = analyticsContext.map { Analytics.shared.captureContext(engine: engine, peerId: peerId ?? self.peerId, inherited: $0) }
        let presentation = origin?.beginPresentation()
        let shown = LoomScreens.open("stickers.set", context: self, state: ["mode": .string(mode.rawValue)], native: ["packs": packs, "peerId": peerId as Any, "analyticsContext": origin as Any],
                                     presentation: .modal, window: window, onClose: { presentation?.end() }, onResult: { if $0.isTruthy { confirmed?() } }) != nil
        if !shown { presentation?.end() }
        return shown
    }
}
