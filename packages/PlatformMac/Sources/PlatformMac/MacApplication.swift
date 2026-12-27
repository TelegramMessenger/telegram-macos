import AppKit
import PlatformMacSystem
import PlatformRasterMac
import PlatformServices
import WebKit

public extension WKWebViewConfiguration {
    private static let appLifetimeProcessPool = WKProcessPool()

    static func sharingAppLifetimeProcessPool() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.processPool = appLifetimeProcessPool
        return configuration
    }
}

extension WKWebViewConfiguration: PlatformWebViewConfiguration {
    public func enableLockdown(ephemeral: Bool) {
        if #available(macOS 10.15, *) {
            let preferences = defaultWebpagePreferences ?? WKWebpagePreferences()
            if #available(macOS 13.0, *) {
                preferences.isLockdownModeEnabled = true
            }
            let selector = NSSelectorFromString("setSecurityRestrictionMode:")
            if preferences.responds(to: selector) {
                preferences.setValue(2, forKey: "securityRestrictionMode")
            }
            defaultWebpagePreferences = preferences
        }
        if ephemeral {
            websiteDataStore = .nonPersistent()
        }
    }
}

private final class PaymentWebMessages: NSObject, WKScriptMessageHandler {
    private let received: (Any, Bool) -> Void

    init(_ received: @escaping (Any, Bool) -> Void) {
        self.received = received
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        received(message.body, message.frameInfo.isMainFrame)
    }
}

final class PaymentWebControl: NSObject, PlatformPaymentPage, WKNavigationDelegate {
    private let webView: WKWebView
    private let decide: (PlatformWebNavigation, @escaping (Bool) -> Void) -> Void
    var host: PlatformHost { webView }

    init(_ setup: PlatformPaymentPageSetup) {
        let configuration = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        setup.configure(configuration)
        if setup.isInspectable {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
        if let script = setup.script {
            configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        if let name = setup.messageName {
            configuration.userContentController.add(PaymentWebMessages(setup.received), name: name)
        }
        decide = setup.decide
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.allowsLinkPreview = false
        webView.navigationDelegate = self
    }

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    func close() {
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decide(PlatformWebNavigation(url: action.request.url, isLink: action.navigationType == .linkActivated, window: webView.window)) { decisionHandler($0 ? .allow : .cancel) }
    }
}

extension NSImage: PlatformApplicationIcon {
    public func bitmap(pixelSize: CGSize) -> PlatformImage? {
        var rect = CGRect(origin: .zero, size: pixelSize)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil).map { PlatformImage($0) }
    }
}

public extension PlatformApplicationIcon {
    var nativeImage: NSImage? {
        if let image = self as? NSImage { return image }
        return bitmap(pixelSize: size)?.cgImage.map { NSImage(cgImage: $0, size: size) }
    }
}

final class MacContentWindow: NSWindow, NSWindowDelegate, PlatformContentWindow {
    private let onClose: () -> Void

