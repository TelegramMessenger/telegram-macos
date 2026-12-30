import Foundation
import PlatformServices

private final class WindowsWebHistoryItem: PlatformWebHistoryItem {
    let id: Int
    init(_ id: Int) { self.id = id }
}

final class WindowsWebView: DesktopWebView, WindowsWebPageClient {
    private struct Visit {
        let load: DesktopWebLoad
        let isRequested: Bool
        var referrer: String?
        var id: UInt64
        var isStarted = false
        var isCommitted = false
        var isRefused = false
        var isHeld = false
    }

    private struct Request {
        let load: DesktopWebLoad
        let url: URL
        let referrer: String?
    }

    private struct Approval {
        let url: String
        var visit: Visit
    }

    var page: WindowsWebPage?
    private let later: (TimeInterval, @escaping () -> Void) -> Void
    private var visit: Visit?
    private var request: Request?
    private var approval: Approval?
    private var notLinks: [Bool: String] = [:]
    private var notLinkIDs: Set<UInt64> = []
    private var isStopping = false
    private var entries: (list: [WindowsWebHistoryItem], current: Int) = ([], 0)

    init(_ setup: PlatformWebViewSetup, later: @escaping (TimeInterval, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) },
         _ handler: @escaping (PlatformWebEvent) -> Void) {
        self.later = later
        super.init(setup, handler)
    }

    override var desktopPage: DesktopWebPage? { page }
    override var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) {
        guard isOpen, entries.list.indices.contains(entries.current) else { return ([], []) }
        return (Array(entries.list[..<entries.current]), Array(entries.list[(entries.current + 1)...]))
    }

    override func load(_ request: PlatformWebRequest) -> PlatformWebLoad? {
        open(request.url, schedule: { self.later(0, $0) }) { load in
            self.request = Request(load: load, url: request.url, referrer: request.referrer)
            move(to: request.url)
            clearPending()
            if isOpen { navigate(to: request.url.absoluteString, referrer: request.referrer) }
        }
    }

    private func navigate(to address: String, referrer: String?) {
        guard let referrer else { page?.navigate(to: address); return }
        let asked = question
        call("Page.navigate", ["url": address, "referrer": referrer]) { [weak self] answer in
            guard let self, answer == nil, asked == question else { return }
            page?.navigate(to: address)
        }
    }

    override func stopLoading() {
        guard isOpen else { return }
        if request != nil {
            request = nil
            if visit?.isStarted != true || visit?.isCommitted == true { move(to: shown) }
        }
        clearPending()
        if let visit, visit.isStarted, !visit.isRefused { isStopping = true }
        page?.stop()
    }

    override func go(to item: PlatformWebHistoryItem) {
        guard isOpen, let item = item as? WindowsWebHistoryItem, entries.list.contains(where: { $0 === item }) else { return }
        clearPending()
        call("Page.navigateToHistoryEntry", ["entryId": item.id]) { _ in }
    }

    override func clearPending() {
        _ = nextQuestion()
        approval = nil
        guard let held = visit, held.isHeld else { return }
        visit = nil
        if request == nil { move(to: shown) }
        if held.isStarted { send(.failed(.cancelled, isCommitted: false)) }
    }

    override func clearState() {
        (visit, request, approval, notLinks, notLinkIDs) = (nil, nil, nil, [:], [])
        _ = nextQuestion()
    }

    override func clearPage() { page = nil }

    private func call(_ method: String, _ parameters: [String: Any], completion: @escaping (String?) -> Void) {
        guard isOpen, let page, let parameters = WindowsWebScripts.json(parameters) else { return completion(nil) }
        page.call(method, parameters, completion: completion)
    }

    private func evaluate(_ expression: String, world: Int?, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        var parameters: [String: Any] = ["expression": expression, "awaitPromise": true, "returnByValue": true]
        parameters["contextId"] = world
        call("Runtime.evaluate", parameters) { completion(WindowsWebScripts.result($0)) }
    }

    override func run(_ script: String, completion: ((Any?) -> Void)?) {
        guard isOpen else { return }
        evaluate(script, world: nil) { result in completion?((try? result.get()) ?? nil) }
    }

    override func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        guard isOpen else { return completion(.failure(Self.closedError)) }
        guard let expression = WindowsWebScripts.function(function, arguments) else { return completion(.failure(Self.invalidArgumentsError)) }
        guard isolated else { return evaluate(expression, world: nil, completion: completion) }
        let missing = PlatformWebScriptError("The page has no separate world.")
        call("Page.getFrameTree", [:]) { [weak self] answer in
            let tree = WindowsWebScripts.object(answer)?["frameTree"] as? [String: Any]
            guard let self, let frame = (tree?["frame"] as? [String: Any])?["id"] as? String else { return completion(.failure(missing)) }
            self.call("Page.createIsolatedWorld", ["frameId": frame, "worldName": "telegram"]) { [weak self] answer in
                guard let self, let world = WindowsWebScripts.object(answer)?["executionContextId"] as? Int else { return completion(.failure(missing)) }
                self.evaluate(expression, world: world, completion: completion)
            }
        }
    }

    override func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard isOpen, !text.isEmpty else { return completion(false) }
        call("return window.find(text, false, backwards, true)", arguments: ["text": text, "backwards": backwards], isolated: true) { result in
            completion(((try? result.get()) ?? nil) as? Bool ?? false)
        }
    }

    private func matches(_ url: URL, _ address: String) -> Bool {
        var text = url.absoluteString
        if text == address || URL(string: address) == url { return true }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return text + "/" == address }
        guard url.host?.isEmpty == false, URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedPath.isEmpty == true else { return false }
        text.insert("/", at: text.firstIndex { $0 == "?" || $0 == "#" } ?? text.endIndex)
        return text == address
    }

    func allows(_ navigation: WindowsWebNavigation) -> Bool {
        guard isOpen else { return false }
        if navigation.isRedirect, let current = visit, current.id == navigation.id {
            guard !current.isRefused else { return false }
            return ask(navigation, current)
        }
        if let approved = approval, approved.url == navigation.url {
            (approval, visit) = (nil, nil)
            var next = approved.visit
            next.id = navigation.id
            return proceed(next, navigation.url)
        }
        clearPending()
        endPrevious(.cancelled)
        let requested = request.flatMap { matches($0.url, navigation.url) ? $0 : nil }
        request = nil
        return ask(navigation, Visit(load: requested?.load ?? DesktopWebLoad(), isRequested: requested != nil, referrer: requested?.referrer, id: navigation.id))
    }

    private func endPrevious(_ error: PlatformWebLoadError) {
        guard let previous = visit, previous.isStarted, !previous.isCommitted, !previous.isRefused else { return }
        visit = nil
        isStopping = false
        send(.failed(error, isCommitted: false))
    }

    private func ask(_ navigation: WindowsWebNavigation, _ next: Visit) -> Bool {
        let address = URL(string: navigation.url)
        if next.isStarted || navigation.kind == .history { move(to: address) }
        let isLink = isLink(navigation, isMainFrame: true) && navigation.kind == .newDocument && !next.isRequested
        let asked = nextQuestion()
        var isWaiting = true, answer: Bool?
        decide(address, isLink: isLink) { [weak self] isAllowed in
            if isWaiting { answer = isAllowed } else { self?.answered(isAllowed, asked, navigation, next) }
        }
        isWaiting = false
        guard isOpen, asked == question else { return false }
        switch answer {
        case true?: return proceed(next, navigation.url)
        case false?: refuse(next)
        case nil:
            var held = next
            (held.isRefused, held.isHeld) = (true, true)
            visit = held
        }
        return false
    }

    private func answered(_ isAllowed: Bool, _ asked: Int, _ navigation: WindowsWebNavigation, _ next: Visit) {
        guard isOpen, asked == question else { return }
        guard isAllowed, !navigation.hasBody else { return refuse(next) }
        approval = Approval(url: navigation.url, visit: next)
        navigate(to: navigation.url, referrer: next.referrer)
    }

    private func refuse(_ next: Visit) {
        var refused = next
        refused.isRefused = true
        visit = refused
        move(to: shown)
        if next.isStarted { send(.failed(.interrupted, isCommitted: false)) }
    }

    private func proceed(_ next: Visit, _ address: String) -> Bool {
        var next = next
        let isRedirect = next.isStarted
        next.isStarted = true
        visit = next
        move(to: URL(string: address))
        send(isRedirect ? .redirected(next.load) : .started)
        send(.progress(0.1))
        return isOpen
    }

    func allowsFrame(_ navigation: WindowsWebNavigation) -> Bool {
        guard isOpen else { return false }
        if navigation.url == "about:blank" || navigation.url == "about:srcdoc" { return true }
        return decideNow(URL(string: navigation.url), isLink: isLink(navigation, isMainFrame: false), target: .subframe)
    }

    private func isLink(_ navigation: WindowsWebNavigation, isMainFrame: Bool) -> Bool {
        if !navigation.isRedirect, notLinks.removeValue(forKey: isMainFrame) == navigation.url || navigation.hasBody, navigation.isUserInitiated { notLinkIDs.insert(navigation.id) }
        return navigation.isUserInitiated && !notLinkIDs.contains(navigation.id)
    }

    func receive(_ event: WindowsWebEvent) {
        guard isOpen else { return refuse(event) }
        switch event {
        case let .decide(navigation, answer):
            let target: PlatformWebNavigationRequest.Target = navigation.isFrame ? .subframe : .mainFrame
            decide(URL(string: navigation.url), isLink: navigation.isUserInitiated, target: target, isFromMainFrame: !navigation.isFrame, answer)
        case let .committed(id): commit(id)
        case let .completed(id, status): complete(id, status)
        case let .download(id): interrupt(id)
        case let .address(address): show(address)
        case let .title(text): change(title: text)
        case let .history(canGoBack): change(canGoBack: canGoBack)
        case let .message(json, source, isMainFrame):
            let body = WindowsWebScripts.object(json), origin = Self.origin(source)
            if let address = body?["notLink"] as? String { return notLinks[isMainFrame] = address }
            let isKnown = isMainFrame && origin != nil && origin == (body?["origin"] as? String).flatMap(Self.origin)
            send(.message(PlatformWebMessage(body: body?["fields"], isMainFrame: isMainFrame, origin: isKnown ? origin : nil)))
        case let .newWindow(address, isUserInitiated): openWindow(address, isUserInitiated)
        case let .dialog(kind, text, answer): ask(kind, text, answer)
        case let .permission(kind, answer): ask(kind, answer)
        case let .resource(address, answer): serve(address, answer)
        case let .window(window): send(.window(window))
        case .resized: send(.resized)
        case .closed: send(.closed)
        case .crashed: crash(isCommitted: request == nil && visit?.isCommitted ?? true)
        }
    }

    private func refuse(_ event: WindowsWebEvent) {
        switch event {
        case let .dialog(kind, _, answer): answer(kind == .leave)
        case let .permission(_, answer): answer(.deny)
        case let .resource(_, answer): answer(nil)
        default: break
        }
    }

    private func commit(_ id: UInt64) {
        guard var current = visit, current.id == id, current.isStarted, !current.isRefused, !current.isCommitted else { return }
        current.isCommitted = true
        (visit, notLinks, notLinkIDs) = (current, [:], [])
        isStopping = false
        commit(current.load, at: url, progress: 0.5)
    }

    private func complete(_ id: UInt64, _ status: Int32?) {
        guard let current = visit, current.id == id, current.isStarted, !current.isRefused else { return }
        if current.isCommitted {
            let isStopped = isStopping || status == 9
            (visit, isStopping) = (nil, false)
            if isStopped { return send(.failed(.cancelled, isCommitted: true)) }
            if let status, status != 0 { return send(.failed(PlatformWebLoadError(windowsStatus: status), isCommitted: true)) }
            send(.progress(1))
            return send(.finished)
        }
        if isStopping { return fail(.cancelled) }
        guard status == 9 else { return fail(PlatformWebLoadError(windowsStatus: status)) }
        later(0.2) { [weak self] in
            guard let self, self.visit?.id == id else { return }
            self.fail(.other)
        }
    }

    private func interrupt(_ id: UInt64?) {
        guard let current = visit, current.isStarted, !current.isCommitted, !current.isRefused, id == nil || id == current.id else { return }
        fail(.interrupted)
    }

    private func fail(_ error: PlatformWebLoadError) {
        visit = nil
        isStopping = false
        if request == nil { move(to: shown) }
        send(.failed(error, isCommitted: false))
    }

    private func show(_ address: String) {
        guard visit.map({ $0.isCommitted || !$0.isStarted }) ?? true, let address = URL(string: address) else { return }
        shown = address
        if let request {
            guard matches(request.url, address.absoluteString) else { return }
            self.request = nil
        }
        move(to: address)
    }

    override func change(canGoBack isPossible: Bool) {
        super.change(canGoBack: isPossible)
        call("Page.getNavigationHistory", [:]) { [weak self] answer in
            guard let self, self.isOpen, let answer = WindowsWebScripts.object(answer), let current = answer["currentIndex"] as? Int,
                  let list = answer["entries"] as? [[String: Any]] else { return }
            let known = Dictionary(self.entries.list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ids = list.compactMap { $0["id"] as? Int }
            self.entries = (ids.map { known[$0] ?? WindowsWebHistoryItem($0) }, current)
        }
    }

    private func openWindow(_ address: String, _ isUserInitiated: Bool) {
        let url = URL(string: address)
        guard decideNow(url, isLink: isUserInitiated, target: .newWindow), let url else { return }
        send(.newWindow(url))
    }

    private func ask(_ kind: WindowsWebDialog, _ text: String, _ answer: @escaping (Bool) -> Void) {
        switch kind {
        case .alert: send(.alert(text, PlatformReply(fallback: ()) { answer(true) }))
        case .confirm: send(.confirm(text, PlatformReply(fallback: false, answer)))
        case .prompt: answer(false)
        case .leave: answer(true)
        }
    }

    private func ask(_ kind: WindowsWebPermission, _ answer: @escaping (PlatformWebCaptureAnswer) -> Void) {
        switch kind {
        case .camera: send(.capture(.camera, PlatformReply(fallback: .ask, answer)))
        case .microphone: send(.capture(.microphone, PlatformReply(fallback: .ask, answer)))
        case .other: answer(.deny)
        }
    }
}
