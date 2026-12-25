import Foundation
import InputDataUI
import LoomUI
import PeerInfoLayout
import PlatformServices

final class PeerMediaLoomProfileScroll {
    private var observations: [ObjectIdentifier: () -> Void] = [:]
    var headerOverflow: CGFloat?

    var tabsHeight = PeerMediaLoomTabsBar.tabsHeight + PeerMediaLoomTabsBar.contentTabsInset * 2
    private var pageLayout: PeerMediaProfilePageLayout {
        PeerMediaProfilePageLayout(headerOverflow: headerOverflow, tabsHeight: tabsHeight, cornerRadius: PeerMediaLoomTabsBar.contentCornerRadius)
    }

    deinit {
        for cancel in observations.values { cancel() }
    }

    func prepareInitialInsets(_ page: LoomScreenController) {
        var insets = page.pageInsets
        insets.top = pageLayout.topInset
        page.pageInsets = insets
    }

    func prepare(_ page: LoomScreenController) {
        if let offset = pageLayout.preservedOffset(page.pageOffset.y, previousInset: page.pageInsets.top) {
            prepareInitialInsets(page)
            page.pageScroll(toY: offset)
        }
        let key = ObjectIdentifier(page)
        if observations[key] == nil {
            observations[key] = page.observePageScroll { [weak self, weak page] in
                if let page { self?.updateClip(page) }
            }
        }
        updateClip(page)
    }

    private func updateClip(_ page: LoomScreenController) {
        let layout = pageLayout
        page.pageClip = layout.maskTop(scrollOffset: page.pageOffset.y, blurEnabled: Platform.current.glass.blurEnabled)
            .map { LoomPageClip(top: $0, cornerRadius: layout.cornerRadius) }
    }
}
