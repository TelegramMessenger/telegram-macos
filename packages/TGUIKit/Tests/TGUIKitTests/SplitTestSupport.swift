import AppKit
import LoomUI
@testable import TGUIKit

extension ViewController: @retroactive LoomSplitPane {
    public var splitPaneView: NSView { view }
    public var splitPaneIsLoaded: Bool { isLoaded() }
    public var splitPaneInsets: NSEdgeInsets { insets }
    public func splitPanePrepare(frame: NSRect) { _frameRect = frame }
    public func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
        setSlotInsets(leading: leading, trailing: trailing, relayout: relayout)
    }
    public func splitPaneWillAppear(_ animated: Bool) { viewWillAppear(animated) }
    public func splitPaneDidAppear(_ animated: Bool) { viewDidAppear(animated) }
    public func splitPaneWillDisappear(_ animated: Bool) { viewWillDisappear(animated) }
    public func splitPaneDidDisappear(_ animated: Bool) { viewDidDisappear(animated) }
    public func splitPaneSetOverlayMode(_ overlay: Bool) { (self as? TrailingOverlayAdaptable)?.setTrailingOverlayMode(overlay) }
    public func splitPaneDismissOverlay() { (self as? TrailingOverlayAdaptable)?.dismissTrailingOverlay() }
}

extension ViewController: @retroactive LoomSplitTrailingOwner {
    public var splitOwnerIsCovered: Bool {
        guard let navigation = navigationController, navigation.index(of: self) != nil else { return false }
        return navigation.controller !== self
    }
    public var splitOwnerNavigationMinY: CGFloat { navigationController?.view.frame.minY ?? 0 }
    public func splitTrailingHost(reservedWidth: CGFloat?) -> NSView? {
        guard let navigation = navigationController, navigation.index(of: self) != nil else { return nil }
        return navigation.trailingContentHost(for: self, reservedWidth: reservedWidth)
    }
}

extension LoomSplitView {
    func addController(controller: ViewController, proportion: SplitProportion) {
        add(pane: controller, proportion: LoomSplitProportion(min: proportion.min, max: proportion.max))
    }

    func insertController(controller: ViewController, proportion: SplitProportion, at index: Int) {
        insert(pane: controller, proportion: LoomSplitProportion(min: proportion.min, max: proportion.max), at: index)
    }

    func setTrailing(controller: ViewController?, width: CGFloat, minimumLeadingWidth: CGFloat, animated: Bool = false, overlayWhenNarrow: Bool = false, navigationOwner: ViewController? = nil) {
        setTrailing(pane: controller, width: width, minimumLeadingWidth: minimumLeadingWidth, animated: animated, overlayWhenNarrow: overlayWhenNarrow, owner: navigationOwner)
    }
}
