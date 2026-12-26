import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore

struct DownloadedPath: Codable, Equatable {
    let id: MediaId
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

    func path(for mediaId: MediaId) -> DownloadedPath? {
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

func downloadedFilePaths(_ postbox: Postbox) -> Signal<DownloadedFilesPaths, NoError> {
    return postbox.transaction { transaction in
        return transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.downloadedPaths)?.get(DownloadedFilesPaths.self) ?? DownloadedFilesPaths.defaultValue
    }
}

func updateDownloadedFilePaths(_ postbox: Postbox, _ f: @escaping(DownloadedFilesPaths) -> DownloadedFilesPaths) -> Signal<Never, NoError> {
    return postbox.updateSetting(ApplicationSpecificPreferencesKeys.downloadedPaths, default: .defaultValue, f) |> ignoreValues
}
