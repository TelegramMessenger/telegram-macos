import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class RobustnessTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) }
    }

    func testDeepNestingIsAnErrorNotACrash() {
        let depth = 100_000
        let cases = [
            "state x = \(String(repeating: "(", count: depth))1\(String(repeating: ")", count: depth))\nText(\"\")",
            "state x = \(String(repeating: "[", count: depth))\(String(repeating: "]", count: depth))\nText(\"\")",
            String(repeating: "VStack { ", count: depth) + String(repeating: "}", count: depth),
            "state x = 1\nButton(\"a\") { " + String(repeating: "if true { ", count: depth) + String(repeating: "}", count: depth) + " }",
            "state x = " + String(repeating: "-", count: depth) + "1\nText(\"\")",
            "state x = " + String(repeating: "!", count: depth) + "true\nText(\"\")",
        ]
        for source in cases {
            XCTAssertThrowsError(try LoomCompiler.compile(source))
        }
    }

    func testMutatedBinariesNeverCrashTheDecoder() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("../SettingsUI/Sources/SettingsUI/Loom/settings.archive.loom").standardized, encoding: .utf8)
        let valid = [UInt8](try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        var rng = Rng(state: 0x9E3779B97F4A7C15)
        var decoded = 0
        for _ in 0..<20_000 {
            var bytes = valid
            for _ in 0..<(1 + rng.below(6)) {
                switch rng.below(4) {
                case 0: bytes[rng.below(bytes.count)] = UInt8(rng.below(256))
                case 1: bytes[rng.below(bytes.count)] ^= UInt8(1 << rng.below(8))
                case 2: if bytes.count > 8 { bytes.removeSubrange((1 + rng.below(bytes.count - 1))..<bytes.count) }
                default: bytes.insert(UInt8(rng.below(256)), at: rng.below(bytes.count))
                }
            }
            if let doc = try? Document(data: Data(bytes)) {
                decoded += 1
                let runtime = LoomRuntime(document: doc)
                _ = runtime.root
            }
        }
        XCTAssertGreaterThan(decoded, 0)
    }

    func testRandomExpressionLanguageNeverCrashesOrHangs() {
        let pieces = ["VStack {", "}", "Text(", ")", "let", "var", "func", "f", "g", "(", ")", "x", "i", "n", "=", "=>", "{", "}", "[", "]", ",", "+", "*", "-", "?", ":", "==", "<", "1", "2", "\"s\"", "f(", "g(", "x)", "n - 1)", "map(", "filter(", "sum(", "sortBy(", "any(", "all(", "reduce(", "count(", "range(", "100000)", "for", "in", "key", "onTap {", "emit(\"h\")", "on h() {", "items", "items[i] =", "state items = [1, 2, 3]\n", "state n = 3\n", "func f(n) = f(n + 1) + f(n + 2)\n", "func g(x) = g(x + x)\n", "\n", " "]
        var rng = Rng(state: 0xA0761D6478BD642F)
        let start = Date()
        for _ in 0..<6_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(40)) { source += pieces[rng.below(pieces.count)] + " " }
            guard let doc = try? LoomCompiler.compile(source) else { continue }
            let runtime = LoomRuntime(document: doc)
            _ = runtime.root
            if let back = try? Document(data: doc.encoded()) { XCTAssertEqual(back, doc) }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 60)
    }

    func testMutatedExpressionLanguageBinariesNeverCrash() throws {
        let source = """
        state items = [["id": 1, "n": 4], ["id": 2, "n": 9]]
        state total = 0
        func sq(x) = x * x
        func fact(n) = n <= 1 ? 1 : n * fact(n - 1)
        VStack {
            let s = sq(total) + fact(4)
            for it, i in items key it.id {
                let d = it.n * 2
                Text("\\(d) \\(s)").onTap { var t = d; t += i; total = t; let u = t * 2; emit("h", u) }
            }
        }
        on h(v) { var w = v; if w > 3 { w = w - 1 }; total = w }
        """
        let valid = [UInt8](try LoomCompiler.compile(source).encoded())
        var rng = Rng(state: 0x8BB84B93962EACC9)
        var decoded = 0
        for _ in 0..<10_000 {
            var bytes = valid
            for _ in 0..<(1 + rng.below(6)) {
                switch rng.below(4) {
                case 0: bytes[rng.below(bytes.count)] = UInt8(rng.below(256))
                case 1: bytes[rng.below(bytes.count)] ^= UInt8(1 << rng.below(8))
                case 2: if bytes.count > 8 { bytes.removeSubrange((1 + rng.below(bytes.count - 1))..<bytes.count) }
                default: bytes.insert(UInt8(rng.below(256)), at: rng.below(bytes.count))
                }
            }
            if let doc = try? Document(data: Data(bytes)) {
                decoded += 1
                let runtime = LoomRuntime(document: doc)
                _ = runtime.root
                for a in doc.actions.indices { runtime.perform(action: Int32(a), on: nil, arguments: [1, 2, 3]) }
                _ = runtime.flush()
            }
        }
        XCTAssertGreaterThan(decoded, 0)
    }

    func testRandomBoxModelSourcesNeverCrash() {
        let views = ["Text(\"ab cd\")", "Rect()", "Spacer()", "Divider()", "Image(\"x\")"]
        let modifiers = [".margin(4)", ".margin(h: -3, v: 1e9)", ".margin(top: 2, leading: 1)", ".lineHeight(1.4)", ".lineHeight(0)", ".lineHeight(points: 99999)", ".lineHeight(-2)",
                         ".frame(width: 50%)", ".frame(height: 120%)", ".frame(width: 100000%)", ".frame(width: \"%\")", ".frame(width: \"-5%\")", ".cornerRadius(topLeading: 6)", ".cornerRadius(4).cornerRadius(bottomTrailing: -1)",
                         ".border(.blue, leading: 4)", ".border(bottom: 1e12)", ".border(.red, 1, dash: [4, 2])", ".border(.red, 1, dash: [])", ".alignSelf(.trailing)", ".alignSelf(.firstBaseline)", ".padding(3)", ".fillWidth()"]
        let stacks = ["VStack", "HStack(alignment: .firstBaseline)", "HStack", "ZStack", "Wrap", "List", "ViewThatFits"]
        var rng = Rng(state: 0xA0761D6478BD642F)
        func view(_ depth: Int) -> String {
            var v = depth < 3 && rng.below(2) == 0 ? stacks[rng.below(stacks.count)] + " { " + (0..<(1 + rng.below(3))).map { _ in view(depth + 1) }.joined(separator: "; ") + " }" : views[rng.below(views.count)]
            for _ in 0..<rng.below(4) { v += modifiers[rng.below(modifiers.count)] }
            return v
        }
        for _ in 0..<2_000 {
            guard let doc = try? LoomCompiler.compile(view(0)), let decoded = try? Document(data: doc.encoded()) else { continue }
            let rt = LoomRuntime(document: decoded)
            _ = rt.flush()
            LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: CGFloat(rng.below(500)), height: rng.below(2) == 0 ? .infinity : 300))
        }
    }

    func testRandomSvgNeverCrashesTheParser() {
        let pieces = ["<svg", "<svg viewBox=\"0 0 10 10\">", "</svg>", "<g", "</g>", "<path d=\"", "M", "m", "L", "C", "S", "Q", "T", "A", "a", "Z", "H", "v", "1", "-2.5", ".5", "1e3", "0", ",", " ", "\"", "'", "/>", ">", "<", "=", "<rect", "<circle", "<use href=\"#a\"", " id=\"a\"", "<linearGradient", "<radialGradient", "<stop offset=\"", "<clipPath", " clip-path=\"url(#a)\"", " fill=\"url(#a)\"", " stroke=\"", "#f00", "currentColor", " transform=\"", "rotate(", "matrix(", ")", " style=\"fill:", ";", "&amp;", "&#x41;", "&", "<!--", "-->", "<![CDATA[", "]]>", "<!DOCTYPE", "<?", "?>", "\n", " points=\"", " stroke-dasharray=\"", " r=\"", " width=\"", "%", "px", "<script>", "</script>"]
        var rng = Rng(state: 0xA5A5_5A5A_1234_5678)
        var compiled = 0
        for _ in 0..<20_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(60)) { source += pieces[rng.below(pieces.count)] }
            if let (v, _) = try? LoomSVG.compile(source, limits: .untrusted) {
                compiled += 1
                XCTAssertNil(v.content.validate(.untrusted))
                XCTAssertNoThrow(try LoomVector.decode(v.encoded(), limits: .untrusted))
            }
        }
        XCTAssertGreaterThan(compiled, 0)
    }

    func testMutatedVectorBinariesNeverCrashTheDecoder() throws {
        let source = #"""
        Svg("""<svg viewBox="0 0 40 40"><defs><linearGradient id="g" spreadMethod="repeat"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient><clipPath id="c"><circle cx="20" cy="20" r="15"/></clipPath></defs>
        <g clip-path="url(#c)" opacity=".5" transform="rotate(10 20 20)"><rect width="40" height="40" fill="url(#g)" stroke="black" stroke-dasharray="2 1"/></g>
        <path d="M5 5 a10 10 0 1 1 20 0 Q30 30 35 5z" fill="currentColor"/></svg>""")
        """#
        let valid = [UInt8](try LoomCompiler.compile(source).encoded())
        var rng = Rng(state: 0x0F0F_F0F0_DEAD_BEEF)
        var decoded = 0
        for _ in 0..<20_000 {
            var bytes = valid
            for _ in 0..<(1 + rng.below(4)) {
                let at = valid.count / 3 + rng.below(valid.count - valid.count / 3)
                switch rng.below(3) {
                case 0: bytes[min(at, bytes.count - 1)] = UInt8(rng.below(256))
                case 1: bytes[min(at, bytes.count - 1)] ^= UInt8(1 << rng.below(8))
                default: bytes.insert(UInt8(rng.below(256)), at: min(at, bytes.count))
                }
            }
            if let doc = try? Document(data: Data(bytes)) {
                decoded += 1
                let runtime = LoomRuntime(document: doc)
                _ = runtime.root
                for a in doc.actions.indices { runtime.perform(action: Int32(a), on: nil, arguments: [1, 2, 3]) }
                _ = runtime.flush()

                for v in doc.vectors { XCTAssertNil(v.content.validate(.app)) }
                _ = LoomRuntime(document: doc).root
            }
        }
        XCTAssertGreaterThan(decoded, 0)
    }

    func testRandomSourceNeverCrashesTheCompiler() {
        LoomCompletionIndex.beginSession()
        defer { LoomCompletionIndex.endSession() }
        let pieces = ["VStack", "HStack", "Text", "Button", "Toggle", "List", "for", "in", "if", "else", "state", "component", "x", "y", "=", "{", "}", "(", ")", "[", "]", ",", ":", ".", "$", "\"s\"", "\"\\(x)\"", "1", "2.5", "+", "-", "*", "/", "%", "&&", "||", "!", "?", "??", "==", "padding", "color", "emit", "content", "key", "\n", " "]
        var rng = Rng(state: 0xD1B54A32D192ED03)
        for _ in 0..<20_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(40)) { source += pieces[rng.below(pieces.count)] + " " }
            _ = try? LoomCompiler.compile(source, prelude: rng.below(4) == 0 ? LoomPrelude.telegram : nil)
            _ = LoomSyntax.tokens(source)
            _ = LoomFormatter.format(source)
            _ = LoomCompletion.complete(source, cursor: rng.below(source.utf16.count + 1), data: LoomCompletionData(prelude: LoomPrelude.telegram))
        }
    }

    func testTimelineSyntaxNeverCrashes() {
        for bad in ["Rect().keyframes(x: [0, 1], curve: cubicBezier())", "Rect().keyframes(x: [0, 1], curve: cubicBezier(1, 2, 3, 4, 5))", "Text(\"\\(cubicBezier(1, 2, 3))\")"] {
            XCTAssertThrowsError(try LoomCompiler.compile(bad), bad)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("Rect().keyframes(width: [0, 1], background: [\"#f00\", 3, nil], curves: [cubicBezier(9, -99, -9, 99), \"nope\", 4], curve: \"cubic-bezier(a, b)\", duration: 1)"))
        let pieces: [Value] = [.null, .bool(true), .int(-1), .double(.nan), .double(.infinity), .double(1e300), .string("cubicBezier(1,2,3,4)"), .string("cubic-bezier(,,,)"), .string("#ff0000"), .string(""), .list([]), .list([.double(.nan), 1, 2, 3]), .list([0.1, 0.2, 0.3, 0.4]), .list([.string("a"), .string("b")])]
        let keys = ["width", "height", "scaleX", "scaleY", "background", "foreground", "color", "curve", "curves", "times", "duration", "repeat", "x", "opacity"]
        var rng = Rng(state: 0x9E3779B97F4A7C15)
        for _ in 0..<5_000 {
            var r: [String: Value] = [:]
            for _ in 0..<(1 + rng.below(6)) {
                let v = rng.below(3) == 0 ? Value.list((0..<rng.below(70)).map { _ in pieces[rng.below(pieces.count)] }) : pieces[rng.below(pieces.count)]
                r[keys[rng.below(keys.count)]] = v
            }
            if let k = LoomKeyframes.parse(.record(r)) {
                XCTAssertGreaterThan(k.trackCount, 0)
                XCTAssertTrue(k.duration.isFinite)
                if case let .bezier(a, b, c, d) = k.timing { XCTAssertTrue([a, b, c, d].allSatisfy { $0.isFinite }) }
            }
            _ = LoomCurve.parse(pieces[rng.below(pieces.count)])
            _ = LoomTiming.parse(pieces[rng.below(pieces.count)])
        }
    }

    func testRandomColourSyntaxNeverCrashes() {
        let pieces = ["Text(\"a\")", "Rect()", ".color", ".background", ".fill", ".border", "color", "hsl", "(", ")", ",", ":", ".accent", ".muted", "\"#fff\"", "\"#12345678\"", "\"a|b\"", "\"x@0.5\"", "\"|\"", "\"@\"", "opacity", "light", "dark", "alpha", "0.5", "-3", "1e308", "360", "\n"]
        var rng = Rng(state: 0x9E3779B97F4A7C15)
        for _ in 0..<5_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(20)) { source += pieces[rng.below(pieces.count)] + " " }
            _ = try? LoomCompiler.compile(source)
            var s = ""
            for _ in 0..<rng.below(80) { s.append(["a", "#", "f", "0", "@", "|", ".", "5", "e", "-", "9"][rng.below(11)]) }
            if let c = ColorRef(.string(s)) { XCTAssertNotNil(ColorRef(.string(c.string)), s) }
            _ = VM.call(.color, [.string(s), .double(Double(rng.below(3)) - 0.5)], nil)
            _ = VM.call(.hsl, [.double(Double(rng.next() % 1000) - 500), .string(s), .int(rng.below(200))], nil)
        }
    }

    func testRandomSpansAndRichMarkdownNeverCrash() {
        let pieces = ["Text", "{", "}", "Span", "(", ")", "\"a\"", "\"`b`\"", ".bold", ".italic", ".code", ".link", ".color", ".background", ".font", "size:", "weight:", "opacity:", ".red", ";", ",", "\n", "for", "if", "x"]
        let marks = ["`", "*", "**", "~~", "[", "]", "(", ")", "\\", "a", " ", "é", "\u{1F600}"]
        var rng = Rng(state: 0xA0761D6478BD642F)
        for _ in 0..<4_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(24)) { source += pieces[rng.below(pieces.count)] + " " }
            _ = try? LoomCompiler.compile(source)
            var text = ""
            for _ in 0..<rng.below(40) { text += marks[rng.below(marks.count)] }
            let rich = LoomRichMarkdown.parse(text)
            let length = (rich.string as NSString).length
            for r in rich.runs { XCTAssertLessThanOrEqual(r.location + r.length, length, text) }
            let spans: Value = .list((0..<rng.below(6)).map { _ in rng.below(3) == 0 ? .string(text) : .record(["text": .string(text), "weight": rng.below(2) == 0 ? .int(3) : .null, "size": .double(.nan), "color": .string(text), "link": .list([])]) })
            let parsed = LoomSpans.parse(spans)
            XCTAssertEqual(parsed.string, LoomSpans.plainText(spans))
        }
    }
    func testRandomTruncationSyntaxNeverCrashes() {
        let pieces = ["Text(\"abc\")", ".lineBreak", ".truncation", "(", ")", ".middle", ".head", ".tail", "\"middle\"", "1", "nil", "true", ".lineLimit", ",", "x"]
        var rng = Rng(state: 0x9E3779B97F4A7C15)
        for _ in 0..<2_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(10)) { source += pieces[rng.below(pieces.count)] }
            _ = try? LoomCompiler.compile(source)
        }
        for v: Value in [.string("middle"), .string("head"), .string("start"), .string("tail"), .int(3), .null, .list([])] {
            var style = Style()
            style.apply(.truncation, v)
            XCTAssertLessThanOrEqual(style.truncation, 2)
        }
    }

    func testRandomScene3DSyntaxNeverCrashes() {
        let pieces = ["Scene3D", "(", ")", "{", "}", "camera:", ".perspective(fov: 50)", ".ortho(size: 9)", ".follow(\"a\", offset: [0, 5, 5])", ".fisheye", "background:", "fog:", "[1, 2]", "[1, 2, 3]", "\"#fff\"", "Mesh", "(.box)", "(.cone)", "Light", "(.point", "intensity:", "Terrain", "(size: [1, 2], height: .flat(0))", "height:", ".noise(seed:", ".grid([[0]])", "style: .blocks", "step:", "colors:", "Voxels", "(\"m\")", "(palette: [\"a\": \"#f00\"], size: [1, 1, 1], data: \"a\")", "Group", ".position", ".rotation", ".scale(2)", ".size", ".material(.pbr(\"#fff\", roughness: 2))", ".move", "wrap:", ".tag(\"t\")", ".id(\"a\")", ".animation(0.2)", ",", "nil", "-1e40", "voxels m(palette: [\"a\": \"#0f0\"], size: [2, 1, 1], data: \"a.\")\n", "for i in range(3) key i ", "if true ", "Panel3D", "(.texture", "(.layers)", "width:", "depth:", ".back", "Text(\"x\")", ".frame(width: 100)"]
        var rng = Rng(state: 0x3D3D_2026_1121_0047)
        for _ in 0..<4_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(18)) { source += pieces[rng.below(pieces.count)] }
            _ = try? LoomCompiler.compile(source)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("Scene3D(camera: .follow(\"a\", offset: [0, 5, 5])) { Mesh(.box).position([0, 1, 0]).id(\"a\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 1, size: 2)) { }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Mesh(.box).position(x: 1)"))
        XCTAssertNoThrow(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 8)) { Panel3D(.texture, width: 2, depth: .front) { Text(\"a\").padding(8) }.position([0, 1, 0]).rotation([0, 30, 0]).id(\"p\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 8)) { Panel3D(.hologram) { Text(\"a\") } }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 8)) { Panel3D(depth: .middle) { Text(\"a\") } }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 8)) { Panel3D(width: 2) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Panel3D { Text(\"a\") }"), "Panel3D lives inside Scene3D")
        for v: Value in [.null, .int(3), .string("x"), .list([.int(1)]), .record(LoomRecord(["kind": .int(4)]))] {
            var style = Style()
            style.apply(.scene3d, v)
            style.apply(.node3d, v)
            style.apply(.panel3d, v)
            XCTAssertEqual(style.scene3d, v)
            XCTAssertEqual(style.node3d, v)
            XCTAssertEqual(style.panel3d, v)
        }
    }

    func testRandomPhysicsSyntaxNeverCrashes() {
        let pieces = ["Physics", "(", ")", "{", "}", "gravity:", "bounds:", "scale:", "[0, 900]", "true", "-1", "1e9", "Rect()", ".frame(width: 20, height: 20)", ".body", ".dynamic", ".static", ".kinematic", ".box", ".circle", ".capsule", ".rounded", ".bogus", "shape:", "restitution:", "density:", "drag:", "sensor:", "spin:", "velocity:", ",", "\"x\"", ".id(\"a\")", "nil"]
        var rng = Rng(state: 0x51ED_2701_0BAD_F00D)
        for _ in 0..<3_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(14)) { source += pieces[rng.below(pieces.count)] }
            _ = try? LoomCompiler.compile(source)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("Physics(gravity: [0, 900]) { Rect().frame(width: 20, height: 20).body(.dynamic, shape: .circle, restitution: 0.5).id(\"a\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.floating) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(shape: .star) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics(wind: 3) { }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.dynamic, wings: 2) }"))
        let jointPieces = ["Physics", "{", "}", "(", ")", "Rect()", ".body(.dynamic)", ".joint", "to:", "kind:", ".spring", ".rope", ".revolute", ".wheel", ".weld", ".elastic", "links:", "at:", "anchor:", "[1, 2]", "\"a\"", "1e40", "-3", ",", "nil", "hertz:", "motor:", ".id(\"a\")", "{ }"]
        for _ in 0..<3_000 {
            var source = ""
            for _ in 0..<(1 + rng.below(16)) { source += jointPieces[rng.below(jointPieces.count)] }
            _ = try? LoomCompiler.compile(source)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("Physics { Rect().body(.dynamic).joint(to: \"a\", kind: .rope, links: 8).joint(kind: .spring).id(\"b\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.dynamic).joint(kind: .glue) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.dynamic).joint(to: \"a\", stretch: 2) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.dynamic).joint { } }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.dynamic)" + String(repeating: ".joint()", count: 17) + " }"), "at most 16 joints per element")
        for v: Value in [.null, .int(3), .string("x"), .list([.int(1)]), .record(LoomRecord(["type": .int(4), "shape": .list([])]))] {
            var style = Style()
            style.apply(.body, v)
            style.apply(.physics, v)
            style.apply(.joint, v)
            XCTAssertEqual(style.body, v)
            XCTAssertEqual(style.joint, v)
        }
    }

    func testRandomSearchFieldSyntaxNeverCrashes() {
        let pieces = ["SearchField", "(", ")", "\"Find\"", "text:", "$q", "q", ",", "1", "nil", ".id(\"s\")", ".onChange { q = newValue }", "{", "}", ".frame(height: 30)", "placeholder:", "[]"]
        var rng = Rng(state: 0x5EA2_C4F1_E1D0_0050)
        for _ in 0..<2_000 {
            var source = "state q = \"\"\n"
            for _ in 0..<(1 + rng.below(10)) { source += pieces[rng.below(pieces.count)] }
            _ = try? LoomCompiler.compile(source)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("state q = \"\"\nSearchField(\"Find\", text: $q).id(\"s\").onChange { q = newValue }"))
        XCTAssertThrowsError(try LoomCompiler.compile("state q = \"\"\nSearchField(\"Find\", text: $q, wings: 2)"))
    }

    func testRandomFireTimerSyntaxNeverCrashes() {
        let pieces = ["FireTimer", "(", ")", "deadline:", "timeout:", "colors:", "disc:", "lineWidth:", "d", "600", "-1", "1e308", ",", "[\"red.darker\", \"accent.lighter\"]", "[]", "nil", "\"x\"", ".id(\"t\")", ".frame(width: 50, height: 50)", "{", "}"]
        var rng = Rng(state: 0xF1E7_1AE7_0053_0053)
        for _ in 0..<2_000 {
            var source = "state d = 0\n"
            for _ in 0..<(1 + rng.below(10)) { source += pieces[rng.below(pieces.count)] }
            _ = try? LoomCompiler.compile(source)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("state d = 0\nFireTimer(deadline: d, timeout: 600, colors: [\"green.darker\", \"red\"], disc: 36).lineWidth(2)"))
        XCTAssertThrowsError(try LoomCompiler.compile("FireTimer(5)"))
    }

    func testRandomTimePickerSyntaxNeverCrashes() {
        let pieces = ["TimePicker", "(", ")", "time:", "t", "[\"hours\": 25, \"minutes\": -1, \"seconds\": nil]", "[:]", "[]", "nil", "\"x\"", "1e308", ",", ".id(\"t\")", ".glass(radius: 16)", ".frame(width: 120, height: 30)", ".onChange { t = newValue }", "{", "}"]
        var rng = Rng(state: 0x7130_D1CC_E036_0036)
        for _ in 0..<2_000 {
            var source = "state t = nil\n"
            for _ in 0..<(1 + rng.below(10)) { source += pieces[rng.below(pieces.count)] }
            _ = try? LoomCompiler.compile(source)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("state t = [\"hours\": 9, \"minutes\": 5, \"seconds\": nil]\nTimePicker(time: t).frame(width: 120, height: 30).glass(radius: 16).onChange { t = newValue }"))
        XCTAssertThrowsError(try LoomCompiler.compile("TimePicker(5)"))
    }
}
