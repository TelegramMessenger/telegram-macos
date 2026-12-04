import Foundation
import LoomCore

typealias PeerId = Int64

protocol AccountContextProtocol: AnyObject {
    var window: ExportFixtureContext { get }
}

public final class ExportFixtureContext: AccountContextProtocol {
    public let pickedPath: String?
    public let effect: (String, [Value]) -> Void

    public init(pickedPath: String?, effect: @escaping (String, [Value]) -> Void) {
        self.pickedPath = pickedPath
        self.effect = effect
    }

    var window: ExportFixtureContext { self }
}

func selectFolder(for context: ExportFixtureContext, completion: (String) -> Void) {
    if let path = context.pickedPath { completion(path) }
}

func startChatExport(context: any AccountContextProtocol, peerId: PeerId, peerTitle: String, settings: ChatExportSettings) {
    context.window.effect("chatExport", [
        .int(Int(peerId)), .string(peerTitle), .int(Int(settings.mediaTypes.rawValue)), .int(Int(settings.sizeLimit)),
        .string(settings.path), settings.fromTimestamp.map { .int(Int($0)) } ?? .null,
        settings.untilTimestamp.map { .int(Int($0)) } ?? .null, .bool(settings.encrypted),
    ])
}

func beginFullExport(context: any AccountContextProtocol, settings: FullExportSettings, closeSettings: () -> Void) {
    context.window.effect("accountExport", [
        .int(Int(settings.sections.rawValue)), .int(Int(settings.mediaTypes.rawValue)), .int(Int(settings.sizeLimit)),
        .string(settings.path), .int(Int(settings.format.rawValue)), .bool(settings.encrypted),
    ])
    closeSettings()
}
