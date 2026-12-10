import AppKit
import ChatUI
import LoomBenchKit

let usage = """
screen-lab: Release performance of a Loom screen against its legacy screen (E-109)
  tools/screen-lab/build.sh
  screen-lab list
  screen-lab <scene> [<variant>|all] [--runs 5] [--count 10] [--warm] [--out <dir>]
  screen-lab --perf-side <legacy|loom> <scene> <variant> <count> [--warm]
  screen-lab --perf-side loom chatopen <messages> <opens>
  screen-lab --shot <scene> <variant> <out-dir> [--noise] [--update] [--act backspace-all|home-type|type|chart-drag]   (SCREENLAB_DARK=1 for night)
  screen-lab --loop <scene> <variant> <legacy|loom> <updates>   (one window, repeated updates: median main-thread instructions per update, for profiling)
  screen-lab --chart-drag <drag|drag-long> loom [--seconds 4]   (range-handle frame times, instructions and memory)
  screen-lab --live <scene> <variant> <legacy|loom> [--seconds 4] [--speed 1500]   (on-screen window scrolled by a display link: frames, dropped frames, main time per frame, WindowServer CPU, glass and emitter census)
  screen-lab --listbench [<set>...|all] [--runs 1] [--side legacy|loom] [--out <file>]   (E-219 ListBench: frame-clocked flings, hitches, CPU per screen, ops; sets: \(ListBench.sets.map { $0.name }.joined(separator: ", ")))
  screen-lab --listbench-side <set> <legacy|loom> [--scroll-gate|--fixed-scroll|--wheel-scroll]   (paced flings or fixed-input instructions per frame)
    LB_FIXED_VELOCITY=300|1000|3000 drives --fixed-scroll at a constant speed in points per second
    LISTBENCH_SHOTS=<dir> captures the window at ticks 8, 30, 90 and 180 of each --fixed-scroll fling and after it settles (PNG per frame, for pixel checks between builds)
    LISTBENCH_FRAMES=1 batches each --fixed-scroll fling like a running scroll frame clock (deliveries and idle prefetch apply with the next step)
  screen-lab --listbench-side <set> loom --wheel-scroll   (on-screen trackpad wheel events into layer scrolling: CA commits per second, main instructions per display frame; LB_WHEEL_DIRECTION=-1 scrolls a bottom-anchored history up)
    LB_WHEEL_HZ=120 event rate, LB_WHEEL_VELOCITY=1500 points per second, LB_WHEEL_SECONDS=3, LB_WHEEL_PHASELESS=1 phaseless events (a mouse wheel without gesture phases)
  screen-lab --textmorph [--out <dir>]   (Text contentTransition("textMorph"): frames at 0/25/50/75/100 %, collapse to the static render, transition CPU, memory after)
  screen-lab --textmorph-bench [<changes>]   (main-thread cost of a text change under "fade" and "textMorph")
  screen-lab --engine <loom-bench arguments>   (the engine scenes of tools/loom-bench, run inside this binary: the same code, to check that loom-bench numbers match)
  screen-lab --navigation-accessories-checks   (three header slots through push/pop; 50 show/hide cycles)
  screen-lab --chatlist-search-checks   (search visibility, stale actions, and teardown)
  screen-lab --chatlist-layout-checks   (startup rows, stories reveal geometry and bottom insets)
  screen-lab --navigation-header-checks [<part>]   (chat header swipe and teardown on both navigation backends)
  screen-lab --chat-header-open-checks [--shots <dir>]   (header bars present without animation when a chat opens and animate when toggled while it is open)
  screen-lab --chat-input-growth-checks [--shots <dir>]   (the composer text field and its glass grow together on the first and second paste, and a long draft shows at its height when a chat opens)
  screen-lab --chat-input-accessory-checks   (the edit header opens and closes: the glass grows and shrinks without a snap, the bottom edge stays and the header never shows outside the glass)
  screen-lab --chat-input-typing-checks   (typing new lines and deleting them, fast and one by one: the text keeps its last line at the bottom, the text clip, its glass and the attach button move together in every frame)
  screen-lab --chat-composer-send-bench    (instructions to find literal ranges and prepare the text and entities for sending)
  screen-lab --chat-input-typing-bench [--formatted]   (synchronous main-thread instructions per keystroke in the chat composer)
  screen-lab --chat-search-checks [--shots <dir>] [--cycles 5]   (in-chat search opened, with a member token and the From: token, closed: instructions, footprint, views and shots)
  screen-lab --navigation-passcode-checks   (lock and unlock a window mid-push on both navigation backends)
  screen-lab --navigation-gallery-checks   (open and close Gallery mid-push on both navigation backends)
  screen-lab --navigation-player-checks   (play, pause, next and close the inline player on both backends)
  screen-lab --navigation-stories-checks   (open and close the Stories viewer document mid-push on both backends)
  screen-lab --navigation-link-checks   (parsed routes and history viewport restoration on both navigation backends)
  screen-lab --nav-bench <count>   (push and pop of a Loom page in a NavigationViewController, main-thread instructions)
  screen-lab --profile-photos-bench <photos> <opens>   (profile media grid and avatar gallery, PROFILE_PHOTOS_INCLUDE_PROFILE=1 also opens the peer profile, SCREENLAB_HOLD=<seconds> holds each open and closed state)
  screen-lab --chat-list-mode-checks [--shots <dir>]   (group, private and gift-preview channel histories in list mode, SCREENLAB_LIST_MODE=0 for bubbles: no unsupported rows, every new author starts with a header)
  screen-lab --chat-projection-bench [--rows]   (instructions to project opening history windows, optionally print row and bubble boundaries)
  screen-lab --chat-update-bench [<messages>] [--window <count>] [--suite standard|sparse|parity|burst|day-boundary|open|reopen|send|send-media|avatars|idle|position|blink|kinds]
    [--opens <count>] [--fixture ordinary|alternating|service-media|idle-control] [--timing-only]
  screen-lab --chat-pagination-glide <fast|insert|settle|trim|edge|handoff>
  screen-lab --news-scroll-jump [--out <file.json>]   (the News reader keeps the reading post still through edits above, at and below it and For You prepends; the Latest pill moves the sidebar without a snap; sidebar flings; NEWS_SCROLL_JUMP_ONLY=still,latest,fling picks parts)
  screen-lab --news-reading [--out <file.json>]   (the News sidebar reading pill against the reader: 800 px/s scroll then a 6k px/s fling, per-frame deviation from the ideal pill, stalls, back-steps, jumps, rail fill, auto-follow; channel click jumps near/mid/far; NEWS_READING_FRAMES=<csv> dumps every frame)
  screen-lab --news-edge [--loom <NewsUI Loom folder>] [--label <name>] [--out <dir>] [--seconds 3] [--speeds 800,3000]   (News reader edges: the reader scrolled at constant speeds by the display link and one 6k px/s fling; per frame CA commits, hitches, main, process, WindowServer and GPU time; --loom compiles that folder and serves its documents in place of the bundled ones)
  screen-lab --news-gate [--velocity 6000,12000,20000] [--out <file.json>] [--news-only|--chat-only]   (News feed gate: 400 fixture posts through NewsController + news.reader; open cold/warm, tab and mode switches, a fling through 300 rows with a page arriving, per-post prepare; the same open/fling/page script on chat history)
"""

