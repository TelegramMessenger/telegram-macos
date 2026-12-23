import Cocoa
import InputDataUI
import LoomAppKit; import Colors

final class PeerMediaLoomProfileScroll {
    private var observations: [ObjectIdentifier: () -> Void] = [:]
    var headerOverflow: CGFloat?

    var tabsHeight = PeerMediaLoomTabsBar.tabsHeight + PeerMediaLoomTabsBar.contentTabsInset * 2
    private var pageLayout: PeerMediaProfilePageLayout {
        PeerMediaProfilePageLayout(headerOverflow: headerOverflow.map(Double.init), tabsHeight: Double(tabsHeight))
    }

    deinit {
        for cancel in observations.values { cancel() }
    }

    func prepareInitialInsets(_ screen: LoomScreenController) {
        var insets = screen.pageInsets
        insets.top = pageLayout.topInset
        screen.pageInsets = insets
    }

    func prepare(_ view: NSView, table: LoomScreenController) {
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
            observations[key] = {
                NotificationCenter.default.removeObserver(frame)
                cancel()
            }
        }
        updateMask(view, table: table)
    }

    private func updateMask(_ view: NSView, table: LoomScreenController) {
        guard let layer = view.layer else { return }
        guard let top = pageLayout.maskTop(scrollOffset: Double(table.pageOffset.y), blurEnabled: System.blurEnabled) else {
            if layer.mask != nil { layer.mask = nil }
            return
        }
        let frame = NSRect(x: 0, y: CGFloat(top), width: view.frame.width, height: max(0, view.frame.height - CGFloat(top)))
        guard layer.mask?.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = layer.mask ?? CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        mask.cornerRadius = CGFloat(PeerMediaProfilePageLayout.cornerRadius)
        mask.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        mask.frame = frame
        if layer.mask == nil {
            layer.mask = mask
        }
        CATransaction.commit()
    }
}
