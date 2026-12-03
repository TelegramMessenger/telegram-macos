import AppKit
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import ChatUI
import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI

enum ChatHeaderScene {
    static let width: CGFloat = 560

    static let navigationParts = ["bar-status", "bar-done", "report", "translate", "pendingrequests", "promo", "groupcall", "pinned", "botad", "stack"]
    private static let navigationWindowSize = NSMakeSize(width + 40, 480)

    static let peer = ChatHistoryLoomBench.user(7_770_190, "Anna", "Header")
    private static var peerView: PeerView?

    static func prepare() {
        let environment = ProcessInfo.processInfo.environment
        let prewarm = Set((environment["LAB_PREWARM"] ?? "app").split(separator: ",").map(String.init))
        if prewarm.contains("generic") {
            warmEngine()
        }
        LabAccount.seed([peer])
        LabAccount.open()
        LabChatHooks.install()
        _ = (LabAccount.account.viewTracker.peerView(peer.id) |> take(1) |> deliverOnMainQueue).start(next: { view in
            peerView = view
        })
        _ = Measure.spin(until: { peerView != nil }, timeout: 10)
        if environment["SCREENLAB_LEAKS"] != nil {
            leaks()
        }
        if environment["SCREENLAB_FLOWS"] != nil {
            flows()
        }
    }

    private static func warmEngine() {
        let compile = LoomCompilation.compile
        LoomCompilation.compile = { source, prelude, libraries, trust in
            (try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: trust), [:])
        }
        defer { LoomCompilation.compile = compile }
        let window = NSWindow(contentRect: NSMakeRect(-12000, 0, 400, 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        autoreleasepool {
            guard let controller = LoomScreens.make(.source("Text(\"Warm\")"), environment: LabLoom.environment, account: nil) as? LoomScreenController else { return }
            controller.loadViewIfNeeded(NSMakeRect(0, 0, 400, 300))
            window.contentView = controller.view
            window.orderFrontRegardless()
            controller.loomView?.updateNow()
            CATransaction.flush()
            window.contentView = nil
        }
        window.close()
    }

    private static func flows() {
        let checks = ChatHeaderLoomBench.flows(context: LabAccount.context!, environment: LabLoom.environment, width: width)
        var failed = 0
        for (name, pass) in checks {
            print("flow \(name): \(pass ? "ok" : "FAIL")")
            if !pass { failed += 1 }
        }
        print(failed == 0 ? "flows ok" : "flows failed: \(failed)")
        exit(failed == 0 ? 0 : 2)
    }

    final class Host: ViewController {
        let bench: ChatHeaderLoomBench

        init(_ bench: ChatHeaderLoomBench) {
            self.bench = bench
            super.init()
            bar = NavigationBarStyle(height: 0)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            bench.view.setFrameOrigin(NSMakePoint(20, 20))
            view.addSubview(bench.view)
            readyOnce()
        }
    }

    private static func make(_ part: String) -> ChatHeaderLoomBench {
        guard let bench = ChatHeaderLoomBench(context: LabAccount.context!, environment: LabLoom.environment, part: part, loom: true, width: width, peerView: peerView) else {
            fatalError("chat header part \(part) did not open")
        }
        return bench
    }

    private static func navigationSide(_ part: String) -> ScreenSide {
        let bench = make(part)
        let host = Host(bench)
        let side = ScreenSide(controller: host, content: host, update: { bench.update() }, applied: { bench.applied }, ready: { bench.applied })
        side.usesNavigation = true
        side.navigationFactory = { NavigationBackendScreenScene.makeNavigation(in: $0) }
        return side
    }

    private final class NavigationCheckWindow: Window {
        override var isKeyWindow: Bool { true }

        override var mouseLocationOutsideOfEventStream: NSPoint {
            NSPoint(x: frame.width - 80, y: 200)
        }

        func swipe(_ delta: Int32, phase: Int64) -> Bool {
            let direction = System.isScrollInverted ? delta : -delta
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: direction, wheel3: 0) else { return false }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            guard let scroll = NSEvent(cgEvent: event) else { return false }
            sendEvent(scroll)
            return true
        }
    }

