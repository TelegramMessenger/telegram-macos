import Foundation
#if !LOOM_PORTABLE
import LoomTools
@testable import LoomUI
#endif
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class FixedMeasurer: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let w = CGFloat(element.style.text.count * 7)
        if maxWidth.isFinite, w > maxWidth, maxWidth > 0 {
            let lines = (w / maxWidth).rounded(.up)
            return CGSize(width: maxWidth, height: 16 * lines)
        }
        return CGSize(width: w, height: 16)
    }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    var rightToLeft = false
    #if LOOM_PORTABLE
    private lazy var engine = LoomHostLayout(measurer: FixedMeasurer())
    var measureCount: Int { engine.measureCount }
    func layout(_ runtime: LoomRuntime, in size: CGSize) {
        engine.rightToLeft = rightToLeft
        engine.placePage(runtime, in: size, realizedRowsOnly: true)
    }
    func offsets(_ list: Element) throws -> [CGFloat] { list.rowOffsets }
    #else
    private let text: TextSystem?
    private var session: LoomRustSession?, places: [LoomRustPlace] = []
    private(set) var measureCount = 0
    init(text: TextSystem? = nil) { self.text = text }

    func layout(_ runtime: LoomRuntime, in size: CGSize) {
        var surface: [Value] = [.double(size.width), .double(size.height.isFinite ? size.height : 0), .int(0), .int(1), .int(2), .int(rightToLeft ? 2 : 0), .null, .int(0)]
        if let page = session?.handle {
            let events = runtime.slots.enumerated().map { Value.list([.int(0), .int($0.offset), $0.element]) }
            XCTAssertTrue(page.advance(surface, events, places.compactMap { $0.request(deferred: false) }))
        } else { session = LoomRustSession(runtime, text: text ?? self, settings: .list(surface)) }
        guard let page = session?.handle else { return }
        if !size.height.isFinite {
            guard var measured = page.observe([.string("measure"), .double(size.width), .int(-1)]), let fit = measured.size() else { return }
            surface[1] = .double(fit.height)
            XCTAssertTrue(page.advance(surface, []))
        }
        guard var frames = page.observe([.string("openingFrames")]) else { return }
        if runtime.lazyForEaches.isEmpty { _ = LoomRustPage.adoptFrame(runtime.root, &frames) }
        places = (page.motion?.scrolls ?? []).compactMap { scroll in
            var node: Element?
            runtime.root.forEachDescendant { if $0.node == scroll.node { node = $0 } }
            guard let element = runtime.root.node == scroll.node ? runtime.root : node else { return nil }
            _ = element.adoptRustScroll(content: scroll.content, size: scroll.size, offset: scroll.offset)
            if element.kind == .hscroll, var slide = page.observe([.string("slidePosition"), .int(scroll.instance)]) { element.revealAnimationFrom = slide.double() ?? .nan }
            return LoomRustPlace(element, scroll, lists: runtime.lazyForEaches)
        }
    }

    func offsets(_ list: Element) throws -> [CGFloat] {
        let scroll = try XCTUnwrap(places.first { $0.rows === list })
        var rows = try XCTUnwrap(session?.handle?.observe([.string("pinRows"), .int(scroll.instance)]))
        _ = try XCTUnwrap(rows.double())
        XCTAssertEqual(rows.count(), list.rowCount)
        return try (0..<list.rowCount).map { _ in try XCTUnwrap(rows.size()).width }
    }
    #endif
}

#if !LOOM_PORTABLE
extension FixedMeasurer: LoomRustMeasurer {
    func measurement(_ kind: UInt32, _ request: LoomRustReader, keeping kept: LoomRustSpans?) -> [UInt8]? {
        var reader = request
        if kind == 1 { return reader.hostedLeaf().map { LoomRustPacket.size(imageSize($0)) } }
        guard kind == 0, let width = reader.double(), reader.integer(8) != nil, let leaf = reader.hostedLeaf() else { return nil }
        measureCount += 1
        return LoomRustPacket.size(measureText(leaf, maxWidth: width))
    }
}
#endif

class TelegramLoomTestCase: XCTestCase {
    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
}

private func texts(_ element: Element) -> [String] {
    let own = element.kind == .text ? [element.style.text] : []
    return own + element.children.flatMap(texts)
}

final class LoomTests: TelegramLoomTestCase {
    let sample = """
    title "Sample"
    state count = 0
    state name = "World"
    state items = [["id": 1, "title": "One"], ["id": 2, "title": "Two"]]
    state on = false

    component Row(title, badge = "") {
        HStack(spacing: 4) {
            Text(title).font(.body)
            Spacer()
            if badge != "" { Text(badge).color(.secondary) }
        }.padding(8)
    }

    VStack(spacing: 10, alignment: .leading) {
        Text("Hello \\(name)! \\(count)").font(.title)
        Button("Add") { count += 1 }
        if count > 2 { Text("Many") } else { Text("Few") }
        for item, i in items key item.id {
            Row(title: item.title, badge: "#\\(i)")
        }
        Toggle(isOn: $on)
        TextField("Name", text: $name)
    }.padding(16)
    """

