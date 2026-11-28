import Cocoa
import TGUIKit
import TelegramMedia
import LocalAnimations
import TelegramTheme
import SwiftSignalKit

func newsSpring(_ keyPath: String, from: Any, to: Any, beginTime: CFTimeInterval, response: Double, bounce: Double = 0) -> CASpringAnimation {
    let animation = CASpringAnimation(keyPath: keyPath)
    animation.mass = 1
    animation.stiffness = pow(2 * .pi / CGFloat(response), 2)
    animation.damping = 4 * .pi * CGFloat(1 - bounce) / CGFloat(response)
    animation.duration = animation.settlingDuration
    animation.fromValue = from
    animation.toValue = to
    animation.beginTime = beginTime
    animation.fillMode = .backwards
    return animation
}

func newsCenteredTransform(_ transform: CATransform3D, size: NSSize) -> CATransform3D {
    let center = CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0)
    let back = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0)
    return CATransform3DConcat(CATransform3DConcat(back, transform), center)
}

private func newsRamp(_ value: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
    return min(max((value - from) / (to - from), 0), 1)
}

final class NewsRefreshDropView: View {
    static let size: CGFloat = NewsRefreshPresentation.diameter
    private static let iconSize: CGFloat = 28
    private static let ringInset: CGFloat = 3.5
    private static let ringLineWidth: CGFloat = 1.5
    private static let burstRadius: CGFloat = 32
    private static let progressDuration: Double = 0.12
    private static let popFrames: ClosedRange<Int32> = 0 ... 53
    private static let restFrame: Int32 = 179

