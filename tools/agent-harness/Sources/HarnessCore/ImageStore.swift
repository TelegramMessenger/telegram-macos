import Foundation
import CryptoKit

public struct ImageStore {
    public static let imageDirectory = "https://cloud.debian.org/images/cloud/trixie/latest"
    public static let archiveName = "debian-13-genericcloud-arm64.tar.xz"

    private let paths: HarnessPaths
    private let journal: Journal
    public enum Stage {
        case cached
        case downloading
        case extracting
    }

    public var onDownloadProgress: ((Int64, Int64) -> Void)?
    public var onStage: ((Stage) -> Void)?

    public init(paths: HarnessPaths, journal: Journal) {
        self.paths = paths
        self.journal = journal
    }

    public func prepareWorkingDisk(sizeGB: UInt64) throws {
        let expected = try expectedChecksum()
        if FileManager.default.fileExists(atPath: paths.imageArchive.path), try sha512(of: paths.imageArchive) == expected {
            journal.log("image", "using cached \(ImageStore.archiveName)")
            onStage?(.cached)
        } else {
            onStage?(.downloading)
            try download(URL(string: "\(ImageStore.imageDirectory)/\(ImageStore.archiveName)")!, to: paths.imageArchive)
            let actual = try sha512(of: paths.imageArchive)
            guard actual == expected else {
                try? FileManager.default.removeItem(at: paths.imageArchive)
                throw HarnessError.download("checksum mismatch for \(ImageStore.archiveName)")
            }
            journal.log("image", "checksum verified")
        }

        let extractDirectory = paths.cache.appendingPathComponent("extract", isDirectory: true)
        try? FileManager.default.removeItem(at: extractDirectory)
        try FileManager.default.createDirectory(at: extractDirectory, withIntermediateDirectories: true)
        journal.log("image", "extracting disk image")
        onStage?(.extracting)
        try run("/usr/bin/tar", ["-xJf", paths.imageArchive.path, "-C", extractDirectory.path])
        let raw = extractDirectory.appendingPathComponent("disk.raw")
        guard FileManager.default.fileExists(atPath: raw.path) else {
            throw HarnessError.provisioning("disk.raw is missing from the image archive")
        }
        keepPreviousDisk()
        try? FileManager.default.removeItem(at: paths.disk)
        try FileManager.default.moveItem(at: raw, to: paths.disk)
        try? FileManager.default.removeItem(at: extractDirectory)

        let handle = try FileHandle(forWritingTo: paths.disk)
        let target = sizeGB * 1024 * 1024 * 1024
        if try handle.seekToEnd() < target {
            try handle.truncate(atOffset: target)
        }
        try handle.close()
        journal.log("image", "working disk ready (\(sizeGB) GB sparse)")
    }

    func keepPreviousDisk() {
        let manager = FileManager.default
        guard paths.isProvisioned, manager.fileExists(atPath: paths.disk.path) else {
            return
        }
        if Harness.keepAsResetCopy(paths) {
            journal.log("image", "kept the agent's previous disk as \(paths.diskBackup.lastPathComponent) before rebuilding")
        }
    }

