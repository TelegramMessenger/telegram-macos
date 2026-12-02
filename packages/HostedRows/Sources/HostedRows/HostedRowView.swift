import AppKit
import AVFoundation
import LoomAppKit
import LoomNative
import SwiftSignalKit

private let hostedRowPressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryDeepClick)

public final class HostedRowFocusView: View {
    public var stableId: AnyHashable?
}

open class HostedRowView: NSTableRowView, CALayerDelegate {

    private var animatedView: HostedRowFocusView?

    private var longDisposable: MetaDisposable?
    private let animatableContentObserver = AnimatableContentObserver()

    public var dynamicContentStateForRestore: Bool? = nil

    public var isDynamicContentLocked: Bool = false {
        didSet {
            if isDynamicContentLocked != oldValue {
                viewDidUpdatedDynamicContent()
            }
        }
    }
    public var userInteractionEnabled: Bool = true {
        didSet {
            if userInteractionEnabled != oldValue {
                viewDidUpdatedInteractivity()
            }
        }
    }

    open func viewDidUpdatedInteractivity() {
    }
    open func viewDidUpdatedDynamicContent() {
        self._updateAnimatableContent()
    }

    open private(set) var item: HostedRowItem?
    private var menuDisposable: MetaDisposable?
    private var menuVersion: UInt64 = 0
    private var menuRequestActive = false

    open var border: BorderType?
    public var animates: Bool = true

    public private(set) var contextMenu: AppMenu?

