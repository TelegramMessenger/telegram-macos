import CoreGraphics
import LoomTools
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomUI
import LoomTelegram

private func drainMainQueue(passes: Int = 3, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
    for _ in 0..<passes {
        var ran = false
        DispatchQueue.main.async { ran = true }
        let deadline = Date().addingTimeInterval(timeout)
        while !ran && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        XCTAssertTrue(ran, file: file, line: line)
    }
}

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
}

extension Element {
    var frameInRoot: CGRect {
        var frame = self.frame
        var parent = self.parent
        while let p = parent {
            if !p.kind.isTransparent { frame = frame.offsetBy(dx: p.frame.minX, dy: p.frame.minY) }
            parent = p.parent
        }
        return frame
    }

    func ancestor(_ kind: NodeKind) -> Element? {
        var parent = self.parent
        while let p = parent, p.kind != kind { parent = p.parent }
        return parent
    }

    func descendant(where match: (Element) -> Bool) -> Element? {
        var found: Element?
        forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }
}

final class LoomTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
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

    func texts(_ e: Element) -> [String] {
        var out: [String] = []
        if e.kind == .text { out.append(e.style.text) }
        for c in e.children { out += texts(c) }
        return out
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
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(rt.root, in: CGSize(width: 300, height: 600))
        XCTAssertEqual(rt.root.frame.width, 300)
        var rowsFrames: [CGRect] = []
        rt.root.forEachDescendant { if $0.kind == .hstack { rowsFrames.append($0.frame) } }
        XCTAssertEqual(rowsFrames.count, 2)
        XCTAssertGreaterThan(rowsFrames[1].minY, rowsFrames[0].maxY)
        let measures = engine.measureCount
        rt.set("name", .string("Loom"))
        let r = rt.flush()
        XCTAssertTrue(r.needsLayout)
        engine.layout(rt.root, in: CGSize(width: 300, height: 600))
        XCTAssertLessThan(engine.measureCount - measures, 12, "relayout only measures the changed path")
    }

    func testSpacerPushesTrailing() throws {
        let doc = try LoomCompiler.compile("HStack { Text(\"ab\"); Spacer(); Text(\"cd\") }")
        let rt = LoomRuntime(document: doc)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(rt.root, in: CGSize(width: 200, height: 40))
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
                LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 320, height: 480))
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
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(rt.root, in: CGSize(width: 300, height: 600))
        XCTAssertEqual(fe.rowOffsets[19], 19 * 32)
        XCTAssertEqual(fe.rowOffsets[9999], 9999 * 32, "unrealized rows use the measured estimate")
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

    func testLargeListPerformance() throws {
        let doc = try LoomCompiler.compile("""
        state rows = 10000
        state selected = -1
        ScrollView { List { for i in range(rows) { HStack { Circle().frame(width: 32, height: 32).fill(.accent); VStack(spacing: 2) { Text("Row \\(i)").font(.headline); Text("Subtitle \\(i)").color(.secondary) }; Spacer(); if selected == i { Image("checkmark") } }.padding(8) } } }
        """)
        let t0 = CFAbsoluteTimeGetCurrent()
        let rt = LoomRuntime(document: doc, lazy: false)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(rt.root, in: CGSize(width: 400, height: 600))
        let build = CFAbsoluteTimeGetCurrent() - t0
        let t1 = CFAbsoluteTimeGetCurrent()
        rt.set("selected", .int(5000))
        let r = rt.flush()
        let tf = CFAbsoluteTimeGetCurrent() - t1
        engine.layout(rt.root, in: CGSize(width: 400, height: 600))
        let update = CFAbsoluteTimeGetCurrent() - t1
        print("10k rows build+layout \(Int(build * 1000)) ms, select update \(String(format: "%.2f", update * 1000)) ms (flush \(String(format: "%.2f", tf * 1000))), changed \(r.changed.count)")
        XCTAssertEqual(r.changed.count, 1)
    }
}

final class LoomSpeedTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testCompileAndDecodeSpeed() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        let source = try String(contentsOf: url.appendingPathComponent("tools/loom-lab/demos/settings.loom"), encoding: .utf8)
        let n = 200
        let t0 = CFAbsoluteTimeGetCurrent()
        var data = Data()
        for _ in 0..<n { data = try LoomCompiler.compile(source).encoded() }
        let t1 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<n { _ = try Document(data: data) }
        let t2 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<n { _ = LoomRuntime(document: try Document(data: data)) }
        let t3 = CFAbsoluteTimeGetCurrent()
        print(String(format: "settings.loom: %d bytes, compile %.1f µs, decode %.1f µs, decode+instantiate %.1f µs", data.count, (t1 - t0) / Double(n) * 1e6, (t2 - t1) / Double(n) * 1e6, (t3 - t2) / Double(n) * 1e6))
    }
}

final class PriorityTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testHigherPriorityKeepsItsWidth() throws {
        let doc = try LoomCompiler.compile("HStack(spacing: 0) { Text(\"aaaaaaaaaaaaaaaaaaaa\"); Text(\"bbbbbbbbbbbbbbbbbbbb\").priority(1) }")
        let rt = LoomRuntime(document: doc)
        LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 200, height: 100))
        let c = rt.root.layoutChildren
        XCTAssertEqual(c[1].frame.width, 140)
        XCTAssertEqual(c[0].frame.width, 60)
    }
}

final class PreludeTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testTelegramPreludeCompilesAScreen() throws {
        let doc = try LoomCompiler.compile("""
        state on = false
        Screen { SectionGap(); Header(text: "H"); Card { SwitchRow(title: "T", on: on, id: "a"); RowSeparator(); LinkRow(title: "L", id: "b", value: "v"); RowSeparator(); ActionRow(title: "A", id: "c") }; Footer(text: "F") }
        """, prelude: LoomPrelude.telegram)
        XCTAssertGreaterThan(doc.nodes.count, 10)
    }

    private func sectionBoundary(tight: Bool) throws -> (footer: Element, header: Element, gap: CGFloat) {
        let doc = try LoomCompiler.compile("""
        VStack(spacing: 0) { Card { Row(id: "a") { Spacer() } }; Footer(text: "F", tight: \(tight)); SectionGap(); Header(text: "H", tight: \(tight)); Card { Row(id: "b") { Spacer() } } }
        """, prelude: LoomPrelude.telegram)
        let rt = LoomRuntime(document: doc)
        LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 400, height: 1000))
        let c = rt.root.layoutChildren
        XCTAssertEqual(c.count, 5)
        XCTAssertEqual(c[1].frame.minY, c[0].frame.maxY)
        XCTAssertEqual(c[3].frame.minY, c[2].frame.maxY)
        return (c[1], c[3], c[4].frame.minY - c[0].frame.maxY)
    }

    func testSectionGapMatchesLegacyTextRowInsets() throws {
        let text: CGFloat = 16
        let rowText = try sectionBoundary(tight: false)
        XCTAssertEqual(rowText.footer.style.padding.top, 4 + 5)
        XCTAssertEqual(rowText.footer.frame.height, 4 + 5 + text + 2)
        XCTAssertEqual(rowText.header.style.padding.top, 4)
        XCTAssertEqual(rowText.header.frame.height, 4 + text + 2 + 5)
        XCTAssertEqual(rowText.gap, (4 + 5 + text + 2) + 20 + (4 + text + 2 + 5))

        let stringText = try sectionBoundary(tight: true)
        XCTAssertEqual(stringText.footer.style.padding.top, 5)
        XCTAssertEqual(stringText.footer.frame.height, 5 + text)
        XCTAssertEqual(stringText.header.style.padding.top, 0)
        XCTAssertEqual(stringText.header.frame.height, text + 5)
        XCTAssertEqual(stringText.gap, (5 + text) + 20 + (text + 5))
    }
}

final class FootprintTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testReportSizes() {
        print("LOOMSIZE Style \(MemoryLayout<Style>.size) FontSpec \(MemoryLayout<FontSpec>.size) Value \(MemoryLayout<Value>.size) Insets \(MemoryLayout<Insets>.size) ColorRef? \(MemoryLayout<ColorRef?>.size)")
        let rt = LoomRuntime(document: try! LoomCompiler.compile("VStack { Text(\"a\") }"))
        print("LOOMSIZE Element instance \(class_getInstanceSize(type(of: rt.root)))")
        print("LOOMSIZE Rare \(MemoryLayout<Rare>.size) Fx \(MemoryLayout<RareFx>.size) Text \(MemoryLayout<RareText>.size) Control \(MemoryLayout<RareControl>.size) Access \(MemoryLayout<RareAccess>.size) Motion \(MemoryLayout<RareMotion>.size) Interact \(MemoryLayout<RareInteract>.size) Box \(MemoryLayout<RareLayout>.size)")
        XCTAssertLessThanOrEqual(MemoryLayout<Rare>.size, 1000)
        XCTAssertLessThanOrEqual(MemoryLayout<RareFx>.size, 1000)
    }

    func testRareSubBoxesCopyOnWrite() {
        var a = Style()
        a.gradient = .string("g")
        a.id = "row"
        var b = a
        let hash = a.hashValue
        b.gradient = .string("h")
        b.markdown = "**m**"
        XCTAssertEqual(a.gradient, .string("g"))
        XCTAssertEqual(a.markdown, "")
        XCTAssertEqual(a.hashValue, hash)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(b.gradient, .string("h"))
        XCTAssertEqual(b.id, "row")
        var c = a
        c.gradient = .string("g")
        XCTAssertEqual(a, c)
        XCTAssertEqual(a.hashValue, c.hashValue)
        var d = Style()
        d.id = "row"
        XCTAssertNotEqual(a, d)
        d.gradient = .string("g")
        XCTAssertEqual(a, d)
        XCTAssertEqual(a.hashValue, d.hashValue)
        XCTAssertFalse(Style().hasEffects)
        XCTAssertTrue(a.hasEffects)
    }
}

