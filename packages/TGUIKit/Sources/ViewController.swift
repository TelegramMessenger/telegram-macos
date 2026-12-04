import Foundation
import SwiftSignalKit
import AppKit
import ColorPalette

open class ViewController: LoomController, LoomPopoverController, NativeDragController {
    public override init() {
        super.init()
        installLegacyPresentationAdapters()
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        installLegacyPresentationAdapters()
    }

    
    public struct StakeSettings {
        
        
        public let keepLeft: CGFloat
        public let straightMove: Bool
        public let keepIn: Bool
        public let keepTop: ()->CGFloat
        public var isCustom: Bool {
            if keepLeft > 0 {
                return true
            }
            if straightMove {
                return true
            }
            if keepIn {
                return true
            }
            if keepTop() > 0 {
                return true
            }
            return false
        }
        
        public init(keepLeft: CGFloat, keepTop: @escaping()->CGFloat, straightMove: Bool, keepIn: Bool) {
            self.keepLeft = keepLeft
            self.straightMove = straightMove
            self.keepIn = keepIn
            self.keepTop = keepTop
        }
        
        public static var `default`: StakeSettings {
            return .init(keepLeft: 0, keepTop: { 0 }, straightMove: false, keepIn: false)
        }
    }
    
    weak open var navigationController:NavigationViewController? {
        didSet {
            if navigationController != oldValue {
                updateNavigation(navigationController)
            }
        }
    }
    
    open func swapNavigationBar(leftView: BarView?, centerView: BarView?, rightView: BarView?, animation: NavigationBarSwapAnimation) {
        self.navigationController?.swapNavigationBar(leftView: leftView, centerView: centerView, rightView: rightView, animation: animation)
    }
    
    public var animationStyle:AnimationStyle = AnimationStyle(duration: 0.4, function:CAMediaTimingFunctionName.spring)
    public var bar:NavigationBarStyle = NavigationBarStyle(height: NavigationBarStyle.defaultHeight)

    /// Insets applied by the navigation container (or `SplitView`) when laying out
    /// this controller's view. The view is positioned at `(insets.left, insets.top)`
    /// and sized so that `insets.right` / `insets.bottom` of empty space remain on
    /// the trailing sides. Default is 5px on every side; controllers that should
    /// fill their container edge-to-edge (e.g. `ChatController`) assign `.zero`
    /// to this property in their init.
    public var insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

    public private(set) var containerContentInsets: NSEdgeInsets = NSEdgeInsets()

