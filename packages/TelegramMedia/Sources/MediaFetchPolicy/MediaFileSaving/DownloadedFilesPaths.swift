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
    static let defaultValue = DownloadedFilesPaths(paths: [])

    let paths: [DownloadedPath]

    private enum CodingKeys: String, CodingKey {
        case paths = "p"
    }

    func path(for mediaId: EngineMedia.Id) -> DownloadedPath? {
        paths.first { $0.id == mediaId }
    }

    func withAddedPath(_ path: DownloadedPath) -> DownloadedFilesPaths {
        var paths = self.paths
        if let index = paths.firstIndex(where: { $0.id == path.id }) {
            paths[index] = path
        } else {
            paths.append(path)
        }
        return DownloadedFilesPaths(paths: paths)
    }
}

func downloadedFilePaths(_ engine: TelegramEngine) -> Signal<DownloadedFilesPaths, NoError> {
    return engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.downloadedPaths)) |> map { entry in
        return entry?.get(DownloadedFilesPaths.self) ?? DownloadedFilesPaths.defaultValue
    }
}

func updateDownloadedFilePaths(_ engine: TelegramEngine, _ f: @escaping(DownloadedFilesPaths) -> DownloadedFilesPaths) -> Signal<Never, NoError> {
    return engine.preferences.update(id: ApplicationSpecificPreferencesKeys.downloadedPaths) { EnginePreferencesEntry(f($0?.get(DownloadedFilesPaths.self) ?? .defaultValue)) }
}
