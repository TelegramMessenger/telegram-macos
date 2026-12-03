import AppKit
import SwiftSignalKit

public enum ViewControllerLifecycleHooks {
    public static var willAppear: ((LoomController) -> Void)?
    public static var didAppear: ((LoomController) -> Void)?
    public static var didDisappear: ((LoomController) -> Void)?
    public static var didDeinit: ((ObjectIdentifier) -> Void)?
}

public protocol LoomControllerHost: AnyObject {
    var view: NSView { get }
    var window: Window? { get }
    var ready: Promise<Bool> { get }
    var viewOnStage: Signal<Bool, NoError> { get }
    func loadViewIfNeeded(_ frame: NSRect)
    func viewWillAppear(_ animated: Bool)
    func viewDidAppear(_ animated: Bool)
    func viewWillDisappear(_ animated: Bool)
    func viewDidDisappear(_ animated: Bool)
    func firstResponder() -> NSResponder?
    func nextResponder() -> NSResponder?
    var responderPriority: HandlerPriority { get }
    func escapeKeyAction() -> KeyHandlerResult
    func returnKeyAction() -> KeyHandlerResult
    func invokeNavigationBack() -> Bool
    func dismiss()
}

open class LoomController: NSObject, LoomControllerHost {
    public var analyticsScreenId: String?
    public var analyticsPeerType: String?

    public var _window: Window?

    private var _view: NSView?
    private weak var appearanceWindow: Window?
    public var _frameRect: NSRect

    public var atomicSize:Atomic<NSSize> = Atomic(value:NSZeroSize)

    public var onDeinit: (()->Void)? = nil

    public var widthOnDisappear: CGFloat?

    private let _ready = Promise<Bool>()
    open var ready: Promise<Bool> {
        return self._ready
    }
    public var didSetReady:Bool = false

    public let isKeyWindow:Promise<Bool> = Promise(false)

    private let _viewOnState: ValuePromise<Bool> = .init(false, ignoreRepeated: true)
    public var viewOnStage: Signal<Bool, NoError> {
        return _viewOnState.get()
    }

    open var view:NSView {
        get {
            if(_view == nil) {
                loadView();
            }

            return _view!;
        }

    }

    public override init() {
        _frameRect = NSZeroRect
        super.init()
    }

    public init(frame frameRect:NSRect) {
        _frameRect = frameRect;
    }

    open func readyOnce() -> Void {
        if !didSetReady {
            didSetReady = true
            ready.set(.single(true))
        }
    }

    @objc private func viewFrameChanged(_ notification:Notification) {
        if atomicSize.with({ $0 != frame.size}) {
            viewDidResized(frame.size)
        }
    }
    open func viewDidResized(_ size:NSSize) {
        _ = atomicSize.swap(size)
    }

    open func invokeNavigationBack() -> Bool {
        return true
    }

    public func loadViewIfNeeded(_ frame:NSRect = NSZeroRect) -> Void {

         guard _view != nil else {
            if !NSIsEmptyRect(frame) {
                _frameRect = frame
            }
            self.loadView()

            return
        }
    }

    open func viewDidLoad() -> Void {
        viewDidResized(view.frame.size)
    }

    open func viewWillAppear(_ animated:Bool) -> Void {
        ViewControllerLifecycleHooks.willAppear?(self)
        _viewOnState.set(true)
    }

    deinit {
        let currentWindow = window
        currentWindow?.removeObserver(for: self)
        currentWindow?.removeAllHandlers(for: self)
        if let appearanceWindow = appearanceWindow, appearanceWindow !== currentWindow {
            appearanceWindow.removeObserver(for: self)
            appearanceWindow.removeAllHandlers(for: self)
        }
        NotificationCenter.default.removeObserver(self)
        assert(Thread.isMainThread)
        self.onDeinit?()
        ViewControllerLifecycleHooks.didDeinit?(ObjectIdentifier(self))
    }

    open func viewWillDisappear(_ animated:Bool) -> Void {
        widthOnDisappear = frame.width
        let window = self.window ?? appearanceWindow

        if canBecomeResponder {
            window?.removeObserver(for: self)
        }
        if hasNextResponder {
            window?.remove(object: self, for: .Tab)
        }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        isKeyWindow.set(.single(false))
        _viewOnState.set(false)
    }

