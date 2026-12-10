import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import PremiumStatusViews
import ShortPeerRow
import LoomUI

final class BotProfileWidgetTitleBar: BarView {
    static let pillHeight: CGFloat = 40
    private static let contentPadding: CGFloat = 4
    private static let avatarSize: CGFloat = 32
    private static let avatarTextSpacing: CGFloat = 8
    private static let textRightPadding: CGFloat = 14
    static let backSpacing: CGFloat = 10

    private var title: NSAttributedString?
    private var status: NSAttributedString?
    private var statusBadgeSize: NSSize?
    private var measuredWidths: (title: CGFloat, status: CGFloat)?
    private var titleLayout: LoomHostTextLayout?
    private var statusLayout: LoomHostTextLayout?
    private var accessibilityTitle = ""

    var openChat: (() -> Void)?
    private var loomPill: PeerInfoLoomPillView?
    private var loomHost: PeerInfoLoomPillHost?
    private var peer: Peer?
    private var loomFailed = false
    private var loggedMissingLoom = false
    var horizontalLimits: (() -> (minX: CGFloat, maxX: CGFloat))?

    override init(_ width: CGFloat = 20, controller: ViewController) {
        super.init(width, controller: controller)
        isEventLess = true
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(peerView: PeerView, context: any AccountContextProtocol) {
        guard let peer = peerViewMainPeer(peerView) else {
            return
        }
        self.peer = peer
        if !loomFailed, loomHost == nil, loomPill == nil {
            loomHost = PeerInfoLoomPillHost(context: context, scrollTarget: { nil })
            if loomHost == nil, !loggedMissingLoom {
                loggedMissingLoom = true
                NSLog("BotProfileWidgetTitleBar: missing Loom environment for peer.info.pill")
            }
        }
        loomPill?.showAvatars(of: [peer], account: context.account)
        statusBadgeSize = PremiumStatusControl.controlSize(peer, false, left: false)
        let result = stringStatus(for: peerView, context: context)
        let title = NSMutableAttributedString(attributedString: result.title)
        title.addAttribute(.font, value: NSFont.medium(.text), range: title.range)
        title.addAttribute(.foregroundColor, value: theme.colors.text, range: title.range)
        let status: NSMutableAttributedString
        if let username = peer.addressName, !username.isEmpty {
            status = NSMutableAttributedString(string: "@" + username)
        } else {
            status = NSMutableAttributedString(attributedString: result.status)
        }
        status.addAttribute(.font, value: NSFont.normal(.small), range: status.range)
        status.addAttribute(.foregroundColor, value: theme.colors.grayText, range: status.range)
        let statusText: NSAttributedString? = status.length > 0 ? status : nil
        if self.title != title || self.status != statusText {
            self.title = title
            self.status = statusText
            measuredWidths = nil
        }
        accessibilityTitle = title.string
        needsLayout = true
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        guard let loomHost, let peer else { return }
        let textLeft = BotProfileWidgetTitleBar.contentPadding + BotProfileWidgetTitleBar.avatarSize + BotProfileWidgetTitleBar.avatarTextSpacing
        let limits = horizontalLimits?() ?? (minX: 0, maxX: size.width)
        let maxPill = max(BotProfileWidgetTitleBar.pillHeight, limits.maxX - limits.minX)
        let maxText = max(0, maxPill - textLeft - BotProfileWidgetTitleBar.textRightPadding)
        let badgeWidth = statusBadgeSize.map { $0.width + 4 } ?? 0
        let titleWidth = max(0, maxText - badgeWidth)
        if measuredWidths?.title != titleWidth || measuredWidths?.status != maxText {
            measuredWidths = (titleWidth, maxText)
            titleLayout = title.flatMap { PeerInfoLoomPillText.measure($0, width: titleWidth) }
            statusLayout = status.flatMap { PeerInfoLoomPillText.measure($0, width: maxText) }
        }
        let textWidth = max((titleLayout?.size.width ?? 0) + badgeWidth, statusLayout?.size.width ?? 0)
        let width = min(maxPill, ceil(textLeft + textWidth + BotProfileWidgetTitleBar.textRightPadding))
        let pillHeight = BotProfileWidgetTitleBar.pillHeight
        let pillFrame = NSMakeRect(floor(limits.minX), floor((size.height - pillHeight) / 2), width, pillHeight)
        let avatarFrame = NSMakeRect(BotProfileWidgetTitleBar.contentPadding, floor((pillHeight - BotProfileWidgetTitleBar.avatarSize) / 2), BotProfileWidgetTitleBar.avatarSize, BotProfileWidgetTitleBar.avatarSize)
        let titleHeight = titleLayout?.size.height ?? 0
        let statusHeight = statusLayout?.size.height ?? 0
        let top = floor((pillHeight - titleHeight - statusHeight) / 2)
        let titleFrame = NSMakeRect(textLeft, top, titleLayout?.size.width ?? 0, titleHeight)
        let statusFrame = NSMakeRect(textLeft, top + titleHeight, statusLayout?.size.width ?? 0, statusHeight)
        let badgeFrame = statusBadgeSize.map { NSMakeRect(textLeft + (titleLayout?.size.width ?? 0) + 2, top + 1, $0.width, $0.height) }

        let current: PeerInfoLoomPillView
        if let loomPill {
            current = loomPill
        } else {
            current = PeerInfoLoomPillView(frame: pillFrame.insetBy(dx: -PeerInfoLoomPillView.outset, dy: -PeerInfoLoomPillView.outset))
            current.onTap = { [weak self] in
                self?.openChat?()
            }
            current.showAvatars(of: [peer], account: loomHost.context.account)
            addSubview(current)
            loomPill = current
        }
        transition.updateFrame(view: current, frame: pillFrame.insetBy(dx: -PeerInfoLoomPillView.outset, dy: -PeerInfoLoomPillView.outset))
        let record = PeerInfoPillLoomLibrary.record(
            size: pillFrame.size,
            texts: [PeerInfoLoomPillText(layout: titleLayout, frame: titleFrame), PeerInfoLoomPillText(layout: statusLayout, frame: statusFrame)],
            images: [PeerInfoLoomPillImage(name: "avatar", image: nil, frame: avatarFrame, source: LoomPeerAvatars.name(peer.id))],
            glass: PeerInfoLoomPillGlass(radius: BotProfileWidgetTitleBar.pillHeight / 2, tint: nil, appearance: nil, shadow: true, tintAlpha: 0.4),
            fill: .clear, label: accessibilityTitle, outset: PeerInfoLoomPillView.outset,
            media: badgeFrame.map { [PeerInfoLoomPillImage(name: "status", image: nil, frame: $0, source: "peerStatus:\(peer.id.toInt64())")] } ?? [])
        if !current.update(record, host: loomHost) {
            NSLog("BotProfileWidgetTitleBar: failed to mount peer.info.pill")
            loomFailed = true
            current.removeFromSuperview()
            loomPill = nil
            self.loomHost = nil
        }
    }
}
