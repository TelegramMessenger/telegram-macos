import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatScreenFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatControllerView.tableRect: the history fills the view below the header tolerance (0, tolerance, width, height - tolerance)",
        "ChatControllerView.updateFrame: the input sits at the table's bottom minus its height (at the view's bottom edge while the theme selector is up), at least 50 pt tall",
        "The chat background spans the superview width from -frame.minX and the window height, anchored to the view's bottom edge (shadowX, -(windowHeight - height), shadowWidth, windowHeight)",
        "The top edge effect runs from max(100, inset) above the view to 24 pt below the header (overflow + bar + header), its blur to 10 pt below the header",
        "The bottom edge effect starts 24 pt above the input (not above 0) and is max(windowHeight + 200, 600) tall; its blur runs from 4 pt below the input pill top to max(height, pill top), at least 60 pt",
        "scrollerRect is 64x64 at the trailing edge (minus the 44 pt selection column) 6 pt above the input; mentions, reactions and poll votes stack 50 pt up (56 with a badge) and collapse onto the slot below when the scroller is hidden, keeping legacy's overlaps",
        "The progress indicator is 30x30 centred (rounded) in the view and lifted by half the input height; the monoforum offset applies until the next layout",
        "The layout root is a layout-only document: no functions, no appear handler, only embedded-screen metadata",
        "The root document draws the chat wallpaper in Loom (BackgroundView colours, rotation, pattern, intensity, dark inversion) under six unconditional Media slots in legacy z-order: history, chrome (edge effects, navigation, overlays), monoforum, input, header, overlay",
        "The navigation buttons are 64 pt hit areas with a 40 pt interactive capsule glass 12 pt in (ImageButton.setGlassEffect(size: 40)); the whole 64 pt area takes the tap and, through ancestorPress, springs the glass with its icon and badge like GlassTouchEffect on the button; the icon is centred, active while pressed, with a top-centred count badge; click and long press go to the host",
        "Input glass members join the same blending group (spacing 5) before the navigation glass, so the column and the input share one glass container (K-042.1)",
        "The progress pill is a 30 pt service pill (blurred service colour or the plain service fill, radius 15) with a 24 pt spinner in the service text colour, fading out on removal",
        "EdgeEffectView: the colour fade is a CAGradientLayer from (0.5, 0) to (0.5, 1) for edge .bottom and reversed for .top, with the variable blur backdrop below it in the blur rect, and an optional horizontal alpha mask",
        "ChatToasterView: a capsule LiquidGlassView (tint alpha 0) behind the centred text, the whole pill clickable",
        "ChatStarReactionUndoView: an ultraDark 10 pt rounded panel with the star sticker at (10, 7), title, info, undo text and the 5 s countdown sticker 40 pt from the trailing edge, restarted on every update",
        "ChatVideoProcessingTooltip: an ultraDark panel with the improving-video sticker (white) or the message thumbnail at x 10, the title and info at x 50 and the View button at the trailing edge",
    ]

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private struct Nav {
        var on = false
        var badge = false
    }

    private struct Config {
        var w: Double = 800
        var h: Double = 700
        var tolerance: Double = 0
        var inputHeight: Double = 52
        var themeSelector = false
        var overflow: Double = 0
        var barHeight: Double = 62
        var headerHeight: Double = 0
        var inset: Double = 0
        var windowHeight: Double = 760
        var shadowX: Double = 0
        var shadowWidth: Double = 800
        var selection: Double = 0
        var navInputHeight: Double?
        var scrollerHidden = false
        var scrollerBadge = false
        var mentions = Nav()
        var reactions = Nav()
        var pollVotes = Nav()
        var progress = false
        var progressDx: Double = 0

        var nav: Double {
            navInputHeight ?? max(50, inputHeight)
        }

        var value: Value {
            .record(LoomRecord([
                "w": .double(w), "h": .double(h), "tolerance": .double(tolerance), "inputHeight": .double(inputHeight),
                "themeSelector": .bool(themeSelector), "overflow": .double(overflow), "barHeight": .double(barHeight),
                "headerHeight": .double(headerHeight), "inset": .double(inset), "windowHeight": .double(windowHeight),
                "shadowX": .double(shadowX), "shadowWidth": .double(shadowWidth), "selection": .double(selection),
                "navInputHeight": .double(nav), "scrollerHidden": .bool(scrollerHidden), "scrollerBadge": .bool(scrollerBadge),
                "mentions": .bool(mentions.on), "mentionsBadge": .bool(mentions.badge),
                "reactions": .bool(reactions.on), "reactionsBadge": .bool(reactions.badge),
                "pollVotes": .bool(pollVotes.on), "pollVotesBadge": .bool(pollVotes.badge),
                "progress": .bool(progress), "progressDx": .double(progressDx),
            ]))
        }

        func legacy() -> [String: CGRect] {
            var r: [String: CGRect] = [:]
            let table = CGRect(x: 0, y: tolerance, width: w, height: h - tolerance)
            r["history"] = table
            let inputY = themeSelector ? h : table.maxY - max(50, inputHeight)
            let input = CGRect(x: 0, y: inputY, width: w, height: max(50, inputHeight))
            r["input"] = input
            r["wallpaper"] = CGRect(x: shadowX, y: -(windowHeight - h), width: shadowWidth, height: windowHeight)
            let topExtend = max(100, inset)
            let bubbleShadow = CGRect(x: shadowX, y: -topExtend, width: shadowWidth, height: overflow + barHeight + headerHeight + 24 + topExtend)
            r["edge.top"] = bubbleShadow
            r["edge.top.blur"] = CGRect(x: shadowX, y: bubbleShadow.minY, width: shadowWidth, height: overflow + barHeight + headerHeight + 10 - bubbleShadow.minY)
            r["edge.bottom"] = CGRect(x: shadowX, y: max(0, input.minY - 24), width: shadowWidth, height: max(windowHeight + 200, 600))
            let pillTop = input.maxY - inputHeight
            let blurBottom = max(h, pillTop)
            let blurHeight = max(60, blurBottom - (pillTop + 4))
            r["edge.bottom.blur"] = CGRect(x: shadowX, y: blurBottom - blurHeight, width: shadowWidth, height: blurHeight)
            let scroller = CGRect(x: w - 64 - selection, y: h - nav - 6 - 64, width: 64, height: 64)
            r["nav.scroller"] = scroller
            let step: (Bool) -> Double = { $0 ? -56 : -50 }
            var mentionsRect = CGRect.zero
            if mentions.on {
                mentionsRect = scrollerHidden ? scroller : scroller.offsetBy(dx: 0, dy: step(scrollerBadge))
                r["nav.mentions"] = mentionsRect
            }
            var reactionsRect = CGRect.zero
            if reactions.on {
                if mentions.on {
                    reactionsRect = scrollerHidden ? mentionsRect : mentionsRect.offsetBy(dx: 0, dy: step(mentions.badge))
                } else {
                    reactionsRect = scrollerHidden ? scroller : scroller.offsetBy(dx: 0, dy: step(scrollerBadge))
                }
                r["nav.reactions"] = reactionsRect
            }
            if pollVotes.on {
                if reactions.on {
                    r["nav.pollVotes"] = reactionsRect.offsetBy(dx: 0, dy: step(reactions.badge))
                } else if mentions.on {
                    r["nav.pollVotes"] = mentionsRect.offsetBy(dx: 0, dy: step(mentions.badge))
                } else {
                    r["nav.pollVotes"] = scrollerHidden ? scroller : scroller.offsetBy(dx: 0, dy: step(scrollerBadge))
                }
            }
            if progress {
                r["progress"] = CGRect(x: (((w - 30) / 2).rounded()) + progressDx, y: ((h - 30) / 2).rounded() - nav / 2, width: 30, height: 30)
            }
            return r
        }
    }

    private func sourceURL(_ id: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/\(id).loom")
    }

    private func compile(_ id: String) throws -> Document {
        let source = try String(contentsOf: sourceURL(id), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return try Document(data: document.encoded())
    }

    private func laid(_ runtime: LoomRuntime, width: Double, height: Double = 16384) -> [String: (frame: CGRect, element: Element)] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        let engine = LayoutEngine(measurer: Measurer())
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: width, height: height))
        var result: [String: (CGRect, Element)] = [:]
        func collect(_ element: Element, origin: CGPoint) {
            let transparent = element.kind.isTransparent
            let frame = transparent ? CGRect(origin: origin, size: .zero) : element.frame.offsetBy(dx: origin.x, dy: origin.y)
            if !transparent, !element.style.id.isEmpty { result[element.style.id] = (frame, element) }
            for child in element.children { collect(child, origin: transparent ? origin : frame.origin) }
        }
        collect(runtime.root, origin: .zero)
        return result.mapValues { (frame: $0.0, element: $0.1) }
    }

    private func field(_ value: Value?, _ key: String) -> Value? {
        guard let value, case let .record(record) = value else { return nil }
        return record[key]
    }

    private func assertLayout(_ config: Config, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let runtime = LoomRuntime(document: try compile("chat.screen.layout"), trust: .app)
        XCTAssertTrue(runtime.handle("update", [config.value]), name, file: file, line: line)
        let actual = laid(runtime, width: config.w).mapValues(\.frame)
        let expected = config.legacy()
        XCTAssertEqual(Set(actual.keys), Set(expected.keys), name, file: file, line: line)
        for (id, frame) in expected {
            guard let got = actual[id] else { continue }
            XCTAssertEqual(got.minX, frame.minX, accuracy: 0.0001, "\(name) \(id) x", file: file, line: line)
            XCTAssertEqual(got.minY, frame.minY, accuracy: 0.0001, "\(name) \(id) y", file: file, line: line)
            XCTAssertEqual(got.width, frame.width, accuracy: 0.0001, "\(name) \(id) width", file: file, line: line)
            XCTAssertEqual(got.height, frame.height, accuracy: 0.0001, "\(name) \(id) height", file: file, line: line)
        }
    }

    func testSlotsMatchLegacyLayout() throws {
        try assertLayout(Config(), legacyBehaviors[0])
        try assertLayout(Config(w: 633.5, h: 511, tolerance: 40, inputHeight: 96, headerHeight: 44), legacyBehaviors[0])
        try assertLayout(Config(inputHeight: 30), legacyBehaviors[1])
        try assertLayout(Config(inputHeight: 160, themeSelector: true), legacyBehaviors[1])
    }

    func testWallpaperAndEdgesExtendLikeLegacy() throws {
        try assertLayout(Config(windowHeight: 900, shadowX: -280, shadowWidth: 1080), legacyBehaviors[2])
        try assertLayout(Config(windowHeight: 300, shadowX: -12.5, shadowWidth: 812.5), legacyBehaviors[4])
        try assertLayout(Config(overflow: 18, headerHeight: 46, inset: 140), legacyBehaviors[3])
        try assertLayout(Config(inputHeight: 24, windowHeight: 700), legacyBehaviors[4])
    }

    func testNavigationColumnStacksLikeLegacy() throws {
        try assertLayout(Config(scrollerBadge: true, mentions: Nav(on: true, badge: false), reactions: Nav(on: true, badge: true), pollVotes: Nav(on: true, badge: false)), legacyBehaviors[5])
        try assertLayout(Config(scrollerHidden: true, mentions: Nav(on: true, badge: true), reactions: Nav(on: true, badge: true)), legacyBehaviors[5])
        try assertLayout(Config(scrollerHidden: true, mentions: Nav(on: true, badge: true), pollVotes: Nav(on: true, badge: true)), legacyBehaviors[5])
        try assertLayout(Config(scrollerHidden: true, pollVotes: Nav(on: true, badge: false)), legacyBehaviors[5])
        try assertLayout(Config(selection: 44, navInputHeight: 50, reactions: Nav(on: true, badge: false)), legacyBehaviors[5])
    }

    func testProgressIsCentredAboveTheInput() throws {
        try assertLayout(Config(progress: true), legacyBehaviors[6])
        try assertLayout(Config(w: 801, h: 703, inputHeight: 87, progress: true, progressDx: 46), legacyBehaviors[6])
    }

    func testLayoutDocumentIsLayoutOnly() throws {
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let bundledURL = sourceURL("chat.screen.layout").deletingPathExtension().appendingPathExtension("loomb")
        for (name, document) in [("chat.screen.layout.loom", try compile("chat.screen.layout")), ("chat.screen.layout.loomb", try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram)))] {
            XCTAssertTrue(document.functions.isEmpty, "\(name): \(legacyBehaviors[7])")
            XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(name): \(legacyBehaviors[7])")
            XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(name): \(legacyBehaviors[7])")
        }
    }

    private func rootValues(width: Double, height: Double, x: Double, y: Double, sw: Double, sh: Double, colors: [String], pattern: String = "", patternSize: [Double]? = nil, invert: Bool = false) -> [Value] {
        let s = Value.record(LoomRecord(["w": .double(width), "h": .double(height), "x": .double(x), "y": .double(y), "sw": .double(sw), "sh": .double(sh)]))
        let bg = Value.record(LoomRecord([
            "x": .double(0), "y": .double(0), "w": .double(width), "h": .double(height),
            "colors": .list(colors.map { .string($0) }), "rotation": .double(45), "pattern": .string(pattern),
            "patternSize": patternSize.map { Value.list($0.map { Value.double($0) }) } ?? Value.null,
            "intensity": .double(40), "invert": .bool(invert),
        ]))
        return [s, bg]
    }

    func testRootDrawsWallpaperUnderUnconditionalSlotsInLegacyOrder() throws {
        let runtime = LoomRuntime(document: try compile("chat.screen"), trust: .app)
        let order = ["screen:history", "screen:chrome", "screen:monoforum", "screen:input", "screen:header", "screen:overlay"]
        let configs: [[Value]] = [
            rootValues(width: 1080, height: 900, x: 280, y: 200, sw: 800, sh: 700, colors: ["#FFFFFFFF"]),
            rootValues(width: 640, height: 480, x: 0, y: 0, sw: 640, sh: 480, colors: ["#7FA381FF", "#FFF5C5FF", "#336F55FF", "#FBE37DFF"], pattern: "chatScreenWallpaper:1", patternSize: [480, 640], invert: true),
            rootValues(width: 0, height: 0, x: 0, y: 0, sw: 0, sh: 0, colors: []),
        ]
        var identities: [ObjectIdentifier]?
        for values in configs {
            XCTAssertTrue(runtime.handle("update", values), legacyBehaviors[8])
            guard case let .record(s) = values[0], case let .record(bg) = values[1] else { return XCTFail() }
            let result = laid(runtime, width: s["w"]?.asDouble ?? 0)
            var media: [Element] = []
            runtime.root.forEachDescendant { if $0.kind == .media { media.append($0) } }
            XCTAssertEqual(media.map(\.style.image), order, legacyBehaviors[8])
            let ids = media.map { ObjectIdentifier($0) }
            if let identities {
                XCTAssertEqual(ids, identities, legacyBehaviors[8])
            }
            identities = ids
            for name in order {
                let frame = try XCTUnwrap(result[name]?.frame, name)
                XCTAssertEqual(frame.minX, s["x"]?.asDouble ?? -1, accuracy: 0.0001, name)
                XCTAssertEqual(frame.minY, s["y"]?.asDouble ?? -1, accuracy: 0.0001, name)
                XCTAssertEqual(frame.width, s["sw"]?.asDouble ?? -1, accuracy: 0.0001, name)
                XCTAssertEqual(frame.height, s["sh"]?.asDouble ?? -1, accuracy: 0.0001, name)
            }
            let wallpaper = try XCTUnwrap(result["screen.wallpaper"], legacyBehaviors[8])
            XCTAssertEqual(wallpaper.frame.width, bg["w"]?.asDouble ?? -1, accuracy: 0.0001, legacyBehaviors[8])
            let gradient = wallpaper.element.style.gradient
            XCTAssertEqual(field(gradient, "type")?.asString, "wallpaper", legacyBehaviors[8])
            XCTAssertEqual(field(gradient, "colors"), bg["colors"], legacyBehaviors[8])
            XCTAssertEqual(field(gradient, "pattern")?.asString, bg["pattern"]?.asString, legacyBehaviors[8])
            XCTAssertEqual(field(gradient, "intensity")?.asDouble, 40, legacyBehaviors[8])
            XCTAssertEqual(field(gradient, "rotation")?.asDouble, 45, legacyBehaviors[8])
            XCTAssertEqual(field(gradient, "phase")?.asInt, 0, legacyBehaviors[8])
            XCTAssertEqual(field(gradient, "invert")?.isTruthy ?? false, bg["invert"]?.isTruthy ?? false, legacyBehaviors[8])
        }
    }

    private func navValue(_ id: String, x: Double, y: Double, badge: String = "", d: Double = 0, fade: Bool = true, exits: Bool = true) -> Value {
        let metrics: Value = badge.isEmpty ? .null : .record(["text": .string(badge), "textW": .double(14), "textH": .double(11)])
        return .record(LoomRecord([
            "id": .string(id), "x": .double(x), "y": .double(y), "icon": .string(id + ".icon"), "active": .string(id + ".active"),
            "iw": .double(24), "ih": .double(24), "count": .int(Int(badge) ?? 0), "badge": metrics,
            "scale": .double(2), "label": .string(id), "value": .string(badge), "d": .double(d), "c": .string("easeOut"),
            "fade": .bool(fade), "exits": .bool(exits),
        ]))
    }

    func testNavigationTransitionsMatchLegacyRemoval() throws {
        let runtime = LoomRuntime(document: try compile("chat.screen.chrome"), trust: .app)
        let cases: [(id: String, fade: Bool, exits: Bool, transition: String)] = [
            ("scroller", true, true, "fade|fade"),
            ("scroller", false, true, "|fade"),
            ("scroller", false, false, "|"),
            ("mentions", true, true, "fade|shrink@0.01"),
            ("mentions", true, false, "fade|"),
            ("reactions", true, true, "fade|shrink@0.01"),
            ("reactions", true, false, "fade|"),
            ("pollVotes", true, true, "fade|shrink@0.01"),
            ("pollVotes", true, false, "fade|"),
        ]
        for c in cases {
            XCTAssertTrue(runtime.handle("update", chromeValues(nav: [navValue(c.id, x: 736, y: 578, fade: c.fade, exits: c.exits)])))
            let result = laid(runtime, width: 800, height: 700)
            XCTAssertEqual(result["nav." + c.id]?.element.style.transition, c.transition, c.id)
        }
    }

    private func chromeValues(nav: [Value], input: [Value] = [], progress: Value? = nil) -> [Value] {
        let g = Value.record(LoomRecord(["w": .double(800), "h": .double(700), "tint": .list([.double(1), .double(1), .double(1), .double(0.3)]), "appearance": .string("")]))
        let p = progress ?? .record(LoomRecord(["on": .bool(false), "x": .double(0), "y": .double(0), "blur": .bool(false), "fill": .string("#00000000"), "tint": .string("#00000000"), "color": .string("#FFFFFFFF"), "d": .double(0), "tr": .string("|fade")]))
        return [g, .list(input), .list(nav), p]
    }

    func testNavigationButtonsAreGlassMembersWithHostEvents() throws {
        let runtime = LoomRuntime(document: try compile("chat.screen.chrome"), trust: .app)
        XCTAssertTrue(runtime.handle("update", chromeValues(nav: [navValue("scroller", x: 736, y: 578, badge: "3"), navValue("mentions", x: 736, y: 522)])))
        let result = laid(runtime, width: 800, height: 700)
        let group = try XCTUnwrap(result["glass.group"], legacyBehaviors[10])
        XCTAssertEqual(group.element.style.glassGroup, 5, legacyBehaviors[10])
        for (id, y) in [("scroller", 578.0), ("mentions", 522.0)] {
            let button = try XCTUnwrap(result["nav." + id], id)
            XCTAssertEqual(button.frame, CGRect(x: 736, y: y, width: 64, height: 64), legacyBehaviors[9])
            XCTAssertNotNil(button.element.style.onTap, legacyBehaviors[9])
            XCTAssertNotNil(button.element.style.onLongPress, legacyBehaviors[9])
            XCTAssertEqual(button.element.style.accessibilityLabel, id, legacyBehaviors[9])
            let glass = try XCTUnwrap(result["glass." + id], id)
            XCTAssertEqual(glass.frame, CGRect(x: 748, y: y + 12, width: 40, height: 40), legacyBehaviors[9])
            XCTAssertNil(glass.element.style.onTap, legacyBehaviors[9])
            XCTAssertEqual(field(glass.element.style.backdrop, "ancestorPress")?.isTruthy, true, legacyBehaviors[9])
            let backdrop = glass.element.style.backdrop
            XCTAssertEqual(field(backdrop, "material")?.asString, "glass", legacyBehaviors[9])
            XCTAssertEqual(field(backdrop, "radius")?.asDouble, 999, legacyBehaviors[9])
            XCTAssertEqual(field(backdrop, "interactive")?.isTruthy, true, legacyBehaviors[9])
            var images: [Element] = []
            glass.element.forEachDescendant { if $0.kind == .image { images.append($0) } }
            XCTAssertEqual(images.first?.style.image, id + ".icon", legacyBehaviors[9])
        }
        var texts: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        XCTAssertEqual(texts, ["3"], legacyBehaviors[9])
    }

    func testInputGlassJoinsTheSameGroupBeforeTheColumn() throws {
        let runtime = LoomRuntime(document: try compile("chat.screen.chrome"), trust: .app)
        let member = Value.record(LoomRecord(["id": .string("glass.text"), "x": .double(62), "y": .double(640), "w": .double(476), "h": .double(40), "r": .double(20), "d": .double(0), "c": .string("easeOut")]))
        XCTAssertTrue(runtime.handle("update", chromeValues(nav: [navValue("scroller", x: 736, y: 578)], input: [member])))
        let result = laid(runtime, width: 800, height: 700)
        let group = try XCTUnwrap(result["glass.group"]?.element, legacyBehaviors[10])
        var order: [String] = []
        func visit(_ element: Element) {
            if case .record = element.style.backdrop, element.style.id.hasPrefix("glass.") { order.append(element.style.id) }
            element.children.forEach(visit)
        }
        visit(group)
        XCTAssertEqual(order, ["glass.text"], legacyBehaviors[10])
        XCTAssertNotNil(result["glass.scroller"], legacyBehaviors[10])
        XCTAssertEqual(result["glass.text"]?.frame, CGRect(x: 62, y: 640, width: 476, height: 40), legacyBehaviors[10])
    }

    func testProgressPill() throws {
        let runtime = LoomRuntime(document: try compile("chat.screen.chrome"), trust: .app)
        let progress = Value.record(LoomRecord(["on": .bool(true), "x": .double(385), "y": .double(309), "blur": .bool(false), "fill": .string("#00000080"), "tint": .string("#00000000"), "color": .string("#FFFFFFFF"), "d": .double(0.2), "tr": .string("|fade")]))
        XCTAssertTrue(runtime.handle("update", chromeValues(nav: [], progress: progress)))
        var result = laid(runtime, width: 800, height: 700)
        XCTAssertEqual(result["progress"]?.frame, CGRect(x: 385, y: 309, width: 30, height: 30), legacyBehaviors[11])
        XCTAssertEqual(result["progress"]?.element.style.transition, "|fade", legacyBehaviors[11])
        var spinners: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .spinner { spinners.append($0) } }
        XCTAssertEqual(spinners.count, 1, legacyBehaviors[11])
        XCTAssertTrue(runtime.handle("update", chromeValues(nav: [])))
        result = laid(runtime, width: 800, height: 700)
        XCTAssertNil(result["progress"], legacyBehaviors[11])
    }

    private func text(_ t: String, x: Double, y: Double, w: Double = 80, h: Double = 16, center: Bool = false) -> Value {
        .record(LoomRecord(["t": .string(t), "s": .double(13), "w": .string("regular"), "c": .string("#FFFFFFFF"), "x": .double(x), "y": .double(y), "tw": .double(w), "th": .double(h), "n": .int(1), "center": .bool(center)]))
    }

    func testEdgeEffectsDrawGradientOverVariableBlur() throws {
        let runtime = LoomRuntime(document: try compile("chat.screen.chrome"), trust: .app)
        XCTAssertTrue(runtime.handle("update", chromeValues(nav: [])))
        let edge = Value.record(LoomRecord([
            "id": .string("top"), "x": .double(0), "y": .double(-100), "w": .double(800), "h": .double(230),
            "solid": .string("#FFFFFF99"), "fh": .double(60),
            "colors": .list([.string("#FFFFFF99"), .string("#FFFFFF00")]), "stops": .list([.double(0), .double(1)]),
            "sy": .double(0), "ey": .double(1), "blur": .bool(true), "bx": .double(0), "by": .double(0), "bw": .double(800), "bh": .double(216),
            "be": .double(80), "br": .double(1), "fade": .string("bottom"), "hfade": .bool(false), "hcolors": .list([]), "hstops": .list([]),
            "d": .double(0), "c": .string("easeOut"),
        ]))
        XCTAssertTrue(runtime.handle("paintEdges", [.list([edge])]))
        let result = laid(runtime, width: 800, height: 700)
        let host = try XCTUnwrap(result["edge.top"], legacyBehaviors[12])
        XCTAssertEqual(host.frame, CGRect(x: 0, y: -100, width: 800, height: 230), legacyBehaviors[12])
        var blur: Element?
        var gradient: Element?
        host.element.forEachDescendant { e in
            if self.field(e.style.backdrop, "material")?.asString == "variableBlur" { blur = e }
            if self.field(e.style.gradient, "colors") != nil { gradient = e }
        }
        let blurElement = try XCTUnwrap(blur, legacyBehaviors[12])
        XCTAssertEqual(field(blurElement.style.backdrop, "fade")?.asString, "bottom", legacyBehaviors[12])
        XCTAssertEqual(field(blurElement.style.backdrop, "edgeSize")?.asDouble, 80, legacyBehaviors[12])
        let gradientElement = try XCTUnwrap(gradient, legacyBehaviors[12])
        var fills: [(frame: CGRect, element: Element)] = []
        func collect(_ e: Element, _ origin: CGPoint) {
            let frame = e.kind.isTransparent ? CGRect(origin: origin, size: .zero) : e.frame.offsetBy(dx: origin.x, dy: origin.y)
            if e === gradientElement || (e.style.background != nil && e.children.isEmpty) { fills.append((frame, e)) }
            for c in e.children { collect(c, e.kind.isTransparent ? origin : frame.origin) }
        }
        for child in host.element.children { collect(child, .zero) }
        let fade = try XCTUnwrap(fills.first { $0.element === gradientElement })
        XCTAssertEqual(fade.frame.height, 60, accuracy: 0.0001, legacyBehaviors[12])
        XCTAssertEqual(fade.frame.minY, 230 - 60, accuracy: 0.0001, legacyBehaviors[12])
        XCTAssertEqual(field(gradientElement.style.gradient, "start"), .list([.double(0.5), .double(0)]), legacyBehaviors[12])
        XCTAssertEqual(field(gradientElement.style.gradient, "end"), .list([.double(0.5), .double(1)]), legacyBehaviors[12])
        var order: [Element] = []
        host.element.forEachDescendant { order.append($0) }
        let blurIndex = try XCTUnwrap(order.firstIndex { $0 === blurElement })
        let gradientIndex = try XCTUnwrap(order.firstIndex { $0 === gradientElement })
        XCTAssertLessThan(blurIndex, gradientIndex, legacyBehaviors[12])
    }

    func testToastStarAndVideoOverlays() throws {
        let runtime = LoomRuntime(document: try compile("chat.screen.chrome"), trust: .app)
        XCTAssertTrue(runtime.handle("update", chromeValues(nav: [])))
        let toast = Value.record(LoomRecord(["id": .int(1), "x": .double(340), "y": .double(70), "w": .double(120), "h": .double(36), "text": text("Copied", x: 18, y: 10, w: 84, center: true), "tr": .string("bounce@0.5|fade"), "d": .double(0), "c": .string("easeOut")]))
        let star = Value.record(LoomRecord(["x": .double(250), "y": .double(72), "w": .double(300), "h": .double(44), "countdown": .int(3), "accent": .string("#3E88F7FF"),
                                            "title": text("Stars sent", x: 50, y: 5), "info": text("Reacted", x: 50, y: 23), "undo": text("Undo", x: 215, y: 14),
                                            "d": .double(0), "c": .string("easeOut")]))
        let video = Value.record(LoomRecord(["id": .int(4), "x": .double(250), "y": .double(72), "w": .double(300), "h": .double(44), "published": .bool(true),
                                             "title": text("Published", x: 50, y: 14), "hasInfo": .bool(false), "info": .null, "hasAction": .bool(true), "action": text("View", x: 0, y: 0, w: 40),
                                             "ax": .double(250), "ay": .double(12), "aw": .double(40), "ah": .double(20), "d": .double(0), "c": .string("easeOut")]))
        XCTAssertTrue(runtime.handle("overlays", [.list([toast]), .list([star]), .list([video])]))
        let result = laid(runtime, width: 800, height: 700)
        let toastElement = try XCTUnwrap(result["toast"], legacyBehaviors[13])
        XCTAssertEqual(toastElement.frame, CGRect(x: 340, y: 70, width: 120, height: 36), legacyBehaviors[13])
        XCTAssertEqual(field(toastElement.element.style.backdrop, "material")?.asString, "glass", legacyBehaviors[13])
        XCTAssertNotNil(toastElement.element.style.onTap, legacyBehaviors[13])
        XCTAssertEqual(toastElement.element.style.transition, "bounce@0.5|fade", legacyBehaviors[13])
        let starElement = try XCTUnwrap(result["star"], legacyBehaviors[14])
        XCTAssertEqual(starElement.frame, CGRect(x: 250, y: 72, width: 300, height: 44), legacyBehaviors[14])
        XCTAssertEqual(field(starElement.element.style.backdrop, "material")?.asString, "ultraDark", legacyBehaviors[14])
        var media: [String] = []
        starElement.element.forEachDescendant { if $0.kind == .media { media.append($0.style.image) } }
        XCTAssertEqual(media, ["lottie:star_currency_new", "lottie:countdown5s:once"], legacyBehaviors[14])
        let videoElement = try XCTUnwrap(result["video"], legacyBehaviors[15])
        media = []
        videoElement.element.forEachDescendant { if $0.kind == .media { media.append($0.style.image) } }
        XCTAssertEqual(media, ["screen:videoThumb"], legacyBehaviors[15])
        var taps = videoElement.element.style.onTap != nil ? 1 : 0
        videoElement.element.forEachDescendant { if $0.style.onTap != nil { taps += 1 } }
        XCTAssertEqual(taps, 2, legacyBehaviors[15])
        XCTAssertTrue(runtime.handle("overlays", [.list([]), .list([]), .list([])]))
        let after = laid(runtime, width: 800, height: 700)
        XCTAssertNil(after["toast"], legacyBehaviors[13])
        XCTAssertNil(after["star"], legacyBehaviors[14])
        XCTAssertNil(after["video"], legacyBehaviors[15])
    }

    private func monoforumRow(_ key: String, index: Int, h: Double, selected: Bool, badge: String = "") -> Value {
        .record(LoomRecord([
            "key": .string(key), "index": .int(index), "h": .double(h), "media": .string(index == 0 ? "" : "mfv.topic." + key), "icon": .string(index == 0 ? "all" : ""),
            "iw": .double(24), "ih": .double(24), "ix": .double(28), "t": .string("Topic " + key), "tw": .double(50), "th": .double(16), "tx": .double(15),
            "badge": .string(badge), "bw": .double(badge.isEmpty ? 0 : 20), "bh": .double(badge.isEmpty ? 0 : 16), "bx": .double(44), "selected": .bool(selected),
            "label": .string("Topic " + key), "value": .string(""),
        ]))
    }

    private func monoforumValue(showToggle: Bool, rows: [Value], movable: [Int] = [0, 0]) -> Value {
        .record(LoomRecord([
            "w": .double(80), "h": .double(400), "toggle": .string("toggle"), "toggleW": .double(24), "toggleH": .double(24), "showToggle": .bool(showToggle),
            "rows": .list(rows), "movable": .list(movable.map { .int($0) }), "fade": .double(1 - 16.0 / 400.0),
        ]))
    }

    func testMonoforumColumnRowsSelectionAndToggle() throws {
        let behaviors = [
            "MonoforumVerticalView: an 80 pt column on a radius 20 LiquidGlassView (tint alpha 0.4), its content clipped to radius 20 and faded out over the last 16 pt",
            "The 40 pt toggle sits on top (hidden for bots that display the forum as a sidebar) and the table starts below it",
            "Rows are 14 + 30 + title height tall: the icon 3 pt from the top, the two-line middle-truncated title 4 pt above the bottom, the badge at the icon's top-trailing corner; a 20 pt spacer ends the list",
            "The selected row carries the 3 pt accent bar at x 2, 5 pt below the row top and 5 pt shorter, sliding to the new row in 0.2 s easeOut",
            "A click selects the row, a right click asks for the row's context menu, pinned rows reorder after a hold",
        ]
        let runtime = LoomRuntime(document: try compile("chat.screen.monoforum"), trust: .app)
        let rows = [monoforumRow("all", index: 0, h: 60, selected: false), monoforumRow("7", index: 1, h: 60, selected: true, badge: "badge"), monoforumRow("9", index: 2, h: 76, selected: false)]
        XCTAssertTrue(runtime.handle("update", [monoforumValue(showToggle: true, rows: rows, movable: [1, 2])]))
        var result = laid(runtime, width: 80, height: 400)
        let column = try XCTUnwrap(result["mfv.root"], behaviors[0])
        XCTAssertEqual(column.frame, CGRect(x: 0, y: 0, width: 80, height: 400), behaviors[0])
        XCTAssertEqual(field(column.element.style.backdrop, "radius")?.asDouble, 20, behaviors[0])
        XCTAssertEqual(field(column.element.style.backdrop, "tintAlpha")?.asDouble, 0.4, behaviors[0])
        XCTAssertEqual(result["mfv.toggle"]?.frame, CGRect(x: 0, y: 0, width: 80, height: 40), behaviors[1])
        XCTAssertEqual(result["mfv.list"]?.frame, CGRect(x: 0, y: 40, width: 80, height: 360), behaviors[1])
        let first = try XCTUnwrap(result["mfv.all"], behaviors[2])
        let second = try XCTUnwrap(result["mfv.7"], behaviors[2])
        let third = try XCTUnwrap(result["mfv.9"], behaviors[2])
        XCTAssertEqual(first.frame.height, 60, behaviors[2])
        XCTAssertEqual(second.frame.minY - first.frame.minY, 60, accuracy: 0.0001, behaviors[2])
        XCTAssertEqual(third.frame.minY - second.frame.minY, 60, accuracy: 0.0001, behaviors[2])
        XCTAssertNotNil(second.element.style.onTap, behaviors[4])
        var bars: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .rect, $0.frame.width == 3 { bars.append($0) } }
        XCTAssertEqual(bars.count, 1, behaviors[3])
        XCTAssertEqual(bars.first?.frame.height, 55, behaviors[3])
        var media: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .media { media.append($0.style.image) } }
        XCTAssertEqual(media, ["mfv.topic.7", "mfv.topic.9"], behaviors[2])
        var texts: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        XCTAssertEqual(texts, ["Topic all", "Topic 7", "Topic 9"], behaviors[2])

        XCTAssertTrue(runtime.handle("update", [monoforumValue(showToggle: false, rows: rows)]))
        result = laid(runtime, width: 80, height: 400)
        XCTAssertNil(result["mfv.toggle"], behaviors[1])
        XCTAssertEqual(result["mfv.list"]?.frame, CGRect(x: 0, y: 0, width: 80, height: 400), behaviors[1])
    }

    func testMonoforumColumnActionsAndThemeTokens() throws {
        var calls: [String] = []
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("chatMonoforum.toggle") { _, _ in calls.append("toggle") }
        libraries.implementAction("chatMonoforum.select") { args, _ in calls.append("select:\(args[0].text)") }
        libraries.implementAction("chatMonoforum.menu") { args, _ in calls.append("menu:\(args[0].text)") }
        libraries.implementAction("chatMonoforum.move") { args, _ in calls.append("move:\(args[0].text)->\(args[1].text)") }

        let runtime = LoomRuntime(document: try compile("chat.screen.monoforum"), libraries: libraries, trust: .app)
        let rows = [
            monoforumRow("all", index: 0, h: 60, selected: false),
            monoforumRow("7", index: 1, h: 60, selected: true, badge: "badge"),
            monoforumRow("8", index: 2, h: 60, selected: false),
            monoforumRow("9", index: 3, h: 76, selected: false),
        ]
        XCTAssertTrue(runtime.handle("update", [monoforumValue(showToggle: true, rows: rows, movable: [1, 3])]))
        let result = laid(runtime, width: 80, height: 400)

        var lists = 0
        var movableLoop: Element?
        var textColors: [(String, ColorRef?)] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .list { lists += 1 }
            if element.kind == .forEach, element.style.onMove != nil { movableLoop = element }
            if element.kind == .text { textColors.append((element.style.text, element.style.foreground)) }
        }
        XCTAssertEqual(lists, 1)
        XCTAssertEqual(textColors.map(\.0), ["Topic all", "Topic 7", "Topic 8", "Topic 9"])
        XCTAssertEqual(textColors.map(\.1), [.token("text"), .token("accent"), .token("text"), .token("text")])

        let toggle = try XCTUnwrap(result["mfv.toggle"]?.element)
        let row7 = try XCTUnwrap(result["mfv.7"]?.element)
        let row9 = try XCTUnwrap(result["mfv.9"]?.element)
        let pinned = try XCTUnwrap(movableLoop)

        runtime.perform(action: try XCTUnwrap(toggle.style.onTap), on: toggle)
        runtime.perform(action: try XCTUnwrap(row7.style.onTap), on: row7)
        runtime.perform(action: try XCTUnwrap(row9.style.onMenu), on: row9)
        runtime.perform(action: try XCTUnwrap(pinned.style.onMove), on: pinned, arguments: [.int(0), .int(1)])
        _ = runtime.flush()

        XCTAssertEqual(calls, ["toggle", "select:1", "menu:3", "move:1->2"])
    }
}

