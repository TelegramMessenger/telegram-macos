import PlatformServices
import WebKit

final class MacWebViews: PlatformWebViews {
    func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView {
        MacWebView(setup, handler)
    }

    func canLoad(scheme: String) -> Bool { WKWebView.handlesURLScheme(scheme) }

    func removeData(from store: PlatformWebStore, completion: @escaping (Bool) -> Void) {
        func clear(_ store: WKWebsiteDataStore, then: @escaping () -> Void) {
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast, completionHandler: then)
        }
        switch store {
        case .ephemeral: completion(true)
        case .shared: clear(.default()) { completion(true) }
        case let .profile(id):
            guard #available(macOS 14.0, *) else { return completion(false) }
            _ = WKWebsiteDataStore.nonPersistent()
            func remove(retries: Int) {
                WKWebsiteDataStore.remove(forIdentifier: id) { error in
                    guard error != nil else { return completion(true) }
                    WKWebsiteDataStore.fetchAllDataStoreIdentifiers { ids in
                        guard ids.contains(id) else { return completion(true) }
                        guard retries > 0 else { return completion(false) }
                        clear(WKWebsiteDataStore(forIdentifier: id)) {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { remove(retries: retries - 1) }
                        }
                    }
                }
            }
            remove(retries: 5)
        }
    }

    func clearCache() {
        WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache], modifiedSince: Date(timeIntervalSince1970: 0), completionHandler: {})
    }
}

public extension PlatformWebViews {
    func eraseWebsiteData() {
        guard let views = self as? MacWebViews else { return }
        views.removeData(from: .shared) { _ in }
        if #available(macOS 14.0, *) {
            WKWebsiteDataStore.fetchAllDataStoreIdentifiers { ids in
                for id in ids { views.removeData(from: .profile(id)) { _ in } }
            }
        }
    }
}

extension WKNavigation: @retroactive PlatformWebLoad {}
extension WKBackForwardListItem: @retroactive PlatformWebHistoryItem {}

private final class MacWebMessages: NSObject, WKScriptMessageHandler {
    weak var page: MacWebView?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        page?.send(.message(PlatformWebMessage(body: message.body, isMainFrame: message.frameInfo.isMainFrame,
                                               origin: PlatformWebOrigin(scheme: origin.protocol, host: origin.host, port: origin.port))))
    }
}

private final class MacWebLoader: NSObject, WKURLSchemeHandler {
    private let load: PlatformWebViewSetup.Loader
    private var loads: [ObjectIdentifier: PlatformObservation?] = [:]

    init(_ load: @escaping PlatformWebViewSetup.Loader) { self.load = load }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        let id = ObjectIdentifier(task)
        loads[id] = .some(nil)
        let observation = load(url, PlatformReply(fallback: .failure(URLError(.cancelled))) { [weak self] result in
            guard self?.loads.removeValue(forKey: id) != nil else { return }
            switch result {
            case let .success(response):
                task.didReceive(HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers) ?? URLResponse())
                task.didReceive(response.body)
                task.didFinish()
            case let .failure(error):
                task.didFailWithError(error)
            }
        })
        if loads[id] != nil { loads[id] = observation }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        loads.removeValue(forKey: ObjectIdentifier(task))??.cancel()
    }
}

private extension WKWebViewConfiguration {
    static func make(_ setup: PlatformWebViewSetup, messages: MacWebMessages) -> WKWebViewConfiguration {
        let configuration = sharingAppLifetimeProcessPool()
        switch setup.store {
        case .shared: break
        case .ephemeral: configuration.websiteDataStore = .nonPersistent()
        case let .profile(id): if #available(macOS 14.0, *) { configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: id) }
        }
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        if setup.isLockedDown { configuration.enableLockdown(ephemeral: false) }
        if setup.isInspectable { configuration.preferences.setValue(true, forKey: "developerExtrasEnabled") }
        for script in setup.scripts {
            configuration.userContentController.addUserScript(WKUserScript(source: script.source, injectionTime: script.time == .documentStart ? .atDocumentStart : .atDocumentEnd, forMainFrameOnly: script.mainFrameOnly))
        }
        configuration.userContentController.add(messages, name: setup.messageName)
        setup.loaders.forEach { configuration.setURLSchemeHandler(MacWebLoader($1), forURLScheme: $0) }
        return configuration
    }
}

final class MacWebView: NSObject, PlatformWebView, WKNavigationDelegate, WKUIDelegate {
    private let view: WKWebView
    private let messageName: String
    private var size = CGSize.zero
    private var handler: ((PlatformWebEvent) -> Void)?
    private var observations: [NSKeyValueObservation] = []
    private var page: WKWebView? { handler == nil ? nil : view }

