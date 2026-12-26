import Foundation
import PlatformServices

final class StartShare {
    struct Files: Equatable {
        var urls: [URL] = []
        var problems: [String] = []
    }

    static let pathLimit = 500, waitingLimit = 8

    private let warn: (String) -> Void, activate: () -> Void, inspect: (String) -> String?, seconds: TimeInterval, queue: DispatchQueue
    private var handler: (([URL]) -> Void)?
    private var waiting: [[URL]] = []

    init(warn: @escaping (String) -> Void, activate: @escaping () -> Void = { Platform.current.application.activate(ignoringOtherApps: true) },
         inspect: @escaping (String) -> String? = { StartShare.problem($0) }, within seconds: TimeInterval = 3, queue: DispatchQueue = .global(qos: .userInitiated)) {
        (self.warn, self.activate, self.inspect, self.seconds, self.queue) = (warn, activate, inspect, seconds, queue)
    }

    static func problem(_ path: String, files: FileManager = .default) -> String? {
        guard PlatformShareMessage.isAbsolutePath(path) else { return "\(path) is not an absolute path" }
        guard files.fileExists(atPath: path) else { return "\(path) does not exist" }
        guard files.isReadableFile(atPath: path) else { return "\(path) can't be read" }
        let type = (try? files.attributesOfItem(atPath: URL(fileURLWithPath: path).resolvingSymlinksInPath().path))?[.type] as? FileAttributeType
        guard type == .typeRegular || type == .typeDirectory else { return "\(path) is neither a file nor a folder" }
        return nil
    }

    static func readable(_ paths: [String], files: FileManager = .default) -> Files {
        var result = Files()
        for path in paths {
            if let problem = Self.problem(path, files: files) { result.problems.append(problem) } else { result.urls.append(URL(fileURLWithPath: path)) }
        }
        return result
    }

    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String??]
        init(count: Int) { stored = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ problem: String?) { lock.lock(); stored[index] = .some(problem); lock.unlock() }
        var all: [String??] { lock.lock(); defer { lock.unlock() }; return stored }
    }

    func receive(_ paths: [String]) {
        if paths.count > Self.pathLimit { warn("Not shared: only the first \(Self.pathLimit) of \(paths.count) files are taken") }
        let paths = Array(paths.prefix(Self.pathLimit)), answers = Answers(count: paths.count), group = DispatchGroup(), inspect = self.inspect
        for (index, path) in paths.enumerated() {
            group.enter()
            queue.async {
                answers.set(index, inspect(path))
                group.leave()
            }
        }
        var isDone = false
        let finish = { [weak self] in
            guard !isDone else { return }
            isDone = true
            self?.arrived(paths, answers.all)
        }
        group.notify(queue: .main, execute: finish)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: finish)
    }

    private func arrived(_ paths: [String], _ answers: [String??]) {
        var urls: [URL] = []
        for (path, answer) in zip(paths, answers) {
            switch answer {
            case .none: warn("Not shared: \(path) did not answer in time")
            case let .some(problem?): warn("Not shared: \(problem)")
            case .some(nil): urls.append(URL(fileURLWithPath: path))
            }
        }
        guard !urls.isEmpty else { return }
        activate()
        guard let handler else {
            waiting.append(urls)
            if waiting.count > Self.waitingLimit {
                waiting.removeFirst()
                warn("Not shared: too many lists of files wait for the share window, the oldest was dropped")
            }
            return
        }
        handler(urls)
    }

    func connect(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        let early = waiting
        waiting = []
        early.forEach(handler)
    }

    var isConnected: Bool { handler != nil }

    func whenConnected(_ action: () -> Void) { if handler != nil { action() } }

    var isWaiting: Bool { !waiting.isEmpty }
    var waitingLists: Int { waiting.count }
}

extension TelegramStart {
    public struct ShareRefused: Error, CustomStringConvertible {
        public let description: String
    }

    public static func takeShare(from arguments: inout [String]) -> [String]? {
        if let first = arguments.first, PlatformShareMessage.isAbsolutePath(first) { arguments.insert(PlatformShareEntry.option, at: 0) }
        guard let option = arguments.firstIndex(of: PlatformShareEntry.option), arguments.firstIndex(of: "--").map({ $0 > option }) ?? true else { return nil }
        defer { arguments.removeSubrange(option...) }
        var files = Array(arguments[(option + 1)...])
        if files.first == "--" { files.removeFirst() }
        return files
    }

    public static func handOver(files: [String], to folder: URL) throws -> Bool { try StartLinks.handOver(files: files, to: folder) }

    public static func sharedFiles(_ arguments: [String], in folder: String = FileManager.default.currentDirectoryPath) throws -> (paths: [String], problems: [String]) {
        var paths: [String] = [], problems: [String] = []
        for argument in PlatformShareMessage.resolve(arguments, in: folder) {
            switch argument {
            case let .file(path): paths.append(path)
            case let .refused(text, reason): problems.append("\(text.debugDescription) \(reason)")
            }
        }
        let files = StartShare.readable(paths)
        problems += files.problems
        let usable = files.urls.map(\.path)
        guard !usable.isEmpty else { throw ShareRefused(description: "No file to share. " + (problems.isEmpty ? "Name the files after --share." : problems.joined(separator: "; ") + ".")) }
        if case let .failure(refusal) = PlatformShareMessage.encode(usable) { throw ShareRefused(description: describe(refusal)) }
        return (usable, problems)
    }

    static func describe(_ refusal: PlatformShareMessage.Refusal) -> String {
        switch refusal {
        case .noFiles: return "No file to share."
        case let .tooLong(bytes, limit): return "Too many files to hand over at once: the list takes \(bytes) bytes and \(limit) is the most. Share fewer files, or a folder."
        case let .tooMany(count, limit): return "Too many files to hand over at once: \(count) is more than the \(limit) that Telegram takes. Share fewer files, or a folder."
        case let .notAPath(path): return "\(path.debugDescription) is not a path that every program can read."
        }
    }
}
