import TelegramContext
import Foundation
import InputDataUI
import PlatformServices

public struct MiniAppAgentInfo {
    public let id: Int
    public let kind: String
    public let title: String
    public let url: String
    public let bot: String?
    public let mainButton: String?
    public let secondaryButton: String?
    public let hasBackButton: Bool
    public let hasSettings: Bool
    public let isFront: Bool
}

public enum MiniAppAgentControl: String {
    case main
    case secondary
    case back
    case settings
    case reload
    case close
}

protocol MiniAppAgentPage: AnyObject {
    var agentWebView: PlatformWebView? { get }
    var agentScreen: LoomScreenController? { get }
    func agentInfo(id: Int) -> MiniAppAgentInfo
    func agentPress(_ control: MiniAppAgentControl) -> Bool
    func agentText(limit: Int) -> String?
}

extension MiniAppAgentPage {
    var agentScreen: LoomScreenController? { nil }

    var agentHost: PlatformHost? {
        if let screen = agentScreen, screen.isLoaded() { return screen.view }
        return agentWebView?.host
    }

    func agentText(limit: Int) -> String? {
        return nil
    }
}

public enum MiniAppAgentBridge {
    private final class Entry {
        weak var page: MiniAppAgentPage?
        init(_ page: MiniAppAgentPage) {
            self.page = page
        }
    }

    private static var entries: [Int: Entry] = [:]
    private static var nextId = 1

    static func register(_ page: MiniAppAgentPage) {
        assert(Thread.isMainThread)
        entries = entries.filter { $0.value.page != nil && $0.value.page !== page }
        entries[nextId] = Entry(page)
        nextId += 1
    }

    private static func page(_ id: Int) -> MiniAppAgentPage? {
        return entries[id]?.page
    }

    public static func list() -> [MiniAppAgentInfo] {
        assert(Thread.isMainThread)
        entries = entries.filter { $0.value.page != nil }
        return entries.sorted { $0.key < $1.key }.compactMap { id, entry in
            entry.page.map { $0.agentInfo(id: id) }
        }
    }

    public static func press(_ id: Int, control: MiniAppAgentControl) -> Bool {
        assert(Thread.isMainThread)
        return page(id)?.agentPress(control) ?? false
    }

    public static func read(_ id: Int, limit: Int) -> String? {
        assert(Thread.isMainThread)
        return page(id)?.agentText(limit: limit)
    }

    public static func shown(in window: PlatformWindow) -> (info: MiniAppAgentInfo, host: PlatformHost)? {
        assert(Thread.isMainThread)
        entries = entries.filter { $0.value.page != nil }
        for (id, entry) in entries.sorted(by: { $0.key > $1.key }) {
            guard let page = entry.page, let host = page.agentHost, host.hostWindow === window, !host.isConcealed, !host.exposedBounds.isEmpty else {
                continue
            }
            return (page.agentInfo(id: id), host)
        }
        return nil
    }

    public static func evaluate(_ id: Int, body: String, arguments: [String: Any], pageWorld: Bool, completion: @escaping (Any?, String?) -> Void) {
        assert(Thread.isMainThread)
        guard let webView = page(id)?.agentWebView else {
            completion(nil, "That mini app is closed.")
            return
        }
        guard #available(macOS 11.0, *) else {
            completion(nil, "Controlling mini apps needs macOS 11 or later.")
            return
        }
        webView.call(body, arguments: arguments, isolated: !pageWorld) { result in
            switch result {
            case let .success(value): completion(value, nil)
            case let .failure(error): completion(nil, error.message)
            }
        }
    }

    static func isFront(_ host: PlatformHost?) -> Bool {
        guard let window = host?.hostWindow as? PageWindow else { return false }
        return window.isVisible && (window.isKeyWindow || window.isMainWindow || Platform.current.application.keyWindow == nil)
    }
}
