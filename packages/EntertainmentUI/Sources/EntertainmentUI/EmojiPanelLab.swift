#if DEBUG
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InlineStickerLayer
import PerfLab

protocol EntertainmentReleasablePanel: AnyObject {
    func releaseDataNow()
    func prepareReleasedData()
    func whenDataRebuilt(_ f: @escaping () -> Void)
    var isDataReleased: Bool { get }
}

enum EmojiPanelOpenTrace {
    private static let lock = NSLock()
    private static var start: CFAbsoluteTime?
    private static var marks: [String: Double] = [:]

    static func begin() {
        lock.lock()
        start = CFAbsoluteTimeGetCurrent()
        marks = [:]
        lock.unlock()
    }

    static func end() -> [String: Double] {
        lock.lock()
        defer {
            start = nil
            lock.unlock()
        }
        return marks
    }

    static func mark(_ name: String) {
        lock.lock()
        if let start, marks[name] == nil {
            marks[name] = (CFAbsoluteTimeGetCurrent() - start) * 1000
        }
        lock.unlock()
    }
}

protocol PanelLayerWindowLabRow: AnyObject {
    var labLiveLayers: Int { get }
    var labCellCount: Int { get }
    func labVisibleCoverage() -> (cells: Int, missing: Int)
    func labVisiblePlaceholders() -> Int
    func labVisiblePlayback() -> (cells: Int, notPlayable: Int, notPlaying: Int)
    func labVisibleTimelines() -> [InlineStickerItemLayer.PlaybackTimeline?]
    func labVisibleEmptyCells() -> Int
}

extension PanelLayerWindowLabRow {
    func labVisiblePlaceholders() -> Int {
        return 0
    }
    func labVisibleEmptyCells() -> Int {
        return 0
    }
    func labVisiblePlayback() -> (cells: Int, notPlayable: Int, notPlaying: Int) {
        return (0, 0, 0)
    }
    func labVisibleTimelines() -> [InlineStickerItemLayer.PlaybackTimeline?] {
        return []
    }
}

protocol EmojiPanelLabControllable: AnyObject {
    var labWindowStats: [String: Double] { get }
    var labInjectSync: (() -> Void)? { get }
    func labSearch(_ query: String?)
}

private struct EmojiPanelLabRandom {
    private var state: UInt64
    init(seed: UInt64) {
        self.state = seed &+ 0x9E3779B97F4A7C15
    }
    mutating func next() -> Double {
        self.state &+= 0x9E3779B97F4A7C15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }
}

private func emojiPanelLabPercentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else {
        return 0
    }
    let sorted = values.sorted()
    let index = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
    return sorted[index]
}

extension EmojiesController: EntertainmentReleasablePanel {}
extension EmojiesController: EmojiPanelLabControllable {}
extension NStickersViewController: EntertainmentReleasablePanel {}
extension GifKeyboardController: EntertainmentReleasablePanel {}

public enum EmojiPanelLab {
    public static var fetchMode: InlineStickerItemLayer.FetchMode = .whileVisible
    private static var session: AnyObject?
    private static var didStart = false

    @discardableResult
    public static func startIfRequested<Context: AccountContextProtocol>(context: Context, outputDirectory: URL) -> Bool {
        guard !self.didStart, let configuration = PerfLabConfiguration.fromLaunchArguments(defaultOutputDirectory: outputDirectory), configuration.lab == "emoji-panel" else {
            return false
        }
        self.didStart = true
        Queue.mainQueue().after(configuration.double("-PerfLabStartDelay", 4.0), {
            self.start(context: context, configuration: configuration, completion: {
                if configuration.quitWhenDone {
                    NSApp.terminate(nil)
                }
            })
        })
        return true
    }

    public static func start<Context: AccountContextProtocol>(context: Context, configuration: PerfLabConfiguration, completion: @escaping () -> Void) {
        let session = EmojiPanelLabSession(context: context, configuration: configuration, completion: {
            EmojiPanelLab.session = nil
            completion()
        })
        self.session = session
        session.start()
    }
}

private final class EmojiPanelLabSession<Context: AccountContextProtocol> {
    private let context: Context
    private let configuration: PerfLabConfiguration
    private let completion: () -> Void
    private let report: PerfLabReport
    private let processMonitor = PerfLabProcessMonitor()
    private var pending: [(scenario: String, run: Int, virtualLayers: Bool?, windowed: Bool?)] = []
    private var placeholderFrames: Int = 0
    private var sampledFrames: Int = 0
    private var maxPlaceholderCells: Double = 0
    private var maxTableLayers: Double = 0
    private var extraWindows: [(Window, ViewController, () -> TableView?)] = []
    private var window: Window?
    private var controller: ViewController?
    private var tableViewGetter: (() -> TableView?)?
    private var measurement: PerfLabScrollMeasurement?
    private var wheelSign: Double = -1
    private var timer: SwiftSignalKit.Timer?
    private let disposable = MetaDisposable()

    init(context: Context, configuration: PerfLabConfiguration, completion: @escaping () -> Void) {
        self.context = context
        self.configuration = configuration
        self.completion = completion
        self.report = PerfLabReport(configuration: configuration)
    }

    func start() {
        InlineStickerItemLayer.releasesPreviewWhenDetached = self.configuration.string("-PerfLabPreviewRelease", "1") != "0"
        InlineStickerItemLayer.usesSilhouetteShimmer = self.configuration.string("-PerfLabPlaceholder", "silhouette") == "silhouette"
        let variants: [Bool?]
        switch self.configuration.string("-PerfLabVirtualLayers", "") {
        case "0":
            variants = [false]
        case "1":
            variants = [true]
        case "ab":
            variants = [false, true]
        default:
            variants = [nil]
        }
        if self.configuration.arguments["-PerfLabLayerLead"] != nil || self.configuration.arguments["-PerfLabLayerTrail"] != nil || self.configuration.arguments["-PerfLabLayerIdle"] != nil || self.configuration.arguments["-PerfLabLayerSlack"] != nil {
            let defaults = PanelLayerWindowPolicy()
            EntertainmentVirtualRowLayers.labPolicy = PanelLayerWindowPolicy(
                leadScreens: CGFloat(self.configuration.double("-PerfLabLayerLead", Double(defaults.leadScreens))),
                trailScreens: CGFloat(self.configuration.double("-PerfLabLayerTrail", Double(defaults.trailScreens))),
                idleScreens: CGFloat(self.configuration.double("-PerfLabLayerIdle", Double(defaults.idleScreens))),
                slackScreens: CGFloat(self.configuration.double("-PerfLabLayerSlack", Double(defaults.slackScreens)))
            )
        }
        let windowedVariants: [Bool?]
        switch self.configuration.string("-PerfLabWindowedPanels", "") {
        case "0":
            windowedVariants = [false]
        case "1":
            windowedVariants = [true]
        case "ab":
            windowedVariants = [false, true]
        default:
            windowedVariants = [nil]
        }
        for scenario in self.configuration.scenarios {
            for run in 0 ..< self.configuration.runs {
                for variant in variants {
                    for windowed in windowedVariants {
                        self.pending.append((scenario, run, variant, windowed))
                    }
                }
            }
        }
        self.next()
    }

