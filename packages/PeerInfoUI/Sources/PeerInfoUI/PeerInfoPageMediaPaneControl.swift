import Foundation
import HostedRows
import InputDataUI
import PlatformServices
import LoomCore
import LoomUI
import PeerInfoLayout

final class PeerInfoPageMediaPaneControl: LoomHostProvider {
    private let paneScreen: LoomScreenController
    private weak var page: PeerInfoLoomPage?
    private weak var block: (any PeerMediaProfileBlock)?
    private var attachedPage = false
    private var scrollingInner = false
    private weak var paneItem: HostedRowItem?

    var nativeHost: LoomHost { paneScreen.view }
    var drawsOutsideFrame: Bool { true }

    init?(page: PeerInfoLoomPage, block: any PeerMediaProfileBlock) {
        guard let screen = block.profileScreen else { return nil }
        block.headerOverflow = PeerInfoMediaLayout.pane().dimension("inset")
        paneScreen = screen
        self.page = page
        self.block = block
        paneScreen.view.autoresizingMask = []
        block.currentMainPage = { [weak self] table, animated, updated in
            self?.attachPage(table, animated: animated, updated: updated)
        }
        block.paneOwner = ObjectIdentifier(self)
    }

    deinit {
        guard let block, block.paneOwner == ObjectIdentifier(self) else { return }
        block.paneOwner = nil
        paneScreen.platformView?.setAccessibilityElement(false)
        paneScreen.platformView?.setAccessibilityRole(nil)
        block.currentMainPage = nil
        block.mainTable?.pageExternalScroll = nil
        block.setProfileBlockVisible(false)
    }

    func update(_ slot: LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        guard let page, let item = page.item(media: slot.image), let pane = item as? PeerMediaBlockRowItem,
              let block, block === pane.controller else { return }
        paneItem = item
        paneScreen.view.isHidden = !pane.isMediaVisible
        if !attachedPage {
            attachedPage = true
            paneScreen.platformView?.setAccessibilityElement(true)
            paneScreen.platformView?.setAccessibilityRole(.group)
            block.mainTable?.platformView?.updateNow()
        }
    }

    func hosts(_ view: PlatformHost) -> Bool {
        attachedPage && view === paneScreen.view && view.parentHost != nil
    }

    var isPinned: Bool {
        guard let page, let paneItem, hosts(paneScreen.view) else { return false }
        return PeerInfoMediaLayout.pane(top: page.rectOf(item: paneItem).minY, offset: page.liveDocumentOffset.y)["pinned"]?.isTruthy == true
    }

    func outerLiveScrollStarted() {
        scrollingInner = false
    }

    func pin(animated: Bool = false) {
        guard let page, let pane = page.firstRow(of: PeerMediaBlockRowItem.self) else { return }
        page.peerInfoScroll(toY: PeerInfoMediaLayout.pane(top: page.rectOf(item: pane).minY).dimension("target"), animated: animated)
    }

    func outerScrolled() {
        guard let table = block?.mainTable else { return }
        if !isPinned, !scrollingInner, table.pageOffset.y != -table.pageInsets.top {
            table.pageScroll(toY: -table.pageInsets.top)
        }
        table.notifyPageScrolled()
    }

    private func attachPage(_ table: LoomScreenController?, animated: Bool, updated: Bool) {
        table?.scrollElasticity = .none
        if animated, !updated, isPinned {
            table?.pageScrollToTop(animated: true, completion: { _ in })
        } else if animated, updated, !isPinned {
            DispatchQueue.main.async { [weak self] in self?.pin(animated: true) }
        }
        table?.pageExternalScroll = { [weak self, weak table] in self?.handsOver($0, table, to: .outer) == true }
        page?.screen?.pageExternalScroll = { [weak self, weak table] in self?.handsOver($0, table, to: .inner) == true }
    }

    private func handsOver(_ event: PlatformInputEvent, _ table: LoomScreenController?, to target: PeerMediaPaneScroll.Target) -> Bool {
        guard let page, let block, let table, !paneScreen.view.isHidden else { return false }
        let scroll = PeerMediaPaneScroll(isPinned: isPinned, innerOffset: table.pageOffset.y + table.pageInsets.top, delta: event.scrollingDeltaY, holdsPane: block.unableToHide)
        scrollingInner = scroll.target == .inner
        if scroll.pinsOuter { pin() }
        guard scroll.target == target else { return false }
        (target == .inner ? table : page.screen)?.pageScrollWheel(with: event)
        return true
    }
}
