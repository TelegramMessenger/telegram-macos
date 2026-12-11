#if DEBUG
import Cocoa
import LoomCompiler
import LoomTelegramAPI
import InlineStickers
import TGUIKit
import ColorPalette
import TelegramTheme
import ThemeSettings
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import LoomCompilerXPC
import SettingsUI
import Localization
import InputDataUI
import EntertainmentUI
import SwiftSignalKit
import TelegramMediaImages
import TelegramCore
import Postbox
import TelegramUtils
import LocalAnimations
import InputView
import TelegramMediaResources
import ApiCredentials
import MtProtoKit
import OpenSSLEncryption
import BuildConfig
import PasscodeUI
import MetalEngine
import InAppSettings
import TelegramContext

final class LoomParityLab {
    private let output: String
    private var windows: [NSWindow] = []
    private var keep: [Any] = []

    static func runIfRequested() -> Bool {
        guard let output = ProcessInfo.processInfo.environment["TG_LOOM_LAB"] else { return false }
        refuseStaleBuild(output: output)
        forceWindowAppearance()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let dark = ProcessInfo.processInfo.environment["TG_LOOM_LAB_DARK"] != nil
        telegramUpdateTheme(generateTheme(palette: dark ? nightAccentPalette : dayClassicPalette, cloudTheme: nil, bubbled: ProcessInfo.processInfo.environment["TG_LOOM_LAB_BUBBLED"] != nil, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
        AppLabs.hooks.loomUI().refresh()
        startProbeIfRequested(output: output)
        if wantsOfflineAccount() {
            LabOfflineAccount.start(output: output) { context in
                startAccountScene(output: output, context: context, offline: true)
            }
            app.run()
            return true
        }
        let lab = LoomParityLab(output: output)
        DispatchQueue.main.async { lab.run() }
        app.run()
        return true
    }

    private init(output: String) { self.output = output }

    static func forceWindowAppearance() {
        let active = ProcessInfo.processInfo.environment["TG_LOOM_LAB_WINDOW_STATE"] != "inactive"
        let block: @convention(block) (AnyObject) -> Bool = { _ in active }
        for name in ["hasKeyAppearance", "_hasKeyAppearance", "hasMainAppearance", "_hasMainAppearance", "_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus"] {
            guard let method = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        clipHeaderButtonShadows()
    }

    private static func clipHeaderButtonShadows() {
        guard ProcessInfo.processInfo.environment["TG_LOOM_LAB_HEADER_SHADOW"] != "1" else { return }
        func clip(_ view: NSView) {
            if NSStringFromClass(type(of: view)).hasSuffix("ModalHeaderView") {
                for case let button as ImageButton in view.subviews where button.layer?.masksToBounds == false {
                    button.layer?.masksToBounds = true
                }
                return
            }
            view.subviews.forEach(clip)
        }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            for window in NSApp.windows { if let root = window.contentView { clip(root) } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    static func staleBuildReason() -> String? {
        guard let macOS = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let dylib = macOS.appendingPathComponent("Telegram.debug.dylib")
        let core = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("PackageFrameworks/SharedCore.framework/Versions/A/SharedCore")
        func modified(_ url: URL) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        guard let linked = modified(dylib), let shared = modified(core), shared > linked else { return nil }
        return "stale app build: SharedCore (\(shared)) was linked after Telegram.debug.dylib (\(linked)). The build is still running or stopped after SharedCore, so classes compiled into the app dylib (InputDataUI modals and the other packages outside SharedCore) use older TGUIKit vtables and call the wrong methods (e.g. -[ModalBackground colorUsingColorSpaceName:]). Finish the build, then run the lab.\n"
    }

    static func refuseStaleBuild(output: String) {
        guard let reason = staleBuildReason() else { return }
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        try? reason.write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
        FileHandle.standardError.write(reason.data(using: .utf8) ?? Data())
        exit(3)
    }

    private let size = NSMakeSize(400, 460)

    private func window(_ x: CGFloat) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: NSMakePoint(x, -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.backgroundColor = theme.colors.listBackground
        windows.append(w)
        return w
    }

    private func runEditor() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        guard let screen = LoomScreenCatalog.bundledScreens().first(where: { $0.id == "settings.archive" }),
              let config = AppLabs.hooks.editorConfiguration(screen.id, screen.url) else {
            try? "no editor configuration".write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
            exit(1)
        }
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1240, height: 780))
        let window = UnfocusedLabWindow(contentRect: NSRect(x: -14000, y: 200, width: 1240, height: 780), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        window.orderFrontRegardless()
        windows.append(window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let r = (editor.source as NSString).range(of: "Screen {")
            editor.select(NSRange(location: NSMaxRange(r), length: 0))
            editor.type("\nHeader(text: l10n(\"Archive.Fol")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let report = "completions: \(editor.completionLabels.prefix(10).joined(separator: ", "))\nerror: \(editor.errorText ?? "none")\noutlined: \(editor.outlinedNodes.count)\n"
                try? report.write(toFile: self.output + "/editor.txt", atomically: true, encoding: .utf8)
                if let image = self.capture(windows: [window] + (window.childWindows ?? []).filter { $0.isVisible }) { self.write(image, "editor") }
                exit(0)
            }
        }
    }

    private func capture(windows: [NSWindow]) -> CGImage? {
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let rect = windows.dropFirst().reduce(windows[0].frame) { $0.union($1.frame) }
        return AppLabDiagnostics.capture(windows.reversed(), bounds: CGRect(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height))
    }

    private func runMotion() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let source = """
        state a = true
        state x = 0
        state on = true
        VStack(spacing: 10, alignment: .leading) {
            Rect().frame(width: 60, height: 60).fill(.accent).opacity(on ? 1 : 0.3).offset(x: x).animation(.bouncy).onDrag { if ended { x = 0 } else { x = dx } }.id("spring")
            Rect().frame(width: 40, height: 40).fill(.red).keyframes(scale: [1, 1.3, 1], duration: 0.4).id("keys")
            if a { Rect().frame(width: 30, height: 30).fill(.green).matched("m").id("small") } else { Rect().frame(width: 120, height: 50).fill(.green).padding(leading: 150).matched("m").id("large") }
            Button("go") { withAnimation(0.3) { a.toggle() } }.id("go")
        }.padding(20)
        """
        let w = window(-11000)
        guard let doc = try? Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded()) else { exit(1) }
        let view = LoomView(document: doc, context: AppLabs.hooks.loomUI().refresh(), frame: NSRect(origin: .zero, size: size))
        w.contentView = view
        view.updateNow()
        w.orderFrontRegardless()
        CATransaction.flush()
        var log: [String] = []
        func layer(_ id: String) -> CALayer? { view.element(id: id)?.renderObject as? CALayer }
        func sample(_ t: Double) {
            let spring = layer("spring")?.presentation()
            let keys = layer("keys")?.presentation()
            let moved = (layer("large") ?? layer("small"))?.presentation()
            log.append(String(format: "t=%.2f spring opacity %.3f tx %.1f; keys scale %.3f; matched x %.1f w %.1f", t, spring?.opacity ?? -1, spring?.transform.m41 ?? -1, (keys?.value(forKeyPath: "transform.scale") as? CGFloat) ?? -1, moved?.frame.minX ?? -1, moved?.frame.width ?? -1))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            view.runtime.set("on", .bool(false))
            view.runtime.set("x", .double(80))
            if let go = view.element(id: "go"), let tap = go.style.onTap { view.runtime.perform(action: tap, on: go) }
            view.updateNow()
            let start = CACurrentMediaTime()
            for t in [0.0, 0.05, 0.1, 0.2, 0.3, 0.5, 0.8, 1.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { sample(CACurrentMediaTime() - start) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                func running(_ l: CALayer) -> Int { (l.animationKeys()?.count ?? 0) + (l.sublayers ?? []).reduce(0) { $0 + running($1) } }
                log.append("animations still attached after settle: \(running(view.layer!))")
                try? (log.joined(separator: "\n") + "\n").write(toFile: self.output + "/motion.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
        }
    }

    private func runEffects() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let size = NSMakeSize(420, 300)
        let source = """
        VStack(spacing: 16, alignment: .leading) {
            HStack(spacing: 16) {
                Rect().frame(width: 110, height: 70).cornerRadius(16).gradient(colors: ["accent", "purple"], angle: 0)
                Rect().frame(width: 110, height: 70).cornerRadius(16).gradient(colors: ["yellow", "orange", "red"], type: "radial")
                Rect().frame(width: 110, height: 70).cornerRadius(16).fill("card").shadow(color: "accent", radius: 12, y: 6, opacity: 0.5)
            }
            HStack(spacing: 16) {
                Text("Blurred").font(.title).padding(12).background("green").cornerRadius(10).blur(3)
                Rect().frame(width: 80, height: 60).cornerRadius(10).gradient(colors: ["teal", "indigo"], angle: 90).rotation3D(40, axis: "y")
                Rect().frame(width: 90, height: 60).gradient(colors: ["pink", "orange"], angle: 45).mask("capsule")
                Rect().frame(width: 60, height: 60).fill("blue").mask("circle")
            }
            HStack(spacing: 16) {
                Path("M0 0 L10 0 L5 8 Z").frame(width: 60, height: 50).fill("red")
                Path("M2 12 C2 4 12 4 12 12 C12 4 22 4 22 12 Q22 18 12 24 Q2 18 2 12 Z").frame(width: 60, height: 60).fill("pink").border("red", 2)
                Path("m0 10 h20 v-10 l10 15 l-10 15 v-10 h-20 z").frame(width: 70, height: 50).border("accent", 3)
            }
        }.padding(20)
        """
        let loomWindow = window(-11000)
        loomWindow.setContentSize(size)
        do {
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
            let view = LoomView(document: doc, context: AppLabs.hooks.loomUI().refresh(), frame: NSRect(origin: .zero, size: size))
            loomWindow.contentView = view
            view.updateNow()
        } catch {
            try? "\(error)".write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
        }
        loomWindow.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let b = self.capture(loomWindow) { self.write(b, "loom") }
            exit(0)
        }
    }

    private func run() {
        if let name = ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"], name.contains("."), runPackagedScene(name) {
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "strengthmeter" {
            runStrengthMeter()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "controls" {
            runControls()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "shaders" {
            runShaders()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "effects" {
            runEffects()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "motion" {
            runMotion()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "editor" {
            runEditor()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "mediathumbs" {
            runMediaThumbs()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "service" {
            try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            var report = "bundled: \(LoomCompilerClient.isServiceBundled)\n"
            func compile(_ label: String, _ source: String) {
                let t0 = CACurrentMediaTime()
                do {
                    let doc = try LoomCompilation.document(source, prelude: LoomPrelude.telegram, libraries: AppLabs.hooks.loomLibraries(), trust: .app)
                    report += String(format: "%@: ok %d nodes %.1f ms\n", label, doc.nodes.count, (CACurrentMediaTime() - t0) * 1000)
                } catch {
                    report += String(format: "%@: error %@ %.1f ms\n", label, "\(error)", (CACurrentMediaTime() - t0) * 1000)
                }
            }
            let logout = (try? String(contentsOf: LoomScreenCatalog.bundledScreens().first { $0.id == "settings.logout" }!.url, encoding: .utf8)) ?? ""
            compile("first", logout)
            for i in 0..<5 { compile("warm\(i)", logout) }
            compile("error", "VStack {\n  Foo()\n}")
            compile("deep", String(repeating: "VStack { ", count: 60_000))
            let pids = Process()
            pids.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            pids.arguments = ["-f", "LoomCompileService.xpc"]
            let pipe = Pipe()
            pids.standardOutput = pipe
            try? pids.run()
            pids.waitUntilExit()
            let found = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n")
            report += "service pids: \(found)\n"
            for pid in found { kill(pid_t(pid) ?? 0, SIGKILL) }
            Thread.sleep(forTimeInterval: 0.5)
            compile("after kill", logout)
            compile("again", logout)
            Thread.sleep(forTimeInterval: 11)
            compile("after cooldown", logout)
            compile("warm again", logout)
            try? report.write(toFile: output + "/service.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "confirm" {
            try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            let w = Window(contentRect: NSRect(x: -12000, y: 0, width: 500, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = View(frame: NSRect(x: 0, y: 0, width: 500, height: 520))
            w.orderFrontRegardless()
            windows.append(w)
            var calls: [String] = []
            guard let controller = try? LoomScreenController(settingsLoomScreen("settings.logout"), environment: AppLabs.hooks.loomUI(), titleKey: "LogoutOptions.Title") else { exit(1) }
            let stub = LoomLibraries(LoomTelegramLibraries.declarations)
            for name in ["account.logout", "account.add", "navigate.passcode", "navigate.storage", "navigate.changePhone", "navigate.support", "navigate.faq"] {
                stub.implementAction(name) { _, _ in calls.append(name) }
            }
            controller.libraries = stub
            controller.set("logoutText", .string("Are you sure you want to log out?"))
            stub.implementAction("ui.closeModals") { _, _ in calls.append("ui.closeModals") }
            controller.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 500, height: 520))
            w.contentView?.addSubview(controller.view)
            controller.loomView?.updateNow()
            keep.append(controller)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let handled = controller.handle("primary")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if let image = self.capture(w) { self.write(image, "confirm") }
                    let report = "handled: \(handled)\ncalls: \(calls)\nwindow subviews: \(w.contentView?.subviews.count ?? 0)\n"
                    try? report.write(toFile: self.output + "/confirm.txt", atomically: true, encoding: .utf8)
                    exit(0)
                }
            }
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "leaks" {
            try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            var report = ""
            var leaked = 0
            let only = ProcessInfo.processInfo.environment["TG_LOOM_LAB_LEAKS"].map { Set($0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }) }
            for screen in LoomScreenCatalog.bundledScreens() where only?.contains(screen.id) ?? true {
                let bundleURL = screen.url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                guard let bundle = Bundle(url: bundleURL) else { continue }
                var survivors = 0
                for _ in 0..<10 {
                    weak var weakController: LoomScreenController?
                    weak var weakView: LoomView?
                    autoreleasepool {
                        let w = NSWindow(contentRect: NSRect(x: -12000, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
                        w.isReleasedWhenClosed = false
                        if let controller = try? LoomScreenController(.bundled(id: screen.id, bundle: bundle), environment: AppLabs.hooks.loomUI(), titleKey: "") {
                            controller.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 400, height: 600))
                            w.contentView = controller.view
                            w.orderFrontRegardless()
                            controller.viewWillAppear(false)
                            controller.viewDidAppear(false)
                            controller.loomView?.updateNow()
                            controller.viewWillDisappear(false)
                            controller.viewDidDisappear(false)
                            weakController = controller
                            weakView = controller.loomView
                        }
                        w.contentView = nil
                        w.close()
                    }
                    for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
                    if weakController != nil || weakView != nil { survivors += 1 }
                }
                leaked += survivors
                report += "\(screen.id): \(survivors == 0 ? "freed" : "LEAKED \(survivors)/10")\n"
                try? report.write(toFile: output + "/leaks.txt", atomically: true, encoding: .utf8)
            }
            report += leaked == 0 ? "no leaks\n" : "leaks: \(leaked)\n"
            try? report.write(toFile: output + "/leaks.txt", atomically: true, encoding: .utf8)
            exit(leaked == 0 ? 0 : 2)
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "tools" {
            try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            guard let tools = AppLabs.hooks.agentTools() else { exit(1) }
            let calls: [(String, [String: Any])] = [
                ("loom_list_screens", [:]),
                ("loom_strings", ["query": "archive folders", "limit": 2]),
                ("loom_check", ["source": "state unmuted = false\nText(\"x\")", "id": "settings.archive"]),
                ("loom_render", ["id": "settings.archive", "theme": "Night", "width": 420, "height": 560, "state": ["newChatsAvailable": true]]),
            ]
            var report = ""
            for (name, args) in calls {
                let result = tools.call(name, args)
                let data = (try? JSONSerialization.data(withJSONObject: result.filter { $0.key != "tree" }, options: [.sortedKeys])) ?? Data()
                report += name + " " + String(decoding: data, as: UTF8.self) + "\n"
            }
            try? report.write(toFile: output + "/tools.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "signing" {
            try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            let resolver = AppLabs.hooks.loomUI().resolver
            let probe = Data("loom-signing-probe".utf8)
            let first = resolver.signer?.signature(fileName: "probe.loom", data: probe)
            let second = resolver.signer?.signature(fileName: "probe.loom", data: probe)
            let report = "signer \(resolver.signer != nil), required \(resolver.requireSignatures), key \(first != nil ? "available" : "unavailable"), stable \(first != nil && first == second)\n"
            try? report.write(toFile: output + "/signing.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "theme" {
            AppLabs.hooks.exportTheme(URL(fileURLWithPath: output))
            exit(0)
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "l10n" {
            runL10n()
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "groupCallDisplayAsLoom" {
            runGroupCallDisplayAsLoom()
            return
        }
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        try? "unknown scene: \(ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] ?? "none")\n".write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
        exit(1)
    }

    private func runGroupCallDisplayAsLoom() {
        applyLabTheme()
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let variant = ProcessInfo.processInfo.environment["TG_LOOM_LAB_VARIANT"] ?? "default"
        let canBeScheduled = variant != "join"
        let schedule = variant == "scheduled"
        let fixedNow = 1_700_000_000
        func record(_ id: Int, _ title: String, isChannel: Bool = false, isGroup: Bool = false, subscribers: Int? = nil) -> Value {
            .record(["id": .string(String(id)), "title": .string(title), "avatar": .string(""), "isChannel": .bool(isChannel), "isGroup": .bool(isGroup), "subscribers": subscribers.map { .int($0) } ?? .null])
        }
        let stubs = LoomLibraries([LoomTelegramLibraries.calls, LoomTelegramLibraries.dateSelector, LoomStandardLibrary.time])
        AppLabs.hooks.implementGroupCallSchedule(stubs)
        stubs.implementSource("time.now") { _, _, update in
            update(.double(Double(fixedNow)))
            return {}
        }
        stubs.implementSource("calls.displayAs") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "isGroup": .bool(false),
                "account": record(1, "Lab Account"),
                "peers": .list(variant == "alone" ? [] : [record(2, "Lab Channel", isChannel: true, subscribers: 125), record(3, "Lab Group", isGroup: true, subscribers: 250)]),
            ]))
            return {}
        }
        stubs.implementAction("calls.startRTMP") { _, _ in }
        let bundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("CallsUI_CallsUI.bundle")) } ?? .main
        let state: [String: Value] = [
            "canBeScheduled": .bool(canBeScheduled),
            "selected": .string("1"),
            "schedule": .bool(schedule),
            "scheduleDate": .int(fixedNow + 7200),
            "revealed": .bool(variant == "revealed"),
        ]
        let meta: [String: Value] = variant == "creator" ? ["cancelButton": .string("DisplayMeAs.StartWith")] : [:]
        guard let loomModal = LoomScreens.make(.bundled(id: "calls.displayas", bundle: bundle), environment: AppLabs.hooks.loomUI(), account: nil, title: canBeScheduled ? AppLabs.hooks.loomUI().context.localize("DisplayMeAs.New.Title") : nil, state: state, libraries: stubs, meta: meta) as? LoomModalController else {
            try? "Could not load calls.displayas.".write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
            exit(1)
        }
        let size = NSMakeSize(500, 640)
        let window = LabKeyWindow(contentRect: NSRect(origin: NSMakePoint(-11000, -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = theme.colors.background
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.orderFrontRegardless()
        windows.append(window)
        keep.append(loomModal)
        showModal(with: loomModal, for: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            guard let image = self.capture(window) else {
                try? "Could not capture the display-as window.".write(toFile: self.output + "/error.txt", atomically: true, encoding: .utf8)
                exit(1)
            }
            self.write(image, "loom")
            exit(0)
        }
    }

    private func runControllers(_ size: NSSize, legacy: ViewController, loom: ViewController?, captureAfter: Double = 1.5, sRGB: Bool = false, navigation: Bool = false, keyed: Bool = false, shimmerPhase: Double? = nil, validateCapture: (() -> Bool)? = nil) {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        func host(_ x: CGFloat, _ controller: ViewController) -> NSWindow {
            guard navigation else { return plainHost(x, controller) }
            let rect = NSRect(origin: NSMakePoint(x, -12000), size: size)
            let style: NSWindow.StyleMask = [.titled, .fullSizeContentView]
            let w = keyed ? LabKeyWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false) : Window(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.backgroundColor = theme.colors.listBackground
            if sRGB { w.colorSpace = .sRGB }
            let empty = ViewController()
            let nav = MajorNavigationController(ViewController.self, empty, w)
            nav.view.frame = NSRect(origin: .zero, size: size)
            w.contentView = nav.view
            nav.viewWillAppear(false)
            w.orderFrontRegardless()
            nav.viewDidAppear(false)
            nav.push(controller, false)
            windows.append(w)
            keep.append(nav)
            keep.append(controller)
            return w
        }
        func plainHost(_ x: CGFloat, _ controller: ViewController) -> NSWindow {
            let rect = NSRect(origin: NSMakePoint(x, -12000), size: size)
            let w = keyed ? LabKeyWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false) : NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = theme.colors.listBackground
            if sRGB { w.colorSpace = .sRGB }
            controller.view.frame = NSRect(origin: .zero, size: size)
            w.contentView = controller.view
            controller.viewWillAppear(false)
            w.orderFrontRegardless()
            controller.viewDidAppear(false)
            windows.append(w)
            keep.append(controller)
            return w
        }
        let tg0 = CACurrentMediaTime()
        let tgWindow = host(-12000, legacy)
        CATransaction.flush()
        let tgTime = (CACurrentMediaTime() - tg0) * 1000
        let lm0 = CACurrentMediaTime()
        let loomWindow = loom.map { host(-11000, $0) }
        #if arch(arm64)
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_METAL"] == "1" {
            (loomWindow ?? tgWindow).contentView?.layer?.addSublayer(MetalEngine.shared.rootLayer)
        }
        #endif
        CATransaction.flush()
        let loomTime = (CACurrentMediaTime() - lm0) * 1000
        DispatchQueue.main.asyncAfter(deadline: .now() + captureAfter) {
            if let validateCapture, !validateCapture() {
                try? "Packaged scene did not mount the expected controllers or controls.\n".write(toFile: self.output + "/error.txt", atomically: true, encoding: .utf8)
                exit(1)
            }
            func count(_ l: CALayer?) -> Int { l.map { 1 + ($0.sublayers ?? []).reduce(0) { $0 + count($1) } } ?? 0 }
            func views(_ v: NSView?) -> Int { v.map { 1 + $0.subviews.reduce(0) { $0 + views($1) } } ?? 0 }
            let timing = String(format: "host to first commit: tgui %.2f ms, loom %.2f ms\nlayers: tgui %d, loom %d; views: tgui %d, loom %d\n", tgTime, loomTime, count(tgWindow.contentView?.layer), count(loomWindow?.contentView?.layer), views(tgWindow.contentView), views(loomWindow?.contentView))
            try? timing.write(toFile: self.output + "/timing.txt", atomically: true, encoding: .utf8)
            func finish() {
                let a = keyed ? self.keyCapture(tgWindow) : self.capture(tgWindow)
                let b = loomWindow.flatMap { keyed ? self.keyCapture($0) : self.capture($0) }
                if let a = a { self.write(a, "tgui") }
                if let b = b { self.write(b, "loom") }
                if let a = a, let b = b { self.diff(a, b) }
                exit(0)
            }
            guard let shimmerPhase else { return finish() }
            let period = 1.5
            let now = CACurrentMediaTime()
            var frozen = now - fmod(now - 1.0, period) + shimmerPhase
            if frozen < now { frozen += period }
            for window in [tgWindow, loomWindow].compactMap({ $0 }) {
                guard let root = window.contentView?.layer else { continue }
                root.speed = 0
                root.timeOffset = frozen
            }
            CATransaction.flush()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: finish)
        }
    }

    private func runL10n() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let counts = [0, 1, 2, 5, 21]
        let source = counts.map { "Text(l10n(\"AIAssistant.SafetyController.Folders_other\", \($0)))" }.joined(separator: "\n")
        var report = ""
        do {
            let doc = try Document(data: LoomCompiler.compile("VStack {\n\(source)\n}", prelude: LoomPrelude.telegram).encoded())
            let view = LoomView(document: doc, context: AppLabs.hooks.loomUI().refresh(), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
            view.updateNow()
            var texts: [String] = []
            view.runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            var mismatches = 0
            for (count, text) in zip(counts, texts) {
                let expected = L.aiAssistant.safetyControllerFolders(count)
                if text != expected { mismatches += 1 }
                report += "\(count): loom \"\(text)\", Swift \"\(expected)\"\n"
            }
            report += "mismatches \(mismatches)\n"
        } catch {
            report = "\(error)\n"
        }
        try? report.write(toFile: output + "/l10n.txt", atomically: true, encoding: .utf8)
        exit(0)
    }

    private func writeModalDiff(_ legacy: CGImage, _ loom: CGImage, modal: LoomModalController, window: Window) {
        writeModalDiff(legacy, loom, screen: modal.screen, window: window)
    }

    private func writeModalDiff(_ legacy: CGImage, _ loom: CGImage, screen: LoomScreenController, window: Window) {
        let scale = window.backingScaleFactor
        let frame = screen.view.convert(screen.view.bounds, to: nil)
        let viewTop = window.frame.height - frame.maxY
        let band = Int(((viewTop + screen.modalTopInset) * scale).rounded()) ..< Int(((viewTop + screen.modalTopInset + screen.listHeight) * scale).rounded())
        let shift = Int(((Double(ProcessInfo.processInfo.environment["TG_LOOM_LAB_MODAL_SHIFT"] ?? "") ?? 10) * scale).rounded())
        let legacyFrame = "modal frames: window height \(window.frame.height), loom view \(frame)\n"
        try? (modalDiff(legacy, loom, band: band, shift: shift) + legacyFrame).write(toFile: output + "/modal.txt", atomically: true, encoding: .utf8)
    }

    fileprivate func runPackagedScene(_ name: String, context: (any AccountContextProtocol)? = nil) -> Bool {
        guard let type = NSClassFromString("LoomLabScene_" + name.replacingOccurrences(of: ".", with: "_")) as? NSObject.Type else { return false }
        let environment = ProcessInfo.processInfo.environment
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let scene = type.init()
        if let context, scene.responds(to: NSSelectorFromString("setContext:")) {
            scene.setValue(context, forKey: "context")
        }
        if let context, scene.responds(to: NSSelectorFromString("rootNavigation")) {
            let fallback = MajorNavigationController(ViewController.self, ViewController(), context.window)
            keep.append(fallback)
            AppLabs.hooks.setBindings(context, AccountContextBindings(rootNavigation: { [weak scene] in
                (scene?.value(forKey: "rootNavigation") as? MajorNavigationController) ?? fallback
            }, mainController: { ViewController() }, globalSearch: { _, _, _ in }, entertainment: { [weak context] in
                context.map { makeEntertainmentController($0) } ?? ViewController()
            }, switchSplitLayout: { _ in }, needFullsize: {}, displayUpgradeProgress: { _ in }))
        }
        if let variant = environment["TG_LOOM_LAB_VARIANT"], scene.responds(to: NSSelectorFromString("setVariant:")) {
            scene.setValue(variant, forKey: "variant")
        }
        if let context, number(scene, "rootNavigation") == 1 {
            let navigationWindow = Window(contentRect: NSMakeRect(-13000, -12000, 400, 400), styleMask: [.borderless], backing: .buffered, defer: false)
            navigationWindow.isReleasedWhenClosed = false
            windows.append(navigationWindow)
            let navigation = MajorNavigationController(ViewController.self, ViewController(), navigationWindow)
            keep.append(navigation)
            AppLabs.hooks.setBindings(context, AccountContextBindings(rootNavigation: { navigation }))
        }
        func dimension(_ key: String, sceneKey: String, fallback: Double) -> CGFloat {
            if let value = environment[key].flatMap(Double.init), value.isFinite, value > 0 { return CGFloat(value) }
            return CGFloat(number(scene, sceneKey) ?? fallback)
        }
        let size = NSMakeSize(dimension("TG_LOOM_LAB_WIDTH", sceneKey: "width", fallback: 600),
                              dimension("TG_LOOM_LAB_HEIGHT", sceneKey: "height", fallback: 800))
        func fail(_ text: String) -> Bool {
            try? text.write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
            exit(1)
        }
        guard let legacy = scene.perform(NSSelectorFromString("legacy"))?.takeUnretainedValue() as? ViewController else { return fail("\(name): legacy() returned no ViewController") }
        guard let loom = scene.perform(NSSelectorFromString("loom:"), with: AppLabs.hooks.loomUI())?.takeUnretainedValue() as? ViewController else { return fail("\(name): loom(_:) returned no ViewController") }
        if let screen = (loom as? LoomScreenController) ?? (loom as? LoomModalController)?.screen {
            try? "\(screen.origin)\n".write(toFile: output + "/origin.txt", atomically: true, encoding: .utf8)
        }
        guard let legacyModal = legacy as? ModalViewController, let loomModal = loom as? ModalViewController else {
            let selector = NSSelectorFromString("validateCapture")
            let validateCapture: (() -> Bool)? = scene.responds(to: selector) ? {
                (scene.perform(selector)?.takeUnretainedValue() as? NSNumber)?.boolValue == true
            } : nil
            runControllers(size, legacy: legacy, loom: loom, captureAfter: number(scene, "settle") ?? 1.5, sRGB: number(scene, "sRGB") == 1, navigation: number(scene, "navigation") == 1, keyed: number(scene, "keyed") == 1, shimmerPhase: number(scene, "shimmerPhase"), validateCapture: validateCapture)
            return true
        }
        func modalWindow(_ x: CGFloat) -> Window {
            let window = LabKeyWindow(contentRect: NSRect(origin: NSMakePoint(x, -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = theme.colors.background
            window.contentView = View(frame: NSRect(origin: .zero, size: size))
            window.orderFrontRegardless()
            windows.append(window)
            return window
        }
        let legacyWindow = modalWindow(-12000)
        let loomWindow = modalWindow(-11000)
        keep.append(legacyModal)
        keep.append(loomModal)
        showTimedModals(legacy: legacyModal, loom: loomModal, legacyWindow: legacyWindow, loomWindow: loomWindow, animated: false) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (self.number(scene, "settle") ?? 1.0)) {
                guard let a = self.keyCapture(legacyWindow), let b = self.keyCapture(loomWindow) else {
                    _ = fail("could not capture both windows")
                    return
                }
                self.write(a, "tgui")
                self.write(b, "loom")
                self.diff(a, b)
                if let modal = loomModal as? LoomModalController {
                    self.writeModalDiff(a, b, modal: modal, window: loomWindow)
                }
                exit(0)
            }
        }
        return true
    }

    private func number(_ scene: NSObject, _ key: String) -> Double? {
        scene.responds(to: NSSelectorFromString(key)) ? (scene.value(forKey: key) as? NSNumber)?.doubleValue : nil
    }

    private func runMediaThumbs() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let size = NSMakeSize(400, 120)
        let photo = generateImage(NSMakeSize(320, 200), contextGenerator: { size, ctx in
            ctx.setFillColor(NSColor(rgb: 0x2E8B57).cgColor)
            ctx.fill(size.bounds)
            ctx.setFillColor(NSColor(rgb: 0xF5A623).cgColor)
            ctx.fillEllipse(in: NSMakeRect(40, 30, 140, 140))
            ctx.setFillColor(NSColor(rgb: 0x3D7EBB).cgColor)
            ctx.fill(NSMakeRect(200, 20, 90, 160))
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(NSMakeRect(0, 95, 320, 10))
        }, scale: 1)!
        let rep = NSBitmapImageRep(cgImage: photo)
        let data = rep.representation(using: .png, properties: [:])!
        let dimensions = NSMakeSize(320, 200)
        let placeholder = extensionImage(fileExtension: "pdf")
        let thumbs: [(id: String, frame: NSRect, corners: ImageCorners, data: Data?)] = [
            ("a", NSMakeRect(20, 20, 40, 40), ImageCorners(radius: .cornerRadius), data),
            ("b", NSMakeRect(80, 20, 60, 40), ImageCorners(radius: .cornerRadius), data),
            ("c", NSMakeRect(160, 20, 40, 40), ImageCorners(radius: 20), data),
            ("d", NSMakeRect(220, 20, 50, 70), ImageCorners(topLeft: .Corner(12), topRight: .Corner(4), bottomLeft: .Corner(0), bottomRight: .Corner(8)), data),
            ("f", NSMakeRect(290, 20, 40, 40), ImageCorners(radius: .cornerRadius), nil),
        ]
        func host(_ x: CGFloat) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(origin: NSMakePoint(x, -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = theme.colors.listBackground
            windows.append(w)
            return w
        }
        let tgWindow = host(-12000)
        let board = View(frame: NSRect(origin: .zero, size: size))
        board.backgroundColor = theme.colors.listBackground
        tgWindow.contentView = board
        var legacy: [String: TransformImageView] = [:]
        for thumb in thumbs {
            let view = TransformImageView(frame: thumb.frame)
            board.addSubview(view)
            legacy[thumb.id] = view
            let arguments = TransformImageArguments(corners: thumb.corners, imageSize: dimensions.aspectFilled(thumb.frame.size), boundingSize: thumb.frame.size, intrinsicInsets: NSEdgeInsets())
            if !view.hasImage { view.layer?.contents = placeholder }
            if let data = thumb.data {
                view.setSignal(.single(LoomMediaImages.localTransformation(data: data, scale: System.backingScale)), clearInstantly: false, animate: true)
            }
            view.set(arguments: arguments)
        }
        tgWindow.orderFrontRegardless()
        let loomWindow = host(-11000)
        let images = LoomMediaImages()
        var items: [String: LoomMediaImages.Item] = [:]
        for (i, thumb) in thumbs.enumerated() {
            if let data = thumb.data {
                items[thumb.id] = .localPhoto(id: Int64(1000 + i), data: data, dimensions: dimensions, placeholder: placeholder)
            } else {
                items[thumb.id] = LoomMediaImages.Item(media: TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(2000 + i)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), dimensions: nil, placeholder: placeholder, signal: { _ in .complete() })
            }
        }
        images.update(items)
        let source = """
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 20) {
                Image("media:a").frame(width: 40, height: 40).cornerRadius(5).id("a")
                Image("media:b").frame(width: 60, height: 40).cornerRadius(5).id("b")
                Image("media:c").frame(width: 40, height: 40).cornerRadius(20).id("c")
                Image("media:d").frame(width: 50, height: 70).cornerRadius(topLeading: 12, topTrailing: 4, bottomLeading: 0, bottomTrailing: 8).id("d")
                Image("media:f").frame(width: 40, height: 40).cornerRadius(5).id("f")
            }
            Spacer()
        }.padding(top: 20, leading: 20).fillWidth().frame(height: 120)
        """
        var loomView: LoomView?
        do {
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
            let view = LoomView(document: doc, context: AppLabs.hooks.loomUI().refresh(), frame: NSRect(origin: .zero, size: size), images: images)
            loomWindow.contentView = view
            view.updateNow()
            loomView = view
        } catch {
            try? "\(error)".write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
        }
        loomWindow.orderFrontRegardless()
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            var report = "loads live: \(images.activeLoads)\n"
            if let view = loomView {
                for thumb in thumbs {
                    guard let proxy = view.interactionView(id: thumb.id) as? LoomInteractionView, let old = legacy[thumb.id] else { report += "\(thumb.id): no proxy\n"; continue }
                    let a = old.convert(old.bounds, to: nil), b = proxy.convert(proxy.bounds, to: nil)
                    let copy = proxy.copy() as? NSView
                    let snapshot = proxy.elementSnapshot
                    let legacyCopy = (old.copy() as? NSView)?.layer?.contents
                    let equalBytes: Bool = {
                        guard let s = snapshot, let l = legacyCopy, CFGetTypeID(l as CFTypeRef) == CGImage.typeID else { return false }
                        let li = l as! CGImage
                        guard s.width == li.width, s.height == li.height else { return false }
                        let colorSpace = CGColorSpaceCreateDeviceRGB()
                        let x = self.pixels(s, colorSpace: colorSpace)
                        let y = self.pixels(li, colorSpace: colorSpace)
                        return zip(x, y).allSatisfy { abs(Int($0) - Int($1)) <= 2 }
                    }()
                    report += "\(thumb.id): legacy \(a) loom \(b) frames \(a == b ? "equal" : "differ"), copy \(copy?.frame.size ?? .zero), snapshot \(snapshot.map { "\($0.width)x\($0.height)" } ?? "nil") vs legacy copy \(equalBytes ? "equal" : "differ")\n"
                }
            }
            try? report.write(toFile: self.output + "/interaction.txt", atomically: true, encoding: .utf8)
            let a = self.capture(tgWindow)
            let b = self.capture(loomWindow)
            if let a = a { self.write(a, "tgui") }
            if let b = b { self.write(b, "loom") }
            if let a = a, let b = b { self.diff(a, b) }
            exit(0)
        }
    }

    private func keyCapture(_ window: NSWindow) -> CGImage? {
        window.makeKeyAndOrderFront(nil)
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return capture(window)
    }

    private func capture(_ window: NSWindow) -> CGImage? {
        return AppLabDiagnostics.capture(window)
    }

    private func differing(_ a: CGImage, _ b: CGImage) -> Int {
        guard a.width == b.width, a.height == b.height else { return Int.max }
        let pa = pixels(a), pb = pixels(b)
        var n = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            var d = 0
            for c in 0..<3 { d = max(d, abs(Int(pa[i + c]) - Int(pb[i + c]))) }
            if d > 2 { n += 1 }
        }
        return n
    }

    private func pixels(_ image: CGImage, colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!) -> [UInt8] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(ctx.makeImage()!.dataProvider!.data! as Data)
    }

    private func diff(_ a: CGImage, _ b: CGImage) {
        guard a.width == b.width, a.height == b.height else {
            try? "size mismatch \(a.width)x\(a.height) vs \(b.width)x\(b.height)".write(toFile: output + "/diff.txt", atomically: true, encoding: .utf8)
            return
        }
        let pa = pixels(a), pb = pixels(b)
        var out = [UInt8](repeating: 0, count: pa.count)
        var differ = 0, maxDelta = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            var d = 0
            for c in 0..<3 { d = max(d, abs(Int(pa[i + c]) - Int(pb[i + c]))) }
            maxDelta = max(maxDelta, d)
            if d > 2 { differ += 1; out[i] = 255; out[i + 3] = 255 } else { out[i] = pa[i] / 3; out[i + 1] = pa[i + 1] / 3; out[i + 2] = pa[i + 2] / 3; out[i + 3] = 255 }
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        if let provider = CGDataProvider(data: Data(out) as CFData),
           let image = CGImage(width: a.width, height: a.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: a.width * 4, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
            write(image, "diff")
        }
        let report = profile(pa, a.width, a.height, "tgui") + profile(pb, b.width, b.height, "loom") + profile(pa, a.width, a.height, "tgui-card", bgX: profileX.0, xRange: profileX.1) + profile(pb, b.width, b.height, "loom-card", bgX: profileX.0, xRange: profileX.1) + "pixels \(a.width * a.height), differing (delta > 2) \(differ), max delta \(maxDelta)\n"
        try? report.write(toFile: output + "/diff.txt", atomically: true, encoding: .utf8)
    }

    private func modalDiff(_ a: CGImage, _ b: CGImage, band: Range<Int>, shift: Int) -> String {
        guard a.width == b.width, a.height == b.height else { return "size mismatch\n" }
        let pa = pixels(a), pb = pixels(b), w = a.width
        var content = (0, 0), rest = (0, 0)
        for y in 0..<a.height {
            let inBand = band.contains(y)
            if !inBand, y >= band.upperBound, y < band.upperBound + shift { continue }
            let ya = inBand ? y + shift : y
            guard ya < a.height else { continue }
            for x in 0..<w {
                let i = (ya * w + x) * 4, j = (y * w + x) * 4
                var d = 0
                for c in 0..<3 { d = max(d, abs(Int(pa[i + c]) - Int(pb[j + c]))) }
                if inBand {
                    content.1 = max(content.1, d)
                    if d > 2 { content.0 += 1 }
                } else {
                    rest.1 = max(rest.1, d)
                    if d > 2 { rest.0 += 1 }
                }
            }
        }
        return "content rows \(band.lowerBound)-\(band.upperBound) vs legacy \(shift) px lower: differing (delta > 2) \(content.0), max delta \(content.1)\nrest unshifted, legacy's extra \(shift) px skipped: differing (delta > 2) \(rest.0), max delta \(rest.1)\n"
    }

    private var profileX: (Int, Range<Int>) {
        let parts = (ProcessInfo.processInfo.environment["TG_LOOM_LAB_PROFILE_X"] ?? "").split(separator: ",").compactMap { Int($0) }
        return parts.count == 3 ? (parts[0], parts[1]..<parts[2]) : (60, 44..<756)
    }

    private func profile(_ p: [UInt8], _ w: Int, _ h: Int, _ name: String, bgX: Int = 2, xRange: Range<Int>? = nil) -> String {
        func px(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * w + x) * 4; return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2])) }
        var out = "\(name):\n"
        var start = -1
        var minX = w, maxX = 0
        for y in 0...h {
            var any = false
            if y < h {
                let bg = px(bgX, y)
                for x in (xRange ?? 0..<w).clamped(to: 0..<w) {
                    let c = px(x, y)
                    if abs(c.0 - bg.0) + abs(c.1 - bg.1) + abs(c.2 - bg.2) > 24 { any = true; minX = min(minX, x); maxX = max(maxX, x) }
                }
            }
            if any && start < 0 { start = y }
            if !any && start >= 0 {
                out += "  y \(start)-\(y - 1) x \(minX)-\(maxX)\n"
                start = -1; minX = w; maxX = 0
            }
        }
        return out
    }

    private func write(_ image: CGImage, _ name: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output + "/" + name + ".png"))
    }

}
private func makeEntertainmentController<Context: AccountContextProtocol>(_ context: Context) -> ViewController {
    EntertainmentViewController(size: NSMakeSize(350, 350), context: context)
}

