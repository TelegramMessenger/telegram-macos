import Foundation
import PlatformServices

final class LinuxWebView: DesktopWebView, LinuxWebPageClient {
    var page: LinuxWebPage?
    private let deliver: (@escaping () -> Void) -> Void
    private var reported = ""
    private var request: (load: DesktopWebLoad, url: URL)?
    private var approved: (url: URL, load: DesktopWebLoad?)?
    private var visit: (load: DesktopWebLoad, url: URL?, isCommitted: Bool, isCancelled: Bool)?
    private var questions: [Int: (Bool) -> Void] = [:]

    init(_ setup: PlatformWebViewSetup, deliver: @escaping (@escaping () -> Void) -> Void, _ handler: @escaping (PlatformWebEvent) -> Void) {
        self.deliver = deliver
        super.init(setup, handler)
    }

    override var desktopPage: DesktopWebPage? { page }
    override var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) { page?.history ?? ([], []) }

    override func load(_ request: PlatformWebRequest) -> PlatformWebLoad? {
        open(request.url, schedule: deliver) { load in
            (self.request, approved) = ((load, request.url), nil)
            move(to: request.url)
            if isOpen { page?.load(request.url, prefersCache: request.prefersCache) }
            cancelQuestions()
        }
    }

    override func stopLoading() {
        clearPending()
        page?.stop()
        if visit?.isCommitted ?? true { move(to: shown) }
    }

    override func go(to item: PlatformWebHistoryItem) {
        let items = history
        guard (items.back + items.forward).contains(where: { $0 === item }) else { return }
        clearPending()
        page?.go(to: item)
    }

    override func clearPending() {
        (request, approved) = (nil, nil)
        cancelQuestions()
    }

    override func clearState() {
        (request, approved, visit) = (nil, nil, nil)
        refuseQuestions()
    }

    override func clearPage() { page = nil }

    override func run(_ script: String, completion: ((Any?) -> Void)?) {
        guard let page else { completion?(nil); return }
        page.run(script) { completion?($0) }
    }

    override func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        guard let page else { return completion(.failure(Self.closedError)) }
        guard JSONSerialization.isValidJSONObject(arguments) else { return completion(.failure(Self.invalidArgumentsError)) }
        page.call(function, arguments: arguments, isolated: isolated, completion: completion)
    }

    override func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard let page, !text.isEmpty else { return completion(false) }
        page.find(text, backwards: backwards, completion: completion)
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
        case let .message(body, isMainFrame, address): receive(body, isMainFrame, Self.origin(address))
        case let .newWindow(address): if let url = URL(string: address) { send(.newWindow(url)) }
        case let .alert(text, answer): send(.alert(text, PlatformReply(fallback: (), answer)))
        case let .confirm(text, answer): send(.confirm(text, PlatformReply(fallback: false, answer)))
        case let .capture(kind, answer): send(.capture(kind, PlatformReply(fallback: .ask) { answer($0 == .allow) }))
        case let .chooseFiles(multiple, answer): send(.chooseFiles(multiple: multiple, folders: false, PlatformReply(fallback: nil, answer)))
        case let .resource(address, answer): serve(address, answer)
        case let .window(window): send(.window(window))
        case .resized: send(.resized)
        case .closed: send(.closed)
        case .crashed: crash(isCommitted: request == nil && visit?.isCommitted ?? true)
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
        let id = nextQuestion(), url = URL(string: navigation.url)
        questions[id] = answer
        decide(url, isLink: navigation.isLink, target: navigation.isNewWindow ? .newWindow : .mainFrame) { [weak self] isAllowed in
            guard let self, let answer = self.questions.removeValue(forKey: id) else { return }
            if !navigation.isNewWindow, let url { if isAllowed { self.approve(url) } else { self.reject(url) } }
            answer(isAllowed)
        }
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
            visit = (next?.load ?? DesktopWebLoad(), next?.url ?? address, false, false)
        }
        guard var current = visit else { return }
        if stage == .redirected || stage == .committed { current.url = address }
        if stage == .committed { current.isCommitted = true }
        visit = stage == .finished ? nil : current
        if stage != .finished, request == nil { move(to: current.url) }
        switch stage {
        case .started: send(.started)
        case .redirected: send(.redirected(current.load))
        case .committed: commit(current.load, at: address)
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

    private func show(_ address: String) {
        guard address != reported else { return }
        reported = address
        guard request == nil, let address = URL(string: address) else { return }
        if visit?.isCommitted ?? true { change(shown: address) }
        move(to: address)
    }

    private func change(shown address: URL?) {
        if Self.origin(address?.absoluteString) == shownOrigin { shown = address }
    }

    private func receive(_ body: Any?, _ isMainFrame: Bool, _ sender: PlatformWebOrigin?) {
        let isKnown = !isMainFrame || sender == shownOrigin
        send(.message(PlatformWebMessage(body: body, isMainFrame: isMainFrame, origin: isKnown ? sender : nil)))
    }
}