    required public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        backgroundColor = .clear
        self.layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        autoresizingMask = []
        autoresizesSubviews = false
        pressureConfiguration = hostedRowPressureConfiguration
        appearance = presentation.appearance
    }

    open func updateColors() {
        self.layer?.backgroundColor = backdorColor.cgColor
    }

    open var backdorColor: NSColor {
        if let item = self.item {
            return item.backdorColor
        }
        return presentation.colors.background
    }

    open var borderColor: NSColor {
        if let item = self.item {
            return item.borderColor
        }
        return presentation.colors.border
    }

    open override func draw(_ dirtyRect: NSRect) {
    }

    open override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled && item?.accessibilityHasContent == true && item?.accessibilityIsSpacer != true
    }

    open override func accessibilityRole() -> NSAccessibility.Role? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityRole()
        }
        return item?.accessibilityRole ?? .group
    }

    open override func accessibilityIsIgnored() -> Bool {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityIsIgnored()
        }
        return !isAccessibilityElement()
    }

    public private(set) lazy var accessibilityStandIn = HostedRowAccessibilityElement(view: self)

    open override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let hit = super.accessibilityHitTest(point)
        guard TGUIKitAccessibility.isEnabled, (hit as AnyObject?) === self else {
            return hit
        }
        return isAccessibilityElement() ? accessibilityStandIn : superview
    }

    open override var accessibilityFocusedUIElement: Any? {
        let focused = super.accessibilityFocusedUIElement
        guard TGUIKitAccessibility.isEnabled, (focused as AnyObject?) === self else {
            return focused
        }
        return accessibilityStandIn
    }

    open override func accessibilityParent() -> Any? {
        if TGUIKitAccessibility.isEnabled, let table = superview as? NSTableView {
            return table
        }
        return super.accessibilityParent()
    }

    open override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return nil
        }
        if item?.accessibilityIsSpacer == true {
            return []
        }
        if let item = item, !item.accessibilityIncludesChildren, isAccessibilityElement() {
            return []
        }
        let children = TGUIKitAccessibility.inReadingOrder(NSAccessibility.unignoredChildren(from: subviews))
        guard isAccessibilityElement() else {
            return children
        }
        return TGUIKitAccessibility.removingRepeatedText(children, spoken: [accessibilityLabel(), accessibilityValue() as? String])
    }

    open override func accessibilityLabel() -> String? {
        return item?.accessibilitySpokenLabel
    }

    open override func isAccessibilitySelected() -> Bool {
        return item?.accessibilityIsSelected ?? false
    }

    open override func accessibilityValue() -> Any? {
        return item?.accessibilitySpokenValue
    }

    open override func accessibilityHelp() -> String? {
        return item?.accessibilityHelp
    }

    open override func isAccessibilityEnabled() -> Bool {
        return item?.accessibilityIsEnabled ?? true
    }

    open override func accessibilityPerformPress() -> Bool {
        return item?.accessibilityPerformPress() ?? false
    }

    open override func accessibilityPerformIncrement() -> Bool {
        return item?.accessibilityPerformIncrement() ?? false
    }

    open override func accessibilityPerformDecrement() -> Bool {
        return item?.accessibilityPerformDecrement() ?? false
    }

    open override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformIncrement) || selector == #selector(accessibilityPerformDecrement) {
            return TGUIKitAccessibility.isEnabled && item?.accessibilityIsAdjustable == true
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    open override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let item = item else {
            return nil
        }
        let own = item.accessibilityCustomActions ?? []
        guard TGUIKitAccessibility.isEnabled, !item.accessibilityIncludesChildren, isAccessibilityElement() else {
            return own.isEmpty ? nil : own
        }
        let names = Set(own.map { $0.name })
        let hidden = hiddenControlActions().filter { !names.contains($0.name) }
        let result = own + hidden
        return result.isEmpty ? nil : result
    }

    public func accessibilityPressPrimaryControl() -> Bool {
        let rowArea = bounds.width * bounds.height
        guard rowArea > 0 else {
            return false
        }
        var stack: [NSView] = subviews.reversed()
        while let view = stack.popLast() {
            if view.isHidden {
                continue
            }
            if let control = view as? Control, !(control is TextView), control.hasHandlers, control.userInteractionEnabled, control.isEnabled, control.frame.width * control.frame.height >= rowArea * 0.5 {
                return control.accessibilityPerformPress()
            }
            stack.append(contentsOf: view.subviews.reversed())
        }
        return false
    }

    private func hiddenControlActions() -> [NSAccessibilityCustomAction] {
        var result: [NSAccessibilityCustomAction] = []
        var seen: Set<String> = []
        let rowArea = bounds.width * bounds.height
        let rowLabel = accessibilityLabel()
        let rowIsToggle = item?.accessibilityToggleState != nil && [NSAccessibility.Role.checkBox, .radioButton].contains(item?.accessibilityRole)
        var stack: [NSView] = subviews.reversed()
        while let view = stack.popLast() {
            if view.isHidden {
                continue
            }
            if let textView = view as? TextView {
                for link in textView.accessibilityLinkElements where link.text != rowLabel && !seen.contains(link.text) {
                    seen.insert(link.text)
                    result.append(NSAccessibilityCustomAction(name: link.text, handler: { [weak link] in
                        return link?.accessibilityPerformPress() ?? false
                    }))
                }
            }
            if let control = view as? Control, !(control is TextView), control.isAccessibilityElement(), control.userInteractionEnabled, control.isEnabled {
                let area = control.frame.width * control.frame.height
                if rowArea > 0, area >= rowArea * 0.8 {
                    stack.append(contentsOf: view.subviews.reversed())
                    continue
                }
                var name = control.accessibilityLabel() ?? ""
                if name.isEmpty, control.accessibilityRole() == .checkBox {
                    if rowIsToggle {
                        continue
                    }
                    name = localizedString("VoiceOver.Common.Toggle")
                }
                if name == rowLabel {
                    continue
                }
                if !name.isEmpty, !seen.contains(name) {
                    seen.insert(name)
                    result.append(NSAccessibilityCustomAction(name: name, handler: { [weak control] in
                        return control?.accessibilityPerformPress() ?? false
                    }))
                }
                continue
            }
            stack.append(contentsOf: view.subviews.reversed())
        }
        return result
    }

    open override func accessibilityPerformShowMenu() -> Bool {
        guard let window = window, item != nil else {
            return false
        }
        let point = convert(NSMakePoint(bounds.midX, bounds.midY), to: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
            return false
        }
        showContextMenu(event)
        return true
    }

    open func draw(_ layer: CALayer, in ctx: CGContext) {
        if let border = border {
            ctx.setFillColor(borderColor.cgColor)
            if border.contains(.Top) {
                ctx.fill(NSMakeRect(0, frame.height - .borderSize, frame.width, .borderSize))
            }
            if border.contains(.Bottom) {
                ctx.fill(NSMakeRect(0, 0, frame.width, .borderSize))
            }
            if border.contains(.Left) {
                ctx.fill(NSMakeRect(0, 0, .borderSize, frame.height))
            }
            if border.contains(.Right) {
                ctx.fill(NSMakeRect(frame.width - .borderSize, 0, .borderSize, frame.height))
            }
        }
    }

    open func interactionContentView(for innerId: AnyHashable, animateIn: Bool) -> NSView {
        return self
    }
    open func interactionControllerDidFinishAnimation(interactive: Bool, innerId: AnyHashable) {
    }
    open func addAccesoryOnCopiedView(innerId: AnyHashable, view: NSView) {
    }
    open func videoTimebase(for innerId: AnyHashable) -> CMTimebase? {
        return nil
    }
    open func applyTimebase(for innerId: AnyHashable, timebase: CMTimebase?) {
    }

    open func nextResponder() -> NSResponder? {
        return nil
    }

    open var firstResponder: NSResponder? {
        return self
    }

    open override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateMouse(animated: true)
    }
    open override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateMouse(animated: true)
    }
    open override func mouseExited(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateMouse(animated: true)
    }

    open override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) && event.clickCount == 1 {
            showContextMenu(event)
        } else {
            if event.clickCount == 2 {
                doubleClick(in: convert(event.locationInWindow, from: nil))
                return
            }
            super.mouseDown(with: event)
        }
    }

    private var lastPressureEventStage = 0

    open override func pressureChange(with event: NSEvent) {
        super.pressureChange(with: event)

        if event.stage >= 1 && event.stage != lastPressureEventStage {
            if longDisposable == nil {
                longDisposable = MetaDisposable()
            }
            longDisposable?.set(delaySignal(0.5).start(completed: { [weak self] in
                if let strongSelf = self {
                    if NSEvent.pressedMouseButtons & (1 << 0) != 0 {
                        if strongSelf.window?.mouseLocationOutsideOfEventStream == event.locationInWindow {
                            strongSelf.forceClick(in: strongSelf.convert(event.locationInWindow, from: nil))
                        }
                    }
                }
            }))
        }

        if event.stage < 1 {
            longDisposable?.set(nil)
        }

        if event.stage == 2 && lastPressureEventStage < 2 {
            longDisposable?.set(nil)
            forceClick(in: convert(event.locationInWindow, from: nil))
        }
        lastPressureEventStage = event.stage
    }

    open override func rightMouseDown(with event: NSEvent) {
        if mouseInside() {
            showContextMenu(event)
        }
    }

    open func doubleClick(in location: NSPoint) -> Void {
    }

    open func forceClick(in location: NSPoint) {
    }

    open func canMultiselectTextIn(_ location: NSPoint) -> Bool {
        return true
    }

    open func convertWindowPointToContent(_ point: NSPoint) -> NSPoint {
        return convert(point, from: nil)
    }

    open func canAnimateUpdate(_ item: HostedRowItem) -> Bool {
        return true
    }

    open func applyResizeAnchor(_ anchor: HostedRowResizeAnchor, transition: ContainedViewLayoutTransition) {
    }

    private func cancelMenuRequest() {
        guard menuRequestActive else { return }
        menuVersion &+= 1
        menuRequestActive = false
        menuDisposable?.set(nil)
    }

    open func showContextMenu(_ event: NSEvent) {
        menuVersion &+= 1
        let version = menuVersion
        menuRequestActive = true
        contextMenu = nil
        menuDisposable?.set(nil)
        guard menuVersion == version else { return }
        guard let item = item else {
            menuRequestActive = false
            return
        }
        if menuDisposable == nil {
            menuDisposable = MetaDisposable()
        }
        let location = convertWindowPointToContent(event.locationInWindow)
        guard menuVersion == version else { return }
        let items = item.menuItems(in: location) |> deliverOnMainQueue |> take(1)
        guard menuVersion == version else { return }
        let addition = item.menuAdditionView
        let side = item.menuSideView
        guard menuVersion == version else { return }
        let disposable = combineLatest(queue: .mainQueue(), items, addition, side).start(next: { [weak self, weak item] items, topWindow, sideWindow in
            guard let self = self, let item = item, self.menuVersion == version else { return }
            let menu = ContextMenu(presentation: item.menuPresentation)
            guard self.menuVersion == version else { return }
            menu.topWindow = topWindow
            menu.sideWindow = sideWindow
            for item in items {
                menu.addItem(item)
            }
            let appMenu = AppMenu(menu: menu)
            menu.onShow = { [weak self, weak appMenu] _ in
                guard let self = self, let appMenu = appMenu, self.contextMenu === appMenu else { return }
                self.onShowContextMenu()
            }
            menu.onClose = { [weak self, weak appMenu] in
                guard let self = self, let appMenu = appMenu, self.contextMenu === appMenu else { return }
                self.contextMenu = nil
                self.cancelMenuRequest()
                if self.contextMenu == nil {
                    self.onCloseContextMenu()
                }
            }
            self.contextMenu = appMenu
            appMenu.show(event: event, view: self)
        }, completed: { [weak self] in
            guard let self = self, self.menuVersion == version else { return }
            self.menuRequestActive = false
        })
        if menuVersion == version {
            menuDisposable?.set(disposable)
        } else {
            disposable.dispose()
        }
    }

    open override func menu(for event: NSEvent) -> NSMenu? {
        return nil
    }

    open func onShowContextMenu() -> Void {
        self.layer?.setNeedsDisplay()
        updateColors()
    }

    open func onCloseContextMenu() -> Void {
        self.layer?.setNeedsDisplay()
        updateColors()
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open func updateMouse(animated: Bool) {
    }

    public var isInsertionAnimated: Bool {
        if let layer = layer?.presentation(), layer.animation(forKey: "position") != nil {
            return true
        }
        return false
    }

    public var rect: NSRect {
        if let layer = layer?.presentation(), layer.animation(forKey: "position") != nil {
            let rect = NSMakeRect(layer.position.x, layer.position.y, frame.width, frame.height)
            return rect
        }
        return frame
    }

    override public static var isCompatibleWithResponsiveScrolling: Bool {
        return true
    }

    open override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        _updateListeners()
        _updateAnimatableContent()
    }

    open override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    deinit {
        longDisposable?.dispose()
        menuDisposable?.dispose()
        NotificationCenter.default.removeObserver(self)
    }

    open override func copy() -> Any {
        let view: View = View(frame: bounds)
        view.backgroundColor = self.backdorColor
        return view
    }

    open func onInsert(_ animation: NSTableView.AnimationOptions, appearAnimated: Bool) {
    }

    open func set(item: HostedRowItem, animated: Bool = false) -> Void {
        let cancelRequest = menuRequestActive && self.item?.stableId != item.stableId
        self.item = item
        if cancelRequest {
            cancelMenuRequest()
        }
        guard self.item === item else { return }
        updateColors()
        self._updateAnimatableContent()
    }

    open func focusAnimation(_ innerId: AnyHashable?, text: String?) {
        if animatedView == nil {
            self.animatedView = HostedRowFocusView(frame: bounds)
            self.animatedView?.isEventLess = true
            self.addSubview(animatedView!)
            animatedView?.backgroundColor = presentation.colors.focusAnimationColor
            animatedView?.layer?.opacity = 0
        }
        animatedView?.stableId = item?.stableId

        let animation: CABasicAnimation = makeSpringAnimation("opacity")

        animation.fromValue = animatedView?.layer?.presentation()?.opacity ?? 0
        animation.toValue = 0.5
        animation.autoreverses = true
        animation.isRemovedOnCompletion = true
        animation.fillMode = CAMediaTimingFillMode.forwards

        animation.delegate = CALayerAnimationDelegate(completion: { [weak self] completed in
            if completed {
                self?.animatedView?.removeFromSuperview()
                self?.animatedView = nil
            }
        })
        animation.isAdditive = false

        animatedView?.layer?.add(animation, forKey: "opacity")
    }

    open func focusAnimation(_ innerId: AnyHashable?, text: String?, range: NSRange?) {
        focusAnimation(innerId, text: text)
    }

    open var interactableView: NSView {
        return self
    }

    open func shakeView() {
    }

    open func mouseInside() -> Bool {
        return super._mouseInside()
    }

    open func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
    }

    @objc private func _updateAnimatableContent() {
        self.updateAnimatableContent()
    }

    open func updateAnimatableContent() {
    }

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelMenuRequest()
        }
        _updateListeners()
        _updateAnimatableContent()
    }

    private func _updateListeners() {
        animatableContentObserver.update(for: self, target: self, selector: #selector(_updateAnimatableContent), options: [.contentBounds, .documentFrame, .ownFrame])
    }

    open override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        NSCursor.arrow.set()
    }
}