    private func next() {
        guard !self.pending.isEmpty else {
            EntertainmentVirtualRowLayers.labOverride = nil
            EntertainmentVirtualRowLayers.labPolicy = nil
            EntertainmentWindowedPanels.labOverride = nil
            let url = self.report.write()
            NSLog("PerfLab report written to %@", url?.path ?? "nil")
            self.completion()
            return
        }
        let (scenario, run, variant, windowed) = self.pending.removeFirst()
        EntertainmentVirtualRowLayers.labOverride = variant
        EntertainmentWindowedPanels.labOverride = windowed
        self.placeholderFrames = 0
        self.sampledFrames = 0
        self.maxPlaceholderCells = 0
        self.maxTableLayers = 0
        var name: String
        switch variant {
        case .none:
            name = scenario
        case .some(false):
            name = scenario + "-legacy"
        case .some(true):
            name = scenario + "-virtual"
        }
        switch windowed {
        case .none:
            break
        case .some(false):
            name += "-full"
        case .some(true):
            name += "-win"
        }
        self.runScenario(scenario) { [weak self] metrics, notes in
            guard let self else {
                return
            }
            var notes = notes
            notes["virtualLayers"] = EntertainmentVirtualRowLayers.isEnabled ? "1" : "0"
            notes["windowedPanels"] = EntertainmentWindowedPanels.isEnabled ? "1" : "0"
            notes["panel"] = self.configuration.string("-PerfLabPanel", "emoji")
            self.report.add(scenario: name, run: run, metrics: metrics, notes: notes)
            self.closePanel()
            self.closeExtraWindows()
            EmojiPanelLab.fetchMode = .whileVisible
            Queue.mainQueue().after(1.5, { [weak self] in
                self?.next()
            })
        }
    }

    private var tableView: TableView? {
        return self.tableViewGetter?()
    }

    private func makePanel(_ panel: String) -> (ViewController, () -> TableView?) {
        let mode: EmojiesController.Mode
        switch panel {
        case "stickers":
            let stickers = NStickersViewController(self.context)
            return (stickers, { [weak stickers] in stickers?.genericView.tableView })
        case "gifs":
            let gifs = GifKeyboardController(self.context)
            return (gifs, { [weak gifs] in gifs?.genericView.tableView })
        case "status":
            mode = .status
        case "reactions":
            mode = .reactions
        case "quickReaction":
            mode = .quickReaction
        case "defaultTags":
            mode = .defaultTags
        case "selectAvatar":
            mode = .selectAvatar
        case "forumTopic":
            mode = .forumTopic
        case "channelReactions":
            mode = .channelReactions
        case "channelStatus":
            mode = .channelStatus
        case "backgroundIcon":
            mode = .backgroundIcon
        case "stories":
            mode = .stories
        default:
            mode = .emoji
        }
        let emoji = EmojiesController(self.context, mode: mode)
        return (emoji, { [weak emoji] in emoji?.genericView.tableView })
    }

    private func makeWindow(origin: NSPoint) -> Window {
        let frame = NSMakeRect(origin.x, origin.y, self.configuration.double("-PerfLabWidth", 360), self.configuration.double("-PerfLabHeight", 520))
        let window = Window(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Emoji Panel Lab"
        window.isReleasedWhenClosed = false
        return window
    }

    private func present(_ controller: ViewController, in window: Window) {
        let frame = window.contentView?.bounds ?? window.frame.size.bounds
        controller._frameRect = NSMakeRect(0, 0, frame.width, frame.height)
        controller.loadViewIfNeeded(NSMakeRect(0, 0, frame.width, frame.height))
        controller.view.frame = frame
        controller.view.autoresizingMask = [.width, .height]
        controller.viewWillAppear(false)
        window.contentView?.addSubview(controller.view)
        window.makeKeyAndOrderFront(nil)
        controller.viewDidAppear(false)
    }

    private func closeExtraWindows() {
        for (window, controller, _) in self.extraWindows {
            controller.viewWillDisappear(false)
            controller.view.removeFromSuperview()
            controller.viewDidDisappear(false)
            window.orderOut(nil)
        }
        self.extraWindows.removeAll()
    }

    private func openPanel(completion: @escaping () -> Void) {
        let window = self.makeWindow(origin: NSMakePoint(200, 200))
        let frame = NSMakeRect(200, 200, self.configuration.double("-PerfLabWidth", 360), self.configuration.double("-PerfLabHeight", 520))
        let (controller, getter) = self.makePanel(self.configuration.string("-PerfLabPanel", "emoji"))
        self.tableViewGetter = getter
        controller._frameRect = NSMakeRect(0, 0, frame.width, frame.height)
        controller.loadViewIfNeeded(NSMakeRect(0, 0, frame.width, frame.height))
        controller.view.frame = window.contentView?.bounds ?? frame.size.bounds
        controller.view.autoresizingMask = [.width, .height]
        controller.viewWillAppear(false)
        window.contentView?.addSubview(controller.view)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller.viewDidAppear(false)
        self.window = window
        self.controller = controller
        self.waitForContent(deadline: CFAbsoluteTimeGetCurrent() + 30.0, completion: completion)
    }

    private func closePanel() {
        self.timer?.invalidate()
        self.timer = nil
        self.measurement = nil
        if let controller = self.controller {
            controller.viewWillDisappear(false)
            controller.view.removeFromSuperview()
            controller.viewDidDisappear(false)
        }
        self.controller = nil
        self.window?.orderOut(nil)
        self.window = nil
    }

    private func documentHeight() -> CGFloat {
        return self.tableView?.documentView?.frame.height ?? 0
    }

    private func waitForContent(deadline: Double, completion: @escaping () -> Void) {
        let ready = (self.tableView?.count ?? 0) > 10 && self.documentHeight() > self.configuration.double("-PerfLabMinContentHeight", 20000)
        if ready || CFAbsoluteTimeGetCurrent() > deadline {
            Queue.mainQueue().after(1.0, completion)
        } else {
            Queue.mainQueue().after(0.2, { [weak self] in
                self?.waitForContent(deadline: deadline, completion: completion)
            })
        }
    }

    private func scrollToTop() {
        guard let tableView = self.tableView else {
            return
        }
        tableView.clipView.scroll(to: NSPoint(x: 0, y: 0))
        tableView.reflectScrolledClipView(tableView.clipView)
    }

    private func detectWheelSign() {
        guard let tableView = self.tableView else {
            return
        }
        self.scrollToTop()
        let before = tableView.contentView.bounds.minY
        if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -20, wheel2: 0, wheel3: 0), let nsEvent = NSEvent(cgEvent: event) {
            tableView.scrollWheel(with: nsEvent)
        }
        let after = tableView.contentView.bounds.minY
        self.wheelSign = after > before ? -1 : 1
        self.scrollToTop()
    }

    private func visibleEmojiLayers() -> [InlineStickerItemLayer] {
        guard let tableView = self.tableView else {
            return []
        }
        var result: [InlineStickerItemLayer] = []
        let range = tableView.visibleRows()
        guard range.location != NSNotFound else {
            return []
        }
        for row in range.location ..< range.location + range.length {
            guard let view = tableView.viewNecessary(at: row), let layer = view.layer else {
                continue
            }
            var stack: [CALayer] = [layer]
            while let current = stack.popLast() {
                if let emoji = current as? InlineStickerItemLayer {
                    result.append(emoji)
                } else {
                    stack.append(contentsOf: current.sublayers ?? [])
                }
            }
        }
        return result
    }