    open func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        containerContentInsets = insets
    }

    /// When this controller is placed in a `SplitView` that grants it the full
    /// container width (rather than its logical pane width), `slotLeadingInset`
    /// is the x coordinate where the original logical pane began. Controllers
    /// that host other controllers (e.g. `NavigationViewController`) use this
    /// to keep their content aligned with the split pane slot while the outer
    /// view spans the full container.
    private var coalescingSlotInsets = false

    public var slotLeadingInset: CGFloat = 0 {
        didSet {
            if !coalescingSlotInsets, slotLeadingInset != oldValue, isLoaded() {
                viewDidResized(view.frame.size)
            }
        }
    }

    public var slotTrailingInset: CGFloat = 0 {
        didSet {
            if !coalescingSlotInsets, slotTrailingInset != oldValue, isLoaded() {
                viewDidResized(view.frame.size)
            }
        }
    }

    public func setSlotInsets(leading: CGFloat, trailing: CGFloat, relayout: Bool = true) {
        let changed = slotLeadingInset != leading || slotTrailingInset != trailing
        guard changed else { return }
        coalescingSlotInsets = true
        slotLeadingInset = leading
        slotTrailingInset = trailing
        coalescingSlotInsets = false
        if relayout, isLoaded() {
            viewDidResized(view.frame.size)
        }
    }

    /// Corner radius applied to the per-controller `ControllerContainer` that
    /// wraps this controller in a `NavigationViewController`. Default is 20.
    /// Controllers nested inside an already-rounded outer container (e.g. the
    /// borderless GroupCall window) should override this to `0` so the inner
    /// container does not double-clip.
    open var containerCornerRadius: CGFloat { return 20 }

    open var wantsContainerGlass: Bool { return false }

    public var leftBarView:BarView!
    public var centerBarView:TitledBarView!
    public var rightBarView:BarView!
    
    public var popover:Popover?
    open var modal:Modal?
    
    open var barHeight: CGFloat {
        return bar.height
    }
    
    open var barIsReal: Bool {
        return false
    }

    open var usesPersistentToolbar: Bool {
        return false
    }

    open var persistentToolbarShowsOnlyHistoryControls: Bool {
        return false
    }

    open var persistentToolbarCenterView: BarView? {
        return nil
    }

    open var canReopenWithForward: Bool {
        return false
    }

    open func setTransitionBackgroundHidden(_ hidden: Bool) {
    }
    
    open var barPresentation: ControlStyle {
        return navigationButtonStyle
    }
    
    public var ableToNextController:(ViewController, @escaping(ViewController, Bool)->Void)->Void = { controller, f in
        f(controller, true)
    }
    
    open var redirectUserInterfaceCalls: Bool {
        return false
    }
    
    public var backgroundColor: NSColor {
        set {
            self.view.background = newValue
        }
        get {
            return self.view.background
        }
    }

    /// Background color applied to this controller's surrounding
    /// `ControllerContainer` (the rounded, navigation-bar-owning wrapper
    /// installed by `NavigationViewController`). Default is
    /// `presentation.colors.listBackground`. Controllers that want a
    /// transparent container (e.g. ChatController, which paints its own
    /// wallpaper) should override to `.clear`.
    open var backdorColor: NSColor {
        return presentation.colors.listBackground
    }
    
    open var enableBack:Bool {
        return false
    }
    
    open var isAutoclosePopover: Bool {
        return true
    }

    open var popoverBackgroundColor: NSColor {
        return presentation.colors.background
    }
    
    open func menuItems() -> [ContextMenuItem] {
        return []
    }
    open var isOnScreen: Bool {
        return self.navigationController?.controller == self && !hasModals()
    }
    
    open func executeReturn() -> Void {
        self.navigationController?.back()
    }
    
    open func measure(size:NSSize) {
        
    }
    
    open func updateNavigation(_ navigation:NavigationViewController?) {
        
    }
    
    open func navigationWillChangeController() {
        
    }
    
    open var sidebar:ViewController? {
        return nil
    }
    
    open var supportSwipes: Bool {
        return true
    }
    
    public let internalId:Int = Int(arc4random());
    
    open func updateLocalizationAndTheme(theme: PresentationTheme) {
        (view as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
      //  self.navigationController?.updateLocalizationAndTheme(theme: theme)
    }
    
    open override func loadView() -> Void {
        if !isLoaded() {
            
            leftBarView = getLeftBarViewOnce()
            centerBarView = getCenterBarViewOnce()
            rightBarView = getRightBarViewOnce()
            
            installView(defaultInitializer(), autoresizingMask: [.width, .height])
            viewDidLoad()
        }
    }
    
    open func requestUpdateBackBar() {
        if isLoaded(), let leftBarView = leftBarView as? BackNavigationBar {
            leftBarView.requestUpdate()
        }
        self.leftBarView.style = barPresentation
    }
    
    open func requestUpdateCenterBar() {
        setCenterTitle(defaultBarTitle)
        setCenterStatus(defaultBarStatus)
        self.centerBarView.style = barPresentation
    }
    open func requestUpdateRightBar() {
        self.rightBarView.style = barPresentation
    }
    
    
    open override func dismiss() {
        if navigationController?.controller === self {
            navigationController?.back()
        } 
    }
    

    
    public private(set) var bgMode: TableBackgroundMode?
    
    open func updateBackgroundColor(_ backgroundMode: TableBackgroundMode) {
        self.bgMode = backgroundMode
        switch backgroundMode {
        case .background, .gradient:
            backgroundColor = .clear
        case let .color(color):
            backgroundColor = color
        default:
            backgroundColor = presentation.colors.background
        }
        if let nav = navigationController {
            nav.existingContainerOf(self)?.updateBackgroundMode(backgroundMode)
        }
    }
    
    open func draggingExited() {
        
    }
    open func draggingEntered() {
        
    }
    
    open func focusSearch(animated: Bool, text: String? = nil) {
        
    }
    
    open func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        if isLoaded() {
            transition.updateFrame(view: self.view, frame: frame)
        }
    }

    open func updateFrame(_ frame: NSRect, inset: CGFloat, transition: ContainedViewLayoutTransition) {
        updateFrame(frame, transition: transition)
    }

    public private(set) var navigationHeaderOverflow: CGFloat = 0

    open func updateNavigationHeaderOverflow(_ overflow: CGFloat, transition: ContainedViewLayoutTransition) {
        self.navigationHeaderOverflow = overflow
    }

    open var extendsBehindNavigationHeaders: Bool { false }
    open var navigationBackdrop: NSView? { nil }
    open var prefersImmediateStackReplacement: Bool { false }

    open var absorbsNavigationHeaderOverflow: Bool {
        return false
    }
    
    open func getLeftBarViewOnce() -> BarView {
        return enableBack ? BackNavigationBar(self) : BarView(controller: self)
    }
    
    open var defaultBarTitle:String {
        return localizedString(self.className)
    }

    open var agentScreen: AgentScreen {
        let title = defaultBarTitle
        return AgentScreen(kind: AgentScreen.kind(of: self), title: title == localizedString(className) ? nil : title, visibleText: isLoaded() ? AgentScreen.visibleTexts(in: view) : [])
    }
    open var defaultBarStatus:String? {
        return nil
    }

    
    open func getCenterBarViewOnce() -> TitledBarView {
        return TitledBarView(controller: self, .initialize(string: defaultBarTitle, color: barPresentation.textColor, font: .medium(.title)))
    }
    
    open func setCenterTitle(_ text:String) {
        self.centerBarView.text = .initialize(string: text, color: barPresentation.textColor, font: .medium(.title))
        navigationController?.refreshPersistentToolbarTitle(for: self)
    }
    open func setCenterStatus(_ text: String?) {
        if let text = text {
            self.centerBarView.status = .initialize(string: text, color: barPresentation.grayTextColor, font: .normal(.text))
        } else {
            self.centerBarView.status = nil
        }
    }
    open func getRightBarViewOnce() -> BarView {
        return BarView(controller: self)
    }
    
    open var abolishWhenNavigationSame: Bool {
        return false
    }

    open var navigationIdentity: String {
        return className
    }
    
    open override func viewClass() ->AnyClass {
        return View.self
    }
    
    open func draggingItems(for pasteboard:NSPasteboard) -> [DragItem] {
        return []
    }
    
    open func readyToDetach() {

    }

    open var restoresFocusAfterNavigation: Bool { true }
    
    open func setToNextController(_ controller: ViewController, style: ViewControllerStyle) {
        
    }
    open func setToPreviousController(_ controller: ViewController, style: ViewControllerStyle) {
        
    }
    open var stake: StakeSettings {
        return .default
    }

    /// When `true`, push/pop/swipe transitions fully slide the previous
    /// controller out by `frame.width` (instead of the default 1/3 parallax).
    /// Override in controllers that should animate as a real full slide.
    open var fullSlideAnimation: Bool {
        return false
    }

    open weak var tied: ViewController?
    
    open func updateSwipingState(_ state: SwipeState, controller: ViewController, isPrevious: Bool) -> Void {
        
    }
    
    open var removeAfterDisapper:Bool {
        return false
    }
    
    open override func backKeyAction() -> KeyHandlerResult {
        if let event = Control.currentInteractionEvent, event.modifierFlags.contains(.shift), let textView = window?.firstResponder as? TextView, let layout = textView.textLayout, layout.selectedRange.range.max != 0 {
            layout.selectPrevChar()
            textView.needsDisplay = true
            return .invoked
        }
        return .rejected
    }
    
    open override func nextKeyAction() -> KeyHandlerResult {
        if let event = Control.currentInteractionEvent, event.modifierFlags.contains(.shift), let textView = window?.firstResponder as? TextView, let layout = textView.textLayout, layout.selectedRange.range.max != 0 {
            layout.selectNextChar()
            textView.needsDisplay = true
            return .invoked
        }
        return .invokeNext
    }
    
    open func didRemovedFromStack() -> Void {
        
    }
    
    open func scrollup(force: Bool = false) {
        
    }
    
    public override var bounds:NSRect {
        return isLoaded() ? self.view.bounds : NSMakeRect(0, 0, _frameRect.width, _frameRect.height - bar.height)
    }
    
    open var isOpaque: Bool {
        return true
    }
    
    func removeBackgroundCap() {
        for subview in view.subviews.reversed() {
            if let subview = subview as? BackgroundView, subview.isCopy {
                subview.removeFromSuperview()
            }
        }
    }
    
    open func backSettings() -> (String,CGImage?) {
        return (localizedString("Navigation.back"),#imageLiteral(resourceName: "Icon_NavigationBack").precomposed(barPresentation.foregroundColor))
    }
    
    open var popoverClass:AnyClass {
        return Popover.self
    }
    
    open func show(for control:Control, edge:NSRectEdge? = nil, inset:NSPoint = NSZeroPoint, static: Bool = false) -> Void {
        if popover == nil {
            self.popover = (self.popoverClass as! Popover.Type).init(controller: self, static: `static`, animationMode: .classic)
        }
        
        if let popover = popover {
            popover.show(for: control, edge: edge, inset: inset)
        }
    }
    
    open func closePopover() -> Void {
        self.popover?.hide()
    }
    
    open func invokeNavigation(action:NavigationModalAction) {
        _ = (self.ready.get() |> take(1) |> deliverOnMainQueue).start(next: { (ready) in
            action.close()
        })
    }
    
}