private final class LabKeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

private func exit(_ code: Int32) -> Never {
    fflush(nil)
    _exit(code)
}

private final class UnfocusedLabWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

extension LoomParityLab {
    private static var accountLab: LoomParityLab?

    static func startAccountSceneIfRequested(context: any AccountContextProtocol) {
        guard let output = ProcessInfo.processInfo.environment["TG_LOOM_ACCOUNT_LAB"], accountLab == nil else { return }
        refuseStaleBuild(output: output)
        forceWindowAppearance()
        startAccountScene(output: output, context: context, offline: false)
    }

    static let offlineAccountScenes: Set<String> = ["media-account", "settings-resize", "plugin-history-reads"]

    static func wantsOfflineAccount(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        guard environment["TG_LOOM_LAB_OFFLINE_ACCOUNT"] != "0", let scene = environment["TG_LOOM_LAB_SCENE"] else { return false }
        return offlineAccountScenes.contains(scene) || packagedSceneNeedsAccount(scene)
    }

    static func packagedSceneNeedsAccount(_ name: String) -> Bool {
        guard name.contains("."), let type = NSClassFromString("LoomLabScene_" + name.replacingOccurrences(of: ".", with: "_")) as? NSObject.Type else { return false }
        return type.init().responds(to: NSSelectorFromString("setContext:"))
    }

