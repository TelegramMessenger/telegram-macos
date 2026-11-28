#if DEBUG
import Cocoa
import ImageIO
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import PerfLab
import ChatModeTypes
import InAppSettings
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import ColorPalette
import ThemeSettings

public enum ChatReadingMotionLab {
    public typealias Agent = (@escaping ([String: Any]) -> Void, @escaping (String) -> Void) -> String

    public static var makeContents: ((any AccountContextProtocol, URL, Agent?) -> ChatCustomContentsProtocol)?
    public static var liveWidget: ((ChatCustomContentsProtocol, Int32?, String, String) -> Int32)?
    public static var resetAgent: ((ChatCustomContentsProtocol) -> Void)?
    public static var installTrace: ((((String) -> Void)?) -> Void)?
    private static var session: ChatReadingMotionLabSession?
    private static var didStart = false

    @discardableResult public static func startIfRequested(context: any AccountContextProtocol, outputDirectory: URL) -> Bool {
        guard !didStart, let configuration = PerfLabConfiguration.fromLaunchArguments(defaultOutputDirectory: outputDirectory), configuration.lab == "ai-motion" else {
            return false
        }
        didStart = true
        ChatReadingMotionLab.progress(configuration, "requested")
        Queue.mainQueue().after(configuration.double("-PerfLabStartDelay", 3.0), {
            let session = ChatReadingMotionLabSession(context: context, configuration: configuration, completion: {
                ChatReadingMotionLab.session = nil
                if configuration.quitWhenDone {
                    NSApp.terminate(nil)
                }
            })
            ChatReadingMotionLab.session = session
            session.start()
        })
        return true
    }

    static func progress(_ configuration: PerfLabConfiguration, _ text: String) {
        let url = configuration.outputDirectory.appendingPathComponent("ai-motion-\(configuration.label).progress")
        try? FileManager.default.createDirectory(at: configuration.outputDirectory, withIntermediateDirectories: true)
        let line = String(format: "%.3f %@\n", CACurrentMediaTime(), text)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8)!)
            handle.closeFile()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

private final class ChatReadingMotionScripts {
    enum Step {
        case sleep(Double)
        case tool(String, String, String, String)
        case delta(String)
    }

    struct Script {
        let steps: [Step]
        let reply: String
    }

    private let lock = NSLock()
    private var queue: [Script] = []
    private var running = 0

    var isIdle: Bool {
        lock.lock()
        defer { lock.unlock() }
        return queue.isEmpty && running == 0
    }

    func enqueue(_ script: Script) {
        lock.lock()
        queue.append(script)
        lock.unlock()
    }

    func run(_ onProgress: @escaping ([String: Any]) -> Void, _ onDelta: @escaping (String) -> Void) -> String {
        lock.lock()
        let script = queue.isEmpty ? Script(steps: [], reply: "Done.") : queue.removeFirst()
        running += 1
        lock.unlock()
        for step in script.steps {
            switch step {
            case let .sleep(seconds):
                Thread.sleep(forTimeInterval: seconds)
            case let .tool(id, tool, label, status):
                onProgress(["type": "tool", "id": id, "tool": tool, "label": label, "status": status])
            case let .delta(text):
                onDelta(text)
            }
        }
        lock.lock()
        running -= 1
        lock.unlock()
        return script.reply
    }
}

private struct MotionScenario {
    enum Action {
        case keys(String)
        case newline
        case send(ChatReadingMotionScripts.Script)
        case ask(String)
        case voice(ChatReadingMotionScripts.Script)
        case widget(Int)
        case swipe(CGFloat, Double, Bool)
        case stop
    }

    let name: String
    let actions: [(Double, Action)]

    var textSends: Int {
        return actions.filter {
            switch $0.1 {
            case .send, .ask:
                return true
            default:
                return false
            }
        }.count
    }

    var voiceSends: Int {
        return actions.filter {
            if case .voice = $0.1 {
                return true
            }
            return false
        }.count
    }

    var widgetRows: [Int] {
        return actions.compactMap {
            if case let .widget(rows) = $0.1 {
                return rows
            }
            return nil
        }
    }
}

private func streamed(_ text: String, chunk: Int = 9, every: Double = 0.045) -> [ChatReadingMotionScripts.Step] {
    var steps: [ChatReadingMotionScripts.Step] = []
    var index = text.startIndex
    while index < text.endIndex {
        let end = text.index(index, offsetBy: chunk, limitedBy: text.endIndex) ?? text.endIndex
        steps.append(.delta(String(text[index ..< end])))
        steps.append(.sleep(every))
        index = end
    }
    return steps
}

private func bursty(_ text: String, seed: UInt64) -> [ChatReadingMotionScripts.Step] {
    var state = seed
    func next(_ bound: UInt64) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % bound)
    }
    var steps: [ChatReadingMotionScripts.Step] = []
    var index = text.startIndex
    while index < text.endIndex {
        let roll = next(100)
        let size = roll < 15 ? 1 + next(3) : roll < 85 ? 4 + next(20) : 25 + next(36)
        let end = text.index(index, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
        steps.append(.delta(String(text[index ..< end])))
        index = end
        let pause = next(100)
        if pause < 25 {
            continue
        } else if pause < 90 {
            steps.append(.sleep(Double(5 + next(70)) / 1000))
        } else {
            steps.append(.sleep(Double(120 + next(130)) / 1000))
        }
    }
    return steps
}

private let shortAnswer = "It is sunny and 31°C in Dubai right now, with a light breeze from the north-west. The evening should stay clear, so it is a good time for a walk along the creek."
private let longAnswer = (1 ... 14).map { "Point \($0): the scripted agent keeps writing so that the reply grows past the viewport and the content has to glide up while new lines keep arriving." }.joined(separator: " ")
private let markdownAnswer = "## Trip plan\n\n" + (1 ... 8).map { "- Day \($0): visit the old town, have lunch near the harbour and walk back along the water before sunset." }.joined(separator: "\n") + "\n\nEnjoy the trip!"
private let mixedAnswer = "## Summary\n\nThe scripted agent answers in bursts, the way a real model does when the network batches tokens.\n\n" + (1 ... 6).map { "\($0). A point with **bold** words, `code` and a [link](https://telegram.org) that keeps the layout busy." }.joined(separator: "\n") + "\n\n```\nlet value = 42\nprint(value)\n```\n\nThat is all."