extension HostedRowView: DynamicContentLockable {}

public final class HostedRowAccessibilityElement: NSAccessibilityElement {
    private weak var view: HostedRowView?

    init(view: HostedRowView) {
        self.view = view
        super.init()
    }

    override public func isAccessibilityElement() -> Bool {
        return view?.isAccessibilityElement() ?? false
    }

    override public func accessibilityRole() -> NSAccessibility.Role? {
        return view?.accessibilityRole()
    }

    override public func accessibilitySubrole() -> NSAccessibility.Subrole? {
        return view?.accessibilitySubrole()
    }

    override public func accessibilityRoleDescription() -> String? {
        return view?.accessibilityRoleDescription()
    }

    override public func accessibilityLabel() -> String? {
        return view?.accessibilityLabel()
    }

    override public func accessibilityTitle() -> String? {
        return view?.accessibilityTitle()
    }

    override public func accessibilityValue() -> Any? {
        return view?.accessibilityValue()
    }

    override public func accessibilityHelp() -> String? {
        return view?.accessibilityHelp()
    }

    override public func isAccessibilityEnabled() -> Bool {
        return view?.isAccessibilityEnabled() ?? false
    }

    override public func isAccessibilitySelected() -> Bool {
        return view?.isAccessibilitySelected() ?? false
    }