    func compile() throws -> Document { try LoomCompiler.compile(sample) }

    func testCompileAndRoundTrip() throws {
        let doc = try compile()
        XCTAssertEqual(doc.title, "Sample")
        XCTAssertEqual(doc.state.count, 4)
        let data = doc.encoded()
        let back = try Document(data: data)
        XCTAssertEqual(back, doc)
        XCTAssertLessThan(data.count, 900)
    }

    func testReactiveUpdatesTouchOnlyDependents() throws {
        let rt = LoomRuntime(document: try compile())
        _ = rt.flush()
        rt.root.dirty = []
        rt.root.forEachDescendant { $0.dirty = [] }
        let before = rt.stats.evaluations
        rt.set("count", .int(1))
        let r = rt.flush()
        let evals = rt.stats.evaluations - before
        XCTAssertLessThanOrEqual(evals, 3, "only the greeting and the condition depend on count")
        XCTAssertEqual(r.changed.count, 1)
        XCTAssertTrue(r.removed.isEmpty)
        rt.set("count", .int(3))
        let r2 = rt.flush()
        XCTAssertEqual(r2.removed.count, 1)
        XCTAssertTrue(r2.needsLayout)
    }

    func testActionsAndKeyedReconcile() throws {
        let rt = LoomRuntime(document: try compile())
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["Hello World! 0", "Add", "Few", "One", "#0", "Two", "#1"])
        var rows: [Element] = []
        rt.root.forEachDescendant { if $0.kind == .group && $0.parent?.kind == .forEach { rows.append($0) } }
        XCTAssertEqual(rows.count, 2)
        let two = rows[1]
        rt.set("items", .list([["id": 2, "title": "Two"], ["id": 3, "title": "Three"]]))
        let r = rt.flush()
        XCTAssertEqual(texts(rt.root), ["Hello World! 0", "Add", "Few", "Two", "#0", "Three", "#1"])
        var after: [Element] = []
        rt.root.forEachDescendant { if $0.kind == .group && $0.parent?.kind == .forEach { after.append($0) } }
        XCTAssertTrue(after[0] === two, "row with id 2 is reused")
        XCTAssertEqual(r.removed.count, 1)

