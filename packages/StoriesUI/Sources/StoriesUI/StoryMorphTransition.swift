import Cocoa
import SwiftSignalKit
import LoomAppKit; import FoundationUtils; import Colors
import InputDataUI
import LoomUI
import LoomCore

private let storyMorphMotion = LoomHostMotion("stories.morph.motion", bundle: .module)

struct StoryMorphEndpoint {
    let shape: StoryMorphShape
    let view: NSView
    let snapshot: CGImage?

    static func resolve(_ control: NSView, in host: NSView) -> StoryMorphEndpoint? {
        guard let window = host.window, control.window === window, !control.isHiddenOrHasHiddenAncestor else {
            return nil
        }
        let view: NSView
        let snapshot: CGImage?
        if let control = control as? LoomInteractionView {
            view = control
            snapshot = control.elementSnapshot
        } else {
            view = control
            snapshot = StoryMorphEndpoint.image(control.layer?.contents)
        }
        let bounds = view.bounds
        guard bounds.width >= 1, bounds.height >= 1 else {
            return nil
        }
        guard StoryMorphEndpoint.visibleFraction(of: view) >= 0.25 else {
            return nil
        }
        let rect = host.convert(bounds, from: view)
        guard rect.intersects(host.bounds) else {
            return nil
        }
        let scale = rect.width / bounds.width
        let cornerRadius: CGFloat
        if let provider = view as? LoomMorphCornerProviding {
            cornerRadius = provider.morphCornerRadius * scale
        } else if let snapshot = snapshot {
            cornerRadius = StoryMorphImageShape.cornerRadius(of: snapshot, displaySize: rect.size) ?? min(rect.width, rect.height) / 2
        } else {
            cornerRadius = (view.layer?.cornerRadius ?? 0) * scale
        }
        let shape = StoryMorphShape(rect: rect, cornerRadius: min(cornerRadius, min(rect.width, rect.height) / 2))
        guard shape.isValid else {
            return nil
        }
        return StoryMorphEndpoint(shape: shape, view: view, snapshot: snapshot)
    }

    static func visibleFraction(of view: NSView) -> CGFloat {
        guard let window = view.window, view.bounds.width > 0, view.bounds.height > 0 else {
            return 0
        }
        let full = view.convert(view.bounds, to: nil)
        var visible = full
        var ancestor = view.superview
        while let current = ancestor, !visible.isNull {
            if current is NSClipView || current.layer?.masksToBounds == true || current === window.contentView {
                visible = visible.intersection(current.convert(current.bounds, to: nil))
            }
            ancestor = current.superview
        }
        if visible.isNull || visible.isEmpty {
            return 0
        }
        return (visible.width * visible.height) / (full.width * full.height)
    }

    private static func image(_ contents: Any?) -> CGImage? {
        guard let contents = contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else {
            return nil
        }
        return (contents as! CGImage)
    }
}

final class StoryMorphHold {
    private struct Entry {
        weak var view: NSView?
        var count: Int
        var alpha: CGFloat
    }
    private static var entries: [ObjectIdentifier: Entry] = [:]

    fileprivate private(set) weak var view: NSView?
    private let key: ObjectIdentifier
    private var released = false

    static func originalAlpha(of view: NSView) -> CGFloat {
        return self.entries[ObjectIdentifier(view)]?.alpha ?? view.alphaValue
    }

    #if DEBUG
    static func isHeld(_ view: NSView) -> Bool {
        return (self.entries[ObjectIdentifier(view)]?.count ?? 0) > 0
    }
    #endif

