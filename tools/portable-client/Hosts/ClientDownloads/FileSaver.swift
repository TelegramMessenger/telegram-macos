import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit

public struct DownloadSource {
    public let resource: MediaResource, name: String
    public let message: MessageId?
    public let fetch: Signal<FetchResourceSourceType, FetchResourceError>

    public init(_ resource: MediaResource, name: String, message: MessageId? = nil, fetch: Signal<FetchResourceSourceType, FetchResourceError>) { (self.resource, self.name, self.message, self.fetch) = (resource, name, message, fetch) }
}

public final class FileSaver {
    public enum Notice {
        case stored(URL)
        case failed(Error)
    }

    public static let panelsMayBeMissing = DownloadName.System.current == .other
    public var finished: (DownloadSource) -> Void = { _ in }
    private let downloads: Downloads, panelsMayBeMissing: Bool
    private let workspace: () -> PlatformWorkspace, panels: () -> PlatformFilePanels
    private let notify: (Notice) -> Void
    private let queue = DispatchQueue(label: "org.telegram.client.downloads")

    public init(_ downloads: Downloads, workspace: @escaping @autoclosure () -> PlatformWorkspace = Platform.current.workspace, panels: @escaping @autoclosure () -> PlatformFilePanels = Platform.current.filePanels,
                panelsMayBeMissing: Bool = FileSaver.panelsMayBeMissing, notify: @escaping (Notice) -> Void) {
        (self.downloads, self.workspace, self.panels, self.panelsMayBeMissing, self.notify) = (downloads, workspace, panels, panelsMayBeMissing, notify)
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
        let folder = folder.url, workspace = workspace(), request = PlatformSavePanelRequest(nameFieldStringValue: DownloadName(source.name).text(in: folder), canCreateDirectories: true, directoryURL: folder)
        panels().save(request, host: .floating) { [weak self, panelsMayBeMissing] result in
            let seen = result.value.flatMap(DownloadFolder.attributes)
            DispatchQueue.main.async {
                switch result {
                case let .chosen(target):
                    self?.store(source, {
                        try DownloadFolder.write($0, to: target, replacing: seen)
                        workspace.markDownloaded(target)
                    }) {}
                case .cancelled: break
                case .failed where panelsMayBeMissing: self?.keep(source) { self?.notify(.stored($0)) }
                case .failed: self?.notify(.failed(CocoaError(.fileWriteUnknown)))
                }
            }
        }
    }

    public func savePhotos(_ sources: [DownloadSource], stillAvailable: @escaping () -> Bool) {
        guard sources.count > 1, stillAvailable() else { return }
        let request = PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, canCreateDirectories: true, directoryURL: folder.url)
        panels().open(request, host: .floating) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, stillAvailable() else { return }
                if case .cancelled = result { return }
                guard case let .chosen(urls) = result, urls.count == 1, let directory = urls.first, directory.isFileURL else {
                    return self.notify(.failed(CocoaError(.fileWriteUnknown)))
                }
                self.fetchPhotos(sources[...], files: [], directory: directory, stillAvailable: stillAvailable)
            }
        }
    }

    private func fetchPhotos(_ sources: ArraySlice<DownloadSource>, files: [ChatPhotoBatchWriter.File], directory: URL, stillAvailable: @escaping () -> Bool) {
        if let source = sources.first {
            downloads.fetch(source.resource, source.fetch) { [weak self] result in
                guard let self, stillAvailable() else { return }
                do {
                    let file = ChatPhotoBatchWriter.File(source: URL(fileURLWithPath: try result.get()), name: DownloadName(source.name).text(in: directory))
                    self.fetchPhotos(sources.dropFirst(), files: files + [file], directory: directory, stillAvailable: stillAvailable)
                } catch {
                    self.notify(.failed(error))
                }
            }
            return
        }
        let workspace = workspace()
        queue.async { [weak self] in
            let result = Result {
                try ChatPhotoBatchWriter.copy(files, to: directory) { DispatchQueue.main.sync { !stillAvailable() } }.forEach(workspace.markDownloaded)
            }
            DispatchQueue.main.async {
                guard let self, stillAvailable() else { return }
                switch result {
                case .success: self.notify(.stored(directory))
                case let .failure(error): self.notify(.failed(error))
                }
            }
        }
    }

    private func show(_ file: URL) {
        let workspace = workspace()
        if workspace.revealsFiles { workspace.activateFileViewerSelecting([file]) } else { notify(.stored(file)) }
    }

    private func keep(_ source: DownloadSource, _ done: @escaping (URL) -> Void) {
        let folder = folder, name = DownloadName(source.name), workspace = workspace()
        store(source, { try folder.keep($0, as: name, saved: workspace.markDownloaded) }, done)
    }

    private func store<Stored>(_ source: DownloadSource, _ write: @escaping (String) throws -> Stored, _ done: @escaping (Stored) -> Void) {
        downloads.fetch(source.resource, source.fetch) { [weak self, queue, notify] fetched in
            queue.async {
                let stored = Result { try write(fetched.get()) }
                DispatchQueue.main.async {
                    switch stored {
                    case let .success(value):
                        self?.finished(source)
                        done(value)
                    case let .failure(error): notify(.failed(error))
                    }
                }
            }
        }
    }
}
