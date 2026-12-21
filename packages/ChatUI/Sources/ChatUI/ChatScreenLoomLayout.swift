import Foundation
import LoomCore
import LoomUI
import InputDataUI

final class ChatScreenLoomLayout: LoomRuntimeDelegate {
    struct FloatingInput: Equatable {
        private static let shape = LoomShape.of(sorted: [
            "fadesIn", "h", "inputHeight", "mentions", "pollVotes", "progress", "progressDx",
            "reactions", "recording", "scrollerBadge", "scrollerHidden", "selection", "w",
        ])

        var width: CGFloat
        var height: CGFloat
        var inputHeight: CGFloat
        var selection: Bool
        var scrollerHidden: Bool
        var scrollerBadge: Int32
        var mentions: Int32
        var reactions: Int32
        var pollVotes: Int32
        var progress: Bool
        var progressDx: CGFloat

        var recording = false
        var fadesIn = false

        var value: Value {
            .record(LoomRecord(shape: Self.shape, values: [
                .bool(fadesIn), .double(Double(height)), .double(Double(inputHeight)),
                .int(Int(mentions)), .int(Int(pollVotes)), .bool(progress), .double(Double(progressDx)),
                .int(Int(reactions)), .bool(recording), .int(Int(scrollerBadge)), .bool(scrollerHidden), .bool(selection), .double(Double(width))
            ]))
        }
    }

    struct Input: Equatable {
        private static let shape = LoomShape.of(sorted: [
            "barHeight", "chipsHeight", "h", "hasHistory", "headerHeight", "inline", "inputHeight", "inset", "minimumSearch",
            "overflow", "pinHeight", "pinInline", "pinned", "search", "selectorHeight",
            "shadowWidth", "shadowX", "stripMetrics", "themeSelector", "tolerance", "vertical", "w", "windowHeight",
        ])

        var width: CGFloat
        var height: CGFloat
        var tolerance: CGFloat
        var inputHeight: CGFloat
        var themeSelector: Bool
        var overflow: CGFloat
        var barHeight: CGFloat
        var headerHeight: CGFloat
        var inset: CGFloat
        var windowHeight: CGFloat
        var shadowX: CGFloat
        var shadowWidth: CGFloat
        var chipsHeight: CGFloat = 0
        var hasHistory = false
        var inline: NSRect?
        var pinned: NSRect?
        var selectorHeight: CGFloat = 0
        var vertical = false
        var pinHeight: CGFloat = 0
        var pinInline = false
        var search = false
        var minimumSearch: CGFloat = 0
        var stripMetrics: Value = LoomSkinHost.chatMetrics(for: "chat.screen")

        var value: Value {
            .record(LoomRecord(shape: Self.shape, values: [
                .double(Double(barHeight)),
                .double(Double(chipsHeight)),
                .double(Double(height)),
                .bool(hasHistory),
                .double(Double(headerHeight)),
                inline.map(ChatScreenLoomLayout.rectValue) ?? .null,
                .double(Double(inputHeight)),
                .double(Double(inset)),
                .double(Double(minimumSearch)),
                .double(Double(overflow)),
                .double(Double(pinHeight)),
                .bool(pinInline),
                pinned.map(ChatScreenLoomLayout.rectValue) ?? .null,
                .bool(search),
                .double(Double(selectorHeight)),
                .double(Double(shadowWidth)),
                .double(Double(shadowX)),
                stripMetrics,
                .bool(themeSelector),
                .double(Double(tolerance)),
                .bool(vertical),
                .double(Double(width)),
                .double(Double(windowHeight)),
            ]))
        }
    }

    struct EdgeStyle: Equatable {
        let opacity: CGFloat
        let top: CGFloat
        let topBlur: CGFloat?
        let bottom: CGFloat
        let bottomBlur: CGFloat?
        let fade: CGFloat

