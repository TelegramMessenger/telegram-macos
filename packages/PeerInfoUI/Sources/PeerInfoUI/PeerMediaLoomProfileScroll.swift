import Cocoa
import InputDataUI
import InlineStickerLayer
import TGUIKit

final class PeerMediaLoomProfileScroll {
    private var observations: [ObjectIdentifier: [NSObjectProtocol]] = [:]
    private var scrollObservations: [ObjectIdentifier: () -> Void] = [:]
    var headerOverflow: CGFloat?

    private var pageLayout: PeerMediaProfilePageLayout {
        PeerMediaProfilePageLayout(headerOverflow: headerOverflow, tabsHeight: GlassTabsView.height + PeerMediaLoomTabsBar.contentTabsInset * 2)
    }

    deinit {
        for tokens in observations.values {
            for token in tokens { NotificationCenter.default.removeObserver(token) }
        }
        for cancel in scrollObservations.values { cancel() }
    }

    func prepareInitialInsets(_ screen: LoomScreenController) {
        var insets = screen.pageInsets
        insets.top = pageLayout.topInset
        screen.pageInsets = insets
    }

    func prepare(_ view: NSView, table: PageScrollable) {
        let inset = pageLayout.topInset
        let previous = table.pageInsets
        if previous.top != inset {
            let offset = table.pageOffset.y + previous.top
            table.pageInsets = NSEdgeInsets(top: inset, left: previous.left, bottom: previous.bottom, right: previous.right)
            table.pageScroll(toY: offset - inset)
        }
        let key = ObjectIdentifier(view)
        if observations[key] == nil, let cancel = table.observePageScroll({ [weak self, weak view, weak table] in
            guard let view, let table else { return }
            self?.updateMask(view, table: table)
        }) {
            let frame = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil) { [weak self, weak view, weak table] _ in
                guard let view, let table else { return }
                self?.updateMask(view, table: table)
            }
            observations[key] = [frame]
            scrollObservations[key] = cancel
        }
        updateMask(view, table: table)
    }

    private func updateMask(_ view: NSView, table: PageScrollable) {
        guard let layer = view.layer else { return }
        guard let top = pageLayout.maskTop(scrollOffset: table.pageOffset.y, blurEnabled: System.blurEnabled) else {
            if layer.mask != nil { layer.mask = nil }
            return
        }
        let frame = NSRect(x: 0, y: top, width: view.frame.width, height: max(0, view.frame.height - top))
        guard layer.mask?.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = layer.mask ?? CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        mask.cornerRadius = PeerMediaProfilePageLayout.cornerRadius
        mask.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        mask.frame = frame
        if layer.mask == nil {
            layer.mask = mask
        }
        CATransaction.commit()
    }
}