    init(_ view: NSView) {
        self.view = view
        self.key = ObjectIdentifier(view)
        if var entry = StoryMorphHold.entries[self.key], entry.view === view {
            entry.count += 1
            StoryMorphHold.entries[self.key] = entry
        } else {
            StoryMorphHold.entries[self.key] = Entry(view: view, count: 1, alpha: view.alphaValue)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        LoomHostMotion.stop(on: view.layer)
        view.alphaValue = 0
        CATransaction.commit()
    }

    private func takeLastEntry() -> Entry? {
        guard !self.released else {
            return nil
        }
        self.released = true
        guard var entry = StoryMorphHold.entries[self.key], entry.view === self.view else {
            return nil
        }
        entry.count -= 1
        if entry.count > 0 {
            StoryMorphHold.entries[self.key] = entry
            return nil
        }
        StoryMorphHold.entries[self.key] = nil
        return entry
    }

    func release(fadesIn: Bool = false) {
        guard let entry = self.takeLastEntry(), let view = self.view else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.alphaValue = entry.alpha
        CATransaction.commit()
        if fadesIn, entry.alpha > 0 {
            storyMorphMotion.play("holdRelease", [.double(ContainerLayout.metric("handoffFade"))], [.play("hold.release", on: view.layer)])
        }
    }

    deinit {
        if let entry = self.takeLastEntry() {
            self.view?.alphaValue = entry.alpha
        }
    }
}

final class StoryMorphTransition {
    static let hostIdentifier = NSUserInterfaceItemIdentifier("StoryMorphHost")

    enum Phase: Equatable {
        case opening
        case open
        case closing
        case closed
    }

    static let animationKeys = ["storyMorph.position", "storyMorph.bounds", "storyMorph.cornerRadius", "storyMorph.opacity", "storyMorph.transform"]

    private static var active: [ObjectIdentifier: StoryMorphTransition] = [:]

    #if DEBUG
    static var activeCount: Int {
        return self.active.count
    }

    static var debugDidRun: ((StoryMorphTransition) -> Void)?
    #endif

    private(set) var phase: Phase
    let host: LoomPresentationHost
    let bubble: View
    let snapshotLayer: CALayer
    let snapshotHost: LoomPresentationHost
    let content: NSView
    private let contentSize: CGSize
    private let chrome: (NSView) -> Bool
    private let targetRadius: CGFloat
    private var restore: (() -> Void)?

    private(set) var timeline: StoryMorphTimeline?
    private var fades: StoryMorphFades
    private(set) var startTime: CFTimeInterval = 0
    private var generation: Int = 0
    private var hold: StoryMorphHold?
    private var fadedView: NSView?
    private var completion: (() -> Void)?

    var onPhaseCompleted: ((Phase) -> Void)?

    private init(content: NSView, host: LoomPresentationHost, phase: Phase, targetRadius: CGFloat, chrome: @escaping (NSView) -> Bool, restore: (() -> Void)?) {
        self.content = content
        self.contentSize = content.frame.size
        self.host = host
        self.phase = phase
        self.chrome = chrome
        self.restore = restore
        self.targetRadius = targetRadius
        self.bubble = View(frame: .zero)
        self.bubble.layer?.masksToBounds = true
        self.bubble.backgroundColor = .clear
        self.snapshotHost = LoomPresentationHost(frame: .zero)
        self.snapshotHost.autoresizesSubviews = false
        self.snapshotHost.layer?.masksToBounds = false
        self.snapshotLayer = CALayer()
        self.snapshotLayer.anchorPoint = .zero
        self.snapshotLayer.contentsGravity = .resize
        self.snapshotLayer.masksToBounds = true
        self.snapshotLayer.disableActions()
        self.fades = .opening(hasSnapshot: false)
    }

    private static func makeHost(in window: NSWindow) -> LoomPresentationHost? {
        guard let contentView = window.contentView else {
            return nil
        }
        let host = LoomPresentationHost(frame: contentView.bounds)
        host.autoresizingMask = [.width, .height]
        host.identifier = hostIdentifier
        host.autoresizesSubviews = false
        host.layer?.masksToBounds = false
        contentView.addSubview(host)
        return host
    }

