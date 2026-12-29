import ExportArchive
import Foundation
import SwiftSignalKit
import TelegramCore

package func downloadedForExport(_ reference: MediaResourceReference, with engine: TelegramEngine, for location: MediaResourceUserLocation, as type: MediaResourceUserContentType, timeout: Double, isCancelled: () -> Bool, progress: () -> Float = { 0 }) -> EngineMediaResource.ResourceData? {
    let fetching = engine.resources.fetch(reference: reference, userLocation: location, userContentType: type).start()
    defer { fetching.dispose() }
    return exportBlockingFirst(engine.resources.data(resource: EngineMediaResource(reference.resource)) |> filter { $0.isComplete } |> take(1), timeout: timeout, isCancelled: isCancelled, progress: progress)
}

package final class ExportFileSaver {
    package private(set) var error: Error?

    package init() {}

    package func check() throws {
        if let error { throw error }
    }

    private func created(_ folder: String, of base: URL, for data: EngineMediaResource.ResourceData) -> URL? {
        guard FileManager.default.fileExists(atPath: data.storagePath) else { return nil }
        let directory = base.appendingPathComponent(folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    package func save(_ data: EngineMediaResource.ResourceData, as name: String, in folder: String, of base: URL) -> String? {
        guard let directory = created(folder, of: base, for: data), save(data, to: directory.appendingPathComponent(name)) else { return nil }
        return "\(folder)/\(name)"
    }

    package func save(_ data: EngineMediaResource.ResourceData, as name: ChatExportName, in folder: String, of base: URL) -> URL? {
        guard let directory = created(folder, of: base, for: data) else { return nil }
        let url = name.availableURL(in: directory), isFirst = error == nil
        if save(data, to: url) { return url }
        guard isFirst, (error as? CocoaError)?.code == .fileWriteUnknown else { return nil }
        error = nil
        let neutral = name.neutral.availableURL(in: directory)
        return save(data, to: neutral) ? neutral : nil
    }

    package func save(_ data: EngineMediaResource.ResourceData, to destination: URL) -> Bool {
        if FileManager.default.fileExists(atPath: destination.path) || data.export(to: destination.path) { return true }
        guard error == nil, let size = data.reader()?.contentSize else { return false }
        let isFull = EncryptedWebExport.availableCapacity(destination.deletingLastPathComponent()).map { $0 < size } ?? false
        error = CocoaError(isFull ? .fileWriteOutOfSpace : .fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        return false
    }
}