    private static func whenAccountPeerLoaded(_ context: any AccountContextProtocol, deadline: Date, _ run: @escaping () -> Void) {
        if context.myPeer != nil || Date() > deadline {
            run()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                whenAccountPeerLoaded(context, deadline: deadline, run)
            }
        }
    }

    private static func startAccountScene(output: String, context: any AccountContextProtocol, offline: Bool) {
        let environment = ProcessInfo.processInfo.environment
        let lab = LoomParityLab(output: output)
        accountLab = lab
        if let name = environment["TG_LOOM_LAB_SCENE"], name.contains("."), packagedSceneNeedsAccount(name) {
            whenAccountPeerLoaded(context, deadline: Date().addingTimeInterval(10)) {
                _ = lab.runPackagedScene(name, context: context)
            }
            return
        }
        if let name = ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"], name.contains("."), lab.runPackagedScene(name, context: context) {
            return
        }
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] == "media-account" {
            lab.runAccountMedia(context: context)
            return
        }
        if offline, environment["TG_LOOM_LAB_SCENE"] == "settings-resize" {
            whenAccountPeerLoaded(context, deadline: Date().addingTimeInterval(10)) {
                lab.runSettingsResize(context: context)
            }
            return
        }
        if offline, environment["TG_LOOM_LAB_SCENE"] == "plugin-history-reads" {
            lab.runPluginHistoryReads(context: context)
            return
        }
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        try? "unknown account scene: \(ProcessInfo.processInfo.environment["TG_LOOM_LAB_SCENE"] ?? "none")\n".write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
        exit(1)
    }

    private func runSettingsResize<Context: AccountContextProtocol>(context: Context) {
        applyLabTheme()
        let window = context.window
        let compact = CGSize(width: 460, height: 520)
        let expanded = CGSize(width: 294, height: 900)
        let navigation = MajorNavigationController(ViewController.self, ViewController(), window)
        AppLabs.hooks.setBindings(context, AccountContextBindings(rootNavigation: { navigation }))
        let controller = AccountViewController(context)
        controller._frameRect = CGRect(origin: .zero, size: compact)
        window.setContentSize(compact)
        window.backgroundColor = theme.colors.listBackground
        window.contentView = controller.view
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_VARIANT"] == "fixed-size-child" {
            controller.view.autoresizesSubviews = false
        }
        controller.viewWillAppear(false)
        window.orderFrontRegardless()
        controller.viewDidAppear(false)

        func probe() {
            func check(_ size: CGSize) -> (matches: Bool, report: String) {
                window.setContentSize(size)
                controller.view.layoutSubtreeIfNeeded()
                guard let screen = controller.view.subviews.first,
                      let view = screen.subviews.compactMap({ $0 as? LoomView }).first,
                      let scroll = view.firstScroll(), let search = view.element(id: "search"),
                      let stickers = view.element(id: "stickers") else {
                    return (false, "Settings screen, list or search field did not mount")
                }
                view.updateNow()
                let searchFrame = view.rect(of: search)
                let stickersFrame = view.rect(of: stickers)
                let rowsVisible = size.height <= compact.height || (!stickersFrame.isEmpty && stickersFrame.maxY <= size.height)
                let matches = controller.view.bounds.size == size && screen.frame == controller.view.bounds
                    && view.bounds.size == size && scroll.frame.height > size.height - 160 && searchFrame.maxX <= size.width && rowsVisible
                return (matches, "pane=\(controller.view.bounds.size) screen=\(screen.frame.size) loom=\(view.bounds.size) scroll=\(scroll.frame.height) searchEnd=\(searchFrame.maxX) stickers=\(stickersFrame)")
            }
            let initial = check(compact)
            let grown = check(expanded)
            let shrunk = check(compact)
            let restored = check(expanded)
            let passed = initial.matches && grown.matches && shrunk.matches && restored.matches
            let report = [passed ? "PASS" : "FAIL", initial.report, grown.report, shrunk.report, restored.report].joined(separator: "\n")
            try? report.write(toFile: self.output + "/settings-resize.txt", atomically: true, encoding: .utf8)
            CATransaction.flush()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if let image = self.capture(window) { self.write(image, "loom") }
                exit(passed ? 0 : 1)
            }
        }
        var ready = false
        keep.append((controller.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { _ in
            ready = true
            DispatchQueue.main.async(execute: probe)
        }))
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            guard !ready else { return }
            try? "Settings did not load for the offline account.".write(toFile: self.output + "/error.txt", atomically: true, encoding: .utf8)
            exit(1)
        }
    }

    private func runPluginHistoryReads(context: any AccountContextProtocol) {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let path = output + "/plugin-history-reads.txt"
        let backend = AppLabs.hooks.historyReader(context)
        let peerId = LabOfflineAccount.aliceId
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let itemCount: (Value) -> Int = { value in
            if case let .record(fields) = value, case let .list(items)? = fields["items"] { return items.count }
            return value == .null ? -1 : 0
        }
        let allReads: [(name: String, filled: Bool, signal: Signal<Int, NoError>)] = [
            ("telegram.chats.lastMessages", true, backend.lastMessages(peerId, count: 1) |> map { $0.count }),
            ("telegram.messages.around", true, backend.messagesAround(peerId: peerId, messageId: messageId, count: 1) |> map(itemCount)),
            ("telegram.messages.history", true, backend.historyMessages(peerId: peerId, count: 1, cursor: nil) |> map(itemCount)),
            ("telegram.messages.window", true, backend.messagePaginationWindow(peerId: peerId, anchorId: nil, count: 1, cursor: nil, direction: "around") |> map(itemCount)),
            ("telegram.messages.linkPreviews", false, backend.messageLinkPreviews(peerId: peerId, messageId: nil, count: 1, cursor: nil) |> map(itemCount)),
            ("telegram.messages.threadTree", false, backend.messageThreadTree(peerId: peerId, rootMessageId: messageId, maxDepth: 1, maxNodes: 1) |> map { $0 == .null ? -1 : 0 })
        ]
        let only = ProcessInfo.processInfo.environment["TG_LOOM_LAB_VARIANT"]
        let reads = allReads.filter { only == nil || $0.name == only }
        var lines: [String] = []
        var passed = !reads.isEmpty
        func write(_ status: String) {
            try? ([status] + lines).joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        func run(_ index: Int) {
            guard index < reads.count else {
                write(passed ? "PASS" : "FAIL")
                exit(passed ? 0 : 1)
            }
            let read = reads[index]
            write("RUNNING \(read.name)")
            keep.append((read.signal |> take(1) |> map(Optional.init) |> timeout(5, queue: .mainQueue(), alternate: .single(nil)) |> deliverOnMainQueue).start(next: { count in
                passed = passed && count.map { $0 <= 1 && (!read.filled || $0 == 1) } == true
                lines.append("\(read.name)(count: 1): " + (count.map { "\($0) items" } ?? "no value in 5 s"))
                run(index + 1)
            }))
        }
        let newer = (2 ... 4).map { id in
            StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "Message \(id)", attributes: [], media: [])
        }
        keep.append((context.account.postbox.transaction { transaction -> Void in
            let _ = transaction.addMessages(newer, location: .UpperHistoryBlock)
            transaction.removeHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        } |> deliverOnMainQueue).start(completed: {
            run(0)
        }))
    }

    private func applyLabTheme() {
        let dark = ProcessInfo.processInfo.environment["TG_LOOM_LAB_DARK"] != nil
        telegramUpdateTheme(generateTheme(palette: dark ? nightAccentPalette : dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
        AppLabs.hooks.loomUI().refresh()
    }

}
extension LoomParityLab {
    fileprivate func runControls() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let size = NSMakeSize(420, 160)
        func labWindow(_ x: CGFloat) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(origin: NSMakePoint(x, -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = theme.colors.listBackground
            keep.append(w)
            return w
        }
        let icons = theme.icons
        let pairs: [(CGImage, CGImage, Bool)] = [
            (icons.chatToggleUnselected, icons.chatToggleSelected, false), (icons.chatToggleUnselected, icons.chatToggleSelected, true),
            (icons.chatToggleUnselected, icons.chatToggleSelected, false), (icons.chatToggleUnselected, icons.chatToggleSelected, true),
            (icons.chatGroupToggleUnselected, icons.chatGroupToggleSelected, true), (icons.chatToggleUnselected, icons.generalCheck, true)
        ]
        let names = [("icon.chatToggleUnselected", "icon.chatToggleSelected"), ("icon.chatToggleUnselected", "icon.chatToggleSelected"), ("icon.chatToggleUnselected", "icon.chatToggleSelected"), ("icon.chatToggleUnselected", "icon.chatToggleSelected"), ("icon.chatGroupToggleUnselected", "icon.chatGroupToggleSelected"), ("icon.chatToggleUnselected", "icon.generalCheck")]
        let legacyWindow = labWindow(-12000)
        let host = View(frame: NSRect(origin: .zero, size: size))
        legacyWindow.contentView = host
        let switchStates: [(Bool, Bool)] = [(false, true), (true, true), (false, false), (true, false), (false, true), (true, true)]
        var switches: [SwitchView] = []
        let tl = CACurrentMediaTime()
        for (i, st) in switchStates.enumerated() {
            let v = SwitchView(frame: NSRect(x: 20 + CGFloat(i) * 60 + 8, y: 20 + 8, width: 44, height: 24))
            v.setIsOn(st.0, animated: false)
            v.isEnabled = st.1
            host.addSubview(v)
            switches.append(v)
        }
        var checks: [SelectingControl] = []
        for (i, p) in pairs.enumerated() {
            let c = SelectingControl(unselectedImage: p.0, selectedImage: p.1, selected: p.2)
            c.setFrameOrigin(NSMakePoint(20 + CGFloat(i) * 60 + floor((60 - c.frame.width) / 2), 80 + floor((40 - c.frame.height) / 2)))
            host.addSubview(c)
            checks.append(c)
        }
        host.layoutSubtreeIfNeeded()
        CATransaction.flush()
        let legacyCreated = CACurrentMediaTime() - tl
        let switchCells = switchStates.enumerated().map { i, st in
            let on = i == 0 ? "s0" : i == 1 ? "s1" : "\(st.0)"
            let tap = i >= 4 ? ".onTap { }" : ""
            return "ZStack { Switch(on: \(on), enabled: \(st.1))\(tap).id(\"s\(i)\") }.frame(width: 60, height: 40)"
        }.joined(separator: "\n")
        let checkCells = pairs.enumerated().map { i, p in
            let sel = i == 0 ? "c0" : i == 1 ? "c1" : "\(p.2)"
            return "ZStack { Checkbox(selected: \(sel), selectedImage: \"\(names[i].1)\", unselectedImage: \"\(names[i].0)\") }.frame(width: 60, height: 40)"
        }.joined(separator: "\n")
        let source = """
        state s0 = false
        state s1 = true
        state c0 = false
        state c1 = true
        VStack(spacing: 20, alignment: .leading) {
            HStack(spacing: 0) {
        \(switchCells)
            }
            HStack(spacing: 0) {
        \(checkCells)
            }
        }.padding(leading: 20, top: 20)
        """
        let loomWindow = labWindow(-11000)
        var context = AppLabs.hooks.loomUI().refresh()
        context.nativeControls.remove(.toggle)
        guard let doc = try? Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded()) else {
            try? "compile failed".write(toFile: output + "/diff.txt", atomically: true, encoding: .utf8)
            exit(1)
        }
        let t0 = CACurrentMediaTime()
        let loom = LoomView(document: doc, context: context, frame: NSRect(origin: .zero, size: size))
        loomWindow.contentView = loom
        loom.updateNow()
        CATransaction.flush()
        let created = CACurrentMediaTime() - t0
        legacyWindow.orderFrontRegardless()
        loomWindow.orderFrontRegardless()
        var log: [String] = [String(format: "create + first commit: legacy %.2f ms (6 SwitchView + 6 SelectingControl), loom %.2f ms (whole LoomView)", legacyCreated * 1000, created * 1000)]
        func mouse(_ type: NSEvent.EventType, _ window: NSWindow, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let pressed = ProcessInfo.processInfo.environment["TG_LOOM_LAB_VARIANT"] == "pressedOn" ? 5 : 4
            switches[pressed].mouseDown(with: mouse(.leftMouseDown, legacyWindow, switches[pressed].convert(NSPoint(x: 22, y: 12), to: nil)))
            if let e = loom.element(id: "s\(pressed)") {
                let r = loom.rect(of: e)
                loom.mouseDown(with: mouse(.leftMouseDown, loomWindow, loom.convert(NSPoint(x: r.midX, y: r.midY), to: nil)))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard let a = self.capture(legacyWindow), let b = self.capture(loomWindow) else { exit(1) }
                self.write(a, "tgui")
                self.write(b, "loom")
                self.diff(a, b)
                log.append("static (switch off, on, disabled off, disabled on, one of the last two pressed; checks off, on, off, on, group on, generalCheck on): \(self.differing(a, b)) px over 2/255")
                switches[pressed].mouseUp(with: mouse(.leftMouseUp, legacyWindow, NSPoint(x: -100, y: -100)))
                loom.mouseUp(with: mouse(.leftMouseUp, loomWindow, NSPoint(x: -100, y: -100)))
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    let legacyRoot = host.layer!, loomRoot = loom.layer!
                    let start = CACurrentMediaTime()
                    switches[0].setIsOn(true, animated: true)
                    switches[1].setIsOn(false, animated: true)
                    checks[0].set(selected: true, animated: true)
                    checks[1].set(selected: false, animated: true)
                    CATransaction.flush()
                    let legacyUpdate = CACurrentMediaTime() - start
                    let startLoom = CACurrentMediaTime()
                    loom.runtime.set("s0", .bool(true))
                    loom.runtime.set("s1", .bool(false))
                    loom.runtime.set("c0", .bool(true))
                    loom.runtime.set("c1", .bool(false))
                    loom.updateNow()
                    CATransaction.flush()
                    log.append(String(format: "update (2 switches, 2 checks, animated): legacy %.2f ms, loom %.2f ms", legacyUpdate * 1000, (CACurrentMediaTime() - startLoom) * 1000))
                    legacyRoot.speed = 0
                    loomRoot.speed = 0
                    let times = [0.0, 0.075, 0.15, 0.225, 0.3, 0.247, 0.494, 0.741, 0.988]
                    func step(_ k: Int) {
                        guard k < times.count else {
                            try? (log.joined(separator: "\n") + "\n").write(toFile: self.output + "/controls.txt", atomically: true, encoding: .utf8)
                            exit(0)
                        }
                        let t = times[k]
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        legacyRoot.timeOffset = start + t
                        loomRoot.timeOffset = startLoom + t
                        CATransaction.commit()
                        CATransaction.flush()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            guard let a = self.capture(legacyWindow), let b = self.capture(loomWindow) else { exit(1) }
                            self.write(a, String(format: "tgui-t%03d", Int(t * 1000)))
                            self.write(b, String(format: "loom-t%03d", Int(t * 1000)))
                            log.append(String(format: "t=%.3f s: %d px over 2/255", t, self.differing(a, b)))
                            step(k + 1)
                        }
                    }
                    step(0)
                }
            }
        }
    }
}