        var button: Element?
        rt.root.forEachDescendant { if $0.kind == .button { button = $0 } }
        rt.perform(action: button!.style.onTap!, on: button)
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "count"), .int(1))
    }

    func testLayout() throws {
        let rt = LoomRuntime(document: try compile())
        _ = rt.flush()
        let engine = FixedMeasurer()
        engine.layout(rt, in: CGSize(width: 300, height: 600))
        XCTAssertEqual(rt.root.frame.width, 300)
        var rowsFrames: [CGRect] = []
        rt.root.forEachDescendant { if $0.kind == .hstack { rowsFrames.append($0.frame) } }
        XCTAssertEqual(rowsFrames.count, 2)
        XCTAssertGreaterThan(rowsFrames[1].minY, rowsFrames[0].maxY)
        let measures = engine.measureCount
        rt.set("name", .string("Loom"))
        let r = rt.flush()
        XCTAssertTrue(r.needsLayout)
        engine.layout(rt, in: CGSize(width: 300, height: 600))
        XCTAssertLessThan(engine.measureCount - measures, 12, "relayout only measures the changed path")
    }

    func testSpacerPushesTrailing() throws {
        let doc = try LoomCompiler.compile("HStack { Text(\"ab\"); Spacer(); Text(\"cd\") }")
        let rt = LoomRuntime(document: doc)
        let engine = FixedMeasurer()
        engine.layout(rt, in: CGSize(width: 200, height: 40))
        let t = rt.root.layoutChildren
        XCTAssertEqual(t[2].frame.maxX, 200)
        XCTAssertEqual(t[0].frame.minX, 0)
    }

    func testCompileErrors() {
        XCTAssertThrowsError(try LoomCompiler.compile("VStack { Foo() }"))
        XCTAssertThrowsError(try LoomCompiler.compile("VStack { Text(missing) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Button(\"x\") { nope = 1 }"))
        XCTAssertThrowsError(try LoomCompiler.compile("VStack {"))
    }

    func testExpressions() throws {
        let doc = try LoomCompiler.compile("""
        state n = 5
        state list = [3, 1, 2]
        Text("\\(n * 2 + 1) \\(n > 3 ? "big" : "small") \\(plural(n, "# file", "# files")) \\(sort(list)) \\(fixed(1 / 3.0, 2)) \\(list.count) \\(nil ?? "d") \\(compact(12345))")
        """)
        let rt = LoomRuntime(document: doc)
        XCTAssertEqual(rt.root.style.text, "11 big 5 files [1, 2, 3] 0.33 3 d 12.3K")
    }

    func testLocalizedFormatSpecifiers() throws {
        let doc = try LoomCompiler.compile("""
        Text(l10n("%2$@ — last used %1$@", "today", "1 TON"))
        """)
        XCTAssertEqual(LoomRuntime(document: doc).root.style.text, "1 TON — last used today")
        XCTAssertEqual(VM.fill("%1$@ and %2$d of %1$@", ["a", "3"]), "a and 3 of a")
        XCTAssertEqual(VM.fill("%d of %@", ["3", "all"]), "3 of all")
        XCTAssertEqual(VM.fill("{1}, {0} and %@", ["x", "y"]), "y, x and x")
        XCTAssertEqual(VM.fill("%@ / %@", ["%@", "b"]), "%@ / b")
        XCTAssertEqual(VM.fill("50%% of %@ and 5% left", ["it"]), "50% of it and 5% left")
        XCTAssertEqual(VM.fill("%1$dm %2$@ %3$@ {5} %", ["5", "x"]), "5m x %3$@ {5} %")
        XCTAssertEqual(VM.fill("Ünïcode 👍🏽 %1$@", ["ok"]), "Ünïcode 👍🏽 ok")
    }

    func testDecoderRejectsGarbage() throws {
        let data = try compile().encoded()
        var rng = SystemRandomNumberGenerator()
        for i in 0..<3000 {
            var bytes = [UInt8](data)
            let flips = 1 + Int(rng.next() % 6)
            for _ in 0..<flips { bytes[Int(rng.next() % UInt64(bytes.count))] = UInt8(truncatingIfNeeded: rng.next()) }
            if i % 3 == 0 { bytes = Array(bytes.prefix(Int(rng.next() % UInt64(bytes.count)))) }
            if let doc = try? Document(data: Data(bytes)) {
                let rt = LoomRuntime(document: doc)
                for (s, _) in doc.state.enumerated() { rt.set(slot: s, .int(Int(rng.next() % 5))) }
                _ = rt.flush()
                FixedMeasurer().layout(rt, in: CGSize(width: 320, height: 480))
            }
        }
        XCTAssertThrowsError(try Document(data: Data([1, 2, 3])))
    }

    func testCyclicTreeRejected() throws {
        var doc = try LoomCompiler.compile("VStack { Text(\"a\") }")
        doc.nodes[1].children = [Int32(doc.root)]
        XCTAssertThrowsError(try Document(data: doc.encoded()))
    }

    func testLazyListRealizesOnDemand() throws {
        let doc = try LoomCompiler.compile("""
        state rows = 10000
        state selected = -1
        ScrollView { List { for i in range(rows) { HStack { Text("Row \\(i)"); if selected == i { Text("✓") } }.padding(8) } } }
        """)
        let rt = LoomRuntime(document: doc)
        var fe: Element!
        rt.root.forEachDescendant { if $0.isLazy { fe = $0 } }
        XCTAssertEqual(fe.rowCount, 10000)
        XCTAssertEqual(fe.children.count, 0)
        for i in 0..<20 { rt.realize(fe, row: i) }
        _ = rt.flush()
        let engine = FixedMeasurer()
        engine.layout(rt, in: CGSize(width: 300, height: 600))
        let offsets = try engine.offsets(fe)
        XCTAssertEqual(offsets[19], 19 * 32)
        XCTAssertEqual(offsets[9999], 9999 * 32, "unrealized rows use the measured estimate")
        rt.set("selected", .int(3))
        let r = rt.flush()
        XCTAssertEqual(r.changed.count, 1)
        rt.set("selected", .int(5000))
        XCTAssertEqual(rt.flush().removed.count, 1, "only realized rows react")
        rt.set("rows", .int(10))
        _ = rt.flush()
        XCTAssertEqual(fe.rowCount, 10)
        XCTAssertEqual(fe.children.count, 10)
        rt.unrealize(fe, row: 0)
        XCTAssertEqual(fe.children.count, 9)
    }
}

final class PriorityTests: TelegramLoomTestCase {
    func testHigherPriorityKeepsItsWidth() throws {
        let doc = try LoomCompiler.compile("HStack(spacing: 0) { Text(\"aaaaaaaaaaaaaaaaaaaa\"); Text(\"bbbbbbbbbbbbbbbbbbbb\").priority(1) }")
        let rt = LoomRuntime(document: doc)
        FixedMeasurer().layout(rt, in: CGSize(width: 200, height: 100))
        let c = rt.root.layoutChildren
        XCTAssertEqual(c[1].frame.width, 140)
        XCTAssertEqual(c[0].frame.width, 60)
    }
}

final class PreludeTests: TelegramLoomTestCase {
    func testTelegramPreludeCompilesAScreen() throws {
        let doc = try LoomCompiler.compile("""
        state on = false
        Screen { SectionGap(); Header(text: "H"); Card { SwitchRow(title: "T", on: on, id: "a"); RowSeparator(); LinkRow(title: "L", id: "b", value: "v"); RowSeparator(); ActionRow(title: "A", id: "c") }; Footer(text: "F") }
        """, prelude: LoomPrelude.telegram)
        XCTAssertGreaterThan(doc.nodes.count, 10)
    }
}

