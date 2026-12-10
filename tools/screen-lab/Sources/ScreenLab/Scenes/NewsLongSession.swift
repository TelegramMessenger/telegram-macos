import AppKit
import QuartzCore
import NewsUI
import TGUIKit
@_spi(LoomBench) import LoomUI

enum NewsLongSession {
    static func memoryPass(host: NewsGateScene.NewsHost) {
        NewsGateFootprint.snapshot("long.before")
        guard let view = host.bench.loomView(.reader), let id = host.bench.scrollId(.reader), let scroll = view.scrollElement(id: id) else {
            print("news-long: no reader scroll")
            return
        }
        for pass in 0 ..< 20 {
            let maxY = max(0, scroll.contentSize.height - scroll.frame.height)
            let steps = 24
            for step in 0 ... steps {
                let fraction = CGFloat(step) / CGFloat(steps)
                let target = pass % 2 == 0 ? maxY * fraction : maxY * (1 - fraction)
                view.scroll(scroll, toOffset: target, animated: false)
                NewsGateScene.spin(0.03)
            }
        }
        NewsGateScene.spin(1)
        NewsGateFootprint.snapshot("long.after20passes")
        NewsGateScene.spin(60)
        NewsGateFootprint.snapshot("long.idle60s")
    }

    static func run(sizes: [Int]) -> Bool {
        Bootstrap.install()
        LabImageDecoder.install()
        ChatHistoryScene.prepare()
        _ = NewsGateContent.installed
        guard let context = LabAccount.context else { return false }
        LoomView.framesIgnoreOcclusion = true
        let start = max(100, (sizes.min() ?? 300))
        let total = (sizes.max() ?? 900) + 260
        guard let fixture = NewsGateFixture.store(context: context, total: total, forYouCount: start) else {
            print("news-long: fixture did not store")
            return false
        }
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
        var spare = fixture.pages.flatMap { $0 }
        let host = NewsGateScene.NewsHost(context: context)
        host.prewarm()
        NewsGateScene.spin(6)
        _ = host.bench.wake()
        host.attach(to: root)
        NewsGateScene.spin(2)
        func report(_ step: NewsGateStep) {
            print(step.line)
            fflush(stdout)
        }
        for size in sizes.sorted() {
            while host.bench.postCount(.reader) < size, spare.count > 20 {
                let page = Array(spare.prefix(40))
                spare.removeFirst(page.count)
                host.bench.appendForYou(page)
                NewsGateScene.spin(0.7)
            }
            NewsGateScene.spin(1.5)
            var settled = NewsGateStep(name: "news.long.settled@\(size)")
            settled.set("posts", Double(host.bench.postCount(.reader)))
            settled.set("homeRows", Double(host.bench.rowCount(.sidebar)))
            report(settled)
            guard spare.count >= 5 else { break }
            let fresh = Array(spare.suffix(5))
            spare.removeLast(5)
            var (prepend, _) = NewsGateScene.measure("news.long.prepend5@\(size)", clock: clock, minSeconds: 1.5, maxSeconds: 1.5, expectsFrame: false, action: {
                host.bench.prependForYou(fresh)
            }, frame: { _ in false })
            prepend.set("posts", Double(host.bench.postCount(.reader)))
            report(prepend)
            NewsGateScene.spin(0.5)
            report(NewsGateScene.measure("news.long.tab.added@\(size)", clock: clock, minSeconds: 1.0, maxSeconds: 1.0, expectsFrame: false, action: {
                _ = host.bench.selectTab(1)
            }, frame: { _ in false }).0)
            NewsGateScene.spin(0.3)
            report(NewsGateScene.measure("news.long.tab.forYou@\(size)", clock: clock, minSeconds: 1.0, maxSeconds: 1.0, expectsFrame: false, action: {
                _ = host.bench.selectTab(0)
            }, frame: { _ in false }).0)
            NewsGateScene.spin(0.3)
            if spare.count >= 5 {
                _ = host.bench.selectTab(1)
                NewsGateScene.spin(1.0)
                let hidden = Array(spare.suffix(5))
                spare.removeLast(5)
                host.bench.prependForYou(hidden)
                NewsGateScene.spin(1.5)
                report(NewsGateScene.measure("news.long.tab.forYouUpdated@\(size)", clock: clock, minSeconds: 1.0, maxSeconds: 1.0, expectsFrame: false, action: {
                    _ = host.bench.selectTab(0)
                }, frame: { _ in false }).0)
                NewsGateScene.spin(0.3)
            }
            var touches: [Double] = []
            for k in 0 ..< 6 {
                let before = host.bench.republishCount(.sidebar)
                guard host.bench.touchRow(.sidebar, quiet: k % 2 == 0) else { break }
                if Measure.spin(until: { host.bench.republishCount(.sidebar) > before }, timeout: 1) {
                    touches.append(host.bench.lastRepublishMs(.sidebar))
                }
                NewsGateScene.spin(0.05)
            }
            report(NewsGateScene.stats("news.long.sidebarRepublish@\(size)", touches))
            if ProcessInfo.processInfo.environment["NEWS_LONG_MODE"] == "1" {
                for expanded in [!host.bench.isExpanded, host.bench.isExpanded] {
                    let before = host.bench.readerModeSwitch?.at ?? 0
                    let idleBefore = host.bench.loomView(.reader)?.metrics
                    let tapped = CACurrentMediaTime()
                    var (step, _) = NewsGateScene.measure("news.long.mode.\(expanded ? "expanded" : "compact")@\(size)", clock: clock, minSeconds: 1.2, maxSeconds: 1.2, expectsFrame: false, action: {
                        host.bench.setMode(expanded: expanded)
                    }, frame: { _ in false })
                    if let stats = host.bench.readerModeSwitch, stats.at > before {
                        step.set("switchMs", stats.ms)
                        step.set("latencyMs", (stats.at - tapped) * 1000)
                        step.set("recordsMs", stats.records)
                        step.set("flushMs", stats.flush)
                        step.set("layoutMs", stats.layout)
                        step.set("renderMs", stats.render)
                        step.set("built", Double(stats.built))
                    }
                    step.set("posts", Double(host.bench.postCount(.reader)))
                    if let idleBefore, let idleAfter = host.bench.loomView(.reader)?.metrics {
                        step.set("idleMs", idleAfter.idleWork - idleBefore.idleWork)
                        step.set("idleRealizeMs", idleAfter.idleRealize - idleBefore.idleRealize)
                        step.set("idleLayoutMs", idleAfter.idleLayout - idleBefore.idleLayout)
                        step.set("idleRenderMs", idleAfter.idleRender - idleBefore.idleRender)
                        step.set("idlePassesOver4ms", Double(idleAfter.idlePassesOver4ms - idleBefore.idlePassesOver4ms))
                    }
                    report(step)
                    NewsGateScene.spin(0.5)
                }
            }
        }
        if ProcessInfo.processInfo.environment["NEWS_LONG_MEMORY"] == "1" {
            memoryPass(host: host)
        }
        if let seconds = ProcessInfo.processInfo.environment["NEWS_LONG_UPDATES"].flatMap(Double.init), seconds > 0 {
            autoreleasepool { host.detach() }
            NewsGateScene.spin((ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD_DELAY"].flatMap(Double.init) ?? 180) + 1.5)
            print("news-long unloaded before updates \(host.bench.isUnloaded)")
            _ = host.bench.wake()
            host.attach(to: root)
            NewsGateScene.spin(1.5)
            _ = host.bench.selectTab(0)
            NewsGateFootprint.snapshot("long.updates.before")
            let started = CACurrentMediaTime()
            var pushed = 0
            while CACurrentMediaTime() - started < seconds, !spare.isEmpty {
                host.bench.prependForYou([spare.removeFirst()])
                pushed += 1
                NewsGateScene.spin(2)
            }
            print("news-long updates pushed \(pushed) over \(Int(CACurrentMediaTime() - started)) s")
            NewsGateScene.spin(3)
            NewsGateFootprint.snapshot("long.updates.after")
        }
        host.detach()
        if ProcessInfo.processInfo.environment["NEWS_LONG_MEMORY"] == "1" {
            host.bench.setDormant(true)
            NewsGateScene.spin(7)
            NewsGateFootprint.snapshot("long.closed+7s")
            NewsGateScene.spin(ProcessInfo.processInfo.environment["NEWS_GATE_UNLOAD_WAIT"].flatMap(Double.init) ?? 6)
            NewsGateFootprint.snapshot("long.closed+unload")
            print("news-long unloaded \(host.bench.isUnloaded)")
        }
        print("news-long done")
        return true
    }
}
