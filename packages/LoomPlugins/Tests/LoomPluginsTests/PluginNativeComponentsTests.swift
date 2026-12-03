import AppKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
import LoomAssetServer
@_spi(LoomPluginTools) @testable import LoomPlugins

final class SandboxNativeStub {
    final class Control: LoomNativeControl {
        let view = NSView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    final class Glass: LoomHostedGlass {
        let view = NSView()
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {}
    }

    final class Group: LoomHostedGlassGroup {
        let view = NSView()
        func add(_ glass: LoomHostedGlass) {}
        func remove(_ glass: LoomHostedGlass) {}
        func setOrder(_ glasses: [LoomHostedGlass]) -> Bool { true }
        func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] { [] }
        func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {}
        func layout(size: CGSize) {}
    }

    var controls: [NodeKind] = []
    var glasses = 0

    var natives: LoomSandboxNatives {
        LoomSandboxNatives(controls: [.toggle, .stepSlider, .textField, .media], makeControl: { [unowned self] element, _ in
            self.controls.append(element.kind)
            return Control()
        }, makeGlass: { [unowned self] _ in
            self.glasses += 1
            return Glass()
        }, makeGlassGroup: { _ in Group() })
    }
}

final class PluginNativeComponentsTests: XCTestCase {
    private typealias JSON = [String: Any]

    static let components = """
    state on = true
    state step = 1
    state level = 0.4
    state tab = 0
    state query = ""
    state tokens = [["id": "work", "title": "Work"]]
    state clock = ["hours": 9, "minutes": 30, "seconds": nil]
    state color = "#3497ED"
    VStack(spacing: 8) {
        HStack(spacing: 8) {
            Toggle(isOn: $on).id("switch")
            Text("Glass").padding(8).glass(radius: 12, interactive: true).id("glass")
            Text("Tinted").padding(8).glass(radius: 12, tint: "accent", tintAlpha: 0.3).id("tinted")
        }.glassGroup(spacing: 4).id("group")
        Text("Material").padding(8).backdrop(material: "window").id("material")
        StepSlider(value: step, steps: ["S", "M", "L"]).onChange { step = newValue }.frame(width: 200, height: 30).id("steps")
        Slider(value: $level).frame(width: 200).id("slider")
        Segments(titles: ["All", "Unread"], selected: tab).onChange { tab = newValue }.id("segments")
        Progress(level).frame(height: 4).id("progress")
        RadialProgress("fetching", progress: level).frame(width: 40, height: 40).id("radial")
        InfiniteProgress(nil).frame(width: 24, height: 24).id("infinite")
        Spinner().id("spinner")
        SearchField("Search", text: $query).id("search")
        TokenField("Add", text: $query, tokens: tokens).id("tokens")
        TimePicker(time: clock).frame(width: 120, height: 30).id("time")
        ColorPicker(color: color).onChange { color = newValue }.frame(width: 200, height: 160).id("color")
        HList { Text("One"); Text("Two") }.frame(height: 24).id("hlist")
        Waveform([0.1, 0.8, 0.4, 0.9], progress: level).frame(width: 120, height: 28).id("waveform")
        VoiceBlob(level: level).frame(width: 60, height: 60).id("blob")
        FireTimer(deadline: 1795000000, timeout: 60).frame(width: 24, height: 24).id("fire")
        StoryRing(count: 3, unseen: 1).frame(width: 60, height: 60).id("ring")
    }
    """

    static let ids = ["switch", "glass", "tinted", "group", "material", "steps", "slider", "segments", "progress", "radial", "infinite",
                      "spinner", "search", "tokens", "time", "color", "hlist", "waveform", "blob", "fire", "ring"]

    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    override func tearDown() {
        LoomSandboxNatives.installed = LoomSandboxNatives()
        super.tearDown()
    }

