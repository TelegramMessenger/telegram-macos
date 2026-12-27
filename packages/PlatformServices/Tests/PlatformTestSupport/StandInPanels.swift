import Foundation
import PlatformServices

public final class StandInPanels: PlatformFilePanels, PlatformPanel {
    public var answer: URL?, others: [URL] = [], isSilent = false, fails = false, types: [String: String] = [:], willSave: () -> Void = {}
    public private(set) var opened: [PlatformOpenPanelRequest] = [], saved: [String] = []

    public init() {}

    public func cancel() {}
    public func mimeType(forExtension ext: String) -> String? { types[ext] }

    public func open(_ request: PlatformOpenPanelRequest, host _: PlatformPanelHost, willPresent _: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        opened.append(request)
        if !isSilent { completion(answer.map { .chosen([$0] + others) } ?? (fails ? .failed : .cancelled)) }
        return self
    }

    public func save(_ request: PlatformSavePanelRequest, host _: PlatformPanelHost, willPresent _: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        saved.append(request.nameFieldStringValue)
        willSave()
        completion(answer.map { .chosen($0) } ?? .cancelled)
        return self
    }
}