    public func isLoaded() -> Bool {
        return _view != nil
    }

    open func viewDidAppear(_ animated:Bool) -> Void {
        ViewControllerLifecycleHooks.didAppear?(self)
        appearanceWindow = window

        if hasNextResponder {
            self.window?.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let `self` = self else {return .rejected}

                _ = self.window?.makeFirstResponder(self.nextResponder())

                return .invoked
            }, with: self, for: .Tab, priority: responderPriority)
        }

        if canBecomeResponder {
            self.window?.set(responder: {[weak self] () -> NSResponder? in
                return self?.firstResponder()
            }, with: self, priority: responderPriority)

            if let become = becomeFirstResponder(), become == true {
                self.window?.applyResponderIfNeeded()
            } else {
                _ = self.window?.makeFirstResponder(self.window?.firstResponder)
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: window)
        if let window = window {
            isKeyWindow.set(.single(window.isKeyWindow))
        }

        func findTableView(in view: NSView) -> Void {
            for subview in view.subviews {
                if subview is NSTableView {
                    if !subview.inLiveResize {
                        subview.viewDidEndLiveResize()
                    }
                } else if !subview.subviews.isEmpty {
                    findTableView(in: subview)
                }
            }
        }
        if let widthOnDisappear = widthOnDisappear, frame.width != widthOnDisappear {
            findTableView(in: view)
        }
    }

    @objc open func windowDidBecomeKey() {
        isKeyWindow.set(.single(true))
    }

    @objc open func windowDidResignKey() {
        isKeyWindow.set(.single(false))
    }

    open var canBecomeResponder: Bool {
        return true
    }

    open func escapeKeyAction() -> KeyHandlerResult {
        return .rejected
    }

    open func returnKeyAction() -> KeyHandlerResult {
        return .rejected
    }

    open func viewDidDisappear(_ animated:Bool) -> Void {
        ViewControllerLifecycleHooks.didDisappear?(self)
    }

    open func becomeFirstResponder() -> Bool? {

        return false
    }

    open var window:Window? {
        return _window ?? _view?.window as? Window
    }

    open func firstResponder() -> NSResponder? {
        return nil
    }

    open func nextResponder() -> NSResponder? {
        return nil
    }

    open var hasNextResponder: Bool {
        return false
    }

    open var responderPriority:HandlerPriority {
        return .low
    }

    public var frame:NSRect {
        get {
            return isLoaded() ? self.view.frame : _frameRect
        }
        set {
            self.view.frame = newValue
        }
    }
    public func addSubview(_ subview:NSView) -> Void {
        self.view.addSubview(subview)
    }

    public func removeFromSuperview() ->Void {
        if isLoaded() {
            self.view.removeFromSuperview()
        }
    }

    open var bounds: NSRect {
        return isLoaded() ? view.bounds : NSRect(origin: .zero, size: _frameRect.size)
    }

    open func loadView() {
        guard !isLoaded() else { return }
        installView(defaultInitializer(), autoresizingMask: [.width, .height])
        viewDidLoad()
    }

    open func defaultInitializer() -> NSView {
        let viewType = viewClass() as! NSView.Type
        return viewType.init(frame: _frameRect)
    }

    open func viewClass() -> AnyClass {
        return NSView.self
    }

    public final func installView(_ view: NSView, wantsLayer: Bool? = nil, autoresizingMask: NSView.AutoresizingMask? = nil) {
        if let previous = _view {
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: previous)
        }
        _view = view
        if let wantsLayer = wantsLayer {
            view.wantsLayer = wantsLayer
        }
        if let autoresizingMask = autoresizingMask {
            view.autoresizingMask = autoresizingMask
        }
        NotificationCenter.default.addObserver(self, selector: #selector(viewFrameChanged(_:)), name: NSView.frameDidChangeNotification, object: view)
        _ = atomicSize.swap(view.frame.size)
    }

    open func dismiss() {
    }

    open func backKeyAction() -> KeyHandlerResult {
        return .rejected
    }

    open func nextKeyAction() -> KeyHandlerResult {
        return .invokeNext
    }
}
