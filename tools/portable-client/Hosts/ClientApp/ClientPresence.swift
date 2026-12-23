import CLoomHost
import Foundation
import PlatformServices
import SwiftSignalKit

struct ClientPresencePlan {
    enum Step: Equatable { case ask, wait(TimeInterval), rest }

    static let limit: TimeInterval = 30

    private(set) var isUsed = false
    private var isActive = false
    private var isAsking = false
    private var isTouched = false

    mutating func activate(_ active: Bool) -> Step {
        (isActive, isTouched) = (active, active)
        guard active else {
            (isUsed, isAsking) = (false, false)
            return .rest
        }
        return ask()
    }

    mutating func ask() -> Step {
        isAsking = true
        return .ask
    }

    mutating func touch() -> Step? {
        guard isActive else { return nil }
        isTouched = true
        return isAsking || isUsed ? nil : ask()
    }

    mutating func answer(_ idle: TimeInterval?) -> Step? {
        guard isAsking else { return nil }
        let left = idle.map { Self.limit - $0 } ?? (isTouched ? Self.limit : 0)
        if left <= 0, isTouched {
            isTouched = false
            return ask()
        }
        (isAsking, isTouched, isUsed) = (false, false, left > 0)
        return isUsed ? .wait(max(1, left)) : .rest
    }
}

final class ClientPresence {
    typealias Ask = (@escaping (TimeInterval) -> Void) -> Void
    typealias Wait = (TimeInterval, @escaping () -> Void) -> AnyObject

    private static let patience: TimeInterval = 1
    private static weak var followed: ClientPresence?
    private static var isActive = false

    private let ask: Ask
    private let wait: Wait
    private let used: ValuePromise<Bool>
    private var plan = ClientPresencePlan()
    private var timer: AnyObject?
    private(set) var isUsed: Bool
    var changes: Signal<Bool, NoError> { used.get() }
    static var isWindowActive: Bool { followed == nil || isActive }

    init(isUsed: Bool = false, ask: @escaping Ask = ClientPresence.system(), wait: @escaping Wait = { ClientTimer($0, repeats: false, $1) }) {
        (self.isUsed, self.ask, self.wait) = (isUsed, ask, wait)
        used = ValuePromise(isUsed, ignoreRepeated: true)
    }

    static func system(_ idle: @escaping () -> TimeInterval = { Platform.current.input.idleTime }) -> Ask {
        let queue = DispatchQueue(label: "client.presence")
        var isReading = false
        return { reply in
            guard !isReading else { return }
            isReading = true
            queue.async {
                let seconds = idle()
                DispatchQueue.main.async {
                    isReading = false
                    reply(seconds)
                }
            }
        }
    }

    func follow() {
        Self.followed = self
        loom_host_presence { active, _ in
            guard active != ClientPresence.isActive else { return }
            ClientPresence.isActive = active
            if active { ClientServices.inputReceived() }
            ClientPresence.followed?.activate(active)
        }
        #if os(Linux) || os(Windows)
        loom_input_observe {
            ClientServices.inputReceived()
            ClientPresence.followed?.touch()
        }
        #endif
    }

    func activate(_ active: Bool) { run(plan.activate(active)) }

    func touch() { plan.touch().map(run) }

    private func run(_ step: ClientPresencePlan.Step) {
        timer = nil
        switch step {
        case .ask:
            timer = wait(Self.patience) { [weak self] in self?.answer(nil) }
            ask { [weak self] in self?.answer($0) }
        case let .wait(seconds):
            timer = wait(seconds) { [weak self] in
                guard let self else { return }
                self.run(self.plan.ask())
            }
        case .rest: break
        }
        guard isUsed != plan.isUsed else { return }
        isUsed = plan.isUsed
        used.set(isUsed)
        loom_host_redraw()
    }

    private func answer(_ idle: TimeInterval?) { plan.answer(idle).map(run) }
}
