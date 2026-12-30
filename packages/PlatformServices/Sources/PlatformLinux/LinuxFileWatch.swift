import Dispatch
import Foundation
import PlatformServices

struct LinuxFileSignature: Equatable {
    private let target: String?
    private let version: String?

    init(_ path: String) {
        target = try? FileManager.default.destinationOfSymbolicLink(atPath: path)
        version = Platform.current.regularFiles.version(ofFile: path).map { "\(URL(fileURLWithPath: path).resolvingSymlinksInPath().path) \($0.size) \($0.stamp)" }
    }
}

final class LinuxFileWatch: PlatformObservation, @unchecked Sendable {
    private let files: [String], changed: () -> Void
    private let queue = DispatchQueue(label: "org.telegram.LinuxFileWatch", qos: .utility)
    private var signatures: [LinuxFileSignature], folders: [String: PlatformObservation] = [:], identities: [String: Int] = [:]

    init?(_ files: [String], changed: @escaping () -> Void) {
        (self.files, self.changed, signatures) = (files, changed, files.map(LinuxFileSignature.init))
        queue.sync { follow() }
        guard !folders.isEmpty else { return nil }
    }

    func cancel() {
        queue.async { [self] in folders = [:] }
    }

    private func follow() {
        for file in files {
            let parent = file.pathWithSingleSlashes.deletingLastPathComponent
            for path in sequence(first: parent, next: { $0 == "/" || $0.isEmpty ? nil : ($0 as NSString).deletingLastPathComponent }) {
                let identity = (try? FileManager.default.attributesOfItem(atPath: path))?[.systemFileNumber] as? Int
                if identities[path] != identity {
                    identities[path] = identity
                    folders.removeValue(forKey: path)?.cancel()
                }
                folders[path] = folders[path] ?? Platform.current.regularFiles.observeDirectory(path, includingItself: true, includingFileWrites: true, queue: queue) { [weak self] isGone in self?.look(gone: isGone ? path : nil) }
                if folders[path] != nil { break }
            }
        }
    }

    private func look(gone: String?) {
        guard !folders.isEmpty else { return }
        if let gone { folders.removeValue(forKey: gone)?.cancel() }
        follow()
        let current = files.map(LinuxFileSignature.init)
        guard current != signatures else { return }
        signatures = current
        changed()
    }
}
