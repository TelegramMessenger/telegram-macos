import AppKit
import LoomCore

public enum LoomScreenOverlayHooks {
    public static var didAppear: ((LoomScreenController) -> Void)?
    public static var didDisappear: ((LoomScreenController) -> Void)?
}

private final class LoomOverlayContextObserver {
    var handler: ((Value?) -> Void)?
}

extension LoomScreenController {
    private var overlayContextPaths: [(slot: String, field: String?)] {
        guard document.meta["sensitive"]?.isTruthy != true, let declared = document.meta["overlayContext"]?.asString else { return [] }
        return declared.split(separator: " ").prefix(8).compactMap { path -> (slot: String, field: String?)? in
            let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
            guard let slot = parts.first, !slot.isEmpty else { return nil }
            return (slot, parts.count == 2 ? parts[1] : nil)
        }
    }

    public var overlayContext: Value? {
        guard let view = loomView else { return nil }
        let secrets = view.runtime.secretSlotNames
        var fields: [String: Value] = [:]
        for path in overlayContextPaths where !secrets.contains(path.slot) {
            guard let value = view.runtime.value(of: path.slot) else { continue }
            if let field = path.field {
                guard case let .record(record) = value, let item = record[field] else { continue }
                fields[field] = item
            } else {
                fields[path.slot] = value
            }
        }
        return fields.isEmpty ? nil : .record(LoomRecord(fields))
    }

    public func observeOverlayContext(_ handler: @escaping (Value?) -> Void) {
        let slots = Set(overlayContextPaths.map(\.slot))
        guard !slots.isEmpty else { return }
        var installed = true
        let observer = hostObject("overlayContext") { () -> LoomOverlayContextObserver in
            installed = false
            return LoomOverlayContextObserver()
        }
        observer.handler = handler
        guard !installed else { return }
        for slot in slots.sorted() {
            observe(slot) { [weak self, weak observer] _ in
                guard let self, let observer else { return }
                observer.handler?(self.overlayContext)
            }
        }
    }
}
