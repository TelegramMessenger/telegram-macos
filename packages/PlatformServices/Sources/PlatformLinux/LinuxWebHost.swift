import Foundation
import PlatformServices

public struct LinuxWebNavigation: Equatable {
    public let url: String
    public let isLink: Bool
    public let isNewWindow: Bool

    public init(url: String, isLink: Bool = false, isNewWindow: Bool = false) {
        (self.url, self.isLink, self.isNewWindow) = (url, isLink, isNewWindow)
    }
}

public enum LinuxWebStage { case started, redirected, committed, finished }

public enum LinuxWebEvent {
    case navigation(LinuxWebNavigation, (Bool) -> Void)
    case load(LinuxWebStage)
    case failed(PlatformWebLoadError)
    case address(String)
    case title(String)
    case progress(Double)
    case history
    case message(body: Any?, isMainFrame: Bool, origin: String?)
    case newWindow(String)
    case alert(String, () -> Void)
    case confirm(String, (Bool) -> Void)
    case capture(PlatformWebCapture, (Bool) -> Void)
    case chooseFiles(multiple: Bool, ([URL]?) -> Void)
    case resource(String, (PlatformWebResponse?) -> Void)
    case window(PlatformWindow?)
    case resized
    case closed
    case crashed
}

public protocol LinuxWebPageClient: AnyObject {
    func receive(_ event: LinuxWebEvent)
}

public protocol LinuxWebPage: AnyObject {
    var host: PlatformHost? { get }
    var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) { get }
    func load(_ url: URL, prefersCache: Bool)
    func reload()
    func stop()
    func go(to item: PlatformWebHistoryItem)
    func run(_ script: String, completion: @escaping (Any?) -> Void)
    func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void)
    func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void)
    func setBackground(_ color: PlatformColor)
    func close()
}

public protocol LinuxWebHost: AnyObject {
    func open(_ setup: PlatformWebViewSetup, client: LinuxWebPageClient) -> LinuxWebPage?
    func clearCache()
}
