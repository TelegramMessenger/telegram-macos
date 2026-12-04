import Foundation
import CoreGraphics
import LoomCore
import LoomCompiler
import LoomTelegram

let proportionalDigits = ProcessInfo.processInfo.environment["HOT_PROP"] != nil

final class StubMeasurer: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        var n = CGFloat(element.style.text.utf8.count) * 7
        if proportionalDigits {
            for b in element.style.text.utf8 where b >= 48 && b <= 57 { n += CGFloat(b % 3) }
        }
        if n <= maxWidth { return CGSize(width: n, height: 17) }
        let lines = (n / max(1, maxWidth)).rounded(.up)
        return CGSize(width: maxWidth, height: 17 * lines)
    }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
}

func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

func median(_ v: [Double]) -> Double {
    let s = v.sorted()
    return s.isEmpty ? 0 : s[s.count / 2]
}

func instructions() -> UInt64 {
    var info = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return r == 0 ? info.ri_instructions : 0
}

let useInstructions = ProcessInfo.processInfo.environment["INSTR"] != nil

func measure(_ reps: Int, _ body: () -> Void) -> Double {
    var samples: [Double] = []
    for _ in 0..<reps {
        if useInstructions {
            let i0 = instructions()
            body()
            samples.append(Double(instructions() - i0) / 1000)
        } else {
            let t0 = now()
            body()
            samples.append(Double(now() - t0) / 1000)
        }
    }
    return median(samples)
}

let root = ProcessInfo.processInfo.environment["LOOM_ROOT"] ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
let args = CommandLine.arguments
let only = args.count > 1 ? args[1] : "all"
var cachedFiles: [URL]?
let perScreen = ProcessInfo.processInfo.environment["PER_SCREEN"] != nil
let rounds = Int(ProcessInfo.processInfo.environment["ROUNDS"] ?? "") ?? 1
let size = CGSize(width: 420, height: 720)

func clearDirty(_ r: UpdateResult, _ rt: LoomRuntime) {
    for e in r.changed { rt.clearDirty(e) }
}

func clearAll(_ e: Element) {
    e.dirty = []
    e.touched = false
    for c in e.children { clearAll(c) }
}

func screenSourceFolders() -> [URL] {
    let fm = FileManager.default
    let packages = URL(fileURLWithPath: root).appendingPathComponent("packages")
    guard let names = try? fm.contentsOfDirectory(atPath: packages.path).sorted() else { return [] }
    var folders: [URL] = []
    for name in names {
        let sources = packages.appendingPathComponent(name).appendingPathComponent("Sources")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sources.path, isDirectory: &isDir), isDir.boolValue else { continue }
        let direct = sources.appendingPathComponent("Loom")
        if fm.fileExists(atPath: direct.path, isDirectory: &isDir), isDir.boolValue {
            folders.append(direct)
        }
        if let targets = try? fm.contentsOfDirectory(atPath: sources.path).sorted() {
            for target in targets where target != "Loom" {
                let nested = sources.appendingPathComponent(target).appendingPathComponent("Loom")
                if fm.fileExists(atPath: nested.path, isDirectory: &isDir), isDir.boolValue {
                    folders.append(nested)
                }
            }
        }
    }
    return folders
}

func collectLoomb(in directory: URL) -> [URL] {
    let fm = FileManager.default
    var out: [URL] = []
    let e = fm.enumerator(at: directory, includingPropertiesForKeys: nil)
    while let u = e?.nextObject() as? URL {
        if u.path.contains("/.build/") || u.path.contains("/.cache/") { continue }
        if u.pathExtension == "loomb" { out.append(u) }
    }
    return out
}

