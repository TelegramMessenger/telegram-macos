import PlatformServices
import SwiftSignalKit

public final class SleepWorkspace: DesktopWorkspace {
    private let handlers = Atomic(value: Bag<(event: PlatformWorkspaceEvent, call: () -> Void)>())

    public init() { super.init(base: Platform.headless().workspace) }

    private func calls(_ event: PlatformWorkspaceEvent) -> [() -> Void] { handlers.with { $0.copyItems() }.filter { $0.event == event }.map(\.call) }
    public func count(_ event: PlatformWorkspaceEvent) -> Int { calls(event).count }
    public func fire(_ event: PlatformWorkspaceEvent) { calls(event).forEach { $0() } }

    override public func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        let id = handlers.with { $0.add((event, handler)) }
        return PlatformBlockObservation { [weak self] in self?.handlers.with { $0.remove(id) } }
    }
}
