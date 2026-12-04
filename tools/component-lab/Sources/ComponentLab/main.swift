import AppKit
import LoomUI
import TGUIKit

let args = CommandLine.arguments
let app = NSApplication.shared
installLegacyPresentationAdapters()
app.setActivationPolicy(.accessory)
let windowsActive = !args.contains("--inactive")
let windowAppearance: @convention(block) (AnyObject) -> Bool = { _ in windowsActive }
for name in ["hasKeyAppearance", "_hasKeyAppearance", "hasMainAppearance", "_hasMainAppearance", "_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus"] {
    guard let method = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(name)) else { continue }
    method_setImplementation(method, imp_implementationWithBlock(windowAppearance))
}
LoomNavigationView.scrollInverted = { System.isScrollInverted }
LoomView.framesIgnoreOcclusion = true

func usage() -> Never {
    print("""
    component-lab <scene> <variant|all> --out <dir> [--dark|--both] [--anim [--realtime]] [--perf N] [--inactive]
    component-lab --list
    component-lab --image-scroll|--text-scroll|--fling [rows] [--runs N]
    component-lab --reorder-perf [rows] [--runs N]
    component-lab --card-update [rows,rows,...] [--runs N]   (E-208: one record field changes in a keyed card list)
    component-lab --action-update   (E-217: a handler sets one scalar field of one row of a 100/2000-row list)
    component-lab --let-update   (E-217: one record field changes under 24 let bindings that read other fields)
    component-lab --swipe-perf [runs]
    component-lab --main-split-shots <out>
    component-lab --resize-bench main-split
    component-lab --theme-switch-perf [rows] [--runs N]   (theme switch on a big list: main-thread ms, instructions, dropped frames)
    scenes: \(LabRegistry.scenes.map { "\($0.name) (\($0.summary))" }.joined(separator: "; "))
    """)
    exit(2)
}

if let i = args.firstIndex(of: "--perf-side"), i + 4 < args.count {
    PerfSide.run(side: args[i + 1], scene: args[i + 2], variant: args[i + 3], count: Int(args[i + 4]) ?? 100)
    exit(0)
}

if let i = args.firstIndex(of: "--radial-frames"), i + 3 < args.count {
    RadialFrames.run(variant: args[i + 1], side: args[i + 2], count: Int(args[i + 3]) ?? 200, frames: i + 4 < args.count ? Int(args[i + 4]) ?? 40 : 40)
    exit(0)
}