let args = Array(CommandLine.arguments.dropFirst())

if args.first == "--engine" {
    LoomBenchMain.subprocessPrefix = ["--engine"]
    LoomBenchMain.run(Array(args.dropFirst()), executable: CommandLine.arguments[0])
}

func option(_ name: String) -> String? {
    args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
}

if let i = args.firstIndex(of: "--perf-side"), i + 4 < args.count {
    if args[i + 2] == "chatopen" {
        guard args[i + 1] == "loom", let messages = Int(args[i + 3]), (20 ... 1_000).contains(messages),
              let opens = Int(args[i + 4]), opens >= 2 else {
            print("usage: screen-lab --perf-side loom chatopen <20–1000 messages> <at least 2 opens>")
            exit(1)
        }
        exit(ChatOpenScene.run(messages: messages, opens: opens) ? 0 : 1)
    }
    guard let scene = Scenes.named(args[i + 2]) else { exit(1) }
    PerfSide.run(scene: scene, side: args[i + 1], variant: args[i + 3], count: Int(args[i + 4]) ?? 10, warm: args.contains("--warm"))
    exit(0)
}

if let i = args.firstIndex(of: "--loop"), i + 4 < args.count {
    guard let scene = Scenes.named(args[i + 1]) else { exit(1) }
    PerfSide.loop(scene: scene, variant: args[i + 2], side: args[i + 3], count: Int(args[i + 4]) ?? 100)
    exit(0)
}

if let i = args.firstIndex(of: "--chart-drag"), i + 2 < args.count {
    let variant = args[i + 1], name = args[i + 2]
    guard ["drag", "drag-long"].contains(variant), ["legacy", "loom"].contains(name) else { exit(1) }
    guard #available(macOS 14.0, *) else { print("chart drag requires macOS 14"); exit(1) }
    exit(ChartDragBench.run(variant: variant, side: name, seconds: max(1, Double(option("--seconds") ?? "") ?? 4)) ? 0 : 1)
}

if let i = args.firstIndex(of: "--live"), i + 3 < args.count {
    guard let scene = Scenes.named(args[i + 1]) else { exit(1) }
    if #available(macOS 14.0, *) { LiveBench.run(scene: scene, variant: args[i + 2], side: args[i + 3], seconds: Double(option("--seconds") ?? "") ?? 4, speed: CGFloat(Double(option("--speed") ?? "") ?? 1500)) }
    exit(0)
}

