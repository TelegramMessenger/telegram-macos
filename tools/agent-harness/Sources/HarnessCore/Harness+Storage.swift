import Foundation
import Darwin

public struct VMStorageInfo: Equatable {
    public let location: URL
    public let isExternal: Bool
    public let volumeName: String?
    public let freeBytes: Int64?
    public let usedBytes: Int64
    public let availability: VMStorage.Availability
    public let fileSystem: String?
}

extension Harness {
    public func storageInfo() -> VMStorageInfo {
        let location = paths.storageRoot
        let availability = paths.storageAvailability
        let reachable: Bool
        if case .missing = availability {
            reachable = false
        } else {
            reachable = true
        }
        return VMStorageInfo(
            location: location,
            isExternal: paths.externalStorage != nil,
            volumeName: VMStorage.volumeName(of: location),
            freeBytes: reachable ? Harness.freeBytes(at: location) : nil,
            usedBytes: reachable ? Harness.storageBytes(paths.storageRoot, allocated: true) : 0,
            availability: availability,
            fileSystem: reachable ? Harness.fileSystem(at: location) : nil
        )
    }

    public func removeVM() -> Result<Int64, HarnessFailure> {
        guard !isRunning else {
            return .failure(HarnessFailure(CoreL10n.message("storage.stop.the.agent.before.removing.the.vm"))) //TODOLANG
        }
        if case let .missing(volume) = paths.storageAvailability {
            return .failure(HarnessFailure(CoreL10n.Message(english: VMStorage.missingMessage(volume: volume, language: "en"), localized: VMStorage.missingMessage(volume: volume))))
        }
        let removed = [paths.vm, paths.cache].filter { FileManager.default.fileExists(atPath: $0.path) }
        let freed = Harness.storageBytes(paths.storageRoot, allocated: true)
        do {
            for url in removed {
                try FileManager.default.removeItem(at: url)
            }
        } catch {
            return .failure(HarnessFailure(CoreL10n.message("storage.the.vm.couldn.t.be.removed", error.localizedDescription))) //TODOLANG
        }
        try? FileManager.default.removeItem(at: paths.sessions)
        journal.log("reset", "the VM was removed from \(paths.storageRoot.path) (\(VMStorage.bytes(freed)) freed); settings, keys and memory are kept, Set Up VM builds a new one")
        setPhase(idlePhase)
        return .success(freed)
    }

    public func noteStorageChanged() {
        guard !isRunning else {
            return
        }
        if let problem = paths.storageProblem {
            journal.log("storage", problem)
            setPhase(.failed, paths.localizedStorageProblem ?? problem)
        } else if phase == .failed, VMStorage.isMissingMessage(phaseDetail) {
            try? paths.prepare()
            journal.log("storage", "the VM's drive is back")
            setPhase(idlePhase)
        }
    }

    public func checkStorageMove(to folder: URL?) -> (target: URL, check: VMStorage.Check) {
        let target = folder.map { VMStorage.storageRoot(forPicked: $0) } ?? paths.root
        let probe = Harness.existingAncestor(of: target)
        let fileSystem = Harness.fileSystem(at: probe)
        let sparse = !(fileSystem.map { VMStorage.sparselessFileSystems.contains($0.lowercased()) } ?? false)
        let needed = Harness.storageBytes(paths.storageRoot, allocated: sparse)
        let check = VMStorage.check(target: target, defaultRoot: paths.root, current: paths.storageRoot, writable: FileManager.default.isWritableFile(atPath: probe.path), freeBytes: Harness.freeBytes(at: probe) ?? 0, neededBytes: needed, fileSystem: fileSystem)
        return (target, check)
    }