final class BundledScreensTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testTheBuildToolCompilesEveryBundledScreenLikeTheCompiler() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let packages = root.appendingPathComponent("packages")
        let walker = FileManager.default.enumerator(at: packages, includingPropertiesForKeys: nil)
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let libraries = LoomTelegramLibraries.registry()
        var checked = 0
        var strict: [String] = []
        while let url = walker?.nextObject() as? URL {
            if url.path.contains("/.build/") { walker?.skipDescendants(); continue }
            guard url.pathExtension == "loom", url.deletingLastPathComponent().lastPathComponent == "Loom",
                  !url.lastPathComponent.hasSuffix(".test.loom"), !url.lastPathComponent.hasSuffix(".mock.loom") else { continue }
            let source = try String(contentsOf: url, encoding: .utf8)
            let compiled: Data
            do {
                let file = url.standardizedFileURL.resolvingSymlinksInPath()
                let directory = file.deletingLastPathComponent()
                compiled = try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: .app,
                                                    resources: LoomSVG.fileResolver(base: directory), modules: LoomModules.fileResolver(root: directory), sourceID: file.path, warnings: { warning in
                    if warning.strict { strict.append("\(warning.file ?? url.lastPathComponent):\(warning.line): \(warning.message)") }
                }).encoded()
            } catch let error as CompileError where error.message == "no views" && LoomCompiler.isModuleSource(source) {
                continue
            }
            let binary = try LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary
            XCTAssertEqual(binary, compiled, "loom-screens compiles \(url.lastPathComponent) differently from LoomCompiler")
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 2)
        XCTAssertEqual(Set(strict).sorted(), [], "loops over records without an id that move or animate need an explicit key")
    }

    func testBundledScreenFixtures() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let report = try LoomDeveloperTools(root: root).test(root.appendingPathComponent("packages"))
        for result in report.tests {
            XCTAssertNil(result.error, "\(result.file):\(result.line) \(result.name)")
        }
        XCTAssertGreaterThanOrEqual(report.passed, 3)
    }
}

final class EditorSupportTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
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
        XCTAssertEqual(item?.insert, "SwitchRow(title: , on: , id: , enabled: , controlled: )")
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
        XCTAssertEqual(Set(uiAsyncItems.map(\.label)), ["confirm", "choose"])
        XCTAssertTrue(uiAsyncItems.allSatisfy { $0.kind == .async })

        let awaitTimeoutUI = "import ui\nButton(\"Go\") { let ok = await(timeout: max(2, 5)) ui.con"
        let uiTimeoutItems = LoomCompletion.complete(awaitTimeoutUI, cursor: (awaitTimeoutUI as NSString).length, data: d).items
        XCTAssertEqual(uiTimeoutItems.map(\.label), ["confirm"])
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

final class EditorCompilerTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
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
        XCTAssertEqual(LoomCompletion.signature(src, cursor: (src as NSString).length, data: data), "SwitchRow(title: on: id: enabled: controlled:)")
        XCTAssertNil(LoomCompletion.signature("Text(\"a\") ", cursor: 10, data: data))
    }
}

final class EmbeddedDocsTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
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
        let undocumentedFunctions = Builtin.allCases.map { String(describing: $0) }.filter { !doc.contains("`\($0)") }
        XCTAssertEqual(undocumentedFunctions, [], "document these functions in the Docs pages")
    }

    func testReferenceListsPreludeComponentsAndHostVocabulary() throws {
        let ref = try XCTUnwrap(LoomDocs.text("reference", host: .init(colors: ["accent"], images: ["next"])))
        XCTAssertTrue(ref.contains("`SwitchRow(title, on, id, enabled, controlled)`"))
        XCTAssertTrue(ref.contains("## Theme colour tokens\n\naccent"))
        XCTAssertTrue(ref.contains("color → foreground"))
    }
}

final class InputRowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func texts(_ e: Element) -> [String] {
        var out: [String] = []
        if e.kind == .text { out.append(e.style.text) }
        for c in e.children { out += texts(c) }
        return out
    }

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

final class LibraryTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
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


final class HandlerTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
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

final class LogoutFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testLogoutScreenRunsItsWholeFlowThroughLibraries() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.logout.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var answer: Value = .int(0)
        var canAdd: ((Value) -> Void)?
        var cancelled = 0
        var warningCalls: [LoomCall] = []
        var cancelledWarnings = 0
        for name in ["account.add", "account.logout", "navigate.passcode", "navigate.storage", "navigate.changePhone", "navigate.support", "navigate.faq", "ui.closeModals"] {
            libraries.implementAction(name) { _, _ in calls.append(name) }
        }
        var confirmAnswer = true
        libraries.implementAsync("ui.confirm") { args, call in
            calls.append("confirm:\(args[1].text)")
            call.reply(.bool(confirmAnswer))
        }
        libraries.implementAsync("ui.choose") { _, call in
            calls.append("choose")
            call.reply(answer)
        }
        libraries.implementSource("account.canAdd") { _, _, update in
            canAdd = update
            update(.bool(false))
            return { cancelled += 1 }
        }
        libraries.implementAsync("account.logoutWarning") { _, call in
            warningCalls.append(call)
            call.onCancel { cancelledWarnings += 1 }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("LogoutOptions.LogOut"))
        XCTAssertEqual(doc.title, "LogoutOptions.Title")
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "account actions need app trust")
        var runtime: LoomRuntime? = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime!.activateSources()
        XCTAssertEqual(runtime!.value(of: "canAddAccount"), .bool(false))
        XCTAssertTrue(warningCalls.isEmpty)
        canAdd?(.bool(true))
        XCTAssertEqual(runtime!.value(of: "canAddAccount"), .bool(true))
        func tap(_ id: String) throws {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime!.root)
            let row = try XCTUnwrap(found, id)
            runtime!.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        func drain() { drainMainQueue() }
        try tap("addAccount")
        try tap("setPasscode")
        try tap("clearCache")
        try tap("changePhoneNumber")
        try tap("contactSupport")
        drain()
        answer = .int(1)
        try tap("contactSupport")
        drain()
        answer = .null
        try tap("contactSupport")
        drain()
        let callsBeforeWarnings = calls
        for warning in [Value.string(""), .null] {
            XCTAssertTrue(runtime!.handle("primary"))
            drain()
            XCTAssertEqual(warningCalls.count, 1)
            warningCalls.removeFirst().reply(warning)
            drain()
            XCTAssertEqual(calls, callsBeforeWarnings)
        }
        confirmAnswer = false
        XCTAssertTrue(runtime!.handle("primary"))
        drain()
        XCTAssertEqual(warningCalls.count, 1)
        XCTAssertFalse(calls.contains { $0.hasPrefix("confirm:") })
        warningCalls.removeFirst().reply(.string("First warning"))
        drain()
        confirmAnswer = true
        XCTAssertTrue(runtime!.handle("primary"))
        drain()
        XCTAssertEqual(warningCalls.count, 1)
        XCTAssertEqual(calls.last, "confirm:First warning")
        warningCalls.removeFirst().reply(.string("Updated warning"))
        drain()
        XCTAssertEqual(calls, ["account.add", "ui.closeModals", "navigate.passcode", "ui.closeModals", "navigate.storage", "ui.closeModals", "navigate.changePhone", "choose", "ui.closeModals", "navigate.support", "choose", "ui.closeModals", "navigate.faq", "choose", "confirm:First warning", "confirm:Updated warning", "ui.closeModals", "account.logout"])
        let completedCalls = calls
        XCTAssertTrue(runtime!.handle("primary"))
        drain()
        XCTAssertEqual(warningCalls.count, 1)
        XCTAssertTrue(runtime!.handle("willDisappear"))
        XCTAssertEqual(cancelledWarnings, 1)
        warningCalls.removeFirst().reply(.string("Late warning"))
        drain()
        XCTAssertEqual(calls, completedCalls)
        runtime = nil
        XCTAssertEqual(cancelled, 1, "the account limit source is cancelled with the runtime")
    }

    func testLogoutScreenMatchesLegacyKeysIconsAndOrder() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.logout.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var setCanAdd: ((Value) -> Void)?
        libraries.implementSource("account.canAdd") { _, _, update in
            setCanAdd = update
            update(.bool(true))
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "LogoutOptions.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("LogoutOptions.LogOut"))
        XCTAssertEqual(doc.meta["buttonStyle"], .string("destructive"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        func collect(_ match: (Element) -> Bool) -> [Element] {
            var out: [Element] = []
            func visit(_ element: Element) {
                if match(element) { out.append(element) }
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return out
        }
        XCTAssertEqual(collect { !$0.style.id.isEmpty }.map(\.style.id), [
            "addAccount", "setPasscode", "clearCache", "changePhoneNumber", "contactSupport",
        ])
        XCTAssertEqual(collect { $0.kind == .image && $0.style.image != "next" }.map(\.style.image), [
            "icon.logoutOptionAddAccount",
            "icon.logoutOptionSetPasscode",
            "icon.logoutOptionClearCache",
            "icon.logoutOptionChangePhoneNumber",
            "icon.logoutOptionContactSupport",
        ])
        XCTAssertEqual(collect { $0.kind == .text }.map(\.style.text), [
            "LogoutOptions.AlternativeOptionsSection",
            "LogoutOptions.AddAccountTitle", "LogoutOptions.AddAccountText",
            "LogoutOptions.SetPasscodeTitle", "LogoutOptions.SetPasscodeText",
            "LogoutOptions.ClearCacheTitle", "LogoutOptions.ClearCacheText",
            "LogoutOptions.ChangePhoneNumberTitle", "LogoutOptions.ChangePhoneNumberText",
            "LogoutOptions.ContactSupportTitle", "LogoutOptions.ContactSupportText",
        ])

        setCanAdd?(.bool(false))
        _ = runtime.flush()
        XCTAssertEqual(collect { !$0.style.id.isEmpty }.map(\.style.id), [
            "setPasscode", "clearCache", "changePhoneNumber", "contactSupport",
        ])
        XCTAssertEqual(collect { $0.kind == .text }.map(\.style.text), [
            "LogoutOptions.AlternativeOptionsSection",
            "LogoutOptions.SetPasscodeTitle", "LogoutOptions.SetPasscodeText",
            "LogoutOptions.ClearCacheTitle", "LogoutOptions.ClearCacheText",
            "LogoutOptions.ChangePhoneNumberTitle", "LogoutOptions.ChangePhoneNumberText",
            "LogoutOptions.ContactSupportTitle", "LogoutOptions.ContactSupportText",
        ])
    }

    func testSourceAndMetaErrors() {
        let l = LoomTelegramLibraries.registry()
        func message(_ s: String) -> String {
            do { _ = try LoomCompiler.compile(s, libraries: l, trust: .app); return "" } catch { return "\(error)" }
        }
        XCTAssertTrue(message("import account\nstate a = 1 from account.add()\nText(\"\")").contains("is not a source"))
        XCTAssertTrue(message("import account\nButton(\"x\") { account.canAdd() }").contains("is a source"))
        XCTAssertTrue(message("state a = 1\nmeta x = a\nText(\"\")").contains("needs a constant"))
        XCTAssertTrue(message("meta x = 1\nmeta x = 2\nText(\"\")").contains("duplicate meta"))
    }
}

final class WalletSettingsFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testWalletSettingsReadsItsStateAndActsThroughTheWalletLibrary() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.settings.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var subscriptions = 0
        var cancelled = 0
        var current: Value = .null
        var push: ((Value) -> Void)?
        for name in ["wallet.showPhrase", "wallet.enterPhrase", "wallet.enableBackup", "wallet.disableBackup", "wallet.delete"] {
            libraries.implementAction(name) { _, _ in calls.append(name) }
        }
        libraries.implementAction("wallet.openPrevious") { args, _ in calls.append("wallet.openPrevious:" + args[0].text) }
        libraries.implementAction("wallet.confirm") { args, call in
            calls.append("wallet.confirm:" + args[1...].map { $0.text }.joined(separator: "|"))
            call.send(args[0].text, [])
        }
        libraries.implementSource("wallet.settings") { _, _, update in
            subscriptions += 1
            push = update
            update(current)
            return { cancelled += 1 }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "wallet functions need app trust")
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["ready"]?.asString, "info")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "wallet.settings")
        func drain() { drainMainQueue() }
        let previous: Value = .list([.record(["id": .string("w1"), "address": .string("UQBxKd3p"), "groups": .list([.string("UQBx"), .string("Kd3p")]), "amount": .string("1"), "lastUsedAt": .int(0), "date": .null])])
        func info(_ fields: [String: Value]) -> Value {
            var record: [String: Value] = ["ready": .bool(true), "phase": .string("wallet"), "canSign": .bool(false), "canExportPhrase": .bool(false), "canEnableBackup": .bool(false), "backupEnabled": .bool(false), "todayStart": .int(0), "previous": .list([])]
            for (k, v) in fields { record[k] = v }
            return .record(record)
        }
        func ids(_ runtime: LoomRuntime) -> Set<String> {
            runtime.realizeFixtureRows()
            var out: Set<String> = []
            func visit(_ e: Element) { if !e.style.id.isEmpty { out.insert(e.style.id) }; e.children.forEach(visit) }
            visit(runtime.root)
            return out
        }
        func tap(_ runtime: LoomRuntime, _ id: String) throws {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            let row = try XCTUnwrap(found, id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }

        current = info(["canExportPhrase": .bool(true), "canEnableBackup": .bool(true), "backupEnabled": .bool(true), "previous": previous])
        var full: LoomRuntime? = LoomRuntime(document: doc, initialState: [:], libraries: libraries, trust: .app)
        full!.activateSources()
        _ = full!.flush()
        XCTAssertEqual(subscriptions, 1)
        XCTAssertTrue(ids(full!).isSuperset(of: ["show_phrase", "enable_backup", "disable_backup", "delete_wallet", "w1"]))
        XCTAssertFalse(ids(full!).contains("enter_phrase"))
        for id in ["show_phrase", "enable_backup", "disable_backup", "w1"] {
            try tap(full!, id)
        }
        try tap(full!, "delete_wallet")
        XCTAssertEqual(calls, ["wallet.showPhrase", "wallet.enableBackup", "wallet.disableBackup", "wallet.openPrevious:w1",
                               "wallet.confirm:Wallet.SettingsController.DeleteWalletConfirmTitle|Wallet.SettingsController.DeleteWalletConfirm|Wallet.SettingsController.DeleteAnyway|Wallet.SettingsController.Cancel"])
        drain()
        XCTAssertEqual(calls.last, "wallet.delete")

        push?(info([:]))
        _ = full!.flush()
        XCTAssertTrue(ids(full!).contains("enter_phrase"))
        XCTAssertFalse(ids(full!).contains("show_phrase"))
        XCTAssertFalse(ids(full!).contains("w1"))
        calls = []
        try tap(full!, "enter_phrase")
        XCTAssertEqual(calls, ["wallet.enterPhrase"])

        push?(info(["phase": .string("failed")]))
        _ = full!.flush()
        XCTAssertEqual(ids(full!).intersection(["show_phrase", "enter_phrase", "enable_backup", "disable_backup"]), [])
        XCTAssertTrue(ids(full!).contains("delete_wallet"))
        full = nil
        XCTAssertEqual(cancelled, 1)
    }
}

