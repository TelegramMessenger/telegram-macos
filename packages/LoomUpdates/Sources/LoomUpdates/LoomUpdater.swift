import AppKit
import Foundation

public final class LoomUpdater {
    public enum Outcome: Equatable {
        case busy
        case unavailable(String)
        case current(Int64)
        case installed(LoomUpdateStore.Installation)
        case failed(String)
    }

    public private(set) static var shared: LoomUpdater?

    public let store: LoomUpdateStore
    public var interval: TimeInterval = 30 * 60
    public var idleInterval: TimeInterval = 30 * 60
    public var watchdog: TimeInterval = 10 * 60
    public var onOutcome: ((Outcome) -> Void)?

    private let channel: LoomUpdateChannel
    private let queue = DispatchQueue(label: "org.telegram.loom-updates", qos: .utility)
    private let now: () -> Date
    private var lastCheck: Date?
    private var generation = 0
    private var running = false
    private var cancel: (() -> Void)?
    private var timer: DispatchSourceTimer?
    private var observer: NSObjectProtocol?

    public init(store: LoomUpdateStore, channel: LoomUpdateChannel, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.channel = channel
        self.now = now
    }

    deinit {
        timer?.cancel()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public static func install(_ updater: LoomUpdater) {
        shared = updater
        updater.start()
    }

    public func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(60))
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
        self.timer = timer
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.checkIfIdle()
        }
    }

    public func accountReady() {
        check()
    }

    public func checkIfIdle() {
        queue.async { [weak self] in
            guard let self else { return }
            if let last = self.lastCheck, self.now().timeIntervalSince(last) < self.idleInterval { return }
            self.check()
        }
    }

    public func check(completion: ((Outcome) -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.running else {
                completion?(.busy)
                return
            }
            self.running = true
            self.lastCheck = self.now()
            self.generation += 1
            let generation = self.generation
            self.queue.asyncAfter(deadline: .now() + self.watchdog) { [weak self] in
                guard let self, self.running, self.generation == generation else { return }
                self.finish(.failed("timed out"), generation: generation, completion: completion)
            }
            self.cancel = self.channel.fetchIndex(flavour: self.store.configuration.flavour) { [weak self] data in
                self?.queue.async {
                    self?.received(index: data, generation: generation, completion: completion)
                }
            }
        }
    }

    private func finish(_ outcome: Outcome, generation: Int, completion: ((Outcome) -> Void)?) {
        guard running, self.generation == generation else { return }
        running = false
        let cancel = self.cancel
        self.cancel = nil
        cancel?()
        if case let .failed(reason) = outcome {
            store.onProblem?("Loom update check failed: \(reason)")
        }
        onOutcome?(outcome)
        completion?(outcome)
    }

    private func received(index data: Data?, generation: Int, completion: ((Outcome) -> Void)?) {
        guard running, self.generation == generation else { return }
        guard let data else {
            finish(.unavailable("no index"), generation: generation, completion: completion)
            return
        }
        let configuration = store.configuration
        let index: LoomUpdateIndex
        do {
            index = try LoomUpdateIndex.parse(data, publicKey: configuration.publicKey, verify: storeVerify, flavour: configuration.flavour)
        } catch {
            finish(.failed("\(error)"), generation: generation, completion: completion)
            return
        }
        guard store.noteIndex(sequence: index.sequence) else {
            finish(.failed("the index is older than one already read"), generation: generation, completion: completion)
            return
        }
        let installed = store.installedRevision
        guard let build = index.build(flavour: configuration.flavour, appBuild: configuration.appBuild), build.abi == configuration.abi,
              let update = build.update else {
            finish(.current(installed), generation: generation, completion: completion)
            return
        }
        guard update.revision > installed else {
            finish(.current(installed), generation: generation, completion: completion)
            return
        }
        let previous = cancel
        cancel = channel.fetchArchive(message: update.message) { [weak self] url in
            self?.queue.async {
                self?.received(archive: url, update: update, generation: generation, completion: completion)
            }
        }
        previous?()
    }

    private func received(archive url: URL?, update: LoomUpdateIndex.Update, generation: Int, completion: ((Outcome) -> Void)?) {
        guard running, self.generation == generation else {
            url.map(LoomUpdater.removeDownload)
            return
        }
        guard let url else {
            finish(.failed("the archive did not download"), generation: generation, completion: completion)
            return
        }
        let archive = LoomUpdater.read(download: url, size: update.size)
        LoomUpdater.removeDownload(url)
        do {
            let installation = try store.install(archive: try archive.get(), update: update)
            finish(.installed(installation), generation: generation, completion: completion)
        } catch {
            finish(.failed("\(error)"), generation: generation, completion: completion)
        }
    }

    static func read(download url: URL, size expected: Int) -> Result<Data, Error> {
        Result {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = (attributes[.size] as? NSNumber)?.intValue, size == expected, size <= LoomUpdateFormat.maxArchive else {
                throw LoomUpdateError("the downloaded archive is not \(expected) bytes")
            }
            return try Data(contentsOf: url)
        }
    }

    private var storeVerify: LoomUpdateStore.Verify {
        store.verifier
    }

    static func removeDownload(_ url: URL) {
        let manager = FileManager.default
        try? manager.removeItem(at: url)
        let folder = url.deletingLastPathComponent()
        if folder.lastPathComponent.hasPrefix("tg-update-") {
            try? manager.removeItem(at: folder)
        }
    }
}
