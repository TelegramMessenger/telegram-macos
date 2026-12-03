import XCTest
import LoomCompiler
import LoomCompilerServer
@_spi(LoomTools) import LoomUI
import LoomCompilerXPC
import LoomCore
@testable import LoomWidgets

private final class NativeListener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = LoomCompilerXPCInterface.service()
        connection.exportedObject = LoomCompileSession()
        connection.resume()
        return true
    }
}

private final class StubControl: LoomNativeControl {
    let view = NSView()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class StubGlass: LoomHostedGlass {
    let view = NSView()
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {}
}

final class WidgetNativeComponentsTests: XCTestCase {
    private let delegate = NativeListener()
    private var listener: NSXPCListener!
    private var client: LoomCompilerClient!

    static let components = """
    state on = true
    state step = 1
    state level = 0.4
    state tab = 0
    state query = ""
    state tokens = [["id": "work", "title": "Work"]]
    state color = "#3497ED"
    VStack(spacing: 8) {
        HStack(spacing: 8) {
            Toggle(isOn: $on).id("switch")
            Text("Glass").padding(8).glass(radius: 12, interactive: true).id("glass")
        }.glassGroup(spacing: 4).id("group")
        Text("Material").padding(8).backdrop(material: "hudWindow").id("material")
        StepSlider(value: step, steps: ["S", "M", "L"]).onChange { step = newValue }.frame(width: 200, height: 30).id("steps")
        Segments(titles: ["All", "Unread"], selected: tab).onChange { tab = newValue }.id("segments")
        RadialProgress("fetching", progress: level).frame(width: 40, height: 40).id("radial")
        InfiniteProgress(nil).frame(width: 24, height: 24).id("infinite")
        TokenField("Add", text: $query, tokens: tokens).id("tokens")
        ColorPicker(color: color).onChange { color = newValue }.frame(width: 200, height: 160).id("color")
        HList { Text("One"); Text("Two") }.frame(height: 24).id("hlist")
        Waveform([0.1, 0.8, 0.4, 0.9], progress: level).frame(width: 120, height: 28).id("waveform")
        VoiceBlob(level: level).frame(width: 60, height: 60).id("blob")
        FireTimer(deadline: 1795000000, timeout: 60).frame(width: 24, height: 24).id("fire")
        StoryRing(count: 3, unseen: 1).frame(width: 60, height: 60).id("ring")
    }
    """

    static let ids = ["switch", "glass", "group", "material", "steps", "segments", "radial", "infinite", "tokens", "color",
                      "hlist", "waveform", "blob", "fire", "ring"]

    override func setUp() {
        super.setUp()
        listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        let endpoint = listener.endpoint
        client = LoomCompilerClient(makeConnection: { NSXPCConnection(listenerEndpoint: endpoint) })
    }

    override func tearDown() {
        listener.invalidate()
        LoomSandboxNatives.installed = LoomSandboxNatives()
        super.tearDown()
    }

    private func failure(_ source: String) -> String? {
        do {
            _ = try LoomWidgetCompiler.compile(.single(source), client: client)
            return nil
        } catch let failure as LoomCompilation.Failure {
            return failure.message
        } catch {
            return "\(error)"
        }
    }

    func testNativeComponentsCompileInTheWidgetServiceAndRenderWithTheAppKit() throws {
        _ = NSApplication.shared
        var hosted: [NodeKind] = []
        var glasses = 0
        LoomSandboxNatives.installed = LoomSandboxNatives(controls: [.toggle, .stepSlider, .textField], makeControl: { element, _ in
            hosted.append(element.kind)
            return StubControl()
        }, makeGlass: { _ in
            glasses += 1
            return StubGlass()
        })
        let document = try LoomWidgetCompiler.compile(.single(Self.components), client: client)
        XCTAssertNoThrow(try LoomWidgetProfile.validate(document))
        let session = LoomWidgetSession(document: document, state: [:], theme: .light, locale: "en", canRequest: false,
                                        ask: { _ in }, request: { _, done in done(.failure(.notAllowed)) })
        let view = session.makeView(width: 360)
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 900)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        view.updateNow()
        for id in Self.ids {
            let element = try XCTUnwrap(view.element(id: id), id)
            XCTAssertGreaterThan(element.frame.width, 0, id)
            XCTAssertGreaterThan(element.frame.height, 0, id)
        }
        XCTAssertEqual(Set(hosted), [.toggle, .stepSlider])
        XCTAssertGreaterThanOrEqual(glasses, 1)
        XCTAssertEqual(LoomWidgetSession.allowedViews, LoomSandboxViews.allowedViews(.widget))
    }

    func testBlockedComponentsAreRejectedByTheWidgetService() {
        XCTAssertEqual(failure("Media(\"photo:1\").frame(width: 40, height: 40)"),
                       "Media is one of the unsupported views in message widgets: it plays account photos and videos through the app's media players, which reaches host data")
        XCTAssertEqual(failure("Text(\"Blur\").backdrop(blur: 20)"),
                       "Raw backdrop filters are one of the unsupported views in message widgets; use .glass(…) or .backdrop(material:) with window, light, dark, ultraDark, hudWindow, titlebar, menu")
        XCTAssertEqual(failure("VStack { for i in range(3) key i { Text(\"\\(i)\").glass(radius: 8) } }"),
                       "Glass and material backgrounds can't repeat inside for loops or lists; put one behind the whole list")
        XCTAssertNil(failure("Text(\"Glass\").glass(radius: 8)"))
    }
}
