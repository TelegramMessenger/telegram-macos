import AppKit

public extension NSView {
    func restoreHierarchyDynamicContent() -> Void {
        for sub in self.subviews {
            if let sub = sub as? View, let resporeState = sub.dynamicContentStateForRestore {
                sub.isDynamicContentLocked = resporeState
                sub.dynamicContentStateForRestore = nil
            } else if let sub = sub as? DynamicContentLockable, let resporeState = sub.dynamicContentStateForRestore {
                sub.isDynamicContentLocked = resporeState
                sub.dynamicContentStateForRestore = nil
            }
            sub.restoreHierarchyDynamicContent()
        }
    }
    
    func disableHierarchyDynamicContent() -> Void {
        for sub in self.subviews {
            if let sub = sub as? View {
                sub.dynamicContentStateForRestore = sub.isDynamicContentLocked
                sub.isDynamicContentLocked = true
            } else if let sub = sub as? DynamicContentLockable {
                sub.dynamicContentStateForRestore = sub.isDynamicContentLocked
                sub.isDynamicContentLocked = true
            }
            sub.disableHierarchyDynamicContent()
        }
    }
}

extension TableRowView: DynamicContentLockable {}

extension TableView: LegacyVisibleRectScrollView {}

extension TableRowView: NativeAccessibilityRow {
    public var accessibilityParentForContent: Any {
        return isAccessibilityElement() ? accessibilityStandIn : (superview ?? self)
    }
}

extension TableView: NativeTooltipScrollView {
    public func observeTooltipAnchorScroll(_ update: @escaping () -> Void) -> () -> Void {
        let listener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { _ in update() })
        addScroll(listener: listener)
        return { [weak self] in self?.removeScroll(listener: listener) }
    }
}

extension TableView: LayoutTransitionResizable {
    public func resizeForLayoutTransition(to size: NSSize, duration: Double, timingFunction: CAMediaTimingFunctionName, completion: ((Bool) -> Void)?) {
        change(size: size, animated: true, duration: duration, timingFunction: timingFunction, completion: { completed in
            completion?(completed)
        })
        layer?.removeAnimation(forKey: "boundsOriginYAdditive")
    }
}
