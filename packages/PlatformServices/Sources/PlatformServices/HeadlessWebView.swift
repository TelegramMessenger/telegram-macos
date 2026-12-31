import Foundation

public final class HeadlessWebViews: PlatformWebViews {
    public private(set) var views: [HeadlessWebView] = []
    public private(set) var cacheClears = 0
    public var opensLockedDownPages = true
    public var host: PlatformHost?
    private let schemes: Set<String> = ["http", "https", "file", "about", "data", "blob", "javascript", "ftp", "ws", "wss"]

    public init() {}

    public func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView {
        let view = HeadlessWebView(setup, handler)
        view.host = setup.isLockedDown && !opensLockedDownPages ? nil : host
        views.append(view)
        return view
    }

    public func canLoad(scheme: String) -> Bool { schemes.contains(scheme.lowercased()) }
    public func clearCache() { cacheClears += 1 }
}

public final class HeadlessWebAnswer<Answer> {
    public fileprivate(set) var value: Answer?
}

public final class HeadlessWebView: PlatformWebView {
    public enum Action: Equatable {
        case load(PlatformWebRequest), loadFile(URL), reload, stop, back, forward, go(Int), run(String)
        case find(String, backwards: Bool), call(String, isolated: Bool), background(PlatformColor), close
    }

    private final class Navigation: PlatformWebLoad {}

    public let setup: PlatformWebViewSetup
    public var host: PlatformHost?
    public private(set) var url: URL?
    public var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) = ([], [])
    public private(set) var actions: [Action] = []
    public var callResult: Result<Any?, PlatformWebScriptError> = .success(nil)
    public var canFind = true
    public var isFound = true
    private var handler: ((PlatformWebEvent) -> Void)?
    private var shown: URL?
    private var navigation: Navigation?

    init(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) {
        (self.setup, self.handler) = (setup, handler)
    }

    public var isClosed: Bool { handler == nil }
    public var scripts: [String] { actions.compactMap { if case let .run(script) = $0 { return script } else { return nil } } }

    @discardableResult public func send(_ event: PlatformWebEvent) -> Bool {
        handler?(event)
        return !isClosed
    }

    public func ask<Answer>(_ fallback: Answer, _ event: (PlatformReply<Answer>) -> PlatformWebEvent) -> HeadlessWebAnswer<Answer> {
        let answer = HeadlessWebAnswer<Answer>()
        send(event(PlatformReply(fallback: fallback) { answer.value = $0 }))
        return answer
    }

    public func serve(_ address: URL? = nil, isLink: Bool = false, redirects: [URL] = [], error: PlatformWebLoadError? = nil, isCommitted: Bool = false) {
        guard !isClosed, let first = address ?? url else { return }
        let navigation = address == nil ? self.navigation ?? Navigation() : Navigation()
        self.navigation = nil
        var hops = ([first] + redirects)[...], isStarted = false
        func follow() {
            guard let hop = hops.popFirst() else {
                if let error, !isCommitted { return fail(error) }
                shown = url
                send(.committed(navigation))
                send(error.map { .failed($0, isCommitted: true) } ?? .finished)
                return
            }
            if isStarted { move(to: hop) }
            let request = PlatformWebNavigationRequest(url: hop, isLink: isLink, isFromMainFrame: true, target: .mainFrame)
            send(.decide(request, PlatformReply(fallback: false) { [self] isAllowed in
                guard isAllowed else { return isStarted ? fail(.interrupted) : move(to: shown) }
                move(to: hop)
                send(isStarted ? .redirected(navigation) : .started)
                isStarted = true
                follow()
            }))
        }
        follow()
    }

    private func fail(_ error: PlatformWebLoadError) {
        move(to: shown)
        send(.failed(error, isCommitted: false))
    }

    private func move(to address: URL?) {
        guard !isClosed, url != address else { return }
        url = address
        if let address { send(.address(address)) }
    }

    private func perform(_ action: Action) { if !isClosed { actions.append(action) } }

    public func load(_ request: PlatformWebRequest) -> PlatformWebLoad? {
        guard !isClosed else { return nil }
        perform(.load(request))
        let navigation = Navigation()
        self.navigation = navigation
        move(to: request.url)
        return navigation
    }

    public func loadFile(_ url: URL) { perform(.loadFile(url)); move(to: url) }
    public func reload() { perform(.reload) }
    public func stopLoading() { perform(.stop) }
    public func goBack() { perform(.back) }
    public func goForward() { perform(.forward) }
    public func setBackground(_ color: PlatformColor) { perform(.background(color)) }

    public func go(to item: PlatformWebHistoryItem) {
        if let index = history.back.firstIndex(where: { $0 === item }) { perform(.go(index - history.back.count)) }
        else if let index = history.forward.firstIndex(where: { $0 === item }) { perform(.go(index + 1)) }
    }

    public func run(_ script: String, completion: ((Any?) -> Void)?) {
        guard !isClosed else { return }
        perform(.run(script))
        completion?(nil)
    }

    public func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        guard !isClosed else { return completion(.failure(PlatformWebScriptError("The page is closed."))) }
        perform(.call(function, isolated: isolated))
        completion(callResult)
    }

    public func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard !isClosed else { return completion(false) }
        perform(.find(text, backwards: backwards))
        completion(isFound && !text.isEmpty)
    }

    public func close() {
        perform(.close)
        handler = nil
        url = nil
    }
}