    public func makeSeed(userData: String, metaData: String) throws {
        let directory = paths.cache.appendingPathComponent("seed", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try userData.write(to: directory.appendingPathComponent("user-data"), atomically: true, encoding: .utf8)
        try metaData.write(to: directory.appendingPathComponent("meta-data"), atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: paths.seed)
        try run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-iso", "-joliet", "-default-volume-name", "cidata", "-o", paths.seed.path, directory.path])
        try? FileManager.default.removeItem(at: directory)
    }

    private func expectedChecksum() throws -> String {
        let url = URL(string: "\(ImageStore.imageDirectory)/SHA512SUMS")!
        let saved = paths.cache.appendingPathComponent("SHA512SUMS")
        let data: Data
        do {
            data = try fetch(url)
            try? FileManager.default.createDirectory(at: paths.cache, withIntermediateDirectories: true)
            try? data.write(to: saved, options: .atomic)
        } catch {
            guard let cached = try? Data(contentsOf: saved), FileManager.default.fileExists(atPath: paths.imageArchive.path) else {
                throw error
            }
            journal.log("image", "couldn't fetch SHA512SUMS (\(HarnessMessage.diagnostic(error))); checking the downloaded image against the saved list")
            data = cached
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw HarnessError.download("SHA512SUMS is not text")
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts.count == 2, parts[1] == ImageStore.archiveName {
                return String(parts[0]).lowercased()
            }
        }
        throw HarnessError.download("\(ImageStore.archiveName) is not listed in SHA512SUMS")
    }

    private func fetch(_ url: URL) throws -> Data {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(HarnessError.download(url.absoluteString))
        URLSession.shared.dataTask(with: url) { data, response, error in
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 {
                result = .success(data)
            } else {
                result = .failure(error ?? HarnessError.download("\(url.absoluteString) returned \((response as? HTTPURLResponse)?.statusCode ?? 0)"))
            }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        return try result.get()
    }

    static let downloadAttempts = 4
    var retryDelay: (Int) -> TimeInterval = { attempt in [3, 10, 30][min(attempt - 1, 2)] }
    var makeSession: (URLSessionDelegate) -> URLSession = { URLSession(configuration: .default, delegate: $0, delegateQueue: nil) }

    func download(_ url: URL, to destination: URL) throws {
        journal.log("image", "downloading \(url.absoluteString)")
        var resumeData: Data?
        for attempt in 1 ... ImageStore.downloadAttempts {
            let semaphore = DispatchSemaphore(value: 0)
            var failure: Error?
            let delegate = DownloadProgress(journal: journal, onProgress: onDownloadProgress) { location, error in
                if let location {
                    try? FileManager.default.removeItem(at: destination)
                    do {
                        try FileManager.default.moveItem(at: location, to: destination)
                    } catch {
                        failure = error
                    }
                } else {
                    failure = error ?? HarnessError.download(url.absoluteString)
                }
                semaphore.signal()
            }
            let session = makeSession(delegate)
            if let resumeData {
                session.downloadTask(withResumeData: resumeData).resume()
            } else {
                session.downloadTask(with: url).resume()
            }
            semaphore.wait()
            session.finishTasksAndInvalidate()
            guard let failure else {
                return
            }
            resumeData = (failure as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            guard attempt < ImageStore.downloadAttempts, !ImageStore.isPermanent(failure) else {
                throw failure
            }
            let delay = retryDelay(attempt)
            journal.log("image", "download interrupted (\(HarnessMessage.diagnostic(failure))); \(resumeData == nil ? "starting over" : "resuming") in \(Int(delay)) s, attempt \(attempt + 1) of \(ImageStore.downloadAttempts)")
            Thread.sleep(forTimeInterval: delay)
        }
    }

    static func isPermanent(_ error: Error) -> Bool {
        if case let HarnessError.download(message) = error, message.hasPrefix("HTTP 4") {
            return true
        }
        let code = (error as NSError).code
        return (error as NSError).domain == NSURLErrorDomain && [NSURLErrorCancelled, NSURLErrorBadURL, NSURLErrorUnsupportedURL, NSURLErrorFileDoesNotExist].contains(code)
    }

    private func sha512(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA512()
        while let chunk = try handle.read(upToCount: 8 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        if process.terminationReason == .uncaughtSignal {
            throw HarnessError.provisioning("\(tool) was stopped by signal \(process.terminationStatus) before it finished; it runs again on the next start")
        }
        guard process.terminationStatus == 0 else {
            throw HarnessError.provisioning("\(tool) exited with \(process.terminationStatus)")
        }
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate {
    private let journal: Journal
    private let onProgress: ((Int64, Int64) -> Void)?
    private let completion: (URL?, Error?) -> Void
    private var lastReported = -1
    private var lastNotified = -1
    private var completed = false

    init(journal: Journal, onProgress: ((Int64, Int64) -> Void)?, completion: @escaping (URL?, Error?) -> Void) {
        self.journal = journal
        self.onProgress = onProgress
        self.completion = completion
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let percent = Int(totalBytesWritten * 100 / totalBytesExpectedToWrite)
        let permille = Int(totalBytesWritten * 1000 / totalBytesExpectedToWrite)
        if permille != lastNotified {
            lastNotified = permille
            onProgress?(totalBytesWritten, totalBytesExpectedToWrite)
        }
        if percent / 10 != lastReported / 10 {
            lastReported = percent
            journal.log("image", "downloaded \(percent)%")
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        completed = true
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let finished = ImageStore.downloadFinished(status: status)
        completion(finished ? location : nil, finished ? nil : HarnessError.download("HTTP \(status)"))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if !completed {
            completion(nil, error)
        }
    }
}

extension ImageStore {
    static func downloadFinished(status: Int) -> Bool {
        return status == 200 || status == 206
    }
}
