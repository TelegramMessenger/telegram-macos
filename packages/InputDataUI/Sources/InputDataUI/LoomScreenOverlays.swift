import LoomCore

public enum LoomScreenOverlayHooks {
    public static var didAppear: ((LoomScreenController) -> Void)?
    public static var didDisappear: ((LoomScreenController) -> Void)?
}

private final class LoomOverlayContextObserver { var handler: ((Value?) -> Void)? }

extension LoomScreenController {
    private var overlayContextPaths: [(slot: String, field: String?)] {
        guard document.meta["sensitive"]?.isTruthy != true, let declared = document.meta["overlayContext"]?.asString else { return [] }
        return declared.split(separator: " ").prefix(8).compactMap { path in
            let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
            return parts.first.flatMap { $0.isEmpty ? nil : ($0, parts.count == 2 ? parts[1] : nil) }
        }
    }

    public var overlayContext: Value? {
        guard let runtime = loomView?.runtime else { return nil }
        let secrets = runtime.secretSlotNames
        var fields: [String: Value] = [:]
        for (slot, field) in overlayContextPaths where !secrets.contains(slot) {
            guard let value = runtime.value(of: slot) else { continue }
            if let field {
                if case let .record(record) = value, let item = record[field] { fields[field] = item }
            } else {
                fields[slot] = value
            }
        }
        return fields.isEmpty ? nil : .record(LoomRecord(fields))
    }

    public func observeOverlayContext(_ handler: @escaping (Value?) -> Void) {
        let slots = Set(overlayContextPaths.map(\.slot))
        guard !slots.isEmpty else { return }
        var installed = true
        let observer = hostObject("overlayContext") { installed = false; return LoomOverlayContextObserver() }
        observer.handler = handler
        guard !installed else { return }
        for slot in slots.sorted() {
            observe(slot) { [weak self, weak observer] _ in if let self { observer?.handler?(self.overlayContext) } }
        }
    }
}