    init(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) {
        let messages = MacWebMessages()
        view = WKWebView(frame: .zero, configuration: .make(setup, messages: messages))
        messageName = setup.messageName
        self.handler = handler
        super.init()
        messages.page = self
        if setup.isTransparent {
            view.setValue(false, forKey: "drawsBackground")
            view.wantsLayer = true
            view.layer?.backgroundColor = .clear
        }
        view.navigationDelegate = self
        view.uiDelegate = self
        view.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(frameChanged), name: NSView.frameDidChangeNotification, object: view)
        observations = [
            view.observe(\.window) { [weak self] view, _ in self?.send(.window(view.window)) },
            view.observe(\.title) { [weak self] view, _ in self?.send(.title(view.title ?? "")) },
            view.observe(\.url) { [weak self] view, _ in if let url = view.url { self?.send(.address(url)) } },
            view.observe(\.canGoBack) { [weak self] view, _ in self?.send(.canGoBack(view.canGoBack)) },
            view.observe(\.estimatedProgress) { [weak self] view, _ in self?.send(.progress(view.estimatedProgress)) },
        ]
    }

    fileprivate func send(_ event: PlatformWebEvent) { handler?(event) }

    @objc private func frameChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.view.frame.size != self.size else { return }
            self.size = self.view.frame.size
            self.send(.resized)
        }
    }

    var host: PlatformHost? { view }
    var url: URL? { page?.url }
    var canFind: Bool { if #available(macOS 11.0, *) { return page != nil } else { return false } }
    var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) {
        (page?.backForwardList.backList ?? [], page?.backForwardList.forwardList ?? [])
    }

    func load(_ request: PlatformWebRequest) -> PlatformWebLoad? {
        var opened = URLRequest(url: request.url, cachePolicy: request.prefersCache ? .returnCacheDataElseLoad : .useProtocolCachePolicy, timeoutInterval: request.timeout)
        request.referrer.map { opened.setValue($0, forHTTPHeaderField: "Referer") }
        return page?.load(opened)
    }

    func loadFile(_ url: URL) { page?.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
    func reload() { page?.reload() }
    func stopLoading() { page?.stopLoading() }
    func goBack() { page?.goBack() }
    func goForward() { page?.goForward() }
    func go(to item: PlatformWebHistoryItem) { (item as? WKBackForwardListItem).map { _ = page?.go(to: $0) } }
    func setBackground(_ color: PlatformColor) { if #available(macOS 12.0, *) { page?.underPageBackgroundColor = color.nsColor } }

    func run(_ script: String, completion: ((Any?) -> Void)?) {
        page?.evaluateJavaScript(script) { result, _ in completion?(result) }
    }

    func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        guard let page else { return completion(.failure(PlatformWebScriptError("The page is closed."))) }
        guard #available(macOS 11.0, *) else { return completion(.failure(PlatformWebScriptError("Not available before macOS 11."))) }
        page.callAsyncJavaScript(function, arguments: arguments, in: nil, in: isolated ? .defaultClient : .page) { result in
            completion(result.map { $0 as? NSObject }.mapError { error in
                PlatformWebScriptError((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            })
        }
    }

    func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard #available(macOS 11.0, *), let page else { return completion(false) }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        page.find(text, configuration: configuration) { completion($0.matchFound) }
    }

    func close() {
        guard handler != nil else { return }
        handler = nil
        observations = []
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: messageName)
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
        view.removeFromSuperview()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let target = action.targetFrame.map { $0.isMainFrame ? PlatformWebNavigationRequest.Target.mainFrame : .subframe } ?? .newWindow
        send(.decide(PlatformWebNavigationRequest(url: action.request.url, isLink: action.navigationType == .linkActivated, isFromMainFrame: action.sourceFrame.isMainFrame, target: target),
                     PlatformReply(fallback: false) { decisionHandler($0 ? .allow : .cancel) }))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { send(.started) }
    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) { send(.redirected(navigation)) }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { send(.committed(navigation)) }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { send(.finished) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { send(.failed(PlatformWebLoadError(error), isCommitted: false)) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { send(.failed(PlatformWebLoadError(error), isCommitted: true)) }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url { send(.newWindow(url)) }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) { send(.closed) }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        send(.alert(message, PlatformReply(fallback: ()) { completionHandler() }))
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        send(.confirm(message, PlatformReply(fallback: false, completionHandler)))
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        var folders = true
        if #available(macOS 10.13.4, *) { folders = parameters.allowsDirectories }
        send(.chooseFiles(multiple: parameters.allowsMultipleSelection, folders: folders, PlatformReply(fallback: nil, completionHandler)))
    }

    @available(macOS 12.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard let kind = PlatformWebCapture(rawValue: type.rawValue) else { return decisionHandler(.deny) }
        send(.capture(kind, PlatformReply(fallback: .ask) { answer in
            switch answer {
            case .ask: decisionHandler(.prompt)
            case .allow: decisionHandler(.grant)
            case .deny: decisionHandler(.deny)
            }
        }))
    }
}

private extension PlatformWebLoadError {
    init(_ error: Error) {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorCancelled): self = .cancelled
        case (NSURLErrorDomain, NSURLErrorCannotFindHost): self = .hostNotFound
        case (NSURLErrorDomain, NSURLErrorFileDoesNotExist): self = .fileNotFound
        case ("WebKitErrorDomain", 102): self = .interrupted
        default: self = .other
        }
    }
}
