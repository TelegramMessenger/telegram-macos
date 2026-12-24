import Foundation
import PlatformServices

private final class LinuxWebLoad: PlatformWebLoad {}

final class LinuxWebView: PlatformWebView, LinuxWebPageClient {
    var page: LinuxWebPage?
    private let loaders: DesktopWebLoaders
    private let deliver: (@escaping () -> Void) -> Void
    private var handler: ((PlatformWebEvent) -> Void)?
    private(set) var url: URL?
    private var shown: URL?
    private var reported = ""
    private var title = ""
    private var request: (load: LinuxWebLoad, url: URL)?
    private var approved: (url: URL, load: LinuxWebLoad?)?
    private var visit: (load: LinuxWebLoad, url: URL?, isCommitted: Bool, isCancelled: Bool)?
    private var questions: [Int: (Bool) -> Void] = [:]
    private var questionCount = 0
    private var canGoBack = false

    init(_ setup: PlatformWebViewSetup, deliver: @escaping (@escaping () -> Void) -> Void, _ handler: @escaping (PlatformWebEvent) -> Void) {
        (loaders, self.deliver, self.handler) = (DesktopWebLoaders(setup), deliver, handler)
    }

    deinit { close() }

    private var isOpen: Bool { handler != nil }
    private func send(_ event: PlatformWebEvent) { handler?(event) }