#if DEBUG
extension LoomParityLab {
    fileprivate static func shaderSource(_ shade: String) -> String {
        """
        VStack(spacing: 0, alignment: .leading) {
            SectionGap()
            Header(text: "SHADERS")
            Card {
                LinkRow(title: "Language", id: "l", value: "English")
                RowSeparator()
                SwitchRow(title: "Sounds", on: true, id: "s")
            }\(shade)
            Footer(text: "A footer under the card, long enough to wrap onto a second line of text.")
            HStack(spacing: 12) {
                Rect().frame(width: 80, height: 40).cornerRadius(10).gradient(colors: ["accent", "purple"], angle: 0)\(shade)
                Text("Premium").padding(8).background("accent").foreground("white").cornerRadius(8)\(shade)
                Text("Plain text").foreground("secondary")\(shade)
            }.padding(h: 20)
        }.background(.background).fillHeight()
        """
    }

    fileprivate func runShaders() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        func host(_ x: CGFloat, _ source: String, _ size: NSSize) -> NSWindow? {
            let w = window(x)
            w.setContentSize(size)
            guard let doc = try? Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded()) else {
                try? "compile failed".write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
                return nil
            }
            let view = LoomView(document: doc, context: AppLabs.hooks.loomUI().refresh(), frame: NSRect(origin: .zero, size: size))
            w.contentView = view
            view.updateNow()
            w.orderFrontRegardless()
            return w
        }
        let size = NSMakeSize(400, 300)
        let gallery = """
        shader stripes \"\"\"
        LOOM_COLOR_EFFECT(stripes) {
            float band = step(0.5, fract((position.x + position.y) / loom_arg(u, 0, 12.0)));
            return mix(color, color * 0.6h, half(band));
        }
        \"\"\"
        VStack(spacing: 14, alignment: .leading) {
            HStack(spacing: 14) {
                Text("Grayscale").padding(10).background("green").foreground("white").cornerRadius(8).colorEffect("grayscale", 1)
                Text("Tint").padding(10).background("card").cornerRadius(8).colorEffect("tint", "red", 0.7)
                Text("Shimmer").padding(10).background("accent").foreground("white").cornerRadius(8).colorEffect("shimmer")
            }
            HStack(spacing: 14) {
                Text("Wave distortion").padding(10).background("orange").foreground("white").cornerRadius(8).distortionEffect("wave", 4, 30, 2)
                Rect().frame(width: 80, height: 50).gradient(colors: ["yellow", "red"], angle: 0).cornerRadius(8).layerEffect("pixellate", 8)
            }
            HStack(spacing: 14) {
                Text("Ripple").padding(16).background("purple").foreground("white").cornerRadius(8).layerEffect("ripple")
                MetalView("aurora").frame(width: 120, height: 60).cornerRadius(12)
                MetalView("aurora", "accent", "pink", "teal").frame(width: 120, height: 60).cornerRadius(12)
            }
            HStack(spacing: 14) {
                Text("Glow").padding(10).foreground("accent").layerEffect("glow", "accent", 6, 1)
                Text("Noise").padding(10).background("green").foreground("white").cornerRadius(8).colorEffect("noise", 0.3)
                MetalView("gradient", "accent", "pink", 45).frame(width: 80, height: 40).cornerRadius(8)
                Text("Inline block").padding(10).background("accent").foreground("white").cornerRadius(8).colorEffect("stripes", 10)
            }
        }.padding(20).background(.background).fillHeight()
        """
        let plain = host(-11000, LoomParityLab.shaderSource(""), size)
        let shaded = host(-10000, LoomParityLab.shaderSource(".shader(\"identity\")"), size)
        let shown = host(-9000, gallery, NSMakeSize(460, 300))
        (shown?.contentView as? LoomView)?.trust = .app
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if let a = plain.flatMap(self.capture), let b = shaded.flatMap(self.capture) {
                self.write(a, "tgui")
                self.write(b, "loom")
                self.diff(a, b)
            }
            if let g = shown.flatMap(self.capture) { self.write(g, "gallery") }
            exit(0)
        }
    }
}
#endif

