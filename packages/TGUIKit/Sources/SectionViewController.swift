import Cocoa
import SwiftSignalKit
import AppKit

public class SectionControllerView : View {
    fileprivate var onLayout: (() -> Void)?

    public var _backgroundColor: NSColor? {
        didSet {
            updateLocalizationAndTheme(theme: presentation)
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        updateLocalizationAndTheme(theme: presentation)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        self.backgroundColor = _backgroundColor ?? presentation.colors.background
    }

    public override func layout() {
        super.layout()
        onLayout?()
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class SectionControllerItem {
    public let title: ()->String
    public let controller: ViewController
    public init(title: @escaping()->String, controller: ViewController) {
        self.title = title
        self.controller = controller
    }
}


open class SectionViewController: GenericViewController<SectionControllerView> {
    private enum Appearance {
        case disappeared
        case appearing
        case appeared
        case disappearing
    }

    private enum Axis {
        case undecided
        case horizontal
        case vertical
    }

    private struct Gesture {
        var axis: Axis = .undecided
        var beganPassedThrough: Bool = false
        var samples: [(timestamp: TimeInterval, delta: CGFloat)] = []
    }

    private static let settleDuration: Double = 0.4
    private static let velocityWindow: TimeInterval = 0.1
    private static let switchVelocity: CGFloat = 180
    private static let switchFraction: CGFloat = 0.35

    public private(set) var sections:[SectionControllerItem] = []
    public private(set) var selectedIndex: Int
    public var selectedSection: SectionControllerItem {
        return sections[selectedIndex]
    }

    public var selectionUpdateHandler:((Int)->Void)?
    public var selectorPositionHandler:((CGFloat, Bool)->Void)?
    public var pagingEnabled: (() -> Bool)?
    public var reusesAdjacentPage = false

    private let disposable = MetaDisposable()
    private var appearances: [Appearance]
    private var attached: Set<Int> = []
    private var prewarmed: Set<Int> = []
    private var parkedIndex: Int?
    private var pendingIndex: Int?
    private var offset: CGFloat = 0
    private var settleGeneration: Int = 0
    private var gesture: Gesture?
    private var swallowsMomentum: Bool = false
    private var isVisible: Bool = false

    public init(sections: [SectionControllerItem], selected: Int = 0, hasBar: Bool = false) {
        assert(!sections.isEmpty)
        self.sections = sections
        self.selectedIndex = selected
        self.appearances = sections.map { _ in .disappeared }
        super.init()
        bar = .init(height: hasBar ? 64 : 0)
    }

    deinit {
        disposable.dispose()
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        genericView.onLayout = { [weak self] in
            self?.layoutPages()
        }
        attach(selectedIndex)
        self.ready.set(selectedSection.controller.ready.get())
    }

    public func select(_ index:Int, _ animated: Bool) {
        guard sections.indices.contains(index), index != pendingIndex else {
            return
        }
        cancelPendingSelect()
        guard index != selectedIndex else {
            return
        }
        let controller = preparePage(index)
        pendingIndex = index
        setAppearance(index, .appearing, animated: animated)
        disposable.set((controller.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak self] _ in
            self?.pendingIndex = nil
            self?.performSelect(index, animated: animated)
        }))
    }

    public final func prewarmPage(_ index: Int) {
        guard sections.indices.contains(index), !attached.contains(index), !prewarmed.contains(index) else { return }
        let controller = preparePage(index)
        let view = controller.view
        view.frame = genericView.bounds
        view.isHidden = true
        prewarmed.insert(index)
        genericView.addSubview(view, positioned: .below, relativeTo: selectedSection.controller.view)
    }

    private func preparePage(_ index: Int) -> ViewController {
        let controller = sections[index].controller
        let needsLoad = !controller.isLoaded()
        if needsLoad {
            controller._frameRect = genericView.bounds
        }
        if !NSEdgeInsetsEqual(controller.containerContentInsets, containerContentInsets) {
            controller.updateContainerContentInsets(containerContentInsets, transition: .immediate)
        }
        if needsLoad {
            controller.loadViewIfNeeded()
        }
        return controller
    }

    public func update(sections newSections: [SectionControllerItem], selected: Int) {
        guard !newSections.isEmpty else {
            return
        }
        cancelPendingSelect()
        discardPrewarmedPages()
        gesture = nil
        swallowsMomentum = false
        catchSettle()
        offset = 0
        let current = sections[selectedIndex].controller
        let keptIndex = newSections.firstIndex(where: { $0.controller === current })
        for index in attached where sections[index].controller !== current {
            detach(index)
        }
        if keptIndex == nil {
            detach(selectedIndex)
        }
        var updatedAppearances: [Appearance] = []
        for item in newSections {
            if let old = sections.firstIndex(where: { $0.controller === item.controller }) {
                updatedAppearances.append(appearances[old])
            } else {
                updatedAppearances.append(.disappeared)
            }
        }
        let target = max(0, min(selected, newSections.count - 1))
        sections = newSections
        appearances = updatedAppearances
        if let keptIndex {
            attached = [keptIndex]
            selectedIndex = keptIndex
            layoutPages()
            if target != keptIndex {
                select(target, false)
            } else {
                selectorPositionHandler?(CGFloat(keptIndex), false)
            }
        } else {
            attached = []
            selectedIndex = target
            if isLoaded() {
                attach(target)
                layoutPages()
                if isVisible {
                    setAppearance(target, .appeared, animated: false)
                }
            }
            selectorPositionHandler?(CGFloat(target), false)
            selectionUpdateHandler?(target)
        }
    }

    private func cancelPendingSelect() {
        guard let index = pendingIndex else {
            return
        }
        pendingIndex = nil
        disposable.set(nil)
        if !attached.contains(index) {
            setAppearance(index, .disappeared, animated: false)
        }
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setAppearance(selectedIndex, .appearing, animated: animated)
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        setAppearance(selectedIndex, .appeared, animated: animated)

        window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            self.select((self.selectedIndex + 1) % self.sections.count, true)
            return .invoked
        }, with: self, for: .Tab, priority: .high)