final class WalletPasswordFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testPasswordPromptValidatesAuthorizesAndCloses() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.password.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var reply: ((String) -> Void)?
        libraries.implementAction("ui.shake") { args, _ in calls.append("shake " + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        libraries.implementAction("wallet.cancelAuthorization") { _, _ in calls.append("cancel") }
        libraries.implementAction("wallet.authorize") { args, call in
            calls.append("authorize \(args.count)")
            let event = args[0].text
            reply = { call.send(event, [.string($0)]) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        func drain() { drainMainQueue() }
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        XCTAssertFalse(doc.state.contains { $0.name == "password" })
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("input", [.string("password"), .int(6)]))
        XCTAssertTrue(runtime.handle("submit", [.string("password")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake password", "authorize 1"])
        XCTAssertTrue(runtime.handle("primary"))
        reply?("invalidPassword")
        drain()
        XCTAssertEqual(runtime.value(of: "invalid"), .bool(true))
        XCTAssertTrue(runtime.handle("input", [.string("password"), .int(7)]))
        XCTAssertEqual(runtime.value(of: "invalid"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        reply?("done")
        drain()
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls, ["shake password", "authorize 1", "shake password", "authorize 1", "done", "cancel", "done"])
    }

    func testEmptyReplyShakesWithoutErrorOrClosing() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.password.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var reply: ((String) -> Void)?
        libraries.implementAction("ui.shake") { args, _ in calls.append("shake " + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        libraries.implementAction("wallet.cancelAuthorization") { _, _ in calls.append("cancel") }
        libraries.implementAction("wallet.authorize") { args, call in
            calls.append("authorize")
            let event = args[0].text
            reply = { call.send(event, [.string($0)]) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        XCTAssertTrue(runtime.handle("input", [.string("password"), .int(3)]))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "loading"), .bool(true))
        reply?("empty")
        drainMainQueue()
        XCTAssertEqual(calls, ["authorize", "shake password"])
        XCTAssertEqual(runtime.value(of: "invalid"), .bool(false))
        XCTAssertEqual(runtime.value(of: "loading"), .bool(false))
    }
}

final class WalletReplaceFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testCreateShowsLoadingUntilFailureAndImportCloses() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.replace.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var fail: (() -> Void)?
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        libraries.implementAction("wallet.importExisting") { _, _ in calls.append("import") }
        libraries.implementAction("wallet.createNew") { args, call in
            calls.append("create")
            let event = args[0].text
            fail = { call.send(event, []) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        XCTAssertTrue(runtime.handle("open", [.string("create")]))
        XCTAssertEqual(runtime.value(of: "creating"), .bool(true))
        XCTAssertTrue(runtime.handle("open", [.string("create")]))
        XCTAssertTrue(runtime.handle("open", [.string("import")]))
        fail?()
        drainMainQueue()
        XCTAssertEqual(runtime.value(of: "creating"), .bool(false))
        XCTAssertTrue(runtime.handle("open", [.string("import")]))
        XCTAssertEqual(calls, ["create", "done", "import"])
    }
}

final class CommunityAdminsFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testAdminsSourceAndRowsOpenTheEditor() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.admins.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementSource("community.admins") { args, _, update in
            calls.append("admins " + args[0].text)
            update(.record(["canAdd": .bool(true), "loaded": .bool(true), "ids": .list([.string("7")]), "roles": .record(["7": .record(["creator": .bool(true), "promoter": .string("")])])]))
            return { calls.append("cancel") }
        }
        libraries.implementSource("peers.get") { args, _, update in
            calls.append("peers " + (args[0].asList ?? []).map { $0.text }.joined(separator: ","))
            update(.list((args[0].asList ?? []).map { .record(["id": $0, "title": .string("A"), "avatar": .string("peer:" + $0.text)]) }))
            return {}
        }
        libraries.implementAction("community.addAdmin") { args, _ in calls.append("add " + args[0].text) }
        libraries.implementAction("community.openAdmin") { args, _ in calls.append("open " + args[0].text + " " + args[1].text) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        var runtime: LoomRuntime? = LoomRuntime(document: doc, initialState: ["communityId": .string("42")], libraries: libraries, trust: .app)
        runtime?.activateSources()
        drainMainQueue()
        if case let .record(info)? = runtime?.value(of: "info") { XCTAssertEqual(info["canAdd"], .bool(true)) } else { XCTFail("no info") }
        XCTAssertTrue(runtime?.handle("open", [.string("add")]) == true)
        XCTAssertTrue(runtime?.handle("open", [.string("7")]) == true)
        XCTAssertEqual(runtime?.value(of: "admins")?.asList?.count, 1)
        runtime = nil
        XCTAssertTrue(calls.contains("peers 7"))
        XCTAssertEqual(calls.filter { !$0.hasPrefix("peers") }, ["admins 42", "add 42", "open 42 7", "cancel"])
    }
}

final class WalletInfoFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    private final class Strings: LoomEnvironment {
        func localized(_ key: String) -> String {
            switch key {
            case "Wallet.InfoController.SendInfo": return "Transfer Grams to anyone.\nClick  # \u{2192} Money in chats."
            case "Wallet.InfoController.StoreInfo": return "Keep your Grams in Telegram (#\u{2192} Money) or other wallets."
            case "Wallet.Controller.TermsAgreement": return "Agree to the [Terms](%1$@)."
            case "Wallet.InfoController.ZeroFeesInfo_other": return "The first %1$d transfers each day are free."
            default: return key
            }
        }
    }

    private func document(_ name: String, _ libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/\(name).loom").resolvingSymlinksInPath()
        let source = try String(contentsOf: file, encoding: .utf8)
        let modules = LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user, modules: modules, sourceID: file.path), "wallet functions need app trust")
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: modules, sourceID: file.path).encoded())
    }

    private func elements(_ root: Element, _ kind: NodeKind) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if e.kind == kind { out.append(e) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    func testInfoModesTermsAndInlineIcons() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var unitsPerGram: Value = .null
        var formattedAmount = ""
        libraries.implementSource("wallet.infoFacts") { _, _, update in
            update(.record(["unitsPerGram": unitsPerGram, "formattedAmount": .string(formattedAmount), "currencySymbol": .string("$"), "freeTransfers": .int(5)]))
            return {}
        }
        libraries.implementAction("ui.done") { args, _ in calls.append("done \(args.first?.isTruthy == true)") }
        libraries.implementAction("wallet.openUrl") { args, _ in calls.append("open " + args[0].text) }
        let doc = try document("wallet.info", libraries)
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertNil(doc.meta["closeButton"])
        XCTAssertEqual(doc.meta["buttonFooter"]?.asString, "terms")
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "primary")
        let strings = Strings()

        let wallet = LoomRuntime(document: doc, environment: strings, initialState: ["mode": .string("wallet")], libraries: libraries, trust: .app)
        wallet.activateSources()
        XCTAssertTrue(wallet.handle("appear"))
        _ = wallet.flush()
        XCTAssertEqual(wallet.value(of: "terms")?.asString, "Agree to the [Terms](https://telegram.org/tos).")
        let walletTexts = elements(wallet.root, .text).map { $0.style.text }
        XCTAssertTrue(walletTexts.contains("Wallet.InfoController.HowItWorks"))
        XCTAssertTrue(walletTexts.contains("The first 5 transfers each day are free."))
        XCTAssertEqual(elements(wallet.root, .media).map { $0.style.image }, ["walletDiamond:100"])
        XCTAssertTrue(wallet.handle("footerLink", [.string("https://telegram.org/tos")]))
        XCTAssertTrue(wallet.handle("primary"))
        XCTAssertEqual(calls, ["open https://telegram.org/tos", "done true"])

        unitsPerGram = .double(2.5)
        formattedAmount = "2.5"
        let gram = LoomRuntime(document: doc, environment: strings, initialState: ["mode": .string("gram")], libraries: libraries, trust: .app)
        gram.activateSources()
        gram.handle("appear")
        _ = gram.flush()
        XCTAssertEqual(gram.value(of: "terms")?.asString, "")
        XCTAssertEqual(elements(gram.root, .media).map { $0.style.image }, ["walletDiamond:120"])
        XCTAssertTrue(elements(gram.root, .text).map { $0.style.text }.contains("Wallet.InfoController.GramRateInfo"))

        let first = LoomRuntime(document: doc, environment: strings, initialState: ["mode": .string("firstGrams")], libraries: libraries, trust: .app)
        first.activateSources()
        _ = first.flush()
        let rich = elements(first.root, .text).filter { $0.style.spans != .null }.map { LoomSpans.parse($0.style.spans) }
        XCTAssertEqual(rich.map { $0.string }, ["Transfer Grams to anyone.\nClick  # \u{2192} Money in chats.", "Keep your Grams in Telegram (#\u{2192} Money) or other wallets."])
        XCTAssertEqual(rich.map { $0.images.map { $0.name } }, [["icon.Wallet_InfoAttach"], ["icon.Wallet_InfoSettings"]])
        XCTAssertEqual(rich.map { $0.images.map { $0.range } }, [[NSRange(location: 33, length: 1)], [NSRange(location: 29, length: 1)]])
    }

    func testRecoveryWarningAcceptsOnce() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.recoveryWarning.loom"), encoding: .utf8)
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertNil(doc.meta["closeButton"])
        XCTAssertEqual(doc.meta["analytics"]?.asString, "wallet.recovery_phrase.warning")
        let runtime = LoomRuntime(document: doc, initialState: [:], libraries: libraries, trust: .app)
        XCTAssertEqual(elements(runtime.root, .media).map { $0.style.image }, ["lottie:wallet_word_list"])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["done"])
    }
}