open class GenericViewController<T> : ViewController where T:NSView {
    public var genericView:T {
        return super.view as! T
    }
    
    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
    
    override open func loadView() -> Void {
        if !isLoaded() {
            
            leftBarView = getLeftBarViewOnce()
            centerBarView = getCenterBarViewOnce()
            rightBarView = getRightBarViewOnce()

            
            installView(initializer(), wantsLayer: true, autoresizingMask: [.width, .height])
        }
        viewDidLoad()
    }
    
    public var initializationRect: NSRect {
        return NSMakeRect(_frameRect.minX, _frameRect.minY, _frameRect.width - self.stake.keepLeft, _frameRect.height - bar.height)
    }
    

    open func initializer() -> T {
        let vz = T.self as NSView.Type
        //controller.bar.height
        return vz.init(frame: initializationRect) as! T
    }
    
}

public struct ModalHeaderData {
    public let title: String?
    public let subtitle: String?
    public let image: CGImage?
    public let handler: (()-> Void)?
    public let isCloseButton: Bool
    public let accessibilityLabel: String?
    public init(title: String? = nil, subtitle: String? = nil, image: CGImage? = nil, handler: (()->Void)? = nil, isCloseButton: Bool = true, accessibilityLabel: String? = nil) {
        self.accessibilityLabel = accessibilityLabel
        self.title = title
        self.image = image
        self.subtitle = subtitle
        self.handler = handler
        self.isCloseButton = isCloseButton
    }
}