    override public func accessibilityFrame() -> NSRect {
        return view?.accessibilityFrame() ?? .zero
    }

    override public func accessibilityParent() -> Any? {
        return view?.superview
    }

    override public func accessibilityWindow() -> Any? {
        return view?.window
    }

    override public func accessibilityTopLevelUIElement() -> Any? {
        return view?.window
    }

    override public func accessibilityChildren() -> [Any]? {
        return view?.accessibilityChildren()
    }

    override public func accessibilityIndex() -> Int {
        guard let view, let table = view.superview as? NSTableView else {
            return 0
        }
        return max(0, table.row(for: view))
    }

    override public func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        return view?.accessibilityCustomActions()
    }

    override public func isAccessibilityFocused() -> Bool {
        return view?.isAccessibilityFocused() ?? false
    }

    override public func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        view?.setAccessibilityFocused(accessibilityFocused)
    }

    override public func accessibilityPerformPress() -> Bool {
        return view?.accessibilityPerformPress() ?? false
    }

    override public func accessibilityPerformShowMenu() -> Bool {
        return view?.accessibilityPerformShowMenu() ?? false
    }

    override public func accessibilityPerformIncrement() -> Bool {
        return view?.accessibilityPerformIncrement() ?? false
    }

    override public func accessibilityPerformDecrement() -> Bool {
        return view?.accessibilityPerformDecrement() ?? false
    }

    override public func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformIncrement) || selector == #selector(accessibilityPerformDecrement) {
            return view?.isAccessibilitySelectorAllowed(selector) ?? false
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let view else {
            return nil
        }
        let hit = view.accessibilityHitTest(point)
        return (hit as AnyObject?) === view ? self : hit
    }
}

extension HostedRowView: NativeAccessibilityRow {
    public var accessibilityParentForContent: Any {
        return isAccessibilityElement() ? accessibilityStandIn : (superview ?? self)
    }
}