    static func checkNavigation(part: String?) -> Bool {
        let parts = part.map { [$0] } ?? navigationParts
        guard parts.allSatisfy(navigationParts.contains) else { return false }
        Bootstrap.install()
        prepare()
        var passed = true
        for part in parts {
            let frame = NSRect(origin: NSPoint(x: 20, y: 20), size: navigationWindowSize)
            let window = NavigationCheckWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = View(frame: NSRect(origin: .zero, size: navigationWindowSize))
            window.orderFrontRegardless()
            let side = navigationSide(part)
            defer {
                PerfSide.close(side)
                window.close()
            }
            let ok: Bool
            if PerfSide.show(side, in: window), let stack = side.navigation,
               let host = side.content as? Host, Measure.spin(until: side.ready) {
                let panel = host.bench.view
                let originalFrame = panel.frame
                let next = ViewController()
                next.readyOnce()
                stack.push(next)
                let initialStack = host.bench.stackKeys
                if part == "stack" { host.bench.setStack(primary: "report", accessories: true, animated: true) }
                let pushed = Measure.spin(until: { stack.controller === next && !stack.isLocked })
                Measure.pump(0.1)
                let restingX = next.view.convert(.zero, to: nil).x
                let started = window.swipe(4, phase: 1) && window.swipe(4, phase: 2) &&
                    window.swipe(24, phase: 2) && window.inLiveSwiping && panel.window === window &&
                    next.view.convert(.zero, to: nil).x > restingX
                let reportStack = host.bench.stackKeys
                if part == "stack" {
                    host.bench.setStack(primary: "pendingrequests", accessories: true, animated: true)
                } else {
                    side.update()
                }
                let updated = Measure.spin(until: side.applied)
                window.abortSwiping()
                let cancelled = stack.controller === next && !stack.isLocked && !window.inLiveSwiping &&
                    panel.window == nil && abs(next.view.convert(.zero, to: nil).x - restingX) < 0.5
                let committed = window.swipe(4, phase: 1) && window.swipe(4, phase: 2) &&
                    window.swipe(120, phase: 2) && window.swipe(120, phase: 2) &&
                    window.inLiveSwiping && window.swipe(0, phase: 4)
                let restored = committed && Measure.spin(until: { stack.controller === host && !stack.isLocked })
                let requestsStack = host.bench.stackKeys
                if part == "stack" {
                    host.bench.setStack(primary: "promo", accessories: false, animated: true)
                }
                let promoStack = host.bench.stackKeys
                if part == "stack" {
                    host.bench.setStack(primary: "", accessories: false, animated: true)
                }
                let stackChanged = part != "stack" || (
                    initialStack.count == 4 && reportStack.count == 4 && requestsStack.count == 4 &&
                    initialStack[0] == reportStack[0] && initialStack[0] == requestsStack[0] &&
                    Set([initialStack[1], reportStack[1], requestsStack[1]]).count == 3 &&
                    Array(initialStack.suffix(2)) == Array(reportStack.suffix(2)) &&
                    Array(initialStack.suffix(2)) == Array(requestsStack.suffix(2)) &&
                    promoStack.count == 1 && host.bench.stackKeys.isEmpty
                )
                let parity = updated && pushed && started && cancelled && committed && restored && panel.window === window &&
                    panel.frame.origin == originalFrame.origin && stack.stackCount == 2 && stackChanged
                if !parity {
                    print("navigation panel \(part): push \(pushed), swipe \(started), update \(updated), cancel \(cancelled), commit \(committed), restore \(restored)")
                }
                ok = parity && checkNavigationRelease(part, in: stack, returningTo: host)
            } else {
                ok = false
            }
            print("navigation panel \(part): \(ok ? "ok" : "FAIL")")
            passed = passed && ok
        }
        return passed
    }

    private static func checkNavigationRelease(_ part: String, in stack: NavigationViewController, returningTo root: Host) -> Bool {
        var probes: [(String, () -> Bool)] = []
        for _ in 0..<50 {
            let returned = autoreleasepool {
                let page = Host(make(part))
                probes.append(("controller", { [weak page] in page != nil }))
                stack.push(page, false)
                guard stack.controller === page else { return false }
                probes.append(contentsOf: page.bench.probes())
                stack.back(animated: false)
                return stack.controller === root
            }
            guard returned else { return false }
        }
        let released = Measure.spin(until: { !probes.contains(where: { $0.1() }) })
        if !released {
            let names = Set(probes.filter { $0.1() }.map { $0.0 })
            print("navigation panel \(part) retained \(names.sorted().joined(separator: ", "))")
        }
        return released
    }

    private static func leaks() {
        var report = ""
        var leaked = 0
        let control = ProcessInfo.processInfo.environment["SCREENLAB_LEAKS_CONTROL"] != nil
        var kept: [ChatHeaderLoomBench] = []
        for part in ChatHeaderLoomBench.parts {
            var probes: [(String, () -> Bool)] = []
            for iteration in 0 ..< 10 {
                autoreleasepool {
                    let window = NSWindow(contentRect: NSRect(x: -14000, y: 0, width: width + 40, height: 140), styleMask: [.borderless], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    let bench = make(part)
                    window.contentView = NSView(frame: window.contentLayoutRect)
                    window.contentView?.addSubview(bench.view)
                    window.orderFrontRegardless()
                    CATransaction.flush()
                    Measure.pump(0.2)
                    bench.update()
                    Measure.pump(0.3)
                    bench.update()
                    Measure.pump(0.3)
                    probes.append(contentsOf: bench.probes())
                    if control, iteration == 0 {
                        kept.append(bench)
                    }
                    bench.view.removeFromSuperview()
                    window.contentView = nil
                    window.orderOut(nil)
                    window.close()
                }
                Measure.pump(0.1)
            }
            Measure.pump(0.6)
            let alive = probes.filter { $0.1() }.map { $0.0 }
            leaked += alive.count
            let names = Dictionary(grouping: alive, by: { $0 }).map { "\($0.key) x\($0.value.count)" }.sorted()
            report += "\(part): \(alive.isEmpty ? "freed (\(probes.count) objects)" : "LEAKED " + names.joined(separator: ", "))\n"
        }
        report += leaked == 0 ? "no leaks\n" : "leaks: \(leaked)\n"
        if control { report += "control: kept \(kept.count) benches alive on purpose\n" }
        print(report, terminator: "")
        exit(leaked == 0 ? 0 : 2)
    }
}