final class WalletWordsFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testPhraseScreenFlowRunsThroughLibraries() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.words.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var cancelled: [String] = []
        var elapse: ((Value) -> Void)?
        var lock: (() -> Void)?
        var lockEvents: [String] = []
        libraries.implementSource("ui.after") { args, _, update in
            calls.append("after \(args[0].asDouble ?? -1)")
            update(.bool(false))
            elapse = update
            return { cancelled.append("after") }
        }
        libraries.implementSource("wallet.revealWords") { _, _, update in
            update(.int(24))
            return { cancelled.append("reveal") }
        }
        libraries.implementSource("wallet.keepDisplayAwake") { _, _, update in
            update(.bool(true))
            return { cancelled.append("awake") }
        }
        libraries.implementSource("wallet.lockedOrHidden") { args, call, update in
            update(.bool(false))
            let event = args[0].text
            lockEvents.append(event)
            lock = { update(.bool(true)); if !event.isEmpty { call.send(event, []) } }
            return { cancelled.append("locked") }
        }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        libraries.implementAction("wallet.verifyPhrase") { _, _ in calls.append("verify") }
        libraries.implementAction("wallet.alert") { args, _ in calls.append("alert:" + args[0].text) }
        libraries.implementAction("wallet.confirm") { args, call in
            calls.append("confirm:" + args[1].text)
            call.send(args[0].text, [])
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "wallet functions need app trust")
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "primary")
        func drain() { drainMainQueue() }
        var shown: LoomRuntime? = LoomRuntime(document: doc, initialState: ["closeOnLock": .bool(true)], libraries: libraries, trust: .app)
        shown!.activateSources()
        XCTAssertEqual(lockEvents, ["locked"])
        XCTAssertTrue(shown!.handle("primary"))
        XCTAssertTrue(shown!.handle("close"))
        lock?()
        drain()
        XCTAssertEqual(calls, ["after 0.0", "done", "done", "done"])
        shown = nil
        XCTAssertEqual(Set(cancelled), ["after", "awake", "locked", "reveal"])

        calls = []
        cancelled = []
        let backup = LoomRuntime(document: doc, initialState: ["backup": .bool(true), "replacement": .bool(true)], libraries: libraries, trust: .app)
        backup.activateSources()
        XCTAssertEqual(lockEvents.last, "")
        XCTAssertTrue(backup.handle("primary"))
        elapse?(.bool(true))
        XCTAssertTrue(backup.handle("primary"))
        XCTAssertTrue(backup.handle("close"))
        drain()
        XCTAssertEqual(calls, ["after 10.0", "alert:Wallet.WordsController.AllDoneTitle", "verify", "confirm:Wallet.WordsController.CancelDisablingTitle", "done"])
    }

    func testPhraseGridSplitsWordsIntoTwoColumns() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.words.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var revealed = 24
        libraries.implementSource("wallet.revealWords") { _, _, update in
            update(.int(revealed))
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        func texts(_ count: Int) -> [String] {
            revealed = count
            let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            var out: [String] = []
            func visit(_ e: Element) { if e.kind == .text { out.append(e.style.secretText.isEmpty ? e.style.text : e.style.secretText) }; e.children.forEach(visit) }
            visit(runtime.root)
            return out.filter { $0.hasPrefix("wallet.word.") || $0.hasSuffix(".") }
        }
        let t24 = texts(24)
        XCTAssertEqual(Array(t24.prefix(4)), ["1.", "wallet.word.0", "2.", "wallet.word.1"])
        XCTAssertEqual(t24[24...25], ["13.", "wallet.word.12"])
        XCTAssertEqual(t24.count, 48)
        let t13 = texts(13)
        XCTAssertEqual(t13[12...15], ["7.", "wallet.word.6", "8.", "wallet.word.7"])
        XCTAssertEqual(t13.count, 26)
    }

    func testLegacyHeaderMediaL10nKeysAndWordGridOrder() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.words.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("wallet.revealWords") { _, _, update in
            update(.int(12))
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Wallet.WordsController.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Wallet.WordsController.Done"))
        XCTAssertEqual(doc.meta["buttonState"], .string("button"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["width"], .int(360))
        XCTAssertEqual(doc.meta["analytics"], .string("wallet.recovery_phrase"))
        XCTAssertEqual(doc.meta["sensitive"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["modalBackground"], .string("card"))

        let standard = LoomRuntime(document: doc, initialState: ["replacement": .bool(false)], libraries: libraries, trust: .app)
        standard.activateSources()
        _ = standard.flush()
        var items: [Element] = []
        var gridGroup: Element?
        standard.root.forEachDescendant { element in
            if element.kind == .media || element.kind == .text { items.append(element) }
            if element.style.accessibilityRole == "group" { gridGroup = element }
        }
        XCTAssertEqual(items.first?.kind, .media)
        XCTAssertEqual(items.first?.style.image, "lottie:wallet_word_list")
        XCTAssertEqual(items.first?.style.width, 108)
        XCTAssertEqual(items.first?.style.height, 108)
        let standardTexts = items.dropFirst().map { $0.style.secretText.isEmpty ? $0.style.text : $0.style.secretText }
        XCTAssertEqual(Array(standardTexts.prefix(6)), [
            "Wallet.WordsController.PhraseTitle",
            "Wallet.WordsController.PhraseInfo",
            "1.", "wallet.word.0", "2.", "wallet.word.1",
        ])
        XCTAssertEqual(Array(standardTexts.suffix(4)), ["11.", "wallet.word.10", "12.", "wallet.word.11"])
        XCTAssertEqual(gridGroup?.style.accessibilityLabel, "Wallet.WordsController.PhraseTitle")
        let sensitiveWords = items.filter { $0.kind == .text && $0.style.accessibilityRole == "sensitive" }
        XCTAssertEqual(sensitiveWords.map(\.style.secretText), (0 ..< 12).map { "wallet.word.\($0)" })
        XCTAssertTrue(sensitiveWords.allSatisfy { $0.style.text.isEmpty })
        XCTAssertEqual(standard.value(of: "wordCount"), .int(12))
        XCTAssertFalse(standard.document.state.contains { $0.name == "words" })

        let replacement = LoomRuntime(document: doc, initialState: ["replacement": .bool(true)], libraries: libraries, trust: .app)
        replacement.activateSources()
        _ = replacement.flush()
        var replacementTexts: [String] = []
        replacement.root.forEachDescendant { if $0.kind == .text { replacementTexts.append($0.style.text) } }
        XCTAssertEqual(Array(replacementTexts.prefix(2)), [
            "Wallet.WordsController.NewPhraseTitle",
            "Wallet.WordsController.NewPhraseInfo",
        ])
    }
}

final class ArchiveFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testArchiveScreenReadsAndWritesSettingsThroughLibraries() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.archive.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var settings: [String: Value] = ["keepArchivedUnmuted": .bool(false), "keepArchivedFolders": .bool(true), "automaticallyArchiveAndMuteNonContacts": .bool(false)]
        var push: ((Value) -> Void)?
        var premium = false
        var calls: [String] = []
        libraries.implementSource("archive.settings") { _, _, update in
            push = update
            update(.record(settings))
            return {}
        }
        libraries.implementSource("archive.newChatsAvailable") { _, _, update in update(.bool(true)); return {} }
        libraries.implementSource("account.isPremium") { _, _, update in update(.bool(premium)); return {} }
        libraries.implementAction("archive.set") { args, _ in
            calls.append("set \(args[0].text) \(args[1].isTruthy)")
            let fields = ["unmuted": "keepArchivedUnmuted", "folders": "keepArchivedFolders", "newChats": "automaticallyArchiveAndMuteNonContacts"]
            if let field = fields[args[0].text] { settings[field] = .bool(args[1].isTruthy) }
            push?(.record(settings))
        }
        libraries.implementAction("ui.alert") { args, call in
            calls.append("alert")
            call.send(args[2].text, [])
        }
        libraries.implementAction("navigate.premium") { _, _ in calls.append("premium") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        func run() throws -> LoomRuntime {
            let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            runtime.activateSources()
            return runtime
        }
        let runtime = try run()
        func tap(_ id: String) throws {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            let row = try XCTUnwrap(found, id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        try tap("unmuted")
        try tap("folders")
        XCTAssertEqual(runtime.value(of: "settings"), .record(["keepArchivedUnmuted": .bool(true), "keepArchivedFolders": .bool(false), "automaticallyArchiveAndMuteNonContacts": .bool(false)]))
        try tap("newChats")
        drainMainQueue()
        XCTAssertEqual(calls, ["set unmuted true", "set folders false", "alert", "premium"])
        premium = true
        let premiumRuntime = try run()
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == "newChats" { found = e } else { e.children.forEach(visit) } } }
        visit(premiumRuntime.root)
        premiumRuntime.perform(action: try XCTUnwrap(found?.style.onTap), on: found)
        XCTAssertEqual(calls.last, "set newChats true")
    }
}