final class BundledScreensTests: TelegramLoomTestCase {
    func testTheBuildToolCompilesEveryBundledScreenLikeTheCompiler() throws {
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let libraries = LoomTelegramLibraries.registry()
        var checked = 0
        var strict: [String] = []
        var lost: [String] = []
        let losses = [" dropped", " is inside the frame", " doesn't know the curve ", " is not a string escape"]
        for url in featureLoomFiles() where url.deletingLastPathComponent().lastPathComponent == "Loom" {
            guard !url.lastPathComponent.hasSuffix(".test.loom"), !url.lastPathComponent.hasSuffix(".mock.loom") else { continue }
            let source = try String(contentsOf: url, encoding: .utf8)
            var compiled: Document
            do {
                let file = url.standardizedFileURL.resolvingSymlinksInPath()
                let directory = file.deletingLastPathComponent()
                #if !LOOM_PORTABLE
                let modules = LoomModules.fileResolver(root: directory)
                #else
                let modules = LoomScreenBuild.moduleFiles(root: directory)
                #endif
                compiled = try LoomCompiler.compileForBuild(source, prelude: prelude, libraries: libraries,
                                                    resources: LoomSVG.fileResolver(base: directory), modules: modules, sourceID: file.path, warnings: { warning in
                    let place = "\(warning.file ?? url.lastPathComponent):\(warning.line): \(warning.message)"
                    if warning.strict { strict.append(place) }
                    if losses.contains(where: warning.message.contains) { lost.append(place) }
                })
            } catch let error as CompileError where error.message == "no views" && LoomCompiler.isModuleSource(source) {
                continue
            }
            let shaders = LoomShaderCode.shaders(in: compiled.meta)
            #if os(macOS)
            try LoomShaderBuild.embedLibrary(&compiled, file: url.path)
            #endif
            let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
            if !shaders.isEmpty {
                let bundled = try Document(data: binary, limits: .bundled)
                #if os(macOS)
                let library = try XCTUnwrap(bundled.meta["shaderLibrary"]?.text)
                XCTAssertFalse(try XCTUnwrap(Data(base64Encoded: library)).isEmpty)
                #else
                XCTAssertEqual(LoomShaderCode.shaders(in: bundled.meta), shaders)
                #endif
            }
            XCTAssertEqual(binary, compiled.encoded(), "loom-screens compiles \(url.lastPathComponent) differently from LoomCompiler")
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 2)
        XCTAssertEqual(Set(strict).sorted(), [], "loops over records without an id that move or animate need an explicit key")
        XCTAssertEqual(Set(lost).sorted(), [], "the compiler leaves out a part of what these lines ask for")
    }

    #if !LOOM_PORTABLE
    func testBundledScreenFixtures() throws {
        let packages = featureLoomFile("")
        let root = packages.deletingLastPathComponent()
        let starters = packages.appendingPathComponent("AssistantStudio/Sources/StudioCore/StudioResources/Starters")
        let widget = packages.appendingPathComponent("Loom/Devkit/Templates/widget")
        let ownHosts = [starters, widget].map { $0.path + "/" }
        let tools = LoomDeveloperTools(root: root)
        let report = try tools.test(packages)
        let host = try LoomLibraryManifest.load(widget.appendingPathComponent("host.json"))
        let hosted = try tools.test(starters.appendingPathComponent("empty")).tests
            + LoomDeveloperTools(root: root, libraries: [host]).test(widget).tests
        for result in report.tests.filter({ result in !ownHosts.contains { result.file.hasPrefix($0) } }) + hosted {
            XCTAssertNil(result.error, "\(result.file):\(result.line) \(result.name)")
        }
        XCTAssertGreaterThanOrEqual(report.passed, 3)
    }
    #endif
}

final class EditorSupportTests: TelegramLoomTestCase {
    let data = LoomCompletionData(prelude: LoomPrelude.telegram, colorTokens: ["accent", "secondary", "card"], fontStyles: ["title", "body"], images: ["next", "icon.settingsPrivacy"], localizationKeys: ["Archive.Title", "LogoutOptions.Title"])

    func labels(_ source: String) -> [String] {
        let cursor = (source as NSString).range(of: "|").location
        let clean = (source as NSString).replacingCharacters(in: NSRange(location: cursor, length: 1), with: "")
        return LoomCompletion.complete(clean, cursor: cursor, data: data).items.map { $0.label }
    }

    func testContexts() {
        XCTAssertEqual(labels("Text(\"a\").col|").first, "color")
        XCTAssertEqual(Set(labels("Text(\"a\").color(.|)")), ["accent", "secondary", "card"])
        XCTAssertEqual(labels("Text(\"a\").font(.ti|)").first, "title")
        XCTAssertEqual(labels("Text(l10n(\"Arch|\"))"), ["Archive.Title"])
        XCTAssertEqual(labels("RowIcon(name: \"icon.set|\")"), ["icon.settingsPrivacy"])
        XCTAssertEqual(labels("state on = true\nToggle(isOn: $|)"), ["on"])
        XCTAssertTrue(labels("Swi|").contains("SwitchRow"))
        XCTAssertEqual(labels("// Swi|"), [])
        XCTAssertEqual(labels("Rect().body(.dynamic).joint(to: \"a\", kind: .ro|)").first, "rope")
        XCTAssertEqual(labels("Rect().body(.kin|)").first, "kinematic")
        XCTAssertEqual(labels("Rect().joi|").first, "joint")
        XCTAssertEqual(labels("Scene3D(camera: .ortho(size: 4)) { Mesh(.sph|) }").first, "sphere")
        XCTAssertEqual(labels("Scene3D(camera: .ortho(size: 4)) { Light(.amb|) }").first, "ambient")
        let item = LoomCompletion.complete("SwitchR", cursor: 7, data: data).items.first
        XCTAssertEqual(item?.insert, "SwitchRow(title: , on: , id: , enabled: , controlled: , pending: )")
    }

