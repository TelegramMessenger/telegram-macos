import Foundation

public final class DesktopWebLoad: PlatformWebLoad {
    public init() {}
}

public protocol DesktopWebPage: AnyObject {
    var host: PlatformHost? { get }
    func reload()
    func stop()
    func setBackground(_ color: PlatformColor)
    func close()
}

open class DesktopWebView: PlatformWebView {
    public static let schemes: Set<String> = ["http", "https", "file", "about", "data", "blob", "javascript", "ws", "wss"]
    public static let closedError = PlatformWebScriptError("The page is closed.")
    public static let invalidArgumentsError = PlatformWebScriptError("The arguments can't be sent to the page.")

    public static func canLoad(scheme: String) -> Bool { schemes.contains(scheme.lowercased()) }

    public static func origin(_ address: String?) -> PlatformWebOrigin? {
        address.flatMap { URLComponents(string: $0) }.flatMap { PlatformWebOrigin(scheme: $0.scheme ?? "", host: $0.host ?? "", port: $0.port) }
    }

    private let loaders: DesktopWebLoaders
    private var handler: ((PlatformWebEvent) -> Void)?
    public private(set) var url: URL?
    public var shown: URL?
    private var title = ""
    private var canGoBack = false
    public private(set) var question = 0

    public init(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) {
        (loaders, self.handler) = (DesktopWebLoaders(setup), handler)
    }

    deinit { close() }

    open var desktopPage: DesktopWebPage? { nil }
    public var isOpen: Bool { handler != nil }
    public var shownOrigin: PlatformWebOrigin? { Self.origin(shown?.absoluteString) }
    public var host: PlatformHost? { desktopPage?.host }
    public var canFind: Bool { isOpen && desktopPage != nil }
    open var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) { ([], []) }

    public func send(_ event: PlatformWebEvent) { handler?(event) }
    public func nextQuestion() -> Int { question += 1; return question }
    public func serve(_ address: String, _ answer: @escaping (PlatformWebResponse?) -> Void) { loaders.serve(address, answer) }

    public func move(to address: URL?) {
        guard isOpen, url != address else { return }
        url = address
        if let address { send(.address(address)) }
    }

    public func change(title text: String) {
        guard isOpen, text != title else { return }
        title = text
        send(.title(text))
    }

    open func change(canGoBack isPossible: Bool) {
        guard isOpen, isPossible != canGoBack else { return }
        canGoBack = isPossible
        send(.canGoBack(isPossible))
    }

    public func open(_ url: URL, schedule: (@escaping () -> Void) -> Void, _ start: (DesktopWebLoad) -> Void) -> PlatformWebLoad? {
        guard isOpen else { return nil }
        let load = DesktopWebLoad()
        guard desktopPage != nil, url.scheme?.lowercased() != "javascript" else {
            schedule { [weak self] in self?.send(.failed(.other, isCommitted: false)) }
            return load
        }
        start(load)
        return load
    }

    public func decide(_ url: URL?, isLink: Bool, target: PlatformWebNavigationRequest.Target = .mainFrame, isFromMainFrame: Bool = true, _ answer: @escaping (Bool) -> Void) {
        send(.decide(PlatformWebNavigationRequest(url: url, isLink: isLink, isFromMainFrame: isFromMainFrame, target: target), PlatformReply(fallback: false, answer)))
    }

    public func decideNow(_ url: URL?, isLink: Bool, target: PlatformWebNavigationRequest.Target) -> Bool {
        var answer: Bool?, isWaiting = true
        decide(url, isLink: isLink, target: target) { if isWaiting { answer = $0 } }
        isWaiting = false
        return answer == true && isOpen
    }

    public func commit(_ load: PlatformWebLoad, at address: URL?, progress: Double? = nil) {
        shown = address
        change(title: "")
        if let progress { send(.progress(progress)) }
        send(.committed(load))
        send(.resized)
    }

    public func crash(isCommitted: Bool) {
        clearState()
        if !isCommitted { move(to: shown) }
        send(.failed(.other, isCommitted: isCommitted))
    }

    open func load(_ request: PlatformWebRequest) -> PlatformWebLoad? { nil }
    public func loadFile(_ url: URL) { _ = load(PlatformWebRequest(url)) }
    public func reload() { guard isOpen else { return }; clearPending(); desktopPage?.reload() }
    open func stopLoading() {}
    public func goBack() { history.back.last.map(go) }
    public func goForward() { history.forward.first.map(go) }
    open func go(to item: PlatformWebHistoryItem) {}
    open func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) { completion(false) }
    open func run(_ script: String, completion: ((Any?) -> Void)?) { completion?(nil) }
    open func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        completion(.failure(Self.closedError))
    }
    public func setBackground(_ color: PlatformColor) { if isOpen { desktopPage?.setBackground(color) } }
    open func clearPending() {}
    open func clearState() {}
    open func clearPage() {}

    public func close() {
        guard isOpen else { return }
        handler = nil
        (url, shown) = (nil, nil)
        clearState()
        loaders.cancel()
        desktopPage?.close()
        clearPage()
    }
}