extension LoomTests {
    func testEmitWithoutAHandlerStillReachesTheHost() throws {
        final class Spy: LoomRuntimeDelegate {
            var events: [String] = []
            func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append(name) }
            func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        }
        let doc = try LoomCompiler.compile("Button(\"x\") { emit(\"go\"); emit(\"local\") }\non local() { emit(\"again\") }")
        let runtime = LoomRuntime(document: doc)
        let spy = Spy()
        runtime.delegate = spy
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.kind == .button { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        let button = try XCTUnwrap(found)
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(spy.events, ["go", "again"])
    }
}

final class AIAgentEditFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testValidationSavingAndResultLiveInTheScreen() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.agent.edit.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var saves: [[Value]] = []
        var reply: LoomCall?
        var results: [Value] = []
        libraries.implementAction("ui.shake") { args, _ in calls.append("shake:" + args[0].text) }
        libraries.implementAction("ui.info") { args, _ in calls.append("info:" + args[0].text) }
        libraries.implementAction("ui.done") { args, _ in results.append(args.first ?? .null) }
        libraries.implementAction("ai.saveAgent") { args, call in saves.append(args); reply = call }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
        let environment = DefaultEnvironment(strings: ["AIAssistant.ChatContents.AnswerInterrupted": "The answer was interrupted."])
        let initial: Value = .record(["emoji": .string("🦊"), "palette": .int(2), "shape": .int(1)])
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: ["agentId": .int(7), "name": .string(""), "instructions": .string(""), "emoji": .string("🦊"), "palette": .int(2), "shape": .int(1), "initial": initial, "choices": .list([.string("🦊"), .string("🐼")])], libraries: libraries, trust: .app)

        XCTAssertTrue(runtime.handle("open", [.string("save")]))
        XCTAssertEqual(calls, ["shake:name"])
        runtime.set("name", .string("  Translator "))
        runtime.set("instructions", .string("   "))
        XCTAssertTrue(runtime.handle("submit", [.string("instructions")]))
        XCTAssertEqual(calls, ["shake:name", "shake:instructions"])
        XCTAssertTrue(saves.isEmpty)

        runtime.set("instructions", .string("Translate\n"))
        XCTAssertTrue(runtime.handle("open", [.string("save")]))
        XCTAssertEqual(saves.count, 1)
        XCTAssertEqual(saves.first, [.string("saved"), .int(7), .string("Translator"), .string("Translate"), .null])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(true))
        XCTAssertTrue(runtime.handle("open", [.string("save")]))
        XCTAssertEqual(saves.count, 1, "a second tap while saving does nothing")

        reply?.send("saved", [.record(["kind": "agent", "message": "connection to the agent failed"]), .null])
        drainMainQueue()
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
        XCTAssertEqual(calls.last, "info:The answer was interrupted.")
        XCTAssertTrue(results.isEmpty)

        var cells: [Element] = []
        func visit(_ e: Element) { if e.style.pressScale != 1 { cells.append(e) } else { e.children.forEach(visit) } }
        visit(runtime.root)
        XCTAssertEqual(cells.count, 2 + 12 + 6)
        runtime.perform(action: try XCTUnwrap(cells[1].style.onTap), on: cells[1])
        runtime.perform(action: try XCTUnwrap(cells[2 + 5].style.onTap), on: cells[2 + 5])
        XCTAssertEqual(runtime.value(of: "emoji"), .string("🐼"))
        XCTAssertEqual(runtime.value(of: "palette"), .int(5))
        XCTAssertTrue(runtime.handle("submit", [.string("name")]))
        XCTAssertEqual(saves.count, 2)
        XCTAssertEqual(saves.last?.last, .record(["emoji": .string("🐼"), "palette": .int(5), "shape": .int(1)]))

        let saved: Value = .record(["id": .int(7), "name": .string("Translator")])
        reply?.send("saved", [.string(""), saved])
        drainMainQueue()
        XCTAssertEqual(results, [saved])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
    }
}

final class LongLiteralTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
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

