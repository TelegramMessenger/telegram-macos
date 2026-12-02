import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum NavigationBarsScene: LabScene {
    static let name = "navbars"
    static let summary = "TGUIKit NavigationBarView (TitledBarView, BackNavigationBar, TextButtonBarView, ImageBarView) in NavigationViewController vs the prelude NavigationBar in LoomNavigationView (K-008)"

    static let size = NavigationScene.size
    static let pointer = NavigationScene.pointer

    enum Right {
        case none
        case text(String)
        case image(String)
        case loading(String)
    }

    struct Bar {
        var title: String
        var status: String? = nil
        var back = false
        var right: Right = .none
        var glass = false
    }

    static let rootBody = """
    VStack(spacing: 12) {
        Text("Root screen").font(.title).foreground(.text)
        HStack(spacing: 8) { Rect().fill(.accent).frame(width: 60, height: 40).cornerRadius(8) Rect().fill(.red).frame(width: 60, height: 40).cornerRadius(8) }
        Text("Settings, chats and folders").foreground(.secondary)
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.background)
    """

    static let pushedBody = """
    VStack(spacing: 10) {
        Text("Pushed screen").font(.title).foreground(.text)
        Rect().fill(.green).frame(width: 140, height: 50).cornerRadius(10)
        Text("Back with a two-finger swipe").foreground(.accent)
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
    """

    static let underBody = """
    VStack(spacing: 0, alignment: .leading) {
        Rect().fill(.accent).frame(height: 24).fillWidth()
        Rect().fill(.red).frame(width: 200, height: 30)
        Rect().fill(.green).frame(width: 300, height: 30)
        Text("Content scrolled under the bar").foreground(.text).padding(leading: 20, top: 10)
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.background)
    """

    static func quote(_ s: String) -> String { "\"" + s + "\"" }

    static func loomBar(_ bar: Bar) -> String {
        var args = "title: \(quote(bar.title))"
        if let status = bar.status { args += ", status: \(quote(status))" }
        if bar.back { args += ", back: true" }
        args += ", glass: \(bar.glass)"
        var items = "Spacer()"
        switch bar.right {
        case .none: break
        case let .text(t): items += " BarTextButton(title: \(quote(t)), glass: \(bar.glass))"
        case let .image(i): items += " BarImageButton(image: \(quote(i)), glass: \(bar.glass))"
        case let .loading(t): items += " BarTextButton(title: \(quote(t)), glass: \(bar.glass), loading: true)"
        }
        return "NavigationBar(\(args)) { \(items) }"
    }

    static func loomPage(_ body: String, _ bar: Bar) -> String {
        "ZStack(alignment: .top) { \(body) \(loomBar(bar)) }.frame(width: \(Int(size.width)), height: \(Int(size.height)))"
    }

    final class BarPage: ViewController {
        let content: NSView
        let spec: Bar
        let images: LabImages
        init(_ content: NSView, _ spec: Bar, _ images: LabImages) {
            self.content = content
            self.spec = spec
            self.images = images
            super.init()
        }
        override var defaultBarTitle: String { spec.title }
        override var enableBack: Bool { spec.back }
        override func backSettings() -> (String, CGImage?) { ("", images.image("icon.navigationBack")) }
        override func getLeftBarViewOnce() -> BarView {
            let view = super.getLeftBarViewOnce()
            if !spec.glass { (view as? TextButtonBarView)?.button.setGlassEffectHidden(true) }
            return view
        }
        override func getRightBarViewOnce() -> BarView {
            switch spec.right {
            case .none:
                return BarView(controller: self)
            case let .text(t):
                let view = TextButtonBarView(controller: self, text: t)
                if !spec.glass { view.button.setGlassEffectHidden(true) }
                return view
            case let .image(name):
                let view = ImageBarView(controller: self, images.image(name)!)
                if !spec.glass { view.button.setGlassEffectHidden(true) }
                return view
            case let .loading(t):
                let view = TextButtonBarView(controller: self, text: t)
                if !spec.glass { view.button.setGlassEffectHidden(true) }
                return view
            }
        }
        override func loadView() {
            super.loadView()
            content.frame = view.bounds
            content.autoresizingMask = [.width, .height]
            view.addSubview(content)
            if let status = spec.status { setCenterStatus(status) }
            readyOnce()
        }
    }

    static func env() -> LabEnv { Runner.env(dark: presentation.colors.isDark) }

    static func body(_ source: String, _ env: LabEnv) -> LoomView { NavigationScene.page(source, env) }

    static func legacyRoot(_ rootSource: String, _ bar: Bar, blur: Bool = true) -> (LabEnv) -> NSView {
        { env in
            NavigationScene.labTheme(env)
            System.blurEnabled = blur
            let host = NavigationScene.LegacyHost(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            let nav = NavigationViewController(BarPage(body(rootSource, env), bar, env.images), nil)
            nav._frameRect = host.bounds
            nav.loadViewIfNeeded(host.bounds)
            nav.view.frame = host.bounds
            host.addSubview(nav.view)
            host.navigation = nav
            return host
        }
    }

    static func nav(_ root: NSView) -> NavigationViewController? { NavigationScene.nav(root) }

    static func setup(push: (String, Bar)?) -> LabInput {
        .act(legacy: { root in
            guard let nav = nav(root) else { return }
            (root.window as? LabTGWindow)?.pointer = root.convert(pointer, to: nil)
            nav.viewWillAppear(false)
            nav.viewDidAppear(false)
            if let (source, bar) = push {
                let env = env()
                nav.push(BarPage(body(source, env), bar, env.images), false)
            }
        }, loom: { wrap in
            (wrap.window as? LabWindow)?.pointer = wrap.convert(pointer, to: nil)
            guard let (source, bar) = push, let nav = wrap as? LoomNavigationView else { return }
            nav.push(NavigationScene.page(loomPage(source, bar), env()), animated: false)
        })
    }

    static func pushInput(_ source: String, _ bar: Bar) -> LabInput {
        .act(legacy: { root in
            let env = env()
            nav(root)?.push(BarPage(body(source, env), bar, env.images), true)
        }, loom: { wrap in
            (wrap as? LoomNavigationView)?.push(NavigationScene.page(loomPage(source, bar), env()))
        })
    }

    static func startLoading(hideSpinner: Bool) -> LabInput {
        .act(legacy: { root in
            guard let view = nav(root)?.controller.rightBarView as? TextButtonBarView else { return }
            view.isLoading = true
            func visit(_ v: NSView) {
                if v is ProgressIndicator { v.isHidden = hideSpinner }
                v.subviews.forEach(visit)
            }
            visit(view)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }, loom: { wrap in
            guard hideSpinner else { return }
            func visit(_ l: CALayer) {
                if String(describing: type(of: l)) == "SpinnerLayer" { l.isHidden = true }
                l.sublayers?.forEach(visit)
            }
            wrap.layer.map(visit)
        })
    }

    static let rootBar = Bar(title: "Settings")
    static let pushedBar = Bar(title: "Notifications", status: "3 chats muted", back: true, right: .text("Done"))

    static func variant(_ name: String, root: Bar = rootBar, rootSource: String = rootBody, push: (String, Bar)? = nil, inputs: [LabInput] = [], animate: LabInput? = nil, blur: Bool = true) -> LabVariant {
        var v = LabVariant(name: blur ? name : name + "-noblur", size: size, legacy: legacyRoot(rootSource, root, blur: blur), loom: loomPage(rootSource, root))
        v.tgWindow = true
        v.loomWrap = NavigationScene.loomWrap
        v.inputs = [setup(push: push)] + inputs
        v.animate = animate
        return v
    }

    static func swipe(_ total: CGFloat) -> LabInput {
        let half = (total - 8) / 2
        return NavigationScene.swipe([(4, NavigationScene.began), (4, NavigationScene.changed), (half, NavigationScene.changed), (half, NavigationScene.changed)])
    }

    static func crossfade() -> LabVariant {
        let bar = Bar(title: "Folders", right: .text("Edit"))
        let loom = """
        ZStack(alignment: .top) {
            \(rootBody)
            NavigationBar(title: "Folders", glass: false) {
                Spacer()
                ZStack(alignment: .trailing) {
                    BarTextButton(title: "Edit", glass: false).opacity(editing ? 0 : 1).animation(duration: 0.2, curve: "easeOut")
                    BarTextButton(title: "Done", glass: false).opacity(editing ? 1 : 0).animation(duration: 0.2, curve: "easeOut")
                }
            }
        }.frame(width: \(Int(size.width)), height: \(Int(size.height)))
        """
        var v = LabVariant(name: "swap-crossfade", size: size, legacy: legacyRoot(rootBody, bar), loom: loom, decls: "state editing = false")
        v.tgWindow = true
        v.loomWrap = NavigationScene.loomWrap
        v.inputs = [setup(push: nil)]
        v.legacyChange = { root in
            guard let top = nav(root)?.controller else { return }
            let done = TextButtonBarView(controller: top, text: "Done")
            done.button.setGlassEffectHidden(true)
            top.swapNavigationBar(leftView: nil, centerView: nil, rightView: done, animation: .crossfade)
        }
        v.loomChange = ["editing": .bool(true)]
        v.animate = .change
        return v
    }

    static func resize() -> LabVariant {
        let bar = Bar(title: "Username", right: .text("Done"))
        let loom = """
        ZStack(alignment: .top) {
            \(rootBody)
            NavigationBar(title: "Username", glass: false) {
                Spacer()
                BarTextButton(title: done, glass: false)
            }
        }.frame(width: \(Int(size.width)), height: \(Int(size.height)))
        """
        var v = LabVariant(name: "text-resize", size: size, legacy: legacyRoot(rootBody, bar), loom: loom, decls: "state done = \"Done\"")
        v.tgWindow = true
        v.loomWrap = NavigationScene.loomWrap
        v.inputs = [setup(push: nil)]
        v.legacyChange = { root in
            (nav(root)?.controller.rightBarView as? TextButtonBarView)?.set(text: "Save changes", for: .Normal)
        }
        v.loomChange = ["done": .string("Save changes")]
        v.animate = .change
        return v
    }

    static var controllerKey = 0

    static func perfVariant(glass: Bool) -> LabVariant {
        let barSize = NSSize(width: 400, height: 64)
        let spec = Bar(title: "Notifications", status: "3 chats muted", back: true, right: .text("Done"), glass: glass)
        let legacy: (LabEnv) -> NSView = { env in
            NavigationScene.labTheme(env)
            System.blurEnabled = true
            let canvas = LabCanvas(frame: NSRect(origin: .zero, size: barSize))
            canvas.wantsLayer = true
            let page = BarPage(NSView(), spec, env.images)
            page.loadViewIfNeeded()
            let bar = NavigationBarView(frame: canvas.bounds)
            canvas.addSubview(bar)
            bar.switchViews(left: page.leftBarView, center: page.centerBarView, right: page.rightBarView, controller: page, style: .none, animationStyle: page.animationStyle, liveSwiping: false)
            objc_setAssociatedObject(canvas, &controllerKey, page, .OBJC_ASSOCIATION_RETAIN)
            return canvas
        }
        let loom = "VStack(spacing: 0) { NavigationBar(title: title, status: \"3 chats muted\", back: true, fade: false, glass: \(glass)) { Spacer() BarTextButton(title: \"Done\", glass: \(glass)) } }.frame(width: 400, height: 64).background(.card)"
        var v = LabVariant(name: glass ? "bar-glass" : "bar", size: barSize, legacy: legacy, loom: loom, decls: "state title = \"Notifications\"")
        v.perfLegacyUpdate = { view in
            (objc_getAssociatedObject(view, &controllerKey) as? ViewController)?.setCenterTitle("Notification settings")
        }
        v.perfLegacyRevert = { view in
            (objc_getAssociatedObject(view, &controllerKey) as? ViewController)?.setCenterTitle("Notifications")
        }
        v.perfLoomUpdate = ["title": .string("Notification settings")]
        return v
    }

    static func motions(blur: Bool) -> [LabVariant] {
        let pushed = (pushedBody, pushedBar)
        return [
            variant("push", animate: pushInput(pushedBody, pushedBar), blur: blur),
            variant("pop", push: pushed, animate: NavigationScene.popInput(), blur: blur),
            variant("swipe-40", push: pushed, inputs: [swipe(40)], blur: blur),
            variant("swipe-80", push: pushed, inputs: [swipe(80)], blur: blur),
            variant("swipe-140", push: pushed, inputs: [swipe(140)], blur: blur),
            variant("swipe-fail", push: pushed, inputs: [swipe(80)], animate: NavigationScene.swipe([(0, NavigationScene.ended)]), blur: blur),
            variant("swipe-back", push: pushed, inputs: [swipe(140)], animate: NavigationScene.swipe([(0, NavigationScene.ended)]), blur: blur),
        ]
    }

    static func variants() -> [LabVariant] {
        let pushed = (pushedBody, pushedBar)
        return [
            variant("title"),
            variant("title-status", root: Bar(title: "Saved Messages", status: "last seen recently")),
            variant("title-long", root: Bar(title: "A very long navigation title that does not fit into the bar at all and must truncate", status: "status")),
            variant("back", push: (pushedBody, Bar(title: "Privacy", back: true))),
            variant("back-status-text", push: pushed),
            variant("image", root: Bar(title: "Chats", right: .image("lab.more.accent"))),
            variant("text", root: Bar(title: "Username", right: .text("Done"))),
            variant("text-loading", root: Bar(title: "Username", right: .loading("Done")), inputs: [startLoading(hideSpinner: true)]),
            variant("text-loading-spinner", root: Bar(title: "Username", right: .loading("Done")), inputs: [startLoading(hideSpinner: false)]),
            variant("under-bar", root: Bar(title: "Scrolled"), rootSource: underBody),
            variant("glass-back-text", push: (pushedBody, Bar(title: "Notifications", back: true, right: .text("Done"), glass: true))),
            variant("glass-image", root: Bar(title: "Chats", right: .image("lab.more.accent"), glass: true)),
        ] + motions(blur: true) + motions(blur: false) + [
            crossfade(),
            resize(),
            perfVariant(glass: false),
            perfVariant(glass: true),
        ]
    }
}