    func testTokensAndDiagnostics() {
        let src = "// hi\nstate on = true\nVStack { Text(\"a\").color(.accent); Toggle(isOn: $on) }"
        let t = LoomSyntax.tokens(src)
        let ns = src as NSString
        func kind(_ s: String) -> LoomToken.Kind? { t.first { ns.substring(with: $0.range) == s }?.kind }
        XCTAssertEqual(kind("// hi"), .comment)
        XCTAssertEqual(kind("state"), .keyword)
        XCTAssertEqual(kind("VStack"), .view)
        XCTAssertEqual(kind("\"a\""), .string)
        XCTAssertEqual(kind("accent"), .enumCase)
        XCTAssertEqual(kind("on"), .identifier)
        let d = LoomSyntax.diagnose("VStack {\n  Text(missing)\n}", prelude: nil)
        XCTAssertEqual(d?.line, 2)
        XCTAssertEqual(ns.length > 0, true)
        XCTAssertEqual(("VStack {\n  Text(missing)\n}" as NSString).substring(with: d!.range), "missing")
        XCTAssertNil(LoomSyntax.diagnose("Text(\"ok\")", prelude: nil))
        XCTAssertFalse(LoomSyntax.tokens("Text(\"unterminated").isEmpty)
    }

    func testAsyncKeywordsCompletionAndInlineDiagnostics() {
        let src = """
        import time
        async func step() {
            try {
                let ok = await time.sleep(50)
                return ok
            } catch err {
                return false
            }
        }
        exclusive on go() {
            await step()
        }
        Text("ok")
        """
        let tokens = LoomSyntax.tokens(src)
        let ns = src as NSString
        func kind(_ word: String) -> LoomToken.Kind? {
            tokens.first { ns.substring(with: $0.range) == word }?.kind
        }
        for kw in ["async", "await", "try", "catch", "exclusive"] {
            XCTAssertEqual(kind(kw), .keyword, kw)
        }

        var d = data
        d.libraries = LoomTelegramLibraries.registry().libraries.values.sorted { $0.name < $1.name }

        let awaitTime = "import time\nButton(\"Go\") { await time."
        let timeItems = LoomCompletion.complete(awaitTime, cursor: (awaitTime as NSString).length, data: d).items
        XCTAssertEqual(timeItems.map(\.label), ["sleep"])
        XCTAssertEqual(timeItems.first?.kind, .async)
        XCTAssertEqual(timeItems.first?.signature, "time.sleep(ms: number) -> bool")

        let awaitUI = "import ui\nButton(\"Go\") { let ok = await ui."
        let uiAsyncItems = LoomCompletion.complete(awaitUI, cursor: (awaitUI as NSString).length, data: d).items
        XCTAssertEqual(Set(uiAsyncItems.map(\.label)), ["confirm", "choose", "ask", "menu", "confirmDestructive", "confirmOption", "checkSecret", "request", "pickStorageExceptions"])
        XCTAssertTrue(uiAsyncItems.allSatisfy { $0.kind == .async })

        let awaitTimeoutUI = "import ui\nButton(\"Go\") { let ok = await(timeout: max(2, 5)) ui.con"
        let uiTimeoutItems = LoomCompletion.complete(awaitTimeoutUI, cursor: (awaitTimeoutUI as NSString).length, data: d).items
        XCTAssertEqual(uiTimeoutItems.map(\.label), ["confirm", "confirmOption", "confirmDestructive"])
        XCTAssertEqual(uiTimeoutItems.first?.kind, .async)

        let plainUI = "import ui\nButton(\"Go\") { ui.conf"
        let uiPlainItems = LoomCompletion.complete(plainUI, cursor: (plainUI as NSString).length, data: d).items
        XCTAssertTrue(uiPlainItems.contains { $0.label == "confirm" && $0.kind == .async })
        XCTAssertTrue(uiPlainItems.contains { $0.label == "confirm" && $0.signature.hasPrefix("ui.confirm(event") && $0.kind == .action })

        XCTAssertTrue(labels("Button(\"Go\") { aw|").contains("await"))
        XCTAssertTrue(labels("Button(\"Go\") { tr|").contains("try"))
        XCTAssertTrue(labels("Button(\"Go\") { ca|").contains("catch"))
        XCTAssertTrue(labels("exc|").contains("exclusive"))

        let bad = "import time\nText(await time.sleep(10))\n"
        let diag = LoomSyntax.diagnose(bad, prelude: nil)
        XCTAssertEqual(diag?.line, 2)
        XCTAssertTrue(diag?.message.contains("await is only allowed inside actions") == true, diag?.message ?? "nil")
        XCTAssertEqual((bad as NSString).substring(with: diag!.range), "await")
    }
}

