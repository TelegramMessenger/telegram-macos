import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ModalChromeScene: LabScene {
    static let name = "modalchrome"
    static let summary = "TGUIKit Modal header (ModalHeaderView) and interactions (ModalInteractions) vs prelude ModalPage/ModalHeader/ModalButtons in LoomModalView (K-031); -plain hides the K-004 glass on both sides"

    static let content = NSSize(width: 360, height: 160)
    static var legacyOpen: [ChromeModal] = []

    struct Chrome {
        var title = "Modal title"
        var subtitle: String? = nil
        var close = true
        var rightImage = false
        var rightChrome = false
        var rightText: String? = nil
        var accept: String? = "Done"
        var cancel: String? = nil
        var layout = "single"
        var glass = false
        var edgeOnlyWhenActive = false
        var enabled = true
        var filled = false
        var footer: String? = nil
        var extra = false
        var cancelLeft = false
        var barHeight: CGFloat? = nil
        var loading = false
        var destructive = false
        var hidden = false
        var image = false
        var shadow = false
        var fade = true
        var hideTitle = false
    }

    final class ChromeModal: ModalViewController {
        let content: NSView
        let chrome: Chrome
        let closeImage: CGImage?
        let rightImage: CGImage?
        private var _interactions: ModalInteractions?
        init(_ content: NSView, size: NSSize, chrome: Chrome, closeImage: CGImage?, rightImage: CGImage?) {
            self.content = content
            self.chrome = chrome
            self.closeImage = closeImage
            self.rightImage = rightImage
            super.init(frame: NSRect(origin: .zero, size: size))
            bar = .init(height: 0)
            if let accept = chrome.accept {
                let footer = ModalChromeScene.footerLayout(chrome)
                let i = ModalInteractions(acceptTitle: accept, accept: {}, cancelTitle: chrome.cancel, cancel: chrome.cancel != nil ? {} : nil, height: ModalChromeScene.bar(chrome), alignCancelLeft: chrome.cancelLeft, singleButton: chrome.layout == "single", bottomText: footer, extraActionImage: chrome.extra ? ModalsScene.currentEnv.images.image("lab.modalRight.raw") : nil, extraAction: chrome.extra ? {} : nil)
                i.shadowAsContentMask = chrome.fade
                i.glassButtons = chrome.layout == "glass"
                if chrome.filled { i.cancelButtonStyle = .filled }
                _interactions = i
            }
        }
        override var hasBorder: Bool { true }
        override var headerEdgeOnlyWhenActive: Bool { chrome.edgeOnlyWhenActive }
        override var modalTheme: ModalViewController.Theme {
            chrome.hideTitle ? .init(text: presentation.colors.text, grayText: presentation.colors.grayText, background: .clear, border: .clear, accent: presentation.colors.accent, grayForeground: .clear, activeBackground: presentation.colors.background, activeBorder: presentation.colors.border, hideUnactiveText: true) : super.modalTheme
        }
        override var modalInteractions: ModalInteractions? { _interactions }
        override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
            let left = chrome.close ? ModalHeaderData(image: closeImage, handler: {}, isCloseButton: false) : nil
            var right: ModalHeaderData? = nil
            if chrome.rightImage { right = ModalHeaderData(image: rightImage, handler: {}, isCloseButton: chrome.rightChrome) }
            if let t = chrome.rightText { right = ModalHeaderData(title: t, handler: {}, isCloseButton: false) }
            return (left: left, center: ModalHeaderData(title: chrome.title, subtitle: chrome.subtitle), right: right)
        }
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

    static func page(_ size: NSSize) -> String {
        """
        VStack(spacing: 0) {
            Rect().fill(.accent).frame(height: 70).fillWidth()
            VStack(spacing: 10) {
                Text("Modal content behind the header").foreground(.text)
                HStack(spacing: 8) { Rect().fill(.red).frame(width: 60, height: 40).cornerRadius(8) Rect().fill(.green).frame(width: 60, height: 40).cornerRadius(8) }
                Text("Content behind the buttons").foreground(.secondary)
            }.padding(top: 16).fillWidth()
            Spacer()
            Rect().fill(.red).frame(height: 70).fillWidth()
        }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
        """
    }

    static func q(_ s: String) -> String { "\"\(s)\"" }

    static func loomPage(_ c: Chrome, _ size: NSSize) -> String {
        let height = size.height
        var args = ["height: \(Int(height))", "title: \(q(c.title))", "close: \(c.close)", "glass: \(c.glass)", "closeImage: \"lab.modalClose\""]
        if let s = c.subtitle { args.append("subtitle: \(q(s))") }
        if c.rightImage { args.append(c.rightChrome ? "rightImage: \"lab.modalRight\"" : "rightImage: \"lab.modalRight.raw\""); args.append("rightChrome: \(c.rightChrome)") }
        if let t = c.rightText { args.append("rightText: \(q(t))") }
        if let a = c.accept { args.append("accept: \(q(a))"); args.append("buttons: \(q(c.layout))") }
        if let x = c.cancel { args.append("cancel: \(q(x))") }
        if c.edgeOnlyWhenActive { args.append(c.hideTitle ? "fadeHeader: active, hideTitle: !active" : "fadeHeader: active") }
        if c.extra { args.append("extraImage: \"lab.modalRight.white\"") }
        if c.cancelLeft { args.append("cancelLeft: true") }
        if let b = c.barHeight { args.append("bar: \(Int(b))") }
        if c.loading { args.append("loading: true") }
        if c.destructive { args.append("destructive: true") }
        if c.hidden { args.append("acceptHidden: true") }
        if c.image { args.append("acceptImage: \"lab.modalRight.white\"") }
        if c.shadow { args.append("shadow: true") }
        if !c.fade { args.append("fade: false") }
        if !c.enabled { args.append("enabled: false") }
        if c.filled { args.append("cancelStyle: \"filled\"") }
        if let f = c.footer { args.append("footer: \(q(f))"); args.append("bar: \(bar(c))") }
        let inner = page(size).replacingOccurrences(of: ".frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)", with: ".frame(height: \(Int(size.height))).fillWidth()")
        return (c.edgeOnlyWhenActive ? "state active = false\n" : "") + """
        ModalPage(\(args.joined(separator: ", "))) {
            \(inner)
        }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
        """
    }

    static func footerLayout(_ c: Chrome) -> TextViewLayout? {
        guard let f = c.footer else { return nil }
        let layout = TextViewLayout(.initialize(string: f, color: presentation.colors.grayText, font: .normal(12)), alignment: .center)
        layout.measure(width: content.width - 40)
        return layout
    }

    static func bar(_ c: Chrome) -> CGFloat {
        footerLayout(c).map { 40 + $0.layoutSize.height + 30 } ?? c.barHeight ?? 60
    }

    static func total(_ c: Chrome) -> NSSize {
        NSSize(width: content.width, height: content.height + 56 + (c.accept != nil ? bar(c) : 0))
    }

    static func hideGlass(_ view: NSView) {
        for v in view.subviews {
            if v is LiquidGlassView { v.isHidden = true }
            hideGlass(v)
        }
    }

    static func open(_ c: Chrome) -> LabInput {
        .act(legacy: { root in
            guard let host = root as? ModalsScene.LegacyHost, let window = root.window as? Window else { return }
            let env = ModalsScene.currentEnv
            System.blurEnabled = c.glass
            let full = total(c)
            let controller = ChromeModal(ModalsScene.view(page(full), full, env), size: content, chrome: c, closeImage: env.images.image("lab.modalClose.raw"), rightImage: env.images.image("lab.modalRight.raw"))
            showModal(with: controller, for: window, animated: false)
            controller.modal?.resize(with: NSSize(width: content.width, height: content.height + 1), animated: false)
            controller.modal?.resize(with: content, animated: false)
            controller.modal?.updateLocalizationAndTheme(theme: presentation)
            if !c.enabled { controller.modalInteractions?.updateEnables(false) }
            if c.loading || c.destructive || c.hidden || c.image || c.shadow {
                let image = c.image ? env.images.image("lab.modalRight.raw") : nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                controller.modalInteractions?.updateDone { button in
                    if c.hidden { button.isHidden = true }
                    if c.destructive { button.set(background: presentation.colors.redUI, for: .Normal) }
                    if let image { button.set(image: image, for: .Normal); button.autohighlight = false; button.buttonImageInset = 6 }
                    if c.shadow {
                        let shadow = NSShadow()
                        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
                        shadow.shadowOffset = NSSize(width: 0, height: -3)
                        shadow.shadowBlurRadius = 8
                        button.shadow = shadow
                    }
                    if c.loading {
                        button.set(text: "", for: .Normal)
                        button.userInteractionEnabled = false
                        let indicator = ProgressIndicator(frame: NSMakeRect(0, 0, 20, 20))
                        indicator.progressColor = presentation.colors.underSelectedColor
                        button.addSubview(indicator)
                        indicator.center()
                    }
                    button.apply(state: .Normal)
                }
                }
            }
            if !c.glass, let container = controller.view.superview { hideGlass(container) }
            if !c.glass, let container = controller.view.superview { hideGlass(container) }
            legacyOpen = [controller]
            _ = host
        }, loom: { wrap in
            guard let host = wrap as? ModalsScene.LoomHost, let parent = wrap.window?.contentView else { return }
            let env = ModalsScene.currentEnv
            let full = total(c)
            let modal = LoomModalView.present(ModalsScene.view(loomPage(c, full), full, env), size: full, in: parent, style: ModalsScene.style(env, ModalsScene.Options()), appear: .bottomToCenter, animated: false)
            host.modals.append(modal)
        })
    }

    static func variant(_ name: String, _ c: Chrome) -> LabVariant {
        var v = LabVariant(name: name, size: ModalsScene.size, legacy: ModalsScene.legacy, loom: ModalsScene.backPage)
        v.tgWindow = true
        v.loomWrap = ModalsScene.loomWrap
        v.inputs = [open(c), .act(legacy: { _ in pump(0.4) }, loom: { _ in pump(0.4) })]
        return v
    }

    static func activate(_ name: String, _ c: Chrome) -> LabVariant {
        var v = variant(name, c)
        v.animate = .act(legacy: { _ in
            guard let c = legacyOpen.last else { return }
            c.modal?.makeHeaderState(state: .active, animated: true)
            if let mask = c.view.layer?.mask as? CAGradientLayer, let a = mask.animation(forKey: "locations") as? CABasicAnimation {
                print("modalchrome legacy mask locations duration \(a.duration) curve \(a.timingFunction.map { "\($0)" } ?? "-") from \(a.fromValue ?? "-") to \(a.toValue ?? "-") model \(mask.locations ?? [])")
            } else if let mask = c.view.layer?.mask {
                print("modalchrome legacy mask keys \(mask.animationKeys() ?? []) model \((mask as? CAGradientLayer)?.locations ?? [])")
            }
        }, loom: { wrap in
            guard let modal = (wrap as? ModalsScene.LoomHost)?.modals.last, let view = modal.content as? LoomView else { return }
            view.runtime.set("active", .bool(true))
            view.updateNow()
            func walk(_ l: CALayer) {
                if let g = l as? CAGradientLayer, let a = g.animation(forKey: "locations") as? CABasicAnimation {
                    print("modalchrome loom mask locations duration \(a.duration) curve \(a.timingFunction.map { "\($0)" } ?? "-") from \(a.fromValue ?? "-") model \(g.locations ?? [])")
                }
                l.sublayers?.forEach(walk)
                if let m = l.mask { walk(m) }
            }
            if let root = view.layer { walk(root) }
        })
        return v
    }

    static func active(_ name: String, _ c: Chrome) -> LabVariant {
        var v = activate(name, c)
        if let a = v.animate { v.inputs.append(a); v.inputs.append(.act(legacy: { _ in pump(0.5) }, loom: { _ in pump(0.5) })) }
        v.animate = nil
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("title-plain", Chrome()),
            variant("subtitle-plain", Chrome(subtitle: "Subtitle under the title")),
            variant("long-title-plain", Chrome(title: "A very long modal title that needs two lines to fit between the buttons")),
            variant("no-close-plain", Chrome(close: false)),
            variant("right-chrome-plain", Chrome(rightImage: true, rightChrome: true)),
            variant("right-image-plain", Chrome(rightImage: true)),
            variant("right-text-plain", Chrome(rightText: "Edit")),
            variant("no-buttons-plain", Chrome(accept: nil)),
            variant("single-plain", Chrome(accept: "Continue")),
            variant("glass-buttons-plain", Chrome(accept: "Save", cancel: "Cancel", layout: "glass")),
            variant("plain-cancel", Chrome(accept: "Save", cancel: "Cancel", layout: "plain")),
            variant("plain-accept", Chrome(accept: "OK", layout: "plain")),
            variant("single-disabled-plain", Chrome(accept: "Continue", enabled: false)),
            variant("plain-disabled", Chrome(accept: "Save", cancel: "Cancel", layout: "plain", enabled: false)),
            variant("glass-filled-plain", Chrome(accept: "Save", cancel: "Cancel", layout: "glass", filled: true)),
            variant("single-footer-plain", Chrome(accept: "Continue", footer: "By continuing you agree to the terms of the service and the privacy policy of this lab.")),
            variant("title-glass", Chrome(glass: true)),
            variant("edge-normal-plain", Chrome(edgeOnlyWhenActive: true)),
            activate("edge-activate-plain", Chrome(edgeOnlyWhenActive: true)),
            active("edge-active-plain", Chrome(edgeOnlyWhenActive: true)),
            variant("single-glass", Chrome(accept: "Continue", glass: true)),
            variant("extra-plain", Chrome(accept: "Translate", extra: true)),
            variant("cancel-left-plain", Chrome(accept: "Agree", cancel: "Decline", layout: "plain", cancelLeft: true, barHeight: 50)),
            variant("destructive-plain", Chrome(accept: "Delete", destructive: true)),
            variant("hidden-plain", Chrome(accept: "Continue", hidden: true)),
            variant("image-plain", Chrome(accept: "Share", image: true)),
            variant("shadow-plain", Chrome(accept: "Continue", shadow: true)),
            variant("nofade-plain", Chrome(accept: "Continue", fade: false)),
            variant("hide-title-plain", Chrome(edgeOnlyWhenActive: true, hideTitle: true)),
            active("hide-title-active-plain", Chrome(edgeOnlyWhenActive: true, hideTitle: true)),
            variant("right-text-long-plain", Chrome(title: "A very long modal title that needs two lines to fit between", rightText: "Select All")),
            variant("right-image-long-plain", Chrome(title: "A very long modal title that needs two lines to fit between", rightImage: true)),
        ]
    }
}

