import Foundation
import SwiftSignalKit
import LoomCore
import InputDataUI
import LoomUI; import PlatformServices

func peerInfoWork<T, E>(_ signal: Signal<T, E>, work: PeerInfoWork?, window: PlatformWindow) -> Signal<T, E> {
    work?.track(signal) ?? pendingToast(signal, for: window)
}

public func peerInfoActionWait<T, E>(link: Bool = false) -> ((Signal<T, E>) -> Signal<T, E>)? {
    guard let work = PeerInfoWork.current else { return nil }
    return { work.track($0, link: link) }
}

final class PeerInfoWork {
    private(set) static var current: PeerInfoWork?
    private var started: ((PeerInfoWork, Bool) -> Void)?
    private var declined: (() -> Void)?
    private var running = 0
    private var waiters: [() -> Void] = []
    private let disposables = DisposableSet()

    init(started: @escaping (PeerInfoWork, Bool) -> Void, declined: @escaping () -> Void) {
        self.started = started
        self.declined = declined
    }

    deinit {
        declined?()
    }

    static func during(_ work: PeerInfoWork, perform action: () -> Void) {
        let previous = current
        current = work
        defer { current = previous }
        action()
    }

    func track<T, E>(_ signal: Signal<T, E>, link: Bool = false) -> Signal<T, E> {
        Signal { subscriber in
            self.begin(link: link)
            var ended = false
            let end = {
                guard !ended else { return }
                ended = true
                self.end()
            }
            let disposable = (signal |> deliverOnMainQueue).start(next: { subscriber.putNext($0) }, error: { error in
                end()
                subscriber.putError(error)
            }, completed: {
                end()
                subscriber.putCompletion()
            })
            let cancellation = ActionDisposable {
                disposable.dispose()
                Queue.mainQueue().justDispatch(end)
            }
            self.disposables.add(cancellation)
            return cancellation
        }
    }

    func wait(_ done: @escaping () -> Void) {
        if running == 0 { done() } else { waiters.append(done) }
    }

    func cancel() {
        disposables.dispose()
    }

    private func begin(link: Bool) {
        assert(Thread.isMainThread)
        declined = nil
        running += 1
        let started = self.started
        self.started = nil
        started?(self, link)
    }

    private func end() {
        running -= 1
        guard running == 0 else { return }
        let waiters = self.waiters
        self.waiters = []
        waiters.forEach { $0() }
    }
}

final class PeerInfoWorks {
    private var serial = 0
    private var running: [Int: PeerInfoWork] = [:]

    func perform(_ call: LoomCall, _ action: () -> Void) {
        call.waiveTimeout()
        serial += 1
        let id = serial
        let work = PeerInfoWork(started: { [weak self] work, link in
            self?.running[id] = work
            work.wait { [weak self] in self?.running[id] = nil }
            call.reply(.record(["id": .int(id), "link": .bool(link)]))
        }, declined: { call.reply(.null) })
        PeerInfoWork.during(work, perform: action)
    }

    func wait(_ call: LoomCall, _ id: Int?) {
        call.waiveTimeout()
        guard let id, let work = running[id] else { return call.reply(.null) }
        work.wait { call.reply(.null) }
    }

    func cancelAll() {
        let pending = running.values
        running.removeAll()
        pending.forEach { $0.cancel() }
    }
}