    var host: PlatformHost? { page?.host }
    var canFind: Bool { page != nil }
    var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) { page?.history ?? ([], []) }

    func load(_ request: PlatformWebRequest) -> PlatformWebLoad? { open(request.url, prefersCache: request.prefersCache) }
    func loadFile(_ url: URL) { _ = open(url, prefersCache: false) }

    private func open(_ url: URL, prefersCache: Bool) -> PlatformWebLoad? {
        guard isOpen else { return nil }
        let load = LinuxWebLoad()
        guard let page, url.scheme?.lowercased() != "javascript" else {
            deliver { [weak self] in self?.send(.failed(.other, isCommitted: false)) }
            return load
        }
        (request, approved) = ((load, url), nil)
        move(to: url)
        if isOpen { page.load(url, prefersCache: prefersCache) }
        cancelQuestions()
        return load
    }

    func reload() {
        (request, approved) = (nil, nil)
        page?.reload()
        cancelQuestions()
    }

    func stopLoading() {
        (request, approved) = (nil, nil)
        page?.stop()
        cancelQuestions()
        if visit?.isCommitted ?? true { move(to: shown) }
    }

    func goBack() { history.back.last.map(go) }
    func goForward() { history.forward.first.map(go) }

    func go(to item: PlatformWebHistoryItem) {
        let items = history
        guard (items.back + items.forward).contains(where: { $0 === item }) else { return }
        (request, approved) = (nil, nil)
        page?.go(to: item)
        cancelQuestions()
    }

    func setBackground(_ color: PlatformColor) { page?.setBackground(color) }

    func close() {
        guard isOpen else { return }
        handler = nil
        (url, shown, request, approved, visit) = (nil, nil, nil, nil, nil)
        refuseQuestions()
        loaders.cancel()
        page?.close()
        page = nil
    }

    func run(_ script: String, completion: ((Any?) -> Void)?) {
        guard let page else { completion?(nil); return }
        page.run(script) { completion?($0) }
    }

    func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        guard let page else { return completion(.failure(PlatformWebScriptError("The page is closed."))) }
        guard JSONSerialization.isValidJSONObject(arguments) else { return completion(.failure(PlatformWebScriptError("The arguments can't be sent to the page."))) }
        page.call(function, arguments: arguments, isolated: isolated, completion: completion)
    }

    func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard let page, !text.isEmpty else { return completion(false) }
        page.find(text, backwards: backwards, completion: completion)
    }

    private func move(to address: URL?) {
        guard isOpen, url != address else { return }
        url = address
        if let address { send(.address(address)) }
    }

    private func matches(_ url: URL, _ address: URL) -> Bool { url == address || normal(url) == normal(address) }

    private func normal(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url.standardized, resolvingAgainstBaseURL: true) else { return url }
        (parts.scheme, parts.host) = (parts.scheme?.lowercased(), parts.host?.lowercased())
        if parts.path.isEmpty { parts.path = "/" }
        if let scheme = parts.scheme, parts.port == ["http": 80, "https": 443][scheme] { parts.port = nil }
        return parts.url
    }

    private func isPart(_ address: URL, of page: URL?) -> Bool {
        address.fragment != nil && address.absoluteString.prefix { $0 != "#" } == page?.absoluteString.prefix { $0 != "#" }
    }

    private func cancelQuestions() {
        visit?.isCancelled = true
        refuseQuestions()
    }

    private func refuseQuestions() {
        let open = questions.values
        questions = [:]
        for answer in open { answer(false) }
    }

    func receive(_ event: LinuxWebEvent) {
        guard isOpen else { return refuse(event) }
        switch event {
        case let .navigation(navigation, answer): decide(navigation, answer)
        case let .load(stage): load(stage, URL(string: reported))
        case let .failed(error): fail(error)
        case let .address(address): show(address)
        case let .title(text): change(title: text)
        case let .progress(progress): send(.progress(progress))
        case .history: change(canGoBack: !history.back.isEmpty)
        case let .message(body, isMainFrame, address): receive(body, isMainFrame, origin(address))
        case let .newWindow(address): if let url = URL(string: address) { send(.newWindow(url)) }
        case let .alert(text, answer): send(.alert(text, PlatformReply(fallback: ()) { answer() }))
        case let .confirm(text, answer): send(.confirm(text, PlatformReply(fallback: false, answer)))
        case let .capture(kind, answer): send(.capture(kind, PlatformReply(fallback: .ask) { answer($0 == .allow) }))
        case let .chooseFiles(multiple, answer): send(.chooseFiles(multiple: multiple, folders: false, PlatformReply(fallback: nil, answer)))
        case let .resource(address, answer): loaders.serve(address, answer)
        case let .window(window): send(.window(window))
        case .resized: send(.resized)
        case .closed: send(.closed)
        case .crashed: crash()
        }
    }

    private func refuse(_ event: LinuxWebEvent) {
        switch event {
        case let .navigation(_, answer), let .confirm(_, answer), let .capture(_, answer): answer(false)
        case let .alert(_, answer): answer()
        case let .chooseFiles(_, answer): answer(nil)
        case let .resource(_, answer): answer(nil)
        default: break
        }
    }

    private func decide(_ navigation: LinuxWebNavigation, _ answer: @escaping (Bool) -> Void) {
        questionCount += 1
        let id = questionCount, url = URL(string: navigation.url)
        questions[id] = answer
        let request = PlatformWebNavigationRequest(url: url, isLink: navigation.isLink, isFromMainFrame: true, target: navigation.isNewWindow ? .newWindow : .mainFrame)
        send(.decide(request, PlatformReply(fallback: false) { [weak self] isAllowed in
            guard let self, let answer = self.questions.removeValue(forKey: id) else { return }
            if !navigation.isNewWindow, let url { if isAllowed { self.approve(url) } else { self.reject(url) } }
            answer(isAllowed)
        }))
    }

    private func approve(_ address: URL) {
        guard let request, matches(request.url, address) else {
            if approved?.load == nil { approved = (address, nil) }
            return
        }
        self.request = nil
        if isPart(address, of: shown) { shown = address } else { approved = (address, request.load) }
    }

    private func reject(_ address: URL) {
        guard visit?.isCommitted ?? true, let url, matches(url, address) else { return }
        request = nil
        move(to: shown)
    }

    private func load(_ stage: LinuxWebStage, _ address: URL?) {
        if stage == .started {
            let next = approved
            approved = nil
            if let next, next.url == address { request = nil }
            visit = (next?.load ?? LinuxWebLoad(), next?.url ?? address, false, false)
        }
        guard var current = visit else { return }
        if stage == .redirected || stage == .committed { current.url = address }
        if stage == .committed { (current.isCommitted, shown) = (true, address) }
        visit = stage == .finished ? nil : current
        if stage != .finished, request == nil { move(to: current.url) }
        if stage == .committed { change(title: "") }
        switch stage {
        case .started: send(.started)
        case .redirected: send(.redirected(current.load))
        case .committed:
            send(.committed(current.load))
            send(.resized)
        case .finished: send(.finished)
        }
    }

    private func fail(_ error: PlatformWebLoadError) {
        guard let ended = visit else { return }
        visit = nil
        if !ended.isCommitted, request == nil {
            if url == ended.url { move(to: shown) } else { change(shown: url) }
        }
        send(.failed(ended.isCancelled && error == .interrupted ? .cancelled : error, isCommitted: ended.isCommitted))
    }

    private func crash() {
        let isCommitted = request == nil && visit?.isCommitted ?? true
        (request, approved, visit) = (nil, nil, nil)
        refuseQuestions()
        if !isCommitted { move(to: shown) }
        send(.failed(.other, isCommitted: isCommitted))
    }

    private func show(_ address: String) {
        guard address != reported else { return }
        reported = address
        guard request == nil, let address = URL(string: address) else { return }
        if visit?.isCommitted ?? true { change(shown: address) }
        move(to: address)
    }

    private func change(shown address: URL?) {
        if origin(address?.absoluteString) == origin(shown?.absoluteString) { shown = address }
    }

    private func change(title text: String) {
        guard text != title else { return }
        title = text
        send(.title(text))
    }

    private func change(canGoBack isPossible: Bool) {
        guard isPossible != canGoBack else { return }
        canGoBack = isPossible
        send(.canGoBack(isPossible))
    }

    private func receive(_ body: Any?, _ isMainFrame: Bool, _ sender: PlatformWebOrigin?) {
        let isKnown = !isMainFrame || sender == origin(shown?.absoluteString)
        send(.message(PlatformWebMessage(body: body, isMainFrame: isMainFrame, origin: isKnown ? sender : nil)))
    }

    private func origin(_ address: String?) -> PlatformWebOrigin? {
        address.flatMap { URLComponents(string: $0) }.flatMap { PlatformWebOrigin(scheme: $0.scheme ?? "", host: $0.host ?? "", port: $0.port) }
    }
}
