import AppKit
import ColorPalette
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

enum NavigationHeadersScene: LabScene {
    static let name = "navheaders"
    static let summary = "TGUIKit NavigationViewController header slots (set(callHeader:), set(header:), set(additionalHeader:), show/hide, updateRealHeight) vs LoomNavigationView.setHeader (K-027)"

    static let size = NavigationScene.size
    static let pointer = NavigationScene.pointer

    enum Slot {
        case call, header, additional

        var height: CGFloat {
            switch self {
            case .call: return 47
            case .header: return 52
            case .additional: return 47
            }
        }

        var loom: LoomNavigationView.HeaderSlot {
            switch self {
            case .call: return .call
            case .header: return .header
            case .additional: return .additional
            }
        }

        func source(_ height: CGFloat) -> String {
            let h = Int(height)
            switch self {
            case .call:
                return "HStack(spacing: 8) { Rect().fill(.background).frame(width: 24, height: 24).cornerRadius(12) Text(\"Call with Alice 0:42\").foreground(.background) Spacer() }.padding(leading: 16).frame(width: \(Int(size.width)), height: \(h)).background(.green)"
            case .header:
                return "VStack(spacing: 0, alignment: .leading) { HStack(spacing: 10) { Rect().fill(.accent).frame(width: 30, height: 30).cornerRadius(6) VStack(spacing: 2, alignment: .leading) { Text(\"Now playing\").foreground(.text) Text(\"Artist - Song\").foreground(.secondary) } Spacer() Rect().fill(.red).frame(width: 18, height: 18) }.padding(leading: 14, trailing: 14).frame(height: 52) Spacer() Rect().fill(.secondary).frame(height: 1).fillWidth() }.frame(width: \(Int(size.width)), height: \(h)).background(.card)"
            case .additional:
                return "HStack(spacing: 8) { Text(\"Exporting chat history 42%\").foreground(.accent) Spacer() Rect().fill(.accent).frame(width: 60, height: 4).cornerRadius(2) }.padding(leading: 16, trailing: 16).frame(width: \(Int(size.width)), height: \(h)).background(.background)"
            }
        }
    }

    static func content(_ slot: Slot, height: CGFloat, _ env: LabEnv) -> LoomView {
        let doc = try! LabLoom.compile(slot.source(height))
        let view = LabLoom.make(doc, env: env, size: NSSize(width: size.width, height: height), state: [:])
        view.updateNow()
        return view
    }

