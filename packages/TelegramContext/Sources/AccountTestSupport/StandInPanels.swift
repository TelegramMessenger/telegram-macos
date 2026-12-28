import Foundation
import PlatformServices

public final class StandInPanels: OpenPanelPhotoPicker, PlatformPanel {
    public var answer: URL?
    public var others: [URL] = []
    public var isSilent = false
    public var fails = false
    public var types: [String: String] = [:]
    public var willSave: () -> Void = {}
    public private(set) var opened: [PlatformOpenPanelRequest] = []
    public private(set) var saved: [String] = []
    public private(set) var window: AnyObject?

    public init() {}

    public func cancel() {}
    public func mimeType(forExtension ext: String) -> String? { types[ext] }

    public func open(_ request: PlatformOpenPanelRequest, host _: PlatformPanelHost, willPresent _: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        opened.append(request)
        if !isSilent { completion(answer.map { .chosen([$0] + others) } ?? (fails ? .failed : .cancelled)) }
        return self
    }

    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        saved.append(request.nameFieldStringValue)
        if case let .above(owner) = host { window = owner }
        willPresent?(self)
        willSave()
        completion(answer.map { .chosen($0) } ?? (fails ? .failed : .cancelled))
        return self
    }
}
