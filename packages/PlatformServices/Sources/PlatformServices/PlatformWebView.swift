import Foundation

public protocol PlatformWebViews: AnyObject {
    func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView
    func canLoad(scheme: String) -> Bool
    func clearCache()
    var opensLockedDownPages: Bool { get }
    func removeData(from store: PlatformWebStore, completion: @escaping (Bool) -> Void)
}

public extension PlatformWebViews {
    var opensLockedDownPages: Bool { true }
    func removeData(from store: PlatformWebStore, completion: @escaping (Bool) -> Void) { completion(false) }
}

public protocol PlatformWebView: AnyObject {
    var host: PlatformHost? { get }
    var url: URL? { get }
    var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) { get }
    var canFind: Bool { get }
    @discardableResult func load(_ request: PlatformWebRequest) -> PlatformWebLoad?
    func loadFile(_ url: URL)
    func reload()
    func stopLoading()
    func goBack()
    func goForward()
    func go(to item: PlatformWebHistoryItem)
    func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void)
    func run(_ script: String, completion: ((Any?) -> Void)?)
    func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void)
    func setBackground(_ color: PlatformColor)
    func close()
}

public protocol PlatformWebLoad: AnyObject {}
public protocol PlatformWebHistoryItem: AnyObject {}

public enum PlatformWebStore: Equatable {
    case shared, ephemeral
    case profile(UUID)
}

public struct PlatformWebScript: Equatable {
    public enum Time { case documentStart, documentEnd }

    public let source: String
    public let time: Time
    public let mainFrameOnly: Bool

    public init(_ source: String, at time: Time = .documentStart, mainFrameOnly: Bool = false) {
        (self.source, self.time, self.mainFrameOnly) = (source, time, mainFrameOnly)
    }
}

public struct PlatformWebResponse {
    public let status: Int
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, headers: [String: String], body: Data) {
        (self.status, self.headers, self.body) = (status, headers, body)
    }
}

public final class PlatformWebViewSetup: PlatformWebViewConfiguration {
    public typealias Loader = (URL, PlatformReply<Result<PlatformWebResponse, Error>>) -> PlatformObservation?

    public let messageName: String
    public private(set) var store: PlatformWebStore
    public private(set) var isLockedDown = false
    public var scripts: [PlatformWebScript] = []
    public var loaders: [String: Loader] = [:]
    public var isInspectable = false
    public var isTransparent = false
    public var scrollsVertically = true

    public init(messageName: String, store: PlatformWebStore = .shared) {
        (self.messageName, self.store) = (messageName, store)
    }

    public func enableLockdown(ephemeral: Bool) {
        isLockedDown = true
        if ephemeral { store = .ephemeral }
    }
}

public struct PlatformWebRequest: Equatable {
    public let url: URL
    public let prefersCache: Bool
    public let timeout: TimeInterval
    public let referrer: String?

    public init(_ url: URL, prefersCache: Bool = false, timeout: TimeInterval = 60, referrer: String? = nil) {
        (self.url, self.prefersCache, self.timeout, self.referrer) = (url, prefersCache, timeout, referrer)
    }
}

public struct PlatformWebOrigin: Equatable {
    public let scheme: String
    public let host: String
    public let port: Int?

    public init?(scheme: String, host: String, port: Int?) {
        guard !scheme.isEmpty, !host.isEmpty else { return nil }
        (self.scheme, self.host, self.port) = (scheme.lowercased(), host.lowercased(), port == 0 ? nil : port)
    }
}

public struct PlatformWebMessage: Equatable {
    public let fields: [String: String]
    public let isMainFrame: Bool
    public let origin: PlatformWebOrigin?

    public init(body: Any?, isMainFrame: Bool, origin: PlatformWebOrigin?) {
        fields = (body as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
        (self.isMainFrame, self.origin) = (isMainFrame, origin)
    }
}

public struct PlatformWebNavigationRequest: Equatable {
    public enum Target { case mainFrame, subframe, newWindow }

    public let url: URL?
    public let isLink: Bool
    public let isFromMainFrame: Bool
    public let target: Target

    public init(url: URL?, isLink: Bool, isFromMainFrame: Bool, target: Target) {
        (self.url, self.isLink, self.isFromMainFrame, self.target) = (url, isLink, isFromMainFrame, target)
    }
}

public enum PlatformWebLoadError: Error {
    case cancelled, interrupted, hostNotFound, fileNotFound, other
}

public struct PlatformWebScriptError: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

public enum PlatformWebCapture: Int { case camera, microphone, cameraAndMicrophone }
public enum PlatformWebCaptureAnswer { case ask, allow, deny }

public enum PlatformWebEvent {
    case decide(PlatformWebNavigationRequest, PlatformReply<Bool>)
    case started
    case redirected(PlatformWebLoad?)
    case committed(PlatformWebLoad?)
    case finished
    case failed(PlatformWebLoadError, isCommitted: Bool)
    case message(PlatformWebMessage)
    case title(String)
    case address(URL)
    case canGoBack(Bool)
    case progress(Double)
    case window(PlatformWindow?)
    case resized
    case newWindow(URL)
    case closed
    case alert(String, PlatformReply<Void>)
    case confirm(String, PlatformReply<Bool>)
    case chooseFiles(multiple: Bool, folders: Bool, PlatformReply<[URL]?>)
    case capture(PlatformWebCapture, PlatformReply<PlatformWebCaptureAnswer>)
}