private final class LabMediaSpy: LoomImageSource {
    let inner: LoomImageSource
    var log: [String] = []
    private let start = CACurrentMediaTime()
    init(_ inner: LoomImageSource) { self.inner = inner }
    func handles(_ name: String) -> Bool { inner.handles(name) }
    func appliesTransforms(_ name: String) -> Bool { inner.appliesTransforms(name) }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        inner.loadImage(name, size: size, scale: scale, options: options) { [weak self] image, animated in
            if let self { self.log.append(String(format: "%.2fs %@ %@ animated=%@", CACurrentMediaTime() - self.start, name, image.map { "\($0.width)x\($0.height)" } ?? "nil", animated ? "yes" : "no")) }
            update(image, animated)
        }
    }
}

extension LoomParityLab {
    private static var mediaLab: LoomParityLab?

    static func startMediaImagesSceneIfRequested(postbox: Postbox) {
        guard let output = ProcessInfo.processInfo.environment["TG_LOOM_MEDIA_LAB"], mediaLab == nil else { return }
        forceWindowAppearance()
        let lab = LoomParityLab(output: output)
        mediaLab = lab
        DispatchQueue.main.async { lab.runMediaImages(postbox: postbox) }
    }

    private static func labPhoto(_ size: NSSize) -> CGImage? {
        generateImage(size, contextGenerator: { size, ctx in
            let colors = [NSColor(0x3A7BD5).cgColor, NSColor(0xF5A623).cgColor, NSColor(0x7ED321).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.5, 1]) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.8).cgColor)
            ctx.fillEllipse(in: CGRect(x: size.width * 0.3, y: size.height * 0.25, width: size.width * 0.4, height: size.height * 0.5))
            ctx.setFillColor(NSColor(0x222222).cgColor)
            ctx.fill(CGRect(x: size.width * 0.1, y: size.height * 0.1, width: size.width * 0.15, height: size.height * 0.8))
        }, scale: 1)
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    fileprivate func runMediaImages(postbox: Postbox) {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        applyLabTheme()
        let mediaBox = postbox.mediaBox
        guard let full = LoomParityLab.labPhoto(NSMakeSize(1200, 800)), let thumb = LoomParityLab.labPhoto(NSMakeSize(90, 60)), let fullData = LoomParityLab.jpeg(full), let thumbData = LoomParityLab.jpeg(thumb) else { exit(3) }
        func photo(_ seed: Int64) -> (TelegramMediaImage, LocalFileMediaResource) {
            let small = LocalFileMediaResource(fileId: seed * 10 + 1), large = LocalFileMediaResource(fileId: seed * 10 + 2)
            mediaBox.storeResourceData(small.id, data: thumbData)
            let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: seed), representations: [
                TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 60), resource: small, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false),
                TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1200, height: 800), resource: large, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false),
            ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            return (image, large)
        }
        let seed = Int64.random(in: 1_000_000 ..< 1_000_000_000)
        let (a, aFull) = photo(seed), (b, _) = photo(seed + 1), (c, cFull) = photo(seed + 2)
        mediaBox.storeResourceData(cFull.id, data: fullData)
        let emojiResource = LocalFileMediaResource(fileId: seed * 10 + 7)
        if let tgs = LocalAnimatedSticker.duck_empty.data { mediaBox.storeResourceData(emojiResource.id, data: tgs) }
        let emojiFile = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: seed + 7), partialReference: nil, resource: emojiResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "", packReference: nil)], alternativeRepresentations: [])

        let disposed = Atomic<[String: Int]>(value: [:])
        let pipeline = LoomImagePipeline()
        LoomMessageImages.register(pipeline, prefix: LoomMessageImages.photoPrefix) { name, scale in
            let image = name == "photo:a" ? a : name == "photo:c" ? c : b
            let source = LoomMessageImages.photo(postbox: postbox, reference: .standalone(media: image), scale: scale)
            return .single(LoomMessageImages.Source(signal: source.signal |> afterDisposed { _ = disposed.modify { var d = $0; d[name, default: 0] += 1; return d } }, dimensions: source.dimensions))
        }
        LoomMessageImages.register(pipeline, prefix: LoomMessageImages.emojiPrefix) { _, scale in
            .single(LoomMessageImages.emoji(postbox: postbox, file: emojiFile, scale: scale))
        }
        let spy = LabMediaSpy(pipeline)
        var report = ""
        let size = NSMakeSize(280, 440)
        let photoFrame = NSRect(x: 20, y: 20, width: 240, height: 160)
        let fullFrame = NSRect(x: 20, y: 200, width: 240, height: 160)

        let legacyWindow = window(0)
        legacyWindow.setContentSize(size)
        let canvas = View(frame: NSRect(origin: .zero, size: size))
        canvas.backgroundColor = theme.colors.background
        let legacy = TransformImageView(frame: photoFrame)
        canvas.addSubview(legacy)
        legacyWindow.contentView = canvas
        legacy.setSignal(LoomMessageImages.photo(postbox: postbox, reference: .standalone(media: a), scale: System.backingScale).signal, animate: true)
        legacy.set(arguments: TransformImageArguments(corners: ImageCorners(radius: 12), imageSize: photoFrame.size, boundingSize: photoFrame.size, intrinsicInsets: NSEdgeInsets()))
        let legacyFull = TransformImageView(frame: fullFrame)
        canvas.addSubview(legacyFull)
        legacyFull.setSignal(LoomMessageImages.photo(postbox: postbox, reference: .standalone(media: c), scale: System.backingScale).signal, animate: true)
        legacyFull.set(arguments: TransformImageArguments(corners: ImageCorners(radius: 12), imageSize: fullFrame.size, boundingSize: fullFrame.size, intrinsicInsets: NSEdgeInsets()))
        legacyWindow.orderFrontRegardless()

        let loomWindow = window(600)
        loomWindow.setContentSize(size)
        let source = """
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 20) {
                Image("photo:a").frame(width: 240, height: 160).cornerRadius(12)
                Image("photo:c").frame(width: 240, height: 160).cornerRadius(12)
                Text { Span("Duck "); Span("🦆").emoji(77); Span(" emoji") }
            }.padding(leading: 20, top: 20)
        }.frame(width: 280, height: 440).background(.card)
        """
        guard let doc = try? LoomScreenSource.source(source).document() else { report += "compile failed\n"; try? report.write(toFile: output + "/report.txt", atomically: true, encoding: .utf8); exit(4) }
        let loom = LoomView(document: doc, context: AppLabs.hooks.loomUI().context, frame: NSRect(origin: .zero, size: size), images: spy, trust: .app)
        loomWindow.contentView = loom
        loomWindow.orderFrontRegardless()

        func crop(_ image: CGImage?, _ frame: NSRect) -> CGImage? {
            guard let image else { return nil }
            let k = CGFloat(image.width) / size.width
            return image.cropping(to: CGRect(x: frame.minX * k, y: frame.minY * k, width: frame.width * k, height: frame.height * k))
        }
        func shoot(_ stage: String, _ frame: NSRect) {
            let l = crop(capture(legacyWindow), frame), m = crop(capture(loomWindow), frame)
            if let l { write(l, "legacy-\(stage)") }
            if let m { write(m, "loom-\(stage)") }
            if let full = capture(loomWindow) { write(full, "loom-window-\(stage)") }
            if let l, let m {
                let pl = pixels(l), pm = pixels(m)
                var differ = 0, maxDelta = 0
                for i in stride(from: 0, to: min(pl.count, pm.count), by: 4) {
                    var d = 0
                    for c in 0..<3 { d = max(d, abs(Int(pl[i + c]) - Int(pm[i + c]))) }
                    maxDelta = max(maxDelta, d)
                    if d > 2 { differ += 1 }
                }
                report += "\(stage): \(l.width)x\(l.height), differing (delta > 2) \(differ), max delta \(maxDelta)\n"
            } else {
                report += "\(stage): capture failed\n"
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            shoot("thumbnail", photoFrame)
            shoot("full", fullFrame)
            report += "loads while waiting for the full size: \(pipeline.activeLoads)\n"
            mediaBox.storeResourceData(aFull.id, data: fullData)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                shoot("a-after-store", photoFrame)
                report += "loads after storing photo:a's full size: \(pipeline.activeLoads)\n"
                var cancelWindow: NSWindow? = self.window(1200)
                var cancelView: LoomView? = (try? LoomScreenSource.source("Image(\"photo:b\").frame(width: 120, height: 80).cornerRadius(8)").document()).map { LoomView(document: $0, context: AppLabs.hooks.loomUI().context, frame: NSRect(x: 0, y: 0, width: 120, height: 80), images: spy, trust: .app) }
                cancelWindow?.contentView = cancelView
                cancelWindow?.orderFrontRegardless()
                weak var weakCancel = cancelView
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    report += "photo:b (no full size) live loads \(pipeline.activeLoads), disposed \(disposed.with { $0["photo:b"] ?? 0 })\n"
                    cancelWindow?.contentView = nil
                    cancelWindow?.close()
                    cancelWindow = nil
                    cancelView = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        report += "photo:b after its view closed: live loads \(pipeline.activeLoads), disposed \(disposed.with { $0["photo:b"] ?? 0 }), view \(weakCancel == nil ? "freed" : "LEAKED")\n"
                        report += "photo:a disposed \(disposed.with { $0["photo:a"] ?? 0 })\n"
                        report += "deliveries:\n" + spy.log.joined(separator: "\n") + "\n"
                        try? report.write(toFile: self.output + "/report.txt", atomically: true, encoding: .utf8)
                        exit(0)
                    }
                }
            }
        }
    }
}

#if DEBUG
extension LoomParityLab {
    fileprivate func showTimedModals(legacy: ModalViewController, loom: ModalViewController, legacyWindow: Window, loomWindow: Window, animated: Bool = true, then next: @escaping () -> Void) {
        let loomFirst = ProcessInfo.processInfo.environment["TG_LOOM_LAB_ORDER"] == "loom"
        var show: [String: Double] = [:]
        var open: [String: Double] = [:]
        func count(_ l: CALayer?) -> Int { l.map { 1 + ($0.sublayers ?? []).reduce(0) { $0 + count($1) } } ?? 0 }
        func views(_ v: NSView?) -> Int { v.map { 1 + $0.subviews.reduce(0) { $0 + views($1) } } ?? 0 }
        func present(_ name: String, _ modal: ModalViewController, _ window: Window, then done: @escaping () -> Void) {
            let start = CACurrentMediaTime()
            showModal(with: modal, for: window, animated: animated)
            show[name] = (CACurrentMediaTime() - start) * 1000
            func poll() {
                if modal.view.window != nil {
                    CATransaction.flush()
                    open[name] = (CACurrentMediaTime() - start) * 1000
                    done()
                } else {
                    DispatchQueue.main.async(execute: poll)
                }
            }
            poll()
        }
        let first: (String, ModalViewController, Window) = loomFirst ? ("loom", loom, loomWindow) : ("legacy", legacy, legacyWindow)
        let second: (String, ModalViewController, Window) = loomFirst ? ("legacy", legacy, legacyWindow) : ("loom", loom, loomWindow)
        present(first.0, first.1, first.2) {
            present(second.0, second.1, second.2) {
                let timing = String(format: "show modal: legacy %.1f ms, loom %.1f ms; open to first commit: legacy %.1f ms, loom %.1f ms%@; layers %d vs %d; views %d vs %d\n", show["legacy"] ?? -1, show["loom"] ?? -1, open["legacy"] ?? -1, open["loom"] ?? -1, loomFirst ? " (loom first)" : " (legacy first)", count(legacy.view.layer), count(loom.view.layer), views(legacy.view), views(loom.view))
                try? timing.write(toFile: self.output + "/timing.txt", atomically: true, encoding: .utf8)
                next()
            }
        }
    }

}
#endif

