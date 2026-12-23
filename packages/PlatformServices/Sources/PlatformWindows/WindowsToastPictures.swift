import Foundation
import PlatformServices

final class WindowsToastPictures {
    private let folder: URL

    init(folder: URL?) {
        self.folder = folder ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("\(ProcessInfo.processInfo.processName) notifications", isDirectory: true)
    }

    func save(_ image: PlatformImage, name: String) -> URL? {
        let file = folder.appendingPathComponent(name).appendingPathExtension("png")
        guard WindowsToast.source(file) != nil, let picture = PlatformPNG.notification(image) else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try picture.write(to: file, options: .atomic)
            return file
        } catch {
            return nil
        }
    }

    func remove(_ file: URL?) {
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    func removeAll() { try? FileManager.default.removeItem(at: folder) }
}
