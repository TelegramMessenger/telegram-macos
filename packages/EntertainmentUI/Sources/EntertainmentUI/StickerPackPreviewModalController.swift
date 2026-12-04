import TGUIKit
import Postbox
import TelegramContext
import InputDataUI
import AppAnalytics

public func StickerPackPreviewModalController(_ context: any AccountContextProtocol, peerId: PeerId?, references: [StickerPackPreviewSource], onAdd: (() -> Void)? = nil, source: StickerPackPreviewModalSource = .install, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let preview = StickerPackPreviewLoomLibrary.make(context: context, peerId: peerId, references: references, source: source, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "stickers.set", bundle: .module), environment: environment, account: context, state: preview.state, libraries: preview.libraries, layers: preview.layers, onResult: { value in
        if value.isTruthy { onAdd?() }
    }) as? ModalViewController
}
