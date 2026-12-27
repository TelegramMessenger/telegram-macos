import Dispatch
import Foundation
import PlatformServices

struct LinuxFileSignature: Equatable {
    private let target: String?
    private let identity: [String]

    init(_ path: String) {
        let manager = FileManager.default
        target = try? manager.destinationOfSymbolicLink(atPath: path)
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let attributes = try? manager.attributesOfItem(atPath: resolved) else {
            identity = []
            return
        }
        let time = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970
        let size = (attributes[.size] as? NSNumber)?.stringValue
        let node = (attributes[.systemFileNumber] as? NSNumber)?.stringValue
        identity = [resolved, time.map { String($0) } ?? "", size ?? "", node ?? ""]
    }
}

final class LinuxFileWatch: PlatformObservation, @unchecked Sendable {
    private let files: [String], changed: () -> Void
    private let queue = DispatchQueue(label: "org.telegram.LinuxFileWatch", qos: .utility)
    private var signatures: [LinuxFileSignature], folders: [String: PlatformObservation] = [:], identities: [String: Int] = [:], isCancelled = false

    init?(_ files: [String], changed: @escaping () -> Void) {
        (self.files, self.changed, signatures) = (files, changed, files.map(LinuxFileSignature.init))
        queue.sync { follow() }
        guard !folders.isEmpty else { return nil }
    }

    deinit { folders.values.forEach { $0.cancel() } }

    func cancel() {
        queue.async { [self] in
            isCancelled = true
            folders.values.forEach { $0.cancel() }
            folders = [:]
        }
    }

    private func follow() {
        for file in files {
            let folder = (file as NSString).deletingLastPathComponent
            for path in [folder, (folder as NSString).deletingLastPathComponent] {
                // A renamed folder keeps its watch: the one now under this name is another.
                let identity = (try? FileManager.default.attributesOfItem(atPath: path))?[.systemFileNumber] as? Int
                if identities[path] != identity {
                    identities[path] = identity
                    folders.removeValue(forKey: path)?.cancel()
                }
                folders[path] = folders[path] ?? Platform.current.regularFiles.observeDirectory(path, includingItself: true, includingLinuxFileWrites: true, queue: queue) { [weak self] isGone in self?.look(gone: isGone ? path : nil) }
                if folders[path] != nil { break }
            }
        }
    }

    private func look(gone: String?) {
        guard !isCancelled else { return }
        if let gone { folders.removeValue(forKey: gone)?.cancel() }
        follow()
        let current = files.map(LinuxFileSignature.init)
        guard current != signatures else { return }
        signatures = current
        changed()
    }
}