        init(_ edges: LoomRecord) {
            opacity = CGFloat(edges["opacity"]?.asFiniteDouble ?? 0)
            top = CGFloat(edges["top"]?.asFiniteDouble ?? 0)
            topBlur = edges["topBlur"]?.asFiniteDouble.map { CGFloat($0) }
            bottom = CGFloat(edges["bottom"]?.asFiniteDouble ?? 0)
            bottomBlur = edges["bottomBlur"]?.asFiniteDouble.map { CGFloat($0) }
            fade = CGFloat(edges["fade"]?.asFiniteDouble ?? 0)
        }
    }

    struct FloatingFrames: Equatable {
        let navigation: Value
        let scroller: NSRect
        let mentions: NSRect?
        let reactions: NSRect?
        let pollVotes: NSRect?
        let progress: NSRect?
        let anchor: CGFloat?

        init?(_ slots: LoomRecord) {
            guard let scroller = rect(slots["nav.scroller"]) else { return nil }
            navigation = slots["navigation"] ?? .list([])
            self.scroller = scroller
            mentions = rect(slots["nav.mentions"])
            reactions = rect(slots["nav.reactions"])
            pollVotes = rect(slots["nav.pollVotes"])
            progress = rect(slots["progress"])
            anchor = slots["anchor"]?.asDouble.map { CGFloat($0) }
        }
    }

    struct Frames: Equatable {
        let edges: EdgeStyle
        let history: NSRect
        let input: NSRect
        let wallpaper: NSRect
        let edgeTop: NSRect
        let edgeTopBlur: NSRect
        let edgeBottom: NSRect
        let edgeBottomBlur: NSRect
        let bar: NSRect
        let panelHeight: CGFloat
        let inline: Bool
        let header: NSRect
        let pinned: NSRect?
        let monoforum: NSRect?
        let selector: NSRect?
        let stick: CGFloat
        let content: CGFloat
        let scrollInset: CGFloat

        init?(_ slots: LoomRecord) {
            guard case let .record(edges)? = slots["edges"],
                  let history = rect(slots["history"]),
                  let input = rect(slots["input"]),
                  let wallpaper = rect(slots["wallpaper"]),
                  let edgeTop = rect(slots["edge.top"]),
                  let edgeTopBlur = rect(slots["edge.top.blur"]),
                  let edgeBottom = rect(slots["edge.bottom"]),
                  let edgeBottomBlur = rect(slots["edge.bottom.blur"]),
                  let bar = rect(slots["bar"]),
                  let panelHeight = slots["panelsH"]?.asFiniteDouble,
                  let header = rect(slots["header"]),
                  let stick = slots["stick"]?.asDouble,
                  let content = slots["content"]?.asDouble,
                  let scrollInset = slots["scrollInset"]?.asDouble else { return nil }
            self.edges = EdgeStyle(edges)
            self.history = history
            self.input = input
            self.wallpaper = wallpaper
            self.edgeTop = edgeTop
            self.edgeTopBlur = edgeTopBlur
            self.edgeBottom = edgeBottom
            self.edgeBottomBlur = edgeBottomBlur
            self.bar = bar
            self.panelHeight = CGFloat(panelHeight)
            inline = slots["inline"]?.isTruthy == true
            self.header = header
            self.stick = CGFloat(stick)
            self.content = CGFloat(content)
            self.scrollInset = CGFloat(scrollInset)
            pinned = rect(slots["pinned"])
            monoforum = rect(slots["monoforum"])
            selector = rect(slots["selector"])
        }
    }

    static func point(_ value: Value?) -> NSPoint? {
        guard let v = value?.asList, v.count == 2, let x = v[0].asFiniteDouble, let y = v[1].asFiniteDouble else { return nil }
        return NSPoint(x: x, y: y)
    }

    static func rectValue(_ rect: NSRect) -> Value {
        .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }

    static func rect(_ value: Value?) -> NSRect? {
        guard let v = value?.asList, v.count == 4, let x = v[0].asDouble, let y = v[1].asDouble,
              let w = v[2].asDouble, let h = v[3].asDouble, x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return nil }
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private weak var view: LoomView?
    private let standalone: LoomRuntime?
    private weak var lastRuntime: LoomRuntime?
    private var last: (input: Input, frames: Frames)?
    private var lastFloating: (input: FloatingInput, frames: FloatingFrames)?