public protocol ModalHeaderCaption: AnyObject {
    var view: View { get }
    func update(_ text: NSAttributedString, lineLimit: Int, alignment: NSTextAlignment)
    func measure(width: CGFloat)
}

public protocol ModalControllerHelper {
    var modalInteractions:ModalInteractions? { get }
}

open class ModalViewController : ViewController, ModalControllerHelper {
    
    public struct Theme {
        let text: NSColor
        let grayText: NSColor
        let background: NSColor
        let border: NSColor
        let accent: NSColor
        let grayForeground: NSColor
        let activeBackground: NSColor
        let activeBorder: NSColor
        let listBackground: NSColor
        let hideUnactiveText: Bool
        public init(text: NSColor = presentation.colors.text, grayText: NSColor = presentation.colors.grayText, background: NSColor = .clear, border: NSColor = presentation.colors.border, accent: NSColor = presentation.colors.accent, grayForeground: NSColor = presentation.colors.grayForeground, activeBackground: NSColor = presentation.colors.background, activeBorder: NSColor = presentation.colors.border, listBackground: NSColor = presentation.colors.listBackground, hideUnactiveText: Bool = false) {
            self.text = text
            self.hideUnactiveText = hideUnactiveText
            self.grayText = grayText
            self.background = background
            self.border = border
            self.accent = accent
            self.grayForeground = grayForeground
            self.activeBackground = activeBackground
            self.activeBorder = activeBorder
            self.listBackground = listBackground
        }
        public init(presentation: PresentationTheme) {
            self.text = presentation.colors.text
            self.grayText = presentation.colors.grayText
            self.background = presentation.colors.background
            self.border = presentation.colors.border
            self.accent = presentation.colors.accent
            self.grayForeground = presentation.colors.grayForeground
            self.activeBackground = presentation.colors.background
            self.activeBorder = presentation.colors.border
            self.listBackground = presentation.colors.listBackground
            self.hideUnactiveText = false
        }
    }
    
    
    open var modalTheme:Theme {
        return Theme()
    }
    
