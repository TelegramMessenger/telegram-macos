import ImageDecodeXPC
import Cocoa
import WebKit
import LockdownMode
import TGUIKit
import Postbox
import TelegramCore
import ChatHistoryModel
import ChatModeTypes
import TelegramContext
import TelegramTheme
import Localization
import TelegramMediaUtils

public final class ChatWebWidgetRowItem: ChatRowItem {
    public let widget: ChatCustomWebWidget

    public init(_ initialSize: NSSize, _ chatInteraction: ChatInteraction, _ context: any AccountContextProtocol, _ entry: ChatHistoryEntry, theme: TelegramPresentationTheme, widget: ChatCustomWebWidget) {
        self.widget = widget
        super.init(initialSize, chatInteraction, context, entry, theme: theme)
    }

    public override func makeContentSize(_ width: CGFloat) -> NSSize {
        let available = max(200, min(width, 600))
        let contentWidth = widget.width > 0 ? min(widget.width, available) : available
        return NSMakeSize(contentWidth, max(120, widget.height))
    }

    public override func viewClass() -> AnyClass {
        return ChatWebWidgetRowView.self
    }
}

private enum ChatWebWidgetRules {
    static var compiled: [String: WKContentRuleList] = [:]

    static func identifier(_ json: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in json.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return "telegram-ai-web-widget-" + String(hash, radix: 16)
    }

    static func list(_ json: String, completion: @escaping (WKContentRuleList?) -> Void) {
        if let list = compiled[json] {
            completion(list)
            return
        }
        guard let store = WKContentRuleListStore.default() else {
            completion(nil)
            return
        }
        let identifier = identifier(json)
        let finish: (WKContentRuleList?) -> Void = { list in
            DispatchQueue.main.async {
                if let list {
                    compiled[json] = list
                }
                completion(list)
            }
        }
        store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
            if let list {
                finish(list)
            } else {
                store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, _ in
                    finish(list)
                }
            }
        }
    }
}

private enum ChatWebWidgetShared {
    static let pool = WKProcessPool()
    static let store = WKWebsiteDataStore.nonPersistent()
    static let firstDelay: Double = 0.3
    static let spacing: Double = 0.15
    static var nextSlot: CFTimeInterval = 0

    static func slot() -> Double {
        let now = CACurrentMediaTime()
        let start = nextSlot > now ? nextSlot : now + firstDelay
        nextSlot = start + spacing
        return start - now
    }

    static let snapshotQueue = DispatchQueue(label: "chat-web-widget-snapshots", qos: .utility)

    static func save(_ image: CGImage, to url: URL) {
        snapshotQueue.async {
            if let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.heic" as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
                if CGImageDestinationFinalize(destination) {
                    return
                }
            }
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
                return
            }
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
    }

    static func load(_ url: URL, completion: @escaping (CGImage?) -> Void) {
        snapshotQueue.async {
            let image = remoteImageSourceCreateWithURL(url as CFURL, nil).flatMap { remoteImageSourceCreateImageAtIndex($0, 0, nil) }
            DispatchQueue.main.async {
                completion(image)
            }
        }
    }
}

private final class ChatWebWidgetMessages: NSObject, WKScriptMessageHandler {
    weak var view: ChatWebWidgetRowView?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        view?.received(message.body)
    }
}

final class ChatWebWidgetWebView: WKWebView, WindowInputCapture {
    var onFocus: (Bool) -> Void = { _ in }
    var onEscape: () -> Void = {}
    var wantsFocus = false

    var isFocused: Bool {
        return window?.firstResponder === self
    }

    override var acceptsFirstResponder: Bool {
        return (wantsFocus || pressedInside(NSApp.currentEvent)) && super.acceptsFirstResponder
    }

    private func pressedInside(_ event: NSEvent?) -> Bool {
        guard let event, event.window === window, event.type == .leftMouseDown || event.type == .rightMouseDown else {
            return false
        }
        return bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        wantsFocus = true
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        wantsFocus = true
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        super.rightMouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        if pressedInside(NSApp.currentEvent) {
            wantsFocus = true
        }
        guard wantsFocus else {
            return false
        }
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocus(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            wantsFocus = false
            onFocus(false)
        }
        return resigned
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape()
            return
        }
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if isFocused {
            super.scrollWheel(with: event)
        } else {
            enclosingScrollView?.scrollWheel(with: event)
        }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.removeAllItems()
        super.willOpenMenu(menu, with: event)
    }
}