final class ProxyFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    private func source(_ id: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ProxyUI/Sources/ProxyUI/Loom/\(id).loom"), encoding: .utf8)
    }

    private func find(_ id: String, in root: Element) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(root)
        return found
    }

    func testProxyListRowsCallTheProxyLibrary() throws {
        let text = try source("proxy.list")
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        for name in ["proxy.enable", "proxy.disable"] {
            libraries.implementAction(name) { _, _ in calls.append(name) }
        }
        for name in ["proxy.connect", "proxy.remove", "proxy.edit", "proxy.useForCalls"] {
            libraries.implementAction(name) { args, _ in calls.append(name + ":" + (args.first.map { $0.text } ?? "")) }
        }
        var cancelled = 0
        libraries.implementSource("proxy.settings") { _, _, update in
            update(.record(["enabled": .bool(true), "selectedKind": .string("socks5"), "serverCount": .int(2), "calls": .bool(false)]))
            return { cancelled += 1 }
        }
        libraries.implementSource("proxy.servers") { _, _, update in
            update(.list([
                .record(["id": .string("a"), "kind": .string("socks5"), "host": .string("1.2.3.4"), "port": .int(1080), "address": .string(""), "selected": .bool(true), "active": .bool(true), "network": .string("online"), "availability": .string("available"), "seconds": .double(0.042)]),
                .record(["id": .string("b"), "kind": .string("mtp"), "host": .string("5.6.7.8"), "port": .int(443), "address": .string(""), "selected": .bool(false), "active": .bool(false), "network": .null, "availability": .string("unavailable"), "seconds": .null]),
            ]))
            return { cancelled += 1 }
        }
        let doc = try Document(data: LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "proxy functions need app trust")
        var runtime: LoomRuntime? = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime!.activateSources()
        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id, in: runtime!.root), id)
            runtime!.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        _ = runtime!.flush()
        runtime!.realizeFixtureRows()
        try tap("enable")
        try tap("calls")
        try tap("add")
        try tap("a")
        try tap("b")
        let proxy = try XCTUnwrap(find("a", in: runtime!.root))
        XCTAssertEqual(proxy.style.accessibilityRole, "buttonWithChildren")
        XCTAssertEqual(proxy.style.accessibilityLabel, "1.2.3.4:1080")
        XCTAssertEqual(proxy.style.accessibilityActions.count, 2)
        var childButtons: [String] = []
        proxy.forEachDescendant { child in
            if child.style.accessibilityRole == "button" { childButtons.append(child.style.image) }
        }
        XCTAssertEqual(childButtons, ["icon.proxyDeleteListItem", "icon.proxyInfoListItem"])
        let accessibilityAction = try XCTUnwrap(proxy.style.onAccessibilityAction)
        runtime!.perform(action: accessibilityAction, on: proxy, arguments: [.int(0)])
        runtime!.perform(action: accessibilityAction, on: proxy, arguments: [.int(1)])
        XCTAssertEqual(calls, ["proxy.disable", "proxy.useForCalls:true", "proxy.edit:", "proxy.connect:a", "proxy.connect:b", "proxy.edit:a", "proxy.remove:a"])
        runtime = nil
        XCTAssertEqual(cancelled, 2)
    }

    func testProxyEditorChecksSavesAndCloses() throws {
        let text = try source("proxy.edit")
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        func joined(_ args: [Value]) -> String { args.map { $0.text }.joined(separator: ",") }
        var secretText = ""
        libraries.implementSource("proxy.preview") { args, _, update in
            let shown = args[1].text != "" && args[2].text != ""
            update(.record(["qr": .string(shown ? "proxyqr:test" : "")]))
            return {}
        }
        libraries.implementAction("proxy.check") { args, call in
            call.send(args[0].text, [.record([
                "kind": args[1], "host": args[2], "port": .int(args[1].text == "web" ? 443 : Int(args[3].text) ?? 0),
                "secretEmpty": .bool(secretText.isEmpty), "secretParsed": .bool(!secretText.isEmpty),
                "addressParsed": .bool(!args[2].text.isEmpty), "convertedAddressValid": .bool(true),
                "convertedSecretValid": .bool(secretText != "zz"), "changed": .bool(true),
            ])])
        }
        libraries.implementAction("proxy.clearSecrets") { _, _ in calls.append("clearSecrets"); secretText = "" }
        libraries.implementAction("proxy.save") { args, call in calls.append("save:" + joined(args)); call.send("saved", []) }
        libraries.implementAction("proxy.copyLink") { args, _ in calls.append("copy:" + joined(args)) }
        for name in ["ui.shake", "ui.toast", "ui.alert", "navigate.back"] {
            libraries.implementAction(name) { args, _ in calls.append(name + ":" + (args.first?.text ?? "")) }
        }
        libraries.implementAction("ui.confirm") { args, call in calls.append("confirm:" + args[0].text); call.send(args[0].text, []) }
        let doc = try Document(data: LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: ["host": .string("1.2.3.4"), "port": .string("1080"), "username": .string("u")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        func settle() { drainMainQueue() }
        XCTAssertEqual(runtime.value(of: "hasPassword"), .bool(false))
        XCTAssertNil(runtime.value(of: "secret"))
        XCTAssertNil(runtime.value(of: "password"))
        XCTAssertNil(runtime.value(of: "original"))
        XCTAssertTrue(runtime.handle("input", [.string("port"), .string("10a8,0")]))
        XCTAssertEqual(runtime.value(of: "port"), .string("1080"))
        XCTAssertEqual(runtime.value(of: "username"), .string("u"))
        XCTAssertEqual(runtime.value(of: "hasPassword"), .bool(true))
        XCTAssertTrue(runtime.handle("input", [.string("password"), .int(6)]))
        XCTAssertEqual(runtime.value(of: "edits"), .int(1))
        try tap("copy")
        try tap("mtp")
        XCTAssertEqual(runtime.value(of: "kind"), .string("mtp"))
        XCTAssertEqual(runtime.value(of: "username"), .null)
        XCTAssertEqual(runtime.value(of: "hasPassword"), .bool(false))
        XCTAssertTrue(runtime.handle("done"))
        settle()
        XCTAssertEqual(calls, ["copy:socks5,1.2.3.4,1080,u,true", "ui.toast:Share.Link.Copied", "clearSecrets", "ui.shake:secret"])
        calls = []
        secretText = "zz"
        XCTAssertTrue(runtime.handle("done"))
        settle()
        XCTAssertEqual(calls, ["ui.alert:ProxySettings.IncorrectSecret"])
        calls = []
        secretText = "ee00"
        XCTAssertTrue(runtime.handle("done"))
        settle()
        XCTAssertEqual(calls, ["save:mtp,1.2.3.4,1080,,false", "navigate.back:"])
        calls = []
        try tap("web")
        XCTAssertEqual(runtime.value(of: "port"), .string("443"))
        runtime.set("host", .string(""))
        XCTAssertTrue(runtime.handle("done"))
        settle()
        XCTAssertEqual(calls, ["clearSecrets", "ui.shake:host", "ui.shake:secret"])
        calls = []
        runtime.set("host", .string("w.example"))
        secretText = "dd00"
        XCTAssertTrue(runtime.handle("done"))
        settle()
        XCTAssertEqual(calls, ["confirm:saveWeb", "save:web,w.example,443,,false", "navigate.back:"])
    }

    func testProxyEditorLegacyEntriesOrderL10nKeysLimitsAndQRCode() throws {
        let text = try source("proxy.edit")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("proxy.preview") { args, _, update in
            let kind = args[0].text
            let host = args[1].text
            let port = args[2].text
            let hasSecret = (args[5].asInt ?? 0) > 0
            if host.isEmpty || (kind != "web" && port.isEmpty) || (kind != "socks5" && !hasSecret) {
                update(.record(["qr": .string("")]))
            } else {
                update(.record(["qr": .string("proxyqr:draft:\(kind):\(host):\(kind == "web" ? "443" : port)")]))
            }
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.proxy.server"))
        XCTAssertEqual(doc.meta["done"], .string("Navigation.Done"))
        XCTAssertEqual(doc.meta["priority"], .string("medium"))

        func make(_ state: [String: Value]) -> LoomRuntime {
            let runtime = LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }
        func ids(_ runtime: LoomRuntime) -> [String] {
            var out: [String] = []
            runtime.root.forEachDescendant { if !$0.style.id.isEmpty { out.append($0.style.id) } }
            return out
        }
        func texts(_ runtime: LoomRuntime) -> [String] {
            var out: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { out.append($0.style.text) } }
            return out
        }
        func fields(_ runtime: LoomRuntime) -> [(id: String, placeholder: String, limit: Int, secure: Bool)] {
            var out: [(id: String, placeholder: String, limit: Int, secure: Bool)] = []
            runtime.root.forEachDescendant {
                if $0.kind == .textField { out.append(($0.style.id, $0.style.placeholder, $0.style.limit, $0.style.secure)) }
            }
            return out
        }
        func checkedKind(_ runtime: LoomRuntime) -> [String] {
            var out: [String] = []
            func visit(_ e: Element, _ row: String?) {
                let row = e.style.id.isEmpty ? row : e.style.id
                if e.kind == .image, e.style.image == "check", !e.style.hidden, let row { out.append(row) }
                e.children.forEach { visit($0, row) }
            }
            visit(runtime.root, nil)
            return out
        }
        func qrImage(_ runtime: LoomRuntime) -> Element? {
            var found: Element?
            runtime.root.forEachDescendant {
                if found == nil && $0.kind == .image && $0.style.image.hasPrefix("proxyqr:") { found = $0 }
            }
            return found
        }

        let newSocks = make(["kind": .string("socks5")])
        XCTAssertEqual(ids(newSocks), ["mtp", "socks5", "web", "host", "port", "username", "password"])
        XCTAssertEqual(texts(newSocks), [
            "PROXYSETTINGS.TYPE",
            "ProxySettings.MTP",
            "ProxySettings.Socks5",
            "ProxySettings.WEB",
            "PROXYSETTINGS.CONNECTIONHEADER",
            "ProxySettings.CredentialsHeader",
        ])
        XCTAssertEqual(checkedKind(newSocks), ["socks5"])
        let newFields = fields(newSocks)
        XCTAssertEqual(newFields.map(\.id), ["host", "port", "username", "password"])
        XCTAssertEqual(newFields.map(\.placeholder), ["ProxySettings.Server", "ProxySettings.Port", "ProxySettings.Username", "ProxySettings.Password"])
        XCTAssertEqual(newFields.map(\.limit), [400, 10, 255, 255])
        XCTAssertEqual(newFields.map(\.secure), [false, false, false, true])
        XCTAssertNil(qrImage(newSocks))

        let socks = make(["kind": .string("socks5"), "host": .string("185.12.40.7"), "port": .string("1080"), "username": .string("alice"), "hasPassword": .bool(true), "edits": .int(1)])
        XCTAssertEqual(ids(socks), ["mtp", "socks5", "web", "host", "port", "username", "password", "copy"])
        XCTAssertEqual(texts(socks), [
            "PROXYSETTINGS.TYPE",
            "ProxySettings.MTP",
            "ProxySettings.Socks5",
            "ProxySettings.WEB",
            "PROXYSETTINGS.CONNECTIONHEADER",
            "ProxySettings.CredentialsHeader",
            "ProxySettings.CopyLink",
            "ProxySettings.QR.Text",
        ])
        let qr = try XCTUnwrap(qrImage(socks))
        XCTAssertEqual(qr.style.image, "proxyqr:draft:socks5:185.12.40.7:1080")
        XCTAssertEqual(qr.style.width, 256)
        XCTAssertEqual(qr.style.height, 266)
        XCTAssertEqual(qr.style.accessibilityLabel, "VoiceOver.Common.QRCode")
        XCTAssertEqual(qr.style.accessibilityRole, "image")

        let mtp = make(["kind": .string("mtp"), "host": .string("proxy.example.org"), "port": .string("443"), "edits": .int(1)])
        XCTAssertEqual(ids(mtp), ["mtp", "socks5", "web", "host", "port", "secret", "copy"])
        XCTAssertEqual(checkedKind(mtp), ["mtp"])
        XCTAssertEqual(texts(mtp), [
            "PROXYSETTINGS.TYPE",
            "ProxySettings.MTP",
            "ProxySettings.Socks5",
            "ProxySettings.WEB",
            "PROXYSETTINGS.CONNECTIONHEADER",
            "ProxySettings.Mtp.Sponsor",
            "ProxySettings.CopyLink",
            "ProxySettings.QR.Text",
        ])
        let mtpFields = fields(mtp)
        XCTAssertEqual(mtpFields.map(\.id), ["host", "port", "secret"])
        XCTAssertEqual(mtpFields.map(\.placeholder), ["ProxySettings.Server", "ProxySettings.Port", "ProxySettings.Secret"])
        XCTAssertEqual(mtpFields.map(\.limit), [400, 10, 255])
        XCTAssertEqual(mtpFields.map(\.secure), [false, false, false])

        let web = make(["kind": .string("web"), "host": .string("web.example.net/tg"), "edits": .int(1)])
        XCTAssertEqual(ids(web), ["mtp", "socks5", "web", "host", "secret", "copy"])
        XCTAssertEqual(checkedKind(web), ["web"])
        XCTAssertEqual(texts(web), [
            "PROXYSETTINGS.TYPE",
            "ProxySettings.MTP",
            "ProxySettings.Socks5",
            "ProxySettings.WEB",
            "PROXYSETTINGS.CONNECTIONHEADER",
            "ProxySettings.Web.FixedPort",
            "ProxySettings.CopyLink",
            "ProxySettings.QR.Text",
        ])
        let webFields = fields(web)
        XCTAssertEqual(webFields.map(\.id), ["host", "secret"])
        XCTAssertEqual(webFields.map(\.placeholder), ["ProxySettings.Server", "ProxySettings.Secret"])
        XCTAssertEqual(webFields.map(\.limit), [400, 255])
        XCTAssertEqual(webFields.map(\.secure), [false, true])

        let edit = make(["savedKind": .string("socks5"), "kind": .string("socks5"), "host": .string("10.0.0.2"), "port": .string("9050"), "username": .string("bob")])
        XCTAssertEqual(ids(edit), ["host", "port", "username", "password", "copy"])
        XCTAssertEqual(texts(edit), [
            "PROXYSETTINGS.CONNECTIONHEADER",
            "ProxySettings.CredentialsHeader",
            "ProxySettings.CopyLink",
            "ProxySettings.QR.Text",
        ])
    }
}

final class LiteModeFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testLiteModeRowsCallTheLibraryAndDisabledRowsShowTheAlert() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.litemode.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var enabled = false
        libraries.implementSource("liteMode.state") { _, _, update in
            update(.record(["enabled": .bool(enabled), "lowBattery": .int(30), "liquidGlass": .bool(true), "liquidGlassAvailable": .bool(true), "keys": .list([.record(["key": .string("video"), "on": .bool(true)]), .record(["key": .string("gif"), "on": .bool(false)])])]))
            return {}
        }
        for name in ["liteMode.toggle", "liteMode.toggleLiquidGlass"] {
            libraries.implementAction(name) { _, _ in calls.append(name) }
        }
        libraries.implementAction("liteMode.toggleKey") { args, _ in calls.append("toggleKey:" + args[0].text) }
        libraries.implementAction("liteMode.setLowBattery") { args, _ in calls.append("setLowBattery:" + args[0].text) }
        libraries.implementAction("ui.toast") { args, _ in calls.append("toast:" + args[0].text) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "LiteMode.Title")
        XCTAssertEqual(doc.meta["analytics"], .string("settings.power_saving"))
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "lite mode actions need app trust")
        func tap(_ id: String) throws {
            let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            let row = try XCTUnwrap(found, id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        for id in ["enabled", "liquidGlass", "video", "gif"] {
            try tap(id)
        }
        enabled = true
        for id in ["enabled", "liquidGlass", "gif"] {
            try tap(id)
        }
        XCTAssertEqual(calls, ["liteMode.toggle", "liteMode.toggleLiquidGlass", "toggleKey:video", "toggleKey:gif", "liteMode.toggle", "toast:LiteMode.DisableAlert", "toast:LiteMode.DisableAlert"])
    }

    func testLiteModeMatchesLegacyKeysIconsSliderAndOrder() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.litemode.loom"), encoding: .utf8)
        let keys = ["video", "gif", "stickers", "emoji", "emoji_effects", "animations", "blur", "menu_animations"]
        let libraries = LoomTelegramLibraries.registry()
        var setState: ((Value) -> Void)?
        func makeState(enabled: Bool, lowBattery: Int, liquidGlassAvailable: Bool) -> Value {
            .record([
                "enabled": .bool(enabled),
                "lowBattery": .int(lowBattery),
                "liquidGlass": .bool(true),
                "liquidGlassAvailable": .bool(liquidGlassAvailable),
                "keys": .list(keys.enumerated().map { .record(["key": .string($0.element), "on": .bool($0.offset % 3 != 1)]) }),
            ])
        }
        libraries.implementSource("liteMode.state") { _, _, update in
            setState = update
            update(makeState(enabled: false, lowBattery: 30, liquidGlassAvailable: true))
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let env = DefaultEnvironment(strings: ["LiteMode.LowPower.Info": "LiteMode.LowPower.Info:%1$@"])
        let runtime = LoomRuntime(document: doc, environment: env, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        func collect(_ match: (Element) -> Bool) -> [Element] {
            var out: [Element] = []
            func visit(_ element: Element) {
                if match(element) { out.append(element) }
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return out
        }
        let expectedKeyTexts = keys.flatMap { ["LiteMode.Key.\($0).Title", "LiteMode.Key.\($0).Info"] }
        XCTAssertEqual(collect { $0.kind == .text }.map(\.style.text), [
            "LiteMode.EnableText",
            "LiteMode.Info",
            "LiteMode.LowPower",
            "LiteMode.LowPower.Info:30",
            "LiteMode.Key.liquidGlass.Title",
            "LiteMode.Key.liquidGlass.Info",
        ] + expectedKeyTexts)
        XCTAssertEqual(collect { !$0.style.id.isEmpty }.map(\.style.id), ["enabled", "liquidGlass"] + keys)
        XCTAssertEqual(collect { $0.kind == .image }.map(\.style.image), keys.map { "icon.liteMode." + $0 })
        let slider = try XCTUnwrap(collect { $0.kind == .stepSlider }.first)
        XCTAssertEqual(slider.style.stepCount, 10)
        XCTAssertEqual(slider.style.value, 2)
        XCTAssertFalse(try XCTUnwrap(collect { $0.style.id == "liquidGlass" }.first).style.disabled)
        XCTAssertFalse(try XCTUnwrap(collect { $0.style.id == "video" }.first).style.disabled)

        setState?(makeState(enabled: true, lowBattery: 100, liquidGlassAvailable: false))
        _ = runtime.flush()
        XCTAssertEqual(collect { $0.kind == .text }.map(\.style.text), [
            "LiteMode.EnableText",
            "LiteMode.Info",
            "LiteMode.LowPower",
            "LiteMode.LowPower.InfoFull",
        ] + expectedKeyTexts)
        XCTAssertEqual(collect { !$0.style.id.isEmpty }.map(\.style.id), ["enabled"] + keys)
        XCTAssertEqual(try XCTUnwrap(collect { $0.kind == .stepSlider }.first).style.value, 9)
        XCTAssertFalse(try XCTUnwrap(collect { $0.style.id == "enabled" }.first).style.disabled)
        XCTAssertTrue(try XCTUnwrap(collect { $0.style.id == "video" }.first).style.disabled)
    }
}

final class ReactionNotificationsFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    func testReactionNotificationsRunThroughTheNotificationsLibrary() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.reactionnotifications.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let modules = LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent())
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var messages = "contacts"
        libraries.implementSource("notifications.reactions") { _, _, update in
            update(.record(["loaded": true, "messages": .string(messages), "hideSender": "show", "sound": "modern.0"]))
            return {}
        }
        libraries.implementAction("notifications.setReactions") { args, _ in calls.append("set:" + args[0].text) }
        libraries.implementAction("notifications.toggleReactionSender") { _, _ in calls.append("sender") }
        libraries.implementAction("notifications.reactionSound") { _, _ in calls.append("sound") }
        libraries.implementAction("ui.reveal") { args, _ in calls.append("reveal:" + args[0].text) }
        libraries.implementAction("ui.menu") { args, call in
            let items = (args[1].asList ?? []).map { item -> String in
                guard case let .record(r) = item else { return "" }
                return (r["id"]?.text ?? "") + (r["icon"] != nil ? "*" : "")
            }
            calls.append("menu:" + items.joined(separator: ","))
            call.send(args[0].text, [.string("everyone")])
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: modules).encoded())
        XCTAssertEqual(doc.title, "NotificationSettings.Reactions")
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user, modules: modules), "notification settings need app trust")
        func run(_ state: [String: Value] = [:]) -> LoomRuntime {
            let runtime = LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }
        func tap(_ id: String) throws {
            let runtime = run()
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            let row = try XCTUnwrap(found, id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            drainMainQueue()
        }
        try tap("messages")
        try tap("showSender")
        try tap("sound")
        try tap("from")
        messages = "nobody"
        try tap("messages")
        var ids: [String] = []
        run().root.forEachDescendant { if !$0.style.id.isEmpty { ids.append($0.style.id) } }
        XCTAssertEqual(ids, ["messages"], "From and Options hide while reactions are off")
        XCTAssertTrue(run(["focus": .string("sound")]).handle("appear"))
        XCTAssertEqual(calls, ["set:nobody", "sender", "sound", "menu:everyone,contacts*", "set:everyone", "set:contacts", "reveal:sound"])
    }
}

