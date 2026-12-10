import AppKit
import QuartzCore
import NewsUI
import InputDataUI
import LoomCore
import LoomCompiler
import LoomTelegram
import LoomBenchKit
@_spi(LoomBench) import LoomUI

enum NewsEdgeBench {
    static func installDocuments(from folder: String) -> Bool {
        let source = URL(fileURLWithPath: folder).standardizedFileURL
        LoomHostProfile.current = .telegram
        let prelude = LoomPrelude.telegram
        let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let identity = LoomScreenBuild.identity(tool: tool, prelude: prelude)
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("screen-lab-news-edge")
            .appendingPathComponent(LoomScreenBuild.digest(source.path))
        let output = base.appendingPathComponent("Loom")
        let result = LoomScreenBuild.buildFolder(
            source: source,
            output: output,
            cache: base.appendingPathComponent(".cache"),
            identity: identity,
            prelude: { try LoomCompiler.PreparedPrelude(prelude) },
            libraries: { LoomTelegramLibraries.registry() },
            log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        )
        guard result.ok else { return false }
        LoomDownloadedScreens.provider = { id in
            try? Data(contentsOf: output.appendingPathComponent(id + ".loomb"))
        }
        return true
    }

    final class GPUSampler {
        private let lock = NSLock()
        private var running = true
        private var samples: [Double] = []
        private let group = DispatchGroup()

        init() {
            group.enter()
            DispatchQueue.global().async { [self] in
                while isRunning {
                    let value = LiveBench.gpuUtilization()
                    lock.lock()
                    samples.append(value)
                    lock.unlock()
                    usleep(100_000)
                }
                group.leave()
            }
        }

        private var isRunning: Bool {
            lock.lock()
            defer { lock.unlock() }
            return running
        }

        func stop() -> Double {
            lock.lock()
            running = false
            lock.unlock()
            group.wait()
            return samples.isEmpty ? 0 : samples.reduce(0, +) / Double(samples.count)
        }
    }

    struct Sample {
        let commits: UInt32?
        let main: Double
        let process: Double
        let windowServer: Double
        let started: CFTimeInterval
        let gpu: GPUSampler

        static func open(_ clock: NewsGateClock) -> Sample {
            clock.reset()
            return Sample(commits: CACommitCounter.read(), main: Measure.mainCPU(), process: Measure.processCPU(), windowServer: LiveBench.windowServerCPU(), started: CACurrentMediaTime(), gpu: GPUSampler())
        }

        func close(_ name: String, clock: NewsGateClock, period: Double) -> NewsGateStep {
            let wall = CACurrentMediaTime() - started
            let gpuMean = gpu.stop()
            let commitCount = CACommitCounter.commits(since: commits)
            let windowServerMs = LiveBench.windowServerCPU() - windowServer
            let processMs = Measure.processCPU() - process
            let mainMs = Measure.mainCPU() - main - clock.probe * 1000
            let frames = Double(max(1, clock.intervals.count))
            var step = NewsGateStep(name: name)
            step.set("seconds", wall)
            step.set("frames", Double(clock.intervals.count))
            step.set("fps", Double(clock.intervals.count) / max(wall, 0.001))
            step.set("hitches", Double(clock.intervals.filter { $0 > period * 1.5 }.count))
            step.set("framesOver20", Double(clock.intervals.filter { $0 > 20 }.count))
            step.set("worstFrameMs", clock.intervals.max() ?? 0)
            step.set("caCommits", Double(commitCount ?? -1))
            step.set("commitsPerFrame", Double(commitCount ?? 0) / frames)
            step.set("mainUsPerFrame", max(0, mainMs) / frames * 1000)
            step.set("processUsPerFrame", processMs / frames * 1000)
            step.set("windowServerMsPerS", windowServerMs / max(wall, 0.001))
            step.set("windowServerUsPerFrame", windowServerMs / frames * 1000)
            step.set("gpuUtilPct", gpuMean)
            step.set("gpuUsPerFrame", gpuMean / 100 * period * 1000)
            step.set("busyOver8", Double(clock.iterations.filter { $0 > 8 }.count))
            step.set("worstBusyMs", clock.iterations.max() ?? 0)
            return step
        }
    }