    private let glass = LiquidGlassView(frame: NSMakeRect(0, 0, NewsRefreshDropView.size, NewsRefreshDropView.size), cornerRadius: NewsRefreshDropView.size / 2, hasShadow: true, hasBorder: true)
    private let ringView = View(frame: NSMakeRect(0, 0, NewsRefreshDropView.size, NewsRefreshDropView.size))
    private let trackLayer = SimpleShapeLayer()
    private let ringLayer = SimpleShapeLayer()
    private let iconContainer = View(frame: NSMakeRect(0, 0, NewsRefreshDropView.iconSize, NewsRefreshDropView.iconSize))
    private let player = LottiePlayerView(frame: NSMakeRect(0, 0, NewsRefreshDropView.iconSize, NewsRefreshDropView.iconSize))
    private var isPopping: Bool?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        layer?.masksToBounds = false
        addSubview(glass)
        ringView.isEventLess = true
        ringView.layer?.masksToBounds = false
        for shape in [trackLayer, ringLayer] {
            shape.fillColor = NSColor.clear.cgColor
            shape.lineCap = .round
            shape.lineWidth = NewsRefreshDropView.ringLineWidth
            ringView.layer?.addSublayer(shape)
        }
        ringLayer.strokeEnd = 0
        addSubview(ringView)
        iconContainer.isEventLess = true
        player.isEventLess = true
        iconContainer.addSubview(player)
        addSubview(iconContainer)
        updateRingColors()
        isHidden = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        updateRingColors()
        if let popping = isPopping {
            isPopping = nil
            setIcon(popping: popping)
        }
    }

    private func setIcon(popping: Bool) {
        guard isPopping != popping, let data = LocalAnimatedSticker.news_drop.data else {
            return
        }
        isPopping = popping
        let size = NSMakeSize(NewsRefreshDropView.iconSize, NewsRefreshDropView.iconSize)
        let key = LottieAnimationEntryKey(key: .bundle(LocalAnimatedSticker.news_drop.rawValue), size: size, backingScale: Int(System.backingScale), colors: [LottieColor(keyPath: "", color: theme.colors.accent)])
        let policy: LottiePlayPolicy = popping ? .loopAt(firstStart: 0, range: NewsRefreshDropView.popFrames) : .toEnd(from: NewsRefreshDropView.restFrame)
        player.set(LottieAnimation(compressed: data, key: key, playPolicy: policy, colors: [LottieColor(keyPath: "", color: theme.colors.accent)]))
    }

    private func updateRingColors() {
        ringLayer.strokeColor = theme.colors.accent.cgColor
        trackLayer.strokeColor = theme.colors.accent.withAlphaComponent(0.15).cgColor
    }

    private func ringPath(radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: NSMakePoint(ringView.bounds.midX, ringView.bounds.midY), radius: radius, startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi, clockwise: false)
        return path
    }

    private func setRing(progress: CGFloat) {
        let previous = ringLayer.presentation()?.strokeEnd ?? ringLayer.strokeEnd
        let changed = ringLayer.strokeEnd != progress
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.strokeEnd = progress
        ringView.layer?.opacity = Float(newsRamp(progress, 0.05, 0.25))
        CATransaction.commit()
        if changed {
            ringLayer.animate(from: NSNumber(value: Double(previous)), to: NSNumber(value: Double(progress)), keyPath: "strokeEnd", timingFunction: .easeOut, duration: NewsRefreshDropView.progressDuration)
        }
    }

    private func burstRing() {
        guard let currentPath = ringLayer.path else {
            return
        }
        let delay = NewsRefreshDropView.progressDuration
        let burstPath = ringPath(radius: NewsRefreshDropView.burstRadius)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.path = burstPath
        ringLayer.lineWidth = 0
        ringLayer.opacity = 0
        trackLayer.opacity = 0
        CATransaction.commit()
        ringLayer.animate(from: currentPath, to: burstPath, keyPath: "path", timingFunction: .spring, duration: 0.3, delay: delay)
        ringLayer.animate(from: NSNumber(value: Double(NewsRefreshDropView.ringLineWidth)), to: NSNumber(value: 0.0), keyPath: "lineWidth", timingFunction: .linear, duration: 0.3, delay: delay)
        ringLayer.animate(from: NSNumber(value: 1.0), to: NSNumber(value: 0.0), keyPath: "opacity", timingFunction: .easeOut, duration: 0.3, delay: delay)
        trackLayer.animate(from: NSNumber(value: 1.0), to: NSNumber(value: 0.0), keyPath: "opacity", timingFunction: .easeOut, duration: 0.15, delay: delay)
    }

    private func setDiameter(_ diameter: CGFloat, center x: CGFloat, top: CGFloat) {
        frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, x - diameter / 2), top, diameter, diameter)
        glass.cornerRadius = diameter / 2
        glass.frame = bounds
        glass.updateLayout(size: bounds.size, transition: .immediate)
        ringView.frame = bounds
        trackLayer.frame = ringView.bounds
        ringLayer.frame = ringView.bounds
        let path = ringPath(radius: max(0, diameter / 2 - NewsRefreshDropView.ringInset))
        trackLayer.path = path
        ringLayer.path = path
        iconContainer.setFrameOrigin(NSMakePoint((diameter - NewsRefreshDropView.iconSize) / 2, (diameter - NewsRefreshDropView.iconSize) / 2))
    }

    private func setIconScale(_ scale: CGFloat, alpha: CGFloat) {
        guard let layer = iconContainer.layer else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = newsCenteredTransform(CATransform3DMakeScale(scale, scale, 1), size: iconContainer.frame.size)
        layer.opacity = Float(alpha)
        CATransaction.commit()
    }

    func reset() {
        layer?.removeAllAnimations()
        iconContainer.layer?.removeAllAnimations()
        ringLayer.removeAllAnimations()
        trackLayer.removeAllAnimations()
        ringLayer.lineWidth = NewsRefreshDropView.ringLineWidth
        ringLayer.opacity = 1
        trackLayer.opacity = 1
        ringLayer.strokeEnd = 0
        layer?.opacity = 1
        layer?.transform = CATransform3DIdentity
        isHidden = true
        isPopping = nil
        player.set(nil)
    }

    func updateLayout(center x: CGFloat, top: CGFloat) {
        setDiameter(NewsRefreshDropView.size, center: x, top: top)
    }

    func showPull(_ presentation: NewsRefreshPresentation) {
        isHidden = false
        setIcon(popping: false)
        setIconScale(1, alpha: 1)
        setRing(progress: presentation.progress)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = newsCenteredTransform(CATransform3DMakeScale(presentation.scale, presentation.scale, 1), size: frame.size)
        layer?.opacity = Float(presentation.opacity)
        CATransaction.commit()
    }

    func beginLoading() {
        isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = CATransform3DIdentity
        layer?.opacity = 1
        CATransaction.commit()
        setIconScale(1, alpha: 1)
        setRing(progress: 1)
        setIcon(popping: true)
        burstRing()
        guard let layer = layer, let iconLayer = iconContainer.layer else {
            return
        }
        let now = CACurrentMediaTime()
        let pop = CAKeyframeAnimation(keyPath: "transform")
        pop.values = [NSValue(caTransform3D: CATransform3DIdentity), NSValue(caTransform3D: newsCenteredTransform(CATransform3DMakeScale(1.06, 1.06, 1), size: frame.size)), NSValue(caTransform3D: CATransform3DIdentity)]
        pop.keyTimes = [0, 0.57, 1]
        pop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        pop.duration = 0.35
        layer.add(pop, forKey: "pop")

        let bob = CABasicAnimation(keyPath: "position.y")
        bob.fromValue = -1.5
        bob.toValue = 1.5
        bob.isAdditive = true
        bob.duration = 0.8
        bob.autoreverses = true
        bob.repeatCount = .infinity
        bob.beginTime = now + 0.2
        bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(bob, forKey: "bob")

        let size = iconContainer.frame.size
        let angle: CGFloat = 4 * .pi / 180
        let wobble = CABasicAnimation(keyPath: "transform")
        wobble.fromValue = NSValue(caTransform3D: newsCenteredTransform(CATransform3DMakeRotation(-angle, 0, 0, 1), size: size))
        wobble.toValue = NSValue(caTransform3D: newsCenteredTransform(CATransform3DMakeRotation(angle, 0, 0, 1), size: size))
        wobble.duration = 0.75
        wobble.autoreverses = true
        wobble.repeatCount = .infinity
        wobble.beginTime = now + 0.3
        wobble.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        iconLayer.add(wobble, forKey: "wobble")
    }

    func finish(completion: @escaping () -> Void) {
        guard let layer = layer else {
            completion()
            return
        }
        layer.removeAnimation(forKey: "bob")
        iconContainer.layer?.removeAnimation(forKey: "wobble")
        let group = CAAnimationGroup()
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? layer.transform)
        let target = newsCenteredTransform(CATransform3DMakeScale(0.9, 0.9, 1), size: frame.size)
        scale.toValue = NSValue(caTransform3D: target)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = 0
        group.animations = [scale, fade]
        group.duration = 0.2
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.completion = { _ in completion() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        layer.opacity = 0
        CATransaction.commit()
        layer.add(group, forKey: "finish")
    }
}