        window?.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            return self?.handleScroll(event) ?? .rejected
        }, with: genericView, for: .scrollWheel, priority: .modal)
    }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        window?.remove(object: self, for: .Tab)
        window?.removeAllHandlers(for: genericView)
        cancelPendingSelect()
        discardPrewarmedPages()
        isVisible = false
        gesture = nil
        swallowsMomentum = false
        parkedIndex = nil
        settleGeneration += 1
        offset = 0
        for index in attached {
            sections[index].controller.view.layer?.removeAnimation(forKey: "position")
        }
        for index in attached where index != selectedIndex {
            detach(index)
        }
        layoutPages()
        selectorPositionHandler?(CGFloat(selectedIndex), false)
        setAppearance(selectedIndex, .disappearing, animated: animated)
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        setAppearance(selectedIndex, .disappeared, animated: animated)
    }

    private func performSelect(_ index: Int, animated: Bool) {
        guard index != selectedIndex else {
            return
        }
        let animatesPage = animated && (!reusesAdjacentPage || (window?.screen != nil && window?.occlusionState.contains(.visible) == true))
        gesture = nil
        let prewarmedOrigin = reusesAdjacentPage && animatesPage && prewarmed.contains(index) && attached.count == 1 && offset == 0
            ? pageFrame(index).origin : nil
        if attached.count > 1 || offset != 0 {
            catchSettle()
            for attachedIndex in attached where attachedIndex != selectedIndex && attachedIndex != index {
                detach(attachedIndex)
            }
        }
        attach(index, atRest: prewarmedOrigin != nil)
        settle(to: index, animated: animatesPage, incomingOrigin: prewarmedOrigin)
    }

    private func pageFrame(_ index: Int) -> NSRect {
        let bounds = genericView.bounds
        let position = CGFloat(max(-1, min(1, index - selectedIndex)))
        return NSMakeRect(position * bounds.width + offset, 0, bounds.width, bounds.height)
    }

    private func layoutPages() {
        for index in attached where index != parkedIndex {
            let view = sections[index].controller.view
            if view.alphaValue != 1 {
                view.alphaValue = 1
            }
            let frame = pageFrame(index)
            if view.frame != frame {
                view.frame = frame
            }
        }
        for index in prewarmed {
            let view = sections[index].controller.view
            if view.frame != genericView.bounds {
                view.frame = genericView.bounds
            }
        }
    }

    private func attach(_ index: Int, parked: Bool = false, atRest: Bool = false) {
        guard !attached.contains(index) else {
            return
        }
        let controller = preparePage(index)
        let frame = parked || atRest ? genericView.bounds : pageFrame(index)
        if controller.view.frame != frame {
            controller.view.frame = frame
        }
        controller.view.alphaValue = parked ? 0 : 1
        let wasPrewarmed = prewarmed.remove(index) != nil
        attached.insert(index)
        if parked {
            parkedIndex = index
        }
        setAppearance(index, .appearing, animated: true)
        if wasPrewarmed {
            controller.view.isHidden = false
            return
        }
        let selectedView = selectedSection.controller.view
        if index != selectedIndex, selectedView.superview === genericView {
            genericView.addSubview(controller.view, positioned: .below, relativeTo: selectedView)
        } else {
            genericView.addSubview(controller.view)
        }
    }

    private func discardPrewarmedPages() {
        for index in prewarmed {
            let view = sections[index].controller.view
            view.removeFromSuperview()
            view.isHidden = false
        }
        prewarmed.removeAll()
    }

    open override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        for section in sections {
            section.controller.updateContainerContentInsets(insets, transition: transition)
        }
    }

    private func detach(_ index: Int) {
        guard attached.contains(index) else {
            return
        }
        attached.remove(index)
        if parkedIndex == index {
            parkedIndex = nil
        }
        let view = sections[index].controller.view
        setAppearance(index, .disappearing, animated: true)
        view.layer?.removeAnimation(forKey: "position")
        view.removeFromSuperview()
        setAppearance(index, .disappeared, animated: true)
    }

    private func setAppearance(_ index: Int, _ target: Appearance, animated: Bool) {
        let controller = sections[index].controller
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

    private func catchSettle() {
        settleGeneration += 1
        parkedIndex = nil
        if let layer = selectedSection.controller.view.layer, layer.animation(forKey: "position") != nil, let presentation = layer.presentation() {
            offset = presentation.frame.minX
        }
        for index in attached {
            sections[index].controller.view.layer?.removeAnimation(forKey: "position")
        }
        for index in attached where abs(index - selectedIndex) > 1 {
            detach(index)
        }
        layoutPages()
    }

    private func settle(to target: Int, animated: Bool, incomingOrigin: NSPoint? = nil) {
        settleGeneration += 1
        let generation = settleGeneration
        let previous = selectedIndex
        if parkedIndex != nil {
            parkedIndex = nil
            layoutPages()
        }
        if target != selectedIndex {
            setAppearance(previous, .disappearing, animated: animated)
            selectedIndex = target
            attach(target)
            selectionUpdateHandler?(target)
            if isVisible, reusesAdjacentPage {
                setAppearance(target, .appeared, animated: animated)
                setAppearance(previous, .disappeared, animated: animated)
            }
        }
        offset = 0
        selectorPositionHandler?(CGFloat(target), animated)

        guard animated else {
            layoutPages()
            finishSettle()
            return
        }
        let duration = SectionViewController.settleDuration
        let completionIndex = incomingOrigin != nil ? previous : target
        let complete: (Bool) -> Void = { [weak self] completed in
            guard let self, completed, self.settleGeneration == generation else { return }
            self.finishSettle()
        }
        for index in attached where index != target {
            sections[index].controller.view._change(pos: pageFrame(index).origin, animated: true, duration: duration, timingFunction: .spring, completion: index == completionIndex ? complete : nil)
        }
        let incoming = sections[target].controller.view
        let destination = pageFrame(target).origin
        if let incomingOrigin {
            incoming.layer?.animatePosition(from: incomingOrigin, to: destination, duration: duration, timingFunction: .spring)
        } else {
            incoming._change(pos: destination, animated: true, duration: duration, timingFunction: .spring, completion: complete)
        }
    }

    private func finishSettle() {
        let reusablePage = reusesAdjacentPage ? attached.first { abs($0 - selectedIndex) == 1 } : nil
        if reusesAdjacentPage {
            discardPrewarmedPages()
        }
        for index in attached where index != selectedIndex {
            if index == reusablePage {
                let view = sections[index].controller.view
                attached.remove(index)
                setAppearance(index, .disappeared, animated: true)
                view.isHidden = true
                view.layer?.removeAnimation(forKey: "position")
                prewarmed.insert(index)
            } else {
                detach(index)
            }
        }
        if isVisible {
            setAppearance(selectedIndex, .appeared, animated: true)
        }
    }

    private func canBeginPaging(towards delta: CGFloat, at point: NSPoint) -> Bool {
        guard isVisible, pagingEnabled?() != false, let contentView = window?.contentView else {
            return false
        }
        let neighbor = delta > 0 ? selectedIndex - 1 : selectedIndex + 1
        guard sections.indices.contains(neighbor) else {
            return false
        }
        guard let hit = contentView.hitTest(contentView.convert(point, from: nil)), hit.isDescendant(of: genericView) else {
            return false
        }
        if hit.enclosingHorizontalScrollConsumer(atWindowPoint: point) != nil {
            return false
        }
        var view: NSView? = hit
        while let current = view, current !== genericView {
            if current is HorizontalScrollView {
                return false
            }
            view = current.superview
        }
        return selectedSection.controller.supportSwipes
    }

    private func fingerDelta(_ event: NSEvent) -> CGFloat {
        return System.isScrollInverted ? event.scrollingDeltaX : -event.scrollingDeltaX
    }

    private func handleScroll(_ event: NSEvent) -> KeyHandlerResult {
        if !event.momentumPhase.isEmpty {
            guard swallowsMomentum else {
                return .rejected
            }
            if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                swallowsMomentum = false
            }
            return .invoked
        }

        let phase = event.phase
        if phase.isEmpty {
            return .rejected
        }
        if phase.contains(.mayBegin) || phase.contains(.began) {
            swallowsMomentum = false
            gesture = Gesture()
        }
        guard var current = gesture else {
            return .rejected
        }
        let isEnd = phase.contains(.ended) || phase.contains(.cancelled)

        switch current.axis {
        case .undecided:
            if isEnd {
                gesture = nil
                return .rejected
            }
            let deltaX = event.scrollingDeltaX
            let deltaY = event.scrollingDeltaY
            if deltaX == 0 && deltaY == 0 {
                if phase.contains(.began) {
                    current.beganPassedThrough = true
                }
                gesture = current
                return .rejected
            }
            if abs(deltaX) > abs(deltaY), canBeginPaging(towards: fingerDelta(event), at: event.locationInWindow) {
                current.axis = .horizontal
                cancelPendingSelect()
                catchSettle()
                track(event, gesture: &current)
                gesture = current
                return .invoked
            }
            current.axis = .vertical
            gesture = current
            return .rejected
        case .vertical:
            if isEnd {
                gesture = nil
            }
            return .rejected
        case .horizontal:
            if isEnd {
                gesture = nil
                swallowsMomentum = true
                if phase.contains(.cancelled) {
                    settle(to: selectedIndex, animated: true)
                } else {
                    release(at: event.timestamp, samples: current.samples)
                }
                return current.beganPassedThrough ? .rejected : .invoked
            }
            track(event, gesture: &current)
            gesture = current
            return .invoked
        }
    }

    private func track(_ event: NSEvent, gesture: inout Gesture) {
        let width = genericView.frame.width
        guard width > 0 else {
            return
        }
        let delta = fingerDelta(event)
        gesture.samples.append((timestamp: event.timestamp, delta: delta))
        let minOffset: CGFloat = selectedIndex == sections.count - 1 ? 0 : -width
        let maxOffset: CGFloat = selectedIndex == 0 ? 0 : width
        offset = min(max(offset + delta, minOffset), maxOffset)

        let neighbor: Int? = offset > 0 ? selectedIndex - 1 : (offset < 0 ? selectedIndex + 1 : nil)
        if let neighbor = neighbor, !attached.contains(neighbor) {
            attach(neighbor, parked: true)
            return
        }
        parkedIndex = nil
        layoutPages()
        selectorPositionHandler?(CGFloat(selectedIndex) - offset / width, false)
    }

    private func release(at timestamp: TimeInterval, samples: [(timestamp: TimeInterval, delta: CGFloat)]) {
        let width = genericView.frame.width
        let recent = samples.filter { timestamp - $0.timestamp <= SectionViewController.velocityWindow }
        var velocity: CGFloat = 0
        if let first = recent.first {
            let span = max(CGFloat(timestamp - first.timestamp), 1.0 / 60.0)
            velocity = recent.reduce(CGFloat(0), { $0 + $1.delta }) / span
        }

        var target = selectedIndex
        if offset != 0 {
            let neighbor = offset > 0 ? selectedIndex - 1 : selectedIndex + 1
            if abs(velocity) > SectionViewController.switchVelocity {
                if (velocity > 0) == (offset > 0) {
                    target = neighbor
                }
            } else if abs(offset) > width * SectionViewController.switchFraction {
                target = neighbor
            }
        }
        if target == selectedIndex {
            settle(to: target, animated: true)
        } else {
            select(target, true)
        }
    }
}
