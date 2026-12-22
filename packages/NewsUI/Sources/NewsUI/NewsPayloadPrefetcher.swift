import Foundation

final class NewsPayloadPrefetcher {
    struct Job {
        let key: Int
        let item: NewsPostRowItem
        let width: CGFloat
    }

    var delivered: ((Job, NewsPostRowPayload, TimeInterval) -> Void)?

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var pending: [Job] = []
    private var wanted = Set<ObjectIdentifier>()
    private var built = Set<ObjectIdentifier>()
    private var draining = false

    init(label: String) {
        queue = DispatchQueue(label: "news.payload.\(label)", qos: .userInitiated)
    }

    func request(_ jobs: [Job]) {
        lock.lock()
        pending = jobs.reversed()
        wanted = Set(jobs.map { ObjectIdentifier($0.item) })
        let starts = !draining && !jobs.isEmpty
        if starts {
            draining = true
        }
        lock.unlock()
        if starts {
            queue.async { [weak self] in
                self?.drain()
            }
        }
    }

    func cancel() {
        request([])
    }

    func isWanted(_ item: NewsPostRowItem) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return wanted.contains(ObjectIdentifier(item))
    }

    private func next() -> Job? {
        lock.lock()
        defer { lock.unlock() }
        while let job = pending.popLast() {
            let id = ObjectIdentifier(job.item)
            if wanted.contains(id), !built.contains(id), !job.item.hasPayload {
                return job
            }
        }
        draining = false
        return nil
    }

    private func drain() {
        while let job = next() {
            let started = ProcessInfo.processInfo.systemUptime
            let payload = job.item.makePayload(width: job.width)
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            let id = ObjectIdentifier(job.item)
            lock.lock()
            built.insert(id)
            lock.unlock()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.built.remove(id)
                self.lock.unlock()
                self.delivered?(job, payload, elapsed)
            }
        }
    }
}
