import PlatformServices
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
    public var interval: TimeInterval = 15 * 60
    public var idleInterval: TimeInterval = 5 * 60
    public var watchdog: TimeInterval = 10 * 60
    public var onOutcome: ((Outcome) -> Void)?

    private let channel: LoomUpdateChannel
    private let queue = DispatchQueue(label: "org.telegram.loom-updates", qos: .utility)
    private let now: () -> Date
    private var lastCheck: Date?
    private var generation = 0
    private var timeout: DispatchSourceTimer?
    private var completion: ((Outcome) -> Void)?
    private var cancel: (() -> Void)?
    private let startLock = NSLock()
    private var timer: DispatchSourceTimer?
    private var observer: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?

    public init(store: LoomUpdateStore, channel: LoomUpdateChannel, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.channel = channel
        self.now = now
    }

    deinit {
        timeout?.cancel()
        cancel?()
        timer?.cancel()
        for observer in [observer, terminationObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public static func install(_ updater: LoomUpdater) {
        shared = updater
        updater.start()
    }

    public func start() {
        startLock.lock()
        defer { startLock.unlock() }
        let timer = self.timer ?? DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(60))
        guard self.timer == nil else { return }
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
        self.timer = timer
        observer = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: nil) { [weak self] _ in
            self?.checkIfIdle()
        }
        terminationObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willTerminate), object: nil, queue: nil) { [weak self] _ in
            self?.store.disarmAll()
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
            guard self.timeout == nil else {
                completion?(.busy)
                return
            }
            self.completion = completion
            self.lastCheck = self.now()
            self.generation += 1
            let generation = self.generation
            let timeout = DispatchSource.makeTimerSource(queue: self.queue)
            timeout.schedule(deadline: .now() + self.watchdog)
            timeout.setEventHandler { [weak self] in
                self?.finish(.failed("timed out"), generation: generation)
            }
            self.timeout = timeout
            timeout.resume()
            self.cancel = self.channel.fetchIndex(flavour: self.store.configuration.flavour) { [weak self] data in
                self?.queue.async { [weak self] in
                    self?.received(index: data, generation: generation)
                }
            }
        }
    }

    private func finish(_ outcome: Outcome, generation: Int) {
        guard timeout != nil, self.generation == generation else { return }
        timeout?.cancel()
        timeout = nil
        let completion = self.completion
        self.completion = nil
        let cancel = self.cancel
        self.cancel = nil
        cancel?()
        if case let .failed(reason) = outcome {
            store.onProblem?("Loom update check failed: \(reason)")
        }
        onOutcome?(outcome)
        completion?(outcome)
    }

    private func received(index data: Data?, generation: Int) {
        guard timeout != nil, self.generation == generation else { return }
        guard let data else {
            finish(.unavailable("no index"), generation: generation)
            return
        }
        let configuration = store.configuration
        let index: LoomUpdateIndex
        do {
            index = try LoomUpdateIndex.parse(data, publicKey: configuration.publicKey, verify: storeVerify, flavour: configuration.flavour)
        } catch {
            finish(.failed("\(error)"), generation: generation)
            return
        }
        guard store.noteIndex(sequence: index.sequence) else {
            finish(.failed("the index is older than one already read"), generation: generation)
            return
        }
        guard let installed = store.revisionForUpdate else {
            finish(.unavailable("the installed revision is still loading"), generation: generation)
            return
        }
        guard let build = index.build(flavour: configuration.flavour, appBuild: configuration.appBuild), build.abi == configuration.abi,
              let update = build.update else {
            finish(.current(installed), generation: generation)
            return
        }
        guard update.revision > installed else {
            finish(.current(installed), generation: generation)
            return
        }
        let previous = cancel
        cancel = channel.fetchArchive(message: update.message) { [weak self, queue] url in
            queue.async { [weak self] in
                guard let self else {
                    url.map(LoomUpdater.removeDownload)
                    return
                }
                self.received(archive: url, update: update, generation: generation)
            }
        }
        previous?()
    }

    private func received(archive url: URL?, update: LoomUpdateIndex.Update, generation: Int) {
        guard timeout != nil, self.generation == generation else {
            url.map(LoomUpdater.removeDownload)
            return
        }
        guard let url else {
            finish(.failed("the archive did not download"), generation: generation)
            return
        }
        let archive = LoomUpdater.read(download: url, size: update.size)
        LoomUpdater.removeDownload(url)
        do {
            let installation = try store.install(archive: try archive.get(), update: update)
            finish(.installed(installation), generation: generation)
        } catch {
            finish(.failed("\(error)"), generation: generation)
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
