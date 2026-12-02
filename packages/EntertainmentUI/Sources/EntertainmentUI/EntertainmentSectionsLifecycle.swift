import Cocoa
import TGUIKit

final class EntertainmentSectionsLifecycle {
    enum Appearance {
        case disappeared
        case appearing
        case appeared
        case disappearing
    }

    static let settleDuration: Double = 0.4

    private let controllers: [ViewController]
    private var appearances: [Appearance]
    private(set) var selectedIndex: Int
    private var isVisible: Bool = false
    private var attached: Set<Int> = []
    private var generation: Int = 0
    private var finishPending: Bool = false

    init(controllers: [ViewController], selected: Int) {
        self.controllers = controllers
        self.selectedIndex = selected
        self.appearances = controllers.map { _ in .disappeared }
    }

    func attachSelected() {
        setAppearance(selectedIndex, .appearing, animated: true)
    }

    func willAppear(_ animated: Bool) {
        setAppearance(selectedIndex, .appearing, animated: animated)
    }

    func didAppear(_ animated: Bool) {
        isVisible = true
        setAppearance(selectedIndex, .appeared, animated: animated)
    }

    func willDisappear(_ animated: Bool) {
        cancelFinish()
        isVisible = false
        for index in attached.sorted() where index != selectedIndex {
            detach(index)
        }
        setAppearance(selectedIndex, .disappearing, animated: animated)
    }

    func didDisappear(_ animated: Bool) {
        setAppearance(selectedIndex, .disappeared, animated: animated)
    }

    func prepareAppearing(_ index: Int) {
        guard controllers.indices.contains(index), index != selectedIndex else {
            return
        }
        setAppearance(index, .appearing, animated: true)
    }

    func cancelAppearing(_ index: Int) {
        guard controllers.indices.contains(index), index != selectedIndex, !attached.contains(index) else {
            return
        }
        setAppearance(index, .disappeared, animated: false)
    }

    func track(position: CGFloat) {
        let base = CGFloat(selectedIndex)
        guard position != base else {
            return
        }
        if finishPending {
            cancelFinish()
            finish()
        }
        let neighbor = position > base ? selectedIndex + 1 : selectedIndex - 1
        guard controllers.indices.contains(neighbor), !attached.contains(neighbor) else {
            return
        }
        attached.insert(neighbor)
        setAppearance(neighbor, .appearing, animated: true)
    }

    func commit(_ index: Int) {
        guard controllers.indices.contains(index), index != selectedIndex else {
            return
        }
        if finishPending {
            cancelFinish()
            finish()
        }
        let previous = selectedIndex
        setAppearance(previous, .disappearing, animated: true)
        selectedIndex = index
        attached.insert(previous)
        setAppearance(index, .appearing, animated: true)
        scheduleFinish()
    }

    func settled() {
        guard !attached.isEmpty || finishPending else {
            return
        }
        scheduleFinish()
    }

    private func scheduleFinish() {
        generation += 1
        let current = generation
        finishPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + EntertainmentSectionsLifecycle.settleDuration) { [weak self] in
            guard let self, self.generation == current, self.finishPending else {
                return
            }
            self.finishPending = false
            self.finish()
        }
    }

    private func cancelFinish() {
        generation += 1
        finishPending = false
    }

    private func finish() {
        for index in attached.sorted() where index != selectedIndex {
            detach(index)
        }
        attached = []
        if isVisible {
            setAppearance(selectedIndex, .appeared, animated: true)
        }
    }

    private func detach(_ index: Int) {
        attached.remove(index)
        setAppearance(index, .disappearing, animated: true)
        setAppearance(index, .disappeared, animated: true)
    }

    private func setAppearance(_ index: Int, _ target: Appearance, animated: Bool) {
        let controller = controllers[index]
        let current = appearances[index]
        let isShown = current == .appearing || current == .appeared
        switch target {
        case .appearing:
            guard !isShown else {
                return
            }
            controller.viewWillAppear(animated)
        case .appeared:
            guard current != .appeared else {
                return
            }
            if !isShown {
                controller.viewWillAppear(animated)
            }
            controller.viewDidAppear(animated)
        case .disappearing:
            guard isShown else {
                return
            }
            controller.viewWillDisappear(animated)
        case .disappeared:
            guard current != .disappeared else {
                return
            }
            if isShown {
                controller.viewWillDisappear(animated)
            }
            controller.viewDidDisappear(animated)
        }
        appearances[index] = target
    }
}
