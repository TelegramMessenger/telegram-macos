import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit

public struct DownloadSource {
    public let resource: MediaResource
    public let name: String
    public let fetch: Signal<FetchResourceSourceType, FetchResourceError>

    public init(_ resource: MediaResource, name: String, fetch: Signal<FetchResourceSourceType, FetchResourceError>) { (self.resource, self.name, self.fetch) = (resource, name, fetch) }
}

public final class FileSaver {
    public enum Notice {
        case stored(URL)
        case failed(Error)
    }

    private let downloads: Downloads
    private let workspace: () -> PlatformWorkspace
    private let panels: () -> PlatformFilePanels
    private let notify: (Notice) -> Void
    private let queue = DispatchQueue(label: "org.telegram.client.downloads")

    public init(_ downloads: Downloads, workspace: @escaping @autoclosure () -> PlatformWorkspace = Platform.current.workspace, panels: @escaping @autoclosure () -> PlatformFilePanels = Platform.current.filePanels, notify: @escaping (Notice) -> Void) {
        (self.downloads, self.workspace, self.panels, self.notify) = (downloads, workspace, panels, notify)
    }

    private var folder: DownloadFolder { DownloadFolder(URL(fileURLWithPath: workspace().defaultDownloadDirectory, isDirectory: true)) }

    public func press(_ source: DownloadSource) {
        switch downloads.state(source.resource) {
        case .fetching: downloads.cancel(source.resource)
        case .remote: keep(source) { _ in }
        case .local: keep(source) { [weak self] in self?.show($0) }
        }
    }

    public func saveAs(_ source: DownloadSource) {
        let folder = folder.url, request = PlatformSavePanelRequest(nameFieldStringValue: DownloadName(source.name).text(in: folder), canCreateDirectories: true, directoryURL: folder)
        panels().save(request, host: .floating) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case let .chosen(target):
                    let replacing = FileManager.default.fileExists(atPath: target.path)
                    self?.store(source, { try DownloadFolder.write($0, to: target, replacing: replacing) }) {}
                case .cancelled: break
                case .failed: self?.keep(source) { self?.notify(.stored($0)) }
                }
            }
        }
    }

    private func show(_ file: URL) {
        let workspace = workspace()
        if workspace.revealsFiles { workspace.activateFileViewerSelecting([file]) } else { notify(.stored(file)) }
    }

    private func keep(_ source: DownloadSource, _ done: @escaping (URL) -> Void) {
        let folder = folder, name = DownloadName(source.name)
        store(source, { try folder.keep($0, as: name) }, done)
    }

    private func store<Stored>(_ source: DownloadSource, _ write: @escaping (String) throws -> Stored, _ done: @escaping (Stored) -> Void) {
        downloads.fetch(source.resource, source.fetch) { [queue, notify] fetched in
            queue.async {
                let stored = Result { try write(fetched.get()) }
                DispatchQueue.main.async {
                    switch stored {
                    case let .success(value): done(value)
                    case let .failure(error): notify(.failed(error))
                    }
                }
            }
        }
    }
}