extension LoomParityLab {
    fileprivate func runAccountMedia(context: any AccountContextProtocol) {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        applyLabTheme()
        let postbox = context.account.postbox
        let seeded: Signal<Void, NoError> = LabOfflineAccount.isOffline(context) ? LabOfflineAccount.seedMediaMessages(postbox, photo: LoomParityLab.labPhoto) : .single(Void())
        let found = seeded |> mapToSignal { _ -> Signal<(Message?, Message?, Int64?), NoError> in context.engine.messages.chatList(group: .root, count: 50) |> take(1) |> mapToSignal { list -> Signal<(Message?, Message?, Int64?), NoError> in
            let ids = list.items.compactMap { $0.renderedPeer.peer?.id }.filter { $0.namespace != Namespaces.Peer.SecretChat }
            return postbox.transaction { transaction -> (Message?, Message?, Int64?) in
                var photo: Message?, file: Message?, emoji: Int64?
                func complete(_ resource: MediaResource) -> Bool { postbox.mediaBox.completedResourcePath(resource) != nil }
                for id in ids {
                    transaction.scanTopMessages(peerId: id, namespace: Namespaces.Message.Cloud, limit: 400) { message in
                        for media in message.media {
                            if photo == nil, let image = media as? TelegramMediaImage, image.representations.contains(where: { complete($0.resource) }) { photo = message }
                            if file == nil, let f = media as? TelegramMediaFile {
                                if f.isSticker || f.isAnimatedSticker { file = message }
                                else if f.isVideo, !f.isInstantVideo, f.previewRepresentations.contains(where: { complete($0.resource) }) { file = message }
                            }
                        }
                        if emoji == nil, let attribute = message.attributes.compactMap({ $0 as? TextEntitiesMessageAttribute }).first {
                            for entity in attribute.entities { if case let .CustomEmoji(_, fileId) = entity.type { emoji = fileId; break } }
                        }
                        return photo == nil || file == nil || emoji == nil
                    }
                    if photo != nil, file != nil, emoji != nil { break }
                }
                return (photo, file, emoji)
            }
        } } |> deliverOnMainQueue
        _ = found.start(next: { [weak self] photoMessage, fileMessage, emojiId in
            self?.runAccountMedia(context: context, photoMessage: photoMessage, fileMessage: fileMessage, emojiId: emojiId)
        })
    }

    private func runAccountMedia(context: any AccountContextProtocol, photoMessage: Message?, fileMessage: Message?, emojiId: Int64?) {
        let postbox = context.account.postbox
        let scale = System.backingScale
        var report = "found: photo \(photoMessage != nil), file \(fileMessage != nil), emoji \(emojiId != nil)\n"
        func fitted(_ dimensions: CGSize?, _ box: CGFloat) -> NSSize {
            guard let d = dimensions, d.width > 0, d.height > 0 else { return NSMakeSize(box, box) }
            let s = d.aspectFitted(NSMakeSize(box, box))
            return NSMakeSize(max(1, s.width.rounded()), max(1, s.height.rounded()))
        }
        struct Item { let name: String; let loomName: String; let frame: NSRect; let signal: Signal<ImageDataTransformation, NoError>; let arguments: TransformImageArguments; let radius: CGFloat }
        var items: [Item] = []
        var y: CGFloat = 20
        if let message = photoMessage, let image = message.media.compactMap({ $0 as? TelegramMediaImage }).first {
            let size = fitted(largestImageRepresentation(image.representations)?.dimensions.size, 240)
            let frame = NSRect(x: 20, y: y, width: size.width, height: size.height)
            let source = LoomMessageImages.photo(postbox: postbox, reference: .message(message: MessageReference(message), media: image), scale: scale)
            items.append(Item(name: "photo", loomName: LoomMessageImages.name(photo: message.id), frame: frame, signal: source.signal, arguments: TransformImageArguments(corners: ImageCorners(radius: 12), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets()), radius: 12))
            y += size.height + 20
        }
        if let message = fileMessage, let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first {
            let sticker = file.isSticker || file.isAnimatedSticker
            let size = sticker ? NSMakeSize(160, 160) : fitted(file.dimensions?.size, 200)
            let frame = NSRect(x: 20, y: y, width: size.width, height: size.height)
            let source = LoomMessageImages.file(account: context.account, reference: .message(message: MessageReference(message), media: file), scale: scale)
            let dims = source.dimensions.width > 0 ? source.dimensions : size
            let arguments = sticker ? TransformImageArguments(corners: ImageCorners(), imageSize: dims.aspectFitted(size), boundingSize: size, intrinsicInsets: NSEdgeInsets()) : TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
            items.append(Item(name: sticker ? "file-sticker" : "file-video", loomName: LoomMessageImages.name(file: message.id), frame: frame, signal: source.signal, arguments: arguments, radius: sticker ? 0 : 8))
            y += size.height + 20
        }
        let emojiFrame = NSRect(x: 20, y: y, width: 64, height: 64)
        let size = NSMakeSize(280, y + 84)
        let legacyWindow = window(0)
        legacyWindow.setContentSize(size)
        let canvas = View(frame: NSRect(origin: .zero, size: size))
        canvas.backgroundColor = theme.colors.background
        legacyWindow.contentView = canvas
        for item in items {
            let view = TransformImageView(frame: item.frame)
            canvas.addSubview(view)
            view.setSignal(item.signal, animate: false)
            view.set(arguments: item.arguments)
        }
        let emojiView = TransformImageView(frame: emojiFrame)
        canvas.addSubview(emojiView)
        if let emojiId {
            _ = (context.inlinePacksContext.load(fileId: emojiId) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { file in
                guard let file else { return }
                let source = LoomMessageImages.emoji(postbox: postbox, file: file, scale: scale)
                emojiView.setSignal(source.signal, animate: false)
                emojiView.set(arguments: TransformImageArguments(corners: ImageCorners(), imageSize: source.dimensions.aspectFitted(emojiFrame.size), boundingSize: emojiFrame.size, intrinsicInsets: NSEdgeInsets()))
            })
        }
        legacyWindow.orderFrontRegardless()

        var lines: [String] = []
        for item in items {
            let corner = item.radius > 0 ? ".cornerRadius(\(Int(item.radius)))" : ""
            lines.append("Image(\"\(item.loomName)\").frame(width: \(Int(item.frame.width)), height: \(Int(item.frame.height)))\(corner)")
        }
        if let emojiId { lines.append("Image(\"\(LoomMessageImages.name(emoji: emojiId))\").frame(width: 64, height: 64)") }
        let source = """
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 20) {
                \(lines.joined(separator: "\n            "))
            }.padding(leading: 20, top: 20)
        }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
        """
        let loomWindow = window(600)
        loomWindow.setContentSize(size)
        guard let doc = try? LoomScreenSource.source(source).document() else {
            report += "compile failed\n"
            try? report.write(toFile: output + "/report.txt", atomically: true, encoding: .utf8)
            exit(4)
        }
        weak var weakLoom: LoomView?
        var loom: LoomView? = LoomView(document: doc, context: AppLabs.hooks.loomUI().context, frame: NSRect(origin: .zero, size: size), images: (context as? LoomUIContextProviding)?.loomImages, trust: .app)
        weakLoom = loom
        loomWindow.contentView = loom
        loomWindow.orderFrontRegardless()

        func crop(_ image: CGImage?, _ frame: NSRect) -> CGImage? {
            guard let image else { return nil }
            let k = CGFloat(image.width) / size.width
            return image.cropping(to: CGRect(x: frame.minX * k, y: frame.minY * k, width: frame.width * k, height: frame.height * k))
        }
        func shoot(_ name: String, _ frame: NSRect) {
            guard let l = crop(capture(legacyWindow), frame), let m = crop(capture(loomWindow), frame) else { report += "\(name): capture failed\n"; return }
            write(l, "legacy-\(name)")
            write(m, "loom-\(name)")
            let pl = pixels(l), pm = pixels(m)
            let bg = (Int(pl[0]), Int(pl[1]), Int(pl[2]))
            var differ = 0, maxDelta = 0, inkL = 0, inkM = 0
            for i in stride(from: 0, to: min(pl.count, pm.count), by: 4) {
                var d = 0
                for c in 0..<3 { d = max(d, abs(Int(pl[i + c]) - Int(pm[i + c]))) }
                maxDelta = max(maxDelta, d)
                if d > 2 { differ += 1 }
                if abs(Int(pl[i]) - bg.0) + abs(Int(pl[i + 1]) - bg.1) + abs(Int(pl[i + 2]) - bg.2) > 24 { inkL += 1 }
                if abs(Int(pm[i]) - bg.0) + abs(Int(pm[i + 1]) - bg.1) + abs(Int(pm[i + 2]) - bg.2) > 24 { inkM += 1 }
            }
            report += "\(name): \(l.width)x\(l.height), differing (delta > 2) \(differ), max delta \(maxDelta), non-background px legacy \(inkL) loom \(inkM)\n"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            for item in items { shoot(item.name, item.frame) }
            if emojiId != nil { shoot("emoji", emojiFrame) }
            loomWindow.contentView = nil
            loomWindow.close()
            loom = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                report += "loom view after close: \(weakLoom == nil ? "freed" : "LEAKED")\n"
                try? report.write(toFile: self.output + "/report.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
        }
    }

}

#if DEBUG
private final class LabStrengthMeter: View {
    private static let segmentCount = 3
    private static let segmentGap: CGFloat = 6
    private static let segmentHeight: CGFloat = 4
    private static let labelSpacing: CGFloat = 12

    static func title(_ level: Int) -> String {
        [ "", L.passcode.strengthEstimateWeak, L.passcode.strengthEstimateNormal, L.passcode.strengthEstimateStrong ][level]
    }

    static func color(_ level: Int) -> NSColor {
        switch level {
        case 1: return theme.colors.redUI
        case 2: return theme.colors.isDark ? NSColor(srgbRed: 1, green: 0.624, blue: 0.039, alpha: 1) : NSColor(srgbRed: 1, green: 0.584, blue: 0, alpha: 1)
        case 3: return theme.colors.greenUI
        default: return theme.colors.grayText
        }
    }

    static var labelWidth: CGFloat {
        [1, 2, 3].reduce(0) { width, level in
            let layout = TextViewLayout(.initialize(string: title(level), font: .medium(12)), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            return max(width, ceil(layout.layoutSize.width))
        }
    }

    private let container = View()
    private var tracks: [CALayer] = []
    private var fills: [CALayer] = []
    private let label = TextView()
    private(set) var level = 0
    private(set) var lastNow: CFTimeInterval = 0
    var reduceMotion = false
    var fillLayers: [CALayer] { fills }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(container)
        container.layer?.masksToBounds = false
        for _ in 0 ..< LabStrengthMeter.segmentCount {
            let track = CALayer()
            track.cornerRadius = LabStrengthMeter.segmentHeight / 2
            let fill = CALayer()
            fill.cornerRadius = LabStrengthMeter.segmentHeight / 2
            fill.anchorPoint = NSMakePoint(0, 0.5)
            fill.transform = CATransform3DMakeScale(0, 1, 1)
            fill.shadowOffset = .zero
            fill.shadowRadius = 4
            fill.shadowOpacity = 0
            track.addSublayer(fill)
            container.layer?.addSublayer(track)
            tracks.append(track)
            fills.append(fill)
        }
        label.userInteractionEnabled = false
        label.isSelectable = false
        container.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ current: Int, animated: Bool) {
        let previous = level
        level = current
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for track in tracks { track.backgroundColor = theme.colors.grayText.withAlphaComponent(0.18).cgColor }
        CATransaction.commit()
        let animated = animated && previous != current
        let color = (current == 0 && previous != 0 ? LabStrengthMeter.color(previous) : LabStrengthMeter.color(current)).cgColor
        let now = CACurrentMediaTime()
        lastNow = now
        for (index, fill) in fills.enumerated() {
            let filled = index < current
            let scale: CGFloat = filled ? 1 : 0
            let fromScale = (fill.presentation()?.value(forKeyPath: "transform.scale.x") as? CGFloat) ?? (index < previous ? 1 : 0)
            let fromColor = fill.presentation()?.backgroundColor ?? fill.backgroundColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.transform = CATransform3DMakeScale(scale, 1, 1)
            fill.backgroundColor = color
            fill.shadowColor = color
            CATransaction.commit()
            guard animated else {
                fill.removeAllAnimations()
                continue
            }
            let colorAnimation = CABasicAnimation(keyPath: "backgroundColor")
            colorAnimation.fromValue = fromColor
            colorAnimation.toValue = color
            colorAnimation.duration = 0.25
            colorAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fill.add(colorAnimation, forKey: "color")
            if fromScale == scale {
                fill.removeAnimation(forKey: "scale")
            } else if reduceMotion {
                fill.removeAnimation(forKey: "scale")
                if filled {
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 0
                    fade.toValue = 1
                    fade.duration = 0.2
                    fill.add(fade, forKey: "fade")
                }
            } else {
                let delay = Double(filled ? index - previous : previous - 1 - index) * 0.06
                let spring = CASpringAnimation(keyPath: "transform.scale.x")
                spring.fromValue = fromScale
                spring.toValue = scale
                spring.mass = 1
                spring.stiffness = 260
                spring.damping = filled ? 28 : 34
                spring.initialVelocity = 0
                spring.duration = spring.settlingDuration
                spring.beginTime = now + max(0, delay)
                spring.fillMode = .backwards
                fill.add(spring, forKey: "scale")
            }
            if current == 3 && previous != 3 && !reduceMotion {
                let glow = CAKeyframeAnimation(keyPath: "shadowOpacity")
                glow.values = [0, 0.7, 0]
                glow.keyTimes = [0, 0.35, 1]
                glow.duration = 0.7
                glow.beginTime = now + 0.12
                fill.add(glow, forKey: "glow")
            }
        }
        let layout = TextViewLayout(.initialize(string: LabStrengthMeter.title(current), color: LabStrengthMeter.color(current), font: .medium(12)), maximumNumberOfLines: 1, alignment: .right)
        layout.measure(width: max(LabStrengthMeter.labelWidth, 1))
        if animated {
            let transition = CATransition()
            transition.duration = 0.22
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            if reduceMotion {
                transition.type = .fade
            } else {
                transition.type = .push
                transition.subtype = .fromTop
            }
            label.layer?.add(transition, forKey: "text")
        }
        label.update(layout)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = frame.width
        container.frame = NSMakeRect(0, 0, width, frame.height)
        let segmentCount = CGFloat(LabStrengthMeter.segmentCount)
        let barsWidth = max(0, width - LabStrengthMeter.labelWidth - LabStrengthMeter.labelSpacing)
        let segmentWidth = max(0, floor((barsWidth - LabStrengthMeter.segmentGap * (segmentCount - 1)) / segmentCount))
        let y = floor((frame.height - LabStrengthMeter.segmentHeight) / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, track) in tracks.enumerated() {
            track.frame = NSMakeRect(CGFloat(index) * (segmentWidth + LabStrengthMeter.segmentGap), y, segmentWidth, LabStrengthMeter.segmentHeight)
            let fill = fills[index]
            let transform = fill.transform
            fill.transform = CATransform3DIdentity
            fill.frame = track.bounds
            fill.transform = transform
        }
        CATransaction.commit()
        let size = label.textLayout?.layoutSize ?? .zero
        label.frame = NSMakeRect(width - size.width, floor((frame.height - size.height) / 2), size.width, size.height)
    }