if let i = args.firstIndex(of: "--listbench-side"), i + 2 < args.count {
    guard let set = ListBench.set(args[i + 1]) else { exit(1) }
    let mode: ListBench.Mode
    if args.contains("--scroll-gate") { mode = .scrollGate }
    else if args.contains("--fixed-scroll") { mode = .fixedScroll }
    else if args.contains("--wheel-scroll") { mode = .wheelScroll }
    else { mode = .full }
    ListBench.runSide(set, side: args[i + 2], mode: mode)
    exit(0)
}

if let i = args.firstIndex(of: "--listbench") {
    var names = args.dropFirst(i + 1).prefix { !$0.hasPrefix("-") }.map { String($0) }
    if names.isEmpty || names == ["all"] { names = ListBench.sets.map { $0.name } }
    let sides = option("--side").map { [$0] } ?? ["legacy", "loom"]
    ListBench.run(names: names, runs: Int(option("--runs") ?? "") ?? 1, sides: sides, out: option("--out"))
    exit(0)
}

if args.first == "--textmorph" {
    exit(TextMorphScene.run(out: option("--out")) ? 0 : 1)
}

if let i = args.firstIndex(of: "--textmorph-bench") {
    TextMorphScene.bench(count: i + 1 < args.count ? Int(args[i + 1]) ?? 20 : 20)
    exit(0)
}

if args.first == "--news-scroll-jump" {
    exit(NewsScrollJump.run(out: option("--out")) ? 0 : 1)
}

if args.first == "--news-reading" {
    exit(NewsReadingProgress.run(out: option("--out")) ? 0 : 1)
}

if args.first == "--news-edge" {
    exit(NewsEdgeBench.run(loom: option("--loom"), label: option("--label") ?? "bundled", out: option("--out"), seconds: option("--seconds").flatMap(Double.init) ?? 3, speeds: (option("--speeds") ?? "800,3000").split(separator: ",").compactMap { Double($0) }) ? 0 : 1)
}

if args.first == "--news-long" {
    exit(NewsLongSession.run(sizes: (option("--sizes") ?? "300,600,900").split(separator: ",").compactMap { Int($0) }) ? 0 : 1)
}

if args.first == "--news-docs" {
    exit(NewsDocumentMemory.run() ? 0 : 1)
}

if args.first == "--news-gate" {
    exit(NewsGateScene.run(out: option("--out"), peaks: (option("--velocity") ?? "6000,12000,20000").split(separator: ",").compactMap { Double($0) }, chatOnly: args.contains("--chat-only"), newsOnly: args.contains("--news-only")) ? 0 : 1)
}

if args.first == "--normal-use" {
    exit(NormalUseScene.run() ? 0 : 1)
}

if args.first == "--emoji-scroll-probe" {
    let modes = args.dropFirst().filter { !$0.hasPrefix("-") }
    exit(EmojiScrollProbe.run(modes: modes.isEmpty ? ["emoji", "reactions", "stickers"] : Array(modes)) ? 0 : 1)
}

if args.first == "--emoji-solo-drop" {
    EmojiPanelScene.soloDrop()
    exit(0)
}

if args.first == "--navigation-accessories-checks" {
    exit(NavigationAccessoriesScene.checkLifecycle() ? 0 : 1)
}

if args.first == "--chatlist-search-checks" {
    exit(ChatListSearchScene.checkLifecycle() ? 0 : 1)
}

if args.first == "--chatlist-layout-checks" {
    exit(ChatListMainScene.checkLayout() ? 0 : 1)
}

if args.first == "--folder-menu" {
    exit(FolderMenuProbe.run(Array(args.dropFirst())) ? 0 : 1)
}

if args.first == "--main-backdrop-checks" {
    exit(MainShellScene.checkEmptyBackdrop() ? 0 : 1)
}

if args.first == "--navigation-header-checks" {
    exit(ChatHeaderScene.checkNavigation(part: args.dropFirst().first) ? 0 : 1)
}

if args.first == "--chat-search-checks" {
    exit(ChatOpenScene.searchChecks(shots: option("--shots"), cycles: option("--cycles").flatMap(Int.init) ?? 5) ? 0 : 1)
}

if args.first == "--chat-composer-send-bench" {
    exit(ChatComposerSendBench.run() ? 0 : 1)
}

if args.first == "--chat-input-typing-checks" || args.first == "--chat-input-typing-bench" {
    exit(ChatInputTypingScene.run(benchmark: args.first == "--chat-input-typing-bench", formatted: args.contains("--formatted")) ? 0 : 1)
}

if args.first == "--chat-input-accessory-checks" {
    exit(ChatInputAccessoryScene.run() ? 0 : 1)
}