final class ChatWebWidgetRowView: ChatRowView, WKNavigationDelegate, WKUIDelegate {
    private let ring = View()
    private let container = Control()
    private let frozen = ImageView()
    private var liveShown = false
    private var focusRequested = false
    private var webView: ChatWebWidgetWebView?
    private var messages: ChatWebWidgetMessages?
    private var shownKey: AnyHashable?
    private var navigated = false
    private var loading = false
    private var loadGeneration = 0
    private var occlusionObserver: NSObjectProtocol?
    private var scrollObserver: NSObjectProtocol?
    private var suspendObserver: NSObjectProtocol?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(ring)
        addSubview(container)
        ring.layer?.cornerRadius = 16
        ring.layer?.borderWidth = 2
        ring.layer?.shadowRadius = 9
        ring.layer?.shadowOpacity = 0.7
        ring.layer?.shadowOffset = .zero
        ring.layer?.opacity = 0
        container.layer?.cornerRadius = 14
        container.layer?.masksToBounds = true
        container.addSubview(frozen)
        container.setAccessibilityLabel(strings().voiceOverChatWebWidget)
        frozen.isAccessibilityDecorative = true
        frozen.isHidden = true
        container.set(handler: { [weak self] _ in
            self?.resume(focus: true)
        }, for: .Click)
        suspendObserver = NotificationCenter.default.addObserver(forName: ChatCustomWebWidget.suspendNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let key = note.object as? AnyHashable, key == self.shownKey else {
                return
            }
            self.suspend(release: false)
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let suspendObserver {
            NotificationCenter.default.removeObserver(suspendObserver)
        }
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
        }
        webView?.configuration.userContentController.removeAllUserScripts()
    }

    private var widget: ChatCustomWebWidget? {
        return (item as? ChatWebWidgetRowItem)?.widget
    }

    override func set(item: TableRowItem, animated: Bool) {
        let previous = shownKey
        super.set(item: item, animated: animated)
        guard let item = item as? ChatWebWidgetRowItem else {
            return
        }
        ring.layer?.borderColor = item.presentation.colors.accent.cgColor
        ring.layer?.shadowColor = item.presentation.colors.accent.cgColor
        container.backgroundColor = item.presentation.colors.background
        if previous != item.widget.key {
            cancelLoading()
            if previous != nil {
                suspend(release: true)
            }
            shownKey = item.widget.key
            navigated = false
            frozen.image = nil
            frozen.isHidden = true
            if let url = item.widget.snapshot {
                let key = item.widget.key
                ChatWebWidgetShared.load(url) { [weak self] image in
                    guard let self, let image, self.shownKey == key, self.frozen.image == nil, !self.liveShown else {
                        return
                    }
                    self.frozen.image = image
                    self.frozen.isHidden = false
                }
            }
        }
        if window != nil {
            resume(focus: false)
        }
        needsLayout = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        guard newWindow == nil, window != nil, liveShown, let webView, let url = widget?.snapshot else {
            return
        }
        webView.takeSnapshot(with: nil) { [webView] image, _ in
            _ = webView
            if let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                ChatWebWidgetShared.save(cgImage, to: url)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        guard let window else {
            suspend(release: true)
            return
        }
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                self?.leaveIfScrolledAway()
            }
        }
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            guard let self, let window = self.window else {
                return
            }
            if window.occlusionState.contains(.visible) {
                self.resume(focus: false)
            } else {
                self.suspend(release: true)
            }
        }
        if window.occlusionState.contains(.visible) {
            resume(focus: false)
        }
    }

    override func layout() {
        super.layout()
        guard let item = item as? ChatWebWidgetRowItem else {
            return
        }
        let frame = NSRect(origin: .zero, size: item.contentSize)
        container.frame = frame
        ring.frame = frame.insetBy(dx: -3, dy: -3)
        frozen.frame = container.bounds
        webView?.frame = container.bounds
    }

    private func resume(focus: Bool) {
        guard let message = (item as? ChatWebWidgetRowItem)?.message, !LockdownContentPolicy.restrictsWidget(message, scope: .extended) else {
            suspend(release: true)
            return
        }
        guard let widget, window != nil, !loading else {
            if focus, loading {
                focusRequested = true
            }
            if focus, let webView {
                webView.wantsFocus = true
                window?.makeFirstResponder(webView)
            }
            return
        }
        if let webView {
            if focus {
                webView.wantsFocus = true
                window?.makeFirstResponder(webView)
            }
            return
        }
        for key in widget.activate() where key != widget.key {
            NotificationCenter.default.post(name: ChatCustomWebWidget.suspendNotification, object: key)
        }
        loading = true
        loadGeneration += 1
        let generation = loadGeneration
        let start = { [weak self] in
            ChatWebWidgetRules.list(widget.rules) { [weak self] rules in
                guard let self, self.loadGeneration == generation, let widget = self.widget else {
                    return
                }
                self.loading = false
                guard let rules, self.window != nil, self.webView == nil else {
                    widget.release()
                    return
                }
                self.load(widget, rules: rules, focus: focus || self.focusRequested)
                self.focusRequested = false
            }
        }
        if focus {
            start()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + ChatWebWidgetShared.slot()) { [weak self] in
                guard let self, self.loadGeneration == generation else {
                    return
                }
                guard self.window != nil else {
                    self.loading = false
                    return
                }
                start()
            }
        }
    }

    private func load(_ widget: ChatCustomWebWidget, rules: WKContentRuleList, focus: Bool) {
        guard let message = (item as? ChatWebWidgetRowItem)?.message, !LockdownContentPolicy.restrictsWidget(message, scope: .extended) else {
            widget.release()
            return
        }
        let configuration = WKWebViewConfiguration()
        configuration.processPool = ChatWebWidgetShared.pool
        configuration.websiteDataStore = ChatWebWidgetShared.store
        LockdownMode.applyWebLockdown(to: configuration, ephemeral: false)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        if #available(macOS 10.12, *) {
            configuration.mediaTypesRequiringUserActionForPlayback = .all
        }
        configuration.userContentController.add(rules)
        configuration.userContentController.addUserScript(WKUserScript(source: widget.bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let state = widget.stateScript() {
            configuration.userContentController.addUserScript(WKUserScript(source: state, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let messages = ChatWebWidgetMessages()
        messages.view = self
        configuration.userContentController.add(messages, name: widget.messageHandler)
        let view = ChatWebWidgetWebView(frame: container.bounds, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = false
        view.allowsMagnification = false
        view.setValue(false, forKey: "drawsBackground")
        view.onFocus = { [weak self] focused in
            self?.showRing(focused)
        }
        view.onEscape = { [weak self] in
            self?.leave()
        }
        self.messages = messages
        self.webView = view
        liveShown = false
        navigated = false
        container.addSubview(view, positioned: .below, relativeTo: frozen)
        view.loadHTMLString(widget.html, baseURL: nil)
        if focus {
            view.wantsFocus = true
            window?.makeFirstResponder(view)
        }
    }

    private func cancelLoading() {
        if loading {
            loading = false
            loadGeneration += 1
        }
        focusRequested = false
    }

    private func suspend(release: Bool) {
        cancelLoading()
        guard let webView else {
            if release, let widget {
                widget.release()
            }
            return
        }
        showRing(false)
        if window != nil, liveShown {
            let url = widget?.snapshot
            webView.takeSnapshot(with: nil) { [weak self, webView] image, _ in
                _ = webView
                guard let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    return
                }
                if let url {
                    ChatWebWidgetShared.save(cgImage, to: url)
                }
                guard let self, self.webView == nil else {
                    return
                }
                self.frozen.image = cgImage
                self.frozen.isHidden = false
            }
        }
        liveShown = false
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        if let handler = widget?.messageHandler {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: handler)
        }
        webView.configuration.userContentController.removeAllUserScripts()
        webView.configuration.userContentController.removeAllContentRuleLists()
        if window?.firstResponder === webView {
            window?.makeFirstResponder(nil)
        }
        webView.removeFromSuperview()
        self.webView = nil
        self.messages = nil
        widget?.flushState()
        if release, let widget {
            widget.release()
        }
    }

    private func leaveIfScrolledAway() {
        guard let webView, window?.firstResponder === webView, container.visibleRect.height < 1 else {
            return
        }
        leave()
    }

    private func leave() {
        if let item = item as? ChatWebWidgetRowItem {
            item.chatInteraction.focusInputField()
        }
        if let webView, window?.firstResponder === webView {
            window?.makeFirstResponder(nil)
        }
    }

    private func showRing(_ shown: Bool) {
        let target: Float = shown ? 1 : 0
        guard let layer = ring.layer, layer.opacity != target else {
            return
        }
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = target
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = target
        animation.duration = 0.2
        layer.add(animation, forKey: "opacity")
    }

    fileprivate func received(_ body: Any) {
        guard let message = (item as? ChatWebWidgetRowItem)?.message, !LockdownContentPolicy.restrictsWidget(message, scope: .extended), let object = body as? [String: Any], let type = object["type"] as? String, let widget else {
            return
        }
        switch type {
        case "size":
            if let height = (object["height"] as? NSNumber)?.doubleValue, height > 0, abs(CGFloat(height) - widget.height) > 2 {
                widget.resized(CGFloat(height))
            }
        case "state":
            widget.stateChanged(object["ops"])
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak webView] in
            guard let self, let webView, self.webView === webView else {
                return
            }
            self.liveShown = true
            guard !self.frozen.isHidden else {
                return
            }
            self.frozen.change(opacity: 0, animated: true, duration: 0.2, completion: { [weak self] _ in
                guard let self, self.liveShown else {
                    return
                }
                self.frozen.isHidden = true
                self.frozen.alphaValue = 1
            })
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let message = (item as? ChatWebWidgetRowItem)?.message, !LockdownContentPolicy.restrictsWidget(message, scope: .extended), let widget, navigationAction.targetFrame?.isMainFrame == true else {
            decisionHandler(.cancel)
            return
        }
        if widget.allowsNavigation(navigationAction.request.url, !navigated) {
            navigated = true
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        suspend(release: true)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(false)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        completionHandler(nil)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        completionHandler(nil)
    }

    @available(macOS 12.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}