    open var hasBorder: Bool {
        return true
    }
    
    open var closable:Bool {
        return true
    }
    
    // use this only for modal progress. This is made specially for nsvisualeffect support.
    open var contentBelowBackground: Bool {
        return false
    }

    open var headerEdgeOnlyWhenActive: Bool {
        return false
    }
    
    open var shouldCloseAllTheSameModals: Bool {
        return true
    }
    
    open var background:NSColor {
        return NSColor(0x000000, 0.6)
    }
    
    open func didResizeView(_ size: NSSize, animated: Bool) -> Void {
        
    }
    
    open var isVisualEffectBackground: Bool {
        return false
    }
    
    open var isFullScreen:Bool {
        return false
    }
    
    open var cornerRadius: CGFloat {
        return 20
    }
    
    open var redirectMouseAfterClosing: Bool {
        return false
    }
    
    open var containerBackground: NSColor {
        return presentation.colors.background
    }
    
    open var dynamicSize:Bool {
        return false
    }
    
    open override func becomeFirstResponder() -> Bool? {
        return true
    }
    
 
    
    open func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat) -> ModalPresentationSurface? {
        nil
    }

    open func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat, chrome: ModalStandardChrome) -> ModalPresentationSurface? {
        nil
    }

    open var modalInteractions:ModalInteractions? {
        return nil
    }
    open var modalHeader: (left:ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        return nil
    }
    open func makeModalHeaderCaption() -> ModalHeaderCaption? {
        nil
    }
    
    open override var responderPriority: HandlerPriority {
        return .modal
    }
    
    open override func firstResponder() -> NSResponder? {
        return self.view
    }
    
    open func close(animationType: ModalAnimationCloseBehaviour = .common) {
        modal?.close(animationType: animationType)
    }

    open func modalBackgroundClick() {
        if closable { close() }
    }
    
    open var handleEvents:Bool {
        return true
    }
    
    open var handleAllEvents: Bool {
        return true
    }
    
    override open func loadView() -> Void {
        if !isLoaded() {
            
            installView(initializer(), autoresizingMask: [.width, .height])
        }
        viewDidLoad()
    }
    
    open func initializer() -> NSView {
        let vz = viewClass() as! NSView.Type
        return vz.init(frame: NSMakeRect(_frameRect.minX, _frameRect.minY, _frameRect.width, _frameRect.height - bar.height));
    }

}

open class ModalController : ModalViewController {
    public let controller: NavigationViewController
    public init(_ controller: NavigationViewController) {
        self.controller = controller
        super.init(frame: controller._frameRect)
        bar = .init(height: 0)
    }

    open override var agentScreen: AgentScreen {
        return controller.agentScreen
    }

    open override var handleEvents: Bool {
        return true
    }
    
    open override var modalInteractions: ModalInteractions? {
        return (self.controller.controller as? ModalControllerHelper)?.modalInteractions
    }
    
    open override func viewWillAppear(_ animated: Bool) {
        ViewControllerLifecycleHooks.willAppear?(self)
        self.controller.viewWillAppear(animated)
    }
    open override func viewWillDisappear(_ animated: Bool) {
        self.controller.viewWillDisappear(animated)
    }
    open override func viewDidAppear(_ animated: Bool) {
        ViewControllerLifecycleHooks.didAppear?(self)
        self.controller.viewDidAppear(animated)
    }
    open override func viewDidDisappear(_ animated: Bool) {
        self.controller.viewDidDisappear(animated)
        ViewControllerLifecycleHooks.didDisappear?(self)
    }
    open override func firstResponder() -> NSResponder? {
        return controller.controller.firstResponder()
    }
    
    open override func returnKeyAction() -> KeyHandlerResult {
        return controller.controller.returnKeyAction()
    }
    
    open override func escapeKeyAction() -> KeyHandlerResult {
        return controller.controller.escapeKeyAction()
    }

    open override var hasBorder: Bool {
        return false
    }
    
    open override var hasNextResponder: Bool {
        return true
    }
    
    open override func nextResponder() -> NSResponder? {
        return controller.controller.nextResponder()
    }
    
    open override func viewDidLoad() {
        super.viewDidLoad()
        ready.set(controller.controller.ready.get())
    }
    
    open override func becomeFirstResponder() -> Bool? {
        return nil
    }
    
    
    open override func loadView() {
        installView(controller.view)
        viewDidLoad()
    }
}