    private func files(_ source: String, point: LoomPluginPoint = .settings) throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": "org.example.natives", "name": "Natives", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"], "permissions": [] as [Any],
            "extensions": [["id": point.rawValue.lowercased(), "point": point.rawValue, "document": "main", "title": "Natives"]]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func denial(_ source: String, point: LoomPluginPoint = .settings) -> String? {
        do {
            _ = try LoomPluginPackage(files: files(source, point: point))
            return nil
        } catch let LoomPluginError.denied(message) {
            return message
        } catch {
            return "\(error)"
        }
    }

    func testNativeComponentsCompileAtUserTrustAndRenderWithTheAppKit() throws {
        _ = NSApplication.shared
        let stub = SandboxNativeStub()
        LoomSandboxNatives.installed = stub.natives
        let package = try LoomPluginPackage(files: files(Self.components))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-natives-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: directory, store: { store })
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: plan.added)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 360, height: 900)))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        view.updateNow()
        for id in Self.ids {
            let element = try XCTUnwrap(view.element(id: id), id)
            XCTAssertGreaterThan(element.frame.width, 0, id)
            XCTAssertGreaterThan(element.frame.height, 0, id)
        }
        XCTAssertEqual(Set(stub.controls), [.toggle, .stepSlider], "only the sandbox native controls are hosted, never the app's text input or media")
        XCTAssertGreaterThanOrEqual(stub.glasses, 2)
        XCTAssertEqual(session.uiContext(theme: .light).nativeControls, [.toggle, .stepSlider])
    }

    func testEnginePaintedFallbacksRenderWithoutTheAppKit() throws {
        _ = NSApplication.shared
        LoomSandboxNatives.installed = LoomSandboxNatives()
        let document = try LoomCompiler.compile(Self.components, libraries: LoomPluginLibraries.declarations(), trust: .user)
        XCTAssertNil(LoomSandboxViews.violation(document, profile: .plugin))
        XCTAssertNoThrow(try LoomPluginRuntime.validate(document, manifest: LoomPluginPackage(files: files(Self.components)).manifest))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        LoomSandboxNatives.installed.apply(to: &context)
        XCTAssertNil(context.makeNativeControl)
        XCTAssertNil(context.makeGlass)
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 360, height: 900), trust: .user)
        view.updateNow()
        for id in Self.ids { XCTAssertNotNil(view.element(id: id), id) }
    }

    func testBlockedComponentsAreRejectedWithAClearReason() {
        XCTAssertEqual(denial("Media(\"photo:1\").frame(width: 40, height: 40)"),
                       "Media is one of the unsupported views in add-ons: it plays account photos and videos through the app's media players, which reaches host data")
        XCTAssertEqual(denial("state code = \"\"\nCodeField(count: 5, code: $code)"),
                       "CodeField is one of the unsupported views in add-ons: it imitates Telegram's sign-in code entry, a phishing risk; use TextField")
        XCTAssertEqual(denial("Text(\"Blur\").backdrop(blur: 20)"),
                       "Raw backdrop filters are one of the unsupported views in add-ons; use .glass(…) or .backdrop(material:) with window, light, dark, ultraDark, hudWindow, titlebar, menu")
        XCTAssertEqual(denial("Text(\"Blur\").glass(radius: 8).backdrop(blur: 20)"),
                       "Raw backdrop filters are one of the unsupported views in add-ons; use .glass(…) or .backdrop(material:) with window, light, dark, ultraDark, hudWindow, titlebar, menu")
        XCTAssertEqual(denial("state r = 20\nText(\"Blur\").backdrop(blur: r)"),
                       "Raw backdrop filters are one of the unsupported views in add-ons; use .glass(…) or .backdrop(material:) with window, light, dark, ultraDark, hudWindow, titlebar, menu")
        XCTAssertNil(denial("state t = \"accent\"\nText(\"Glass\").glass(radius: 8, tint: t)"))
        XCTAssertNil(denial("Text(\"Material\").backdrop(material: \"menu\")"))
        XCTAssertEqual(denial("VStack { for i in range(3) key i { Text(\"\\(i)\").glass(radius: 8) } }"),
                       "Glass and material backgrounds can't repeat inside for loops or lists; put one behind the whole list")
        let many = (0..<17).map { "Text(\"\($0)\").glass(radius: 8)" }.joined(separator: "\n")
        XCTAssertEqual(denial("VStack {\n" + many + "\n}"), "Glass and material backgrounds are limited to 16 views per document")
        XCTAssertEqual(denial("Text(\"**x**\").markdown()"),
                       "markdown and rich text is one of the unsupported views in add-ons: links and mentions in rich text open app destinations without the link allowlist")
        XCTAssertNil(denial("Text(\"Glass\").glass(radius: 8)"))
    }
}
