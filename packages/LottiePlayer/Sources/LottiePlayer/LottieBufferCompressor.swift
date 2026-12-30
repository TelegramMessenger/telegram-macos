import Foundation
import SwiftSignalKit
import FoundationUtils
import ApiCredentials

private let version = 74
private let cleanerQueue = Queue(name: "Lottie Cache Cleaner Queue", qos: DispatchQoS.default)

private enum LottieCacheDirectory {
    static var movedLegacyDirectory = false

    static let defaultDirectory: String = {
        let container = ApiEnvironment.containerURL!.path
        let path = container + "/lottie-animations"
        let legacy = container + "/trlottie-animations"
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: legacy) {
            if !fileManager.fileExists(atPath: path), (try? fileManager.moveItem(atPath: legacy, toPath: path)) != nil {
                movedLegacyDirectory = true
            } else {
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.removeItem(atPath: legacy)
                }
            }
        }
        return path + "/"
    }()

    static var directory: String {
        let path = defaultDirectory
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
        return path
    }
}

private final class CacheRemovable {
    fileprivate func start() {
        let signal = Signal<Void, NoError>.single(Void()) |> deliverOn(cleanerQueue) |> then(Signal<Void, NoError>.single(Void()) |> delay(30 * 60, queue: cleanerQueue) |> restart)
        _ = signal.start(next: {
            self.clean()
        })
    }

    private func clean() {
        let fileURLs = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: LottieCacheDirectory.directory), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        if let fileURLs {
            for url in fileURLs {
                let path = url.path
                let name = path.nsstring.lastPathComponent
                if !name.contains("-v\(version)-") {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                if let index = name.range(of: "-lt", options: .backwards) {
                    let tail = String(name[index.upperBound...])
                    if let until = tail.range(of: "-"), let liveTime = TimeInterval(tail[..<until.lowerBound]) {
                        if let createdAt = FileManager.default.modificationDateForFileAtPath(path: path),
                           createdAt.timeIntervalSince1970 + liveTime < Date().timeIntervalSince1970 {
                            try? FileManager.default.removeItem(at: url)
                        }
                        continue
                    }
                }
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

private let cleaner = CacheRemovable()

public func startLottieCacheCleaner() {
    cleaner.start()
}

@discardableResult
public func prepareLottieFrameCacheDirectory() -> Bool {
    try? FileManager.default.createDirectory(atPath: LottieCacheDirectory.defaultDirectory, withIntermediateDirectories: true, attributes: nil)
    return LottieCacheDirectory.movedLegacyDirectory
}
