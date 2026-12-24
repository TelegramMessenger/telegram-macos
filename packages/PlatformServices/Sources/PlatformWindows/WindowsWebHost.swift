import Foundation
import PlatformServices

public struct WindowsWebOptions: Equatable {
    public let profile: String?
    public let isPrivate: Bool
    public let isInspectable: Bool
    public let isTransparent: Bool
    public let scripts: [String]
    public let schemes: [String]
}

public struct WindowsWebNavigation: Equatable {
    public enum Kind: Equatable { case newDocument, reload, history }

    public let id: UInt64
    public let url: String
    public let kind: Kind
    public let isUserInitiated: Bool
    public let isRedirect: Bool
    public let hasBody: Bool

    public init(id: UInt64, url: String, kind: Kind = .newDocument, isUserInitiated: Bool = false, isRedirect: Bool = false, hasBody: Bool = false) {
        (self.id, self.url, self.kind) = (id, url, kind)
        (self.isUserInitiated, self.isRedirect, self.hasBody) = (isUserInitiated, isRedirect, hasBody)
    }
}

public enum WindowsWebDialog { case alert, confirm, prompt, leave }
public enum WindowsWebPermission { case camera, microphone, other }

public enum WindowsWebEvent {
    case committed(UInt64)
    case completed(UInt64, status: Int32?)
    case download(UInt64?)
    case address(String)
    case title(String)
    case history(canGoBack: Bool)
    case message(String, source: String, isMainFrame: Bool)
    case newWindow(String, isUserInitiated: Bool)
    case dialog(WindowsWebDialog, String, (Bool) -> Void)
    case permission(WindowsWebPermission, (PlatformWebCaptureAnswer) -> Void)
    case resource(String, (PlatformWebResponse?) -> Void)
    case window(PlatformWindow?)
    case resized
    case closed
    case crashed
}

public protocol WindowsWebPageClient: AnyObject {
    func allows(_ navigation: WindowsWebNavigation) -> Bool
    func allowsFrame(_ navigation: WindowsWebNavigation) -> Bool
    func receive(_ event: WindowsWebEvent)
}

public protocol WindowsWebPage: AnyObject {
    var host: PlatformHost? { get }
    func navigate(to url: String)
    func reload()
    func stop()
    func call(_ method: String, _ parameters: String, completion: @escaping (String?) -> Void)
    func setBackground(_ color: PlatformColor)
    func close()
}

public protocol WindowsWebHost: AnyObject {
    func open(_ options: WindowsWebOptions, client: WindowsWebPageClient) -> WindowsWebPage?
    func clearCache()
}
