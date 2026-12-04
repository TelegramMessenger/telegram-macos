import AppKit
import LoomCore
import LoomUI
import TGUIKit

enum NavigationBackendScene: LabScene {
    static let name = "navigation-backend"
    static let summary = "Production controller adapter"
    private static let size = NavigationScene.size

    static func withBackend<T>(loom: Bool, _ body: () -> T) -> T {
        return body()
    }

    private static func root(_ page: LoomView, env: LabEnv, loom: Bool) -> NSView {
        NavigationScene.labTheme(env)
        System.blurEnabled = false
        let host = NavigationScene.LegacyHost(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        let controller = NavigationBarsScene.BarPage(page, NavigationBarsScene.rootBar, env.images)
        let navigation = withBackend(loom: loom) { NavigationViewController(controller, nil) }
        navigation.loadViewIfNeeded(host.bounds)
        navigation.view.frame = host.bounds
        host.addSubview(navigation.view)
        host.navigation = navigation
        return host
    }

    private static func push(_ navigation: NavigationViewController, animated: Bool) {
        let env = NavigationBarsScene.env()
        let page = NavigationBarsScene.BarPage(NavigationScene.page(NavigationBarsScene.pushedBody, env), NavigationBarsScene.pushedBar, env.images)
        navigation.push(page, animated)
    }

    private static func action(_ body: @escaping (NavigationViewController, NSView) -> Void) -> LabInput {
        let run: (NSView) -> Void = { host in
            guard let navigation = NavigationScene.nav(host) else { return }
            body(navigation, host)
        }
        return .act(legacy: run, loom: run)
    }

    private static func setup(pushed: Bool, headers: Bool) -> LabInput {
        action { navigation, host in
            (host.window as? LabTGWindow)?.pointer = host.convert(NavigationScene.pointer, to: nil)
            navigation.viewWillAppear(false)
            navigation.viewDidAppear(false)
            if headers { installHeaders(navigation, animated: false) }
            if pushed { push(navigation, animated: false) }
        }
    }

    private static func installHeaders(_ navigation: NavigationViewController, animated: Bool) {
        func make(_ color: NSColor) -> (NavigationHeader, Any, NavigationHeaderView?) -> (NavigationHeaderView, CGFloat) {
            { header, _, old in
                let view = old ?? NavigationHeaderView(header)
                view.backgroundColor = color
                view.ready.set(.single(true))
                return (view, header.height)
            }
        }
        let call = CallNavigationHeader(24, initializer: make(presentation.colors.accent))
        let player = NavigationHeader(32, initializer: make(presentation.colors.grayBackground))
        let additional = AdditionalNavigationHeader(20, initializer: make(presentation.colors.grayForeground))
        navigation.set(callHeader: call)
        navigation.set(header: player)
        navigation.set(additionalHeader: additional)
        call.show(animated, contextObject: ())
        player.show(animated, contextObject: ())
        additional.show(animated, contextObject: ())
    }

    private static func swipe(_ steps: [(CGFloat, Int64)]) -> LabInput {
        action { _, host in
            for (delta, phase) in steps {
                if let event = NavigationScene.scroll(delta, phase: phase) { host.window?.sendEvent(event) }
            }
        }
    }

    static func variants() -> [LabVariant] {
        let push = action { navigation, _ in Self.push(navigation, animated: true) }
        let pop = action { navigation, _ in navigation.back() }
        let show = action { navigation, _ in installHeaders(navigation, animated: true) }
        let hide = action { navigation, _ in
            navigation.callHeader?.hide(true)
            navigation.header?.hide(true)
            navigation.additionalHeader?.hide(true)
        }
        let end = swipe([(0, NavigationScene.ended)])
        func variant(_ name: String, pushed: Bool = false, headers: Bool = false, inputs: [LabInput] = [], animate: LabInput) -> LabVariant {
            var variant = LabVariant(name: name, size: size, legacy: { env in
                root(NavigationScene.page(NavigationBarsScene.rootBody, env), env: env, loom: false)
            }, loom: NavigationBarsScene.rootBody)
            variant.tgWindow = true
            variant.loomTGWindow = true
            variant.loomWrap = { page, env in root(page, env: env, loom: true) }
            variant.inputs = [setup(pushed: pushed, headers: headers)] + inputs
            variant.animate = animate
            variant.requiresAnimation = true
            return variant
        }
        func track(_ delta: CGFloat) -> LabInput {
            swipe([(4, NavigationScene.began), (4, NavigationScene.changed), (delta, NavigationScene.changed), (delta, NavigationScene.changed)])
        }
        return [
            variant("push", animate: push),
            variant("pop", pushed: true, animate: pop),
            variant("push-headers", headers: true, animate: push),
            variant("pop-headers", pushed: true, headers: true, animate: pop),
            variant("show-headers", pushed: true, animate: show),
            variant("hide-headers", pushed: true, headers: true, animate: hide),
            variant("cancel-swipe", pushed: true, headers: true, inputs: [track(35)], animate: swipe([(0, 8)])),
            variant("commit-swipe", pushed: true, headers: true, inputs: [track(70)], animate: end),
        ]
    }

    static func measure() -> Int32 {
        let env = Runner.env(dark: false)
        NavigationScene.labTheme(env)
        System.blurEnabled = false
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env, tgWindow: true)
        guard let window = host.window as? LabTGWindow,
              let document = try? LabLoom.compile(NavigationBarsScene.pushedBody) else { return 1 }
        func page() -> NavigationBarsScene.BarPage {
            NavigationBarsScene.BarPage(LabLoom.make(document, env: env, size: size, state: [:]), NavigationBarsScene.pushedBar, env.images)
        }
        let root = page()
        let navigation = NavigationViewController(root, window)
        navigation.loadViewIfNeeded(host.canvas.bounds)
        navigation.view.frame = host.canvas.bounds
        host.install(navigation.view)
        window.pointer = host.canvas.convert(NavigationScene.pointer, to: nil)
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        pump(0.1)
        defer {
            navigation.viewWillDisappear(false)
            host.close()
        }

        func sample(_ action: () -> Void) -> (instructions: Double, drops: Int, animated: Bool) {
            let start = PerfSide.counts().0
            let clock = CACurrentMediaTime()
            action()
            let animated = navigation.isLocked
            CATransaction.flush()
            let instructions = PerfSide.counts().0 - start
            let period = 1.0 / 120
            var last = clock
            var dropped = 0
            for tick in 1...54 {
                let deadline = clock + Double(tick) * period
                while CACurrentMediaTime() < deadline {
                    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: max(0, deadline - CACurrentMediaTime())))
                }
                let now = CACurrentMediaTime()
                dropped += max(0, Int(((now - last) / period).rounded()) - 1)
                last = now
            }
            return (instructions, dropped, animated)
        }

        var pushes: [Double] = []
        var pops: [Double] = []
        var dropped = 0
        for iteration in 0..<4 {
            let controller = page()
            let push = sample { navigation.push(controller) }
            guard push.animated, navigation.controller === controller, !navigation.isLocked else { return 1 }
            let pop = sample { navigation.back() }
            guard pop.animated, navigation.controller === root, !navigation.isLocked else { return 1 }
            if iteration > 0 {
                pushes.append(push.instructions)
                pops.append(pop.instructions)
                dropped += push.drops + pop.drops
            }
        }

        let baseline = PerfSide.mallocKB()
        var released: [() -> Bool] = []
        for _ in 0..<50 {
            autoreleasepool {
                let controller = page()
                let documentView = controller.content
                let runtime = (documentView as? LoomView)?.runtime
                released.append { [weak controller, weak documentView, weak runtime] in
                    controller == nil && documentView == nil && runtime == nil
                }
                navigation.push(controller, false)
            }
        }
        pump(0.1)
        guard navigation.stackCount == 51 else { return 1 }
        let bytesPerScreen = (PerfSide.mallocKB() - baseline) * 1024 / 50
        let swipeInstructions: Double? = autoreleasepool {
            if let begin = NavigationScene.scroll(4, phase: NavigationScene.began) { window.sendEvent(begin) }
            guard window.inLiveSwiping else { return nil }
            let swipeInputs = (0..<72).compactMap { _ in NavigationScene.scroll(1, phase: NavigationScene.changed) }
            guard swipeInputs.count == 72 else { return nil }
            var instructions = 0.0
            let swipeStart = CACurrentMediaTime()
            for (index, event) in swipeInputs.enumerated() {
                let start = PerfSide.counts().0
                window.sendEvent(event)
                CATransaction.flush()
                instructions += PerfSide.counts().0 - start
                let deadline = swipeStart + Double(index + 1) / 120
                while CACurrentMediaTime() < deadline {
                    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: max(0, deadline - CACurrentMediaTime())))
                }
            }
            window.abortSwiping()
            return instructions / Double(swipeInputs.count)
        }
        guard let swipeInstructions else { return 1 }
        autoreleasepool {
            for _ in 0..<50 { navigation.back(animated: false) }
            pump(0.2)
        }
        let freed = released.filter { $0() }.count
        guard navigation.controller === root, freed == 50 else {
            print("navigation backend released \(freed)/50 controllers and runtimes")
            return 1
        }
        let metrics: [(String, Double)] = [
            ("pushMInstr", pushes.sorted()[1]),
            ("popMInstr", pops.sorted()[1]),
            ("drops120Hz", Double(dropped)),
            ("swipeMInstrPerFrame", swipeInstructions),
            ("heapBytesPerScreen", bytesPerScreen),
            ("released", Double(freed)),
        ]
        print("backend loom")
        for (key, value) in metrics { print("nav \(key)=\(value)") }
        return 0
    }
}
