import AppKit
import Darwin
import TGUIKit
import LoomCore
import LoomUI
import TelegramTheme
import LoomBenchKit

struct ChartDragTarget {
    private let view: NSView
    private let frame: CGRect

    init?(side: ScreenSide) {
        if let loom = Actions.loomView(side.content.view), let preview = Self.preview(in: loom) {
            view = loom
            frame = loom.rect(of: preview)
        } else {
            return nil
        }
        guard frame.width > 32, frame.height > 0, view.window != nil else { return nil }
    }

    private static func preview(in loom: LoomView) -> Element? {
        var result: Element?
        loom.runtime.root.forEachDescendant { element in
            if result == nil, element.kind == .chartPreview, element.renderObject != nil {
                result = element
            }
        }
        return result
    }

    func send(_ type: NSEvent.EventType, fraction: Double) {
        guard let window = view.window else { return }
        let point = CGPoint(x: frame.minX + 16 + CGFloat(fraction) * (frame.width - 32), y: frame.midY)
        guard let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: break
        }
    }
}

@available(macOS 14.0, *)
final class ChartDragBench: NSObject {
    private let target: ChartDragTarget
    private let seconds: Double
    private var start: CFTimeInterval?
    private var stamps: [Double] = []
    private var frameTimes: [Double] = []
    private var peakKB = 0.0
    private var fraction = 1.0
    private var done = false

    private init(target: ChartDragTarget, seconds: Double) {
        self.target = target
        self.seconds = seconds
    }

    private static func processInstructions() -> UInt64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? info.ri_instructions : 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let start else {
            self.start = link.timestamp
            return
        }
        let elapsed = link.timestamp - start
        fraction = 0.7 + 0.3 * cos(elapsed * 2 * .pi)
        let before = CACurrentMediaTime()
        target.send(.leftMouseDragged, fraction: fraction)
        CATransaction.flush()
        frameTimes.append((CACurrentMediaTime() - before) * 1_000)
        stamps.append(link.timestamp)
        peakKB = max(peakKB, Measure.footprintKB())
        done = elapsed >= seconds
    }

    static func run(variant: String, side name: String, seconds: Double) -> Bool {
        guard name == "loom" else {
            print("chart-drag: legacy InputDataController side was removed")
            return false
        }
        Bootstrap.install()
        guard let screen = NSScreen.main else {
            print("chart-drag: no display is available")
            return false
        }
        guard screen.loomMaximumFramesPerSecondValue >= 120 else {
            print("chart-drag: 120 Hz display required; maximum is \(screen.loomMaximumFramesPerSecondValue) Hz")
            return false
        }
        _ = LabLoom.environment
        StatsChartsScene.prepare()
        let window = PerfSide.window(CGSize(width: 600, height: 560), index: 0)
        let visibleFrame = screen.visibleFrame
        window.setFrameOrigin(CGPoint(x: visibleFrame.midX - 300, y: visibleFrame.midY - 280))
        window.makeKeyAndOrderFront(nil)
        Measure.pump(0.3)
        let baselineKB = Measure.footprintKB()
        let side = StatsChartsScene.loom(variant)
        guard PerfSide.show(side, in: window), Measure.spin(until: side.ready) else { return false }
        Measure.pump(1)
        guard let target = ChartDragTarget(side: side), let content = window.contentView else { return false }

        let bench = ChartDragBench(target: target, seconds: seconds)
        let link = content.displayLink(target: bench, selector: #selector(ChartDragBench.tick(_:)))
        let fps: Float = 120
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        let initialKB = Measure.footprintKB()
        let processStart = processInstructions()
        let instructions = Measure.counters().instructions
        target.send(.leftMouseDown, fraction: 1)
        link.add(to: .main, forMode: .common)
        let completed = Measure.spin(until: { bench.done }, timeout: seconds + 6)
        link.invalidate()
        target.send(.leftMouseUp, fraction: bench.fraction)
        CATransaction.flush()

        let usedInstructions = Measure.counters().instructions - instructions
        let processEnd = processInstructions()
        let times = bench.frameTimes.sorted()
        guard completed, let maximum = times.last else { return false }
        guard usedInstructions > 0, processStart > 0, processEnd > processStart, baselineKB > 0, initialKB > 0 else {
            print("chart-drag: instruction or memory counters are unavailable")
            return false
        }
        let gaps = zip(bench.stamps, bench.stamps.dropFirst()).map { ($1 - $0) * 1000 }.sorted()
        guard let maximumGap = gaps.last else { return false }
        let frameBudget = 1000.0 / Double(fps)
        let medianGap = gaps[gaps.count / 2]
        let missed = gaps.reduce(0) { $0 + max(0, Int(($1 / frameBudget).rounded()) - 1) }
        let peakKB = max(initialKB, bench.peakKB)
        let processPerFrame = Double(processEnd - processStart) / Double(times.count) / 1_000_000
        print(String(format: "chart-drag %@ %@: %d frames, %d missed, %.3f M main-thread instructions total, %.4f M/frame, %.4f M process instructions/frame; handler ms p50 %.3f p95 %.3f max %.3f; display gap ms p50 %.3f p95 %.3f max %.3f; baseline %.0f KB, mounted delta %.0f KB, drag peak delta %.0f KB, peak above baseline %.0f KB",
                     variant, name, times.count, missed, usedInstructions, usedInstructions / Double(times.count),
                     processPerFrame, times[times.count / 2], times[times.count * 95 / 100], maximum, medianGap, gaps[gaps.count * 95 / 100], maximumGap,
                     baselineKB, initialKB - baselineKB, peakKB - initialKB, peakKB - baselineKB))
        guard abs(medianGap - frameBudget) < frameBudget * 0.1 else {
            print("chart-drag: display link did not sustain a 120 Hz median cadence")
            return false
        }
        return true
    }
}
