import Foundation
import InputDataUI
import LoomCore
import LoomAppKit

final class EntertainmentSectionsLifecycle {
    private static let document = try? LoomScreenSource.bundled(id: "entertainment.pager.lifecycle", bundle: .module).bundledDocument()

    private let controllers: [LoomScreenHost]
    private let runtime: LoomRuntime?
    private(set) var selectedIndex: Int

    init(controllers: [LoomScreenHost], selected: Int) {
        self.controllers = controllers
        self.selectedIndex = selected
        self.runtime = Self.document.map { document in
            LoomRuntime(document: document, initialState: [
                "selected": .int(selected),
                "appearances": .list(Array(repeating: .string("disappeared"), count: controllers.count)),
            ], trust: .app)
        }
    }

    func attachSelected() { dispatch("attachSelected") }
    func willAppear(_ animated: Bool) { dispatch("willAppear", [.bool(animated)]) }
    func didAppear(_ animated: Bool) { dispatch("didAppear", [.bool(animated)]) }
    func willDisappear(_ animated: Bool) { dispatch("willDisappear", [.bool(animated)]) }
    func didDisappear(_ animated: Bool) { dispatch("didDisappear", [.bool(animated)]) }
    func prepareAppearing(_ index: Int) { dispatch("prepareAppearing", [.int(index)]) }
    func cancelAppearing(_ index: Int) { dispatch("cancelAppearing", [.int(index)]) }
    func track(position: CGFloat) { dispatch("track", [.double(position)]) }
    func commit(_ index: Int) { dispatch("commit", [.int(index)]) }
    func settled() { dispatch("settled") }

    private func dispatch(_ event: String, _ args: [Value] = []) {
        guard let runtime, runtime.handle(event, args), let commands = runtime.value(of: "commands")?.asList else { return }
        runtime.set("commands", .list([]))
        for command in commands {
            guard case let .record(fields) = command, let action = fields["action"]?.asString else { continue }
            if action == "settle" {
                guard let token = fields["token"]?.asInt, let delay = fields["delay"]?.asFiniteDouble else { continue }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.dispatch("finishSettle", [.int(token)])
                }
                continue
            }
            guard let index = fields["index"]?.asInt, controllers.indices.contains(index) else { continue }
            let animated = fields["animated"]?.isTruthy ?? false
            switch action {
            case "selected": selectedIndex = index
            case "willAppear": controllers[index].viewWillAppear(animated)
            case "didAppear": controllers[index].viewDidAppear(animated)
            case "willDisappear": controllers[index].viewWillDisappear(animated)
            case "didDisappear": controllers[index].viewDidDisappear(animated)
            default: break
            }
        }
    }
}
