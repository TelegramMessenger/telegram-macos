import Foundation
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import XCTest

final class NavigationAccessoriesFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "CallNavigationHeaderView and GroupCallNavigationHeaderView: tapping the bar opens the call window, mute toggles mute, end leaves or hangs up",
        "Terminated calls without recall disable mute and leave and dim controls to 0.8 opacity while keeping tap-to-open active",
        "Status timer and active speaker updates change only the status text while keeping mute and leave geometry stable",
    ]

    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func packageFile(_ relativePath: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent(relativePath)
    }

    private func runtime(_ relativePath: String) throws -> (LoomRuntime, Sink) {
        let source = try String(contentsOf: packageFile(relativePath), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        let sink = Sink()
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.delegate = sink
        return (runtime, sink)
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func texts(in root: Element) -> [String] {
        var out: [String] = []
        func visit(_ element: Element) {
            if element.kind == .text { out.append(element.style.text) }
            for child in element.children { visit(child) }
        }
        visit(root)
        return out
    }

    private func tap(_ id: String, on runtime: LoomRuntime) throws {
        let target = try XCTUnwrap(element(id, in: runtime.root), "missing element \(id)")
        let action = try XCTUnwrap(target.style.onTap, "element \(id) has no tap handler")
        runtime.perform(action: action, on: target)
    }

    private func spans(_ text: String) -> Value {
        .list([.record(["text": .string(text)])])
    }

    private func callChrome(
        title: String = "Alex Rivera",
        titleWidth: Double = 60,
        status: String = "Ringing",
        statusHeight: Double = 16,
        enabled: Bool = true,
        muted: Bool = false,
        endLabel: String = "End Call"
    ) -> Value {
        .record(LoomRecord([
            "title": .string(title),
            "titleWidth": .double(titleWidth), "titleSpans": spans(title),
            "status": .string(status), "statusSpans": spans(status),
            "statusWidth": .double(50),
            "statusHeight": .double(statusHeight),
            "enabled": .bool(enabled),
            "muted": .bool(muted),
            "micImage": .string(muted ? "callbar:muted" : "callbar:unmuted"),
            "micWidth": .double(18),
            "micHeight": .double(18),
            "endImage": .string("callbar:end"),
            "endWidth": .double(34),
            "endHeight": .double(28),
            "endLabel": .string(endLabel),
        ]))
    }

    func testCallBarActiveAndTerminatedFlowsAndStatusUpdates() throws {
        let (runtime, sink) = try runtime("CallsUI/Sources/CallsUI/Loom/calls.navigationbar.loom")
        XCTAssertTrue(runtime.handle("resize", [.double(536)]))
        XCTAssertTrue(runtime.handle("chrome", [callChrome()]))
        layout(runtime, size: CGSize(width: 560, height: 47))

        XCTAssertEqual(texts(in: try XCTUnwrap(element("status", in: runtime.root))), ["Ringing"])
        XCTAssertEqual(texts(in: try XCTUnwrap(element("title", in: runtime.root))), ["Alex Rivera"])
        let muteX = frameInRoot(try XCTUnwrap(element("mute", in: runtime.root))).minX
        let leaveX = frameInRoot(try XCTUnwrap(element("leave", in: runtime.root))).minX

        try tap("call", on: runtime)
        try tap("mute", on: runtime)
        try tap("leave", on: runtime)
        XCTAssertEqual(sink.events.map(\.name), ["open", "mute", "leave"], legacyBehaviors[0])

        sink.events.removeAll()
        XCTAssertTrue(runtime.handle("status", [.string("01:25"), .double(34), .double(16), spans("01:25")]))
        layout(runtime, size: CGSize(width: 560, height: 47))
        XCTAssertEqual(texts(in: try XCTUnwrap(element("status", in: runtime.root))), ["01:25"], legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("mute", in: runtime.root))).minX, muteX, legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("leave", in: runtime.root))).minX, leaveX, legacyBehaviors[2])

        XCTAssertTrue(runtime.handle("chrome", [callChrome(title: "Alex Rivera", status: "Call Ended", enabled: false, muted: true)]))
        layout(runtime, size: CGSize(width: 560, height: 47))
        let mute = try XCTUnwrap(element("mute", in: runtime.root))
        let leave = try XCTUnwrap(element("leave", in: runtime.root))
        XCTAssertTrue(mute.style.disabled, legacyBehaviors[1])
        XCTAssertTrue(leave.style.disabled, legacyBehaviors[1])
        XCTAssertEqual(mute.style.opacity, 0.8, accuracy: 0.001, legacyBehaviors[1])
        XCTAssertEqual(leave.style.opacity, 0.8, accuracy: 0.001, legacyBehaviors[1])

        try tap("call", on: runtime)
        try tap("mute", on: runtime)
        try tap("leave", on: runtime)
        XCTAssertEqual(sink.events.map(\.name), ["open"], legacyBehaviors[1])
    }

    func testCallBarCentersStatusThatExceedsTheBannerHeight() throws {
        let (runtime, _) = try runtime("CallsUI/Sources/CallsUI/Loom/calls.navigationbar.loom")
        let bounds = CGSize(width: 560, height: 47)
        let multilineStatus = "Ali\nRosa"
        XCTAssertTrue(runtime.handle("resize", [.double(536)]))
        XCTAssertTrue(runtime.handle("chrome", [callChrome(status: multilineStatus, statusHeight: 38)]))
        layout(runtime, size: bounds)

        let status = try XCTUnwrap(element("status", in: runtime.root))
        let mute = try XCTUnwrap(element("mute", in: runtime.root))
        let leave = try XCTUnwrap(element("leave", in: runtime.root))
        let muteFrame = frameInRoot(mute)
        let leaveFrame = frameInRoot(leave)
        XCTAssertEqual(status.style.offsetY, -2)
        XCTAssertEqual(texts(in: status), [multilineStatus])

        XCTAssertTrue(runtime.handle("status", [.string("Rosa"), .double(31), .double(19), spans("Rosa")]))
        layout(runtime, size: bounds)
        XCTAssertEqual(status.style.offsetY, 0)
        XCTAssertEqual(texts(in: status), ["Rosa"])

        XCTAssertTrue(runtime.handle("status", [.string(multilineStatus), .double(31), .double(38), spans(multilineStatus)]))
        layout(runtime, size: bounds)
        XCTAssertEqual(status.style.offsetY, -2)
        XCTAssertEqual(frameInRoot(mute), muteFrame)
        XCTAssertEqual(frameInRoot(leave), leaveFrame)
    }

    func testCallBarClipsTheNaturalWidthOfLongTitles() throws {
        let (runtime, _) = try runtime("CallsUI/Sources/CallsUI/Loom/calls.navigationbar.loom")
        let longTitle = String(repeating: "東京音楽コミュニティ", count: 4)
        XCTAssertTrue(runtime.handle("resize", [.double(356)]))
        XCTAssertTrue(runtime.handle("chrome", [callChrome(title: longTitle, titleWidth: 558)]))
        layout(runtime, size: CGSize(width: 380, height: 47))

        let viewport = try XCTUnwrap(element("title", in: runtime.root))
        XCTAssertTrue(viewport.style.clip)
        XCTAssertEqual(frameInRoot(viewport).width, 206)
        XCTAssertEqual(try XCTUnwrap(viewport.children.first).frame.width, 558)
        XCTAssertEqual(texts(in: viewport), [longTitle])
    }
}