extension ModalChromeScene {
    static func perfSide(_ side: String, count: Int) {
        let env = Runner.env(dark: false)
        ModalsScene.labTheme(env)
        System.blurEnabled = false
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: ModalsScene.size, env: env, tgWindow: true)
        let legacy = side == "legacy"
        host.install(ModalsScene.view(ModalsScene.backPage, ModalsScene.size, env))
        let chrome = Chrome(subtitle: "Subtitle", accept: "Continue", glass: true)
        let full = total(chrome)
        let legacyDoc = try! LabLoom.compile(page(full))
        let loomDoc = try! LabLoom.compile(loomPage(chrome, full))
        func make() -> LoomView {
            let v = LabLoom.make(legacy ? legacyDoc : loomDoc, env: env, size: full, state: [:])
            v.updateNow()
            return v
        }
        let closeImage = env.images.image("lab.modalClose.raw")
        CATransaction.flush()
        pump(0.3)
        let layers0 = Double(host.window.contentView?.layer.map(PerfSide.countLayers) ?? 0)
        let mem0 = PerfSide.footprintKB()
        var legacyModals: [ChromeModal] = []
        var loomModals: [LoomModalView] = []
        var openMS = 0.0
        let (i0, _) = PerfSide.counts()
        for _ in 0..<count {
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy, let window = host.window as? Window {
                    let c = ChromeModal(make(), size: content, chrome: chrome, closeImage: closeImage, rightImage: nil)
                    showModal(with: c, for: window, animated: false)
                    c.modal?.resize(with: NSSize(width: content.width, height: content.height + 1), animated: false)
                    c.modal?.resize(with: content, animated: false)
                    legacyModals.append(c)
                } else {
                    loomModals.append(LoomModalView.present(make(), size: full, in: host.canvas, style: ModalsScene.style(env, ModalsScene.Options()), appear: .bottomToCenter, animated: false))
                }
                CATransaction.flush()
                openMS += (CACurrentMediaTime() - t) * 1000
            }
        }
        let (i1, _) = PerfSide.counts()
        pump(0.3)
        let memory = PerfSide.footprintKB() - mem0
        let layers = (Double(host.window.contentView?.layer.map(PerfSide.countLayers) ?? 0) - layers0) / Double(count)
        let (j0, _) = PerfSide.counts()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let (j1, _) = PerfSide.counts()
        var weak: [() -> Bool] = []
        for _ in 0..<count {
            autoreleasepool {
                if legacy, let c = legacyModals.popLast() {
                    weak var w = c
                    weak.append { w == nil }
                    c.modal?.close(animationType: .noneDelayed(duration: 0))
                } else if let m = loomModals.popLast() {
                    weak var w = m
                    weak.append { w == nil }
                    m.close(.noneDelayed(0))
                }
                CATransaction.flush()
            }
        }
        pump(0.5)
        let n = Double(count)
        print("perf open=\(openMS / n)")
        print("perf openMInstr=\(i1 - i0)")
        print("perf memory=\(memory)")
        print("perf idleMInstr=\(j1 - j0)")
        print("perf layers=\(layers)")
        print("perf released=\(Double(weak.filter { $0() }.count) / Double(max(1, weak.count)))")
    }
}
