import Foundation
import PlatformServices

public final class UpdateInstallation {
    struct Journal: Codable, Equatable {
        enum Phase: String, Codable { case replacing, starting }

        var phase: Phase
        let build: String, root: String, files: [String], leftovers: [String]
    }

    static let workName = ".telegram-update"
    static let refusalPeriod: TimeInterval = 24 * 60 * 60
    public static let argument = "--install-update"
    public let folder: URL, program: String
    let work: URL
    private let manager = FileManager.default
    private var lock: PlatformFileLock?

    public init(folder: URL, program: String) {
        (self.folder, self.program) = (folder, program)
        work = folder.appendingPathComponent(Self.workName, isDirectory: true)
    }

    private var kept: URL { work.appendingPathComponent("old", isDirectory: true) }
    var unpacked: URL { work.appendingPathComponent("new", isDirectory: true) }
    var archive: URL { work.appendingPathComponent("archive") }
    private var partFile: URL { work.appendingPathComponent("part") }
    private var journalFile: URL { work.appendingPathComponent("journal.json") }
    private var installedFile: URL { work.appendingPathComponent("installed.json") }
    private var startedFile: URL { work.appendingPathComponent("started") }
    private var preparedFile: URL { work.appendingPathComponent("prepared.json") }
    private var refusedFile: URL { work.appendingPathComponent("refused.json") }