    static func open(content: NSView, from control: NSView, targetRadius: CGFloat, chrome: @escaping (NSView) -> Bool, restore: @escaping () -> Void) -> StoryMorphTransition? {
        guard let window = content.window, let home = content.superview, content.frame.width >= 1, content.frame.height >= 1 else {
            return nil
        }
        guard let host = StoryMorphTransition.makeHost(in: window) else {
            return nil
        }
        guard let source = StoryMorphEndpoint.resolve(control, in: host) else {
            host.removeFromSuperview()
            return nil
        }
        let target = StoryMorphShape(rect: host.convert(content.frame, from: home), cornerRadius: targetRadius)
        guard target.isValid else {
            host.removeFromSuperview()
            return nil
        }
        let transition = StoryMorphTransition(content: content, host: host, phase: .opening, targetRadius: targetRadius, chrome: chrome, restore: restore)
        transition.adopt(rest: target.rect)
        transition.attach(endpoint: source)
        let hasSnapshot = source.snapshot != nil
        let sourceState = source.shape.state(openness: 0)
        let targetState = target.state(openness: 1)
        transition.provisional = (sourceState, StoryMorphFades.opening(hasSnapshot: hasSnapshot).values(openness: 0))
        let landing = StoryMorphTransition.active.values.first { $0.phase == .closing && $0.hold?.view === source.view && !$0.isStartPending }
        transition.run(prepare: { [weak landing] in
            if let landing = landing, landing.phase == .closing, !landing.isStartPending, let landingPlan = landing.timeline?.plan {
                let t = max(0, CACurrentMediaTime() - landing.startTime)
                let state = landingPlan.state(at: t)
                let velocity = landingPlan.velocity(at: t)
                let current = landing.fades.values(openness: state.openness)
                landing.finish()
                return (StoryMorphPlan(from: state, to: targetState, velocity: velocity, springs: .expand), .opening(hasSnapshot: hasSnapshot, startOpenness: state.openness, start: current))
            }
            return (StoryMorphPlan(from: sourceState, to: targetState, springs: .expand), .opening(hasSnapshot: hasSnapshot))
        })
        return transition
    }

    static func close(content: NSView, to control: NSView?, targetRadius: CGFloat, chrome: @escaping (NSView) -> Bool, completion: @escaping () -> Void) -> StoryMorphTransition? {
        guard let window = content.window, let home = content.superview, content.frame.width >= 1, content.frame.height >= 1 else {
            return nil
        }
        guard let host = StoryMorphTransition.makeHost(in: window) else {
            return nil
        }
        let rest = StoryMorphShape(rect: host.convert(content.frame, from: home), cornerRadius: targetRadius)
        guard rest.isValid else {
            host.removeFromSuperview()
            return nil
        }
        let transition = StoryMorphTransition(content: content, host: host, phase: .closing, targetRadius: targetRadius, chrome: chrome, restore: nil)
        transition.adopt(rest: rest.rect)
        let restState = rest.state(openness: 1)
        transition.beginClose(to: control, completion: completion, start: {
            return (restState, .zero, StoryMorphFades.Values(snapshot: 0, chrome: 1, bubble: 1, source: 0))
        })
        return transition
    }

    func close(to control: NSView?, completion: @escaping () -> Void) {
        switch self.phase {
        case .open, .closing, .closed:
            completion()
            return
        case .opening:
            break
        }
        let openPlan = self.isStartPending ? nil : self.timeline?.plan
        let openStart = self.startTime
        let openFades = self.fades
        let provisional = self.provisional
        let previousFaded = self.fadedView
        let restState = StoryMorphShape(rect: self.bubble.frame, cornerRadius: self.targetRadius).state(openness: 1)
        self.cancelPendingStart()
        self.generation += 1
        self.phase = .closing
        self.restore = nil
        self.beginClose(to: control, completion: completion, start: {
            previousFaded?.layer?.removeAnimation(forKey: "storyMorph.opacity")
            if let openPlan = openPlan {
                let t = max(0, CACurrentMediaTime() - openStart)
                let state = openPlan.state(at: t)
                return (state, openPlan.velocity(at: t), openFades.values(openness: state.openness))
            }
            if let provisional = provisional {
                return (provisional.0, .zero, provisional.1)
            }
            return (restState, .zero, StoryMorphFades.Values(snapshot: 0, chrome: 1, bubble: 1, source: 0))
        })
    }

    func finish() {
        guard self.phase == .opening || self.phase == .closing else {
            return
        }
        self.complete(generation: self.generation)
    }

