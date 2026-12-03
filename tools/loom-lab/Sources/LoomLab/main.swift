import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import LoomTools
import Loom2D
import Loom3D
import LoomAudio
import LoomTelegramLab

let args = CommandLine.arguments
LoomCompilation.useInProcessCompiler()
let app = NSApplication.shared

if args.contains("--demo-switch-bench") {
    app.setActivationPolicy(.accessory)
    exit(DemoSwitchBench.run(check: args.contains("--check"), programmatic: args.contains("--programmatic")) ? 0 : 1)
}

if args.contains("--editor-perf-bench") {
    app.setActivationPolicy(.accessory)
    exit(EditorPerfBench.run(check: args.contains("--check")) ? 0 : 1)
}

if args.contains("--bench") {
    app.setActivationPolicy(.accessory)
    Bench.run(rows: Int(args.drop { $0 != "--rows" }.dropFirst().first ?? "") ?? 10000)
    exit(0)
}

if args.contains("--field-bench") {
    if args.contains("--host") { FieldBench.hostOnly(rows: 10000) } else { FieldBench.run(rows: Int(args.drop { $0 != "--rows" }.dropFirst().first ?? "") ?? 10000) }
    exit(0)
}

if args.contains("--game3d-bench") {
    app.setActivationPolicy(.accessory)
    Game3DBench.run()
    exit(0)
}

if args.contains("--models3d-bench") {
    app.setActivationPolicy(.accessory)
    Model3DBench.run()
    exit(0)
}

if args.contains("--physics3d-bench") {
    app.setActivationPolicy(.accessory)
    Physics3DBench.run()
    exit(0)
}

if args.contains("--game-bench") {
    app.setActivationPolicy(.accessory)
    GameBench.run()
    exit(0)
}

if let i = args.firstIndex(of: "--update-memory-bench") {
    app.setActivationPolicy(.accessory)
    UpdateMemoryBench.run(Array(args.dropFirst(i + 1)))
    exit(0)
}

if args.contains("--insn-bench") {
    app.setActivationPolicy(.accessory)
    InsnBench.run([])
    exit(0)
}

if let i = args.firstIndex(of: "--hot-bench") {
    app.setActivationPolicy(.accessory)
    HotBench.run(Array(args.dropFirst(i + 1)))
    exit(0)
}

if let i = args.firstIndex(of: "--hover-bench") {
    app.setActivationPolicy(.accessory)
    HoverBench.run(Array(args.dropFirst(i + 1)))
    exit(0)
}

if let i = args.firstIndex(of: "--screens-bench") {
    app.setActivationPolicy(.accessory)
    ScreensBench.run(Array(args.dropFirst(i + 1)))
    exit(0)
}

if let i = args.firstIndex(of: "--progress"), i + 1 < args.count {
    app.setActivationPolicy(.accessory)
    #if DEBUG
    ProgressLab.run(out: args[i + 1], dark: args.contains("--dark"))
    #else
    FileHandle.standardError.write("--progress needs a Debug build (it uses @testable TGUIKit)\n".data(using: .utf8)!)
    #endif
    exit(0)
}

if let i = args.firstIndex(of: "--shot"), i + 2 < args.count {
    app.setActivationPolicy(.accessory)
    let ok = Shot.capture(demo: args[i + 1], out: args[i + 2], dark: args.contains("--dark"), actions: Array(args.dropFirst(i + 3)).filter { !$0.hasPrefix("--") })
    exit(ok ? 0 : 1)
}

if let i = args.firstIndex(of: "--gallery-bench") {
    app.setActivationPolicy(.accessory)
    Loom2D.install()
    Loom3D.install()
    LoomAudioEngine.shared = LoomAudioEngine(offline: true)
    LoomAudio.install()
    DemoModels.register()
    let rest = args.dropFirst(i + 1)
    let frames = rest.firstIndex(of: "--frames").flatMap { j in j + 1 < args.count ? Int(args[j + 1]) : nil } ?? 1200
    GalleryBench.run(ids: Array(rest.prefix { !$0.hasPrefix("--") }), frames: frames)
    exit(0)
}

if let i = args.firstIndex(of: "--editor-shot"), i + 2 < args.count {
    app.setActivationPolicy(.accessory)
    Loom2D.install()
    Loom3D.install()
    LoomAudio.muted = true
    LoomAudio.install()
    DemoModels.register()
    let ok = EditorShot.capture(demo: args[i + 1], out: args[i + 2], actions: Array(args.dropFirst(i + 3)))
    exit(ok ? 0 : 1)
}

if let i = args.firstIndex(of: "--assistant-shot"), i + 1 < args.count {
    app.setActivationPolicy(.accessory)
    let ok = AssistantShot.capture(outDir: args[i + 1], actions: Array(args.dropFirst(i + 2)))
    exit(ok ? 0 : 1)
}

if let i = args.firstIndex(of: "--telegram-shot"), i + 2 < args.count {
    app.setActivationPolicy(.accessory)
    let ok = TelegramShowcaseLab.runCLI(arguments: Array(args.dropFirst(i + 1)), strings: GalleryHost.strings)
    exit(ok ? 0 : 1)
}

app.setActivationPolicy(.regular)
Loom2D.install()
Loom3D.install()
LoomAudio.install()
DemoModels.register()
let controller = LabController()
controller.window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
app.run()
