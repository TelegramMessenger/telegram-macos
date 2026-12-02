import AppKit
import ChatUI
@_spi(LoomBench) import LoomUI

enum ChatPaginationGlide {
    private static let interval = 1.0 / 60
    private static let rate = 4.42
    private static let velocity = 15_650.0
    private static let key = "loom.scroll.glide"

    private final class ReferenceDocument: NSView {
        override var isFlipped: Bool { true }
    }

    private static func offset(_ layer: CALayer, at time: Double) -> CGFloat {
        var position = layer.position.y
        if let animation = layer.animation(forKey: key) as? CAKeyframeAnimation,
           let times = animation.keyTimes, let values = animation.values as? [NSValue], !times.isEmpty {
            let t = (layer.convertTime(time, from: nil) - animation.beginTime) / animation.duration
            let upper = times.firstIndex(where: { $0.doubleValue >= t }) ?? times.count - 1
            let lower = max(0, upper - 1)
            let span = times[upper].doubleValue - times[lower].doubleValue
            let f = span > 0 ? min(1, max(0, (t - times[lower].doubleValue) / span)) : 0
            position += values[lower].pointValue.y + f * (values[upper].pointValue.y - values[lower].pointValue.y)
        }
        return -position
    }

    static func run(_ pagination: ChatHistoryLoomBench.Pagination) -> Bool {
        Bootstrap.install()
        ChatHistoryScene.prepare()
        ChatBubbleCorpus.applyTheme(dark: false, wallpaper: "gradient", bubbled: true)
        let size = NSSize(width: 600, height: 812)
        let window = PerfSide.window(size, index: 0)
        defer { window.close() }
        LoomView.framesIgnoreOcclusion = true
        if let screen = NSScreen.main { window.setFrameOrigin(screen.visibleFrame.origin) }
        window.orderFrontRegardless()
        guard let context = LabAccount.context,
              let bench = ChatHistoryLoomBench(context: context, environment: LabLoom.environment, mode: .host,
                  peer: ChatHistoryScene.peer, other: ChatHistoryScene.other, count: 360, size: size, pagination: pagination),
              let view = bench.paginationView, let root = window.contentView else { return false }
        root.addSubview(bench.view)
        Measure.pump(0.2)
        guard let scroll = view.firstScroll(), let content = view.scrollContentLayers(of: scroll).first else { return false }

        let native = NSScrollView(frame: CGRect(x: 0, y: 0, width: 12, height: size.height))
        native.verticalScrollElasticity = .none
        view.scrollElasticity = .none
        let reference = ReferenceDocument(frame: CGRect(x: 0, y: 0, width: 12, height: scroll.contentSize.height))
        native.documentView = reference
        root.addSubview(native, positioned: .below, relativeTo: bench.view)

        let initial: CGFloat = pagination == .edge ? 2330 : 5209.5
        view.scroll(scroll, toOffset: initial, animated: false)
        native.contentView.scroll(to: CGPoint(x: 0, y: initial))
        Measure.pump(0.1)
        guard let landmarkKey = view.scrollPosition(of: scroll)?.key else { return false }
        func landmarkTop() -> CGFloat? {
            for list in view.runtime.lazyForEaches {
                if let index = view.runtime.lazyIndex(of: landmarkKey, in: list), list.rowOffsets.indices.contains(index) {
                    return list.rowOffsets[index] + (list.layoutParent?.frame.minY ?? 0)
                }
            }
            return nil
        }
        guard let initialLandmark = landmarkTop() else { return false }
        let start = CACurrentMediaTime()
        var clock = start
        view.setGlideReplayClock { clock }
        defer { view.setGlideReplayClock(nil) }
        var lastDistance = 0
        var shift: CGFloat = 0
        var previous = -content.position.y
        var previousReference = native.contentView.bounds.minY
        var maxStepError: CGFloat = 0
        var maxJoin: CGFloat = 0
        var backward = 0
        var empty = 0
        var changes: [Int] = []
        var wasActive = false
        var edgeReached = false
        var wheelGap: CGFloat = 0

        func send(_ kind: LabWheel.Kind, _ dy: Int32, _ target: Bool) {
            guard let event = LabWheel.event(kind, dy: dy, at: clock) else { return }
            if target { view.scrollWheel(with: event, scrolling: scroll) } else { native.scrollWheel(with: event) }
        }
        func merge(_ action: () -> Bool) -> Bool {
            let before = scroll.contentSize.height
            let y = native.contentView.bounds.minY
            guard action(), let landmark = landmarkTop() else { return false }
            let next = landmark - initialLandmark
            reference.frame.size.height = scroll.contentSize.height
            native.contentView.scroll(to: CGPoint(x: 0, y: y + next - shift))
            changes.append(Int((scroll.contentSize.height - before).rounded()))
            shift = next
            return true
        }
        send(.began, 0, true)
        send(.ended, 0, true)
        for i in 1...240 {
            clock = start + Double(i - 1) * interval
            let wait = clock - CACurrentMediaTime()
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer {
                CATransaction.commit()
                CATransaction.flush()
            }
            if i == 3 && pagination == .handoff || i == 18 && [.insert, .settle, .trim].contains(pagination)
                || i == 27 && pagination == .edge {
                guard merge(bench.applyOlderPage) else { return false }
            }
            if i == 20 && pagination == .settle {
                guard merge(bench.settleOlderPage) else { return false }
            }
            if i == 31 && pagination == .trim {
                guard merge(bench.trimNewerPage) else { return false }
            }

            let distance = Int((velocity / rate * (1 - exp(-rate * Double(i) * interval))).rounded())
            let dy = Int32(distance - lastDistance)
            lastDistance = distance
            if i <= 144 {
                send(i == 1 ? .momentumBegan : .momentumChanged, dy, true)
                if dy != 0 { send(.phaseless, dy, false) }
            } else if i == 145 {
                send(.momentumEnded, 0, true)
            }
            if i == 3 {
                let lastShown = -(content.presentation()?.position.y ?? content.position.y)
                wheelGap = lastShown + shift - scroll.scrollOffset.y
                print(String(format: "handoff model=%.1f presentation=%.1f shift=%.1f", scroll.scrollOffset.y, lastShown, shift))
            }
            let active = content.animation(forKey: key) != nil
            let stalled = pagination == .edge && active && (5...16).contains(i)
            if !stalled { view.stepGlideReplay(interval) }
            let nowActive = content.animation(forKey: key) != nil
            if !wasActive, nowActive {
                maxJoin = max(maxJoin, abs(offset(content, at: clock) - shift - previous))
            }
            wasActive = nowActive
            let shown = offset(content, at: clock + interval)
            let y = shown - shift
            let expected = native.contentView.bounds.minY - shift
            let step = previous - y
            let referenceStep = previousReference - expected
            if ProcessInfo.processInfo.environment["SCREENLAB_GLIDE_STEPS"] != nil {
                print(String(format: "frame %d %.2f ref %.2f step %.2f expected %.2f shift %.1f active %d", i, y, expected, step, referenceStep, shift, nowActive ? 1 : 0))
            }
            maxStepError = max(maxStepError, abs(step - referenceStep))
            if step < -0.01 { backward += 1 }
            if !bench.paginationHasRows(at: shown) { empty += 1 }
            if pagination == .edge, i < 27, shown <= 0.5 { edgeReached = true }
            previous = y
            previousReference = expected
        }
        let error = previous - previousReference
        print(String(format: "chat-pagination-glide %@ glide=%d issues=%d join=%.2f maxStepError=%.2f backward=%d empty=%d final=%+.2f",
                     pagination.rawValue, 1, view.glideIssues, maxJoin, maxStepError, backward, empty, error)
              + " heightChanges=\(changes) edgeReached=\(edgeReached)")
        return abs(wheelGap - 217) <= 1 && maxJoin <= 2 && maxStepError <= 2 && backward == 0 && empty == 0 && abs(error) <= 1
            && view.glideIssues > 0
            && (pagination != .trim || changes == [-7660, -9673])
            && (pagination != .edge || edgeReached)
    }
}