    private func beginClose(to control: NSView?, completion: @escaping () -> Void, start: @escaping () -> (StoryMorphState, StoryMorphVelocity, StoryMorphFades.Values)) {
        self.completion = completion
        let previousHold = self.hold
        self.hold = nil
        self.fadedView = nil

        let destination = control.flatMap { StoryMorphEndpoint.resolve($0, in: self.host) }
        if let destination = destination {
            self.attach(endpoint: destination)
        }
        previousHold?.release(fadesIn: true)

        let hasSnapshot = destination?.snapshot != nil
        let hasDestination = destination != nil
        let destinationState = destination?.shape.state(openness: 0)
        self.run(prepare: {
            let (state, velocity, current) = start()
            let targetState: StoryMorphState
            if let destinationState = destinationState {
                targetState = destinationState
            } else {
                let rect = state.rect
                let shrunk = CGRect(x: rect.midX - rect.width * 0.45, y: rect.midY - rect.height * 0.45, width: rect.width * 0.9, height: rect.height * 0.9)
                targetState = StoryMorphState(center: CGPoint(x: shrunk.midX, y: shrunk.midY), size: shrunk.size, roundness: state.roundness, openness: 0)
            }
            let fades = StoryMorphFades.closing(hasSnapshot: hasSnapshot, hasDestination: hasDestination, startOpenness: state.openness, start: current)
            return (StoryMorphPlan(from: state, to: targetState, velocity: velocity, springs: .collapse), fades)
        })
    }

    private func adopt(rest: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.host.addSubview(self.bubble)
        self.bubble.frame = rest
        self.bubble.addSubview(self.content)
        self.content.frame = CGRect(origin: .zero, size: self.contentSize)
        self.content.alphaValue = 1
        self.bubble.addSubview(self.snapshotHost)
        self.snapshotHost.frame = CGRect(origin: .zero, size: rest.size)
        self.snapshotHost.layer?.addSublayer(self.snapshotLayer)
        self.snapshotLayer.frame = CGRect(origin: .zero, size: rest.size)
        self.snapshotLayer.opacity = 0
        CATransaction.commit()
    }

    private func attach(endpoint: StoryMorphEndpoint) {
        self.snapshotLayer.contents = endpoint.snapshot
        self.snapshotLayer.contentsScale = self.host.window?.backingScaleFactor ?? 2.0
        self.hold = StoryMorphHold(endpoint.view)
        self.fadedView = endpoint.snapshot == nil ? endpoint.view : nil
    }

    private var provisional: (StoryMorphState, StoryMorphFades.Values)?

    private func run(prepare: @escaping () -> (StoryMorphPlan, StoryMorphFades)) {
        StoryMorphTransition.active[ObjectIdentifier(self)] = self
        self.generation += 1
        let generation = self.generation
        self.startTime = CACurrentMediaTime()
        self.cancelPendingStart()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, 1_999_999, { [weak self] _, _ in
            guard let self = self else {
                return
            }
            self.cancelPendingStart()
            guard generation == self.generation else {
                return
            }
            let (plan, fades) = prepare()
            guard generation == self.generation else {
                return
            }
            self.begin(plan: plan, fades: fades, generation: generation)
        })
        self.pendingStart = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        DispatchQueue.main.asyncAfter(deadline: .now() + StoryMorphSampling.maximumDuration + 1.0, execute: { [weak self] in
            self?.complete(generation: generation)
        })
    }

