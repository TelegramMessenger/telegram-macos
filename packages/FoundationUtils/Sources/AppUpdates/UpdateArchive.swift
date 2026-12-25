import ContentDigest
import Foundation
import FoundationUtils
import PlatformServices

public enum UpdateFailure: LocalizedError, Equatable {
    case unsigned, unreadableFeed, damagedArchive, unexpectedContents, notWritable, notReplaced, stillRunning

    public var errorDescription: String? {
        switch self {
        case .unsigned: return "The update feed signature is not valid"
        case .unreadableFeed: return "An error occurred while parsing the signed update feed"
        case .damagedArchive: return "The update archive's signature is not valid"
        case .unexpectedContents: return "The update archive doesn't hold the app"
        case .notWritable: return "The app can't write to its own folder"
        case .notReplaced: return "The new version didn't start, so the previous one is back"
        case .stillRunning: return "The app is still running"
        }
    }
}

enum UpdateArchive {
    private static let chunk = 1 << 20

    static func openIntact(_ archive: URL, item: UpdateItem, publicKey: Data) -> FileHandle? {
        guard var verifier = Ed25519.Verifier(signature: item.signature, publicKey: publicKey),
              let file = Platform.current.regularFiles.openReadOnly(archive.path, maximumBytes: item.length) else { return nil }
        var length: Int64 = 0
        while let data = try? file.read(upToCount: chunk), !data.isEmpty {
            length += Int64(data.count)
            verifier.update([UInt8](data))
        }
        guard length == item.length, verifier.isValid, (try? file.seek(toOffset: 0)) != nil else { return nil }
        return file
    }

    static func unpack(_ file: FileHandle, named archive: String, into folder: URL, program: String) throws -> (root: URL, files: [String]) {
        let process = Process()
        #if os(Windows)
        let system = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        process.executableURL = URL(fileURLWithPath: system + "\\System32\\tar.exe")
        process.arguments = ["-x", "-f", "../" + archive]
        process.standardInput = FileHandle.nullDevice
        #else
        process.executableURL = URL(fileURLWithPath: FileManager.default.isExecutableFile(atPath: "/usr/bin/tar") ? "/usr/bin/tar" : "/bin/tar")
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.arguments = ["-x", "-f", "/dev/stdin"]
        process.standardInput = file
        #endif
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        withExtendedLifetime(file) { process.waitUntilExit() }
        guard process.terminationStatus == 0 else { throw UpdateFailure.unexpectedContents }
        let roots = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        guard roots.count == 1, let files = regularFiles(in: roots[0]), files.contains(program), !files.contains(where: { $0.lowercased().hasPrefix(UpdateInstallation.workName) }) else { throw UpdateFailure.unexpectedContents }
        return (roots[0], files)
    }

    static func regularFiles(in folder: URL, below path: String = "") -> [String]? {
        guard Platform.current.regularFiles.isOwnedDirectory(folder.path), let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        var files: [String] = []
        for name in names.sorted() {
            let url = folder.appendingPathComponent(name), type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
            switch type {
            case .typeRegular?: files.append(path + name)
            case .typeDirectory?:
                guard let nested = regularFiles(in: url, below: path + name + "/") else { return nil }
                files += nested
            default: return nil
            }
        }
        return files
    }
}

extension UpdateFeed {
    static func isValid(_ signature: Data, for content: Data, publicKey: Data) -> Bool { Ed25519.isValidSignature(signature, for: content, publicKey: publicKey) }
}
