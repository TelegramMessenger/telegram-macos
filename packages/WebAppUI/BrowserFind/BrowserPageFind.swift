import Foundation

public protocol BrowserPageFindTarget: AnyObject {
    var isPageFindAvailable: Bool { get }
    func find(_ query: String, backwards: Bool, completion: @escaping (Bool) -> Void)
}

final class BrowserFindRequestQueue {
    typealias Search = (String, Bool, @escaping (Bool) -> Void) -> Void

    private let search: Search
    var result: ((String, Bool) -> Void)?
    private var query = ""
    private var generation = 0
    private var inFlight = false
    private var isDraining = false
    private var pending: [(query: String, backwards: Bool, generation: Int)] = []
    private var nextIndex = 0

    init(search: @escaping Search) {
        self.search = search
    }

    func enqueue(_ query: String, backwards: Bool) {
        generation += 1
        self.query = query
        pending = [(query, backwards, generation)]
        nextIndex = 0
        performPending()
    }

    func navigate(backwards: Bool) {
        guard !query.isEmpty else { return }
        pending.append((query, backwards, generation))
        performPending()
    }

    private func performPending() {
        guard !inFlight, !isDraining else { return }
        isDraining = true
        defer { isDraining = false }
        while !inFlight {
            guard nextIndex < pending.count else {
                pending.removeAll(keepingCapacity: true)
                nextIndex = 0
                return
            }
            let request = pending[nextIndex]
            nextIndex += 1
            inFlight = true
            search(request.query, request.backwards) { [weak self] found in
                guard let self else { return }
                self.inFlight = false
                if self.generation == request.generation, self.nextIndex == self.pending.count {
                    self.result?(request.query, found)
                }
                self.performPending()
            }
        }
    }
}

public final class BrowserPageFind {
    public static let idleStatus = "idle"

    public private(set) var status = BrowserPageFind.idleStatus
    public var onStatusChange: ((String) -> Void)?

    private weak var target: (any BrowserPageFindTarget)?
    private var requests: BrowserFindRequestQueue?
    private var query = ""

    public init() {}

    public func find(_ query: String, in target: (any BrowserPageFindTarget)?) {
        guard let target, target.isPageFindAvailable else {
            publish(query.isEmpty ? "idle" : "unavailable")
            return
        }
        if self.target !== target {
            clear()
            self.target = target
            requests = makeRequests(target)
        }
        self.query = query
        publish(query.isEmpty ? "idle" : "searching")
        requests?.enqueue(query, backwards: false)
    }

    public func navigate(backwards: Bool) {
        guard !query.isEmpty, let target, target.isPageFindAvailable, let requests else { return }
        publish("searching")
        requests.navigate(backwards: backwards)
    }

    public func close() {
        clear()
        publish("idle")
    }

    private func clear() {
        if !query.isEmpty {
            requests?.enqueue("", backwards: false)
        }
        query = ""
    }

    private func publish(_ status: String) {
        guard self.status != status else { return }
        self.status = status
        onStatusChange?(status)
    }

    private func makeRequests(_ target: any BrowserPageFindTarget) -> BrowserFindRequestQueue {
        let requests = BrowserFindRequestQueue { [weak target] query, backwards, completion in
            guard let target else {
                completion(false)
                return
            }
            target.find(query, backwards: backwards, completion: completion)
        }
        requests.result = { [weak self] query, found in
            guard let self, query == self.query, !query.isEmpty else { return }
            self.publish(found ? "found" : "notFound")
        }
        return requests
    }
}