    private func begin(plan: StoryMorphPlan, fades: StoryMorphFades, generation: Int) {
        self.fades = fades
        let timeline = StoryMorphTimeline(plan: plan, contentSize: self.contentSize, fades: fades)
        self.timeline = timeline
        self.provisional = nil
        self.removeAnimations()

        guard let last = timeline.samples.last else {
            self.complete(generation: generation)
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.bubble.frame = last.geometry.bubble
        self.snapshotHost.frame = CGRect(origin: .zero, size: last.geometry.bubble.size)
        self.bubble.layer?.cornerRadius = last.geometry.cornerRadius
        self.snapshotLayer.frame = last.geometry.snapshotFrame
        self.snapshotLayer.opacity = Float(last.fades.snapshot)
        if self.phase == .opening {
            self.bubble.layer?.opacity = Float(last.fades.bubble)
        }
        CATransaction.commit()

        guard plan.duration > 0, timeline.samples.count > 1 else {
            self.complete(generation: generation)
            return
        }
        self.startAnimations(timeline: timeline, generation: generation)
    }

    private var pendingStart: CFRunLoopObserver?

    var isStartPending: Bool {
        return self.pendingStart != nil
    }

    private func cancelPendingStart() {
        if let observer = self.pendingStart {
            self.pendingStart = nil
            CFRunLoopObserverInvalidate(observer)
        }
    }

    private var chromeTrack: Value = .null

    private func startAnimations(timeline: StoryMorphTimeline, generation: Int) {
        let duration = timeline.plan.duration
        func anchor(_ layer: CALayer?) -> Value {
            let p = layer?.anchorPoint ?? .zero
            return [.double(p.x), .double(p.y)]
        }
        self.startTime = CACurrentMediaTime()
        let motion = storyViewerMotion("playback", timeline.frames, .list(timeline.keyTimes.map { .double($0.doubleValue) }),
            .double(duration), .double(self.startTime), .bool(self.phase == .closing), anchor(self.bubble.layer), anchor(self.content.layer),
            .double(self.fadedView.map { StoryMorphHold.originalAlpha(of: $0) } ?? 1))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        func play(_ name: String, on layer: CALayer?, completion: (() -> Void)? = nil) {
            guard let layer, let track = motion[name] else { return }
            LoomHostedKeyframes.run(track, on: layer, key: "storyMorph", completion: completion)
        }
        play("bubble", on: self.bubble.layer) { [weak self] in self?.complete(generation: generation) }
        play("content", on: self.content.layer)
        play("snapshot", on: self.snapshotLayer)
        play("source", on: self.fadedView?.layer)
        self.chromeTrack = motion["chrome"] ?? .null
        self.animatedChrome = []
        self.syncChrome(self.content.subviews)
        let viewLayers = self.content.subviews.compactMap { $0.layer }
        self.syncChrome(layers: (self.content.layer?.sublayers ?? []).filter { layer in !viewLayers.contains { $0 === layer } })

        #if DEBUG
        StoryMorphTransition.debugDidRun?(self)
        #endif
        CATransaction.commit()

        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.3, execute: { [weak self] in
            self?.complete(generation: generation)
        })
    }

    private var animatedChrome: [Weak<CALayer>] = []

    func syncChrome(_ views: [NSView]) {
        self.syncChrome(layers: views.filter(self.chrome).compactMap { $0.layer })
    }

    func syncChrome(layers: [CALayer]) {
        guard self.pendingStart == nil, self.phase == .opening || self.phase == .closing, let timeline = self.timeline, timeline.plan.duration > 0, timeline.samples.count > 1 else {
            return
        }
        let fresh = layers.filter { layer in
            !self.animatedChrome.contains { $0.value === layer }
        }
        for layer in fresh {
            let track = storyViewerMotion("chrome", self.chromeTrack, .double(Double(layer.opacity)))
            LoomHostedKeyframes.run(.record(track), on: layer, key: "storyMorph")
            self.animatedChrome.append(Weak(layer))
        }
    }

    private func removeAnimations() {
        let layers: [CALayer?] = [self.bubble.layer, self.content.layer, self.snapshotLayer, self.fadedView?.layer] + self.animatedChrome.map { $0.value }
        for layer in layers {
            for key in StoryMorphTransition.animationKeys {
                layer?.removeAnimation(forKey: key)
            }
        }
    }

    private func complete(generation: Int) {
        guard generation == self.generation, self.phase == .opening || self.phase == .closing else {
            return
        }
        self.generation += 1
        self.cancelPendingStart()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.removeAnimations()
        self.phase = self.phase == .opening ? .open : .closed
        if let restore = self.restore {
            self.restore = nil
            restore()
        }
        self.host.removeFromSuperview()
        self.hold?.release(fadesIn: self.phase == .open)
        self.hold = nil
        self.fadedView = nil
        CATransaction.commit()
        let completion = self.completion
        self.completion = nil
        completion?()
        self.onPhaseCompleted?(self.phase)
        StoryMorphTransition.active[ObjectIdentifier(self)] = nil
    }
}