if let i = args.firstIndex(of: "--navheaders-perf-side"), i + 2 < args.count {
    NavigationHeadersScene.perfSide(args[i + 1], count: Int(args[i + 2]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--navheaders-perf"), i + 1 < args.count {
    NavigationHeadersScene.perfReport(count: Int(args[i + 1]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--nav-perf-side"), i + 2 < args.count {
    NavigationScene.perfSide(args[i + 1], count: Int(args[i + 2]) ?? 10)
    exit(0)
}

if args.contains("--navigation-backend-perf") {
    exit(NavigationBackendScene.measure())
}

if let i = args.firstIndex(of: "--search-perf-side"), i + 2 < args.count {
    SearchScene.perfSide(args[i + 1], count: Int(args[i + 2]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--search-perf"), i + 1 < args.count {
    SearchScene.perfReport(count: Int(args[i + 1]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--tokens-perf-side"), i + 2 < args.count {
    TokensScene.perfSide(args[i + 1], count: Int(args[i + 2]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--tokens-perf"), i + 1 < args.count {
    TokensScene.perfReport(count: Int(args[i + 1]) ?? 10)
    exit(0)
}

if args.contains("--tokens-probe") {
    TokensScene.probe()
    exit(0)
}

if args.contains("--search-probe") {
    SearchScene.probe()
    exit(0)
}

if let i = args.firstIndex(of: "--modal-perf-side"), i + 2 < args.count {
    ModalsScene.perfSide(args[i + 1], count: Int(args[i + 2]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--chrome-perf-side"), i + 2 < args.count {
    ModalChromeScene.perfSide(args[i + 1], count: Int(args[i + 2]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--modal-perf"), i + 1 < args.count {
    ModalsScene.perfReport(count: Int(args[i + 1]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--magnify-perf-side"), i + 2 < args.count {
    MagnifyScene.perfSide(args[i + 1], count: Int(args[i + 2]) ?? 100)
    exit(0)
}

if let i = args.firstIndex(of: "--magnify-perf"), i + 1 < args.count {
    MagnifyScene.perfReport(count: Int(args[i + 1]) ?? 100, runs: i + 2 < args.count ? Int(args[i + 2]) ?? 5 : 5)
    exit(0)
}

if let i = args.firstIndex(of: "--nav-perf"), i + 1 < args.count {
    NavigationScene.perfReport(count: Int(args[i + 1]) ?? 10)
    exit(0)
}

if let i = args.firstIndex(of: "--scroll-side"), i + 3 < args.count {
    let kind = i + 4 < args.count ? ImageListScroll.Kind(rawValue: args[i + 4]) ?? .photo : .photo
    ImageListScroll.run(side: args[i + 1], rows: Int(args[i + 2]) ?? kind.defaultRows, steps: Int(args[i + 3]) ?? kind.defaultSteps, kind: kind)
    exit(0)
}

for (flag, kind) in [("--image-scroll", ImageListScroll.Kind.photo), ("--text-scroll", .text), ("--fling", .fling)] {
    guard let i = args.firstIndex(of: flag) else { continue }
    let rows = i + 1 < args.count ? Int(args[i + 1]) ?? kind.defaultRows : kind.defaultRows
    let runs = Int(args.drop { $0 != "--runs" }.dropFirst().first ?? "") ?? 3
    print(ImageListScroll.compare(rows: rows, steps: kind.defaultSteps, runs: runs, kind: kind).joined(separator: "\n"))
    exit(0)
}

if let i = args.firstIndex(of: "--swipe-perf-side"), i + 1 < args.count {
    SwipePerf.side(args[i + 1])
    exit(0)
}

if let i = args.firstIndex(of: "--swipe-perf") {
    let runs = i + 1 < args.count ? Int(args[i + 1]) ?? 3 : 3
    print(SwipePerf.report(runs: runs).joined(separator: "\n"))
    exit(0)
}

if let i = args.firstIndex(of: "--theme-switch-side") {
    let rows = i + 1 < args.count ? Int(args[i + 1]) ?? 2000 : 2000
    ThemeSwitchPerf.runSide(rows: rows)
    exit(0)
}

if let i = args.firstIndex(of: "--theme-switch-perf") {
    let rows = i + 1 < args.count ? Int(args[i + 1]) ?? 2000 : 2000
    let runs = Int(args.drop { $0 != "--runs" }.dropFirst().first ?? "") ?? 3
    print(ThemeSwitchPerf.report(rows: rows, runs: runs).joined(separator: "\n"))
    exit(0)
}

if let i = args.firstIndex(of: "--reorder-side"), i + 3 < args.count {
    ReorderPerf.run(side: args[i + 1], rows: Int(args[i + 2]) ?? 30, cycles: Int(args[i + 3]) ?? 5)
    exit(0)
}

if let i = args.firstIndex(of: "--card-update-side"), i + 2 < args.count {
    let r = CardUpdateBench.side(rows: Int(args[i + 1]) ?? 4, updates: Int(args[i + 2]) ?? 200, grows: args.contains("--grows"))
    for (k, v) in r { print("perf \(k)=\(v)") }
    exit(0)
}

if args.contains("--action-update") {
    let line = [100, 2000].map { n in String(format: "%d rows %.4f", n, CardUpdateBench.actionSide(rows: n, updates: 200)["updateMInstr"] ?? -1) }.joined(separator: ", ")
    print("action-update: an app-trust handler sets one scalar field of one row (rows[i].selected), handle + flush, M instr median of 200: \(line)")
    exit(0)
}

if args.contains("--let-update") {
    let r = CardUpdateBench.letSide(updates: 200)
    print(String(format: "let-update: one field of a record slot read by 1 of 25 texts, 24 let bindings read the others: %.4f M instr per update, %.1f evaluations", r["updateMInstr"] ?? -1, r["evaluations"] ?? -1))
    exit(0)
}

if let i = args.firstIndex(of: "--card-update") {
    let rows = (i + 1 < args.count ? args[i + 1] : "4,40,400").split(separator: ",").compactMap { Int($0) }
    let runs = Int(args.drop { $0 != "--runs" }.dropFirst().first ?? "") ?? 3
    print(CardUpdateBench.run(rows: rows, updates: 200, runs: runs).joined(separator: "\n"))
    exit(0)
}

if let i = args.firstIndex(of: "--reorder-perf") {
    let rows = i + 1 < args.count ? Int(args[i + 1]) ?? 30 : 30
    let runs = Int(args.drop { $0 != "--runs" }.dropFirst().first ?? "") ?? 3
    print(ReorderPerf.compare(rows: rows, cycles: Int(ProcessInfo.processInfo.environment["LAB_REORDER_CYCLES"] ?? "") ?? 10, runs: runs).joined(separator: "\n"))
    exit(0)
}

if let i = args.firstIndex(of: "--screens-shot"), i + 1 < args.count {
    ScreensShot.run(out: args[i + 1], files: Array(args.dropFirst(i + 2)), width: 420)
    exit(0)
}

if let i = args.firstIndex(of: "--resize-bench") {
    let target = i + 1 < args.count && !args[i + 1].hasPrefix("--") ? args[i + 1] : "all"
    ResizeBench.run(target)
    exit(0)
}

if let i = args.firstIndex(of: "--main-split-shots"), i + 1 < args.count {
    do {
        try MainSplitLab.shots(out: URL(fileURLWithPath: args[i + 1], isDirectory: true))
        exit(0)
    } catch {
        print("main split capture failed: \(error)")
        exit(1)
    }
}

if args.contains("--text-sweep") {
    exit(TextSweep.run() ? 0 : 1)
}

if args.contains("--linear-scrub") {
    exit(LinearProgressScene.scrubLog() ? 0 : 1)
}

if args.contains("--slider-drag") {
    SliderScene.dragLog()
    exit(0)
}

if let i = args.firstIndex(of: "--diff"), i + 2 < args.count {
    func load(_ path: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
    guard let a = load(args[i + 1]), let b = load(args[i + 2]) else { print("unreadable image"); exit(2) }
    print(LabImage.diff(a, b, out: i + 3 < args.count ? URL(fileURLWithPath: args[i + 3]) : nil).line)
    exit(0)
}

if args.contains("--list") {
    for s in LabRegistry.scenes {
        print("\(s.name): \(s.summary)")
        for v in s.variants() { print("  \(v.name)\(v.animate != nil ? " (anim)" : "")") }
    }
    exit(0)
}

let positional = args.dropFirst().filter { !$0.hasPrefix("--") }
guard positional.count >= 2 else { usage() }
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
let values = Set([option("--out"), option("--perf")].compactMap { $0 })
let names = positional.filter { !values.contains($0) }
guard names.count >= 2 else { usage() }
let out = URL(fileURLWithPath: option("--out") ?? FileManager.default.temporaryDirectory.appendingPathComponent("component-lab").path)
let themes: [Bool] = args.contains("--both") ? [false, true] : (args.contains("--dark") ? [true] : [false])
let options = LabOptions(scene: names[0], variant: names[1], out: out, themes: themes, anim: args.contains("--anim"), realtime: args.contains("--realtime"), perf: Int(option("--perf") ?? "") ?? 0)
exit(Runner.run(options))
