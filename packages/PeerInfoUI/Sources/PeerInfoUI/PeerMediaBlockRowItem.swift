import Cocoa
import HostedRows
import TGUIKit
import TelegramContext
import Localization

class PeerMediaBlockRowItem<Context: AccountContextProtocol>: PeerInfoRowItem, PeerInfoMediaPaneRow {
    let controller: any PeerMediaProfileBlock
    let isMediaVisible: Bool

    init(_ initialSize: NSSize, stableId: AnyHashable, controller: any PeerMediaProfileBlock, isVisible: Bool, viewType: PeerInfoViewType) {
        self.controller = controller
        self.isMediaVisible = isVisible
        super.init(initialSize, height: initialSize.height, stableId: stableId, viewType: viewType, inset: NSEdgeInsets())
    }

    override var instantlyResize: Bool {
        return false
    }

    override var height: CGFloat {
        guard isMediaVisible else {
            return 1
        }
        return max(1, (scrollHost?.peerInfoViewportHeight ?? initialSize.height) - PeerInfoLoomPage.mediaPaneTopInset)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        return true
    }

    override var accessibilityLabel: String? {
        return isMediaVisible ? L.peerInfo.sharedMedia : nil
    }

    override var accessibilityIsSpacer: Bool {
        return !isMediaVisible
    }

    override func viewClass() -> AnyClass {
        return PeerMediaBlockRowView.self
    }
}

private final class PeerMediaBlockRowView: HostedRowView {
    override var backdorColor: NSColor {
        return .clear
    }
}