    private func loadSample() -> [String: Double] {
        let all = self.visibleEmojiLayers()
        let layers = all.filter { $0.isVisibleForFetching || $0.isPlayable == true }
        let placeholders = layers.filter { !$0.isContentLoaded }.count
        var result: [String: Double] = [
            "visibleLayers": Double(all.count),
            "playingLayers": Double(all.filter { $0.isPlayable == true }.count),
            "visibleEmoji": Double(layers.count),
            "visiblePlaceholders": Double(placeholders),
            "visibleLoadedPercent": layers.isEmpty ? 100 : Double(layers.count - placeholders) / Double(layers.count) * 100
        ]
        result.merge(self.layerSample(self.tableView), uniquingKeysWith: { $1 })
        return result
    }

    private func layerSample(_ tableView: TableView?) -> [String: Double] {
        guard let tableView = tableView else {
            return [:]
        }
        var tableLayers = 0
        if let root = tableView.documentView?.layer {
            var stack: [CALayer] = [root]
            while let current = stack.popLast() {
                if current is InlineStickerItemLayer {
                    tableLayers += 1
                } else {
                    stack.append(contentsOf: current.sublayers ?? [])
                }
            }
        }
        var rowViews = 0
        var liveRowLayers = 0
        var rowViewCells = 0
        var visibleCells = 0
        var missingLayers = 0
        var windowPlaceholders = 0
        tableView.enumerateViews(with: { view in
            if let row = view as? PanelLayerWindowLabRow {
                rowViews += 1
                liveRowLayers += row.labLiveLayers
                rowViewCells += row.labCellCount
                let coverage = row.labVisibleCoverage()
                visibleCells += coverage.cells
                missingLayers += coverage.missing
                windowPlaceholders += row.labVisiblePlaceholders()
            }
            return true
        })
        let missing = missingLayers + windowPlaceholders
        var decoded = 0
        for index in 0 ..< tableView.count {
            let item = tableView.item(at: index)
            if let item = item as? EmojiesSectionRowItem {
                decoded += item.stickerItems.count
            } else if let item = item as? StickerPackPanelRowItem {
                decoded += item._files.count
            }
        }
        if missing > 0 {
            self.placeholderFrames += 1
        }
        self.sampledFrames += 1
        self.maxPlaceholderCells = max(self.maxPlaceholderCells, Double(missing))
        self.maxTableLayers = max(self.maxTableLayers, Double(tableLayers))
        var result: [String: Double] = [
            "tableLayers": Double(tableLayers),
            "gridRowViews": Double(rowViews),
            "liveRowLayers": Double(liveRowLayers),
            "rowViewCells": Double(rowViewCells),
            "visibleCells": Double(visibleCells + windowPlaceholders),
            "dataPlaceholderCells": Double(missing),
            "missingLayerCells": Double(missingLayers),
            "windowPlaceholderCells": Double(windowPlaceholders),
            "decodedPackItems": Double(decoded),
            "rows": Double(tableView.count)
        ]
        if let controller = self.controller as? EmojiPanelLabControllable, tableView === self.tableView {
            result.merge(controller.labWindowStats, uniquingKeysWith: { $1 })
        }
        return result
    }

    private func timelineSample(since startTime: CFAbsoluteTime) -> [String: Double] {
        var timelines: [InlineStickerItemLayer.PlaybackTimeline?] = []
        self.tableView?.enumerateViews(with: { view in
            if let row = view as? PanelLayerWindowLabRow {
                timelines.append(contentsOf: row.labVisibleTimelines())
            }
            return true
        })
        var result: [String: Double] = ["timelineCells": Double(timelines.count)]
        let stages: [(String, (InlineStickerItemLayer.PlaybackTimeline) -> CFAbsoluteTime?)] = [
            ("Created", { $0.createdAt }),
            ("Animation", { $0.animationAt }),
            ("Context", { $0.contextAt }),
            ("FirstFrame", { $0.firstFrameAt }),
            ("Motion", { $0.motionAt })
        ]
        for (name, stage) in stages {
            let values = timelines.compactMap { $0.flatMap(stage).map { ($0 - startTime) * 1000 } }
            result["timeline\(name)Missing"] = Double(timelines.count - values.count)
            result["timeline\(name)P50Ms"] = emojiPanelLabPercentile(values, 0.5)
            result["timeline\(name)P90Ms"] = emojiPanelLabPercentile(values, 0.9)
            result["timeline\(name)MaxMs"] = values.max() ?? -1
        }
        return result
    }

    private func playbackSample() -> (cells: Int, notPlayable: Int, notPlaying: Int) {
        var cells = 0
        var notPlayable = 0
        var notPlaying = 0
        self.tableView?.enumerateViews(with: { view in
            if let row = view as? PanelLayerWindowLabRow {
                let sample = row.labVisiblePlayback()
                cells += sample.cells
                notPlayable += sample.notPlayable
                notPlaying += sample.notPlaying
            }
            return true
        })
        return (cells, notPlayable, notPlaying)
    }

    private func frameCounters() -> [String: Double] {
        return [
            "dataPlaceholderFrames": Double(self.placeholderFrames),
            "sampledFrames": Double(self.sampledFrames),
            "maxDataPlaceholderCells": self.maxPlaceholderCells,
            "maxTableLayers": self.maxTableLayers
        ]
    }

    private func panelFiles() -> [TelegramMediaFile] {
        guard let tableView = self.tableView else {
            return []
        }
        var files: [TelegramMediaFile] = []
        for index in 0 ..< tableView.count {
            if let item = tableView.item(at: index) as? EmojiesSectionRowItem {
                for entry in item.items {
                    if let packItem = entry.item {
                        files.append(packItem.file._parse())
                    }
                }
            }
        }
        return files
    }

