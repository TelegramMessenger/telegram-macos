import Foundation
import LoomUI
import SwiftSignalKit

private final class ControllerSignalBox {
    let ready = Promise<Bool>()
    var presentation: Signal<Bool, NoError>?
    let isKeyWindow = Promise<Bool>(false)
    let viewOnStage = ValuePromise<Bool>(false, ignoreRepeated: true)
    let atomicSize = Atomic<NSSize>(value: .zero)
    let changes = ValuePipe<Void>()
}

private let controllerSignalLock = NSLock()

private extension LoomController {
    var signals: ControllerSignalBox {
        Hosts.prepare()
        ControllerSignals.install()
        if let box = signalBox as? ControllerSignalBox { return box }
        controllerSignalLock.lock()
        defer { controllerSignalLock.unlock() }
        if let box = signalBox as? ControllerSignalBox { return box }
        let box = ControllerSignalBox()
        _ = box.atomicSize.swap(currentSize)
        if didSetReady { box.ready.set(.single(true)) }
        signalBox = box
        return box
    }
}

public extension LoomController {
    func presentWhen(_ available: Signal<Bool, NoError>) { signals.presentation = available }
    var ready: Promise<Bool> { signals.ready }
    var isKeyWindow: Promise<Bool> { signals.isKeyWindow }
    var viewOnStage: Signal<Bool, NoError> { signals.viewOnStage.get() }
    var atomicSize: Atomic<NSSize> { signals.atomicSize }
    @_disfavoredOverload var window: HandlerWindow? { hostWindow as? HandlerWindow }
}

public extension LoomNavigationHost {
    convenience init(_ root: LoomScreenHost, _ window: HandlerWindow?) { self.init(root, window.map { $0.native() as LoomPlatformWindow }) }

    var controllerChanges: Signal<Void, NoError> { signals.changes.signal() }
}

public extension LoomScreenHost {
    func focusHostedInput() {
        guard let window = view.window else { return }
        let inner = (self as? LoomNavigationHost)?.controller ?? self
        guard let target = inner.firstResponder() ?? firstResponder(), window.focusTarget !== target else { return }
        window.makeFirstResponder(target)
    }
}

public enum ControllerSignals {
    private static let installed: Void = {
        LoomController.makeSignalBox = { ControllerSignalBox() }
        LoomController.onReady = { ($0.signalBox as? ControllerSignalBox)?.ready.set(.single(true)) }
        LoomController.onSizeChange = { controller, size in _ = (controller.signalBox as? ControllerSignalBox)?.atomicSize.swap(size) }
        LoomController.onStageChange = { controller, onStage in (controller.signalBox as? ControllerSignalBox)?.viewOnStage.set(onStage) }
        LoomController.onKeyWindowChange = { controller, isKey in (controller.signalBox as? ControllerSignalBox)?.isKeyWindow.set(.single(isKey)) }
        LoomController.onNavigationChange = { ($0.signalBox as? ControllerSignalBox)?.changes.putNext(()) }
        LoomController.waitUntilReady = { controller, action in
            let available = controller.signals.presentation ?? controller.ready.get()
            controller.signals.presentation = nil
            let disposable = (available |> take(1) |> deliverOnMainQueue).start(next: { _ in action() })
            return { disposable.dispose() }
        }
    }()

    public static func install() { _ = installed }
}
