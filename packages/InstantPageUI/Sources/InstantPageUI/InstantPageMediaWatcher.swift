import Foundation
import InstantPageDocument
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia

final class InstantPageMediaWatcher {
    private final class Memory {
        var revealed = false
        var cancelled = false
    }

    private final class Watch {
        let media: InstantPageDrawnMedia
        let fetch = MetaDisposable()
        let observe = MetaDisposable()
        let memory: Memory
        var status: EngineMediaResource.FetchStatus?
        var ring = ""
        var progress: Float = 0
        var live = false

        init(media: InstantPageDrawnMedia, memory: Memory) {
            self.media = media
            self.memory = memory
        }

        deinit {
            fetch.dispose()
            observe.dispose()
        }
    }

    private let context: any AccountContextProtocol
    private var media: [String: InstantPageDrawnMedia] = [:]
    private var holds: [String: Int] = [:]
    private var watches: [String: Watch] = [:]
    private var memories: [String: Memory] = [:]
    private var nextToken = 0
    private var token = 0
    private var values: [String: Value] = [:]
    private var sink: ((Value) -> Void)?

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func attach(_ update: @escaping (Value) -> Void) -> Int {
        nextToken += 1
        token = nextToken
        sink = update
        update(.record(values))
        return token
    }

    func detach(_ attached: Int) {
        guard token == attached else { return }
        sink = nil
    }

    func update(_ items: [String: InstantPageDrawnMedia]) {
        let previous = media
        media = items
        for key in Array(memories.keys) {
            guard let item = items[key] else {
                memories[key] = nil
                stop(key)
                continue
            }
            if let old = previous[key], !old.isSame(as: item) {
                memories[key] = nil
                stop(key)
            }
        }
        for key in Array(holds.keys) where watches[key] == nil {
            start(key)
        }
    }

    func hold(_ key: String) {
        let count = (holds[key] ?? 0) + 1
        holds[key] = count
        if count == 1 {
            start(key)
        }
    }

    func release(_ key: String) {
        guard let count = holds[key] else { return }
        if count <= 1 {
            holds[key] = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.holds[key] == nil else { return }
                self.stop(key)
            }
        } else {
            holds[key] = count - 1
        }
    }

    func toggle(_ key: String) {
        guard let watch = watches[key] else { return }
        switch watch.status {
        case .Remote?:
            watch.memory.cancelled = false
            watch.fetch.set(watch.media.startFetch(context: context))
        case .Fetching?:
            watch.memory.cancelled = true
            watch.media.cancelFetch(context: context)
        default:
            break
        }
    }

    private func start(_ key: String) {
        guard watches[key] == nil, let item = media[key], item.fetches else { return }
        let memory = memories[key] ?? Memory()
        memories[key] = memory
        let watch = Watch(media: item, memory: memory)
        watches[key] = watch
        if !memory.cancelled {
            watch.fetch.set(item.startFetch(context: context))
        }
        if item.observesStatus, let resource = item.statusResource {
            watch.observe.set((context.engine.resources.status(resource: EngineMediaResource(resource)) |> deliverOnMainQueue).start(next: { [weak self, weak watch] status in
                guard let self, let watch else { return }
                self.apply(status, to: watch, key: key)
            }))
        }
    }

    private func stop(_ key: String) {
        guard let watch = watches.removeValue(forKey: key) else { return }
        watch.fetch.dispose()
        watch.observe.dispose()
        if values.removeValue(forKey: key) != nil {
            sink?(.record(values))
        }
    }

    private func apply(_ status: EngineMediaResource.FetchStatus, to watch: Watch, key: String) {
        watch.status = status
        var ring = ""
        var progress: Float = 0
        var live = false
        switch status {
        case let .Fetching(_, value), let .Paused(value):
            watch.memory.revealed = true
            ring = "fetching"
            progress = value
        case .Local:
            watch.memory.revealed = watch.media.showsPlay
            ring = watch.media.showsPlay ? "play" : ""
            live = watch.media.playsInline
        case .Remote:
            ring = watch.memory.revealed ? "remote" : ""
        }
        guard ring != watch.ring || progress != watch.progress || live != watch.live else { return }
        watch.ring = ring
        watch.progress = progress
        watch.live = live
        if ring.isEmpty && !live {
            values[key] = nil
        } else {
            values[key] = .record(["ring": .string(ring), "progress": .double(Double(progress)), "live": .bool(live)])
        }
        sink?(.record(values))
    }
}
