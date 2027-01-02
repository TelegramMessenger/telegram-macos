import InAppSettings
import SwiftSignalKit
import TelegramCore

struct DownloadedPath: Codable, Equatable {
    let id: EngineMedia.Id
    let downloadedPath: String
    let size: Int64
    let lastModified: Int32

    private enum CodingKeys: String, CodingKey {
        case id
        case downloadedPath = "dp"
        case size = "s"
        case lastModified = "lm"
    }
}

struct DownloadedFilesPaths: Codable, Equatable {
    let paths: [DownloadedPath]

    private enum CodingKeys: String, CodingKey {
        case paths = "p"
    }
}

func updateDownloadedFilePaths(_ engine: TelegramEngine, _ path: DownloadedPath) -> Signal<Never, NoError> {
    engine.preferences.update(id: ApplicationSpecificPreferencesKeys.downloadedPaths) { entry in
        var paths = entry?.get(DownloadedFilesPaths.self)?.paths ?? []
        paths.removeAll { $0.id == path.id }
        paths.append(path)
        return EnginePreferencesEntry(DownloadedFilesPaths(paths: paths))
    }
}