final class EditorCompilerTests: TelegramLoomTestCase {
    func testSourceMapPointsAtUserCalls() throws {
        let src = "state on = true\nScreen {\n    Card {\n        SwitchRow(title: \"A\", on: on, id: \"a\")\n    }\n    Text(\"x\").padding(4)\n}"
        let (doc, map) = try LoomCompiler.compileWithSourceMap(src, prelude: LoomPrelude.telegram)
        let ns = src as NSString
        let texts = Set(map.values.map { ns.substring(with: NSRange(location: $0.lowerBound, length: $0.count)) })
        XCTAssertTrue(texts.contains("SwitchRow(title: \"A\", on: on, id: \"a\")"))
        XCTAssertTrue(texts.contains("Text(\"x\").padding(4)"))
        XCTAssertTrue(texts.contains { $0.hasPrefix("Card {") })
        XCTAssertTrue(map.keys.allSatisfy { Int($0) < doc.nodes.count })
        XCTAssertEqual(try LoomCompiler.compile(src, prelude: LoomPrelude.telegram).encoded(), doc.encoded())
    }

    func testFormatter() {
        let messy = "Screen {\nCard {\n  Text(\"a\")\n.padding(4)\n      HStack(spacing: 2) {\nText(\"}\")\n}\n}\n\n\n}\n"
        let expected = "Screen {\n    Card {\n        Text(\"a\")\n            .padding(4)\n        HStack(spacing: 2) {\n            Text(\"}\")\n        }\n    }\n\n}\n"
        XCTAssertEqual(LoomFormatter.format(messy), expected)
        XCTAssertEqual(LoomFormatter.format(expected), expected)
    }

    func testSignature() {
        let data = LoomCompletionData(prelude: LoomPrelude.telegram)
        let src = "SwitchRow(title: \"a\", "
        XCTAssertEqual(LoomCompletion.signature(src, cursor: (src as NSString).length, data: data), "SwitchRow(title: on: id: enabled: controlled: pending:)")
        XCTAssertNil(LoomCompletion.signature("Text(\"a\") ", cursor: 10, data: data))
    }
}

final class EmbeddedDocsTests: TelegramLoomTestCase {
    func testEveryTopicIsEmbedded() {
        for topic in LoomDocs.topics {
            XCTAssertFalse(LoomDocs.text(topic)?.isEmpty ?? true, topic)
        }
        XCTAssertNil(LoomDocs.text("../Package"))
    }

    func testLanguageDocsCoverEverythingTheCompilerKnows() throws {
        let doc = LoomDocs.pages.compactMap { LoomDocs.page($0) }.joined(separator: "\n")
        XCTAssertFalse(doc.isEmpty)
        let undocumentedViews = LoomSyntax.views.filter { !doc.contains("`\($0)`") }
        XCTAssertEqual(undocumentedViews, [], "document these views in the Docs pages")
        let properties = PropKey.allCases.filter { !$0.isInternal }.map { String(describing: $0) }
        let undocumentedProperties = properties.filter { p in !["`\(p)`", "`\(p)(", "`\(p) {", ".\(p)(", "\(p):"].contains { doc.contains($0) } }
        XCTAssertEqual(undocumentedProperties, [], "document these properties in the Docs pages")
        let undocumentedFunctions = Builtin.allCases.filter { !$0.isInternal }.map { String(describing: $0) }.filter { !doc.contains("`\($0)") }
        XCTAssertEqual(undocumentedFunctions, [], "document these functions in the Docs pages")
    }

    func testReferenceListsPreludeComponentsAndHostVocabulary() throws {
        let ref = try XCTUnwrap(LoomDocs.text("reference", host: .init(colors: ["accent"], images: ["next"])))
        XCTAssertTrue(ref.contains("`SwitchRow(title, on, id, enabled, controlled, pending)`"))
        XCTAssertTrue(ref.contains("## Theme colour tokens\n\naccent"))
        XCTAssertTrue(ref.contains("color → foreground"))
    }
}

