import Foundation
import LoomCore

package final class EntertainmentSectionsLifecycle {
    package enum Callback: String {
        case willAppear
        case didAppear
        case willDisappear
        case didDisappear
    }

    package typealias Schedule = (_ delay: Double, _ fire: @escaping () -> Void) -> Void

    private let count: Int
    private let runtime: LoomRuntime?
    private let schedule: Schedule
    private let send: (_ callback: Callback, _ index: Int, _ animated: Bool) -> Void
    package private(set) var selectedIndex: Int

    package init(document: Document?, count: Int, selected: Int, schedule: @escaping Schedule = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) },
                 send: @escaping (_ callback: Callback, _ index: Int, _ animated: Bool) -> Void) {
        self.count = count
        self.schedule = schedule
        self.send = send
        self.selectedIndex = selected
        self.runtime = document.map { document in
            LoomRuntime(document: document, initialState: [
                "selected": .int(selected),
                "appearances": .list(Array(repeating: .string("disappeared"), count: count)),
            ], trust: .app)
        }
    }

    package func attachSelected() { dispatch("attachSelected") }
    package func willAppear(_ animated: Bool) { dispatch("willAppear", [.bool(animated)]) }
    package func didAppear(_ animated: Bool) { dispatch("didAppear", [.bool(animated)]) }
    package func willDisappear(_ animated: Bool) { dispatch("willDisappear", [.bool(animated)]) }
    package func didDisappear(_ animated: Bool) { dispatch("didDisappear", [.bool(animated)]) }
    package func prepareAppearing(_ index: Int) { dispatch("prepareAppearing", [.int(index)]) }
    package func cancelAppearing(_ index: Int) { dispatch("cancelAppearing", [.int(index)]) }
    package func track(position: CGFloat) { dispatch("track", [.double(position)]) }
    package func commit(_ index: Int) { dispatch("commit", [.int(index)]) }
    package func settled() { dispatch("settled") }

    private func dispatch(_ event: String, _ args: [Value] = []) {
        guard let runtime, runtime.handle(event, args), let commands = runtime.value(of: "commands")?.asList else { return }
        runtime.set("commands", .list([]))
        for command in commands {
            guard case let .record(fields) = command, let action = fields["action"]?.asString else { continue }
            if action == "settle" {
                guard let token = fields["token"]?.asInt, let delay = fields["delay"]?.asFiniteDouble else { continue }
                schedule(delay) { [weak self] in self?.dispatch("finishSettle", [.int(token)]) }
                continue
            }
            guard let index = fields["index"]?.asInt, (0 ..< count).contains(index) else { continue }
            if action == "selected" {
                selectedIndex = index
            } else if let callback = Callback(rawValue: action) {
                send(callback, index, fields["animated"]?.isTruthy ?? false)
            }
        }
    }
}
