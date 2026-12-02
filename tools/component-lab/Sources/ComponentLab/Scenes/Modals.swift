import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ModalsScene: LabScene {
    static let name = "modals"
    static let summary = "TGUIKit Modal presentation (showModal, resize, close, stacked dim, overlay, content below, menu owner) vs LoomModalView (K-010, K-032)"

    static let size = NSSize(width: 520, height: 420)
    static let small = NSSize(width: 300, height: 200)
    static let tall = NSSize(width: 300, height: 280)
    static let wide = NSSize(width: 360, height: 200)
    static let second = NSSize(width: 240, height: 140)

    static func page(_ size: NSSize, title: String) -> String {
        """
        VStack(spacing: 10) {
            Text("\(title)").font(.title).foreground(.text)
            HStack(spacing: 8) { Rect().fill(.accent).frame(width: 60, height: 40).cornerRadius(8) Rect().fill(.red).frame(width: 60, height: 40).cornerRadius(8) }
            Text("Modal content").foreground(.secondary)
        }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
        """
    }

    static let backPage = """
    VStack(spacing: 12) {
        Text("Window under the modal").font(.title).foreground(.text)
        HStack(spacing: 8) { Rect().fill(.green).frame(width: 120, height: 60).cornerRadius(10) Rect().fill(.accent).frame(width: 120, height: 60).cornerRadius(10) }
        Text("Chats, folders and settings").foreground(.secondary)
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.background)
    """

    struct Options {
        var fullScreen = false
        var border = true
        var replaces = false
        var visualEffect = false
        var morph = false
        var corner = false
        var live = false
        var overlay = false
        var below = false
    }

    final class LabModal: ModalViewController {
        let content: NSView
        let options: Options
        init(_ content: NSView, size: NSSize, options: Options) {
            self.content = content
            self.options = options
            super.init(frame: NSRect(origin: .zero, size: size))
            bar = .init(height: 0)
        }
        override var isFullScreen: Bool { options.fullScreen }
        override var hasBorder: Bool { options.border }
        override var isVisualEffectBackground: Bool { options.visualEffect }
        override var shouldCloseAllTheSameModals: Bool { options.replaces }
        override var contentBelowBackground: Bool { options.below }
        override var background: NSColor { options.below ? .clear : super.background }
        override var containerBackground: NSColor { options.below ? .clear : super.containerBackground }
        override func viewDidLoad() {
            super.viewDidLoad()
            content.frame = view.bounds
            content.autoresizingMask = [.width, .height]
            view.addSubview(content)
            readyOnce()
        }
        override func viewDidResized(_ size: NSSize) {
            super.viewDidResized(size)
            content.frame = NSRect(origin: .zero, size: size)
        }
    }

    final class LegacyHost: NSView {
        override var isFlipped: Bool { true }
        var modals: [LabModal] = []
        var sticker: NSView?
        var source: NSView?
        var corner: NSView?
        var live: NSView?
    }

    final class LoomHost: NSView {
        override var isFlipped: Bool { true }
        var modals: [LoomModalView] = []
        var sticker: NSView?
        var source: NSView?
        var corner: NSView?
        var live: NSView?
    }

    static func labTheme(_ env: LabEnv) {
        updateTheme(PresentationTheme(colors: env.palette, search: presentation.search, inputTheme: presentation.inputTheme))
    }

    static func view(_ source: String, _ size: NSSize, _ env: LabEnv) -> LoomView {
        let doc = try! LabLoom.compile(source)
        let view = LabLoom.make(doc, env: env, size: size, state: [:])
        view.updateNow()
        return view
    }

    static var currentEnv: LabEnv { Runner.env(dark: presentation.colors.isDark) }

    static func style(_ env: LabEnv, _ options: Options) -> LoomModalView.Style {
        if options.below {
            return LoomModalView.Style(dim: CGColor(gray: 0, alpha: 0), background: nil, border: nil, fullScreen: options.fullScreen, visualEffect: options.visualEffect)
        }
        return LoomModalView.Style(background: env.palette.background.cgColor, border: options.border ? env.palette.grayText.withAlphaComponent(0.1).cgColor : nil, fullScreen: options.fullScreen, visualEffect: options.visualEffect)
    }

    static func loomOptions(_ options: Options) -> LoomModalView.Options {
        var result: LoomModalView.Options = []
        if options.overlay { result.insert(.overlay) }
        if options.below { result.insert(.contentBelowBackground) }
        return result
    }

    final class CornerSource: NSView, MorphCornerProviding, LoomMorphCornerProviding {
        var morphCornerRadius: CGFloat { 12 }
        var morphCorners: CACornerMask { [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] }
    }

    final class LiveSource: NSView, MorphLiveLandingSource, LoomMorphLiveLandingSource {
        let icon = CALayer()
        var morphLandingLayer: CALayer? { icon }
    }

    static func liveSource(_ env: LabEnv) -> NSView {
        let view = LiveSource(frame: NSRect(x: 220, y: 336, width: 48, height: 48))
        view.wantsLayer = true
        view.layer?.cornerRadius = 24
        view.icon.frame = view.bounds
        view.icon.cornerRadius = 24
        view.icon.backgroundColor = env.palette.greenUI.cgColor
        view.layer?.addSublayer(view.icon)
        return view
    }

    static func cornerSource(_ env: LabEnv) -> NSView {
        let view = CornerSource(frame: NSRect(x: 360, y: 330, width: 140, height: 60))
        view.wantsLayer = true
        view.layer?.backgroundColor = env.palette.redUI.cgColor
        view.layer?.cornerRadius = 12
        view.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        return view
    }

    static func morphSource(_ env: LabEnv) -> NSView {
        let view = NSView(frame: NSRect(x: 40, y: 344, width: 120, height: 40))
        view.wantsLayer = true
        view.layer?.backgroundColor = env.palette.accent.cgColor
        view.layer?.cornerRadius = 10
        let dot = CALayer()
        dot.frame = NSRect(x: 12, y: 12, width: 16, height: 16)
        dot.cornerRadius = 8
        dot.backgroundColor = NSColor.white.cgColor
        view.layer?.addSublayer(dot)
        return view
    }

    static func legacy(_ env: LabEnv) -> NSView {
        labTheme(env)
        let host = LegacyHost(frame: NSRect(origin: .zero, size: size))
        let back = view(backPage, size, env)
        back.frame = host.bounds
        host.addSubview(back)
        let source = morphSource(env)
        host.addSubview(source)
        host.source = source
        let corner = cornerSource(env)
        host.addSubview(corner)
        host.corner = corner
        let live = liveSource(env)
        host.addSubview(live)
        host.live = live
        return host
    }

    static func loomWrap(_ root: LoomView, _ env: LabEnv) -> NSView {
        let host = LoomHost(frame: NSRect(origin: .zero, size: size))
        root.frame = host.bounds
        host.addSubview(root)
        let source = morphSource(env)
        host.addSubview(source)
        host.source = source
        let corner = cornerSource(env)
        host.addSubview(corner)
        host.corner = corner
        let live = liveSource(env)
        host.addSubview(live)
        host.live = live
        return host
    }

    static func animationType(_ appear: LoomModalView.Appear) -> ModalAnimationType {
        switch appear {
        case .bottomToCenter: return .bottomToCenter
        case .scaleCenter: return .scaleCenter
        case let .scaleFrom(rect): return .scaleFrom(rect)
        case .alpha: return .alpha
        case .none: return .none
        case .animateBackground: return .animateBackground
        }
    }

    static func open(_ size: NSSize, title: String = "Modal title", appear: LoomModalView.Appear = .bottomToCenter, animated: Bool, options: Options = Options()) -> LabInput {
        .act(legacy: { root in
            guard let host = root as? LegacyHost, let window = root.window as? Window else { return }
            let env = currentEnv
            let controller = LabModal(view(page(size, title: title), size, env), size: size, options: options)
            host.modals.append(controller)
            let source = options.live ? host.live : options.corner ? host.corner : host.source
            showModal(with: controller, for: window, isOverlay: options.overlay, animated: animated, animationType: animationType(appear), morphSource: options.morph ? { [weak source] in source } : nil)
        }, loom: { wrap in
            guard let host = wrap as? LoomHost, let parent = wrap.window?.contentView else { return }
            let env = currentEnv
            let source = options.live ? host.live : options.corner ? host.corner : host.source
            let modal = LoomModalView.present(view(page(size, title: title), size, env), size: size, in: parent, style: style(env, options), appear: appear, animated: animated, key: options.replaces ? "lab" : nil, morphFrom: options.morph ? { [weak source] in source } : nil, options: loomOptions(options))
            host.modals.append(modal)
        })
    }

    static let menuItemRect = NSRect(x: 300, y: 60, width: 180, height: 28)

    static func menuItemImage(_ env: LabEnv) -> CGImage? {
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(menuItemRect.width * scale), height: Int(menuItemRect.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.setFillColor(env.palette.grayBackground.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: menuItemRect.width * scale, height: menuItemRect.height * scale))
        ctx.setFillColor(env.palette.accent.cgColor)
        ctx.fillEllipse(in: CGRect(x: 16, y: 12, width: 32, height: 32))
        return ctx.makeImage()
    }

    static func screenRect(_ view: NSView) -> CGRect {
        guard let window = view.window, let content = window.contentView else { return .zero }
        return window.convertToScreen(content.convert(menuItemRect, to: nil))
    }

    static func openFromMenu() -> LabInput {
        .act(legacy: { root in
            guard let image = menuItemImage(currentEnv) else { return }
            ModalMorphContextSource.register(image: image, screenRect: screenRect(root))
            if case let .act(l, _) = open(small, animated: true) { l(root) }
        }, loom: { wrap in
            guard let host = wrap as? LoomHost, let parent = wrap.window?.contentView, let image = menuItemImage(currentEnv) else { return }
            let env = currentEnv
            host.modals.append(LoomModalView.present(view(page(small, title: "Modal title"), small, env), size: small, in: parent, style: style(env, Options()), morphSnapshot: (image, screenRect(wrap))))
        })
    }

    static func ownerSource(_ env: LabEnv) -> Control {
        let view = Control(frame: NSRect(x: 290, y: 344, width: 60, height: 40))
        view.layer?.backgroundColor = env.palette.greenUI.cgColor
        view.layer?.cornerRadius = 12
        return view
    }

    static func openFromOwner() -> LabInput {
        .act(legacy: { root in
            let owner = ownerSource(currentEnv)
            root.addSubview(owner)
            ModalMorphContextSource.registerOwner(owner)
            if case let .act(l, _) = open(small, animated: true) { l(root) }
        }, loom: { wrap in
            let owner = ownerSource(currentEnv)
            wrap.addSubview(owner)
            LoomModalMorphContext.registerOwner(owner)
            if case let .act(_, m) = open(small, animated: true) { m(wrap) }
        })
    }

    static func wait(_ seconds: Double) -> LabInput {
        .act(legacy: { _ in pump(seconds) }, loom: { _ in pump(seconds) })
    }

    static func close() -> LabInput {
        .act(legacy: { root in
            (root as? LegacyHost)?.modals.popLast()?.close()
        }, loom: { wrap in
            (wrap as? LoomHost)?.modals.popLast()?.close()
        })
    }

    static let stickerTarget = NSRect(x: 30, y: 30, width: 30, height: 30)

    static func sticker(_ env: LabEnv) -> NSView {
        let view = NSView(frame: NSRect(x: 120, y: 70, width: 60, height: 60))
        view.wantsLayer = true
        view.layer?.backgroundColor = env.palette.accent.cgColor
        view.layer?.cornerRadius = 12
        return view
    }

    static func addSticker() -> LabInput {
        .act(legacy: { root in
            guard let host = root as? LegacyHost, let modal = host.modals.last else { return }
            let view = sticker(currentEnv)
            modal.view.addSubview(view)
            host.sticker = view
        }, loom: { wrap in
            guard let host = wrap as? LoomHost, let modal = host.modals.last else { return }
            let view = sticker(currentEnv)
            modal.content.addSubview(view)
            host.sticker = view
        })
    }

    static func closeToRect() -> LabInput {
        .act(legacy: { root in
            guard let host = root as? LegacyHost, let modal = host.modals.popLast(), let view = host.sticker else { return }
            modal.modal?.close(animationType: .scaleToRect(stickerTarget, view))
        }, loom: { wrap in
            guard let host = wrap as? LoomHost, let modal = host.modals.popLast(), let view = host.sticker else { return }
            modal.close(.scaleToRect(stickerTarget, view))
        })
    }

    static func resize(_ to: NSSize) -> LabInput {
        .act(legacy: { root in
            guard let modal = (root as? LegacyHost)?.modals.last else { return }
            modal.modal?.resize(with: to, animated: true)
        }, loom: { wrap in
            (wrap as? LoomHost)?.modals.last?.resize(to)
        })
    }

    static func variant(_ name: String, inputs: [LabInput], animate: LabInput?) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: legacy, loom: backPage)
        v.tgWindow = true
        v.loomWrap = loomWrap
        v.inputs = inputs
        v.animate = animate
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("open", inputs: [open(small, animated: false)], animate: nil),
            variant("open-bottom", inputs: [], animate: open(small, animated: true)),
            variant("open-scale", inputs: [], animate: open(small, appear: .scaleCenter, animated: true)),
            variant("open-scale-from", inputs: [], animate: open(small, appear: .scaleFrom(NSRect(x: 40, y: 40, width: 60, height: 30)), animated: true)),
            variant("open-alpha", inputs: [], animate: open(small, appear: .alpha, animated: true)),
            variant("open-none", inputs: [], animate: open(small, appear: .none, animated: true)),
            variant("close", inputs: [open(small, animated: false)], animate: close()),
            variant("close-to-rect", inputs: [open(small, animated: false), addSticker()], animate: closeToRect()),
            variant("resize-taller", inputs: [open(small, animated: false)], animate: resize(tall)),
            variant("resize-wider", inputs: [open(small, animated: false)], animate: resize(wide)),
            variant("stack", inputs: [open(small, animated: false), open(second, title: "Second", animated: false)], animate: nil),
            variant("stack-open", inputs: [open(small, animated: false)], animate: open(second, title: "Second", animated: true)),
            variant("stack-close", inputs: [open(small, animated: false), open(second, title: "Second", animated: false)], animate: close()),
            variant("morph-open", inputs: [], animate: open(small, animated: true, options: Options(morph: true))),
            variant("morph-close", inputs: [wait(0.5), open(small, animated: true, options: Options(morph: true)), wait(1.6)], animate: close()),
            variant("morph-corners", inputs: [], animate: open(small, animated: true, options: Options(morph: true, corner: true))),
            variant("morph-corners-close", inputs: [wait(0.5), open(small, animated: true, options: Options(morph: true, corner: true)), wait(1.6)], animate: close()),
            variant("morph-live", inputs: [], animate: open(small, animated: true, options: Options(morph: true, live: true))),
            variant("morph-live-close", inputs: [wait(0.5), open(small, animated: true, options: Options(morph: true, live: true)), wait(1.6)], animate: close()),
            variant("morph-snapshot", inputs: [], animate: openFromMenu()),
            variant("morph-resize", inputs: [], animate: .act(legacy: { root in
                if case let .act(l, _) = open(small, animated: true, options: Options(morph: true)) { l(root) }
                (root as? LegacyHost)?.modals.last?.modal?.resize(with: tall, animated: true)
            }, loom: { wrap in
                if case let .act(_, m) = open(small, animated: true, options: Options(morph: true)) { m(wrap) }
                (wrap as? LoomHost)?.modals.last?.resize(tall)
            })),
            variant("morph-owner", inputs: [], animate: openFromOwner()),
            variant("morph-owner-close", inputs: [wait(0.5), openFromOwner(), wait(1.6)], animate: close()),
            variant("overlay-stack", inputs: [open(small, animated: false, options: Options(overlay: true)), open(second, title: "Second", animated: false)], animate: nil),
            variant("overlay-stack-open", inputs: [open(small, animated: false, options: Options(overlay: true))], animate: open(second, title: "Second", animated: true)),
            variant("content-below", inputs: [open(small, animated: false, options: Options(border: false, below: true))], animate: nil),
            variant("content-below-open", inputs: [], animate: open(small, animated: true, options: Options(border: false, below: true))),
            variant("content-below-close", inputs: [open(small, animated: false, options: Options(border: false, below: true))], animate: close()),
            variant("replace", inputs: [open(small, animated: false, options: Options(replaces: true))], animate: open(second, title: "Second", animated: true, options: Options(replaces: true))),
            variant("no-border", inputs: [], animate: open(small, animated: true, options: Options(border: false))),
            variant("visual-effect", inputs: [], animate: open(small, animated: true, options: Options(visualEffect: true))),
            variant("fullscreen", inputs: [open(small, animated: false, options: Options(fullScreen: true))], animate: nil),
            variant("fullscreen-open", inputs: [], animate: open(small, animated: true, options: Options(fullScreen: true, border: false))),
            variant("fullscreen-open-border", inputs: [], animate: open(small, animated: true, options: Options(fullScreen: true))),
        ]
    }
}

