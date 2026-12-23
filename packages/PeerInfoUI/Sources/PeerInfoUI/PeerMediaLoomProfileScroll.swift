import LoomAppKit
import InputDataUI
import LoomUI; import Colors

final class PeerMediaLoomProfileScroll {
    private var observations: [ObjectIdentifier: () -> Void] = [:]
    var headerOverflow: CGFloat?

    var tabsHeight = PeerMediaLoomTabsBar.tabsHeight + PeerMediaLoomTabsBar.contentTabsInset * 2
    private var pageLayout: PeerMediaProfilePageLayout {
        PeerMediaProfilePageLayout(headerOverflow: headerOverflow, tabsHeight: tabsHeight)
    }

    deinit {
        for cancel in observations.values { cancel() }
    }

    func prepareInitialInsets(_ screen: LoomScreenController) {
        var insets = screen.pageInsets
        insets.top = pageLayout.topInset
        screen.pageInsets = insets
    }

    func prepare(_ view: LoomHost, table: LoomScreenController) {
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
            let stop = view.observeFrame { [weak self, weak view, weak table] in
                guard let view, let table else { return }
                self?.updateMask(view, table: table)
            }
            observations[key] = {
                stop()
                cancel()
            }
        }
        updateMask(view, table: table)
    }

    private func updateMask(_ view: LoomHost, table: LoomScreenController) {
        guard let layer = view.appKitView?.layer else { return }
        guard let top = pageLayout.maskTop(scrollOffset: table.pageOffset.y, blurEnabled: System.blurEnabled) else {
            if layer.mask != nil { layer.mask = nil }
            return
        }
        let frame = CGRect(x: 0, y: top, width: view.frame.width, height: max(0, view.frame.height - top))
        guard layer.mask?.frame != frame else { return }
        withoutLayerActions {
            let mask = layer.mask ?? CALayer()
            mask.backgroundColor = PlatformColor.black.cgColor
            mask.cornerRadius = PeerMediaProfilePageLayout.cornerRadius
            mask.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            mask.frame = frame
            if layer.mask == nil { layer.mask = mask }
        }
    }
}
