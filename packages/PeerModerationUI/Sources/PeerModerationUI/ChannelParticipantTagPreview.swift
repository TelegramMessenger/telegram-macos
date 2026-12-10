import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import Localization

private final class TagPreviewRectBox {
    var rect: NSRect = .zero
}

final class TagPreviewMessage {
    static let verticalInset: CGFloat = 12

    let item: HostedRowItem
    let width: CGFloat
    let tag: String
    let presentation: TelegramPresentationTheme
    private let rectBox: TagPreviewRectBox

    var height: CGFloat { item.height + 2 * Self.verticalInset }

    init(width: CGFloat, context: any AccountContextProtocol, peer: Peer, tag: String, rankType: PeerModerationTagRankType, presentation: TelegramPresentationTheme) {
        self.width = width
        self.tag = tag
        self.presentation = presentation
        let rowWidth = min(width, 600)
        let rectBox = TagPreviewRectBox()
        let item = PeerModerationHooks.shared.makeTagPreviewItem(width, context, peer, tag, rankType, L.channelParticipant.previewMessage, presentation) { [weak rectBox] in
            return rectBox?.rect ?? .zero
        }
        self.item = item
        self.rectBox = rectBox
        _ = item.makeSize(rowWidth, oldWidth: 0)
        rectBox.rect = CGRect(x: 0, y: height, width: width + 40, height: height)
    }
}
