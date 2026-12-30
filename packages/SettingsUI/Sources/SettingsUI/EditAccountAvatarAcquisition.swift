import Foundation
import SwiftSignalKit

final class EditAccountAvatarAcquisition: Disposable {
    private var selection: UUID?
    private var presentationId = UUID()
    private var isActive = true
    private(set) var isDisposed = false

    func setActive(_ active: Bool) {
        isActive = active
        if !active { reset() }
    }

    func presentationCheck(_ predicate: @escaping () -> Bool) -> () -> Bool {
        guard isActive, !isDisposed else { return { false } }
        reset()
        let id = presentationId
        return { [weak self] in self?.presentationId == id && predicate() && self?.presentationId == id }
    }

    private func reset() {
        presentationId = UUID()
        selection = nil
    }

    func start<Value>(canPresent: @escaping () -> Bool, selected: @escaping (Value) -> Void) -> ((Value) -> Void)? {
        guard isActive, !isDisposed else { return nil }
        let request = UUID()
        selection = request
        guard canPresent(), selection == request else { return nil }
        return { [weak self] value in
            guard let self, self.selection == request else { return }
            let present = canPresent()
            guard self.selection == request else { return }
            self.selection = nil
            if present { selected(value) }
        }
    }

    func dispose() {
        self.isDisposed = true
        self.reset()
    }
}