    init(title: String, size: CGSize, onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

final class MacStatusItem: NSObject, PlatformStatusItem, NSMenuDelegate {
    private(set) var item: NSStatusItem?
    var onMenuAction: ((String) -> Void)?
    var onMenuOpen: (() -> [PlatformStatusMenuItem])?

    init(_ item: NSStatusItem) {
        self.item = item
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    func setImage(_ nativeImage: AnyObject?, isTemplate: Bool) {
        let image = (nativeImage as? NSImage)?.copy() as? NSImage
        image?.isTemplate = isTemplate
        item?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let items = onMenuOpen?() else { return }
        menu.removeAllItems()
        for item in items {
            guard !item.isSeparator else { menu.addItem(.separator()); continue }
            let native = menu.addItem(withTitle: item.title, action: #selector(pick(_:)), keyEquivalent: "")
            native.target = self
            native.representedObject = item.id
            native.image = item.image?.native as? NSImage
            native.state = item.isChecked ? .on : .off
        }
    }

    @objc private func pick(_ sender: NSMenuItem) { (sender.representedObject as? String).map { onMenuAction?($0) } }

    func remove() {
        guard let item else { return }
        self.item = nil
        NSStatusBar.system.removeStatusItem(item)
    }
}

public extension PlatformApplication {
    func registerNativeImage(named name: String, size: CGSize, draw: @escaping (Int) -> CGImage?) {
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let transform = context.userSpaceToDeviceSpaceTransform
            let scale = max(1, min(3, Int(hypot(transform.a, transform.b).rounded())))
            guard let bitmap = draw(scale) else { return false }
            context.draw(bitmap, in: rect)
            return true
        }
        image.setName(name)
    }

    var nativeMainMenu: NSMenu? {
        get { (self as? MacApplication)?.application?.mainMenu }
        set { (self as? MacApplication)?.application?.mainMenu = newValue }
    }

    var nativeServicesMenu: NSMenu? {
        get { (self as? MacApplication)?.application?.servicesMenu }
        set { (self as? MacApplication)?.application?.servicesMenu = newValue }
    }
}

final class MacApplication: PlatformApplication, PlatformInput {
    private let portableWindows: Bool

    init(portableWindows: Bool = false) { self.portableWindows = portableWindows }

    fileprivate var application: NSApplication? { NSApp }

    func restrictImageFormats(to types: [String]) -> Bool { MacRaster.restrictImageFormats(to: types) }

    var readableImageTypes: [String] { MacRaster.readableImageTypes }

    func typeIdentifier(forFileExtension fileExtension: String) -> String? {
        UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, fileExtension as CFString, nil)?.takeRetainedValue() as String?
    }

    func preferredFilenameExtension(forTypeIdentifier type: String) -> String? {
        UTTypeCopyPreferredTagWithClass(type as CFString, kUTTagClassFilenameExtension)?.takeRetainedValue() as String?
    }

    func typeIdentifier(_ type: String, conformsTo parent: String) -> Bool {
        UTTypeConformsTo(type as CFString, parent as CFString)
    }

    var isRightToLeft: Bool { application?.userInterfaceLayoutDirection == .rightToLeft }
    var delegate: AnyObject? {
        get { application?.delegate }
        set { NSApplication.shared.delegate = newValue as? NSApplicationDelegate }
    }

    func competingWindow(excluding window: AnyObject?) -> PlatformWindow? {
        application?.windows.first { $0 !== window && $0.isVisible && $0.level == .screenSaver && $0.canBecomeKey }
    }

    func runModal(for window: AnyObject) -> Int {
        guard let window = window as? NSWindow, let application else { return -1 }
        return application.runModal(for: window).rawValue
    }

    func stopModal(code: Int?) {
        if let code {
            application?.stopModal(withCode: .init(rawValue: code))
        } else {
            application?.stopModal()
        }
    }

    func abortModal() { application?.abortModal() }

    func sendAction(named name: String, from sender: AnyObject?) -> Bool { application?.sendAction(NSSelectorFromString(name), to: nil, from: sender) ?? false }

    var isVisible: Bool { application?.occlusionState.contains(.visible) == true }
    var isRunning: Bool { application?.isRunning == true }
    var icon: PlatformApplicationIcon? {
        get { application?.applicationIconImage }
        set { NSApplication.shared.applicationIconImage = newValue?.nativeImage }
    }

    func setActivationPolicy(_ policy: PlatformActivationPolicy) {
        switch policy {
        case .regular: NSApplication.shared.setActivationPolicy(.regular)
        case .accessory: NSApplication.shared.setActivationPolicy(.accessory)
        case .prohibited: NSApplication.shared.setActivationPolicy(.prohibited)
        }
    }

    func run() {
        NSApplication.shared.run()
    }

    var isActive: Bool {
        return application?.isActive ?? false
    }

    var isHidden: Bool {
        return application?.isHidden ?? false
    }

    var keyWindow: AnyObject? { application?.keyWindow }

    var activeWindowColorSpace: PlatformColorSpace? {
        let window = application?.keyWindow ?? application?.mainWindow ?? application?.windows.first(where: { $0.isVisible })
        return window?.colorSpace?.cgColorSpace.flatMap(PlatformColorSpace.init)
    }

    func activate(ignoringOtherApps: Bool) {
        application?.activate(ignoringOtherApps: ignoringOtherApps)
    }

    func activateCooperatively() {
        if #available(macOS 14.0, *) {
            application?.activate()
        } else {
            NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        }
    }

    func hide() {
        application?.hide(nil)
    }

    func terminate() {
        application?.terminate(nil)
    }

    var restartArguments: [String] = []
    func relaunchAfterExit() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open -n \"$@\"",
                             String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path, "--args"] + restartArguments
        try process.run()
    }

