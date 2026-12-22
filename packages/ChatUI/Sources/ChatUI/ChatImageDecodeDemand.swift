import Foundation
import PlatformServices

final class ChatImageDecodeDemand {
    private let acquire: () -> () -> Void
    private var release: (() -> Void)?
    private var isWanted = false
    private var applicationObservers: [NSObjectProtocol] = []
    private lazy var windowWatch = PlatformWindowWatch([.occlusion, .minimization, .close]) { [weak self] event in
        if event == .close { self?.setVisible(false, in: nil) } else { self?.update() }
    }

    init(acquire: @escaping () -> () -> Void) {
        self.acquire = acquire
    }

    deinit {
        removeApplicationObservers()
        release?()
    }

    func setVisible(_ visible: Bool, in window: AnyObject?) {
        isWanted = visible
        windowWatch.watch(visible ? window : nil)
        removeApplicationObservers()
        if windowWatch.window != nil {
            applicationObservers = [.didHide, .didUnhide].map { event in
                NotificationCenter.default.addObserver(forName: Platform.current.application.notification(event), object: nil, queue: .main) { [weak self] _ in
                    self?.update()
                }
            }
        }
        update()
    }

    private func update() {
        let state = windowWatch.state
        if isWanted, state.isOrderedIn, !state.isMinimized, state.isVisible, !Platform.current.application.isHidden {
            if release == nil { release = acquire() }
        } else {
            release?()
            release = nil
        }
    }

    private func removeApplicationObservers() {
        applicationObservers.forEach(NotificationCenter.default.removeObserver)
        applicationObservers.removeAll()
    }
}