    private func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(type, from: $0) } }
    private func stageWrite<T: Encodable>(_ value: T, _ url: URL) throws -> URL {
        let new = url.appendingPathExtension("new")
        try JSONEncoder().encode(value).write(to: new)
        try save(new)
        return new
    }

    private func write<T: Encodable>(_ value: T, _ url: URL) throws { try commit(try stageWrite(value, url), replacing: url) }

    private func save(_ file: URL) throws {
        let handle = try (try? FileHandle(forUpdating: file)) ?? FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    private var refusals: [String: Date] { read([String: Date].self, refusedFile) ?? [:] }
    public var refused: Set<String> { refused(at: Date()) }
    func refused(at date: Date) -> Set<String> { Set(refusals.filter { abs(date.timeIntervalSince($0.value)) < Self.refusalPeriod }.keys) }
    var journal: Journal? { read(Journal.self, journalFile) }
    var prepared: Journal? { read(Journal.self, preparedFile) }

    public var isWritable: Bool {
        let probe = folder.appendingPathComponent(Self.workName + "-" + UUID().uuidString)
        defer { try? manager.removeItem(at: probe) }
        return (try? Data([0]).write(to: probe)) != nil
    }

    public func claim() -> Bool {
        guard lock == nil else { return true }
        try? manager.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lock = try? PlatformFileLock.hold(work.appendingPathComponent("lock").path)
        return lock != nil
    }

    public func recover() -> Bool {
        guard claim() else { return false }
        let journal = journal
        guard journal?.phase != .starting else { return false }
        if let journal { restore(journal) }
        guard !manager.fileExists(atPath: journalFile.path) else { return journal != nil }
        discard()
        try? manager.removeItem(at: kept)
        return journal != nil
    }

    func partLength(of item: UpdateItem) -> Int64 {
        guard (try? Data(contentsOf: partFile)) == item.signature, let length = ((try? manager.attributesOfItem(atPath: archive.path))?[.size] as? NSNumber)?.int64Value else { return 0 }
        return length < item.length ? length : 0
    }

    func beginPart(of item: UpdateItem) throws {
        guard manager.createFile(atPath: archive.path, contents: nil) else { throw UpdateFailure.notWritable }
        try item.signature.write(to: partFile)
    }

    func endPart() { try? manager.removeItem(at: partFile) }

    func discardPart() {
        guard manager.fileExists(atPath: partFile.path) else { return }
        try? manager.removeItem(at: archive)
        endPart()
    }

    func discard() {
        try? manager.removeItem(at: preparedFile)
        try? manager.removeItem(at: unpacked)
    }

    public func confirmStart(build: String) {
        guard let journal, journal.phase == .starting, journal.build == build else { return }
        try? write(journal.files, installedFile)
        try? manager.removeItem(at: journalFile)
        if !manager.fileExists(atPath: preparedFile.path) { try? manager.removeItem(at: unpacked) }
        try? Data(build.utf8).write(to: startedFile, options: .atomic)
    }

    func stage(build: String, root: URL, files: [String]) throws -> (stage: String, temporary: URL) {
        for file in files { try save(root.appendingPathComponent(file)) }
        let stage = root.deletingLastPathComponent().lastPathComponent, current = Set(files), installed = read([String].self, installedFile) ?? []
        let temporary = try stageWrite(Journal(phase: .replacing, build: build, root: stage + "/" + root.lastPathComponent, files: files.filter { $0 != program } + [program], leftovers: installed.filter { !current.contains($0) }), preparedFile)
        return (stage, temporary)
    }

    func commit(_ temporary: URL, replacing url: URL? = nil) throws {
        guard Platform.current.regularFiles.moveFile(temporary.path, replacing: (url ?? preparedFile).path) else { throw UpdateFailure.notWritable }
    }

    func cleanUnpacked(keeping stage: String) {
        for name in (try? manager.contentsOfDirectory(atPath: unpacked.path)) ?? [] where name != stage { try? manager.removeItem(at: unpacked.appendingPathComponent(name)) }
    }

    private func move(_ source: URL, to target: URL) throws {
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: source, to: target)
    }

    func replace() throws {
        guard let journal = prepared else { throw UpdateFailure.unexpectedContents }
        try manager.removeItem(at: preparedFile)
        let root = unpacked.appendingPathComponent(journal.root)
        try? manager.removeItem(at: startedFile)
        try? manager.removeItem(at: kept)
        try write(journal, journalFile)
        do {
            for file in journal.leftovers + journal.files {
                let live = folder.appendingPathComponent(file)
                if manager.fileExists(atPath: live.path) { try move(live, to: kept.appendingPathComponent(file)) }
                if !journal.leftovers.contains(file) { try move(root.appendingPathComponent(file), to: live) }
            }
            var journal = journal
            journal.phase = .starting
            try write(journal, journalFile)
            try? manager.removeItem(at: archive)
        } catch {
            restore(journal)
            throw error
        }
    }

    private func restore(_ journal: Journal) {
        let root = unpacked.appendingPathComponent(journal.root)
        var isWhole = true
        for file in journal.files + journal.leftovers {
            let live = folder.appendingPathComponent(file), old = kept.appendingPathComponent(file), new = root.appendingPathComponent(file)
            let isNew = !manager.fileExists(atPath: new.path) && !journal.leftovers.contains(file)
            if isNew, manager.fileExists(atPath: live.path) { try? move(live, to: new) }
            if manager.fileExists(atPath: old.path) { isWhole = (try? move(old, to: live)) != nil && isWhole }
        }
        if isWhole { try? manager.removeItem(at: journalFile) }
    }

    private func start(_ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = folder.appendingPathComponent(program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        try process.run()
        return process
    }

    public func installAfterExit(_ arguments: [String]) throws {
        guard manager.fileExists(atPath: preparedFile.path) else { throw UpdateFailure.unexpectedContents }
        _ = try start([Self.argument] + arguments)
    }

    public func replaceAndRestart(_ arguments: [String], timeout: TimeInterval = 60) throws {
        let exit = Date(timeIntervalSinceNow: timeout)
        while !claim() {
            guard Date() < exit else { throw UpdateFailure.stillRunning }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard let build = prepared?.build else { throw UpdateFailure.unexpectedContents }
        func restart() throws {
            lock = nil
            _ = try start(arguments)
        }
        do { try replace() } catch {
            try restart()
            throw error
        }
        lock = nil
        let process = try? start(arguments), limit = Date(timeIntervalSinceNow: timeout)
        while let process, process.isRunning, Date() < limit {
            if hasStarted(build) { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        if hasStarted(build) { return }
        if let process, process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        guard claim() else { throw UpdateFailure.stillRunning }
        if hasStarted(build) { return try restart() }
        if let journal { restore(journal) }
        try? write(refusals.merging([build: Date()]) { $1 }, refusedFile)
        try restart()
        throw UpdateFailure.notReplaced
    }

    func hasStarted(_ build: String) -> Bool { (try? Data(contentsOf: startedFile)) == Data(build.utf8) || PlatformFiles.kind(journalFile) == .missing }
}