    private func dropEmojiCaches(files: [TelegramMediaFile], completion: @escaping (Int) -> Void) {
        let mediaBox = self.context.account.postbox.mediaBox
        var ids: [MediaResourceId] = []
        for file in files {
            ids.append(file.resource.id)
            for representation in file.previewRepresentations {
                ids.append(representation.resource.id)
            }
        }
        let prefixes = Set(ids.map { $0.stringRepresentation + ":" })
        self.disposable.set((mediaBox.removeCachedResources(ids) |> deliverOnMainQueue).start(completed: {
            let cacheDirectory = mediaBox.basePath + "/cache"
            var removed = 0
            for name in (try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory)) ?? [] {
                if let separator = name.firstIndex(of: ":"), prefixes.contains(String(name[...separator])) {
                    try? FileManager.default.removeItem(atPath: cacheDirectory + "/" + name)
                    removed += 1
                }
            }
            purgeImageCachesForMemoryPressure()
            completion(removed)
        }))
    }

    private func segments() -> [PerfLabScrollSegment] {
        let speed = self.configuration.double("-PerfLabSpeed", 1.0)
        return [
            PerfLabScrollSegment(duration: 0.3, velocity: 0),
            PerfLabScrollSegment(duration: 4.0, velocity: 1200 * speed),
            PerfLabScrollSegment(duration: 3.0, velocity: 2800 * speed),
            PerfLabScrollSegment(duration: 3.0, velocity: -2000 * speed),
            PerfLabScrollSegment(duration: 3.0, velocity: 900 * speed),
            PerfLabScrollSegment(duration: 0.3, velocity: 0)
        ]
    }

    private func measuredScroll(completion: @escaping ([String: Double]) -> Void) {
        guard let tableView = self.tableView, let window = self.window, let contentView = window.contentView else {
            completion([:])
            return
        }
        self.scrollToTop()
        let measurement = PerfLabScrollMeasurement(view: contentView, scrollView: tableView, segments: self.segments(), wheelSign: self.wheelSign, processMonitor: self.processMonitor, sampleInterval: Int(self.configuration.double("-PerfLabSampleInterval", 6)), sampler: { [weak self] in
            return self?.loadSample() ?? [:]
        })
        self.measurement = measurement
        self.placeholderFrames = 0
        self.sampledFrames = 0
        self.maxPlaceholderCells = 0
        self.maxTableLayers = 0
        measurement.run(completion: { [weak self] metrics in
            self?.measurement = nil
            completion(metrics.merging(self?.frameCounters() ?? [:], uniquingKeysWith: { $1 }))
        })
    }

    private func preload(offset: CGFloat, until maxOffset: CGFloat, completion: @escaping () -> Void) {
        guard let tableView = self.tableView else {
            completion()
            return
        }
        tableView.clipView.scroll(to: NSPoint(x: 0, y: offset))
        tableView.reflectScrolledClipView(tableView.clipView)
        let deadline = CFAbsoluteTimeGetCurrent() + 4.0
        func check() {
            let sample = self.loadSample()
            if (sample["visiblePlaceholders"] ?? 0) == 0 || CFAbsoluteTimeGetCurrent() > deadline {
                let nextOffset = offset + tableView.frame.height * 0.9
                if nextOffset > maxOffset {
                    self.scrollToTop()
                    Queue.mainQueue().after(1.0, completion)
                } else {
                    self.preload(offset: nextOffset, until: maxOffset, completion: completion)
                }
            } else {
                Queue.mainQueue().after(0.1, check)
            }
        }
        Queue.mainQueue().after(0.15, check)
    }

    private func settle(start: Double, completion: @escaping ([String: Double]) -> Void) {
        let sample = self.loadSample()
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        if (sample["visiblePlaceholders"] ?? 0) == 0 || elapsed > 20.0 {
            completion(["settleSeconds": elapsed, "placeholdersAfterSettle": sample["visiblePlaceholders"] ?? 0])
        } else {
            Queue.mainQueue().after(0.1, { [weak self] in
                self?.settle(start: start, completion: completion)
            })
        }
    }

    private func idle(seconds: Double, completion: @escaping ([String: Double]) -> Void) {
        guard let contentView = self.window?.contentView else {
            completion([:])
            return
        }
        let clock = PerfLabFrameClock(view: contentView)
        let start = self.processMonitor.snapshot()
        let startUnixTime = Date().timeIntervalSince1970
        clock.start()
        Queue.mainQueue().after(seconds, { [weak self] in
            clock.stop()
            guard let self else {
                return
            }
            let end = self.processMonitor.snapshot()
            let duration = end.time - start.time
            completion([
                "duration": duration,
                "frames": Double(clock.stats.frames),
                "hitches": Double(clock.stats.hitches),
                "worstGapMs": clock.stats.worstGap * 1000,
                "cpuCores": duration > 0 ? (end.cpuTime - start.cpuTime) / duration : 0,
                "mainThreadBusyPercent": duration > 0 ? (end.mainThreadCpuTime - start.mainThreadCpuTime) / duration * 100 : 0,
                "footprintMB": Double(end.footprint) / 1048576.0,
                "startUnixTime": startUnixTime,
                "endUnixTime": Date().timeIntervalSince1970
            ].merging(self.loadSample(), uniquingKeysWith: { $1 }))
        })
    }

    private func panelViewCount() -> Int {
        func count(_ view: NSView) -> Int {
            return view.subviews.reduce(1) { $0 + count($1) }
        }
        return self.tableView.map(count) ?? 0
    }

    private func maxScrollOffset() -> CGFloat {
        var offset: Double = 0
        var maxOffset: Double = 0
        for segment in self.segments() {
            offset += segment.duration * segment.velocity
            maxOffset = max(maxOffset, offset)
        }
        return CGFloat(maxOffset) + (self.tableView?.frame.height ?? 0)
    }

    private func runScenario(_ scenario: String, completion: @escaping ([String: Double], [String: String]) -> Void) {
        switch scenario {
        case "warm", "idle":
            EmojiPanelLab.fetchMode = .whileVisible
            self.openPanel { [weak self] in
                guard let self else {
                    return
                }
                self.detectWheelSign()
                self.preload(offset: 0, until: self.maxScrollOffset(), completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    let views = ["panelViews": Double(self.panelViewCount())]
                    if scenario == "idle" {
                        self.idle(seconds: self.configuration.double("-PerfLabIdleSeconds", 8), completion: { metrics in
                            completion(metrics.merging(views, uniquingKeysWith: { $1 }), [:])
                        })
                    } else {
                        self.measuredScroll(completion: { metrics in
                            completion(metrics.merging(views, uniquingKeysWith: { $1 }), ["wheelSign": "\(self.wheelSign)"])
                        })
                    }
                })
            }
        case "shimmer", "cold", "shimmeridle":
            EmojiPanelLab.fetchMode = .whileVisible
            self.openPanel { [weak self] in
                guard let self else {
                    return
                }
                let files = self.panelFiles()
                self.closePanel()
                self.dropEmojiCaches(files: files, completion: { [weak self] removedRepresentations in
                    guard let self else {
                        return
                    }
                    EmojiPanelLab.fetchMode = scenario == "cold" ? .whileVisible : .never
                    self.openPanel { [weak self] in
                        guard let self else {
                            return
                        }
                        if scenario == "shimmeridle" {
                            self.idle(seconds: self.configuration.double("-PerfLabIdleSeconds", 8), completion: { metrics in
                                completion(metrics, ["files": "\(files.count)"])
                            })
                            return
                        }
                        self.detectWheelSign()
                        self.measuredScroll(completion: { [weak self] metrics in
                            guard let self else {
                                return
                            }
                            let notes = ["files": "\(files.count)", "removedRepresentations": "\(removedRepresentations)", "wheelSign": "\(self.wheelSign)"]
                            if scenario == "cold" {
                                self.settle(start: CFAbsoluteTimeGetCurrent(), completion: { settleMetrics in
                                    completion(metrics.merging(settleMetrics, uniquingKeysWith: { $1 }), notes)
                                })
                            } else {
                                completion(metrics, notes)
                            }
                        })
                    }
                })
            }
        case "release":
            EmojiPanelLab.fetchMode = .whileVisible
            self.openPanel { [weak self] in
                self?.runRelease(completion: completion)
            }
        case "open":
            EmojiPanelLab.fetchMode = .whileVisible
            self.runOpen(completion: completion)
        case "drag":
            EmojiPanelLab.fetchMode = .whileVisible
            self.openPanel { [weak self] in
                self?.runJumps(kind: "drag", completion: completion)
            }
        case "jump":
            EmojiPanelLab.fetchMode = .whileVisible
            self.openPanel { [weak self] in
                self?.runJumps(kind: "jump", completion: completion)
            }
        case "multi":
            EmojiPanelLab.fetchMode = .whileVisible
            self.runMulti(completion: completion)
        case "sync":
            EmojiPanelLab.fetchMode = .whileVisible
            self.openPanel { [weak self] in
                self?.runSync(completion: completion)
            }
        case "hidden":
            EmojiPanelLab.fetchMode = .whileVisible
            self.runHidden(completion: completion)
        case "search":
            EmojiPanelLab.fetchMode = .whileVisible
            self.openPanel { [weak self] in
                self?.runSearch(completion: completion)
            }
        default:
            completion([:], ["error": "unknown scenario \(scenario)"])
        }
    }

    private func isFilled(_ sample: [String: Double]) -> Bool {
        return (sample["visibleCells"] ?? 0) > 0 && (sample["dataPlaceholderCells"] ?? 0) == 0 && (sample["visiblePlaceholders"] ?? 0) == 0
    }

    private func runOpen(completion: @escaping ([String: Double], [String: String]) -> Void) {
        let window = self.makeWindow(origin: NSMakePoint(200, 200))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Queue.mainQueue().after(1.0, { [weak self] in
            guard let self, let contentView = window.contentView else {
                completion([:], ["error": "no window"])
                return
            }
            let footprintBefore = self.processMonitor.snapshot()
            let start = self.processMonitor.snapshot()
            let startTime = CFAbsoluteTimeGetCurrent()
            EmojiPanelOpenTrace.begin()
            let (controller, getter) = self.makePanel(self.configuration.string("-PerfLabPanel", "emoji"))
            self.tableViewGetter = getter
            self.window = window
            self.controller = controller
            self.present(controller, in: window)
            let presentedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000
            var metrics: [String: Double] = ["presentMs": presentedMs]
            for (delay, suffix) in [(0.1, "100ms"), (0.3, "300ms")] {
                Queue.mainQueue().after(max(0, startTime + delay - CFAbsoluteTimeGetCurrent()), { [weak self] in
                    guard let self else {
                        return
                    }
                    let playback = self.playbackSample()
                    metrics["visibleAnimatedCells" + suffix] = Double(playback.cells)
                    metrics["visibleNotPlayable" + suffix] = Double(playback.notPlayable)
                    metrics["visibleNotPlaying" + suffix] = Double(playback.notPlaying)
                })
            }
            var firstContent: Double?
            var placeholderFrames = 0
            let clock = PerfLabFrameClock(view: contentView)
            var finished = false
            let finish: (Bool) -> Void = { [weak self] filled in
                guard let self, !finished else {
                    return
                }
                finished = true
                clock.stop()
                clock.onFrame = nil
                let end = self.processMonitor.snapshot()
                metrics["filled"] = filled ? 1 : 0
                metrics["firstContentMs"] = firstContent ?? -1
                metrics["filledMs"] = filled ? (end.time - startTime) * 1000 : -1
                metrics["openMainCpuMs"] = (end.mainThreadCpuTime - start.mainThreadCpuTime) * 1000
                metrics["openCpuMs"] = (end.cpuTime - start.cpuTime) * 1000
                metrics["dataPlaceholderFrames"] = Double(placeholderFrames)
                metrics["openHitches"] = Double(clock.stats.hitches)
                metrics["openWorstGapMs"] = clock.stats.worstGap * 1000
                Queue.mainQueue().after(2.0, { [weak self] in
                    guard let self else {
                        return
                    }
                    let after = self.processMonitor.snapshot()
                    metrics["footprintAfter2sMB"] = Double(after.footprint) / 1048576.0
                    metrics["footprintDeltaMB"] = (Double(after.footprint) - Double(footprintBefore.footprint)) / 1048576.0
                    metrics.merge(self.loadSample(), uniquingKeysWith: { $1 })
                    metrics.merge(self.memorySample("open"), uniquingKeysWith: { $1 })
                    metrics.merge(self.timelineSample(since: startTime), uniquingKeysWith: { $1 })
                    for (name, value) in EmojiPanelOpenTrace.end() {
                        metrics["trace_" + name + "Ms"] = value
                    }
                    completion(metrics, [:])
                })
            }
            clock.onFrame = { [weak self] _ in
                guard let self else {
                    return
                }
                let sample = self.loadSample()
                if firstContent == nil, (sample["visibleCells"] ?? 0) > 0 {
                    firstContent = (CFAbsoluteTimeGetCurrent() - startTime) * 1000
                }
                if (sample["dataPlaceholderCells"] ?? 0) > 0 {
                    placeholderFrames += 1
                }
                if self.isFilled(sample) {
                    finish(true)
                } else if CFAbsoluteTimeGetCurrent() - startTime > self.configuration.double("-PerfLabOpenTimeout", 15) {
                    finish(false)
                }
            }
            clock.start()
        })
    }

    private func rowTargets() -> [AnyHashable] {
        guard let tableView = self.tableView else {
            return []
        }
        var result: [AnyHashable] = []
        for index in 0 ..< tableView.count {
            let item = tableView.item(at: index)
            if item is EmojiesSectionRowItem || item is StickerPackPanelRowItem {
                result.append(item.stableId)
            }
        }
        return result
    }

    private func runJumps(kind: String, completion: @escaping ([String: Double], [String: String]) -> Void) {
        guard let tableView = self.tableView, let contentView = self.window?.contentView else {
            completion([:], ["error": "no table"])
            return
        }
        var random = EmojiPanelLabRandom(seed: UInt64(self.configuration.double("-PerfLabSeed", 7)))
        let count = Int(self.configuration.double("-PerfLabJumps", kind == "drag" ? 20 : 10))
        let targets = self.rowTargets()
        let maxOffset = max(0, self.documentHeight() - tableView.frame.height)
        var fillTimes: [Double] = []
        var offsetErrors: [Double] = []
        var placeholderFrames = 0
        var maxMissing: Double = 0
        var unfilled = 0
        var layerSamples: [Double] = []
        let clock = PerfLabFrameClock(view: contentView)
        let start = self.processMonitor.snapshot()
        var step = 0
        func finish() {
            clock.stop()
            clock.onFrame = nil
            let end = self.processMonitor.snapshot()
            var metrics: [String: Double] = [
                "jumps": Double(fillTimes.count + unfilled),
                "unfilled": Double(unfilled),
                "fillMsP50": emojiPanelLabPercentile(fillTimes, 0.5),
                "fillMsP95": emojiPanelLabPercentile(fillTimes, 0.95),
                "fillMsMax": fillTimes.max() ?? 0,
                "dataPlaceholderFrames": Double(placeholderFrames),
                "maxDataPlaceholderCells": maxMissing,
                "avgTableLayers": layerSamples.isEmpty ? 0 : layerSamples.reduce(0, +) / Double(layerSamples.count),
                "maxTableLayers": layerSamples.max() ?? 0,
                "hitches": Double(clock.stats.hitches),
                "worstGapMs": clock.stats.worstGap * 1000,
                "mainThreadBusyPercent": end.time > start.time ? (end.mainThreadCpuTime - start.mainThreadCpuTime) / (end.time - start.time) * 100 : 0,
                "footprintMB": Double(end.footprint) / 1048576.0
            ]
            if !offsetErrors.isEmpty {
                metrics["offsetErrorMax"] = offsetErrors.max() ?? 0
            }
            completion(metrics, ["targets": "\(targets.count)"])
        }
        func jumpNext() {
            guard step < count else {
                finish()
                return
            }
            step += 1
            var targetId: AnyHashable?
            if kind == "jump", !targets.isEmpty {
                let id = targets[min(targets.count - 1, Int(random.next() * Double(targets.count)))]
                targetId = id
                tableView.scroll(to: .top(id: id, innerId: nil, animated: true, focus: .init(focus: false), inset: 0))
            } else {
                tableView.clipView.scroll(to: NSPoint(x: 0, y: (CGFloat(random.next()) * maxOffset).rounded()))
                tableView.reflectScrolledClipView(tableView.clipView)
            }
            let jumpTime = CFAbsoluteTimeGetCurrent()
            var lastOffset = tableView.clipView.bounds.minY
            var stableFrames = 0
            var settledTime: Double?
            clock.onFrame = { _ in
                let sample = self.loadSample()
                let missing = sample["dataPlaceholderCells"] ?? 0
                if missing > 0 {
                    placeholderFrames += 1
                    maxMissing = max(maxMissing, missing)
                }
                layerSamples.append(sample["tableLayers"] ?? 0)
                let offset = tableView.clipView.bounds.minY
                if offset == lastOffset {
                    stableFrames += 1
                } else {
                    stableFrames = 0
                    lastOffset = offset
                }
                if settledTime == nil, stableFrames >= 2 {
                    settledTime = CFAbsoluteTimeGetCurrent()
                    if let targetId, let item = tableView.item(stableId: targetId) {
                        offsetErrors.append(Double(abs(tableView.rectOf(item: item).minY - offset)))
                    }
                }
                if let settledTime, self.isFilled(sample) {
                    fillTimes.append((CFAbsoluteTimeGetCurrent() - settledTime) * 1000)
                    clock.onFrame = nil
                    Queue.mainQueue().after(0.3, jumpNext)
                } else if CFAbsoluteTimeGetCurrent() - jumpTime > 3.0 {
                    unfilled += 1
                    clock.onFrame = nil
                    Queue.mainQueue().after(0.3, jumpNext)
                }
            }
        }
        clock.start()
        jumpNext()
    }

    private func firstVisibleRow() -> (stableId: AnyHashable, screenY: CGFloat)? {
        guard let tableView = self.tableView else {
            return nil
        }
        let offset = tableView.clipView.bounds.minY
        let row = tableView.row(at: NSMakePoint(1, offset + tableView.contentInsets.top + 1))
        guard row >= 0, row < tableView.count else {
            return nil
        }
        let item = tableView.item(at: row)
        return (item.stableId, tableView.rectOf(index: row).minY - offset)
    }

    private func runSync(completion: @escaping ([String: Double], [String: String]) -> Void) {
        guard let tableView = self.tableView, let contentView = self.window?.contentView, let controller = self.controller as? EmojiPanelLabControllable, let inject = controller.labInjectSync else {
            completion([:], ["error": "no emoji panel"])
            return
        }
        let targets = self.rowTargets()
        guard !targets.isEmpty else {
            completion([:], ["error": "no rows"])
            return
        }
        let target = targets[min(targets.count - 1, Int(self.configuration.double("-PerfLabSyncRow", Double(targets.count / 3))))]
        tableView.scroll(to: .top(id: target, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        let deadline = CFAbsoluteTimeGetCurrent() + 3.0
        func waitFilled() {
            if self.isFilled(self.loadSample()) || CFAbsoluteTimeGetCurrent() > deadline {
                Queue.mainQueue().after(0.5, measure)
            } else {
                Queue.mainQueue().after(0.05, waitFilled)
            }
        }
        func measure() {
            guard let anchor = self.firstVisibleRow() else {
                completion([:], ["error": "no anchor"])
                return
            }
            let rowsBefore = Double(tableView.count)
            let offsetBefore = tableView.clipView.bounds.minY
            var maxDelta: CGFloat = 0
            var placeholderFrames = 0
            let clock = PerfLabFrameClock(view: contentView)
            let start = self.processMonitor.snapshot()
            clock.onFrame = { _ in
                if let item = tableView.item(stableId: anchor.stableId) {
                    let screenY = tableView.rectOf(item: item).minY - tableView.clipView.bounds.minY
                    maxDelta = max(maxDelta, abs(screenY - anchor.screenY))
                }
                if (self.loadSample()["dataPlaceholderCells"] ?? 0) > 0 {
                    placeholderFrames += 1
                }
            }
            clock.start()
            inject()
            Queue.mainQueue().after(self.configuration.double("-PerfLabSyncSeconds", 1.5), {
                clock.stop()
                clock.onFrame = nil
                let end = self.processMonitor.snapshot()
                var finalDelta: Double = -1
                if let item = tableView.item(stableId: anchor.stableId) {
                    finalDelta = Double(abs(tableView.rectOf(item: item).minY - tableView.clipView.bounds.minY - anchor.screenY))
                }
                var metrics: [String: Double] = [
                    "syncOffsetDeltaMax": Double(maxDelta),
                    "syncOffsetDeltaFinal": finalDelta,
                    "syncDocumentOffsetChange": Double(tableView.clipView.bounds.minY - offsetBefore),
                    "syncRowsBefore": rowsBefore,
                    "syncRowsAfter": Double(tableView.count),
                    "dataPlaceholderFrames": Double(placeholderFrames),
                    "hitches": Double(clock.stats.hitches),
                    "worstGapMs": clock.stats.worstGap * 1000,
                    "syncMainCpuMs": (end.mainThreadCpuTime - start.mainThreadCpuTime) * 1000
                ]
                metrics.merge(self.loadSample(), uniquingKeysWith: { $1 })
                completion(metrics, ["anchor": "\(anchor.stableId)"])
            })
        }
        waitFilled()
    }

    private func runSearch(completion: @escaping ([String: Double], [String: String]) -> Void) {
        guard let controller = self.controller as? EmojiPanelLabControllable, let contentView = self.window?.contentView else {
            completion([:], ["error": "no emoji panel"])
            return
        }
        let queries = self.configuration.string("-PerfLabSearchQueries", "smile,heart,cat,fire,ok,love,sad,party").split(separator: ",").map(String.init)
        let interval = self.configuration.double("-PerfLabSearchInterval", 1.2)
        let before = controller.labWindowStats
        let clock = PerfLabFrameClock(view: contentView)
        let start = self.processMonitor.snapshot()
        clock.start()
        var index = 0
        func step() {
            guard index < queries.count else {
                controller.labSearch(nil)
                Queue.mainQueue().after(1.0, {
                    clock.stop()
                    let end = self.processMonitor.snapshot()
                    let after = controller.labWindowStats
                    var metrics: [String: Double] = [
                        "queries": Double(queries.count),
                        "hitches": Double(clock.stats.hitches),
                        "worstGapMs": clock.stats.worstGap * 1000,
                        "searchMainCpuMs": (end.mainThreadCpuTime - start.mainThreadCpuTime) * 1000,
                        "searchCpuMs": (end.cpuTime - start.cpuTime) * 1000,
                        "footprintMB": Double(end.footprint) / 1048576.0
                    ]
                    for key in ["searchScans", "searchDecodedItems", "recentMediaLookups", "recentFullScans"] {
                        metrics[key] = (after[key] ?? 0) - (before[key] ?? 0)
                    }
                    for key in ["lastSearchMs", "maxSearchMs", "recentFastMs", "recentFullMs"] {
                        metrics[key] = after[key] ?? 0
                    }
                    completion(metrics, ["queries": queries.joined(separator: ",")])
                })
                return
            }
            controller.labSearch(queries[index])
            index += 1
            Queue.mainQueue().after(interval, step)
        }
        step()
    }

    private func runHidden(completion: @escaping ([String: Double], [String: String]) -> Void) {
        let opens = max(1, Int(self.configuration.double("-PerfLabOpens", 5)))
        let gap = self.configuration.double("-PerfLabReopenGap", 2.0)
        let hiddenWait = self.configuration.double("-PerfLabHiddenWait", EntertainmentWindowedPanels.releaseGrace + 4)
        let idleSeconds = self.configuration.double("-PerfLabHiddenIdle", 10)
        let reopenCache = self.configuration.string("-PerfLabReopenCache", "warm")
        let previewSettle = self.configuration.double("-PerfLabPreviewSettle", 0)
        var random = EmojiPanelLabRandom(seed: UInt64(self.configuration.double("-PerfLabSeed", 7)))
        Queue.mainQueue().after(2.0, { [weak self] in
            guard let self else {
                return
            }
            var metrics = self.memorySample("baseline")
            var reopenReady: [Double] = []
            var reopenFrame: [Double] = []
            var reopenEmptyAtAttach: [Double] = []
            var reopenEmptyAtFrame: [Double] = []
            var step = 1
            self.openPanel { [weak self] in
                guard let self, let panel = self.controller as? EntertainmentReleasablePanel else {
                    completion([:], ["error": "not a releasable panel"])
                    return
                }
                func scrollSomewhere() {
                    guard let tableView = self.tableView else {
                        return
                    }
                    let limit = max(0, self.documentHeight() - tableView.frame.height)
                    tableView.clipView.scroll(to: NSPoint(x: 0, y: (CGFloat(random.next()) * limit).rounded()))
                    tableView.reflectScrolledClipView(tableView.clipView)
                }
                func finish() {
                    guard previewSettle > 0 else {
                        finishAfterSettle()
                        return
                    }
                    Queue.mainQueue().after(previewSettle, {
                        metrics.merge(self.memorySample("hiddenReleased"), uniquingKeysWith: { $1 })
                        metrics["hiddenReleasedDeltaFootprintMB"] = (metrics["hiddenReleasedFootprintMB"] ?? 0) - (metrics["baselineFootprintMB"] ?? 0)
                        ScopedImageCache.removeUnusedFromAll()
                        Queue.mainQueue().after(1.0, {
                            metrics.merge(self.memorySample("hiddenUnused"), uniquingKeysWith: { $1 })
                            metrics["hiddenUnusedDeltaFootprintMB"] = (metrics["hiddenUnusedFootprintMB"] ?? 0) - (metrics["baselineFootprintMB"] ?? 0)
                            finishAfterSettle()
                        })
                    })
                }
                func finishAfterSettle() {
                    Queue.mainQueue().after(previewSettle > 0 ? max(0, hiddenWait - previewSettle - 1) : hiddenWait, {
                        metrics.merge(self.memorySample("hidden"), uniquingKeysWith: { $1 })
                        metrics["hiddenDeltaFootprintMB"] = (metrics["hiddenFootprintMB"] ?? 0) - (metrics["baselineFootprintMB"] ?? 0)
                        metrics["hiddenDeltaMallocMB"] = (metrics["hiddenMallocInUseMB"] ?? 0) - (metrics["baselineMallocInUseMB"] ?? 0)
                        metrics["releasedFlag"] = panel.isDataReleased ? 1 : 0
                        metrics["reopenReadyMsP50"] = emojiPanelLabPercentile(reopenReady, 0.5)
                        metrics["reopenReadyMsMax"] = reopenReady.max() ?? 0
                        metrics["reopenFrameMsP50"] = emojiPanelLabPercentile(reopenFrame, 0.5)
                        metrics["reopenEmptyCellsAtAttachMax"] = reopenEmptyAtAttach.max() ?? 0
                        metrics["reopenEmptyCellsAtFrameMax"] = reopenEmptyAtFrame.max() ?? 0
                        metrics["reopenEmptyCellsAtFrameSum"] = reopenEmptyAtFrame.reduce(0, +)
                        let idleStart = self.processMonitor.snapshot()
                        Queue.mainQueue().after(idleSeconds, {
                            let idleEnd = self.processMonitor.snapshot()
                            metrics["hiddenIdleSeconds"] = idleEnd.time - idleStart.time
                            metrics["hiddenCpuMs"] = (idleEnd.cpuTime - idleStart.cpuTime) * 1000
                            metrics["hiddenMainCpuMs"] = (idleEnd.mainThreadCpuTime - idleStart.mainThreadCpuTime) * 1000
                            self.measureShow("cold", completion: { cold in
                                metrics.merge(cold, uniquingKeysWith: { $1 })
                                Queue.mainQueue().after(1.0, {
                                    let sample = self.loadSample()
                                    metrics["coldVisibleLoadedPercent"] = sample["visibleLoadedPercent"] ?? 0
                                    metrics["coldDataPlaceholderCells"] = sample["dataPlaceholderCells"] ?? 0
                                    metrics.merge(self.memorySample("reopened"), uniquingKeysWith: { $1 })
                                    completion(metrics, ["opens": "\(opens)", "reopenCache": reopenCache])
                                })
                            })
                        })
                    })
                }
                func cycle() {
                    scrollSomewhere()
                    Queue.mainQueue().after(1.0, {
                        self.hidePanel()
                        guard step < opens else {
                            finish()
                            return
                        }
                        step += 1
                        Queue.mainQueue().after(gap, {
                            switch reopenCache {
                            case "purge":
                                purgeImageCachesForMemoryPressure()
                            case "unused":
                                ScopedImageCache.removeUnusedFromAll()
                            default:
                                break
                            }
                            self.measureShow("reopen", completion: { values in
                                reopenReady.append(values["reopenReadyMs"] ?? 0)
                                reopenFrame.append(values["reopenFrameMs"] ?? 0)
                                reopenEmptyAtAttach.append(values["reopenEmptyCellsAtAttach"] ?? 0)
                                reopenEmptyAtFrame.append(values["reopenEmptyCellsAtFrame"] ?? 0)
                                Queue.mainQueue().after(1.0, cycle)
                            })
                        })
                    })
                }
                cycle()
            }
        })
    }

    private func runMulti(completion: @escaping ([String: Double], [String: String]) -> Void) {
        let panels = self.configuration.string("-PerfLabMultiPanels", "emoji,status,reactions").split(separator: ",").map(String.init)
        let before = self.memorySample("before")
        var metrics: [String: Double] = before
        for (index, panel) in panels.enumerated() {
            let window = self.makeWindow(origin: NSMakePoint(120 + CGFloat(index) * 380, 200))
            let (controller, getter) = self.makePanel(panel)
            self.present(controller, in: window)
            self.extraWindows.append((window, controller, getter))
        }
        NSApp.activate(ignoringOtherApps: true)
        Queue.mainQueue().after(self.configuration.double("-PerfLabMultiSettle", 5.0), { [weak self] in
            guard let self else {
                return
            }
            metrics.merge(self.memorySample("open"), uniquingKeysWith: { $1 })
            var totalLayers: Double = 0
            for (index, entry) in self.extraWindows.enumerated() {
                let sample = self.layerSample(entry.2())
                let name = panels[index]
                metrics[name + "TableLayers"] = sample["tableLayers"] ?? 0
                metrics[name + "LiveRowLayers"] = sample["liveRowLayers"] ?? 0
                metrics[name + "DecodedPackItems"] = sample["decodedPackItems"] ?? 0
                metrics[name + "Rows"] = sample["rows"] ?? 0
                metrics[name + "DataPlaceholderCells"] = sample["dataPlaceholderCells"] ?? 0
                totalLayers += sample["tableLayers"] ?? 0
            }
            metrics["totalTableLayers"] = totalLayers
            metrics["openDeltaFootprintMB"] = (metrics["openFootprintMB"] ?? 0) - (before["beforeFootprintMB"] ?? 0)
            metrics["openDeltaMallocMB"] = (metrics["openMallocInUseMB"] ?? 0) - (before["beforeMallocInUseMB"] ?? 0)
            self.closeExtraWindows()
            Queue.mainQueue().after(3.0, { [weak self] in
                guard let self else {
                    return
                }
                metrics.merge(self.memorySample("closed"), uniquingKeysWith: { $1 })
                completion(metrics, ["panels": panels.joined(separator: ",")])
            })
        })
    }

    private func memorySample(_ prefix: String) -> [String: Double] {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        let snapshot = self.processMonitor.snapshot()
        return [
            prefix + "FootprintMB": Double(snapshot.footprint) / 1048576.0,
            prefix + "MallocInUseMB": Double(stats.size_in_use) / 1048576.0,
            prefix + "Rows": Double(self.tableView?.count ?? 0)
        ]
    }

    private func hidePanel() {
        guard let controller = self.controller else {
            return
        }
        controller.viewWillDisappear(false)
        controller.view.removeFromSuperview()
        controller.viewDidDisappear(false)
    }

    private func visibleEmptyCells() -> Int {
        var empty = 0
        self.tableView?.enumerateViews(with: { view in
            if let row = view as? PanelLayerWindowLabRow {
                empty += row.labVisibleEmptyCells()
            }
            return true
        })
        return empty
    }

    private func scrollOffset() -> Double {
        return Double(self.tableView?.clipView.bounds.minY ?? 0)
    }

    private func scrollForRelease() {
        guard let tableView = self.tableView else {
            return
        }
        let limit = max(0, self.documentHeight() - tableView.frame.height)
        let offset = min(CGFloat(self.configuration.double("-PerfLabReleaseOffset", 1500)), limit)
        tableView.clipView.scroll(to: NSPoint(x: 0, y: offset))
        tableView.reflectScrolledClipView(tableView.clipView)
    }

    private func measureShow(_ prefix: String, completion: @escaping ([String: Double]) -> Void) {
        guard let controller = self.controller, let panel = controller as? EntertainmentReleasablePanel, let contentView = self.window?.contentView else {
            completion([:])
            return
        }
        let start = self.processMonitor.snapshot()
        let startTime = CFAbsoluteTimeGetCurrent()
        contentView.addSubview(controller.view)
        controller.viewWillAppear(false)
        controller.view.layoutSubtreeIfNeeded()
        let emptyAtAttach = self.visibleEmptyCells()
        panel.whenDataRebuilt({ [weak self] in
            guard let self else {
                return
            }
            let readyTime = CFAbsoluteTimeGetCurrent()
            controller.view.layoutSubtreeIfNeeded()
            controller.view.displayIfNeeded()
            CATransaction.flush()
            let end = self.processMonitor.snapshot()
            let frameTime = CFAbsoluteTimeGetCurrent()
            let emptyAtFrame = self.visibleEmptyCells()
            controller.viewDidAppear(false)
            completion([
                prefix + "EmptyCellsAtAttach": Double(emptyAtAttach),
                prefix + "EmptyCellsAtFrame": Double(emptyAtFrame),
                prefix + "ReadyMs": (readyTime - startTime) * 1000,
                prefix + "FrameMs": (frameTime - startTime) * 1000,
                prefix + "MainCpuMs": (end.mainThreadCpuTime - start.mainThreadCpuTime) * 1000,
                prefix + "RowsAtFrame": Double(self.tableView?.count ?? 0),
                prefix + "Offset": self.scrollOffset()
            ])
        })
    }

    private func runRelease(completion: @escaping ([String: Double], [String: String]) -> Void) {
        guard let emoji = self.controller as? EntertainmentReleasablePanel else {
            completion([:], ["error": "not a releasable panel"])
            return
        }
        var metrics: [String: Double] = [:]
        self.scrollForRelease()
        Queue.mainQueue().after(3.0, { [weak self] in
            guard let self else {
                return
            }
            metrics.merge(self.memorySample("shown"), uniquingKeysWith: { $1 })
            metrics["shownOffset"] = self.scrollOffset()
            self.hidePanel()
            Queue.mainQueue().after(3.0, { [weak self] in
                guard let self else {
                    return
                }
                metrics.merge(self.memorySample("hidden"), uniquingKeysWith: { $1 })
                emoji.releaseDataNow()
                Queue.mainQueue().after(5.0, { [weak self] in
                    guard let self else {
                        return
                    }
                    metrics.merge(self.memorySample("released"), uniquingKeysWith: { $1 })
                    metrics["releasedFlag"] = emoji.isDataReleased ? 1 : 0
                    self.measureShow("cold", completion: { [weak self] cold in
                        metrics.merge(cold, uniquingKeysWith: { $1 })
                        Queue.mainQueue().after(3.0, { [weak self] in
                            guard let self else {
                                return
                            }
                            metrics.merge(self.memorySample("rebuilt"), uniquingKeysWith: { $1 })
                            self.hidePanel()
                            Queue.mainQueue().after(2.0, { [weak self] in
                                self?.measureShow("warm", completion: { [weak self] warm in
                                    metrics.merge(warm, uniquingKeysWith: { $1 })
                                    self?.hidePanel()
                                    emoji.releaseDataNow()
                                    emoji.prepareReleasedData()
                                    Queue.mainQueue().after(5.0, { [weak self] in
                                        guard let self else {
                                            return
                                        }
                                        metrics.merge(self.memorySample("prepared"), uniquingKeysWith: { $1 })
                                        self.measureShow("prepared", completion: { prepared in
                                            metrics.merge(prepared, uniquingKeysWith: { $1 })
                                            completion(metrics, [:])
                                        })
                                    })
                                })
                            })
                        })
                    })
                })
            })
        })
    }
}
#endif