    public var isMovingStorage: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return storageMoving
    }

    static var movingText: CoreL10n.Message { CoreL10n.message("storage.dictator.is.moving.the.agent.s.files.it.can") }

    static let movingMessage = "Dictator is moving the agent's files; it can start once that's done." //TODOLANG

    public func moveStorage(to folder: URL?, progress: @escaping (Double) -> Void) -> Result<URL, HarnessFailure> {
        guard !isRunning else {
            return .failure(HarnessFailure(CoreL10n.message("storage.stop.the.agent.before.moving.its.vm"))) //TODOLANG
        }
        stateLock.lock()
        guard !storageMoving, !updateRunning, phaseValue != .provisioning, phaseValue != .installingPlugin, phaseValue != .starting else {
            stateLock.unlock()
            return .failure(HarnessFailure(CoreL10n.message("storage.wait.until.the.agent.s.setup.or.update.finishes"))) //TODOLANG
        }
        storageMoving = true
        stateLock.unlock()
        defer {
            stateLock.lock()
            storageMoving = false
            stateLock.unlock()
        }
        guard !isRunning else {
            return .failure(HarnessFailure(CoreL10n.message("storage.stop.the.agent.before.moving.its.vm"))) //TODOLANG
        }
        if let problem = paths.storageProblem {
            return .failure(HarnessFailure(CoreL10n.Message(english: problem, localized: paths.localizedStorageProblem ?? problem)))
        }
        let (target, check) = checkStorageMove(to: folder)
        if let problem = check.problem {
            return .failure(HarnessFailure(CoreL10n.Message(english: VMStorage.message(problem, language: "en"), localized: VMStorage.message(problem))))
        }
        let source = paths.storageRoot
        let manager = FileManager.default
        var created: [URL] = []
        do {
            try manager.createDirectory(at: target, withIntermediateDirectories: true)
            var files: [(from: URL, to: URL, size: Int64)] = []
            for directory in VMStorage.movedDirectories {
                let from = source.appendingPathComponent(directory, isDirectory: true)
                let to = target.appendingPathComponent(directory, isDirectory: true)
                guard manager.fileExists(atPath: from.path) else {
                    continue
                }
                if manager.fileExists(atPath: to.path) {
                    try manager.removeItem(at: to)
                }
                try manager.createDirectory(at: to, withIntermediateDirectories: true)
                created.append(to)
                for relative in Harness.regularFiles(in: from) {
                    let file = from.appendingPathComponent(relative)
                    files.append((file, to.appendingPathComponent(relative), Harness.logicalSize(file)))
                }
            }
            let total = max(1, files.reduce(0) { $0 + $1.size })
            var done: Int64 = 0
            journal.log("storage", "moving the VM from \(source.path) to \(target.path) (\(VMStorage.bytes(total)))")
            for file in files {
                try manager.createDirectory(at: file.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                let finished = Harness.watchCopy(of: file.to, base: done, total: total, progress: progress)
                let status = copyfile(file.from.path, file.to.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE | COPYFILE_DATA_SPARSE))
                finished()
                guard status == 0 else {
                    throw HarnessFailure(CoreL10n.message("storage.couldn.t.copy", file.from.lastPathComponent, String(cString: strerror(errno)))) //TODOLANG
                }
                guard Harness.logicalSize(file.to) == file.size else {
                    throw HarnessFailure(CoreL10n.message("storage.the.copy.of.came.out.a.different.size", file.from.lastPathComponent)) //TODOLANG
                }
                done += file.size
                progress(Double(done) / Double(total))
            }
            for directory in VMStorage.movedDirectories {
                let from = source.appendingPathComponent(directory, isDirectory: true)
                let to = target.appendingPathComponent(directory, isDirectory: true)
                for relative in Harness.regularFiles(in: from) where Harness.logicalSize(to.appendingPathComponent(relative)) != Harness.logicalSize(from.appendingPathComponent(relative)) || !manager.fileExists(atPath: to.appendingPathComponent(relative).path) {
                    throw HarnessFailure(CoreL10n.message("storage.the.copy.of.is.missing.or.incomplete", relative)) //TODOLANG
                }
            }
            try changeConfig { $0.vmLocation = folder == nil ? "" : target.path }
            paths.useStorage(folder == nil ? nil : target)
        } catch {
            for directory in created {
                try? manager.removeItem(at: directory)
            }
            journal.log("storage", "moving the VM failed: \(error)")
            return .failure(error as? HarnessFailure ?? HarnessFailure(error))
        }
        for directory in VMStorage.movedDirectories {
            try? manager.removeItem(at: source.appendingPathComponent(directory, isDirectory: true))
        }
        if VMStorage.folderNames.contains(source.lastPathComponent), (try? manager.contentsOfDirectory(atPath: source.path))?.filter({ $0 != ".DS_Store" }).isEmpty ?? false {
            try? manager.removeItem(at: source)
        }
        journal.log("storage", "the VM now lives in \(target.path)")
        return .success(target)
    }

    static func watchCopy(of destination: URL, base: Int64, total: Int64, progress: @escaping (Double) -> Void) -> () -> Void {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler {
            let copied = Harness.allocatedSize(destination)
            progress(min(1, Double(base + copied) / Double(total)))
        }
        timer.resume()
        return { timer.cancel() }
    }

    static func regularFiles(in directory: URL) -> [String] {
        guard let subpaths = FileManager.default.subpaths(atPath: directory.path) else {
            return []
        }
        return subpaths.filter { relative in
            (try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(relative).path)[.type] as? FileAttributeType) == .typeRegular
        }.sorted()
    }

    static func logicalSize(_ url: URL) -> Int64 {
        return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static func allocatedSize(_ url: URL) -> Int64 {
        return Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
    }

    static func storageBytes(_ root: URL, allocated: Bool) -> Int64 {
        var total: Int64 = 0
        for directory in VMStorage.movedDirectories {
            let base = root.appendingPathComponent(directory, isDirectory: true)
            for relative in regularFiles(in: base) {
                let file = base.appendingPathComponent(relative)
                total += allocated ? allocatedSize(file) : logicalSize(file)
            }
        }
        return total
    }

    static func existingAncestor(of url: URL) -> URL {
        var current = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: current.path), current.pathComponents.count > 1 {
            current.deleteLastPathComponent()
        }
        return current
    }

    static func freeBytes(at url: URL) -> Int64? {
        let values = try? existingAncestor(of: url).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    static func fileSystem(at url: URL) -> String? {
        var info = statfs()
        guard statfs(existingAncestor(of: url).path, &info) == 0 else {
            return nil
        }
        return withUnsafePointer(to: &info.f_fstypename) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
    }
}
