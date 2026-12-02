import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomTelegramLab
import LoomPlugins
import LoomUI
import LoomTools
import LoomStore
import TGUIKit
import LoomGalleryDemos

enum GalleryHost {
    static let strings: [String: String] = LoomDirectoryHost.loadStrings(demoDirectory().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))

    static let store = TelegramShowcaseLab.makeSeededStoreSession()
    static let agent = LoomAgentTools(host: LoomDirectoryHost(
        bundled: { [:] },
        overrides: FileManager.default.temporaryDirectory.appendingPathComponent("LoomLab-\(UUID().uuidString)/overrides"),
        renderDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("LoomLab-renders"),
        prelude: LoomPrelude.telegram,
        context: { context() },
        themes: { themes },
        strings: { strings }
    ))

    static let libraries: LoomLibraries = {
        let libraries = LoomTelegramLibraries.registry()
        libraries.declare(TelegramReadLibrary.declaration)
        libraries.implementAction("ui.menu") { args, call in
            guard args.count > 1, case let .list(items) = args[1] else { return }
            let menu = NSMenu()
            let target = MenuTarget(event: args[0].text, call: call)
            for item in items {
                if case let .record(r) = item, r["separator"]?.isTruthy == true {
                    menu.addItem(.separator())
                    continue
                }
                let title: String
                let value: Value
                if case let .record(r) = item {
                    title = r["title"]?.text ?? ""
                    value = r["id"] ?? .string(title)
                } else {
                    title = item.text
                    value = item
                }
                let entry = NSMenuItem(title: title, action: #selector(MenuTarget.pick(_:)), keyEquivalent: "")
                entry.target = target
                entry.representedObject = MenuValue(value)
                menu.addItem(entry)
            }
            objc_setAssociatedObject(menu, &MenuTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        libraries.implementAsync("ui.confirm") { args, call in
            guard args.count >= 2 else { call.reply(.bool(false)); return }
            let alert = NSAlert()
            alert.messageText = args[0] == .null ? "Loom" : args[0].text
            alert.informativeText = args[1].text
            let okTitle = args.count > 2 && !args[2].text.isEmpty ? args[2].text : "OK"
            let cancelTitle = args.count > 4 && !args[4].text.isEmpty ? args[4].text : "Cancel"
            let okButton = alert.addButton(withTitle: okTitle)
            if args.count > 3 && args[3].isTruthy { okButton.hasDestructiveAction = true }
            alert.addButton(withTitle: cancelTitle)
            let response = alert.runModal()
            call.reply(.bool(response == .alertFirstButtonReturn))
        }
        return libraries.merged(with: LoomStoreLibrary.make(store))
    }()

    static func context(_ theme: LoomTheme = .light) -> LoomUIContext {
        var context = LoomUIContext(theme: theme, localize: { strings[$0] ?? $0 })
        context.libraries = libraries
        context.nativeControls = [.toggle]
        context.makeNativeControl = { element, changed in element.kind == .toggle ? LabSwitch(changed) : nil }
        return context
    }

    static let themes: [(name: String, theme: LoomTheme)] = [("Day", .light), ("Night", .dark)]

    static var completion: LoomCompletionData {
        var data = LoomCompletionData(prelude: LoomPrelude.telegram, colorTokens: LoomTheme.light.colors.keys.sorted(), fontStyles: LoomTheme.light.fontSizes.keys.sorted(), localizationKeys: strings.keys.sorted())
        LoomPluginEditor.addReference(to: &data)
        return data
    }

    static func configuration(_ page: LoomGalleryPage) -> LoomEditorConfiguration {
        var config = LoomGallery.configuration(page, context: context(), prelude: LoomPrelude.telegram, completion: completion, themes: themes)
        if page.isMessageFinder,
           let scenario = try? LoomScenarioFile.load(beside: demoURL("message-finder")).resolve(nil) {
            config.initialState = scenario.state
        }
        stub(&config)
        return config
    }

    static func stub(_ config: inout LoomEditorConfiguration) {
        config.media = { element, _ in StubMedia(element.style.image) }
        config.images = StubImages()
        config.demoTools?.agent = { agent }
        config.demoTools?.store = LoomDemoStore(read: {
            Dictionary(uniqueKeysWithValues: store.keys(prefix: "").compactMap { key in store.get(key).map { (key, $0) } })
        }, write: { key, value in
            let operation = value.map { LoomStoreOp.set(key, $0) } ?? .remove(key)
            if let error = store.store.apply(store.namespace, [operation], generation: store.generation) { throw error }
        })
    }

    static func telegramConfiguration(_ demo: TelegramReadDemoPage) -> LoomEditorConfiguration {
        let page = LoomGalleryPage(id: demo.id, section: demo.section, title: demo.title, summary: demo.summary, source: demo.source)
        var config = configuration(page)
        config.context.libraries = config.context.libraries.merged(with: TelegramReadLibrary.make(backend: TelegramReadMockBackend()))
        return config
    }

    static func pluginConfiguration(_ plugin: LoomPluginGalleryPage) -> LoomEditorConfiguration {
        let preview = LoomPluginGallery.preview(for: plugin, theme: .light)
        let page = LoomGalleryPage(id: plugin.id, section: plugin.section, title: plugin.title, summary: plugin.summary, source: plugin.source)
        var config = LoomGallery.configuration(page, context: preview.context, prelude: nil, completion: completion, themes: themes, initialState: preview.initialState)
        config.trust = .user
        config.images = preview.images
        config.moduleResolver = preview.moduleResolver
        config.sourceID = preview.sourceID
        config.demoTools?.agent = { agent }
        return config
    }

    static func items() -> [LoomEditorBrowserItem] {
        let base = LoomGallery.pages.map { page in
            LoomEditorBrowserItem(title: page.title, subtitle: page.summary, section: page.section) {
                configuration(page)
            }
        }
        let telegram = TelegramReadLibrary.galleryPages.map { demo in
            LoomEditorBrowserItem(title: demo.title, subtitle: demo.summary, section: demo.section) {
                telegramConfiguration(demo)
            }
        }
        let plugins = LoomPluginGallery.pages.map { plugin in
            LoomEditorBrowserItem(title: plugin.title, subtitle: plugin.summary, section: plugin.section) {
                pluginConfiguration(plugin)
            }
        }
        return base + telegram + plugins
    }

    private final class MenuValue: NSObject {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private final class MenuTarget: NSObject {
        static var key = 0
        let event: String
        let call: LoomCall
        init(event: String, call: LoomCall) {
            self.event = event
            self.call = call
        }
        @objc func pick(_ item: NSMenuItem) {
            guard let v = item.representedObject as? MenuValue else { return }
            call.send(event, [v.value])
        }
    }
}

final class StubMedia: LoomNativeControl {
    let view: NSView

    init(_ source: String) {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.backgroundColor = NSColor.systemIndigo.withAlphaComponent(0.18).cgColor
        let pulse = CALayer()
        pulse.backgroundColor = NSColor.systemIndigo.withAlphaComponent(0.55).cgColor
        pulse.frame = CGRect(x: 0, y: 0, width: 24, height: 24)
        pulse.cornerRadius = 12
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = 0.6
        anim.toValue = 1.2
        anim.duration = 0.8
        anim.autoreverses = true
        anim.repeatCount = .infinity
        pulse.add(anim, forKey: "pulse")
        box.layer?.addSublayer(pulse)
        let label = NSTextField(labelWithString: source.split(separator: ":").first.map(String.init) ?? source)
        label.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.autoresizingMask = [.width]
        box.addSubview(label)
        view = box
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        if let pulse = view.layer?.sublayers?.first {
            pulse.position = CGPoint(x: size.width / 2, y: size.height / 2 + 6)
        }
        if let label = view.subviews.first {
            label.frame = CGRect(x: 0, y: 2, width: size.width, height: 14)
        }
    }
}

final class StubImages: LoomImageSource {
    func handles(_ name: String) -> Bool { name.hasPrefix("emoji:") || name.hasPrefix("sticker:") || name.hasPrefix("photo:") || name.hasPrefix("peer:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let w = max(1, Int(size.width * scale)), h = max(1, Int(size.height * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let hue = CGFloat(abs(name.hashValue % 360)) / 360
        ctx.setFillColor(NSColor(hue: hue, saturation: 0.6, brightness: 0.9, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: CGFloat(w) * 0.08, dy: CGFloat(h) * 0.08))
        update(ctx.makeImage(), false)
        return LoomImageRequest(cancel: {})
    }
}

final class LabSwitch: LoomNativeControl {
    private let switchView = SwitchView()
    var view: NSView { switchView }

    init(_ changed: @escaping (Value) -> Void) {
        switchView.autoswitch = true
        switchView.stateChanged = { [weak switchView] in
            guard let switchView else { return }
            changed(.bool(switchView.isOn))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let on = element.style.value != 0
        if switchView.isOn != on { switchView.setIsOn(on, animated: animated) }
    }
}