func compilePackageScreens() -> [URL] {
    if let prebuilt = ProcessInfo.processInfo.environment["LOOM_SCREENS_DIR"], !prebuilt.isEmpty {
        return collectLoomb(in: URL(fileURLWithPath: prebuilt))
    }
    LoomHostProfile.current = .telegram
    let prelude = LoomPrelude.telegram
    let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    let identity = LoomScreenBuild.identity(tool: tool, prelude: prelude)
    let outRoot = ProcessInfo.processInfo.environment["LOOM_SCREENS_OUT"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        ?? FileManager.default.temporaryDirectory.appendingPathComponent("loom-corebench-screens")
    let packagesPrefix = URL(fileURLWithPath: root).appendingPathComponent("packages").path + "/"
    var preparedPrelude: LoomCompiler.PreparedPrelude?
    var preparedLibraries: LoomLibraries?
    var out: [URL] = []
    for folder in screenSourceFolders() {
        let rel = folder.path.hasPrefix(packagesPrefix) ? String(folder.path.dropFirst(packagesPrefix.count)) : folder.lastPathComponent
        let output = outRoot.appendingPathComponent(rel)
        let cache = outRoot.appendingPathComponent(".cache").appendingPathComponent(rel.replacingOccurrences(of: "/", with: "_"))
        _ = LoomScreenBuild.buildFolder(
            source: folder,
            output: output,
            cache: cache,
            identity: identity,
            prelude: {
                if let preparedPrelude { return preparedPrelude }
                let built = try LoomCompiler.PreparedPrelude(prelude)
                preparedPrelude = built
                return built
            },
            libraries: {
                if let preparedLibraries { return preparedLibraries }
                let built = LoomTelegramLibraries.registry()
                preparedLibraries = built
                return built
            },
            log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        )
        out += collectLoomb(in: output)
    }
    return out
}

func screenFiles() -> [URL] {
    if let cachedFiles { return cachedFiles }
    let demos = URL(fileURLWithPath: root).appendingPathComponent("tools/loom-lab/demos/binary")
    let out = (compilePackageScreens() + collectLoomb(in: demos)).sorted { $0.path < $1.path }
    cachedFiles = out
    return out
}

func updateValue(_ v: Value, _ k: Int) -> Value? {
    switch v {
    case let .bool(b): return .bool(k % 2 == 0 ? !b : b)
    case let .int(i): return .int(i + k + 1)
    case let .double(d): return .double(d + Double(k + 1))
    case let .string(s): return .string(s + String(k))
    default: return nil
    }
}

func benchScreens() {
    let files = screenFiles()
    var tDecode = 0.0, tInst = 0.0, tLayout = 0.0, tUpdate = 0.0
    var count = 0
    for url in files {
        guard let data = try? Data(contentsOf: url), let doc = try? Document(data: data, limits: .bundled) else { continue }
        count += 1
        tDecode += measure(30) { _ = try? Document(data: data, limits: .bundled) }
        tInst += measure(30) { _ = LoomRuntime(document: doc, trust: .app) }
        if perScreen {
            let rt = LoomRuntime(document: doc, trust: .app)
            print(String(format: "%@ inst %.1f evals %d elements %d", url.lastPathComponent, measure(30) { _ = LoomRuntime(document: doc, trust: .app) }, rt.stats.evaluations, rt.stats.elements))
        }
        tLayout += measure(30) {
            let rt = LoomRuntime(document: doc, trust: .app)
            let le = LayoutEngine(measurer: StubMeasurer())
            le.layout(rt.root, in: size)
        }
        let rt = LoomRuntime(document: doc, trust: .app)
        let le = LayoutEngine(measurer: StubMeasurer())
        le.layout(rt.root, in: size)
        clearAll(rt.root)
        if let slot = doc.state.indices.first(where: { updateValue(doc.state[$0].initial, 0) != nil }) {
            var k = 0
            tUpdate += measure(60) {
                if let v = updateValue(rt.slots[slot], k) { rt.set(slot: slot, v) }
                k += 1
                let r = rt.flush()
                if r.needsLayout { le.layout(rt.root, in: size) }
                clearDirty(r, rt)
            }
        }
    }
    print(String(format: "screens(%d): decode %.1f us, instantiate %.1f us, inst+layout %.1f us, update %.1f us", count, tDecode, tInst, tLayout, tUpdate))
}

func contactsDoc(_ name: String, rows: Int) -> Document {
    var s = try! String(contentsOfFile: root + "/tools/loom-lab/demos/" + name, encoding: .utf8)
    s = s.replacingOccurrences(of: "state count = 10000", with: "state count = \(rows)")
    s = s.replacingOccurrences(of: "range(10000)", with: "range(\(rows))")
    return try! Document(data: LoomCompiler.compile(s).encoded())
}

func hostRecords(_ rows: Int) -> [Value] {
    (0..<rows).map { i in
        .record(["id": .int(i), "name": .string("Contact number \(i)"), "online": .bool(i % 2 == 0), "letter": .string(i % 26 == 0 ? "A" : "U"), "tint": .int(i % 3), "status": .string(i % 2 == 0 ? "online" : "last seen recently")])
    }
}

func benchList(_ name: String, records: Bool) {
    let rows = 10_000
    let doc = contactsDoc(name, rows: rows)
    let initial: [String: Value] = records ? ["items": .list(hostRecords(rows))] : [:]
    let window = 40
    func open() -> (LoomRuntime, LayoutEngine, Element) {
        let rt = LoomRuntime(document: doc, initialState: initial, trust: .app)
        let fe = rt.lazyForEaches[0]
        for i in 0..<window { rt.realize(fe, row: i) }
        let le = LayoutEngine(measurer: StubMeasurer())
        le.layout(rt.root, in: size)
        return (rt, le, fe)
    }
    let tOpen = measure(15) { _ = open() }
    let (rt, le, fe) = open()
    clearAll(rt.root)
    var k = 0
    let tSelect = measure(200) {
        rt.set("selected", .int(k % window))
        k += 1
        let r = rt.flush()
        if r.needsLayout { le.layout(rt.root, in: size) }
        clearDirty(r, rt)
    }
    var top = 0
    let tScroll = measure(2000) {
        if top + window >= rows - 1 {
            for i in top..<(top + window) { rt.unrealize(fe, row: i) }
            top = 0
            for i in 0..<window { rt.realize(fe, row: i) }
        } else {
            rt.unrealize(fe, row: top)
            rt.realize(fe, row: top + window)
            top += 1
        }
        let r = rt.flush()
        if r.needsLayout { le.layout(rt.root, in: size) }
        clearDirty(r, rt)
    }
    _ = rt.moveRow(fe, from: 0, to: 1)
    clearDirty(rt.flush(), rt)
    var low = top
    let tReordered = measure(500) {
        if low + window >= rows - 1 {
            for i in low..<(low + window) { rt.unrealize(fe, row: i) }
            low = 0
            for i in 0..<window { rt.realize(fe, row: i) }
        } else {
            rt.unrealize(fe, row: low)
            rt.realize(fe, row: low + window)
            low += 1
        }
        let r = rt.flush()
        if r.needsLayout { le.layout(rt.root, in: size) }
        clearDirty(r, rt)
    }
    var tEdit = 0.0
    if records {
        var items = rt.slots[doc.slot(named: "items")!].asList!
        var j = 0
        tEdit = measure(200) {
            if case var .record(r) = items[j % window] {
                r["name"] = .string("Edited \(j)")
                items[j % window] = .record(r)
            }
            j += 1
            rt.set("items", .list(items))
            let r = rt.flush()
            if r.needsLayout { le.layout(rt.root, in: size) }
            clearDirty(r, rt)
        }
    }
    print(String(format: "%@: open %.1f us, select %.2f us, scroll step %.2f us, reordered scroll step %.2f us, edit one %.2f us", name, tOpen, tSelect, tScroll, tReordered, tEdit))
}

func benchVM() {
    let doc = try! Document(data: LoomCompiler.compile("""
    state n = 3
    state name = "Alice"
    state items = []
    VStack {
        for it in items {
            Text("\\(it.name) — \\(it.status) \\(n + it.id * 2)").color(it.online ? .accent : .secondary)
            Text(it.id % 2 == 0 ? upper(it.letter) : lower(it.letter))
        }
    }
    """).encoded())
    let items = hostRecords(2000)
    let tEval = measure(10) {
        let rt = LoomRuntime(document: doc, initialState: ["items": .list(items)], lazy: false, trust: .app)
        _ = rt.root
    }
    print(String(format: "vm: 2000-row eager instantiate %.1f us", tEval))
}

func compiled(_ source: String) -> Document {
    try! Document(data: LoomCompiler.compile(source).encoded())
}

let hotRepeat = Int(ProcessInfo.processInfo.environment["HOT_REPEAT"] ?? "") ?? 1

let hotSplit = ProcessInfo.processInfo.environment["HOT_SPLIT"] != nil

func frames(_ reps: Int, _ rt: LoomRuntime, _ le: LayoutEngine, _ step: (Int) -> Void) -> Double {
    var k = 0
    var flushCost: [Double] = [], layoutCost: [Double] = []
    let r = measure(reps * hotRepeat) {
        step(k)
        k += 1
        let i0 = hotSplit ? instructions() : 0
        let r = rt.flush()
        let i1 = hotSplit ? instructions() : 0
        if r.needsLayout { le.layout(rt.root, in: size) }
        if hotSplit {
            flushCost.append(Double(i1 - i0) / 1000)
            layoutCost.append(Double(instructions() - i1) / 1000)
        }
        clearDirty(r, rt)
    }
    if hotSplit { print(String(format: "  flush %.1f k, layout %.1f k instructions, %d evaluations, %d measures", median(flushCost), median(layoutCost), rt.stats.evaluations, le.measureCount)) }
    return r
}

func opened(_ doc: Document, _ initial: [String: Value] = [:]) -> (LoomRuntime, LayoutEngine) {
    let rt = LoomRuntime(document: doc, initialState: initial, trust: .app)
    let le = LayoutEngine(measurer: StubMeasurer())
    le.layout(rt.root, in: size)
    clearAll(rt.root)
    return (rt, le)
}

func progressRecords(_ n: Int, _ k: Int) -> Value {
    .list((0..<n).map { i in .record(["id": .int(i), "name": .string("file-\(i).zip"), "done": .double(Double((i * 7 + k) % 1000) / 1000), "speed": .int((i + k) % 900)]) })
}

func benchHot() {
    let n = Int(ProcessInfo.processInfo.environment["HOT_N"] ?? "") ?? 1000
    let hotOnly = ProcessInfo.processInfo.environment["HOT_ONLY"]
    func want(_ s: String) -> Bool { hotOnly == nil || hotOnly == s }
    var tTimer = 0.0, tTyping = 0.0, tProgress = 0.0, tSparse = 0.0, tScroll = 0.0, tBadge = 0.0
    if want("timer") {
    let timer = compiled("""
    state tick = 0
    ScrollView {
        VStack(spacing: 2) {
            for i in range(\(n)) {
                HStack(spacing: 8) {
                    Text("Row \\(i)")
                    Spacer()
                    Text("\\(tick + i) s").color(.secondary)
                }.padding(h: 12, v: 4)
            }
        }
    }
    """)
    let (rt, le) = opened(timer)
    let slot = timer.slot(named: "tick")!
    tTimer = frames(60, rt, le) { k in rt.set(slot: slot, .int(k + 1)) }
    }
    if want("typing") {
    let typing = compiled("""
    state phase = 0
    VStack(spacing: 2) {
        for i in range(\(n)) {
            HStack(spacing: 3) {
                Circle().frame(width: 6, height: 6).opacity((phase + i) % 3 == 0 ? 1 : 0.4)
                Circle().frame(width: 6, height: 6).opacity((phase + i) % 3 == 1 ? 1 : 0.4)
                Circle().frame(width: 6, height: 6).opacity((phase + i) % 3 == 2 ? 1 : 0.4)
            }
        }
    }
    """)
    let (rt, le) = opened(typing)
    let phase = typing.slot(named: "phase")!
    tTyping = frames(60, rt, le) { k in rt.set(slot: phase, .int(k + 1)) }
    }
    if want("progress") {
    let progress = compiled("""
    state items = []
    ScrollView {
        VStack(spacing: 4) {
            for it in items key it.id {
                VStack(spacing: 2, alignment: .leading) {
                    HStack {
                        Text(it.name)
                        Spacer()
                        Text("\\(it.speed) KB/s").color(.secondary)
                    }
                    ZStack(alignment: .leading) {
                        Rectangle().frame(height: 3).fill(.secondary)
                        Rectangle().frame(width: it.done * 300, height: 3).fill(.accent)
                    }
                }.padding(h: 12, v: 4)
            }
        }
    }
    """)
    let (rt, le) = opened(progress, ["items": progressRecords(n, 0)])
    let items = progress.slot(named: "items")!
    let lists = (0..<8).map { progressRecords(n, $0 + 1) }
    tProgress = frames(30, rt, le) { k in rt.set(slot: items, lists[k % lists.count]) }
    }
    if want("sparse") {
    let sparse = compiled("""
    state tick = 0
    state selected = 0
    ScrollView {
        VStack(spacing: 2) {
            for i in range(\(n)) {
                HStack(spacing: 8) {
                    Text("Row \\(i)")
                    Spacer()
                    if i < 8 { Text("\\(tick) s").color(.secondary) }
                }.padding(h: 12, v: 4).background(selected == i ? .surface : .clear)
            }
        }
    }
    """)
    let (rt, le) = opened(sparse)
    let sparseTick = sparse.slot(named: "tick")!
    tSparse = frames(200, rt, le) { k in rt.set(slot: sparseTick, .int(k + 1)) }
    }
    if want("badge") {
    let badge = compiled("""
    state tick = 0
    ScrollView {
        VStack(spacing: 2) {
            for i in range(\(n)) {
                HStack(spacing: 8) {
                    ZStack(alignment: .topTrailing) {
                        Circle().frame(width: 36, height: 36).fill(.accent)
                        Text("\\((tick + i) % 10)").font(.caption).padding(h: 4).background(.red)
                    }
                    Text("Contact \\(i)")
                    Spacer()
                }.padding(h: 12, v: 4)
            }
        }
    }
    """)
    let (rt, le) = opened(badge)
    let slot = badge.slot(named: "tick")!
    tBadge = frames(60, rt, le) { k in rt.set(slot: slot, .int(k + 1)) }
    }
    if want("scroll") {
    let rows = 10_000
    let scrolling = compiled("""
    state tick = 0
    ScrollView {
        List {
            for i in range(\(rows)) {
                HStack(spacing: 10) {
                    Circle().frame(width: 36, height: 36).fill(.accent)
                    VStack(spacing: 2, alignment: .leading) {
                        Text("Contact number \\(i)").font(.headline)
                        Text("typing \\((tick + i) % 4)").color(.secondary)
                    }
                    Spacer()
                }.padding(h: 14, v: 7)
            }
        }
    }.fillHeight()
    """)
    let srt = LoomRuntime(document: scrolling, trust: .app)
    let fe = srt.lazyForEaches[0]
    let window = 40
    for i in 0..<window { srt.realize(fe, row: i) }
    let sle = LayoutEngine(measurer: StubMeasurer())
    sle.layout(srt.root, in: size)
    clearAll(srt.root)
    let scrollTick = scrolling.slot(named: "tick")!
    var top = 0
    tScroll = frames(1000, srt, sle) { k in
        srt.set(slot: scrollTick, .int(k + 1))
        if top + window >= rows - 1 {
            for i in top..<(top + window) { srt.unrealize(fe, row: i) }
            top = 0
            for i in 0..<window { srt.realize(fe, row: i) }
        } else {
            srt.unrealize(fe, row: top)
            srt.realize(fe, row: top + window)
            top += 1
        }
    }
    }
    print(String(format: "hot(%d): timer %.1f us, typing %.1f us, progress %.1f us, sparse %.2f us, scroll+tick(40 of 10k) %.2f us, badge %.1f us", n, tTimer, tTyping, tProgress, tSparse, tScroll, tBadge))
}

print("Element instance size: \(class_getInstanceSize(Element.self)) bytes")
if only == "mem" {
    func inUse() -> Int { var st = malloc_statistics_t(); malloc_zone_statistics(nil, &st); return st.size_in_use }
    let n = Int(ProcessInfo.processInfo.environment["HOT_N"] ?? "") ?? 1000
    let doc = compiled("""
    state tick = 0
    ScrollView {
        VStack(spacing: 2) {
            for i in range(\(n)) {
                HStack(spacing: 8) {
                    Text("Row \\(i)")
                    Spacer()
                    Text("\\(tick + i) s").color(.secondary)
                }.padding(h: 12, v: 4)
            }
        }
    }
    """)
    let m0 = inUse()
    let (rt, le) = opened(doc)
    let m1 = inUse()
    for k in 0..<5 { rt.set(slot: doc.slot(named: "tick")!, .int(k + 1)); let r = rt.flush(); if r.needsLayout { le.layout(rt.root, in: size) }; clearDirty(r, rt) }
    let m2 = inUse()
    print("mem: open \(m1 - m0) B, after 5 frames \(m2 - m0) B")
    exit(0)
}
for _ in 0..<rounds {
    if only == "all" || only == "hot" { benchHot() }
    if only == "all" || only == "screens" { benchScreens() }
    if only == "all" || only == "list" {
        benchList("contacts.loom", records: false)
        benchList("contacts-records.loom", records: true)
    }
    if only == "all" || only == "vm" { benchVM() }
}