    static func steady(_ name: String, view: LoomView, scroll: Element, clock: NewsGateClock, speed: Double, seconds: Double, period: Double) -> NewsGateStep {
        let low = 200.0
        let high = max(low + 100, Double(scroll.maxScrollOffset) - 200)
        var position = low
        var direction = 1.0
        var last: CFTimeInterval = 0
        view.scroll(scroll, toOffset: CGFloat(position), animated: false)
        NewsGateScene.spin(0.6)
        let sample = Sample.open(clock)
        clock.onFrame = { now in
            if last > 0 {
                position += direction * speed * (now - last)
                if position > high {
                    position = high
                    direction = -1
                } else if position < low {
                    position = low
                    direction = 1
                }
            }
            last = now
            view.scroll(scroll, toOffset: CGFloat(position), animated: false)
        }
        NewsGateScene.spin(seconds)
        clock.onFrame = nil
        var step = sample.close(name, clock: clock, period: period)
        step.set("speedPxPerS", speed)
        return step
    }

    static func shot(_ window: NSWindow, out: String, name: String) {
        guard let image = Shot.captureOnScreen(window) else { return }
        let url = URL(fileURLWithPath: out).appendingPathComponent(name + ".png")
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        print("news-edge shot \(url.path)")
    }

    static func run(loom: String?, label: String, out: String?, seconds: Double, speeds: [Double]) -> Bool {
        Bootstrap.install()
        LabImageDecoder.install()
        ChatHistoryScene.prepare()
        _ = NewsGateContent.installed
        if let loom, !installDocuments(from: loom) {
            print("news-edge: \(loom) did not compile")
            return false
        }
        guard let context = LabAccount.context else { return false }
        LoomView.framesIgnoreOcclusion = true
        let window = PerfSide.window(NSSize(width: NewsGateScene.sidebarWidth + NewsGateScene.readerWidth, height: NewsGateScene.height), index: 0)
        if let screen = NSScreen.main {
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20))
        }
        window.orderFrontRegardless()
        guard let root = window.contentView else { return false }
        let clock = NewsGateClock()
        clock.start(root)
        defer {
            clock.stop()
            window.close()
        }
        let refresh = Double(window.screen?.loomMaximumFramesPerSecondValue ?? 60)
        let period = 1000 / max(1, refresh)
        guard NewsGateFixture.store(context: context, total: 480, forYouCount: 400) != nil else { return false }
        let host = NewsGateScene.NewsHost(context: context)
        host.attach(to: root)
        guard Measure.spin(until: { host.hasContent }, timeout: 8) else {
            print("news-edge: no content")
            return false
        }
        NewsGateScene.spin(1.0)
        guard let reader = host.bench.loomView(.reader), let id = host.bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else {
            print("news-edge: no reader scroll")
            return false
        }
        print(String(format: "news-edge %@ refresh %.0f Hz layers %d", label, refresh, Measure.layers(reader.layer)))
        if let out {
            try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            reader.scroll(scroll, toOffset: 0, animated: false)
            NewsGateScene.spin(0.8)
            shot(window, out: out, name: "\(label)-top")
            reader.scroll(scroll, toOffset: 1400, animated: false)
            NewsGateScene.spin(0.8)
            shot(window, out: out, name: "\(label)-mid")
        }
        var steps: [NewsGateStep] = []
        func report(_ step: NewsGateStep) {
            print(step.line)
            fflush(stdout)
            steps.append(step)
        }
        let before = NewsGateFootprint.megabytes()
        for speed in speeds {
            report(steady("edge.steady\(Int(speed))", view: reader, scroll: scroll, clock: clock, speed: speed, seconds: seconds, period: period))
        }
        reader.scroll(scroll, toOffset: 0, animated: false)
        NewsGateScene.spin(0.6)
        let flingSample = Sample.open(clock)
        let bench = host.bench
        let fling = NewsGateScene.fling(NewsGateScene.FlingTarget(name: "edge.fling6000", view: reader, scroll: scroll, direction: -1, placeholders: {
            bench.placeholders(.reader).map { ($0.index, $0.top, $0.bottom) }
        }, pageArrival: {}), clock: clock, peak: 6000)
        var flingStep = flingSample.close("edge.fling6000", clock: clock, period: period)
        for (key, value) in fling.values where key == "rowsPassed" || key == "placeholderFrames" {
            flingStep.set(key, value)
        }
        report(flingStep)
        NewsGateScene.spin(0.5)
        let after = NewsGateFootprint.megabytes()
        print(String(format: "news-edge %@ footprintMB before %.1f after %.1f", label, before, after))
        return true
    }
}