final class AIProfileFlowTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    private func document(_ id: String, _ libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let text = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/\(id).loom"), encoding: .utf8)
        XCTAssertThrowsError(try LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user, modules: aiAssistantLoomModules), "aiProfile functions need app trust")
        return try Document(data: LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
    }

    private func find(_ id: String, in root: Element) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(root)
        return found
    }

    private final class Recorder {
        var calls: [String] = []
        var replies: [Value] = []
        var menus: [Int] = []
        var pending: [(LoomCall, String, [Value])] = []

        func drain(_ runtime: LoomRuntime) {
            while !pending.isEmpty {
                let (call, event, args) = pending.removeFirst()
                call.send(event, args)
                drainMainQueue(passes: 1)
                _ = runtime.flush()
            }
        }
    }

    private func stubs(_ recorder: Recorder, _ names: [String]) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        for name in names {
            libraries.implementAction(name) { args, _ in
                recorder.calls.append(name.replacingOccurrences(of: "aiProfile.", with: "") + ":" + args.map { value -> String in
                    if let list = value.asList { return "[" + list.map { $0.text }.joined(separator: ",") + "]" }
                    return value.text
                }.joined(separator: ","))
            }
        }
        libraries.implementAction("ui.menu") { args, call in
            recorder.menus.append(args.count > 1 ? (args[1].asList ?? []).count : 0)
            if !recorder.replies.isEmpty { recorder.pending.append((call, args[0].text, [recorder.replies.removeFirst()])) }
        }
        libraries.implementAction("ui.confirm") { args, call in
            recorder.calls.append("confirm")
            recorder.pending.append((call, args[0].text, []))
        }
        return libraries
    }

    func testProfileCloseFinishesTheScreen() throws {
        let libraries = LoomTelegramLibraries.registry()
        var results: [[Value]] = []
        libraries.implementAction("ui.done") { args, _ in results.append(args) }
        for id in ["ai.chat.profile", "ai.group.profile", "ai.agent.profile"] {
            let runtime = LoomRuntime(document: try document(id, libraries), libraries: libraries, trust: .app)
            XCTAssertTrue(runtime.handle("close"), id)
        }
        XCTAssertEqual(results.count, 3)
        XCTAssertTrue(results.allSatisfy { $0.isEmpty })
    }

    func testChatProfileRowsAndMenusCallTheLibrary() throws {
        let recorder = Recorder()
        let libraries = stubs(recorder, ["aiProfile.renameChat", "aiProfile.openChat", "aiProfile.deleteChat", "aiProfile.setPinned", "aiProfile.setChatList", "aiProfile.move", "aiProfile.newProject", "aiProfile.openAgent", "aiProfile.addAgent", "aiProfile.removeAgent"])
        var cancelled = 0
        libraries.implementSource("aiProfile.chat") { args, _, update in
            XCTAssertEqual(args.first?.asInt, 7)
            update(.record(["ready": .bool(true), "title": .string("Trip"), "mainTitle": .string("General"), "main": .bool(false), "project": .string("Travel"),
                            "projects": .list([.record(["title": .string("Travel"), "id": .string("Travel"), "current": .bool(true)]), .record(["title": .string("Work"), "id": .string("Work"), "current": .bool(false)])]),
                            "pinned": .bool(false), "chatList": .bool(true), "peer": .bool(true),
                            "agents": .list([.record(["id": .int(1), "name": .string("Researcher"), "detail": .string(""), "avatar": .string("agentAvatar:🦉:2:1:1")])]),
                            "candidates": .list([.record(["title": .string("Editor"), "id": .int(3)])]), "known": .int(2)]))
            return { cancelled += 1 }
        }
        var runtime: LoomRuntime? = LoomRuntime(document: try document("ai.chat.profile", libraries), initialState: ["id": .int(7)], libraries: libraries, trust: .app)
        runtime!.activateSources()
        _ = runtime!.flush()
        func tap(_ id: String) throws {
            let e = try XCTUnwrap(find(id, in: runtime!.root), id)
            runtime!.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
            _ = runtime!.flush()
            recorder.drain(runtime!)
        }
        func menu(_ id: String) throws {
            let e = try XCTUnwrap(find(id, in: runtime!.root), id)
            runtime!.perform(action: try XCTUnwrap(e.style.onMenu, id), on: e)
            _ = runtime!.flush()
            recorder.drain(runtime!)
        }
        try tap("action.bubble.left.fill")
        try tap("action.pencil")
        recorder.replies = [.string("pin"), .string("delete")]
        try tap("action.ellipsis")
        try tap("action.ellipsis")
        try tap("title")
        recorder.replies = [.string("__new"), .string("Work"), .string("__none")]
        try tap("project")
        try tap("project")
        try tap("project")
        try tap("pinned")
        try tap("chatList")
        try tap("agent.1")
        recorder.replies = [.string("remove")]
        try menu("agent.1")
        recorder.replies = [.int(3)]
        try tap("addAgent")
        try tap("delete")
        XCTAssertEqual(recorder.calls, ["openChat:7", "renameChat:7", "setPinned:7,true", "confirm", "deleteChat:7", "renameChat:7", "newProject:7", "move:7,Work", "move:7,", "setPinned:7,true", "setChatList:7,false", "openAgent:1", "confirm", "removeAgent:7,1", "addAgent:7,3", "confirm", "deleteChat:7"])
        XCTAssertEqual(recorder.menus, [3, 3, 3, 3, 3, 1, 1])
        runtime = nil
        XCTAssertEqual(cancelled, 1)
    }

    func testMainChatHasNoProjectOrDeleteAndEmptyPeerDisablesAdd() throws {
        let recorder = Recorder()
        let libraries = stubs(recorder, ["aiProfile.addAgent"])
        libraries.implementSource("aiProfile.chat") { _, _, update in
            update(.record(["ready": .bool(true), "title": .string("General"), "mainTitle": .string("General"), "main": .bool(true), "project": .string(""), "projects": .list([]), "pinned": .bool(true), "chatList": .bool(false), "peer": .bool(true), "agents": .list([]), "candidates": .list([]), "known": .int(0)]))
            return {}
        }
        let runtime = LoomRuntime(document: try document("ai.chat.profile", libraries), initialState: ["id": .int(0)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertNil(find("project", in: runtime.root))
        XCTAssertNil(find("delete", in: runtime.root))
        let add = try XCTUnwrap(find("addAgent", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(add.style.onTap), on: add)
        XCTAssertEqual(recorder.menus, [])
        recorder.replies = [.string("pin")]
        let more = try XCTUnwrap(find("action.ellipsis", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(more.style.onTap), on: more)
        XCTAssertEqual(recorder.menus, [1])
    }

    func testGroupProfileEditsMembersAndSettings() throws {
        let recorder = Recorder()
        let libraries = stubs(recorder, ["aiProfile.renameGroup", "aiProfile.openGroupChat", "aiProfile.deleteGroup", "aiProfile.setMembers", "aiProfile.setDiscuss", "aiProfile.setSummary", "aiProfile.setGroupChatList", "aiProfile.openMember", "aiProfile.reloadGroup"])
        var saving = false
        var push: ((Value) -> Void)?
        func record() -> Value {
            func member(_ id: Int, _ name: String, _ known: Bool, _ asLead: [Int], _ without: [Int]) -> Value {
                .record(["id": .int(id), "name": .string(name), "role": .string(""), "avatar": .string(known ? "agentAvatar:🦊:4:0:1" : ""), "known": .bool(known), "asLead": .list(asLead.map { .int($0) }), "without": .list(without.map { .int($0) })])
            }
            return .record(["ready": .bool(true), "name": .string("Crew"), "names": .string("A, B"), "avatar": .string("agentAvatar:🚀:7:2:1"),
                            "members": .list([member(1, "A", true, [1, 2, 9], [2, 9]), member(2, "B", true, [2, 1, 9], [1, 9]), member(9, "", false, [9, 1, 2], [1, 2])]),
                            "ids": .list([.int(1), .int(2), .int(9)]), "candidates": .list([.record(["title": .string("C"), "id": .int(3)])]), "maximum": .int(8),
                            "discuss": .bool(true), "summary": .bool(false), "saving": .bool(saving), "chat": .bool(false), "chatList": .bool(false)])
        }
        libraries.implementSource("aiProfile.group") { _, _, update in
            push = update
            update(record())
            return {}
        }
        let runtime = LoomRuntime(document: try document("ai.group.profile", libraries), initialState: ["id": .int(4)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        func tap(_ id: String) throws {
            let e = try XCTUnwrap(find(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
            _ = runtime.flush()
            recorder.drain(runtime)
        }
        func menu(_ id: String) throws {
            let e = try XCTUnwrap(find(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(e.style.onMenu, id), on: e)
            _ = runtime.flush()
            recorder.drain(runtime)
        }
        XCTAssertNil(find("action.bubble.left.fill", in: runtime.root), "no Message without a chat")
        try tap("member.1")
        try tap("member.9")
        recorder.replies = [.string("lead")]
        try menu("member.2")
        recorder.replies = [.string("remove")]
        try menu("member.2")
        recorder.replies = [.string("remove")]
        try menu("member.1")
        recorder.replies = [.int(3)]
        try tap("addMember")
        try tap("discuss")
        try tap("summary")
        try tap("chatList")
        recorder.replies = [.string("rename"), .string("delete")]
        try tap("action.ellipsis")
        try tap("action.ellipsis")
        _ = runtime.handle("reappear")
        recorder.drain(runtime)
        saving = true
        push?(record())
        _ = runtime.flush()
        try tap("discuss")
        XCTAssertEqual(recorder.calls, ["openMember:4,1", "setMembers:4,[2,1,9]", "setMembers:4,[1,9]", "setMembers:4,[2,9]", "setMembers:4,[1,2,9,3]", "setDiscuss:4,false", "setSummary:4,true", "setGroupChatList:4,true", "renameGroup:4", "confirm", "deleteGroup:4", "reloadGroup:4"])
        XCTAssertEqual(recorder.menus, [3, 3, 1, 1, 3, 3])
    }
}