    var labelFrame: NSRect { label.frame }
}

extension LoomParityLab {
    fileprivate static func strengthMeterSource(width: CGFloat) -> String {
        let label = LabStrengthMeter.labelWidth
        let bars = max(0, width - label - 12)
        let segment = max(0, floor((bars - 12) / 3))
        let segments = (0..<3).map { i in
            """
                    ZStack(alignment: .leading) {
                        Rect().frame(width: \(segment), height: 4).background(.secondary, opacity: 0.18).cornerRadius(2)
                        if reduce {
                            Rect().frame(width: \(segment), height: 4).cornerRadius(2).anchor(.leading).scale(x: level > \(i) ? 1 : 0)
                                .background(fill()).colorAnimation(duration: 0.25, curve: "easeOut")
                                .keyframes(opacity: level > \(i) && previous <= \(i) ? [0, 1] : [1, 1], duration: 0.2, restart: level)
                        } else {
                            Rect().frame(width: \(segment), height: 4).cornerRadius(2).anchor(.leading).scale(x: level > \(i) ? 1 : 0)
                                .background(fill()).shadow(color: fill(), radius: 4, x: 0, y: 0, opacity: 0, path: false)
                                .animation(stiffness: 260, damping: level > \(i) ? 28 : 34, delay: max(0, (level > \(i) ? \(i) - previous : previous - 1 - \(i)) * 0.06))
                                .colorAnimation(duration: 0.25, curve: "easeOut")
                                .keyframes(shadowOpacity: level == 3 && previous != 3 ? [0, 0.7, 0] : [0, 0, 0], times: [0, 0.35, 1], duration: 0.7, delay: 0.12, restart: level)
                        }
                    }.frame(width: \(segment), height: 4).padding(top: 13)
            """
        }.joined(separator: "\n")
        return """
        state level = 0
        state previous = 0
        state reduce = false
        func tint(l) = l == 1 ? "red" : (l == 2 ? color(light: "#FF9500", dark: "#FF9F0A") : (l == 3 ? "green" : "secondary"))
        func fill() = level == 0 && previous != 0 ? tint(previous) : tint(level)
        func title(l) = l == 1 ? l10n("Passcode.StrengthEstimate.Weak") : (l == 2 ? l10n("Passcode.StrengthEstimate.Normal") : (l == 3 ? l10n("Passcode.StrengthEstimate.Strong") : ""))
        HStack(spacing: 6, alignment: .top) {
        \(segments)
            Spacer()
            VStack(spacing: 0) { Text(title(level)).font(size: 12, weight: "medium").color(tint(level)).textAlign(.trailing).contentTransition(reduce ? "fade" : "push").padding(bottom: 1) }.padding(top: 7)
        }.frame(width: \(width), height: 30)
        """
    }

    fileprivate func runStrengthMeter() {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let variant = ProcessInfo.processInfo.environment["TG_LOOM_LAB_VARIANT"] ?? "up"
        let steps: [String: (Int, Int)] = ["up": (0, 1), "strong": (1, 3), "down": (3, 2), "empty": (2, 0), "full": (0, 3)]
        let (from, to) = steps[variant.replacingOccurrences(of: "-reduced", with: "")] ?? (0, 1)
        let reduced = variant.hasSuffix("-reduced")
        let size = NSMakeSize(360, 30)
        func labWindow(_ x: CGFloat) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(origin: NSMakePoint(x, -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = theme.colors.listBackground
            keep.append(w)
            return w
        }
        let legacyWindow = labWindow(-12000)
        let host = View(frame: NSRect(origin: .zero, size: size))
        host.backgroundColor = theme.colors.listBackground
        legacyWindow.contentView = host
        let meter = LabStrengthMeter(frame: NSRect(origin: .zero, size: size))
        meter.reduceMotion = reduced
        host.addSubview(meter)
        meter.set(from, animated: false)
        meter.layout()
        guard let doc = try? Document(data: LoomCompiler.compile(LoomParityLab.strengthMeterSource(width: size.width), prelude: LoomPrelude.telegram).encoded()) else {
            try? "compile failed".write(toFile: output + "/diff.txt", atomically: true, encoding: .utf8)
            exit(1)
        }
        let loomWindow = labWindow(-11000)
        let loom = LoomView(document: doc, context: AppLabs.hooks.loomUI().refresh(), frame: NSRect(origin: .zero, size: size))
        loomWindow.contentView = loom
        loom.runtime.set("reduce", .bool(reduced))
        loom.runtime.set("level", .int(from))
        loom.runtime.set("previous", .int(from))
        loom.updateNow()
        CATransaction.flush()
        legacyWindow.orderFrontRegardless()
        loomWindow.orderFrontRegardless()
        var log: [String] = ["variant \(variant): \(from) -> \(to)"]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let a = self.capture(legacyWindow), let b = self.capture(loomWindow) else { exit(1) }
            self.write(a, "tgui")
            self.write(b, "loom")
            log.append("static \(from): \(self.differing(a, b)) px over 2/255")
            let legacyRoot = host.layer!, loomRoot = loom.layer!
            let start = CACurrentMediaTime()
            meter.set(to, animated: true)
            meter.layout()
            CATransaction.flush()
            let legacyUpdate = CACurrentMediaTime() - start
            let legacyCommitted = meter.fillLayers.lazy.compactMap { $0.animation(forKey: "color")?.beginTime }.first ?? CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for fill in meter.fillLayers {
                for key in ["scale", "glow"] {
                    guard let a = fill.animation(forKey: key)?.copy() as? CAAnimation else { continue }
                    a.beginTime += legacyCommitted - meter.lastNow
                    fill.add(a, forKey: key)
                }
            }
            CATransaction.commit()
            CATransaction.flush()
            let startLoom = CACurrentMediaTime()
            loom.runtime.set("previous", .int(from))
            loom.runtime.set("level", .int(to))
            loom.updateNow()
            CATransaction.flush()
            let loomUpdate = CACurrentMediaTime() - startLoom
            var committed = CACurrentMediaTime()
            func commitTime(_ l: CALayer) {
                for key in l.animationKeys() ?? [] { if let a = l.animation(forKey: key), a.beginTime > 0 { committed = min(committed, a.beginTime) } }
                l.sublayers?.forEach(commitTime)
            }
            if let root = loom.layer { commitTime(root) }
            log.append(String(format: "update: legacy %.2f ms, loom %.2f ms", legacyUpdate * 1000, loomUpdate * 1000))
            var textFrame = NSRect.zero
            loom.runtime.root.forEachDescendant { if $0.kind == .text, let l = $0.renderObject as? CALayer { textFrame = l.convert(l.bounds, to: loom.layer) } }
            log.append("label: legacy \(meter.labelFrame), loom \(textFrame)")
            legacyRoot.speed = 0
            loomRoot.speed = 0
            let times = [0.0, 0.03, 0.06, 0.1, 0.14, 0.2, 0.3, 0.45, 0.6, 0.85, 1.2]
            func step(_ k: Int) {
                guard k < times.count else {
                    try? (log.joined(separator: "\n") + "\n").write(toFile: self.output + "/meter.txt", atomically: true, encoding: .utf8)
                    exit(0)
                }
                let t = times[k]
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                legacyRoot.timeOffset = legacyCommitted + t
                loomRoot.timeOffset = committed + t
                CATransaction.commit()
                CATransaction.flush()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    guard let a = self.capture(legacyWindow), let b = self.capture(loomWindow) else { exit(1) }
                    self.write(a, String(format: "tgui-t%04d", Int(t * 1000)))
                    self.write(b, String(format: "loom-t%04d", Int(t * 1000)))
                    log.append(String(format: "t=%.3f s: %d px over 2/255", t, self.differing(a, b)))
                    step(k + 1)
                }
            }
            step(0)
        }
    }
}
#endif

#if DEBUG
private final class LabOfflineRequestService: NetworkEngineRequestService {
    private let counter: Atomic<Int>

    init(counter: Atomic<Int>) {
        self.counter = counter
    }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let _ = counter.modify { $0 + 1 }
        return ActionDisposable {}
    }
}

private final class LabOfflineSession: NetworkEngineSession {
    let datacenterId: Int
    let requestService: NetworkEngineRequestService

    init(datacenterId: Int, counter: Atomic<Int>) {
        self.datacenterId = datacenterId
        self.requestService = LabOfflineRequestService(counter: counter)
    }

    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}
    func movePendingRequests(to service: NetworkEngineRequestService, deadline: Double, completion: @escaping () -> Void) {
        completion()
    }
}

private final class LabOfflineEngine: NetworkEngine {
    let kind: NetworkEngineKind = .rust
    let counter: Atomic<Int>

    init(counter: Atomic<Int>) {
        self.counter = counter
    }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        return LabOfflineSession(datacenterId: datacenterId, counter: counter)
    }
}

private struct LabOfflineEngineFactory: NetworkEngineFactory {
    let engines: Atomic<Int>
    let requests: Atomic<Int>

    func makeEngine(context: MTContext, isAppExtension: Bool) -> NetworkEngine? {
        let _ = engines.modify { $0 + 1 }
        return LabOfflineEngine(counter: requests)
    }

    var supportsWebProxy: Bool { true }
}