final class NewsPullToRefresh {
    enum Phase {
        case idle
        case loading
        case finishing
    }

    static let threshold: CGFloat = NewsRefreshPresentation.activationDistance
    private static let armTolerance: CGFloat = 8
    private static let minLoading: Double = 1.2
    private static let maxLoading: Double = 8.0

    private let dropView: NewsRefreshDropView
    private(set) var phase: Phase = .idle
    private weak var list: NewsListView?
    private var isDragging: Bool = false
    private weak var armedTableView: TableView?
    private var baseInset: CGFloat = 0
    private var startedAt: CFTimeInterval = 0
    private var timer: SwiftSignalKit.Timer?
    private var observers: [NSObjectProtocol] = []

    var canPull: (TableView) -> Bool = { _ in false }
    var refresh: (TableView) -> Void = { _ in }
    var isRefreshing: (TableView) -> Bool = { _ in false }
    var impact: (TableView) -> Void = { _ in }

    init(dropView: NewsRefreshDropView) {
        self.dropView = dropView
    }

    deinit {
        timer?.invalidate()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func holds(_ tableView: TableView) -> Bool {
        return phase != .idle && list?.tableView === tableView
    }

    func attach(_ list: NewsListView, baseInset: CGFloat) {
        self.baseInset = baseInset
        let tableView = list.tableView
        tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self, weak list] _ in
            if let self = self, let list = list {
                self.scrolled(list)
            }
        }))
        observers.append(NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: tableView, queue: nil, using: { [weak self, weak tableView] _ in
            guard let self = self, let tableView = tableView else {
                return
            }
            self.isDragging = true
            self.armedTableView = self.offsetBelowTop(tableView) <= NewsPullToRefresh.armTolerance ? tableView : nil
        }))
        observers.append(NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: tableView, queue: nil, using: { [weak self] _ in
            self?.isDragging = false
        }))
    }

    private func offsetBelowTop(_ tableView: TableView) -> CGFloat {
        return tableView.liveDocumentOffset.y + baseInset
    }

    private func gap(_ tableView: TableView) -> CGFloat {
        return max(0, -offsetBelowTop(tableView))
    }

    private func scrolled(_ list: NewsListView) {
        let tableView = list.tableView
        let gap = self.gap(tableView)
        if phase != .idle {
            return
        }
        if armedTableView === tableView, offsetBelowTop(tableView) > NewsPullToRefresh.armTolerance {
            armedTableView = nil
        }
        guard gap > 0.5, armedTableView === tableView, canPull(tableView) else {
            if self.list === list {
                dropView.reset()
                list.setRefreshOverlay(nil)
                self.list = nil
            }
            return
        }
        if self.list !== list {
            self.list?.setRefreshOverlay(nil)
            dropView.reset()
            self.list = list
            list.setRefreshOverlay(dropView)
        }
        dropView.showPull(NewsRefreshPresentation(gap: gap))
        if gap >= NewsPullToRefresh.threshold, isDragging {
            startLoading(list)
        }
    }

    private func startLoading(_ list: NewsListView) {
        phase = .loading
        self.list = list
        armedTableView = nil
        startedAt = CACurrentMediaTime()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        dropView.beginLoading()
        refresh(list.tableView)
        let timer = SwiftSignalKit.Timer(timeout: 0.05, repeat: true, completion: { [weak self] in
            self?.checkLoading()
        }, queue: Queue.mainQueue())
        self.timer = timer
        timer.start()
    }

    private func checkLoading() {
        guard phase == .loading, let list = list else {
            timer?.invalidate()
            timer = nil
            return
        }
        let elapsed = CACurrentMediaTime() - startedAt
        if (elapsed >= NewsPullToRefresh.minLoading && !isRefreshing(list.tableView)) || elapsed >= NewsPullToRefresh.maxLoading {
            timer?.invalidate()
            timer = nil
            finish(list)
        }
    }

    private func finish(_ list: NewsListView) {
        phase = .finishing
        dropView.finish(completion: { [weak self, weak list] in
            guard let self = self, let list = list else {
                return
            }
            self.land(list)
        })
    }

    private func land(_ list: NewsListView) {
        phase = .idle
        self.list = nil
        dropView.reset()
        list.setRefreshOverlay(nil)
        impact(list.tableView)
    }
}