private let labWidgetHTML = #"""
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
* { box-sizing: border-box; }
body { margin: 0; font: 13px/1.3 -apple-system, system-ui, sans-serif; color: var(--tg-theme-text-color); background: transparent; }
.row { height: 22px; margin: 0 0 4px; padding: 3px 8px; border-radius: 6px; background: var(--tg-theme-secondary-bg-color); }
</style>
</head>
<body>
<div id="rows"></div>
<script>
function render() {
  var data = null;
  try { data = JSON.parse(TelegramWidget.chatData || 'null'); } catch (e) {}
  var count = data && data.rows ? data.rows : 1;
  var html = '';
  for (var i = 0; i < count; i++) html += '<div class="row">Step ' + (i + 1) + '</div>';
  document.getElementById('rows').innerHTML = html;
}
TelegramWidget.onEvent('chatDataChanged', render);
render();
TelegramWidget.ready();
</script>
</body>
</html>
"""#

private let widgetRowHeight: CGFloat = 26

private typealias Script = ChatReadingMotionScripts.Script

private let scriptedScenarios: [MotionScenario] = [
    MotionScenario(name: "tool-turn", actions: [
        (0.0, .keys("What is the weather in Dubai today?")),
        (0.15, .send(Script(steps: [.sleep(0.35), .tool("a", "web_search", "Dubai weather now", "running"), .sleep(0.45), .tool("b", "browser_open", "weather.example.com", "running"), .sleep(0.35), .tool("a", "web_search", "", "completed")] + streamed(String(shortAnswer.prefix(70))) + [.tool("c", "terminal", "date", "running"), .sleep(0.2), .tool("b", "browser_open", "", "completed"), .tool("c", "terminal", "", "completed")] + streamed(String(shortAnswer.dropFirst(70))), reply: shortAnswer)))
    ]),
    MotionScenario(name: "activity-markdown", actions: [
        (0.0, .keys("Check the logs and summarize")),
        (0.15, .send(Script(steps: [.sleep(0.3), .tool("a", "terminal", "tail -n 200 app.log", "running"), .sleep(0.4), .tool("a", "terminal", "", "completed")] + bursty(String(mixedAnswer.prefix(260)), seed: 42) + [.tool("b", "web_search", "error codes", "running"), .sleep(0.3), .tool("b", "web_search", "", "completed")] + bursty(String(mixedAnswer.dropFirst(260)), seed: 43), reply: mixedAnswer)))
    ]),
    MotionScenario(name: "long-markdown", actions: [
        (0.0, .keys("Plan a trip for eight days")),
        (0.15, .send(Script(steps: [.sleep(0.5)] + streamed(markdownAnswer, chunk: 7, every: 0.04), reply: markdownAnswer)))
    ]),
    MotionScenario(name: "overflow", actions: [
        (0.0, .keys("Tell me everything")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(longAnswer, chunk: 11, every: 0.035), reply: longAnswer)))
    ]),
    MotionScenario(name: "double-send", actions: [
        (0.0, .keys("First question")),
        (0.1, .send(Script(steps: [.sleep(0.6)] + streamed(shortAnswer), reply: shortAnswer))),
        (0.0, .keys("And a second one")),
        (0.0, .send(Script(steps: [.sleep(0.4)] + streamed(String(shortAnswer.prefix(90))), reply: String(shortAnswer.prefix(90)))))
    ]),
    MotionScenario(name: "send-mid-stream", actions: [
        (0.0, .keys("Write a long answer")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(longAnswer, chunk: 10, every: 0.04), reply: longAnswer))),
        (0.6, .keys("Meanwhile, one more thing")),
        (0.1, .send(Script(steps: [.sleep(0.4)] + streamed(String(shortAnswer.prefix(80))), reply: String(shortAnswer.prefix(80)))))
    ]),
    MotionScenario(name: "multiline-send", actions: [
        (0.0, .keys("Line one")), (0.0, .newline), (0.0, .keys("Line two")), (0.0, .newline), (0.0, .keys("Line three")), (0.0, .newline), (0.0, .keys("Line four")), (0.0, .newline), (0.0, .keys("Line five")),
        (0.2, .send(Script(steps: [.sleep(0.4)] + streamed(String(shortAnswer.prefix(100))), reply: String(shortAnswer.prefix(100)))))
    ]),
    MotionScenario(name: "stop", actions: [
        (0.0, .keys("Start and then stop")),
        (0.15, .send(Script(steps: [.sleep(0.3), .tool("a", "web_search", "something long", "running"), .sleep(0.3)] + streamed(longAnswer, chunk: 10, every: 0.05), reply: longAnswer))),
        (1.3, .stop)
    ]),
    MotionScenario(name: "silent-tools", actions: [
        (0.0, .keys("Just run the tools")),
        (0.15, .send(Script(steps: [.sleep(0.3), .tool("a", "terminal", "ls", "running"), .sleep(0.4), .tool("b", "terminal", "pwd", "running"), .sleep(0.3), .tool("a", "terminal", "", "completed"), .tool("b", "terminal", "", "completed"), .sleep(0.2)], reply: "")))
    ]),
    MotionScenario(name: "bursty", actions: [
        (0.0, .keys("Answer like a real model")),
        (0.15, .send(Script(steps: [.sleep(0.4)] + bursty(longAnswer, seed: 7), reply: longAnswer)))
    ]),
    MotionScenario(name: "bursty-markdown", actions: [
        (0.0, .keys("Bursty markdown please")),
        (0.15, .send(Script(steps: [.sleep(0.25), .tool("a", "web_search", "bursts", "running"), .sleep(0.3), .tool("a", "web_search", "", "completed")] + bursty(mixedAnswer, seed: 1234), reply: mixedAnswer)))
    ]),
    MotionScenario(name: "type-while-streaming", actions: [
        (0.0, .keys("Keep writing")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + bursty(longAnswer, seed: 99), reply: longAnswer))),
        (0.4, .keys("While the answer streams I keep typing a long follow up that wraps over several lines")),
        (0.0, .newline),
        (0.0, .keys("and a new paragraph too")),
        (0.3, .send(Script(steps: [.sleep(0.3)] + streamed(String(shortAnswer.prefix(80))), reply: String(shortAnswer.prefix(80)))))
    ]),
    MotionScenario(name: "voice", actions: [
        (0.0, .voice(Script(steps: [.sleep(0.5)] + streamed(shortAnswer, chunk: 8, every: 0.04), reply: shortAnswer)))
    ]),
    MotionScenario(name: "voice-mid-stream", actions: [
        (0.0, .keys("Talk to me")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(longAnswer, chunk: 10, every: 0.04), reply: longAnswer))),
        (0.8, .voice(Script(steps: [.sleep(0.4)] + streamed(String(shortAnswer.prefix(90))), reply: String(shortAnswer.prefix(90)))))
    ]),
    MotionScenario(name: "widget-live", actions: [
        (0.0, .keys("Show progress while you answer")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(longAnswer, chunk: 9, every: 0.05), reply: longAnswer))),
        (0.6, .widget(2)), (0.45, .widget(5)), (0.45, .widget(3)), (0.4, .widget(8)), (0.5, .widget(1)), (0.45, .widget(6))
    ]),
    MotionScenario(name: "widget-above", actions: [
        (0.0, .widget(3)),
        (0.3, .keys("Widget above my question")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(String(longAnswer.prefix(600)), chunk: 9, every: 0.045), reply: String(longAnswer.prefix(600))))),
        (0.5, .widget(6)), (0.5, .widget(2)), (0.5, .widget(9))
    ]),
    MotionScenario(name: "scroll-bounce-send", actions: [
        (0.0, .widget(3)),
        (0.3, .keys("Scroll then send")),
        (0.2, .swipe(110, 0.2, false)),
        (0.3, .swipe(-160, 0.2, false)),
        (0.22, .send(Script(steps: [.sleep(0.3)] + streamed(String(longAnswer.prefix(400)), chunk: 9, every: 0.06), reply: String(longAnswer.prefix(400))))),
        (1.8, .widget(7)), (0.5, .widget(2))
    ]),
    MotionScenario(name: "scroll-read-stream", actions: [
        (0.0, .keys("Read while it streams")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(longAnswer, chunk: 10, every: 0.05), reply: longAnswer))),
        (1.2, .swipe(220, 0.25, true)),
        (1.4, .swipe(-480, 0.25, true))
    ]),
    MotionScenario(name: "flick-during-send", actions: [
        (0.0, .keys("Flick right after sending")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(String(longAnswer.prefix(500)), chunk: 9, every: 0.05), reply: String(longAnswer.prefix(500))))),
        (0.08, .swipe(-140, 0.15, true))
    ]),
    MotionScenario(name: "fling-at-rest", actions: [
        (0.0, .keys("Short one")),
        (0.15, .send(Script(steps: [.sleep(0.2)] + streamed(String(shortAnswer.prefix(60)), chunk: 20, every: 0.04), reply: String(shortAnswer.prefix(60))))),
        (2.6, .swipe(220, 0.25, true)),
        (1.4, .swipe(-480, 0.25, true))
    ]),
    MotionScenario(name: "widget-above-late", actions: [
        (0.0, .widget(3)),
        (0.3, .keys("And another question")),
        (0.15, .send(Script(steps: [.sleep(0.3)] + streamed(String(longAnswer.prefix(500)), chunk: 9, every: 0.06), reply: String(longAnswer.prefix(500))))),
        (1.6, .widget(7)), (0.45, .widget(2)), (0.45, .widget(9)), (0.4, .widget(4)), (0.45, .widget(8))
    ]),
]

private let realScenarios: [MotionScenario] = [
    MotionScenario(name: "real-prose", actions: [
        (0.0, .ask("Motion test. Do not use any tools. Write four short paragraphs, in plain prose, about how suspension bridges carry their load."))
    ]),
    MotionScenario(name: "real-markdown", actions: [
        (0.0, .ask("Motion test. Do not use any tools. Give me a markdown list of ten tips for writing clear emails, one or two sentences each, under a heading."))
    ]),
]

private struct ThemePass {
    let name: String
    let bubbled: Bool
    let gradient: Bool
    let make: ((TelegramPresentationTheme) -> TelegramPresentationTheme)?
}

private let themePasses: [ThemePass] = [
    ThemePass(name: "current", bubbled: true, gradient: false, make: nil),
    ThemePass(name: "plain", bubbled: false, gradient: false, make: { original in
        return generateTheme(palette: original.colors, cloudTheme: original.cloudTheme, bubbled: false, fontSize: original.fontSize, wallpaper: original.wallpaper)
    }),
    ThemePass(name: "gradient", bubbled: true, gradient: true, make: { original in
        let palette = original.colors.withAccentColor(PaletteAccentColor(NSColor(0x3e88f7), [NSColor(0x2b9bff), NSColor(0x8a5cf6), NSColor(0xe0559b)]))
        let wallpaper = ThemeWallpaper(wallpaper: .gradient(nil, [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884], nil), associated: nil)
        return generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: original.fontSize, wallpaper: wallpaper)
    }),
]

private final class ChatReadingMotionLabSession {
    private struct Result {
        var performs = 0
        var continuityMax: CGFloat = 0
        var violations: [String] = []
        var overlapMax: CGFloat = 0
        var overlaps = 0
        var holeMax: CGFloat = 0
        var holes = 0
        var pops = 0
        var reversals = 0
        var foreign = Set<String>()
        var driftMax: CGFloat = 0
        var samples = 0
        var bubbles = 0
        var flights = 0
        var voiceFlights = 0
        var handoffs = 0
        var handoffMax: CGFloat = 0
        var gradientSamples = 0
        var gradientTravelMax: CGFloat = 0
        var gradientSlipMax: CGFloat = 0
        var flightGradientTravelMax: CGFloat = 0
        var widgetHeights: [CGFloat] = []
        var gradientSpreadMax: CGFloat = 0
        var slipEvents = 0
        var gradientRestSamples = 0
        var trackingMax: CGFloat = 0
        var anchorDriftMax: CGFloat = 0
        var anchorSamples = 0
        var anchorEvents = 0
        var overscrollSnaps = 0
        var unstartedSamples = 0
        var longTurns = 0
        var longestTurn: CFTimeInterval = 0
        var sampleTime: CFTimeInterval = 0
        var sampleMax: CFTimeInterval = 0
        var trackingEvents = 0
        var keys = 0
        var notes: [String] = []
        var events: [String] = []
        var clockMisses = 0
    }

    private struct Key {
        let characters: String
        let ignoring: String
        let code: UInt16
        let flags: NSEvent.ModifierFlags
        let typed: String
    }

    private enum Phase {
        case idle
        case settling(CFTimeInterval)
        case running
    }

    private let context: any AccountContextProtocol
    private let configuration: PerfLabConfiguration
    private let completion: () -> Void
    private let scripts = ChatReadingMotionScripts()
    private let directory: URL
    private let realAgent: Bool
    private let scenarios: [MotionScenario]
    private let passes: [ThemePass]
    private var originalTheme: TelegramPresentationTheme?
    private var contents: ChatCustomContentsProtocol?
    private weak var controller: (any ChatControllerKind)?
    private var timer: Foundation.Timer?
    private var phase: Phase = .idle
    private var passIndex = 0
    private var index = 0
    private var scenarioStart: CFTimeInterval = 0
    private var pending: [(Double, MotionScenario.Action)] = []
    private var actionDone: CFTimeInterval = 0
    private var keyQueue: [Key] = []
    private var nextKey: CFTimeInterval = 0
    private var typed = ""
    private var widgetId: Int32?
    private var knownWidgets = Set<AnyHashable>()
    private var widgetRow: AnyHashable?
    private var lastShown: [AnyHashable: (shown: CGFloat, model: CGFloat)] = [:]
    private var voiceCount = 0
    private var lastActivity: CFTimeInterval = 0
    private var result = Result()
    private var results: [(String, Result)] = []
    private var traces: [AnyHashable: [(CFTimeInterval, CGFloat, CFTimeInterval)]] = [:]
    private var anchorRest: (id: AnyHashable, top: CGFloat)?
    private var loggedFontSides = Set<String>()
    private var fontSeen: [AnyHashable: CFTimeInterval] = [:]
    private var gradientRecent: [String: [String]] = [:]
    private var scrollMonitor: Any?
    private var userScrollUntil: CFTimeInterval = 0
    private var gestureQueue: [(phase: Int64, momentum: Int64, delta: CGFloat, point: NSPoint)] = []
    private var bounceEntries: [CFTimeInterval] = []
    private var landings: [AnyHashable: CFTimeInterval] = [:]
    private var gaps: [AnyHashable: [(CFTimeInterval, CGFloat)]] = [:]
    private var rowViews: [AnyHashable: ObjectIdentifier] = [:]
    private var replaced: [AnyHashable: CFTimeInterval] = [:]
    private var visibleIds = Set<AnyHashable>()
    private var structureChanged: CFTimeInterval = 0
    private var flyingSeen = Set<AnyHashable>()
    private var flyingNow = Set<AnyHashable>()
    private var voiceSeen = Set<AnyHashable>()
    private var voiceNow = Set<AnyHashable>()
    private var voiceViews: [AnyHashable: (view: NSView, until: CFTimeInterval)] = [:]
    private var gradientRange: [String: (min: CGFloat, max: CGFloat, minX: CGFloat, maxX: CGFloat)] = [:]
    private var restOrigins: [CGPoint] = []
    private var activity: NSObjectProtocol?
    private var names: [AnyHashable: String] = [:]
    private var lastOffset: CGFloat?
    private var lastDocumentPosition: CGFloat?
    private var documentMoved: CFTimeInterval = 0
    private var glideIdentity: [CGFloat] = []
    private var glideChanged: CFTimeInterval = 0
    private var performsSinceSample = 0
    private let hammerMessages = Atomic<[Message]>(value: [])
    private let hammering = Atomic<Bool>(value: false)
    private let hammerRounds = Atomic<Int>(value: 0)
    private var hammerRefreshed: CFTimeInterval = 0
    private var turnObserver: CFRunLoopObserver?
    private var turnStart: CFTimeInterval = 0

    private func name(_ id: AnyHashable) -> String {
        return names[id] ?? "\(id)"
    }

    private func event(_ text: String) {
        result.events.append(String(format: "%.3f %@", CACurrentMediaTime() - scenarioStart, text))
    }

    private func violation(_ text: String) {
        if result.violations.count < 14 {
            result.violations.append(String(format: "%.3f %@", CACurrentMediaTime() - scenarioStart, text))
        }
    }

    init(context: any AccountContextProtocol, configuration: PerfLabConfiguration, completion: @escaping () -> Void) {
        self.context = context
        self.configuration = configuration
        self.completion = completion
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("ai-motion-lab-\(UUID().uuidString)")
        self.realAgent = configuration.arguments["-PerfLabRealAgent"] != nil
        let only = configuration.string("-PerfLabOnly", "").split(separator: ",").map(String.init)
        let all = realAgent ? realScenarios : scriptedScenarios
        self.scenarios = only.isEmpty ? all : all.filter { scenario in only.contains(where: { scenario.name.contains($0) }) }
        let names = configuration.string("-PerfLabThemes", realAgent ? "current" : "current,plain,gradient").split(separator: ",").map(String.init)
        self.passes = themePasses.filter { names.contains($0.name) }
    }

    private func makeController<C: AccountContextProtocol>(context: C, contents: ChatCustomContentsProtocol) -> any ChatControllerKind {
        return ChatController(context: context, chatLocation: .peer(context.peerId), mode: .customChatContents(contents: contents))
    }

    func start() {
        ChatReadingMotionLab.progress(configuration, "session start")
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled], reason: "AI motion lab")
        guard let make = ChatReadingMotionLab.makeContents else {
            results.append(("setup", Result(notes: ["makeContents hook is not installed"])))
            finish()
            return
        }
        originalTheme = theme
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scripts = self.scripts
        let agent: ChatReadingMotionLab.Agent? = realAgent ? nil : { onProgress, onDelta in
            return scripts.run(onProgress, onDelta)
        }
        let contents = make(context, directory, agent)
        self.contents = contents
        let controller = makeController(context: context, contents: contents)
        self.controller = controller
        context.bindings.rootNavigation().push(controller)
        Queue.mainQueue().after(configuration.double("-PerfLabOpenWait", 2.5), { [weak self] in
            self?.begin()
        })
    }

    private func begin() {
        guard let controller, let readingSpace = controller.debugReadingSpace else {
            results.append(("setup", Result(notes: ["the AI chat has no reading space"])))
            finish()
            return
        }
        guard let window = controller.genericView.window else {
            results.append(("setup", Result(notes: ["the chat is not in a window (locked?)"])))
            finish()
            return
        }
        ChatReadingMotionLab.progress(configuration, "begin key \(window.isKeyWindow) send \(FastSettings.sendingType.rawValue) passes \(passes.map { $0.name }) scenarios \(scenarios.count)")
        if !window.isKeyWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        readingSpace.debugObserver = { [weak self] before, after, jumps in
            self?.observe(before: before, after: after, jumps: jumps)
        }
        controller.debugTextSendFlight?.debugLog = { [weak self] text in
            self?.event("flight: " + text)
        }
        ChatReadingMotionLab.installTrace?({ [weak self] text in
            Queue.mainQueue().async {
                self?.event("agent: " + text)
            }
        })
        let timer = Foundation.Timer(timeInterval: 1.0 / 120.0, repeats: true, block: { [weak self] _ in
            self?.tick()
        })
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0, { [weak self] _, activity in
            guard let self else {
                return
            }
            let now = CACurrentMediaTime()
            if activity == .afterWaiting {
                self.turnStart = now
            } else if self.turnStart > 0, case .running = self.phase {
                let length = now - self.turnStart
                if length > 0.012 {
                    self.result.longTurns += 1
                    self.result.longestTurn = max(self.result.longestTurn, length)
                    if length > 0.025, self.result.events.count < 500 {
                        self.event(String(format: "long turn %.1f ms", length * 1000))
                    }
                }
            }
        })
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.turnObserver = observer
        startHammer()
        startPass()
    }

    private func startHammer() {
        guard let contents, configuration.double("-PerfLabHammer", 0) != 0 else {
            return
        }
        _ = hammering.swap(true)
        let running = hammering
        let messages = hammerMessages
        let rounds = hammerRounds
        DispatchQueue.global(qos: .utility).async {
            while running.with({ $0 }) {
                _ = contents.kind
                for message in messages.with({ $0 }) {
                    _ = contents.isThinking(message)
                    _ = contents.activity(message)
                    _ = contents.sideAction(message)
                    _ = contents.authorAvatarPeers(message)
                }
                _ = rounds.modify { $0 + 1 }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
    }

    private func refreshHammer(_ table: TableView, now: CFTimeInterval) {
        guard now - hammerRefreshed > 0.2 else {
            return
        }
        hammerRefreshed = now
        var messages: [Message] = []
        table.enumerateItems(with: { item in
            if let message = (item as? ChatRowItem)?.message {
                messages.append(message)
            }
            return true
        })
        _ = hammerMessages.swap(messages)
    }

    private func startPass() {
        guard passIndex < passes.count else {
            finish()
            return
        }
        let pass = passes[passIndex]
        ChatReadingMotionLab.progress(configuration, "pass \(pass.name)")
        index = 0
        if let make = pass.make, let original = originalTheme {
            telegramUpdateTheme(make(original), window: controller?.genericView.window as? Window, animated: false)
            phase = .settling(CACurrentMediaTime() + 2.0)
        } else {
            phase = .settling(CACurrentMediaTime() + 0.3)
        }
    }

    private func startScenario() {
        guard index < scenarios.count else {
            passIndex += 1
            startPass()
            return
        }
        let scenario = scenarios[index]
        ChatReadingMotionLab.progress(configuration, "scenario \(passes[passIndex].name)/\(scenario.name)")
        result = Result()
        traces.removeAll()
        gaps.removeAll()
        landings.removeAll()
        anchorRest = nil
        gestureQueue.removeAll()
        bounceEntries.removeAll()
        userScrollUntil = 0
        replaced.removeAll()
        flyingSeen.removeAll()
        voiceSeen.removeAll()
        voiceViews.removeAll()
        gradientRange.removeAll()
        gradientRecent.removeAll()
        keyQueue.removeAll()
        typed = ""
        widgetId = nil
        widgetRow = nil
        lastShown.removeAll()
        pending = scenario.actions
        scenarioStart = CACurrentMediaTime()
        actionDone = scenarioStart
        lastActivity = scenarioStart
        phase = .running
        focusInput()
    }

    private func focusInput() {
        guard let controller, let window = controller.genericView.window else {
            return
        }
        let input = controller.genericView.inputView.textView.inputView
        if window.firstResponder !== input {
            window.makeFirstResponder(input)
        }
    }

    private func observe(before: [AnyHashable: CGFloat], after: [AnyHashable: CGFloat], jumps: [AnyHashable: CGFloat]) {
        result.performs += 1
        performsSinceSample += 1
        lastActivity = CACurrentMediaTime()
        for (id, top) in before {
            guard let next = after[id] else {
                continue
            }
            let error = abs(next - top - (jumps[id] ?? 0))
            result.continuityMax = max(result.continuityMax, error)
            if error >= 0.5 {
                violation(String(format: "continuity %@ off by %.2f", name(id), error))
            }
        }
    }

    private static let keyCodes: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, " ": 49, "`": 50]
    private static let shifted: [Character: Character] = ["?": "/", "!": "1", ":": ";", "\"": "'", "(": "9", ")": "0", "_": "-", "+": "="]

    private func enqueueKeys(_ text: String) {
        for character in text {
            let lower = Character(character.lowercased())
            if let code = ChatReadingMotionLabSession.keyCodes[character] {
                keyQueue.append(Key(characters: String(character), ignoring: String(character), code: code, flags: [], typed: String(character)))
            } else if character.isUppercase, let code = ChatReadingMotionLabSession.keyCodes[lower] {
                keyQueue.append(Key(characters: String(character), ignoring: String(lower), code: code, flags: .shift, typed: String(character)))
            } else if let base = ChatReadingMotionLabSession.shifted[character], let code = ChatReadingMotionLabSession.keyCodes[base] {
                keyQueue.append(Key(characters: String(character), ignoring: String(base), code: code, flags: .shift, typed: String(character)))
            } else {
                violation("no key for \(character)")
            }
        }
    }

    private func enqueueReturn(send: Bool) {
        let commandSends = FastSettings.sendingType == .cmdEnter
        let flags: NSEvent.ModifierFlags = send ? (commandSends ? .command : []) : (commandSends ? [] : .shift)
        keyQueue.append(Key(characters: "\r", ignoring: "\r", code: 36, flags: flags, typed: send ? "" : "\n"))
    }

    private func press(_ key: Key) {
        guard let controller, let window = controller.genericView.window else {
            return
        }
        let time = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: key.flags, timestamp: time, windowNumber: window.windowNumber, context: nil, characters: key.characters, charactersIgnoringModifiers: key.ignoring, isARepeat: false, keyCode: key.code), let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: key.flags, timestamp: time + 0.01, windowNumber: window.windowNumber, context: nil, characters: key.characters, charactersIgnoringModifiers: key.ignoring, isARepeat: false, keyCode: key.code) else {
            violation("could not make a key event")
            return
        }
        result.keys += 1
        if key.code == 36, key.typed.isEmpty {
            let input = controller.chatInteraction.presentation.effectiveInput.inputText
            if input != typed {
                violation("the input holds \(input.debugDescription) instead of \(typed.debugDescription) before send")
            }
            typed = ""
        } else {
            typed += key.typed
        }
        window.sendEvent(down)
        window.sendEvent(up)
    }

    private func perform(_ action: MotionScenario.Action) {
        guard controller != nil else {
            return
        }
        lastActivity = CACurrentMediaTime()
        switch action {
        case let .keys(text):
            event("type \(text.count) keys")
            focusInput()
            enqueueKeys(text)
        case .newline:
            enqueueReturn(send: false)
        case let .send(script):
            event("send")
            scripts.enqueue(script)
            enqueueReturn(send: true)
        case let .ask(text):
            event("ask")
            focusInput()
            enqueueKeys(text)
            enqueueReturn(send: true)
        case let .voice(script):
            event("voice")
            scripts.enqueue(script)
            sendVoice()
        case let .widget(rows):
            guard let contents, let live = ChatReadingMotionLab.liveWidget else {
                violation("liveWidget hook is not installed")
                return
            }
            event("widget \(rows) rows")
            if widgetId == nil, let table = self.controller?.genericView.tableView {
                knownWidgets.removeAll()
                table.enumerateItems(with: { item in
                    if item is ChatHTMLRowItem {
                        self.knownWidgets.insert(item.stableId)
                    }
                    return true
                })
            }
            widgetId = live(contents, widgetId, labWidgetHTML, "{\"rows\":\(rows)}")
        case let .swipe(distance, duration, momentum):
            event(String(format: "swipe %.0f over %.2f s%@", distance, duration, momentum ? " with momentum" : ""))
            swipe(distance, duration: duration, momentum: momentum)
        case .stop:
            event("stop")
            contents?.stopAnswering()
        }
    }

    private static let scrollMarker: Int64 = 0x4149_4D4F
    private static var fakeMouse: NSPoint?
    private static var installedScrollHooks = false

    private static func installScrollHooks() {
        guard !installedScrollHooks else {
            return
        }
        installedScrollHooks = true
        let responsive = NSSelectorFromString("isCompatibleWithResponsiveScrolling")
        let never: @convention(block) (AnyObject) -> Bool = { _ in
            return false
        }
        let neverImplementation = imp_implementationWithBlock(never)
        for cls in [ScrollView.self, TableView.self, TableRowView.self] as [AnyClass] {
            if let method = class_getClassMethod(cls, responsive) {
                method_setImplementation(method, neverImplementation)
            }
        }
        let selector = #selector(getter: NSWindow.mouseLocationOutsideOfEventStream)
        guard let original = class_getInstanceMethod(NSWindow.self, selector) else {
            return
        }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSPoint
        let originalFunction = unsafeBitCast(method_getImplementation(original), to: Getter.self)
        let block: @convention(block) (AnyObject) -> NSPoint = { object in
            if let point = ChatReadingMotionLabSession.fakeMouse {
                return point
            }
            return originalFunction(object, selector)
        }
        let replacement = imp_implementationWithBlock(block)
        if !class_addMethod(Window.self, selector, replacement, method_getTypeEncoding(original)), let method = class_getInstanceMethod(Window.self, selector) {
            method_setImplementation(method, replacement)
        }
    }

    private static func attach(_ event: NSEvent, to window: NSWindow, at point: NSPoint) {
        let base = Unmanaged.passUnretained(event).toOpaque()
        if let ivar = class_getInstanceVariable(NSEvent.self, "_window") {
            object_setIvar(event, ivar, window)
        }
        if let ivar = class_getInstanceVariable(NSEvent.self, "_windowNumber") {
            base.advanced(by: ivar_getOffset(ivar)).assumingMemoryBound(to: Int.self).pointee = window.windowNumber
        }
        if let ivar = class_getInstanceVariable(NSEvent.self, "_location") {
            base.advanced(by: ivar_getOffset(ivar)).assumingMemoryBound(to: CGPoint.self).pointee = point
        }
    }

    private func postGestureEvent(_ now: CFTimeInterval) {
        guard !gestureQueue.isEmpty, let window = controller?.genericView.window else {
            return
        }
        let item = gestureQueue.removeFirst()
        if gestureQueue.isEmpty {
            userScrollUntil = now + 0.9
        }
        let screen = window.convertPoint(toScreen: item.point)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(item.delta.rounded()), wheel2: 0, wheel3: 0) else {
            return
        }
        cg.location = CGPoint(x: screen.x, y: primaryHeight - screen.y)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: Double(item.delta))
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(item.delta))
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: item.phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: item.momentum)
        cg.setIntegerValueField(.eventSourceUserData, value: ChatReadingMotionLabSession.scrollMarker)
        cg.timestamp = CGEventTimestamp(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        guard let event = NSEvent(cgEvent: cg) else {
            return
        }
        ChatReadingMotionLabSession.fakeMouse = item.point
        NSApp.postEvent(event, atStart: false)
    }

    private func swipe(_ distance: CGFloat, duration: Double, momentum: Bool) {
        guard let controller, controller.genericView.window != nil else {
            return
        }
        Self.installScrollHooks()
        if scrollMonitor == nil {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
                guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == ChatReadingMotionLabSession.scrollMarker, event.window == nil, let window = self?.controller?.genericView.window, let point = ChatReadingMotionLabSession.fakeMouse else {
                    return event
                }
                ChatReadingMotionLabSession.attach(event, to: window, at: point)
                window.sendEvent(event)
                return nil
            })
        }
        let table = controller.genericView.tableView
        let point = table.convert(NSMakePoint(table.bounds.midX, table.bounds.midY), to: nil)
        let steps = max(4, Int(duration * 120))
        let ramp = min(6, steps / 3)
        var weights: [CGFloat] = []
        for index in 0 ..< steps {
            let rise = index < ramp ? CGFloat(index + 1) / CGFloat(ramp + 1) : 1
            let fall = momentum || index < steps - ramp ? 1 : CGFloat(steps - index) / CGFloat(ramp + 1)
            weights.append(min(rise, fall))
        }
        let total = weights.reduce(0, +)
        var events: [(phase: Int64, momentum: Int64, delta: CGFloat)] = []
        for (index, weight) in weights.enumerated() {
            events.append((index == 0 ? 1 : 2, 0, distance * weight / total))
        }
        events.append((4, 0, 0))
        if momentum {
            var velocity = events[events.count - 2].delta
            events.append((0, 1, velocity))
            while abs(velocity) > 0.5 {
                velocity *= 0.93
                events.append((0, 2, velocity))
            }
            events.append((0, 3, 0))
        }
        gestureQueue.append(contentsOf: events.map { (phase: $0.phase, momentum: $0.momentum, delta: $0.delta, point: point) })
        userScrollUntil = .greatestFiniteMagnitude
    }

    private func sendVoice() {
        guard let controller, let window = controller.genericView.window, let content = window.contentView else {
            return
        }
        let input = controller.genericView.inputView
        let anchor = input.convert(NSMakePoint(input.bounds.maxX - 34, input.bounds.midY), to: content)
        let overlay = ChatRecorderOverlayView(frame: NSMakeRect(anchor.x - 50, anchor.y - 50, 100, 100))
        content.addSubview(overlay)
        if controller.chatInteraction.voiceSendFlight?.launch(overlay: overlay) != true {
            overlay.removeFromSuperview()
            violation("the voice flight refused to launch")
        }
        voiceCount += 1
        let url = directory.appendingPathComponent("voice-\(voiceCount).ogg")
        try? Data(repeating: 0x4f, count: 4096).write(to: url)
        let waveform = Data((0 ..< 63).map { UInt8(truncatingIfNeeded: ($0 * 37 + 11) % 251) })
        let id = Int64.random(in: 1 ... Int64.max)
        let data = RecordedAudioData(compressedData: Data(), duration: 3.4, waveform: waveform, id: id, path: url.path)
        controller.chatInteraction.sendMedia([VoiceSenderContainer(data: data, id: id, isOneTime: false)])
    }

    private func tick() {
        let now = CACurrentMediaTime()
        switch phase {
        case .idle:
            return
        case let .settling(until):
            if now >= until {
                startScenario()
            }
            return
        case .running:
            break
        }
        let elapsed = now - scenarioStart
        postGestureEvent(now)
        sample(now)
        let spent = CACurrentMediaTime() - now
        result.sampleTime += spent
        result.sampleMax = max(result.sampleMax, spent)
        if !keyQueue.isEmpty {
            if now >= nextKey {
                press(keyQueue.removeFirst())
                nextKey = now + configuration.double("-PerfLabKeyInterval", 0.03)
                lastActivity = now
                if keyQueue.isEmpty {
                    actionDone = now
                }
            }
        } else {
            while keyQueue.isEmpty, let first = pending.first, now >= actionDone + first.0 {
                pending.removeFirst()
                actionDone = now
                perform(first.1)
            }
        }
        let busy = contents?.isAnswering == true || !scripts.isIdle || !keyQueue.isEmpty
        if busy {
            lastActivity = now
        }
        let timedOut = elapsed > (realAgent ? 150 : 40)
        if timedOut {
            violation("scenario timed out (answering \(contents?.isAnswering == true), scripts idle \(scripts.isIdle), keys \(keyQueue.count))")
        }
        if timedOut || (pending.isEmpty && !busy && now - lastActivity > 1.6) {
            finishScenario()
        }
    }

    private func finishScenario() {
        let scenario = scenarios[index]
        let pass = passes[passIndex]
        restCheck()
        evaluateTraces()
        if pass.bubbled, result.flights < scenario.textSends {
            violation("\(result.flights) text flights for \(scenario.textSends) sends")
        }
        if result.voiceFlights < scenario.voiceSends {
            violation("\(result.voiceFlights) voice flights for \(scenario.voiceSends) voice sends")
        }
        if pass.gradient, result.gradientSamples == 0 {
            violation("no gradient bubble was sampled")
        }
        if realAgent, let table = controller?.genericView.tableView {
            var texts: [String] = []
            table.enumerateItems(with: { item in
                if let message = (item as? ChatRowItem)?.message, message.flags.contains(.Incoming) {
                    texts.append(message.text)
                }
                return texts.count < 1
            })
            let reply = texts.first ?? ""
            event("reply: " + String(reply.prefix(160)).replacingOccurrences(of: "\n", with: " "))
            var recent: [String] = []
            table.enumerateItems(with: { item in
                if let message = (item as? ChatRowItem)?.message {
                    recent.append((message.flags.contains(.Incoming) ? "in " : "out ") + String(message.text.prefix(40)).replacingOccurrences(of: "\n", with: " "))
                }
                return recent.count < 5
            })
            event("answering \(contents?.isAnswering == true) kind \(String(describing: contents?.kind).prefix(120)) recent " + recent.joined(separator: " | "))
            if reply.count < 200 {
                violation("the agent replied with \(reply.count) characters")
            }
        }
        let rows = scenario.widgetRows
        if let low = rows.min(), let high = rows.max(), high > low {
            let heights = result.widgetHeights
            let spread = (heights.max() ?? 0) - (heights.min() ?? 0)
            let expected = CGFloat(high - max(low, 2)) * widgetRowHeight
            if Set(heights).count < Set(rows).count - 1 || spread < expected - 4 {
                violation(String(format: "the widget took heights %@ for rows %@ (spread %.0f, expected %.0f)", heights.map { String(format: "%.0f", $0) }.joined(separator: ","), rows.description, spread, expected))
            }
        }
        results.append(("\(pass.name)/\(scenario.name)", result))
        index += 1
        phase = .settling(CACurrentMediaTime() + 0.2)
    }

    private func sample(_ now: CFTimeInterval) {
        guard let controller, let readingSpace = controller.debugReadingSpace else {
            return
        }
        let table = controller.genericView.tableView
        guard table.window != nil else {
            return
        }
        if configuration.double("-PerfLabFlush", 1) != 0 {
            CATransaction.flush()
        }
        if configuration.double("-PerfLabSynchronize", 1) != 0 {
            readingSpace.synchronize()
            if configuration.double("-PerfLabFlush", 1) != 0 {
                CATransaction.flush()
            }
        }
        result.samples += 1
        let frameTime = readingSpace.debugPresentationTime() ?? now
        refreshHammer(table, now: now)
        let offset = table.documentOffset.y
        if let followed = controller.genericView.debugFollowedClipY, abs(followed - table.clipView.bounds.minY) > 0.25, result.events.count < 380 {
            event(String(format: "gradients followed the clip at %.2f but it is at %.2f", followed, table.clipView.bounds.minY))
        }
        if configuration.double("-PerfLabScrollLog", 0) != 0, now < userScrollUntil || !gestureQueue.isEmpty {
            func dy(_ layer: CALayer?) -> String {
                guard let layer, let presented = layer.presentation() else {
                    return "-"
                }
                return String(format: "%.2f/%.2f", presented.position.y - layer.position.y, presented.bounds.minY - layer.bounds.minY)
            }
            event(String(format: "scroll frame %.1f offset %.2f bounds %.2f | clip %@ | document %@ [%@] | glide %.2f | performs %d", ((readingSpace.debugPresentationTime() ?? now) - scenarioStart) * 1000, offset, table.clipView.bounds.minY, dy(table.clipView.layer), dy(table.documentView?.layer), animationTiming(table.documentView?.layer), readingSpace.glide?.state(at: readingSpace.debugPresentationTime() ?? now).offset ?? 0, performsSinceSample))
        }
        if let lastOffset, abs(lastOffset - offset) > 0.25 {
            event(String(format: "scroll offset %.1f -> %.1f (%d performs since last sample)", lastOffset, offset, performsSinceSample))
            if lastOffset >= 0, offset < 0 {
                bounceEntries.append(frameTime)
                event(String(format: "AppKit entered the elastic bounce at %.1f (%d list changes)", offset, performsSinceSample))
            }
            if lastOffset < -0.5, performsSinceSample > 0, offset - lastOffset > 5 {
                result.overscrollSnaps += 1
                event(String(format: "a list change snapped the elastic overscroll from %.1f to %.1f", lastOffset, offset))
            }
        }
        lastOffset = offset
        let documentPosition = table.documentView?.layer?.position.y ?? 0
        let positionChanged = lastDocumentPosition.map { abs($0 - documentPosition) > 0.25 } ?? false
        if positionChanged {
            documentMoved = now
            event(String(format: "document layer position %.1f -> %.1f", lastDocumentPosition ?? 0, documentPosition))
        }
        lastDocumentPosition = documentPosition
        let freshPerforms = performsSinceSample
        performsSinceSample = 0
        let identity = readingSpace.glide.map { [CGFloat($0.begin), $0.offset, $0.velocity] } ?? []
        if identity != glideIdentity {
            glideIdentity = identity
            glideChanged = now
        }
        if let documentLayer = table.documentView?.layer {
            for key in documentLayer.animationKeys() ?? [] where key != ChatReadingSpace.glideKey && key != "tablePresentationRowsLease" && !key.lowercased().contains("opacity") {
                result.foreign.insert("document:\(key)")
            }
            if now - documentMoved > 0.05, now - glideChanged > 0.1, freshPerforms == 0, let presentation = documentLayer.presentation() {
                let actual = presentation.position.y - documentLayer.position.y
                let sign: CGFloat = table.clipView.isFlipped ? 1 : -1
                let clock = readingSpace.debugPresentationTime()
                let shownTime = clock ?? now
                let drift = clock == nil ? 0 : abs(actual - sign * (readingSpace.glide?.state(at: shownTime).offset ?? 0))
                if clock == nil {
                    result.clockMisses += 1
                }
                if drift > 2, result.notes.count < 6 {
                    let glide = readingSpace.glide
                    result.notes.append(String(format: "drift %.1f at %.3f: actual %.1f expected %.1f shown-now %.1f ms glide offset %.1f v %.0f age %.0f ms model y %.1f", drift, now - scenarioStart, actual, sign * (glide?.state(at: shownTime).offset ?? 0), (shownTime - now) * 1000, glide?.offset ?? 0, glide?.velocity ?? 0, (now - (glide?.begin ?? now)) * 1000, documentLayer.position.y))
                }
                if documentLayer.animation(forKey: ChatReadingSpace.glideKey) != nil || abs(actual) > 0.01 {
                    result.driftMax = max(result.driftMax, drift)
                }
            }
        }
        let root = controller.genericView
        let flying = controller.debugTextSendFlight?.debugFlyingIds ?? []
        if !flying.subtracting(flyingSeen).isEmpty {
            result.flights += flying.subtracting(flyingSeen).count
            flyingSeen.formUnion(flying)
        }
        for landed in flyingNow.subtracting(flying) {
            landings[landed] = now
        }
        flyingNow = flying
        let voices = controller.chatInteraction.voiceSendFlight?.debugFlights ?? []
        var voiceIds = Set<AnyHashable>()
        for flight in voices {
            voiceIds.insert(flight.stableId)
            if !voiceSeen.contains(flight.stableId) {
                voiceSeen.insert(flight.stableId)
                result.voiceFlights += 1
            }
            if let progress = flight.view.subviews.first {
                voiceViews[flight.stableId] = (progress, .infinity)
            }
        }
        for landed in voiceNow.subtracting(voiceIds) {
            landings[AnyHashable("voice:\(landed)")] = now
            if let tracked = voiceViews[landed] {
                voiceViews[landed] = (tracked.view, now + 0.3)
            }
        }
        voiceNow = voiceIds
        for (id, tracked) in voiceViews {
            guard now <= tracked.until else {
                continue
            }
            if unstarted(tracked.view, in: root, at: readingSpace.debugPresentationTime()) {
                result.unstartedSamples += 1
                if configuration.double("-PerfLabVoiceLog", 0) != 0 {
                    event(String(format: "voice unstarted | container [%@]", animationTiming(tracked.view.superview?.layer)))
                }
                continue
            }
            if let shown = visualRect(tracked.view, in: root) {
                traces[AnyHashable("voice:\(id)"), default: []].append((frameTime, shown.minY, now))
                if let row = (table.item(stableId: id)?.view as? ChatRowView), let bubble = visualRect(row.bubbleView, in: root) {
                    gaps[AnyHashable("voice:\(id)"), default: []].append((now, shown.minY - bubble.minY))
                }
                if configuration.double("-PerfLabVoiceLog", 0) != 0, let row = (table.item(stableId: id)?.view as? ChatRowView), let bubble = visualRect(row.bubbleView, in: root), result.events.count < 380 {
                    let content = row.contentView.layer
                    event(String(format: "voice %@ progress %.2f bubble %.2f gap %.2f row h %.1f content dy %.2f dh %.2f keys %@ / %@ | container [%@] | row [%@]", voiceNow.contains(id) ? "flying" : "landed", shown.minY, bubble.minY, shown.minY - bubble.minY, row.frame.height, (content?.presentation()?.position.y ?? 0) - (content?.position.y ?? 0), (content?.presentation()?.bounds.height ?? 0) - (content?.bounds.height ?? 0), (row.layer?.animationKeys() ?? []).joined(separator: ","), (content?.animationKeys() ?? []).joined(separator: ","), animationTiming(tracked.view.superview?.layer), animationTiming(row.layer)))
                }
            }
        }
        var ids = Set<AnyHashable>()
        restOrigins.removeAll()
        var rows: [(id: AnyHashable, index: Int, model: NSRect, shown: NSRect, adjacent: Bool)] = []
        var widgetHeight: CGFloat?
        if widgetId != nil {
            table.enumerateItems(with: { item in
                if item is ChatHTMLRowItem, widgetRow == item.stableId || (widgetRow == nil && !knownWidgets.contains(item.stableId)) {
                    widgetRow = item.stableId
                    widgetHeight = item.height
                    return false
                }
                return true
            })
        }
        if let widgetHeight, result.widgetHeights.last != widgetHeight {
            result.widgetHeights.append(widgetHeight)
            event(String(format: "widget height %.0f", widgetHeight))
        }
        let range = table.visibleRows(400)
        if range.location != NSNotFound {
            for index in range.location ..< range.location + range.length where index < table.count {
                guard let row = table.viewNecessary(at: index) as? ChatRowView, let item = row.item as? ChatRowItem else {
                    continue
                }
                let id = item.stableId
                ids.insert(id)
                if let messageItem = item as? ChatMessageItem, let message = messageItem.message, messageItem.messageText.length > 0, let font = messageItem.messageText.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
                    let side = message.flags.contains(.Incoming) ? "incoming" : "outgoing"
                    let seen = fontSeen[id] ?? now
                    fontSeen[id] = seen
                    if !loggedFontSides.contains(side), now - seen > 1.5 {
                        loggedFontSides.insert(side)
                        ChatReadingMotionLab.progress(configuration, String(format: "message font %.1f pt (%@)", font.pointSize, side))
                        if configuration.double("-PerfLabSnapshotRows", 0) != 0, let layer = row.rowView.layer {
                            let scale: CGFloat = 2
                            let size = row.rowView.bounds.size
                            if let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                                context.setFillColor(theme.colors.background.cgColor)
                                context.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
                                context.scaleBy(x: scale, y: scale)
                                if row.rowView.isFlipped {
                                    context.translateBy(x: 0, y: size.height)
                                    context.scaleBy(x: 1, y: -1)
                                }
                                layer.render(in: context)
                                if let image = context.makeImage() {
                                    let url = configuration.outputDirectory.appendingPathComponent("row-\(side)-\(configuration.label).png")
                                    if let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                                        CGImageDestinationAddImage(destination, image, nil)
                                        CGImageDestinationFinalize(destination)
                                        ChatReadingMotionLab.progress(configuration, "snapshot " + url.path + String(format: " bubble %@ text %@ row %@", NSStringFromRect(row.bubbleView.frame), NSStringFromRect(row.convert((row as? ChatMessageView)?.textContentView?.bounds ?? .zero, from: (row as? ChatMessageView)?.textContentView)), NSStringFromRect(row.bounds)))
                                    }
                                }
                            }
                        }
                    }
                }
                if names[id] == nil {
                    let text = item.message?.text.prefix(14).replacingOccurrences(of: "\n", with: " ") ?? ""
                    names[id] = "\(String(describing: type(of: item)).replacingOccurrences(of: "ChatUI.", with: ""))[\(text)]"
                }
                let identity = ObjectIdentifier(row)
                if let previous = rowViews[id], previous != identity {
                    replaced[id] = now
                }
                rowViews[id] = identity
                for key in row.layer?.animationKeys() ?? [] where !key.hasPrefix("readingSpace") && !key.lowercased().contains("opacity") && !key.lowercased().contains("alpha") {
                    result.foreign.insert("row:\(key)")
                }
                let usesBubble = item.hasBubble && !row.bubbleView.frame.isEmpty
                let target: NSView = usesBubble ? row.bubbleView : row.rowView
                let height = root.bounds.height
                let model = target.convert(target.bounds, to: root)
                guard let shown = visualRect(target, in: root), shown.maxY > 0, shown.minY < height else {
                    continue
                }
                if unstarted(target, in: root, at: readingSpace.debugPresentationTime()) || (!flying.contains(id) && table.documentView.map { !row.isDescendant(of: $0) } == true) {
                    result.unstartedSamples += 1
                    continue
                }
                traces[id, default: []].append((frameTime, shown.minY, now))
                if lastShown[id] == nil, result.events.count < 600 {
                    let presentedDelta = (row.layer?.presentation()?.position.y ?? 0) - (row.layer?.position.y ?? 0)
                    event(String(format: "appear %@ shown %.1f model %.1f offset %.1f row dy %.1f fresh %d keys %@ superview %@", name(id), shown.minY, model.minY, readingSpace.offset(for: id, at: now), presentedDelta, freshPerforms, (row.layer?.animationKeys() ?? []).joined(separator: ","), row.rowView.superview === row ? "row" : "other"))
                }
                if let last = lastShown[id], abs((shown.minY - last.shown) - (model.minY - last.model)) > 60 {
                    let glide = readingSpace.glide?.state(at: now).offset ?? 0
                    event(String(format: "jump %@ shown %.1f -> %.1f model %.1f -> %.1f fresh %d doc offset %.1f glide %.1f row offset %.1f flying %@", name(id), last.shown, shown.minY, last.model, model.minY, freshPerforms, table.documentOffset.y, glide, readingSpace.offset(for: id, at: now), flying.contains(id) ? "yes" : "no"))
                }
                lastShown[id] = (shown.minY, model.minY)
                if let clock = readingSpace.debugPresentationTime(), flying.contains(id) || landings[id].map({ now - $0 < 0.3 }) == true {
                    gaps[id, default: []].append((now, shown.minY - (model.minY + readingSpace.offset(for: id, at: clock))))
                    if configuration.double("-PerfLabFlightLog", 0) != 0 {
                        func dy(_ layer: CALayer?) -> String {
                            guard let layer, let presented = layer.presentation() else {
                                return "-"
                            }
                            return String(format: "%.2f", presented.position.y - layer.position.y)
                        }
                        let container = row.rowView.superview === row ? nil : row.rowView.superview?.layer
                        event(String(format: "flight %@ %@ frame %.1f shown %.2f model %.2f offset %.2f gap %.2f | dy container %@ rowView %@ bubble %@ | container [%@] | rowView [%@] | bubble [%@] | row [%@]", name(id), flying.contains(id) ? "flying" : "landed", (clock - scenarioStart) * 1000, shown.minY, model.minY, readingSpace.offset(for: id, at: clock), shown.minY - (model.minY + readingSpace.offset(for: id, at: clock)), dy(container), dy(row.rowView.layer), dy(row.bubbleView.layer), animationTiming(container), animationTiming(row.rowView.layer), animationTiming(row.bubbleView.layer), animationTiming(row.layer)))
                    }
                }
                if !flying.contains(id), row.rowView.superview === row, let clock = readingSpace.debugPresentationTime() {
                    let error = abs(shown.minY - (model.minY + readingSpace.offset(for: id, at: clock)))
                    result.trackingMax = max(result.trackingMax, error)
                    if error > 0.75, result.trackingEvents < 25 {
                        result.trackingEvents += 1
                        var timing: [String] = []
                        if let layer = row.layer {
                            for key in layer.animationKeys() ?? [] {
                                if let animation = layer.animation(forKey: key) {
                                    timing.append(String(format: "%@ begin %.1f ms fill %@", key, animation.beginTime == 0 ? -999 : (layer.convertTime(animation.beginTime, to: nil) - clock) * 1000, animation.fillMode.rawValue))
                                }
                            }
                        }
                        event(String(format: "tracking %@ off by %.1f: shown %.1f model %.1f offset %.1f fresh %d clock %.1f ms behind | %@", name(id), error, shown.minY, model.minY, readingSpace.offset(for: id, at: clock), freshPerforms, (CACurrentMediaTime() - clock) * 1000, timing.joined(separator: "; ")))
                    }
                }
                if id == readingSpace.anchor, !flying.contains(id), row.rowView.superview === row {
                    if readingSpace.space < 0.5 || now < userScrollUntil {
                        anchorRest = nil
                    } else if let rest = anchorRest, rest.id == id {
                        let drift = abs(shown.minY - rest.top)
                        result.anchorSamples += 1
                        result.anchorDriftMax = max(result.anchorDriftMax, drift)
                        if drift > 1, result.anchorEvents < 4 {
                            result.anchorEvents += 1
                            violation(String(format: "the reading anchor %@ moved %.2f while the reading space held it (shown %.1f rest %.1f model %.1f)", name(id), drift, shown.minY, rest.top, model.minY))
                        }
                    } else if abs(shown.minY - model.minY) < 0.3, readingSpace.glide == nil, flyingNow.isEmpty {
                        anchorRest = (id, shown.minY)
                    }
                }
                let adjacent = !flying.contains(id) && row.rowView.superview === row
                rows.append((id, index, model, shown, adjacent))
                if usesBubble {
                    sampleGradient(row, id: id, flying: flying.contains(id) || row.rowView.superview !== row)
                }
            }
        }
        if ids != visibleIds {
            if !ids.subtracting(visibleIds).isEmpty || !visibleIds.subtracting(ids).isEmpty {
                structureChanged = now
            }
            visibleIds = ids
        }
        result.bubbles = max(result.bubbles, rows.count)
        let resting = readingSpace.glide == nil && flying.isEmpty && voiceIds.isEmpty && freshPerforms == 0 && (table.documentView?.layer?.animationKeys() ?? []).isEmpty
        if resting, restOrigins.count > 1 {
            let ys = restOrigins.map { $0.y }
            let xs = restOrigins.map { $0.x }
            let spread = max((ys.max() ?? 0) - (ys.min() ?? 0), (xs.max() ?? 0) - (xs.min() ?? 0))
            result.gradientRestSamples += 1
            if spread > 1, result.gradientSpreadMax <= 1 {
                violation(String(format: "gradient canvases disagree by %.2f across %d bubbles at rest", spread, restOrigins.count))
            }
            result.gradientSpreadMax = max(result.gradientSpreadMax, spread)
        }
        let ordered = rows.sorted { $0.model.minY < $1.model.minY }
        for (upper, lower) in zip(ordered, ordered.dropFirst()) where freshPerforms == 0 && upper.adjacent && lower.adjacent && abs(upper.index - lower.index) == 1 {
            if let changed = replaced[upper.id] ?? replaced[lower.id], now - changed < 0.35 {
                continue
            }
            let modelGap = lower.model.minY - upper.model.maxY
            let shownGap = lower.shown.minY - upper.shown.maxY
            let difference = shownGap - modelGap
            if difference < -1 {
                result.overlaps += 1
                result.overlapMax = max(result.overlapMax, -difference)
                violation(String(format: "%@ overlaps %@ by %.2f", name(upper.id), name(lower.id), -difference))
            } else if difference > 1, now - structureChanged > 0.6 {
                result.holes += 1
                result.holeMax = max(result.holeMax, difference)
                violation(String(format: "hole of %.2f between %@ and %@", difference, name(upper.id), name(lower.id)))
            }
        }
    }

    private func sampleGradient(_ row: ChatRowView, id: AnyHashable, flying: Bool) {
        guard let gradient = row.bubbleView.debugGradientContent, gradient.bounds.width > 0, gradient.bounds.height > 0, let rootLayer = controller?.genericView.layer, let shown = presentedPoint(gradient, in: rootLayer) else {
            return
        }
        for layer in [gradient, row.bubbleView.gradientLayer].compactMap({ $0 }) {
            for key in layer.animationKeys() ?? [] where !key.hasPrefix("readingSpace") && !key.hasPrefix("textFlight") && !key.hasPrefix("voiceFlight") && key != "position" && key != "bounds" {
                result.foreign.insert("gradient:\(key)")
            }
        }
        let model = gradient.convert(CGPoint.zero, to: rootLayer)
        if !flying, (row.layer?.animationKeys() ?? []).isEmpty, (row.bubbleView.gradientLayer?.animationKeys() ?? []).isEmpty, (gradient.animationKeys() ?? []).isEmpty {
            restOrigins.append(shown)
        }
        result.gradientSamples += 1
        let slip = max(abs(shown.y - model.y), abs(shown.x - model.x))
        result.gradientSlipMax = max(result.gradientSlipMax, slip)
        if slip > 3, result.slipEvents < 6, let host = row.bubbleView.gradientLayer {
            result.slipEvents += 1
            let hostDy = (host.presentation()?.position.y ?? 0) - host.position.y
            let rowDy = (row.layer?.presentation()?.position.y ?? 0) - (row.layer?.position.y ?? 0)
            let bubbleLayer = row.bubbleView.layer
            event(String(format: "  bubble dy %.2f dh %.2f [%@] | row [%@] | host [%@] | rowView [%@] | document [%@]", (bubbleLayer?.presentation()?.position.y ?? 0) - (bubbleLayer?.position.y ?? 0), (bubbleLayer?.presentation()?.bounds.height ?? 0) - (bubbleLayer?.bounds.height ?? 0), animationTiming(bubbleLayer), animationTiming(row.layer), animationTiming(host), animationTiming(row.rowView.layer), animationTiming(controller?.genericView.tableView.documentView?.layer)))
            var timings: [String] = []
            var ancestor: CALayer? = host
            while let layer = ancestor {
                if layer.speed != 1 || layer.timeOffset != 0 || layer.beginTime != 0 {
                    timings.append(String(format: "%@ speed %.2f offset %.4f begin %.4f", String(describing: type(of: layer)), layer.speed, layer.timeOffset, layer.beginTime))
                }
                ancestor = layer.superlayer
            }
            let documentLayer = controller?.genericView.tableView.documentView?.layer
            event(String(format: "  document dy %.2f | host dy %.2f | timing %@", (documentLayer?.presentation()?.position.y ?? 0) - (documentLayer?.position.y ?? 0), hostDy, timings.isEmpty ? "default" : timings.joined(separator: "; ")))
            event(String(format: "slip %@ (%d) %.1f flying %@ host dy %.1f host keys %@ content keys %@ row dy %.1f row keys %@ glide %.1f offset %.1f inDocument %@ host superlayer %@", name(id), id.hashValue % 100000, slip, flying ? "yes" : "no", hostDy, (host.animationKeys() ?? []).joined(separator: ","), (gradient.animationKeys() ?? []).joined(separator: ","), rowDy, (row.layer?.animationKeys() ?? []).joined(separator: ","), controller?.debugReadingSpace?.glide?.state(at: CACurrentMediaTime()).offset ?? 0, controller?.debugReadingSpace?.offset(for: id) ?? 0, controller.map { row.isDescendant(of: $0.genericView.tableView.documentView!) ? "yes" : "no" } ?? "-", host.superlayer === row.bubbleView.layer ? "bubble" : "other"))
        }
        let key = "\(id)-\(ObjectIdentifier(row).hashValue)"
        var recent = gradientRecent[key] ?? []
        recent.append(String(format: "%.1f@%.0f clip %.2f content %.2f row %.1f", shown.y, (CACurrentMediaTime() - scenarioStart) * 1000, controller?.genericView.tableView.clipView.bounds.minY ?? 0, gradient.frame.minY, row.frame.minY))
        if recent.count > 4 {
            recent.removeFirst()
        }
        gradientRecent[key] = recent
        var range = gradientRange[key] ?? (shown.y, shown.y, shown.x, shown.x)
        range.min = min(range.min, shown.y)
        range.max = max(range.max, shown.y)
        range.minX = min(range.minX, shown.x)
        range.maxX = max(range.maxX, shown.x)
        gradientRange[key] = range
        let travel = max(range.max - range.min, range.maxX - range.minX)
        if configuration.double("-PerfLabGradientLog", 0) != 0, result.events.count < 400 {
            func delta(_ layer: CALayer?) -> String {
                guard let layer, let presented = layer.presentation() else {
                    return "-"
                }
                return String(format: "dy %.1f dh %.1f geo %@", presented.position.y - layer.position.y, presented.bounds.height - layer.bounds.height, layer.isGeometryFlipped ? "F" : "n")
            }
            let container = row.rowView.superview?.layer
            event(String(format: "gradient %@ %@ shown %.1f model %.1f | grad %@ | bubble %@ | rowView %@ | container %@ | frame %.1f/%.1f keys %@", name(id), flying ? "flying" : "row", shown.y, model.y, delta(gradient), delta(row.bubbleView.layer), delta(row.rowView.layer), delta(container), gradient.frame.minY, gradient.frame.height, (gradient.animationKeys() ?? []).joined(separator: ",")))
        }
        if flying {
            if travel > 1, result.flightGradientTravelMax <= 1 {
                violation(String(format: "the gradient of flying %@ moved %.2f on screen (slip %.2f)", name(id), travel, slip))
            }
            result.flightGradientTravelMax = max(result.flightGradientTravelMax, travel)
        } else if travel > result.gradientTravelMax {
            if travel > 1, result.gradientTravelMax <= 1 {
                violation(String(format: "the gradient of %@ moved %.2f on screen (slip %.2f)", name(id), travel, slip))
                func dy(_ layer: CALayer?) -> String {
                    guard let layer, let presented = layer.presentation() else {
                        return "-"
                    }
                    return String(format: "%.2f", presented.position.y - layer.position.y)
                }
                let table = controller?.genericView.tableView
                event("  gradient recent: " + (gradientRecent[key] ?? []).joined(separator: " | "))
                event(String(format: "  gradient detail: shown %.2f model %.2f range %.2f…%.2f | content frame y %.2f presented y %.2f | bubble dy %@ rowView dy %@ row dy %@ | clip %.2f followed %.2f | row frame y %.2f", shown.y, model.y, range.min, range.max, gradient.frame.minY, gradient.presentation()?.frame.minY ?? -1, dy(row.bubbleView.layer), dy(row.rowView.layer), dy(row.layer), table?.clipView.bounds.minY ?? 0, controller?.genericView.debugFollowedClipY ?? -1, row.frame.minY))
            }
            result.gradientTravelMax = travel
        }
    }

    private func animationTiming(_ layer: CALayer?) -> String {
        guard let layer else {
            return "-"
        }
        let now = CACurrentMediaTime()
        return (layer.animationKeys() ?? []).compactMap { key -> String? in
            guard let animation = layer.animation(forKey: key) else {
                return nil
            }
            let begin = animation.beginTime == 0 ? -999 : (layer.convertTime(animation.beginTime, to: nil) - now) * 1000
            var span = ""
            if let basic = animation as? CABasicAnimation {
                span = " \(basic.fromValue ?? "-")→\(basic.toValue ?? "-")"
            }
            if let spring = animation as? CASpringAnimation, let from = spring.fromValue as? NSNumber {
                span = String(format: " %.3f→0 v%.4f begin %.6f", from.doubleValue, spring.initialVelocity, layer.convertTime(spring.beginTime, to: nil))
            }
            if let keyframes = animation as? CAKeyframeAnimation, let values = keyframes.values as? [NSNumber], let first = values.first, let last = values.last {
                span = String(format: " kf %.2f→%.2f n%d", first.doubleValue, last.doubleValue, values.count)
            }
            return String(format: "%@@%.1fms/%.0fms%@%@", key, begin, animation.duration * 1000, animation.fillMode == .backwards || animation.fillMode == .both ? " fill" : "", span)
        }.joined(separator: " ")
    }

    private func presentedPoint(_ layer: CALayer, in root: CALayer) -> CGPoint? {
        var ancestors = Set<ObjectIdentifier>()
        var walk: CALayer? = root
        while let current = walk {
            ancestors.insert(ObjectIdentifier(current))
            walk = current.superlayer
        }
        var point = layer.convert(CGPoint.zero, to: root)
        var current: CALayer? = layer
        while let item = current, !ancestors.contains(ObjectIdentifier(item)) {
            guard let presented = item.presentation(), let parent = item.superlayer else {
                return nil
            }
            let origin = parent.convert(CGPoint.zero, to: root)
            let moved = parent.convert(CGPoint(x: presented.position.x - item.position.x, y: presented.position.y - item.position.y), to: root)
            point.x += moved.x - origin.x
            point.y += moved.y - origin.y
            if item !== layer {
                let own = item.convert(CGPoint.zero, to: root)
                let scrolled = item.convert(CGPoint(x: presented.bounds.minX - item.bounds.minX, y: presented.bounds.minY - item.bounds.minY), to: root)
                point.x -= scrolled.x - own.x
                point.y -= scrolled.y - own.y
            }
            current = parent
        }
        return point
    }

    private func unstarted(_ view: NSView, in root: NSView, at time: CFTimeInterval?) -> Bool {
        guard let time else {
            return false
        }
        var current: NSView? = view
        while let item = current, item !== root {
            for layer in [item.layer] + (item.layer?.sublayers?.filter { _ in item === view } ?? []) {
                guard let layer else {
                    continue
                }
                for key in layer.animationKeys() ?? [] {
                    guard let animation = layer.animation(forKey: key), animation.fillMode != .backwards, animation.fillMode != .both else {
                        continue
                    }
                    if animation.beginTime == 0 || layer.convertTime(animation.beginTime, to: nil) > time - 0.0005 {
                        return true
                    }
                }
            }
            current = item.superview
        }
        return false
    }

    private func visualRect(_ view: NSView, in root: NSView) -> NSRect? {
        var rect = view.convert(view.bounds, to: root)
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        guard let viewLayer = view.layer, viewLayer.presentation() != nil else {
            return nil
        }
        if let layer = view.layer, let presented = layer.presentation() {
            let flipped = view.superview?.isFlipped ?? true
            if flipped {
                top += presented.frame.minY - layer.frame.minY
                bottom += presented.frame.maxY - layer.frame.maxY
            } else {
                top -= presented.frame.maxY - layer.frame.maxY
                bottom -= presented.frame.minY - layer.frame.minY
            }
        }
        var current = view.superview
        while let ancestor = current, ancestor !== root, !root.isDescendant(of: ancestor) {
            if let layer = ancestor.layer, layer.presentation() == nil {
                return nil
            }
            if let layer = ancestor.layer, let presented = layer.presentation() {
                let parentFlipped = ancestor.superview?.isFlipped ?? true
                let anchoredTop = ancestor.isFlipped
                let shift: CGFloat
                if parentFlipped {
                    shift = anchoredTop ? presented.frame.minY - layer.frame.minY : presented.frame.maxY - layer.frame.maxY
                } else {
                    shift = anchoredTop ? -(presented.frame.maxY - layer.frame.maxY) : -(presented.frame.minY - layer.frame.minY)
                }
                let scroll = presented.bounds.minY - layer.bounds.minY
                let total = shift + (ancestor.isFlipped ? -scroll : scroll)
                top += total
                bottom += total
            }
            current = ancestor.superview
        }
        rect.origin.y += top
        rect.size.height += bottom - top
        return rect
    }

    private func evaluateTraces() {
        for (id, raw) in traces {
            var series: [(CFTimeInterval, CGFloat, CFTimeInterval)] = []
            for point in raw {
                if let last = series.last, abs(last.1 - point.1) < 0.01, point.0 - last.0 < 0.05 {
                    continue
                }
                if let last = series.last, point.0 - last.0 < 0.006 {
                    series[series.count - 1] = point
                    continue
                }
                series.append(point)
            }
            if let landed = landings[id], let gap = gaps[id], let after = gap.firstIndex(where: { $0.0 >= landed }), after >= 2 {
                let a = gap[after - 2], b = gap[after - 1], c = gap[after]
                if c.0 - a.0 < 0.06 {
                    let error = max(0, abs(c.1 - b.1) - abs(b.1 - a.1))
                    let settled = gap.dropFirst(after).prefix(6).map { $0.1 }
                    let drift = (settled.max() ?? 0) - (settled.min() ?? 0)
                    result.handoffs += 1
                    result.handoffMax = max(result.handoffMax, max(error, drift))
                    if error > 0.75 || drift > 0.75 {
                        violation(String(format: "handoff of %@ jumps %.2f (then drifts %.2f) at %.3f: gaps %.2f %.2f %.2f", name(id), error, drift, c.0 - scenarioStart, a.1, b.1, c.1))
                    }
                }
            }
            func context(_ seriesIndex: Int) -> String {
                let lower = max(0, seriesIndex - 4), upper = min(series.count - 1, seriesIndex + 3)
                guard lower <= upper else {
                    return ""
                }
                return (lower ... upper).map { index -> String in
                    let point = series[index]
                    var text = String(format: "%@%.1f@%.1f(+%.1f)", index == seriesIndex ? "*" : "", point.1, (point.0 - scenarioStart) * 1000, (point.2 - point.0) * 1000)
                    if let gap = gaps[id]?.min(by: { abs($0.0 - point.2) < abs($1.0 - point.2) }), abs(gap.0 - point.2) < 0.004 {
                        text += String(format: " gap %.1f", gap.1)
                    }
                    return text
                }.joined(separator: " | ")
            }
            var steps: [(CFTimeInterval, CGFloat, CFTimeInterval, Int)] = []
            for index in 1 ..< max(1, series.count) {
                let dt = series[index].0 - series[index - 1].0
                guard dt > 0.0005, dt < 0.05 else {
                    continue
                }
                if let changed = replaced[id], abs(series[index].0 - changed) < 0.05 {
                    continue
                }
                steps.append((series[index].0, series[index].1 - series[index - 1].1, dt, index))
            }
            for (index, step) in steps.enumerated() {
                let velocity = abs(step.1) / CGFloat(step.2)
                let joinsPrevious = index > 0 && steps[index - 1].3 == step.3 - 1
                let joinsNext = index + 1 < steps.count && steps[index + 1].3 == step.3 + 1
                let previous = joinsPrevious ? abs(steps[index - 1].1) / CGFloat(steps[index - 1].2) : 0
                let next = joinsNext ? abs(steps[index + 1].1) / CGFloat(steps[index + 1].2) : 0
                let bounceEntry = bounceEntries.contains(where: { abs($0 - step.0) < 0.002 })
                if joinsPrevious, joinsNext, abs(step.1) > 8, velocity > 3 * max(previous, next) + 800, bounceEntry {
                    result.notes.append(String(format: "AppKit bounce entry moved %@ by %.1f (not counted)", name(id), step.1))
                } else if joinsPrevious, joinsNext, abs(step.1) > 8, velocity > 3 * max(previous, next) + 800 {
                    result.pops += 1
                    if result.notes.count < 8 {
                        result.notes.append(String(format: "pop %@ at %.3f by %.1f: %@", name(id), step.0 - scenarioStart, step.1, context(step.3)))
                    }
                }
                if joinsPrevious {
                    let before = steps[index - 1]
                    if before.1 * step.1 < 0, min(abs(before.1) / CGFloat(before.2), velocity) > 480 {
                        result.reversals += 1
                        if result.notes.count < 8 {
                            result.notes.append(String(format: "abrupt reversal %@ at %.3f (%.1f then %.1f): %@", name(id), step.0 - scenarioStart, before.1, step.1, context(step.3)))
                        }
                    }
                }
            }
        }
    }

    private func restCheck() {
        guard let controller, let readingSpace = controller.debugReadingSpace else {
            return
        }
        let now = CACurrentMediaTime()
        if let glide = readingSpace.glide, !glide.isSettled(at: now) {
            violation("glide still moving at rest")
        }
        let table = controller.genericView.tableView
        if let layer = table.documentView?.layer, let presentation = layer.presentation(), abs(presentation.position.y - layer.position.y) > 0.25 {
            violation("document not at rest")
        }
        table.enumerateVisibleViews(with: { view in
            if let layer = view.layer, let presentation = layer.presentation(), abs(presentation.position.y - layer.position.y) > 0.25 {
                self.violation("row \(view.item?.stableId ?? AnyHashable(0)) not at rest")
            }
        })
    }

    private func finish() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        ChatReadingMotionLabSession.fakeMouse = nil
        ChatReadingMotionLab.progress(configuration, "finish")
        phase = .idle
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        timer?.invalidate()
        timer = nil
        if let turnObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), turnObserver, .commonModes)
            self.turnObserver = nil
        }
        _ = hammering.swap(false)
        controller?.debugReadingSpace?.debugObserver = nil
        ChatReadingMotionLab.installTrace?(nil)
        if let originalTheme, theme !== originalTheme {
            telegramUpdateTheme(originalTheme, window: controller?.genericView.window as? Window, animated: false)
        }
        if let contents, realAgent {
            ChatReadingMotionLab.resetAgent?(contents)
        }
        var lines: [String] = []
        var json: [[String: Any]] = []
        var failures = 0
        lines.append("send key \(FastSettings.sendingType.rawValue), legacy \(ProcessInfo.processInfo.arguments.contains("-AIMotionLegacy")), real agent \(realAgent), off-main contents reads \(hammerRounds.with { $0 }) rounds")
        for (name, result) in results {
            let ok = result.violations.isEmpty && result.foreign.isEmpty && result.pops == 0 && result.reversals == 0 && result.driftMax < 0.75 && result.samples > 0 && result.notes.allSatisfy({ !$0.hasPrefix("the ") && !$0.hasPrefix("makeContents") })
            if !ok {
                failures += 1
            }
            lines.append(String(format: "%@ %@: samples %d (clock misses %d), keys %d, bubbles %d, flights %d, voice flights %d, handoffs %d (max %.2f), performs %d, continuity max %.2f, overlaps %d (max %.2f), holes %d (max %.2f), pops %d, abrupt reversals %d, drift max %.2f, gradient samples %d (travel %.2f, in flight %.2f, slip %.2f, rest spread %.2f over %d), tracking max %.2f (unstarted %d), anchor drift %.2f over %d, long turns %d (max %.0f ms), sampling %.1f ms avg %.1f max, widget heights %@, foreign %@", ok ? "PASS" : "FAIL", name, result.samples, result.clockMisses, result.keys, result.bubbles, result.flights, result.voiceFlights, result.handoffs, result.handoffMax, result.performs, result.continuityMax, result.overlaps, result.overlapMax, result.holes, result.holeMax, result.pops, result.reversals, result.driftMax, result.gradientSamples, result.gradientTravelMax, result.flightGradientTravelMax, result.gradientSlipMax, result.gradientSpreadMax, result.gradientRestSamples, result.trackingMax, result.unstartedSamples, result.anchorDriftMax, result.anchorSamples, result.longTurns, result.longestTurn * 1000, result.samples > 0 ? result.sampleTime / Double(result.samples) * 1000 : 0, result.sampleMax * 1000, result.widgetHeights.map { String(format: "%.0f", $0) }.joined(separator: ","), result.foreign.sorted().description))
            for violation in result.violations {
                lines.append("    " + violation)
            }
            for note in result.notes {
                lines.append("    " + note)
            }
            if configuration.double("-PerfLabEvents", 1) != 0 {
                for event in result.events.prefix(Int(configuration.double("-PerfLabEventLimit", 60))) {
                    lines.append("      · " + event)
                }
            }
            json.append(["name": name, "ok": ok, "samples": result.samples, "keys": result.keys, "bubbles": result.bubbles, "flights": result.flights, "voiceFlights": result.voiceFlights, "handoffs": result.handoffs, "handoffMax": result.handoffMax, "performs": result.performs, "continuityMax": result.continuityMax, "overlaps": result.overlaps, "overlapMax": result.overlapMax, "holes": result.holes, "holeMax": result.holeMax, "pops": result.pops, "reversals": result.reversals, "driftMax": result.driftMax, "gradientSamples": result.gradientSamples, "gradientTravelMax": result.gradientTravelMax, "gradientSlipMax": result.gradientSlipMax, "widgetHeights": result.widgetHeights, "foreign": result.foreign.sorted(), "violations": result.violations, "notes": result.notes])
        }
        lines.append(failures == 0 ? "ALL PASS (\(results.count) scenarios)" : "FAILURES: \(failures) of \(results.count)")
        let output = configuration.outputDirectory
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: output.appendingPathComponent("ai-motion-\(configuration.label).txt"), atomically: true, encoding: .utf8)
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: output.appendingPathComponent("ai-motion-\(configuration.label).json"))
        }
        try? FileManager.default.removeItem(at: directory)
        completion()
    }
}
#endif
