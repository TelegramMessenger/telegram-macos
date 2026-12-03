import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class GlassForceBlurTests: XCTestCase {
    final class FakeGlass: LoomHostedGlass {
        let view = NSView()
        var specs: [LoomGlassSpec] = []

        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
            specs.append(spec)
            view.frame = CGRect(origin: .zero, size: size)
        }
    }

    private var windows: [NSWindow] = []
    private var made: [FakeGlass] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        made = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.makeGlass = { [unowned self] _ in
            let g = FakeGlass()
            self.made.append(g)
            return g
        }
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, id: String) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func alpha(_ color: CGColor?) -> CGFloat? {
        color.flatMap { $0.alpha }
    }

    func testPlainGlassFoldsTintAlphaIntoTheTintAndDoesNotForceBlur() throws {
        let view = try makeView("VStack { Rect().frame(width: 120, height: 40).glass(radius: 20, tint: \"accent\", tintAlpha: 0.4).id(\"g\") }")
        let spec = try XCTUnwrap(made.first?.specs.last)
        XCTAssertEqual(try XCTUnwrap(alpha(spec.tint)), 0.4, accuracy: 0.001)
        XCTAssertEqual(spec.tintAlpha, 0.3)
        XCTAssertFalse(spec.forceBlur)
        XCTAssertFalse(spec.customTint)
        let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer)
        XCTAssertEqual(layer.surface?.hostedGlass?.poolKey, "")
    }

    func testDefaultGlassKeepsTheBackgroundTintAlpha() throws {
        _ = try makeView("VStack { Rect().frame(width: 120, height: 40).glass(radius: 20).id(\"g\") }")
        let spec = try XCTUnwrap(made.first?.specs.last)
        XCTAssertNil(spec.tint)
        XCTAssertEqual(spec.tintAlpha, 0.3)
        XCTAssertFalse(spec.forceBlur)
        XCTAssertFalse(spec.customTint)
    }

    func testCustomTintKeepsTheColourOpaqueAndPassesTintAlphaApart() throws {
        _ = try makeView("VStack { Rect().frame(width: 120, height: 40).glass(radius: 20, tint: \"card\", tintAlpha: 0, customTint: true).id(\"g\") }")
        let spec = try XCTUnwrap(made.first?.specs.last)
        XCTAssertEqual(try XCTUnwrap(alpha(spec.tint)), 1, accuracy: 0.001)
        XCTAssertEqual(spec.tintAlpha, 0)
        XCTAssertTrue(spec.customTint)
        XCTAssertFalse(spec.forceBlur)
    }

    func testMainShellGlassForcesBlurWithAnOpaqueCardTintAndNoTintAlpha() throws {
        let view = try makeView("ZStack(alignment: .topLeading) { Rect().background(.card).cornerRadius(20, curve: \"continuous\").fillWidth().fillHeight().id(\"background\") Rect().fillWidth().fillHeight().glass(radius: 20, tint: \"card\", tintAlpha: 0, customTint: true, forceBlur: true).id(\"glass\").disabled(true).accessibility(role: \"none\") }.fillWidth().fillHeight()")
        let spec = try XCTUnwrap(made.first?.specs.last)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(spec.radius, 20)
        XCTAssertTrue(spec.forceBlur)
        XCTAssertTrue(spec.customTint)
        XCTAssertEqual(spec.tintAlpha, 0)
        XCTAssertEqual(try XCTUnwrap(alpha(spec.tint)), 1, accuracy: 0.001)
        XCTAssertTrue(spec.shadow)
        XCTAssertTrue(spec.border)
        let layer = try XCTUnwrap(element(view, id: "glass")?.renderObject as? LoomLayer)
        XCTAssertEqual(layer.surface?.hostedGlass?.poolKey, "#blur")
    }

    func testForceBlurGlassIsNeverReusedForPlainGlass() throws {
        let view = try makeView("""
        state blur = true
        VStack {
            if blur {
                Rect().frame(width: 120, height: 40).glass(radius: 20, forceBlur: true).id("b")
            } else {
                Rect().frame(width: 120, height: 40).glass(radius: 20).id("p")
            }
        }
        """)
        XCTAssertEqual(made.count, 1)
        view.runtime.set("blur", .bool(false))
        view.updateNow()
        XCTAssertEqual(made.count, 2)
        XCTAssertFalse(try XCTUnwrap(made.last?.specs.last).forceBlur)
    }
}