extension ModalsScene {
    static func perfReport(count: Int) {
        var results: [String: [String: Double]] = [:]
        for side in ["legacy", "loom"] {
            var runs: [[String: Double]] = []
            for _ in 0..<3 {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                p.arguments = ["--modal-perf-side", side, String(count)]
                let pipe = Pipe()
                p.standardOutput = pipe
                try? p.run()
                p.waitUntilExit()
                var r: [String: Double] = [:]
                for line in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n") where line.hasPrefix("perf ") {
                    let kv = line.dropFirst(5).split(separator: "=")
                    if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
                }
                runs.append(r)
            }
            var best: [String: Double] = [:]
            for key in Set(runs.flatMap { $0.keys }) {
                best[key] = runs.compactMap { $0[key] }.min()
            }
            results[side] = best
        }
        let l = results["legacy"] ?? [:], m = results["loom"] ?? [:]
        print("modal perf x\(count) (minimum of 3 runs): legacy vs loom")
        for (key, unit) in [("open", "ms per open, present to first commit"), ("close", "ms per close call"), ("resize", "ms per animated resize"), ("openAnimCPU", "ms CPU of the blocked run loop in the 0.3 s after an open"), ("morphOpen", "ms per open with a morph from a source view, snapshot included"), ("morphAnimCPU", "ms CPU of the blocked run loop in the 0.5 s after a morph open"), ("closeAnimCPU", "ms CPU of the blocked run loop in the 0.3 s after a close"), ("resizeAnimCPU", "ms CPU of the blocked run loop in the 0.3 s after a resize"), ("baselineCPU", "ms CPU of the blocked run loop per 0.3 s with nothing open"), ("memory", "KB for \(count) stacked open modals"), ("idleCPU", "ms/2s with the modals open"), ("layers", "layers per modal"), ("views", "views per modal"), ("released", "closed modals freed")] {
            let a = l[key] ?? -1, b = m[key] ?? -1
            let ratio = a > 0 ? String(format: " (%.2fx)", b / a) : ""
            print(String(format: "  %@: %.3f vs %.3f %@%@", key, a, b, unit, ratio))
        }
    }

    static func perfSide(_ side: String, count: Int) {
        let env = Runner.env(dark: false)
        labTheme(env)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env, tgWindow: true)
        let legacy = side == "legacy"
        let back = view(backPage, size, env)
        host.install(back)
        let pages = (0..<count).map { _ in view(page(small, title: "Modal title"), small, env) }
        CATransaction.flush()
        pump(0.3)
        var baseline = 0.0
        for _ in 0..<5 {
            let c0 = PerfSide.cpuMS()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            baseline += (PerfSide.cpuMS() - c0) / 5
            pump(0.05)
        }
        let layers0 = Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0)
        let views0 = Double(PerfSide.countViews(host.canvas))
        let mem0 = PerfSide.footprintKB()
        var openMS = 0.0, openCPU = 0.0
        var legacyModals: [LabModal] = []
        var loomModals: [LoomModalView] = []
        for i in 0..<count {
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy, let window = host.window as? Window {
                    let c = LabModal(pages[i], size: small, options: Options())
                    showModal(with: c, for: window, animated: true)
                    legacyModals.append(c)
                } else {
                    loomModals.append(LoomModalView.present(pages[i], size: small, in: host.canvas, style: style(env, Options())))
                }
                CATransaction.flush()
                openMS += (CACurrentMediaTime() - t) * 1000
            }
            let c0 = PerfSide.cpuMS()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            openCPU += PerfSide.cpuMS() - c0
        }
        pump(0.3)
        let memory = PerfSide.footprintKB() - mem0
        let layers = (Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0) - layers0 - Double(count) * Double(pages.first?.layer.map(PerfSide.countLayers) ?? 0)) / Double(count)
        let views = (Double(PerfSide.countViews(host.canvas)) - views0 - Double(count) * Double(pages.first.map(PerfSide.countViews) ?? 0)) / Double(count)
        let c1 = PerfSide.cpuMS()
        let idleSeconds = Double(ProcessInfo.processInfo.environment["LAB_MODAL_IDLE"] ?? "") ?? 2
        RunLoop.current.run(until: Date().addingTimeInterval(idleSeconds))
        let idle = (PerfSide.cpuMS() - c1) * 2 / idleSeconds
        var resizeMS = 0.0, resizeCPU = 0.0
        for i in 0..<count {
            let to = i % 2 == 0 ? tall : small
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy { legacyModals.last?.modal?.resize(with: to, animated: true) } else { loomModals.last?.resize(to) }
                CATransaction.flush()
                resizeMS += (CACurrentMediaTime() - t) * 1000
            }
            let c0 = PerfSide.cpuMS()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            resizeCPU += PerfSide.cpuMS() - c0
        }
        var closeMS = 0.0, closeCPU = 0.0
        var weakLegacy: [() -> Bool] = []
        var weakLoom: [() -> Bool] = []
        for _ in 0..<count {
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy, let c = legacyModals.popLast() {
                    weak var w = c
                    weakLegacy.append { w == nil }
                    c.close()
                } else if let m = loomModals.popLast() {
                    weak var w = m
                    weakLoom.append { w == nil }
                    m.close()
                }
                CATransaction.flush()
                closeMS += (CACurrentMediaTime() - t) * 1000
            }
            let c0 = PerfSide.cpuMS()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            closeCPU += PerfSide.cpuMS() - c0
        }
        pump(0.5)
        let source = morphSource(env)
        host.canvas.addSubview(source)
        pump(0.3)
        var morphMS = 0.0, morphCPU = 0.0
        let morphs = min(count, 5)
        for i in 0..<morphs {
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy, let window = host.window as? Window {
                    let c = LabModal(pages[i], size: small, options: Options())
                    showModal(with: c, for: window, animated: true, morphSource: { [weak source] in source })
                    legacyModals.append(c)
                } else {
                    loomModals.append(LoomModalView.present(pages[i], size: small, in: host.canvas, style: style(env, Options()), morphFrom: { [weak source] in source }))
                }
                CATransaction.flush()
                morphMS += (CACurrentMediaTime() - t) * 1000
            }
            let c0 = PerfSide.cpuMS()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            morphCPU += PerfSide.cpuMS() - c0
            autoreleasepool {
                if legacy { legacyModals.popLast()?.modal?.close(animationType: .noneDelayed(duration: 0)) } else { loomModals.popLast()?.close(.noneDelayed(0)) }
            }
            pump(0.1)
        }
        print("perf morphOpen=\(morphMS / Double(morphs))")
        print("perf morphAnimCPU=\(morphCPU / Double(morphs))")
        let checks = legacy ? weakLegacy : weakLoom
        let freed = Double(checks.filter { $0() }.count) / Double(max(1, checks.count))
        let n = Double(count)
        print("perf open=\(openMS / n)")
        print("perf close=\(closeMS / n)")
        print("perf resize=\(resizeMS / n)")
        print("perf openAnimCPU=\(openCPU / n)")
        print("perf closeAnimCPU=\(closeCPU / n)")
        print("perf resizeAnimCPU=\(resizeCPU / n)")
        print("perf baselineCPU=\(baseline)")
        print("perf memory=\(memory)")
        print("perf idleCPU=\(idle)")
        print("perf layers=\(layers)")
        print("perf views=\(views)")
        print("perf released=\(freed)")
    }
}
