import Foundation
import Darwin

public struct VMDiskCopy: Equatable, Hashable {
    public enum Kind: String, Equatable, Hashable {
        case beforeReset
        case beforeUpdate
        case other
    }

    public let url: URL
    public let kind: Kind
    public let kept: Date
    public let allocatedBytes: Int64
    public let removesAt: Date?

    public var canPutBack: Bool {
        return kind == .beforeReset
    }
}

extension Harness {
    public static let resetCopyLifetime: TimeInterval = 7 * 24 * 60 * 60

    public func diskCopies() -> [VMDiskCopy] {
        return Harness.diskCopies(paths: paths)
    }

    static func diskCopies(paths: HarnessPaths) -> [VMDiskCopy] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.vm.path)) ?? []
        let reserved: Set<String> = [paths.baseDisk.lastPathComponent, paths.disk.lastPathComponent]
        return names.filter { $0.hasSuffix(".raw") && !$0.hasPrefix(".") && !reserved.contains($0) }.sorted().compactMap { name in
            let url = paths.vm.appendingPathComponent(name)
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                return nil
            }
            let kind: VMDiskCopy.Kind
            switch name {
            case paths.diskBackup.lastPathComponent:
                kind = .beforeReset
            case paths.diskBeforeUpdate.lastPathComponent:
                kind = .beforeUpdate
            default:
                kind = .other
            }
            let created = Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec))
            let changed = Date(timeIntervalSince1970: TimeInterval(info.st_ctimespec.tv_sec))
            let kept = kind == .beforeUpdate ? created : max(created, changed)
            let removesAt: Date?
            switch kind {
            case .beforeReset:
                removesAt = kept.addingTimeInterval(resetCopyLifetime)
            case .beforeUpdate:
                removesAt = kept.addingTimeInterval(restorePointLifetime)
            case .other:
                removesAt = nil
            }
            return VMDiskCopy(url: url, kind: kind, kept: kept, allocatedBytes: Int64(info.st_blocks) * 512, removesAt: removesAt)
        }
    }

    static func keepAsResetCopy(_ paths: HarnessPaths, now: Date = Date()) -> Bool {
        let manager = FileManager.default
        try? manager.removeItem(at: paths.diskBackup)
        guard (try? manager.moveItem(at: paths.disk, to: paths.diskBackup)) != nil else {
            return false
        }
        markKept(paths.diskBackup, now: now)
        return true
    }

    static func markKept(_ url: URL, now: Date = Date()) {
        try? FileManager.default.setAttributes([.creationDate: now], ofItemAtPath: url.path)
    }

    public func removeDiskCopy(_ url: URL) -> Result<Int64, HarnessFailure> {
        guard let copy = diskCopies().first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.this.copy.is.already.gone"))) //TODOLANG
        }
        if copy.kind == .beforeUpdate, isRunningUpdate {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.an.agent.update.is.using.this.copy"))) //TODOLANG
        }
        do {
            try FileManager.default.removeItem(at: copy.url)
        } catch {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.the.copy.couldn.t.be.removed", error.localizedDescription))) //TODOLANG
        }
        journal.log("storage", "removed \(copy.url.lastPathComponent) (\(VMStorage.bytes(copy.allocatedBytes)) on disk)")
        return .success(copy.allocatedBytes)
    }

    public func putBackDiskCopy(_ url: URL) -> Result<Void, HarnessFailure> {
        guard !isRunning else {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.stop.the.agent.before.putting.a.disk.back"))) //TODOLANG
        }
        guard !isRunningUpdate else {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.an.agent.update.is.using.this.copy"))) //TODOLANG
        }
        guard let copy = diskCopies().first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.this.copy.is.already.gone"))) //TODOLANG
        }
        guard copy.canPutBack else {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.only.the.disk.from.before.a.reset.can.be.put.back"))) //TODOLANG
        }
        let swapped = FileManager.default.fileExists(atPath: paths.disk.path)
        let status = swapped ? renamex_np(copy.url.path, paths.disk.path, UInt32(RENAME_SWAP)) : rename(copy.url.path, paths.disk.path)
        guard status == 0 else {
            return .failure(HarnessFailure(CoreL10n.message("diskCopies.putting.the.disk.back.failed", String(cString: strerror(errno))))) //TODOLANG
        }
        if swapped {
            Harness.markKept(copy.url)
        }
        try? FileManager.default.removeItem(at: paths.runningMarker)
        journal.log("storage", swapped ? "put \(copy.url.lastPathComponent) back as the agent's disk; the disk it replaced is kept under that name" : "put \(copy.url.lastPathComponent) back as the agent's disk")
        return .success(())
    }

    func settleDiskCopies(now: Date = Date()) {
        for copy in diskCopies() where copy.kind == .beforeReset {
            guard let removesAt = copy.removesAt, now >= removesAt else {
                continue
            }
            if (try? FileManager.default.removeItem(at: copy.url)) != nil {
                journal.log("storage", "the agent's disk from before a reset is a week old and removed (\(VMStorage.bytes(copy.allocatedBytes)) freed)")
            }
        }
    }
}