    private var result: LoomRecord?

    private static let presentationDocument: Document? = {
        let bundle = Bundle.module
        let bundled = bundle.resourceURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Loom/chat.screen.loomb")) }
        let data = bundled ?? bundle.url(forResource: "chat.screen", withExtension: "loomb", subdirectory: "Loom").flatMap { try? Data(contentsOf: $0) }
        if let data, let document = try? Document(data: data, limits: .bundled) { return document }
        guard let source = LoomScreenSource.bundled(id: "chat.screen", bundle: bundle).bundledSource else { return nil }
        return try? LoomScreenSource.source(source).document()
    }()

    static func presentation(_ name: String, _ facts: [String: Value]) -> LoomRecord? {
        let storage = Thread.current.threadDictionary
        let key = "ChatUI.ScreenPresentation"
        let planner: ChatScreenLoomLayout
        if let existing = storage[key] as? ChatScreenLoomLayout {
            planner = existing
        } else {
            guard let document = presentationDocument, let layout = ChatScreenLoomLayout(standaloneDocument: document) else { return nil }
            planner = layout
            storage[key] = planner
        }
        return planner.request(name, [.record(LoomRecord(facts))])
    }

    init?(view: LoomView? = nil, standaloneDocument: Document? = nil) {
        self.view = view
        if let view {
            standalone = nil
            let forward = view.onEmit
            view.onEmit = { [weak self] name, args in
                if name == "screenResult" { self?.receive(name, args) } else { forward?(name, args) }
            }
        } else {
            guard let document = standaloneDocument ?? (try? LoomScreenSource.bundled(id: "chat.screen", bundle: .module).bundledDocument()) else { return nil }
            standalone = LoomRuntime(document: document, trust: .app)
            standalone?.delegate = self
        }
    }

    private func receive(_ name: String, _ args: [Value]) {
        if name == "screenResult", case let .record(record)? = args.first {
            result = record
        }
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        receive(name, args)
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_ _: LoomRuntime) {}

    func request(_ name: String, _ arguments: [Value]) -> LoomRecord? {
        defer { result = nil }
        guard let runtime = view?.runtime ?? standalone, runtime.handle(name, arguments) else { return nil }
        return result
    }

    func accessory(field: NSRect, height: CGFloat, chips: Bool) -> NSRect {
        let plan = request("accessory", [Self.rectValue(field), .double(Double(height)), .bool(chips)])
        return Self.rect(plan?["frame"]) ?? .zero
    }

    func dictation(field: NSRect, anchor: CGFloat, size: NSSize, scale: CGFloat, attached: Bool) -> NSRect {
        let plan = request("dictation", [
            Self.rectValue(field), .double(Double(anchor)), .double(Double(size.width)),
            .double(Double(size.height)), .double(Double(scale)), .bool(attached)
        ])
        return Self.rect(plan?["frame"]) ?? .zero
    }

    private func checkRuntime() -> Bool {
        guard let runtime = view?.runtime ?? standalone else { return false }
        if lastRuntime !== runtime {
            lastRuntime = runtime
            last = nil
            lastFloating = nil
        }
        return true
    }

    func frames(_ input: Input) -> Frames? {
        guard checkRuntime() else { return nil }
        if let last, last.input == input { return last.frames }
        guard let slots = request("resolve", [input.value]), let frames = Frames(slots) else { return nil }
        last = (input, frames)
        return frames
    }

    func floating(_ input: FloatingInput) -> FloatingFrames? {
        guard checkRuntime() else { return nil }
        if let lastFloating, lastFloating.input == input { return lastFloating.frames }
        guard let slots = request("floating", [input.value]), let frames = FloatingFrames(slots) else { return nil }
        lastFloating = (input, frames)
        return frames
    }
}