    var deviceModelName: String { MacSystem.deviceModelName() }

    var dockBadgeLabel: String? {
        get { return application?.dockTile.badgeLabel }
        set { application?.dockTile.badgeLabel = newValue }
    }

    func makeStatusItem() -> PlatformStatusItem? {
        MacStatusItem(NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength))
    }

    func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        switch request {
        case .informational:
            return application?.requestUserAttention(.informationalRequest) ?? 0
        case .critical:
            return application?.requestUserAttention(.criticalRequest) ?? 0
        }
    }

    var effectiveAppearance: PlatformAppearance {
        guard #available(macOS 10.14, *), let application = application else {
            return .light
        }
        return application.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }

    var accentColor: PlatformDeviceRGBA? {
        guard #available(macOS 10.14, *), let color = NSColor.controlAccentColor.usingColorSpace(.deviceRGB) else { return nil }
        return (color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
    }

    func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance?) -> PlatformColor {
        color.resolved(for: appearance)
    }

    func keepDisplayAwake(reason: String) -> PlatformObservation? {
        let activity = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: reason)
        return PlatformBlockObservation { ProcessInfo.processInfo.endActivity(activity) }
    }

    var signingCertificateDigest: String? { MacCodeSignature.certificateDigest(of: Bundle.main.bundleURL) }

    func makeAuxiliaryWindow(_ kind: PlatformAuxiliaryWindowKind, contentRect: CGRect, title: String) -> PlatformAuxiliaryWindow? {
        MacAuxiliaryWindow.make(kind, contentRect: contentRect, title: title)
    }

    func makeTypedField(label: String, rule: PlatformTypedTextRule, changed: @escaping (String) -> Void) -> PlatformTypedField? {
        LoomPluginConfirmationField.make(label: label, rule: rule, changed: changed)
    }

    func hasWindow(named name: String) -> Bool {
        application?.windows.contains { ($0 as? PlatformNamedWindow)?.name == name } == true
    }

    func definitionPoint(_ pointInWindow: CGPoint, in window: NSWindow) -> CGPoint? {
        window.contentView?.convert(pointInWindow, from: nil)
    }

    var canShowDefinition: Bool { true }

    func showDefinition(_ text: String, at pointInWindow: CGPoint, in window: AnyObject) {
        guard !text.isEmpty, let window = window as? NSWindow,
              let point = definitionPoint(pointInWindow, in: window) else { return }
        window.contentView?.showDefinition(for: NSAttributedString(string: text), at: point)
    }

    func notification(_ event: PlatformApplicationEvent) -> Notification.Name {
        notification(event, portable: portableWindows)
    }

    private func notification(_ event: PlatformApplicationEvent, portable: Bool) -> Notification.Name {
        let name = String(describing: event)
        if portable, name.hasPrefix("window") { return Notification.Name("MacPlatform.Portable.\(name)") }
        switch event {
        case .didBecomeActive: return NSApplication.didBecomeActiveNotification
        case .didResignActive: return NSApplication.didResignActiveNotification
        case .didHide: return NSApplication.didHideNotification
        case .didUnhide: return NSApplication.didUnhideNotification
        case .willTerminate: return NSApplication.willTerminateNotification
        case .willResignActive: return NSApplication.willResignActiveNotification
        case .didChangeScreenParameters: return NSApplication.didChangeScreenParametersNotification
        case .didChangeOcclusionState: return NSApplication.didChangeOcclusionStateNotification
        case .didFinishLaunching: return NSApplication.didFinishLaunchingNotification
        case .didChangeSystemColors: return NSColor.systemColorsDidChangeNotification
        case .windowDidBecomeKey: return NSWindow.didBecomeKeyNotification
        case .windowDidResignKey: return NSWindow.didResignKeyNotification
        case .windowDidBecomeMain: return NSWindow.didBecomeMainNotification
        case .windowDidResize: return NSWindow.didResizeNotification
        case .windowDidMove: return NSWindow.didMoveNotification
        case .windowWillClose: return NSWindow.willCloseNotification
        case .windowDidMiniaturize: return NSWindow.didMiniaturizeNotification
        case .windowDidDeminiaturize: return NSWindow.didDeminiaturizeNotification
        case .windowDidChangeScreen: return NSWindow.didChangeScreenNotification
        case .windowDidChangeBacking: return NSWindow.didChangeBackingPropertiesNotification
        case .windowDidChangeOcclusion: return NSWindow.didChangeOcclusionStateNotification
        case .windowWillEnterFullScreen: return NSWindow.willEnterFullScreenNotification
        case .windowDidExitFullScreen: return NSWindow.didExitFullScreenNotification
        }
    }

    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
        AppearanceObservation(handler)
    }

    func windowState(_ window: AnyObject) -> PlatformWindowState {
        guard let window = window as? NSWindow else { return PlatformWindowState() }
        return PlatformWindowState(isKey: window.isKeyWindow, isVisible: window.occlusionState.contains(.visible),
                                   isMinimized: window.isMiniaturized, isOrderedIn: window.isVisible, canBecomeMain: window.canBecomeMain)
    }

    func openWindow(showing content: AnyObject, title: String, size: CGSize, onClose: @escaping () -> Void) -> PlatformContentWindow? {
        guard let content = content as? PlatformHost else { return nil }
        let window = MacContentWindow(title: title, size: size, onClose: onClose)
        window.contentView = nativeHost(content)
        window.center()
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowHit(at screenPoint: CGPoint) -> PlatformWindowHit? {
        let number = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        guard number > 0, let window = application?.window(withWindowNumber: number) else { return nil }
        return PlatformWindowHit(window: window, point: window.convertPoint(fromScreen: screenPoint))
    }

    func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        let center = NotificationCenter.default, portable = portableWindows && !(window is NSWindow)
        let tokens = events.flatMap { event in
            MacApplication.windowEvents(event).map { name in
                center.addObserver(forName: notification(name, portable: portable), object: window, queue: .main) { _ in handler(event) }
            }
        }
        return PlatformBlockObservation { tokens.forEach(center.removeObserver) }
    }

    static func windowEvents(_ event: PlatformWindowEvent) -> [PlatformApplicationEvent] {
        switch event {
        case .focus: return [.windowDidBecomeKey, .windowDidResignKey]
        case .occlusion: return [.windowDidChangeOcclusion]
        case .minimization: return [.windowDidMiniaturize, .windowDidDeminiaturize]
        case .scale: return [.windowDidChangeBacking]
        case .close: return [.windowWillClose]
        }
    }

    var mouseLocation: CGPoint { NSEvent.mouseLocation }

    var pressedMouseButtons: Int { NSEvent.pressedMouseButtons }
}

final class AppearanceObservation: NSObject, PlatformObservation {
    private var observation: NSKeyValueObservation?
    private var launch: NSObjectProtocol?

    init(_ handler: @escaping () -> Void) {
        super.init()
        guard NSApp == nil else { follow(handler); return }
        launch = NotificationCenter.default.addObserver(forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: nil) { [weak self] _ in
            self?.follow(handler)
            handler()
        }
    }

    private func follow(_ handler: @escaping () -> Void) {
        guard #available(macOS 10.14, *) else { return }
        observation = NSApp.observe(\.effectiveAppearance, options: [.new], changeHandler: { [weak self] _, _ in
            DispatchQueue.main.async { if self?.observation != nil { handler() } }
        })
    }

    func cancel() {
        launch.map(NotificationCenter.default.removeObserver)
        launch = nil
        observation?.invalidate()
        observation = nil
    }

    deinit {
        cancel()
    }
}
