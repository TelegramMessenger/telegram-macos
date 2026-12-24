import Foundation

final class StartSettings {
    private var defaults: NSObjectProtocol?
    private var pendingSave: DispatchWorkItem?

    init() {
        defaults = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { [weak self] _ in self?.saveSoon() }
    }

    deinit {
        defaults.map(NotificationCenter.default.removeObserver)
        save()
    }

    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        UserDefaults.standard.synchronize()
    }

    private func saveSoon() {
        guard pendingSave == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}