final class InputRowTests: TelegramLoomTestCase {
    func testInputRowBindsThroughComponentAndCountsRemaining() throws {
        let source = """
        state name = ""
        state code = ""
        Card {
            InputRow(text: $name, id: "name", placeholder: "Name", limit: 30, counter: true)
            RowSeparator()
            InputRow(text: $code, id: "code", limit: 5, secure: true)
        }
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        var events: [[Value]] = []
        final class Sink: LoomRuntimeDelegate {
            var on: (String, [Value]) -> Void = { _, _ in }
            func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { on(name, args) }
            func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        }
        let sink = Sink()
        sink.on = { name, args in if name == "input" { events.append(args) } }
        let rt = LoomRuntime(document: doc)
        rt.delegate = sink
        _ = rt.flush()
        var fields: [Element] = []
        rt.root.forEachDescendant { if $0.kind == .textField { fields.append($0) } }
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(fields[0].style.placeholder, "Name")
        XCTAssertEqual(fields[0].style.id, "name")
        XCTAssertFalse(fields[0].style.secure)
        XCTAssertEqual(fields[0].style.limit, 0)
        XCTAssertTrue(fields[1].style.secure)
        XCTAssertEqual(fields[1].style.limit, 5)
        XCTAssertEqual(texts(rt.root), [])
        rt.writeBinding(fields[0], .string(String(repeating: "a", count: 19)))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), [])
        rt.writeBinding(fields[0], .string(String(repeating: "a", count: 20)))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["10"])
        rt.writeBinding(fields[0], .string(String(repeating: "a", count: 30)))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), [])
        rt.writeBinding(fields[0], .string(String(repeating: "👍", count: 16)))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["-2"])
        XCTAssertEqual(rt.value(of: "name"), .string(String(repeating: "👍", count: 16)))
        XCTAssertEqual(events.last, [.string("name"), .string(String(repeating: "👍", count: 16))])
        rt.writeBinding(fields[1], .string("12"))
        XCTAssertEqual(events.last, [.string("code"), .string("12")])
    }
}

final class LibraryTests: TelegramLoomTestCase {
    func registry() -> (LoomLibraries, Box) {
        let box = Box()
        let l = LoomLibraries([LoomStandardLibrary.format, LoomLibrary(name: "account", summary: "Account.", functions: [
            LoomFunction("name", summary: "The user's name.").withAccess(.user),
            LoomFunction("logout", kind: .action, access: .app, summary: "Logs out."),
            LoomFunction("ping", ["n"], kind: .action, access: .public, summary: "Test action."),
        ])])
        l.implement("format.bytes") { LoomLibraries.standard.callPure("format.bytes", $0) }
        l.implement("account.name") { _ in .string("Ann") }
        l.implementAction("account.logout") { _, _ in box.loggedOut = true }
        l.implementAction("account.ping") { args, _ in box.pings.append(args.first?.asInt ?? -1) }
        return (l, box)
    }

    final class Box {
        var loggedOut = false
        var pings: [Int] = []
    }

    let source = """
    import format
    import account
    state size = 1536
    VStack {
        Text("\\(account.name()) · \\(format.bytes(size))")
        Button("Out") { account.ping(size); account.logout() }
    }
    """

    func testCompileChecksImportsKindsArityAndAccess() {
        let (l, _) = registry()
        XCTAssertNoThrow(try LoomCompiler.compile(source, libraries: l, trust: .app))
        func message(_ s: String, trust: LoomTrust = .app) -> String {
            do { _ = try LoomCompiler.compile(s, libraries: l, trust: trust); return "" } catch { return "\(error)" }
        }
        XCTAssertTrue(message(source, trust: .user).contains("account.logout needs app access"))
        XCTAssertTrue(message("Text(format.bytes(1))").contains("add `import format`"))
        XCTAssertTrue(message("import format\nText(format.nope(1))").contains("unknown function format.nope"))
        XCTAssertTrue(message("import nope\nText(nope.x())").contains("unknown library nope"))
        XCTAssertTrue(message("import account\nText(\"\\(account.logout())\")").contains("is an action"))
        XCTAssertTrue(message("import account\nButton(\"a\") { account.name() }").contains("returns a value"))
        XCTAssertTrue(message("import format\nText(format.bytes())").contains("takes 1 arguments"))
        XCTAssertTrue(message("import format\nText(format.percent(1, 2, 3))").contains("takes 1…2 arguments"))
    }

    func testRuntimeHonoursTrustAndRoundTripsVersion2() throws {
        let (l, box) = registry()
        let doc = try Document(data: LoomCompiler.compile(source, libraries: l, trust: .app).encoded())
        XCTAssertEqual(doc.functions, ["account.name", "format.bytes", "account.ping", "account.logout"])
        XCTAssertNil(l.violation(doc, trust: .app))
        XCTAssertEqual(l.violation(doc, trust: .user), "account.logout needs app access; this screen is user")

        let trusted = LoomRuntime(document: doc, libraries: l, trust: .app)
        let text = trusted.root.children.first { $0.kind == .text }
        XCTAssertEqual(text?.style.text, "Ann · 1.5 KB")
        let button = try XCTUnwrap(trusted.root.children.first { $0.kind == .button })
        trusted.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(box.pings, [1536])
        XCTAssertTrue(box.loggedOut)

        box.loggedOut = false
        let untrusted = LoomRuntime(document: doc, libraries: l, trust: .untrusted)
        XCTAssertEqual(untrusted.root.children.first { $0.kind == .text }?.style.text, " · 1.5 KB")
        let b = try XCTUnwrap(untrusted.root.children.first { $0.kind == .button })
        untrusted.perform(action: try XCTUnwrap(b.style.onTap), on: b)
        XCTAssertEqual(box.pings, [1536, 1536], "public actions still run")
        XCTAssertFalse(box.loggedOut, "app actions never run for untrusted documents")
    }

    func testVersionOneDocumentsStillDecode() throws {
        let doc = try LoomCompiler.compile("state a = 1\nText(\"\\(a)\")")
        let v1 = doc.encoded(formatVersion: 1)
        XCTAssertEqual(v1[4], 1)
        XCTAssertEqual(try Document(data: v1), doc)
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
    }

    func testStandardFormat() {
        let f = LoomLibraries.standard
        XCTAssertEqual(f.callPure("format.bytes", [.int(0)]), .string("0 B"))
        XCTAssertEqual(f.callPure("format.bytes", [.int(1536)]), .string("1.5 KB"))
        XCTAssertEqual(f.callPure("format.bytes", [.int(1048576)]), .string("1 MB"))
        XCTAssertEqual(f.callPure("format.duration", [.int(65)]), .string("1:05"))
        XCTAssertEqual(f.callPure("format.duration", [.int(3723)]), .string("1:02:03"))
        let grouping = NumberFormatter()
        grouping.locale = Locale.current
        grouping.numberStyle = .decimal
        XCTAssertEqual(f.callPure("format.number", [.int(-1234567)]), .string(grouping.string(from: -1234567)!))
        XCTAssertEqual(f.callPure("text.digits", [.string("1,2a3 4")]), .string("1234"))
        XCTAssertEqual(f.callPure("text.number", [.string("1,234")]), .int(1234))
        XCTAssertEqual(f.callPure("text.number", [.string("abc")]), .null)
        XCTAssertEqual(f.callPure("format.percent", [.double(0.256)]), .string("26%"))
        XCTAssertEqual(f.callPure("format.percent", [.double(0.256), .int(1)]), .string("25.6%"))
        XCTAssertEqual(f.callPure("format.bytes", [.string("x")]), .null)
    }

    func testLibraryDocsAreGenerated() throws {
        let docs = try XCTUnwrap(LoomDocs.text("libraries"))
        XCTAssertTrue(docs.contains("| `format.percent(fraction, digits?)` | value | public |"))
        let (l, _) = registry()
        XCTAssertTrue(LoomDocs.librariesReference(l).contains("| `account.logout()` | action | app |"))
    }
}


final class HandlerTests: TelegramLoomTestCase {
    func testHostEventsRunHandlersAndActionsReplyThroughThem() throws {
        let l = LoomLibraries([LoomLibrary(name: "ui", summary: "UI.", functions: [
            LoomFunction("confirm", ["event", "text"], kind: .action, access: .user, summary: "Asks, then sends event."),
        ])])
        var asked: [String] = []
        l.implementAction("ui.confirm") { args, call in
            asked.append(args[1].text)
            call.send(args[0].text, [.string("yes")])
        }
        let source = """
        import ui
        state log = ""
        state count = 0
        Button("Out") { ui.confirm("confirmed", "Sure?") }
        on confirmed(answer) { log = log + answer; count += 1 }
        on reset { count = 0 }
        """
        let doc = try Document(data: LoomCompiler.compile(source, libraries: l, trust: .user).encoded())
        XCTAssertEqual(doc.handlers.map { $0.name }, ["confirmed", "reset"])
        let runtime = LoomRuntime(document: doc, libraries: l, trust: .user)
        XCTAssertTrue(runtime.handle("confirmed", [.string("a")]))
        XCTAssertEqual(runtime.value(of: "log"), .string("a"))
        XCTAssertFalse(runtime.handle("unknown"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertEqual(runtime.value(of: "count"), .int(2))
        let button = try XCTUnwrap(runtime.root.children.first { $0.kind == .button } ?? (runtime.root.kind == .button ? runtime.root : nil))
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(asked, ["Sure?"])
        let done = expectation(description: "reply")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 1)
        XCTAssertEqual(runtime.value(of: "log"), .string("ayes"))
        runtime.handle("reset")
        XCTAssertEqual(runtime.value(of: "count"), .int(0))
    }

    func testHandlerErrors() {
        XCTAssertThrowsError(try LoomCompiler.compile("on a { x = 1 }\nText(\"\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("on a { }\non a { }\nText(\"\")"))
    }
}


final class LongLiteralTests: TelegramLoomTestCase {
    func testLongListLiteralsKeepEveryItem() throws {
        let constants = (0..<1000).map(String.init).joined(separator: ", ")
        let dynamic = Array(repeating: "n", count: 300).joined(separator: ", ")
        let source = """
        state n = 7
        state a = [\(constants)]
        Text("\\(count(a)) \\(count([\(dynamic)])) \\(a[999]) \\([\(dynamic)][299])")
        """
        let doc = try LoomCompiler.compile(source)
        XCTAssertEqual(LoomRuntime(document: doc).root.style.text, "1000 300 999 7")
    }

    func testOversizedRecordLiteralIsACompileError() {
        let fields = (0..<200).map { "\"k\($0)\": \($0)" }.joined(separator: ", ")
        XCTAssertThrowsError(try LoomCompiler.compile("state r = [\(fields)]\nText(\"x\")"))
    }
}