if args.first == "--chat-input-growth-checks" {
    exit(ChatInputGrowthScene.run(shots: option("--shots")) ? 0 : 1)
}

if args.first == "--chat-header-open-checks" {
    exit(ChatOpenScene.headerChecks(shots: option("--shots")) ? 0 : 1)
}

if args.first == "--navigation-passcode-checks" {
    exit(PasscodeScene.checkNavigation() ? 0 : 1)
}

if args.first == "--navigation-gallery-checks" {
    exit(GalleryVideoScene.checkNavigation() ? 0 : 1)
}

if args.first == "--navigation-player-checks" {
    exit(GalleryVideoScene.checkInlinePlayer() ? 0 : 1)
}

if args.first == "--navigation-stories-checks" {
    exit(NavigationBackendScreenScene.checkStories() ? 0 : 1)
}

if args.first == "--navigation-link-checks" {
    exit(ChatHistoryScene.checkNavigation() ? 0 : 1)
}

if args.first == "--profile-photos-bench" {
    guard args.count == 3, let photos = Int(args[1]), (100 ... 1_000).contains(photos),
          let opens = Int(args[2]), opens > 0 else {
        print(usage)
        exit(1)
    }
    exit(ProfilePhotosBenchScene.run(photos: photos, opens: opens) ? 0 : 1)
}

if args.first == "--reaction-popup-probe" {
    guard args.count == 4, ["reactions", "messageEffects"].contains(args[1]), ["glass", "blur", "plain"].contains(args[2]),
          let opens = Int(args[3]), opens > 0 else {
        print(usage)
        exit(1)
    }
    exit(ReactionPopupProbe.run(mode: args[1], material: args[2], opens: opens) ? 0 : 1)
}

if args.first == "--chat-list-mode-checks" {
    exit(ChatListModeScene.run(shots: option("--shots")) ? 0 : 1)
}

if args.first == "--chat-assistant-activity" {
    exit(ChatAssistantActivityScene.run(shots: option("--shots")) ? 0 : 1)
}

if args.first == "--chat-pagination-glide" {
    guard args.count == 2, let pagination = ChatHistoryLoomBench.Pagination(rawValue: args[1]) else {
        print(usage)
        exit(1)
    }
    exit(ChatPaginationGlide.run(pagination) ? 0 : 1)
}

if args.first == "--chat-projection-bench" {
    exit(ChatHistoryScene.projectionBench(printRows: args.contains("--rows")) ? 0 : 1)
}

if let i = args.firstIndex(of: "--chat-update-bench") {
    guard let options = ChatUpdateOptions(Array(args.dropFirst(i + 1)), environment: ProcessInfo.processInfo.environment) else {
        print(usage)
        exit(1)
    }
    exit(ChatUpdateBenchScene.run(options) ? 0 : 1)
}

if let i = args.firstIndex(of: "--nav-bench") {
    NavBench.run(count: i + 1 < args.count ? Int(args[i + 1]) ?? 20 : 20)
    exit(0)
}

if let i = args.firstIndex(of: "--shot"), i + 3 < args.count {
    guard let scene = Scenes.named(args[i + 1]) else { exit(1) }
    let captured = Shot.run(scene: scene, variant: args[i + 2], out: args[i + 3], update: args.contains("--update"), act: option("--act"), noise: args.contains("--noise"))
    exit(captured ? 0 : 1)
}

guard let name = args.first, !name.hasPrefix("-") else {
    print(usage)
    exit(1)
}

if name == "list" {
    for scene in Scenes.all {
        print("\(scene.name) [\(scene.variants.joined(separator: ", "))]: \(scene.summary)")
    }
    exit(0)
}

guard let scene = Scenes.named(name) else {
    print("unknown scene \(name); scenes: \(Scenes.all.map { $0.name }.joined(separator: ", "))")
    exit(1)
}

let requested = args.count > 1 && !args[1].hasPrefix("-") ? args[1] : "all"
let variants = requested == "all" ? scene.variants : [requested]
guard variants.allSatisfy(scene.variants.contains) else {
    print("unknown variant \(requested); variants: \(scene.variants.joined(separator: ", "))")
    exit(1)
}

let report = Report(runs: Int(option("--runs") ?? "") ?? 5, count: Int(option("--count") ?? "") ?? 10, warm: args.contains("--warm"))
var lines: [String] = []
var failed = false
for variant in variants {
    let (text, pass) = report.run(scene: scene, variant: variant)
    lines.append(contentsOf: text)
    failed = failed || !pass
}
let text = lines.joined(separator: "\n") + "\n"
print(text, terminator: "")
if let out = option("--out") {
    try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    try? text.write(toFile: out + "/perf-\(scene.name).txt", atomically: true, encoding: .utf8)
}
exit(failed ? 2 : 0)