enum LabOfflineAccount {
    static let selfId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_101))
    static let aliceId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_102))
    static let bobId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_103))
    static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_201))
    static let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_301))
    static let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_104))

    private static let engines = Atomic<Int>(value: 0)
    private static let requests = Atomic<Int>(value: 0)
    private static var root = ""
    private static var sharedContext: (any SharedAccountContextProtocol)?
    private static var context: (any AccountContextProtocol)?
    private static var window: Window?
    private static var guardTimer: DispatchSourceTimer?
    private static let disposable = MetaDisposable()
    private static let foreign = Atomic<[String]>(value: [])

    private static func fail(_ output: String, _ reason: String) -> Never {
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        try? (reason + "\n").write(toFile: output + "/error.txt", atomically: true, encoding: .utf8)
        FileHandle.standardError.write((reason + "\n").data(using: .utf8) ?? Data())
        exit(4)
    }

    static func start(output: String, ready: @escaping (any AccountContextProtocol) -> Void) {
        guard ApiEnvironment.isolatedTestProfile != nil else {
            fail(output, "offline lab account: run with TG_ISOLATED_PROFILE=1")
        }
        let outputPath = (URL(fileURLWithPath: output).standardizedFileURL.resolvingSymlinksInPath().path as NSString).standardizingPath
        let groupPath = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ApiEnvironment.group).map { ($0.standardizedFileURL.resolvingSymlinksInPath().path as NSString).standardizingPath }
        if let groupPath, outputPath == groupPath || outputPath.hasPrefix(groupPath + "/") {
            fail(output, "offline lab account: TG_LOOM_LAB is inside the app group container (\(groupPath)); use a lab directory outside it")
        }
        root = outputPath + "/offline-account"
        try? FileManager.default.removeItem(atPath: root)
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        startNetworkGuard(output: output)
        let logger = Logger(rootPath: root, basePath: root + "/logs")
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        atexit {
            LabOfflineAccount.writeReport()
        }

        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let deadProxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16))!)
        let networkArguments = NetworkInitializationArguments(apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, languagesCategory: ApiEnvironment.language, appVersion: ApiEnvironment.version, voipMaxLayer: 92, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in return .complete() }, autolockDeadine: .single(nil), encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: "Loom Lab", useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: LabOfflineEngineFactory(engines: engines, requests: requests))

        let prepare = accountManager.transaction { transaction -> AccountRecordId in
            transaction.updateSharedData(SharedDataKeys.proxySettings, { _ in
                return PreferencesEntry(ProxySettings(enabled: true, servers: [deadProxy], activeServer: deadProxy, useForCalls: false))
            })
            transaction.updateSharedData(SharedDataKeys.networkEngineSettings, { _ in
                return PreferencesEntry(NetworkEngineSettings(engine: .rust))
            })
            let attributes: [TelegramAccountManagerTypes.Attribute] = [.environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: 0))]
            let id = transaction.createRecord(attributes)
            transaction.updateRecord(id, { _ in
                return AccountRecord(id: id, attributes: attributes, temporarySessionId: nil)
            })
            transaction.setCurrentId(id)
            return id
        }
        |> mapToSignal { id -> Signal<AccountRecordId, NoError> in
            return openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                stage("postbox \(result)")
                guard case let .postbox(postbox) = result else { return .complete() }
                seedMedia(postbox)
                stage("media seeded")
                return postbox.transaction { transaction -> AccountRecordId in
                    seed(transaction)
                    stage("peers seeded")
                    return id
                }
            }
            |> take(1)
        }
        |> deliverOnMainQueue

        disposable.set(prepare.start(next: { _ in
            stage("shared context")
            let shared = AppLabs.hooks.makeSharedContext(accountManager, networkArguments, root, encryption)
            sharedContext = shared
            disposable.set((shared.activeAccounts |> deliverOnMainQueue |> filter { value in stage("active accounts primary=\(value.primary != nil) accounts=\(value.accounts.count)"); return value.primary != nil } |> take(1)).start(next: { primary, _, _ in
                guard let account = primary else { return }
                guard engines.with({ $0 }) > 0 else {
                    fail(output, "offline lab account: the network did not use the offline engine")
                }
                guard account.basePath.hasPrefix(root + "/") else {
                    fail(output, "offline lab account: account opened outside the lab directory (\(account.basePath))")
                }
                let labWindow = Window(contentRect: NSMakeRect(-14000, -14000, 10, 10), styleMask: [.borderless], backing: .buffered, defer: false)
                labWindow.isReleasedWhenClosed = false
                window = labWindow
                let accountContext = AppLabs.hooks.makeOfflineContext(shared, labWindow, account)
                context = accountContext
                stage("ready \(account.peerId)")
                writeReport()
                ready(accountContext)
            }))
        }))
    }

    static func isOffline(_ accountContext: any AccountContextProtocol) -> Bool {
        return context === accountContext && !root.isEmpty && accountContext.account.basePath.hasPrefix(root + "/")
    }

    static func seedMediaMessages(_ postbox: Postbox, photo: @escaping (NSSize) -> CGImage?) -> Signal<Void, NoError> {
        let mediaBox = postbox.mediaBox
        let jpeg: (CGImage?) -> Data? = { image in image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.9]) } }
        let thumb = LocalFileMediaResource(fileId: 9_001), full = LocalFileMediaResource(fileId: 9_002)
        if let data = jpeg(photo(NSMakeSize(90, 60))) { mediaBox.storeResourceData(thumb.id, data: data, synchronous: true) }
        if let data = jpeg(photo(NSMakeSize(1200, 800))) { mediaBox.storeResourceData(full.id, data: data, synchronous: true) }
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 9_001), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 60), resource: thumb, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false),
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1200, height: 800), resource: full, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let stickerResource = LocalFileMediaResource(fileId: 9_101), emojiResource = LocalFileMediaResource(fileId: 9_201)
        if let tgs = LocalAnimatedSticker.duck_empty.data {
            mediaBox.storeResourceData(stickerResource.id, data: tgs, synchronous: true)
            mediaBox.storeResourceData(emojiResource.id, data: tgs, synchronous: true)
        }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_101), partialReference: nil, resource: stickerResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "sticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512))], alternativeRepresentations: [])
        let emojiId: Int64 = 9_201
        let emoji = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: emojiId), partialReference: nil, resource: emojiResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "", packReference: nil), .Animated, .FileName(fileName: "emoji.tgs"), .ImageSize(size: PixelDimensions(width: 100, height: 100))], alternativeRepresentations: [])
        return postbox.transaction { transaction -> Void in
            let base = Int32(1_700_001_000)
            func store(_ id: Int32, text: String, attributes: [MessageAttribute], media: [Media]) -> StoreMessage {
                StoreMessage(id: MessageId(peerId: bobId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: base + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: bobId, text: text, attributes: attributes, media: media)
            }
            let _ = transaction.addMessages([
                store(2, text: "", attributes: [], media: [image]),
                store(3, text: "Hi 🙂", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 3 ..< 5, type: .CustomEmoji(stickerPack: nil, fileId: emojiId))])], media: [emoji]),
                store(4, text: "", attributes: [], media: [sticker])
            ], location: .UpperHistoryBlock)
        }
    }

    private static func avatarResource(_ id: Int64) -> LocalFileMediaResource {
        return LocalFileMediaResource(fileId: id)
    }

    private static func avatar(_ id: Int64) -> [TelegramMediaImageRepresentation] {
        return [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: avatarResource(id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false),
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 640), resource: avatarResource(id + 1), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ]
    }

    private static let avatarColors: [Int64: (NSColor, NSColor)] = [
        8_101: (NSColor(rgb: 0x3E88F7), NSColor(rgb: 0x9BD0FF)),
        8_201: (NSColor(rgb: 0xF2994A), NSColor(rgb: 0xFFE08A)),
        8_301: (NSColor(rgb: 0x27AE60), NSColor(rgb: 0xA8E6B8)),
        8_401: (NSColor(rgb: 0x9B51E0), NSColor(rgb: 0xE0B5FF))
    ]

    private static func avatarData(_ id: Int64, side: Int) -> Data? {
        guard let colors = avatarColors[id] else { return nil }
        let size = CGFloat(side)
        guard let image = generateImage(NSMakeSize(size, size), contextGenerator: { size, ctx in
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [colors.0.cgColor, colors.1.cgColor] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
            ctx.fillEllipse(in: CGRect(x: size.width * 0.34, y: size.height * 0.5, width: size.width * 0.32, height: size.height * 0.32))
            ctx.fillEllipse(in: CGRect(x: size.width * 0.18, y: -size.height * 0.2, width: size.width * 0.64, height: size.height * 0.62))
        }, opaque: true, scale: 1) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.95])
    }

    private static func seedMedia(_ postbox: Postbox) {
        for id in avatarColors.keys {
            if let small = avatarData(id, side: 160) {
                postbox.mediaBox.storeResourceData(avatarResource(id).id, data: small, synchronous: true)
            }
            if let large = avatarData(id, side: 640) {
                postbox.mediaBox.storeResourceData(avatarResource(id + 1).id, data: large, synchronous: true)
            }
        }
    }

    private static func user(_ id: PeerId, _ firstName: String, _ lastName: String, phone: String?, photo: [TelegramMediaImageRepresentation]) -> TelegramUser {
        return TelegramUser(id: id, accessHash: nil, firstName: firstName, lastName: lastName, username: nil, phone: phone, photo: photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private static func seed(_ transaction: Transaction) {
        let group = TelegramGroup(id: groupId, title: "Lab Group", photo: avatar(8_301), participantCount: 125, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1_700_000_000, version: 0)
        let channel = TelegramChannel(id: channelId, accessHash: nil, title: "Lab Channel", username: nil, photo: avatar(8_401), creationDate: 1_700_000_000, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let peers: [Peer] = [
            user(selfId, "Lab", "User", phone: "15550100", photo: avatar(8_101)),
            user(aliceId, "Alice", "Cooper", phone: "15550102", photo: avatar(8_201)),
            user(bobId, "Bob", "Stone", phone: nil, photo: []),
            TelegramUser(id: botId, accessHash: nil, firstName: "Lab Bot", lastName: nil, username: "labbot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [.worksWithGroups], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil),
            group,
            channel
        ]
        transaction.updatePeersInternal(peers, update: { _, updated in updated })
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: selfId, state: nil, invalidatedChannels: []))
        var messages: [StoreMessage] = []
        for (index, id) in [aliceId, bobId, groupId, channelId].enumerated() {
            transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let timestamp = Int32(1_700_000_000 + index * 60)
            messages.append(StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.namespace == Namespaces.Peer.CloudUser ? id : selfId, text: "Message \(index + 1)", attributes: [], media: []))
        }
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        for id in [aliceId, bobId, groupId, channelId] {
            transaction.removeHole(peerId: id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        for hole in transaction.allChatListHoles(groupId: .root) {
            transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
        }
    }

    private static func startNetworkGuard(output: String) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: .milliseconds(100))
        var ticks = 0
        timer.setEventHandler {
            ticks += 1
            if ticks % 10 == 0 {
                writeReport()
            }
            let found = foreignConnections()
            if !found.isEmpty {
                let _ = foreign.modify { Array(Set($0 + found)).sorted() }
                writeReport()
                fail(output, "offline lab account: the process opened a network connection: \(found.joined(separator: ", "))")
            }
        }
        timer.resume()
        guardTimer = timer
        reportPath = output + "/network.txt"
    }

    private static var reportPath: String?

    private static func stage(_ text: String) {
        guard let reportPath else { return }
        let path = (reportPath as NSString).deletingLastPathComponent + "/offline-account.txt"
        let line = text + "\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8) ?? Data())
            handle.closeFile()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    static func writeReport() {
        guard let reportPath else { return }
        let found = foreign.with { $0 }
        let text = "offline engine sessions: \(engines.with { $0 }) engine(s)\nrequests held (never sent): \(requests.with { $0 })\nforeign connections: \(found.isEmpty ? "none" : found.joined(separator: ", "))\naccount root: \(root)\n"
        try? text.write(toFile: reportPath, atomically: true, encoding: .utf8)
    }

    private static func foreignConnections() -> [String] {
        let pid = getpid()
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let capacity = Int(bytes) / MemoryLayout<proc_fdinfo>.stride + 16
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(capacity * MemoryLayout<proc_fdinfo>.stride))
        guard filled > 0 else { return [] }
        var result: [String] = []
        for fd in fds.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size else { continue }
            let socket = info.psi
            guard socket.soi_family == AF_INET || socket.soi_family == AF_INET6 else { continue }
            let inet: in_sockinfo
            if socket.soi_kind == Int32(SOCKINFO_TCP) {
                inet = socket.soi_proto.pri_tcp.tcpsi_ini
            } else if socket.soi_kind == Int32(SOCKINFO_IN) {
                inet = socket.soi_proto.pri_in
            } else {
                continue
            }
            let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: inet.insi_fport)))
            if inet.insi_vflag & UInt8(INI_IPV4) != 0 {
                var address = inet.insi_faddr.ina_46.i46a_addr4
                let value = UInt32(bigEndian: address.s_addr)
                if value == 0 || value >> 24 == 127 { continue }
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count))
                result.append("\(String(cString: buffer)):\(port)")
            } else {
                var address = inet.insi_faddr.ina_6
                if AppLabDiagnostics.isLocalIPv6(address) { continue }
                var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count))
                result.append("[\(String(cString: buffer))]:\(port)")
            }
        }
        return result
    }
}
#endif

#if DEBUG
extension LoomParityLab {
    private final class LabProbe {
        let output: String
        let windows: [NSWindow]
        var states: [[Int]] = []
        var hashes: [[String: Int]] = []
        var times: [Double] = []
        var timer: Foundation.Timer?
        let start = CACurrentMediaTime()
        init(output: String, windows: [NSWindow]) {
            self.output = output
            self.windows = windows
            states = windows.map { _ in [] }
            hashes = windows.map { _ in [:] }
        }
    }

    private static var probe: LabProbe?

    static func startProbeIfRequested(output: String) {
        let env = ProcessInfo.processInfo.environment
        let typed = env["TG_LOOM_LAB_TYPE"]
        let retheme = env["TG_LOOM_LAB_RETHEME"] != nil
        guard typed != nil || retheme else { return }
        let at = Double(env["TG_LOOM_LAB_PROBE_AT"] ?? "") ?? 0.7
        DispatchQueue.main.asyncAfter(deadline: .now() + at) {
            let windows = NSApp.windows.filter { $0.isVisible && $0.frame.minY < -5000 }.sorted { $0.frame.minX < $1.frame.minX }
            guard !windows.isEmpty else {
                try? "probe: no lab windows".write(toFile: output + "/probe.txt", atomically: true, encoding: .utf8)
                Darwin.exit(1)
            }
            if retheme {
                runRethemeProbe(output: output, windows: windows)
            } else if let typed {
                runTypingProbe(output: output, windows: windows, text: typed, frames: Int(env["TG_LOOM_LAB_PROBE_FRAMES"] ?? "") ?? 24)
            }
        }
    }

    private static func probeCapture(_ window: NSWindow) -> CGImage? {
        return AppLabDiagnostics.capture(window)
    }

    private static func probeWrite(_ image: CGImage, _ path: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func probeHash(_ image: CGImage) -> String {
        guard let data = image.dataProvider?.data else { return "" }
        return LoomOverrideRecord.sha256(data as Data)
    }

    private static func editableTextView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, text.isEditable, !text.isHidden { return text }
        for sub in view.subviews where !sub.isHidden {
            if let found = editableTextView(in: sub) { return found }
        }
        return nil
    }

    private static func runTypingProbe(output: String, windows: [NSWindow], text: String, frames: Int) {
        let probe = LabProbe(output: output, windows: windows)
        self.probe = probe
        func sample() {
            probe.times.append((CACurrentMediaTime() - probe.start) * 1000)
            for (w, window) in windows.enumerated() {
                guard let image = probeCapture(window) else { probe.states[w].append(-1); continue }
                let h = probeHash(image)
                if let index = probe.hashes[w][h] {
                    probe.states[w].append(index)
                } else {
                    let index = probe.hashes[w].count
                    probe.hashes[w][h] = index
                    probe.states[w].append(index)
                    probeWrite(image, output + "/w\(w)-state\(index).png")
                }
            }
        }
        sample()
        sample()
        var fields: [String] = []
        for window in windows {
            let field = window.contentView.flatMap(editableTextView)
            fields.append(field.map { String(describing: type(of: $0)) } ?? "none")
            if let field {
                window.makeFirstResponder(field)
                field.insertText(text, replacementRange: NSMakeRange(NSNotFound, 0))
                window.makeFirstResponder(nil)
            }
        }
        let typedAt = probe.states[0].count
        var left = frames
        probe.timer = Foundation.Timer(timeInterval: 0.008, repeats: true) { timer in
            sample()
            left -= 1
            if left <= 0 {
                timer.invalidate()
                var report = "typed \"\(text)\" before sample \(typedAt); fields: \(fields.joined(separator: ", "))\n"
                report += "sample ms: " + probe.times.map { String(format: "%.0f", $0) }.joined(separator: " ") + "\n"
                for (w, window) in windows.enumerated() {
                    let seq = probe.states[w]
                    let final = seq.last ?? -1
                    let firstFinal = seq.firstIndex(of: final) ?? -1
                    var transient = 0
                    var seen: Set<Int> = []
                    for (i, s) in seq.enumerated() where i >= typedAt {
                        if s != seq[0] && s != final && !seen.contains(s) { transient += 1 }
                        seen.insert(s)
                    }
                    let returns = zip(seq.indices.dropFirst(typedAt), seq.dropFirst(typedAt)).contains { i, s in s != final && seq[..<i].dropFirst(typedAt).contains(final) }
                    report += "w\(w) x \(Int(window.frame.minX)): states \(seq.map(String.init).joined(separator: " ")); distinct \(probe.hashes[w].count); final from sample \(firstFinal) (\(firstFinal - typedAt) after typing); intermediate states \(transient); left final again \(returns ? "YES" : "no")\n"
                }
                try? report.write(toFile: output + "/probe.txt", atomically: true, encoding: .utf8)
                Darwin.exit(0)
            }
        }
        RunLoop.main.add(probe.timer!, forMode: .common)
    }

    private static func runRethemeProbe(output: String, windows: [NSWindow]) {
        let dark = ProcessInfo.processInfo.environment["TG_LOOM_LAB_DARK"] != nil
        let keep = ProcessInfo.processInfo.environment["TG_LOOM_LAB_RETHEME"] == "keep"
        if !keep {
            telegramUpdateTheme(generateTheme(palette: dark ? dayClassicPalette : nightAccentPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
            AppLabs.hooks.loomUI().refresh()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            for window in windows { window.makeFirstResponder(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                for (w, window) in windows.enumerated() {
                    if let image = probeCapture(window) { probeWrite(image, output + "/retheme-w\(w).png") }
                }
                try? "retheme to \(keep ? "the same theme" : dark ? "day" : "night"): \(windows.count) windows\n".write(toFile: output + "/probe.txt", atomically: true, encoding: .utf8)
                Darwin.exit(0)
            }
        }
    }
}
#endif


#endif
