import Foundation
import LoomCore
import SwiftSignalKit
import WebKit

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

final class BrowserPageFind {
    let result = ValuePromise<Value>(BrowserPageFind.idle, ignoreRepeated: true)

    private static let idle: Value = .record(["status": .string("idle")])

    private weak var webView: WKWebView?
    private var requests: BrowserFindRequestQueue?
    private var query = ""

    func find(_ query: String, in webView: WKWebView?) {
        guard #available(macOS 11.0, *) else {
            publish(query.isEmpty ? "idle" : "unavailable")
            return
        }
        guard let webView else {
            publish(query.isEmpty ? "idle" : "unavailable")
            return
        }
        if self.webView !== webView {
            clear()
            self.webView = webView
            requests = makeRequests(webView)
        }
        self.query = query
        publish(query.isEmpty ? "idle" : "searching")
        requests?.enqueue(query, backwards: false)
    }

    func navigate(backwards: Bool) {
        guard !query.isEmpty, webView != nil, let requests else { return }
        publish("searching")
        requests.navigate(backwards: backwards)
    }

    func close() {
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
        result.set(.record(["status": .string(status)]))
    }

    @available(macOS 11.0, *)
    private func makeRequests(_ webView: WKWebView) -> BrowserFindRequestQueue {
        let requests = BrowserFindRequestQueue { [weak webView] query, backwards, completion in
            guard let webView else {
                completion(false)
                return
            }
            let configuration = WKFindConfiguration()
            configuration.backwards = backwards
            configuration.caseSensitive = false
            configuration.wraps = true
            webView.find(query, configuration: configuration) { result in
                completion(result.matchFound)
            }
        }
        requests.result = { [weak self] query, found in
            guard let self, query == self.query, !query.isEmpty else { return }
            self.publish(found ? "found" : "notFound")
        }
        return requests
    }
}