    final class LabHeaderView: NavigationHeaderView {
        init(_ header: NavigationHeader, content: NSView, height: CGFloat) {
            super.init(header)
            frame = NSRect(x: 0, y: 0, width: size.width, height: height)
            content.frame = bounds
            content.autoresizingMask = [.width, .height]
            addSubview(content)
            ready.set(.single(true))
        }
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            subviews.first?.frame = NSRect(origin: .zero, size: newSize)
        }
        required init(frame frameRect: NSRect) { fatalError() }
        required init?(coder: NSCoder) { fatalError() }
    }

    final class Headers {
        var call: CallNavigationHeader?
        var header: NavigationHeader?
        var additional: NavigationHeader?
    }

    static var headersKey = 0

    static func headers(_ nav: NavigationViewController) -> Headers {
        if let h = objc_getAssociatedObject(nav, &headersKey) as? Headers { return h }
        let h = Headers()
        objc_setAssociatedObject(nav, &headersKey, h, .OBJC_ASSOCIATION_RETAIN)
        return h
    }

    static func env() -> LabEnv { Runner.env(dark: presentation.colors.isDark) }

    static func legacyHeader(_ slot: Slot, realHeight: CGFloat) -> NavigationHeader {
        let initializer: (NavigationHeader, Any, NavigationHeaderView?) -> (NavigationHeaderView, CGFloat) = { header, _, view in
            if let view { return (view, realHeight) }
            return (LabHeaderView(header, content: content(slot, height: realHeight, env()), height: realHeight), realHeight)
        }
        switch slot {
        case .call: return CallNavigationHeader(slot.height, initializer: initializer)
        case .header: return NavigationHeader(slot.height, initializer: initializer)
        case .additional: return AdditionalNavigationHeader(slot.height, initializer: initializer)
        }
    }

    static func show(_ slot: Slot, realHeight: CGFloat? = nil, animated: Bool) -> LabInput {
        let real = realHeight ?? slot.height
        return .act(legacy: { root in
            guard let nav = NavigationScene.nav(root) else { return }
            let h = headers(nav)
            let header = legacyHeader(slot, realHeight: real)
            switch slot {
            case .call:
                h.call = header as? CallNavigationHeader
                nav.set(callHeader: h.call)
            case .header:
                h.header = header
                nav.set(header: header)
            case .additional:
                h.additional = header
                nav.set(additionalHeader: header)
            }
            header.show(animated, contextObject: 0)
        }, loom: { wrap in
            guard let nav = wrap as? LoomNavigationView else { return }
            nav.setHeader(content(slot, height: real, env()), slot: slot.loom, height: slot.height, realHeight: real, animated: animated)
        })
    }

    static func hide(_ slot: Slot) -> LabInput {
        .act(legacy: { root in
            guard let nav = NavigationScene.nav(root) else { return }
            let h = headers(nav)
            switch slot {
            case .call: h.call?.hide(true)
            case .header: h.header?.hide(true)
            case .additional: h.additional?.hide(true)
            }
        }, loom: { wrap in
            (wrap as? LoomNavigationView)?.setHeader(nil, slot: slot.loom, height: slot.height, animated: true)
        })
    }

    static func grow(_ slot: Slot, to realHeight: CGFloat) -> LabInput {
        .act(legacy: { root in
            guard let nav = NavigationScene.nav(root) else { return }
            let h = headers(nav)
            let header: NavigationHeader? = slot == .call ? h.call : slot == .header ? h.header : h.additional
            header?.updateRealHeight(realHeight, animated: true)
        }, loom: { wrap in
            (wrap as? LoomNavigationView)?.setHeaderRealHeight(realHeight, slot: slot.loom, animated: true)
        })
    }

    static func swipe(_ total: CGFloat) -> LabInput {
        let half = (total - 8) / 2
        return NavigationScene.swipe([(4, NavigationScene.began), (4, NavigationScene.changed), (half, NavigationScene.changed), (half, NavigationScene.changed)])
    }

    static func resize(_ to: NSSize) -> LabInput {
        .act(legacy: { root in
            guard let nav = NavigationScene.nav(root) else { return }
            nav.view.setFrameSize(to)
        }, loom: { wrap in
            wrap.setFrameSize(to)
        })
    }

    static func variant(_ name: String, push: Bool = false, inputs: [LabInput] = [], animate: LabInput? = nil) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: NavigationScene.legacy, loom: NavigationScene.rootPage)
        v.tgWindow = true
        v.loomWrap = NavigationScene.loomWrap
        v.inputs = [NavigationScene.setup(push: push)] + inputs
        v.animate = animate
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("header", inputs: [show(.header, animated: false)]),
            variant("call", inputs: [show(.call, animated: false)]),
            variant("call-header", inputs: [show(.header, animated: false), show(.call, animated: false)]),
            variant("all", inputs: [show(.header, animated: false), show(.call, animated: false), show(.additional, animated: false)]),
            variant("additional", inputs: [show(.additional, animated: false)]),
            variant("overflow", inputs: [show(.header, realHeight: 80, animated: false)]),
            variant("pushed-header", push: true, inputs: [show(.header, animated: false)]),
            variant("header-show", animate: show(.header, animated: true)),
            variant("header-hide", inputs: [show(.header, animated: false)], animate: hide(.header)),
            variant("call-show", inputs: [show(.header, animated: false)], animate: show(.call, animated: true)),
            variant("call-hide", inputs: [show(.header, animated: false), show(.call, animated: false)], animate: hide(.call)),
            variant("additional-show", inputs: [show(.header, animated: false)], animate: show(.additional, animated: true)),
            variant("overflow-grow", inputs: [show(.header, animated: false)], animate: grow(.header, to: 80)),
            variant("header-push", inputs: [show(.header, animated: false)], animate: NavigationScene.pushInput()),
            variant("header-pop", push: true, inputs: [show(.header, animated: false)], animate: NavigationScene.popInput()),
            variant("header-swipe-80", push: true, inputs: [show(.header, animated: false), swipe(80)]),
            variant("header-swipe-back", push: true, inputs: [show(.header, animated: false), swipe(140)], animate: NavigationScene.swipe([(0, NavigationScene.ended)])),
            variant("header-swipe-fail", push: true, inputs: [show(.header, animated: false), swipe(80)], animate: NavigationScene.swipe([(0, NavigationScene.ended)])),
            variant("header-resize", inputs: [show(.header, animated: false), show(.call, animated: false), resize(NSSize(width: 360, height: 280))]),
        ]
    }

    static func perfReport(count: Int) {
        var results: [String: [String: Double]] = [:]
        for side in ["legacy", "loom"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            p.arguments = ["--navheaders-perf-side", side, String(count)]
            let pipe = Pipe()
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            var r: [String: Double] = [:]
            for line in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n") where line.hasPrefix("perf ") {
                let kv = line.dropFirst(5).split(separator: "=")
                if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
            }
            results[side] = r
        }
        let l = results["legacy"] ?? [:], m = results["loom"] ?? [:]
        print("navigation header slots perf x\(count) show/hide cycles of call, header and additional: legacy vs loom")
        for (key, unit) in [("show", "ms per animated show"), ("showMInstr", "M instructions per show"), ("hide", "ms per animated hide"), ("hideMInstr", "M instructions per hide"), ("animCPU", "ms CPU per 0.25 s show or hide animation"), ("baselineCPU", "ms CPU of the idle run loop per 0.25 s"), ("memory", "KB with three headers shown"), ("layers", "layers with three headers shown"), ("views", "views with three headers shown"), ("idleCPU", "ms/2s with three headers shown"), ("released", "hidden plain header views freed"), ("detached", "hidden header views removed from the window")] {
            let a = l[key] ?? -1, b = m[key] ?? -1
            let ratio = a > 0 ? String(format: " (%.2fx)", b / a) : ""
            print(String(format: "  %@: %.3f vs %.3f %@%@", key, a, b, unit, ratio))
        }
    }

    static func perfSide(_ side: String, count: Int) {
        let env = Runner.env(dark: false)
        NavigationScene.labTheme(env)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env, tgWindow: true)
        let legacy = side == "legacy"
        var nav: NavigationViewController?
        var loomNav: LoomNavigationView?
        autoreleasepool {
            let root = NavigationScene.page(NavigationScene.rootPage, env)
            if legacy {
                let n = NavigationViewController(NavigationScene.LabPage(root), nil)
                n._frameRect = host.canvas.bounds
                n.loadViewIfNeeded(host.canvas.bounds)
                n.view.frame = host.canvas.bounds
                host.install(n.view)
                n.viewWillAppear(false)
                n.viewDidAppear(false)
                nav = n
            } else {
                let n = LoomNavigationView(frame: host.canvas.bounds, root: root, style: .init(backdrop: env.palette.listBackground.cgColor))
                host.install(n)
                loomNav = n
            }
        }
        CATransaction.flush()
        pump(0.3)
        var baseline = 0.0
        for _ in 0..<5 {
            let c0 = PerfSide.cpuMS()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            baseline += (PerfSide.cpuMS() - c0) / 5
            pump(0.05)
        }
        let slots: [Slot] = [.call, .header, .additional]
        var showMS = 0.0, hideMS = 0.0, showI = 0.0, hideI = 0.0, animCPU = 0.0, shows = 0.0, hides = 0.0
        var weakViews: [() -> Bool] = []
        var detached: [() -> Bool] = []
        var legacyHeaders: [NavigationHeader] = []
        let mem0 = PerfSide.footprintKB()
        var memory = 0.0, layers = 0.0, views = 0.0, idle = 0.0
        for cycle in 0..<count {
            let contents: [NSView] = cycle == count - 1 ? slots.map { _ in NSView() } : slots.map { content($0, height: $0.height, env) }
            for (slot, view) in zip(slots, contents) {
                if cycle == count - 1 { weakViews.append { [weak view] in view == nil } }
                detached.append { [weak view] in view?.superview == nil }
                autoreleasepool {
                    let t = CACurrentMediaTime(), i0 = PerfSide.counts().0
                    if legacy, let nav {
                        let header: NavigationHeader
                        let initializer: (NavigationHeader, Any, NavigationHeaderView?) -> (NavigationHeaderView, CGFloat) = { header, _, existing in
                            if let existing { return (existing, slot.height) }
                            return (LabHeaderView(header, content: view, height: slot.height), slot.height)
                        }
                        switch slot {
                        case .call:
                            let h = CallNavigationHeader(slot.height, initializer: initializer)
                            nav.set(callHeader: h)
                            header = h
                        case .header:
                            header = NavigationHeader(slot.height, initializer: initializer)
                            nav.set(header: header)
                        case .additional:
                            header = AdditionalNavigationHeader(slot.height, initializer: initializer)
                            nav.set(additionalHeader: header)
                        }
                        legacyHeaders.append(header)
                        header.show(true, contextObject: 0)
                    } else {
                        loomNav?.setHeader(view, slot: slot.loom, height: slot.height, animated: true)
                    }
                    CATransaction.flush()
                    showMS += (CACurrentMediaTime() - t) * 1000
                    showI += PerfSide.counts().0 - i0
                    shows += 1
                }
                let c0 = PerfSide.cpuMS()
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                animCPU += PerfSide.cpuMS() - c0
            }
            if cycle == 0 {
                pump(0.3)
                memory = PerfSide.footprintKB() - mem0
                layers = Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0)
                views = Double(PerfSide.countViews(host.canvas))
                let c0 = PerfSide.cpuMS()
                RunLoop.current.run(until: Date().addingTimeInterval(2))
                idle = PerfSide.cpuMS() - c0
            }
            for slot in slots.reversed() {
                autoreleasepool {
                    let t = CACurrentMediaTime(), i0 = PerfSide.counts().0
                    if legacy {
                        legacyHeaders.first(where: { header in
                            switch slot {
                            case .call: return header is CallNavigationHeader
                            case .header: return !(header is CallNavigationHeader) && !(header is AdditionalNavigationHeader)
                            case .additional: return header is AdditionalNavigationHeader
                            }
                        })?.hide(true)
                    } else {
                        loomNav?.setHeader(nil, slot: slot.loom, height: slot.height, animated: true)
                    }
                    CATransaction.flush()
                    hideMS += (CACurrentMediaTime() - t) * 1000
                    hideI += PerfSide.counts().0 - i0
                    hides += 1
                }
                let c0 = PerfSide.cpuMS()
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                animCPU += PerfSide.cpuMS() - c0
            }
            legacyHeaders.removeAll()
            if legacy, let nav {
                nav.set(header: nil)
                nav.set(callHeader: nil)
                nav.set(additionalHeader: nil)
            }
            pump(0.05)
        }
        pump(0.3)
        print("perf show=\(showMS / shows)")
        print("perf showMInstr=\(showI / shows)")
        print("perf hide=\(hideMS / hides)")
        print("perf hideMInstr=\(hideI / hides)")
        print("perf animCPU=\(animCPU / (shows + hides))")
        print("perf baselineCPU=\(baseline)")
        print("perf memory=\(memory)")
        print("perf layers=\(layers)")
        print("perf views=\(views)")
        print("perf idleCPU=\(idle)")
        print("perf released=\(Double(weakViews.filter { $0() }.count) / Double(max(1, weakViews.count)))")
        print("perf detached=\(Double(detached.filter { $0() }.count) / Double(max(1, detached.count)))")
        _ = nav
        _ = loomNav
    }
}
