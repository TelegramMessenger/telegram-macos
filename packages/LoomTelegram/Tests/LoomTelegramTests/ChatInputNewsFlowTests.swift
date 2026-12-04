import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputNewsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputNewsChannelView: an accent capsule inset 2 pt inside the glass container, rounded to half its height, shown only in the Add to News mode",
        "The content (icon, title, chevron) is centred in the container; the icon sits at x 0 centred with floorToScreenPixels, the title after it (icon width + 6) and the chevron 6 pt after the title",
        "DynamicCounterTextView(rolling: true) draws every character as its own TextView at its kerned offset; an entering character scales 0.001 -> 1 and rises from 0.4 of its height on the legacy spring over 0.4 s, unblurs 6 -> 0 over 0.2 s and fades in over 0.18 s, each delayed 0.002 s per point from the first entering character",
        "A leaving character rises 0.4 of its height, shrinks to 0.01, blurs to 6 and fades out over 0.18 s, then is removed",
        "fadeOut(ImageView): the old icon or chevron is copied into a ghost at its old frame that fades out over 0.2 s easeOut",
        "runGlare: switching to or from Add to News sweeps a white 0 -> 0.9 -> 0 band, 1.1 x height wide and 2.5 x height tall, tilted -0.45 rad, from -band to width + band over 0.45 s easeInOut, inside a clip rounded to half the height that grows from the old container width on the 0.35 s spring",
        "Mouse, context menu and scaleOnClick stay on the native container: the document has no tap handlers",
    ]

    private func sourceURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.news.loom")
    }

    private func runtime() throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func all(in root: Element, _ matches: (Element) -> Bool) -> [Element] {
        (matches(root) ? [root] : []) + root.children.flatMap { all(in: $0, matches) }
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func springSamples(from: Double, to: Double) -> [Value] {
        (0 ... 40).map { .double(to + (from - to) * (1 - Double($0) / 40)) }
    }

    private func times() -> [Value] {
        (0 ... 40).map { .double(Double($0) / 40) }
    }

    private func glyph(id: Int, text: String, x: Double, entering: Bool = false, leaving: Bool = false, since: Double = 0, delay: Double = 0) -> Value {
        let animates = entering || leaving
        return .record(LoomRecord([
            "id": .int(id), "text": .string(text), "weight": .string("medium"), "color": .string("#ffffffff"),
            "x": .double(x), "out": .bool(leaving),
            "ks": animates ? .list(leaving ? springSamples(from: 1, to: 0.01) : springSamples(from: 0.001, to: 1)) : .list([]),
            "ky": animates ? .list(leaving ? springSamples(from: 0, to: -7) : springSamples(from: 7, to: 0)) : .list([]),
            "kt": animates ? .list(times()) : .list([]),
            "ko": animates ? .list(leaving ? [.double(1), .double(0)] : [.double(0), .double(1)]) : .list([]),
            "kb": animates ? .list(leaving ? [.double(0), .double(6)] : [.double(6), .double(0)]) : .list([]),
            "kbd": .double(leaving ? 0.18 : 0.2),
            "since": .double(since), "delay": .double(delay),
        ]))
    }

    private func picture(key: Int, name: String, size: Double, x: Double, y: Double, ghost: Bool = false, since: Double = 0) -> Value {
        .record(LoomRecord([
            "key": .int(key), "name": .string(name), "size": .double(size), "x": .double(x), "y": .double(y),
            "fo": since > 0 ? .list(ghost ? [.double(1), .double(0)] : [.double(0), .double(1)]) : .list([]),
            "since": .double(since),
        ]))
    }

    private func record(accentOn: Bool = true, glyphs: [Value], icon: Value = .string(""), chevron: Value = .string(""), iconGhosts: [Value] = [], glares: [Value] = [], af: [Value] = [], afs: Double = 0) -> Value {
        .record(LoomRecord([
            "w": .double(200), "h": .double(40), "accent": .string("#3390ecff"), "accentOn": .bool(accentOn),
            "aw": .double(196), "ah": .double(36), "af": .list(af), "afd": .double(0.18), "afs": .double(afs),
            "glares": .list(glares), "cx": .double(48), "cw": .double(104),
            "tx": .double(20), "ty": .double(11.5), "tw": .double(84), "th": .double(17),
            "glyphs": .list(glyphs), "iconGhosts": .list(iconGhosts), "chevronGhosts": .list([]),
            "icon": icon, "chevron": chevron,
            "motion": .record(LoomRecord(["duration": .double(0)])),
            "roll": .record(LoomRecord(["duration": .double(0)])),
            "fd": .double(0.2),
        ]))
    }

    func testSourceAndBundledDocumentsAreSelfContained() throws {
        let libraries = LoomTelegramLibraries.registry()
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        let bundled = try Document(data: try LoomScreenBuild.binary(at: sourceURL().deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        for (name, document) in [("source", compiled), ("bundled", bundled)] {
            XCTAssertTrue(Set(LoomTelegramLibraries.chatInputState.functions.map(\.name)).isSuperset(of: document.functions), "\(name): the news panel calls only chatInputState")
            XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(name): only embedded screen metadata")
        }
    }

    func testAddModeGeometry() throws {
        let runtime = try runtime()
        let glyphs = [glyph(id: 1, text: "A", x: 0), glyph(id: 2, text: "d", x: 9.5), glyph(id: 3, text: "d", x: 17.5)]
        XCTAssertTrue(runtime.handle("update", [record(glyphs: glyphs, icon: picture(key: 0, name: "chatInputNews:icon.4:1", size: 14, x: 0, y: 13))]))
        layout(runtime, size: CGSize(width: 200, height: 40))

        let accent = try XCTUnwrap(element("accent", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(accent), CGRect(x: 2, y: 2, width: 196, height: 36), legacyBehaviors[0])
        XCTAssertEqual(accent.style.corners, .record(["all": .double(18), "curve": .string("continuous")]), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("accentLayer", in: runtime.root)).style.opacity, 1, legacyBehaviors[0])

        let icon = try XCTUnwrap(element("icon", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(icon), CGRect(x: 48, y: 13, width: 14, height: 14), legacyBehaviors[1])
        XCTAssertEqual(try XCTUnwrap(element("iconImage", in: runtime.root)).style.image, "chatInputNews:icon.4:1", legacyBehaviors[1])

        let title = try XCTUnwrap(element("title", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(title).origin, CGPoint(x: 68, y: 11.5), legacyBehaviors[1])
        let second = try XCTUnwrap(element("glyph.2", in: runtime.root), legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(second).origin, CGPoint(x: 77.5, y: 11.5), legacyBehaviors[2])
        XCTAssertNil(second.style.keyframes, legacyBehaviors[2])
        XCTAssertNil(element("chevron", in: runtime.root), legacyBehaviors[1])
        XCTAssertTrue(all(in: runtime.root) { $0.style.onTap != nil }.isEmpty, legacyBehaviors[6])
    }

    func testEnteringGlyphCarriesTheRollingTimelines() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record(accentOn: false, glyphs: [glyph(id: 7, text: "e", x: 24, entering: true, since: 100, delay: 0.016)])]))
        layout(runtime, size: CGSize(width: 200, height: 40))
        let wrapper = try XCTUnwrap(element("glyph.7", in: runtime.root), legacyBehaviors[2])
        let motion = try XCTUnwrap(wrapper.style.keyframes, legacyBehaviors[2])
        XCTAssertEqual(motion.duration, 0.4, accuracy: 1e-9, legacyBehaviors[2])
        XCTAssertEqual(motion.delay, 0.016, accuracy: 1e-9, legacyBehaviors[2])
        XCTAssertEqual(motion.since, 100, legacyBehaviors[2])
        XCTAssertEqual(motion.values["scale"]?.first ?? 0, 0.001, accuracy: 1e-9, legacyBehaviors[2])
        XCTAssertEqual(motion.values["y"]?.first ?? 0, 7, accuracy: 1e-9, legacyBehaviors[2])
        XCTAssertEqual(motion.values["scale"]?.count, 41, legacyBehaviors[2])
        XCTAssertEqual(motion.times?.count, 41, legacyBehaviors[2])
        let blur = try XCTUnwrap(element("glyphBlur.7", in: runtime.root)?.style.keyframes, legacyBehaviors[2])
        XCTAssertEqual(blur.values["blur"], [6, 0], legacyBehaviors[2])
        XCTAssertEqual(blur.duration, 0.2, accuracy: 1e-9, legacyBehaviors[2])
        let text = try XCTUnwrap(element("glyphText.7", in: runtime.root), legacyBehaviors[2])
        XCTAssertEqual(text.style.keyframes?.values["opacity"], [0, 1], legacyBehaviors[2])
        XCTAssertEqual(text.style.keyframes?.duration ?? 0, 0.18, accuracy: 1e-9, legacyBehaviors[2])
        XCTAssertEqual(text.style.opacity, 1, legacyBehaviors[2])
        XCTAssertEqual(try XCTUnwrap(element("accentLayer", in: runtime.root)).style.opacity, 0, legacyBehaviors[0])
    }

    func testLeavingGlyphEndsTransparent() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record(glyphs: [glyph(id: 3, text: "d", x: 17.5, leaving: true, since: 50)])]))
        layout(runtime, size: CGSize(width: 200, height: 40))
        let text = try XCTUnwrap(element("glyphText.3", in: runtime.root), legacyBehaviors[3])
        XCTAssertEqual(text.style.opacity, 0, legacyBehaviors[3])
        XCTAssertEqual(text.style.keyframes?.values["opacity"], [1, 0], legacyBehaviors[3])
        let wrapper = try XCTUnwrap(element("glyph.3", in: runtime.root)?.style.keyframes, legacyBehaviors[3])
        XCTAssertEqual(wrapper.values["scale"]?.last ?? 1, 0.01, accuracy: 1e-9, legacyBehaviors[3])
        XCTAssertEqual(wrapper.values["y"]?.last ?? 0, -7, accuracy: 1e-9, legacyBehaviors[3])
        XCTAssertEqual(try XCTUnwrap(element("glyphBlur.3", in: runtime.root)?.style.keyframes).duration, 0.18, accuracy: 1e-9, legacyBehaviors[3])
    }

    func testGhostIconFadesOutAtItsOldFrame() throws {
        let runtime = try runtime()
        let ghost = picture(key: 9, name: "chatInputNews:icon.2:1", size: 14, x: 0, y: 13, ghost: true, since: 10)
        XCTAssertTrue(runtime.handle("update", [record(accentOn: false, glyphs: [], iconGhosts: [ghost])]))
        layout(runtime, size: CGSize(width: 200, height: 40))
        let ghostView = try XCTUnwrap(element("iconGhost.9", in: runtime.root), legacyBehaviors[4])
        XCTAssertEqual(frameInRoot(ghostView), CGRect(x: 48, y: 13, width: 14, height: 14), legacyBehaviors[4])
        XCTAssertEqual(ghostView.style.opacity, 0, legacyBehaviors[4])
        XCTAssertEqual(ghostView.style.keyframes?.values["opacity"], [1, 0], legacyBehaviors[4])
        XCTAssertEqual(ghostView.style.keyframes?.duration ?? 0, 0.2, accuracy: 1e-9, legacyBehaviors[4])
    }

    func testGlareSweepsOnceInsideARoundedClip() throws {
        let runtime = try runtime()
        let band = 44.0
        let glare: Value = .record(LoomRecord([
            "key": .int(5), "w": .double(200), "band": .double(band), "bh": .double(100),
            "bx": .double(200 + band - band / 2), "by": .double(20 - 50), "angle": .double(-0.45 * 180 / .pi),
            "sx": .list([.double(-(200 + band * 2)), .double(0)]), "sd": .double(0.45),
            "ws": .list(springSamples(from: 150, to: 200)), "wt": .list(times()), "wd": .double(0.35),
            "since": .double(42),
        ]))
        XCTAssertTrue(runtime.handle("update", [record(glyphs: [], glares: [glare])]))
        layout(runtime, size: CGSize(width: 200, height: 40))
        let clip = try XCTUnwrap(element("glare", in: runtime.root), legacyBehaviors[5])
        XCTAssertEqual(frameInRoot(clip), CGRect(x: 0, y: 0, width: 200, height: 40), legacyBehaviors[5])
        XCTAssertTrue(clip.style.clip, legacyBehaviors[5])
        XCTAssertEqual(clip.style.cornerRadius, 20, legacyBehaviors[5])
        XCTAssertEqual(clip.style.keyframes?.values["width"]?.first ?? 0, 150, accuracy: 1e-9, legacyBehaviors[5])
        XCTAssertEqual(clip.style.keyframes?.duration ?? 0, 0.35, accuracy: 1e-9, legacyBehaviors[5])
        let sweep = try XCTUnwrap(element("glareBand", in: runtime.root), legacyBehaviors[5])
        XCTAssertEqual(frameInRoot(sweep), CGRect(x: 222, y: -30, width: band, height: 100), legacyBehaviors[5])
        XCTAssertEqual(Double(sweep.style.rotation), -0.45 * 180 / .pi, accuracy: 1e-6, legacyBehaviors[5])
        XCTAssertEqual(sweep.style.keyframes?.values["x"], [-(200 + band * 2), 0], legacyBehaviors[5])
        XCTAssertEqual(sweep.style.keyframes?.duration ?? 0, 0.45, accuracy: 1e-9, legacyBehaviors[5])
        XCTAssertEqual(sweep.style.keyframes?.since, 42, legacyBehaviors[5])
    }

    func testAccentFadeUsesTheLegacyDuration() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record(accentOn: true, glyphs: [], af: [.double(0), .double(1)], afs: 12)]))
        layout(runtime, size: CGSize(width: 200, height: 40))
        let layer = try XCTUnwrap(element("accentLayer", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(layer.style.keyframes?.values["opacity"], [0, 1], legacyBehaviors[0])
        XCTAssertEqual(layer.style.keyframes?.duration ?? 0, 0.18, accuracy: 1e-9, legacyBehaviors[0])
        XCTAssertEqual(layer.style.keyframes?.since, 12, legacyBehaviors[0])
    }
}
