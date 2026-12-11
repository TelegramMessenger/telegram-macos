#if DEBUG
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import PerfLab
import EntertainmentUI
import ChatUI
import TelegramUtils
import TelegramTheme
import GalleryUI
import LockdownMode
import ImageDecodeXPC

enum ActiveUseLab {
    private static var session: AnyObject?
    private static var didStart = false

    static func startIfRequested<Context: AccountContextProtocol>(context: Context, outputDirectory: URL) {
        guard !self.didStart, let configuration = PerfLabConfiguration.fromLaunchArguments(defaultOutputDirectory: outputDirectory), configuration.lab == "active-use" else {
            return
        }
        self.didStart = true
        Queue.mainQueue().after(configuration.double("-PerfLabStartDelay", 4.0), {
            let session = ActiveUseLabSession(context: context, configuration: configuration, completion: {
                ActiveUseLab.session = nil
                if configuration.quitWhenDone {
                    NSApp.terminate(nil)
                }
            })
            ActiveUseLab.session = session
            session.start()
        })
    }
}

private struct ActiveUseChat {
    let peerId: PeerId
    let title: String
    let kind: String
    var media: Int
}

private struct ActiveUseSample {
    let time: Double
    let phase: String
    let footprint: Double
    let malloc: Double
}

private struct ActiveUseCategoryDump {
    let time: Double
    let phase: String
    let footprint: Double
    let categories: [(String, Double)]
}

private struct ActiveUsePhase {
    let name: String
    let start: Double
    var end: Double
    let startFootprint: Double
    var endFootprint: Double
    var maxFootprint: Double
}

private func activeUsePercentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else {
        return 0
    }
    let sorted = values.sorted()
    let rank = Int((p * Double(sorted.count)).rounded(.up)) - 1
    return sorted[min(max(rank, 0), sorted.count - 1)]
}

private func activeUseRound(_ value: Double) -> String {
    return String(format: "%.1f", value)
}

private final class ActiveUseLabSession<Context: AccountContextProtocol> {
    private let context: Context
    private let configuration: PerfLabConfiguration
    private let completion: () -> Void
    private let report: PerfLabReport
    private let monitor = PerfLabProcessMonitor()
    private let artifacts: URL
    private let loadDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private var chats: [ActiveUseChat] = []
    private var samples: [ActiveUseSample] = []
    private var dumps: [ActiveUseCategoryDump] = []
    private var phases: [ActiveUsePhase] = []
    private var decodeMarks: [String] = []
    private var glassMarks: [String] = []
    private var timeline: [String] = []
    private var notes: [String: String] = [:]
    private var sampler: SwiftSignalKit.Timer?
    private var watchdog: SwiftSignalKit.Timer?
    private var dumpInFlight = false
    private var lastDumpAt: Double = -1000
    private var activeStart: Double?
    private var activeEnd: Double?
    private var phase = "start"
    private var finished = false
    private let startedAt = CACurrentMediaTime()
    private var dumpIndex = 0
    private let scenario: String
    private var heapMarks: [String] = []
    private var heapInFlight = false
    private var resizeSteps: [Double] = []
    private var resizeSettles: [Double] = []

    init(context: Context, configuration: PerfLabConfiguration, completion: @escaping () -> Void) {
        self.context = context
        self.configuration = configuration
        self.completion = completion
        self.report = PerfLabReport(configuration: configuration)
        self.artifacts = configuration.outputDirectory.appendingPathComponent("active-use-\(configuration.label)")
        self.scenario = configuration.string("-PerfLabScenario", "stress")
    }

    private var isTypical: Bool {
        return self.scenario == "typical" || self.scenario == "resize"
    }

    private var postsEvents: Bool {
        return self.configuration.double("-PerfLabPostEvents", self.scenario == "typical" ? 1 : 0) != 0
    }

    private func pulseEventLoop() {
        guard self.postsEvents, let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) else {
            return
        }
        NSApp.postEvent(event, atStart: false)
    }

    private var elapsed: Double {
        return CACurrentMediaTime() - self.startedAt
    }

    private var navigation: NavigationViewController {
        return self.context.bindings.rootNavigation()
    }

    private func mark(_ text: String) {
        let line = "\(activeUseRound(self.elapsed)) [\(self.phase)] \(text)"
        self.timeline.append(line)
        NSLog("ActiveUseLab %@", line)
    }

    private func after(_ seconds: Double, _ f: @escaping () -> Void) {
        Queue.mainQueue().after(seconds, { [weak self] in
            guard let self, !self.finished else {
                return
            }
            f()
        })
    }

    private func waitUntil(timeout: Double, _ predicate: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        let start = CACurrentMediaTime()
        func poll() {
            if self.finished {
                return
            }
            if predicate() {
                completion(true)
            } else if CACurrentMediaTime() - start > timeout {
                completion(false)
            } else {
                Queue.mainQueue().after(0.05, poll)
            }
        }
        poll()
    }

    private func views<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var result: [T] = []
        var queue: [NSView] = [root]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let match = view as? T {
                result.append(match)
            }
            queue.append(contentsOf: view.subviews)
        }
        return result
    }

    private func glassCensus() -> String {
        guard #available(macOS 26.0, *) else {
            return "-"
        }
        let wrappers: Set<String> = ["LiquidGlassView", "GlassContentView", "FlippedGlassEffectContainerView", "GlassContainerView", "View", "FlippableView", "NSView"]
        var views = 0
        var visible = 0
        var hidden = 0
        var offscreen = 0
        var owners: [String: Int] = [:]
        for window in NSApp.windows where window.isVisible {
            guard let root = window.contentView?.superview ?? window.contentView else {
                continue
            }
            var queue: [NSView] = [root]
            while let view = queue.popLast() {
                views += 1
                queue.append(contentsOf: view.subviews)
                guard view is NSGlassEffectView else {
                    continue
                }
                let state: String
                if view.isHiddenOrHasHiddenAncestor {
                    hidden += 1
                    state = "h"
                } else if view.visibleRect.isEmpty {
                    offscreen += 1
                    state = "o"
                } else {
                    visible += 1
                    state = "v"
                }
                var owner = view.superview
                var names: [String] = []
                while let current = owner, names.count < 2 {
                    let name = String(describing: type(of: current))
                    if !wrappers.contains(name) {
                        names.append(name)
                    }
                    owner = current.superview
                }
                owners[names.joined(separator: "<") + "/" + state, default: 0] += 1
            }
        }
        let top = owners.sorted(by: { $0.value > $1.value }).map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        return "views \(views) glass v\(visible)/h\(hidden)/o\(offscreen) [\(top)]"
    }

    private func footprintMB() -> Double {
        return Double(self.monitor.snapshot().footprint) / 1048576.0
    }

    private func mallocInUse() -> Double {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Double(stats.size_in_use) / 1048576.0
    }

    private func beginPhase(_ name: String) {
        let now = self.elapsed
        let value = self.footprintMB()
        if var last = self.phases.last, last.end < 0 {
            last.end = now
            last.endFootprint = value
            self.phases[self.phases.count - 1] = last
        }
        self.phase = name
        let lookups = ImageDecodeCacheLookup.counts
        self.decodeMarks.append("\(name) \(ImageDecodeClient.sentCount)/\(lookups.attempts)/\(lookups.misses)/\(ImageDecodeRedraw.releasedCount)")
        self.glassMarks.append("\(name) \(self.glassCensus())")
        self.heapCensus(name)
        self.pulseEventLoop()
        self.phases.append(ActiveUsePhase(name: name, start: now, end: -1, startFootprint: value, endFootprint: value, maxFootprint: value))
        self.mark("phase \(name) at \(activeUseRound(value)) MB")
    }

    func start() {
        try? FileManager.default.createDirectory(at: self.artifacts, withIntermediateDirectories: true)
        if UserDefaults.standard.bool(forKey: "PerfLabKeepDrawnDecodes") {
            ImageDecodeRedraw.releasesDrawn = false
        }
        ChatReadOnlyLab.isEnabled = true
        let timeout = self.configuration.double("-PerfLabTimeout", 900)
        self.watchdog = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
            guard let self, !self.finished else {
                return
            }
            self.notes["error"] = "lab did not finish within \(Int(timeout)) s"
            self.finish()
        }, queue: Queue.mainQueue())
        self.watchdog?.start()
        let interval = self.configuration.double("-PerfLabSampleInterval", 1.0)
        self.sampler = SwiftSignalKit.Timer(timeout: interval, repeat: true, completion: { [weak self] in
            self?.tick()
        }, queue: Queue.mainQueue())
        self.sampler?.start()
        self.mark("start, scenario \(self.scenario), account \(self.context.peerId.toInt64()), layout \(self.context.layout), artifacts \(self.artifacts.path)")
        self.context.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppLabs.hooks.showChatList(self.context)
        self.navigation.close(animated: false)
        self.loadDisposable.set((self.candidates() |> deliverOnMainQueue).start(next: { [weak self] chats in
            guard let self else {
                return
            }
            self.chats = chats
            self.notes["chats"] = chats.map { "\($0.peerId.toInt64()) \($0.title) (\($0.kind), \($0.media) media)" }.joined(separator: "; ")
            self.notes["repeat"] = "-PerfLabPeers " + chats.map { "\($0.peerId.toInt64())" }.joined(separator: ",")
            self.mark("chats: \(self.notes["chats"] ?? "")")
            guard !chats.isEmpty else {
                self.notes["error"] = "no eligible chats"
                self.finish()
                return
            }
            self.beginPhase("settle")
            self.after(self.configuration.double("-PerfLabSettleSeconds", 10), { [weak self] in
                guard let self else {
                    return
                }
                if self.scenario == "resize" {
                    self.runResize()
                } else {
                    self.runBaseline()
                }
            })
        }))
    }

    private func tick() {
        let value = self.footprintMB()
        let now = self.elapsed
        self.samples.append(ActiveUseSample(time: now, phase: self.phase, footprint: value, malloc: self.mallocInUse()))
        if var last = self.phases.last, last.end < 0 {
            last.maxFootprint = max(last.maxFootprint, value)
            self.phases[self.phases.count - 1] = last
        }
        let every = self.configuration.double("-PerfLabCategoryEvery", 5)
        if every > 0, self.activeStart != nil, self.activeEnd == nil, now - self.lastDumpAt >= every {
            self.dumpCategories(completion: nil)
        }
    }

    private func pinnedPeers() -> [Int64] {
        return self.configuration.string("-PerfLabPeers", "").split(separator: ",").compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
    }

    private func candidates() -> Signal<[ActiveUseChat], NoError> {
        let context = self.context
        let accountPeerId = context.peerId
        let contentSettings = context.contentSettings
        let typical = self.isTypical
        let limit = Int(self.configuration.double("-PerfLabChats", typical ? 8 : 6))
        let pinned = self.pinnedPeers()
        let list: Signal<[ActiveUseChat], NoError> = context.engine.messages.chatList(group: .root, count: 200)
        |> take(1)
        |> map { chatList -> [ActiveUseChat] in
            var result: [ActiveUseChat] = []
            for item in chatList.items.reversed() {
                guard case let .chatList(peerId) = item.id, let peer = item.renderedPeer.peer, peerId != accountPeerId else {
                    continue
                }
                let rawPeer = peer._asPeer()
                if !pinned.isEmpty {
                    if pinned.contains(peerId.toInt64()) {
                        let kind: String
                        switch peer {
                        case let .channel(channel):
                            if case .broadcast = channel.info {
                                kind = "channel"
                            } else {
                                kind = "supergroup"
                            }
                        case .legacyGroup:
                            kind = "group"
                        case let .user(user):
                            kind = user.botInfo != nil ? "bot" : "user"
                        case .secretChat, .community:
                            kind = "other"
                        }
                        result.append(ActiveUseChat(peerId: peerId, title: rawPeer.displayTitle, kind: kind, media: 0))
                    }
                    continue
                }
                if let counters = item.readCounters, counters.isUnread || counters.count != 0 || counters.markedUnread {
                    continue
                }
                if item.hasUnseenMentions || item.hasUnseenReactions || item.hasFailed || item.forumTopicData != nil || item.displayAsTopicList || item.draft != nil {
                    continue
                }
                if rawPeer.hasSensitiveContent(platform: "ios", contentSettings: contentSettings) || rawPeer.restrictionText(contentSettings) != nil {
                    continue
                }
                let kind: String
                switch peer {
                case let .channel(channel):
                    if channel.flags.contains(.isForum) || channel.flags.contains(.isMonoforum) || channel.participationStatus != .member {
                        continue
                    }
                    if case .broadcast = channel.info {
                        kind = "channel"
                    } else {
                        kind = "supergroup"
                    }
                case .legacyGroup:
                    kind = "group"
                case let .user(user):
                    if user.botInfo != nil || user.flags.contains(.isSupport) || user.id.isTelegramNotifications || user.isDeleted {
                        continue
                    }
                    kind = "user"
                case .secretChat, .community:
                    continue
                }
                result.append(ActiveUseChat(peerId: peerId, title: rawPeer.displayTitle, kind: kind, media: 0))
            }
            return result
        }
        let postbox = context.account.postbox
        return list
        |> mapToSignal { candidates -> Signal<[ActiveUseChat], NoError> in
            return postbox.transaction { transaction -> [ActiveUseChat] in
                let counted = candidates.prefix(80).map { candidate -> ActiveUseChat in
                    var candidate = candidate
                    candidate.media = transaction.getMessageIndicesWithTag(peerId: candidate.peerId, threadId: nil, namespace: Namespaces.Message.Cloud, tag: .photoOrVideo).count
                    return candidate
                }
                if !pinned.isEmpty {
                    return pinned.compactMap { id in counted.first(where: { $0.peerId.toInt64() == id }) }
                }
                if typical {
                    return Array(counted.prefix(limit))
                }
                let withMedia = counted.filter { $0.media >= 20 }
                let chosen = Array(withMedia.prefix(limit))
                return chosen.sorted(by: { $0.peerId.toInt64() < $1.peerId.toInt64() })
            }
        }
    }

    private func runBaseline() {
        self.beginPhase("baseline")
        self.dumpCategories(name: "baseline", completion: { [weak self] in
            guard let self else {
                return
            }
            self.activeStart = self.elapsed
            self.runChat(index: 0)
        })
    }

    private func open(_ chat: ActiveUseChat, completion: @escaping (ChatController<Context>?) -> Void) {
        let navigation = self.navigation
        let animated = self.context.layout == .single
        if animated, navigation.stackCount > 1 {
            navigation.close(animated: false)
        }
        if LockdownMode.requiresChatAuthorization(scope: .baseline) {
            navigation.push(ChatController(context: self.context, chatLocation: .peer(chat.peerId)), animated)
        } else {
            AppLabs.hooks.navigateToChat(navigation, self.context, chat.peerId, animated)
        }
        self.waitUntil(timeout: 15, {
            guard let controller = navigation.controller as? ChatController<Context>, controller.chatLocation.peerId == chat.peerId else {
                return false
            }
            return controller.view.window != nil && controller.genericView.historyCount > 2
        }, completion: { [weak self] opened in
            guard let self else {
                return
            }
            let controller = navigation.controller as? ChatController<Context>
            self.pulseEventLoop()
            if !opened || controller?.chatLocation.peerId != chat.peerId {
                self.mark("\(chat.title) did not open")
                completion(nil)
            } else {
                completion(controller)
            }
        })
    }

    private func wheel(_ table: ChatControllerView, delta: Double) {
        if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0), let nsEvent = NSEvent(cgEvent: event) {
            table.historyScrollWheel(with: nsEvent)
        }
    }

    private func wheel(_ table: NSScrollView, delta: Double) {
        if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0), let nsEvent = NSEvent(cgEvent: event) {
            table.scrollWheel(with: nsEvent)
        }
    }

    private func scroll(_ table: ChatControllerView, steps: Int, pixels: Double, interval: Double, completion: @escaping () -> Void) {
        self.scroll(steps: steps, interval: interval, wheel: { [weak self] in self?.wheel(table, delta: pixels) }, completion: completion)
    }

    private func scroll(_ table: NSScrollView, steps: Int, pixels: Double, interval: Double, completion: @escaping () -> Void) {
        self.scroll(steps: steps, interval: interval, wheel: { [weak self] in self?.wheel(table, delta: pixels) }, completion: completion)
    }

    private func scroll(steps: Int, interval: Double, wheel: @escaping () -> Void, completion: @escaping () -> Void) {
        var remaining = steps
        func step() {
            if self.finished {
                return
            }
            guard remaining > 0 else {
                completion()
                return
            }
            remaining -= 1
            wheel()
            self.pulseEventLoop()
            Queue.mainQueue().after(interval, step)
        }
        step()
    }

    private func runChat(index: Int) {
        guard index < self.chats.count else {
            if self.isTypical {
                self.runTypicalGallery()
            } else {
                self.runGallery()
            }
            return
        }
        let chat = self.chats[index]
        self.beginPhase("chat\(index)")
        self.open(chat, completion: { [weak self] controller in
            guard let self else {
                return
            }
            guard let controller else {
                self.runChat(index: index + 1)
                return
            }
            self.after(1.0, { [weak self] in
                guard let self else {
                    return
                }
                if self.isTypical {
                    let steps = Int(self.configuration.double("-PerfLabScrollSteps", 4))
                    let pixels = self.configuration.double("-PerfLabScrollStep", 400)
                    let interval = self.configuration.double("-PerfLabScrollInterval", 1.5)
                    self.scroll(controller.genericView, steps: steps, pixels: pixels, interval: interval, completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.after(self.configuration.double("-PerfLabReadSeconds", 3), { [weak self] in
                            self?.runChat(index: index + 1)
                        })
                    })
                    return
                }
                let steps = Int(self.configuration.double("-PerfLabScrollSteps", 14))
                let pixels = self.configuration.double("-PerfLabScrollStep", 600)
                self.scroll(controller.genericView, steps: steps, pixels: pixels, interval: 0.35, completion: { [weak self] in
                    controller.chatInteraction.scrollToLatest(false)
                    self?.after(1.5, { [weak self] in
                        self?.runChat(index: index + 1)
                    })
                })
            })
        })
    }

    private func latestVisualMedia(peerId: PeerId) -> Signal<Message?, NoError> {
        return self.context.account.postbox.transaction { transaction -> Message? in
            let indices = transaction.getMessageIndicesWithTag(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, tag: .photoOrVideo)
            guard let last = indices.max() else {
                return nil
            }
            return transaction.getMessage(last.id)
        }
    }

    private func runGallery() {
        guard let chat = self.chats.first else {
            self.runPanels()
            return
        }
        self.beginPhase("gallery")
        self.open(chat, completion: { [weak self] controller in
            guard let self else {
                return
            }
            guard controller != nil else {
                self.runPanels()
                return
            }
            self.actionDisposable.set((self.latestVisualMedia(peerId: chat.peerId) |> deliverOnMainQueue).start(next: { [weak self] message in
                guard let self else {
                    return
                }
                guard let message else {
                    self.mark("no photo or video in \(chat.title)")
                    self.runPanels()
                    return
                }
                let openStart = CACurrentMediaTime()
                showChatGallery(context: self.context, message: message, nil, nil, type: .history, reversed: false, chatMode: .history, chatLocation: .peer(chat.peerId))
                self.measureGalleryOpen(start: openStart)
                self.waitUntil(timeout: 15, {
                    return (getGalleryViewer()?.pager.items.count ?? 0) >= 2
                }, completion: { [weak self] opened in
                    guard let self else {
                        return
                    }
                    guard opened, let viewer = getGalleryViewer() else {
                        self.mark("gallery did not open")
                        closeGalleryViewer(false)
                        self.after(2.0, { [weak self] in
                            self?.runPanels()
                        })
                        return
                    }
                    self.mark("gallery open with \(viewer.pager.items.count) items")
                    self.pageGallery(remaining: Int(self.configuration.double("-PerfLabGalleryPages", 8)), backwards: true, previous: viewer.pager.selectedItem?.entry.message?.id)
                })
            }))
        })
    }

    private func pageGallery(remaining: Int, backwards: Bool, previous: MessageId?) {
        guard remaining > 0, let viewer = getGalleryViewer() else {
            closeGalleryViewer(true)
            self.after(3.0, { [weak self] in
                self?.runPanels()
            })
            return
        }
        if backwards {
            viewer.pager.prev()
        } else {
            viewer.pager.next()
        }
        self.measureGalleryPage(previous: previous, backwards: backwards, start: CACurrentMediaTime())
        self.after(1.2, { [weak self] in
            guard let self else {
                return
            }
            let current = getGalleryViewer()?.pager.selectedItem?.entry.message?.id
            let moved = current != previous
            self.pageGallery(remaining: remaining - 1, backwards: moved ? backwards : !backwards, previous: current)
        })
    }

    private var galleryPageTimes: [String] = []
    private var galleryPreloadTimes: [String] = []

    private func galleryContents(_ item: MGalleryItem) -> Any? {
        var contents: Any?
        _ = (item.view.get() |> take(1)).start(next: { view in
            contents = view.layer?.contents
        })
        return contents
    }

    private func measureGalleryOpen(start: Double) {
        func poll() {
            if self.finished {
                return
            }
            let elapsed = (CACurrentMediaTime() - start) * 1000
            if let item = getGalleryViewer()?.pager.selectedItem, self.galleryContents(item) != nil {
                self.notes["galleryOpenMs"] = "\(Int(elapsed.rounded()))"
            } else if elapsed < 5000 {
                Queue.mainQueue().after(0.002, poll)
            }
        }
        poll()
    }

    private func measureGalleryPreload(start: Double) {
        guard let pager = getGalleryViewer()?.pager else {
            return
        }
        let items = pager.items
        let index = pager.currentIndex
        let pending = [index - 1, index + 1].filter { $0 >= 0 && $0 < items.count }.map { items[$0] }.filter { self.galleryContents($0) == nil }
        guard !pending.isEmpty else {
            return
        }
        var remaining = pending
        func poll() {
            if self.finished {
                return
            }
            let elapsed = (CACurrentMediaTime() - start) * 1000
            remaining = remaining.filter { item in
                if self.galleryContents(item) != nil {
                    self.galleryPreloadTimes.append("\(Int(elapsed.rounded()))")
                    return false
                }
                return true
            }
            if !remaining.isEmpty, elapsed < 1100 {
                Queue.mainQueue().after(0.002, poll)
            }
        }
        poll()
    }

    private func measureGalleryPage(previous: MessageId?, backwards: Bool, start: Double) {
        func poll() {
            if self.finished {
                return
            }
            let elapsed = (CACurrentMediaTime() - start) * 1000
            guard let item = getGalleryViewer()?.pager.selectedItem, item.entry.message?.id != previous else {
                if elapsed < 1100 {
                    Queue.mainQueue().after(0.002, poll)
                }
                return
            }
            if self.galleryContents(item) != nil {
                self.galleryPageTimes.append("\(backwards ? "b" : "f")\(Int(elapsed.rounded()))")
                self.measureGalleryPreload(start: CACurrentMediaTime())
            } else if elapsed < 1100 {
                Queue.mainQueue().after(0.002, poll)
            } else {
                self.galleryPageTimes.append("\(backwards ? "b" : "f")>1100")
            }
        }
        poll()
    }


    private func latestPhoto(in chats: [ActiveUseChat]) -> Signal<(ActiveUseChat, Message)?, NoError> {
        return self.context.account.postbox.transaction { transaction -> (ActiveUseChat, Message)? in
            var fallback: (ActiveUseChat, Message)?
            for chat in chats {
                let indices = transaction.getMessageIndicesWithTag(peerId: chat.peerId, threadId: nil, namespace: Namespaces.Message.Cloud, tag: .photo).sorted(by: >)
                for index in indices.prefix(10) {
                    guard let message = transaction.getMessage(index.id), message.media.contains(where: { $0 is TelegramMediaImage }) else {
                        continue
                    }
                    if indices.count >= 5 {
                        return (chat, message)
                    }
                    if fallback == nil {
                        fallback = (chat, message)
                    }
                    break
                }
            }
            return fallback
        }
    }

    private func runTypicalGallery() {
        self.beginPhase("gallery")
        var order: [ActiveUseChat] = []
        if let last = self.chats.last {
            order.append(last)
        }
        order.append(contentsOf: self.chats.dropLast())
        self.actionDisposable.set((self.latestPhoto(in: order) |> deliverOnMainQueue).start(next: { [weak self] found in
            guard let self else {
                return
            }
            guard let (chat, message) = found else {
                self.mark("no photo in the read chats")
                self.runTypicalPanel()
                return
            }
            let show: () -> Void = { [weak self] in
                guard let self else {
                    return
                }
                showChatGallery(context: self.context, message: message, nil, nil, type: .history, reversed: false, chatMode: .history, chatLocation: .peer(chat.peerId))
                self.measureGalleryOpen(start: CACurrentMediaTime())
                self.waitUntil(timeout: 5, {
                    return getGalleryViewer() != nil
                }, completion: { [weak self] opened in
                    guard let self else {
                        return
                    }
                    self.mark("gallery \(opened ? "shown" : "did not open") for message \(message.id.id) in \(chat.title)")
                    self.after(opened ? self.configuration.double("-PerfLabGallerySeconds", 3) : 0, { [weak self] in
                        closeGalleryViewer(true)
                        self?.after(2.0, { [weak self] in
                            self?.runTypicalPanel()
                        })
                    })
                })
            }
            if self.chatController?.chatLocation.peerId == chat.peerId {
                show()
            } else {
                self.open(chat, completion: { [weak self] controller in
                    guard let self else {
                        return
                    }
                    if controller == nil {
                        self.runTypicalPanel()
                    } else {
                        self.after(1.0, show)
                    }
                })
            }
        }))
    }

    private func visibleEntertainmentButton() -> ImageButton? {
        guard let button = self.entertainmentButton(), button.window != nil, !button.isHiddenOrHasHiddenAncestor else {
            return nil
        }
        return button
    }

    private func runTypicalPanel() {
        self.beginPhase("panels")
        if self.visibleEntertainmentButton() != nil {
            self.openTypicalPanel()
            return
        }
        guard let chat = self.chats.reversed().first(where: { $0.kind == "user" }) ?? self.chats.reversed().first(where: { $0.kind == "group" || $0.kind == "supergroup" }) else {
            self.mark("no chat with an input field")
            self.runTypicalSwitch()
            return
        }
        self.open(chat, completion: { [weak self] _ in
            self?.after(1.0, { [weak self] in
                self?.openTypicalPanel()
            })
        })
    }

    private func openTypicalPanel() {
        guard let button = self.visibleEntertainmentButton() else {
            self.mark("no entertainment button")
            self.runTypicalSwitch()
            return
        }
        button.send(event: .Click)
        self.waitUntil(timeout: 1.5, { [weak self] in
            return self?.entertainmentTable() != nil
        }, completion: { [weak self] shown in
            if !shown {
                self?.mark("entertainment button opens on hover")
                button.send(event: .LongOver)
            }
            self?.waitForTypicalPanel(button)
        })
    }

    private func waitForTypicalPanel(_ button: ImageButton) {
        self.waitUntil(timeout: 4, { [weak self] in
            return self?.entertainmentTable() != nil
        }, completion: { [weak self] shown in
            guard let self else {
                return
            }
            self.mark("entertainment panel \(shown ? "shown" : "did not show")")
            self.after(shown ? self.configuration.double("-PerfLabPanelSeconds", 3) : 0.5, { [weak self] in
                guard let self else {
                    return
                }
                self.closePanel(button)
                self.after(2.0, { [weak self] in
                    self?.runTypicalSwitch()
                })
            })
        })
    }

    private func runTypicalSwitch() {
        self.beginPhase("switch")
        let count = self.chats.count
        let back = Int(self.configuration.double("-PerfLabSwitchChats", 2))
        let order = (0 ..< min(back, max(0, count - 1))).map { self.chats[count - 2 - $0] }
        func step(_ index: Int) {
            guard index < order.count else {
                self.runIdle()
                return
            }
            self.open(order[index], completion: { [weak self] _ in
                guard let self else {
                    return
                }
                self.after(self.configuration.double("-PerfLabReadSeconds", 3), {
                    step(index + 1)
                })
            })
        }
        step(0)
    }

    private func runResize() {
        guard let chat = self.chats.first else {
            self.finish()
            return
        }
        self.beginPhase("resize")
        self.open(chat, completion: { [weak self] controller in
            guard let self else {
                return
            }
            guard let controller else {
                self.notes["error"] = "\(chat.title) did not open"
                self.finish()
                return
            }
            self.after(2.0, { [weak self] in
                guard let self else {
                    return
                }
                let table = controller.genericView
                let steps = Int(self.configuration.double("-PerfLabScrollSteps", 6))
                self.scroll(table, steps: steps, pixels: self.configuration.double("-PerfLabScrollStep", 400), interval: 0.6, completion: { [weak self] in
                    self?.after(2.0, { [weak self] in
                        self?.resizeCycle(remaining: Int(self?.configuration.double("-PerfLabResizeCycles", 4) ?? 4), table: table)
                    })
                })
            })
        })
    }

    private func resizeCycle(remaining: Int, table: ChatControllerView) {
        guard remaining > 0 else {
            self.finishResize(table: table)
            return
        }
        let window = self.context.window
        let start = window.frame
        let delta = self.configuration.double("-PerfLabResizeDelta", 160)
        let steps = Int(self.configuration.double("-PerfLabResizeSteps", 30))
        let layout = self.context.layout
        func drag(_ step: Int, shrinking: Bool, completion: @escaping () -> Void) {
            if self.finished {
                return
            }
            guard step <= steps else {
                completion()
                return
            }
            let progress = Double(step) / Double(steps)
            let offset = delta * (shrinking ? progress : 1 - progress)
            let frame = NSMakeRect(start.minX, start.minY, start.width - offset, start.height)
            let begin = CACurrentMediaTime()
            window.setFrame(frame, display: true)
            self.resizeSteps.append((CACurrentMediaTime() - begin) * 1000)
            Queue.mainQueue().after(1.0 / 60.0, {
                drag(step + 1, shrinking: shrinking, completion: completion)
            })
        }
        func settle(_ completion: @escaping () -> Void) {
            let before = self.monitor.snapshot().mainThreadCpuTime
            self.after(0.8, { [weak self] in
                guard let self else {
                    return
                }
                self.resizeSettles.append((self.monitor.snapshot().mainThreadCpuTime - before) * 1000)
                completion()
            })
        }
        drag(1, shrinking: true, completion: {
            settle({
                drag(1, shrinking: false, completion: {
                    settle({ [weak self] in
                        guard let self else {
                            return
                        }
                        if self.context.layout != layout {
                            self.mark("layout changed during resize")
                        }
                        self.resizeCycle(remaining: remaining - 1, table: table)
                    })
                })
            })
        })
    }

    private func finishResize(table: ChatControllerView) {
        let steps = self.resizeSteps
        let settles = self.resizeSettles
        let mean = steps.isEmpty ? 0 : steps.reduce(0, +) / Double(steps.count)
        let metrics: [String: Double] = [
            "resizeSteps": Double(steps.count),
            "resizeStepMeanMs": mean,
            "resizeStepP50Ms": activeUsePercentile(steps, 0.5),
            "resizeStepP90Ms": activeUsePercentile(steps, 0.9),
            "resizeStepMaxMs": steps.max() ?? 0,
            "resizeSettleMeanMs": settles.isEmpty ? 0 : settles.reduce(0, +) / Double(settles.count),
            "resizeSettleMaxMs": settles.max() ?? 0,
            "tableRows": Double(table.historyCount)
        ]
        self.notes["resizeSettlesMs"] = settles.map { activeUseRound($0) }.joined(separator: " ")
        self.report.add(scenario: "resize", run: 0, metrics: metrics, notes: self.notes)
        let text = "active-use resize \(self.configuration.label): \(steps.count) steps, mean \(activeUseRound(mean)) ms, p50 \(activeUseRound(metrics["resizeStepP50Ms"] ?? 0)), p90 \(activeUseRound(metrics["resizeStepP90Ms"] ?? 0)), max \(activeUseRound(metrics["resizeStepMaxMs"] ?? 0)) ms; settle main-thread ms after each drag: \(self.notes["resizeSettlesMs"] ?? ""); \(table.historyCount) rows\nheap: \(self.heapMarks.joined(separator: "; "))\nchats: \(self.notes["chats"] ?? "")"
        self.finished = true
        self.sampler?.invalidate()
        self.watchdog?.invalidate()
        self.loadDisposable.dispose()
        self.actionDisposable.dispose()
        ChatReadOnlyLab.isEnabled = false
        let url = self.report.write()
        if let url {
            try? text.write(to: url.deletingPathExtension().appendingPathExtension("summary.txt"), atomically: true, encoding: .utf8)
        }
        NSLog("ActiveUseLab summary\n%@", text)
        self.completion()
    }

    private func heapCensus(_ name: String) {
        let classes = self.configuration.string("-PerfLabHeapCensus", "").split(separator: ",").map { String($0) }
        guard !classes.isEmpty, !self.heapInFlight else {
            return
        }
        self.heapInFlight = true
        let output = self.artifacts.appendingPathComponent("heap-\(name).txt")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: output) else {
            self.heapInFlight = false
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/heap")
        process.arguments = ["-q", "\(ProcessInfo.processInfo.processIdentifier)"]
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            if #available(macOS 10.15, *) {
                try? handle.close()
            } else {
                handle.closeFile()
            }
            let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
            var counts: [String: (Int, Int)] = [:]
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
                guard parts.count == 4, let count = Int(parts[0]), let bytes = Int(parts[1]) else {
                    continue
                }
                let rest = parts[3].trimmingCharacters(in: .whitespaces)
                let className = rest.components(separatedBy: "  ").first ?? rest
                for target in classes where className == target || className.hasSuffix("." + target) || className.hasSuffix("_" + target) {
                    let current = counts[target] ?? (0, 0)
                    counts[target] = (current.0 + count, current.1 + bytes)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                self.heapInFlight = false
                let line = classes.map { "\($0) \(counts[$0]?.0 ?? 0)/\(activeUseRound(Double(counts[$0]?.1 ?? 0) / 1024))K" }.joined(separator: ", ")
                self.heapMarks.append("\(name): \(line)")
            }
        }
        do {
            try process.run()
        } catch {
            self.heapInFlight = false
        }
    }

    private var chatController: ChatController<Context>? {
        return self.navigation.controller as? ChatController<Context>
    }

    private func entertainmentButton() -> ImageButton? {
        return nil
    }

    private func entertainmentTable() -> NSScrollView? {
        let root = self.context.bindings.entertainment().view
        return self.views(of: NSScrollView.self, in: root).filter { $0.window != nil && $0.visibleRect.height > 50 }.max(by: { $0.visibleRect.height < $1.visibleRect.height })
    }

    private func runPanels() {
        self.beginPhase("panels")
        guard let button = self.entertainmentButton() else {
            self.mark("no entertainment button")
            self.runReactions()
            return
        }
        button.send(event: .Click)
        self.waitUntil(timeout: 5, { [weak self] in
            return self?.entertainmentTable() != nil
        }, completion: { [weak self] shown in
            guard let self else {
                return
            }
            guard shown else {
                self.mark("entertainment panel did not show")
                self.closePanel(button)
                self.after(1.0, { [weak self] in
                    self?.runReactions()
                })
                return
            }
            let viaPopover = button.popover != nil
            self.mark("entertainment panel shown (\(viaPopover ? "popover" : "sidebar"))")
            let steps = Int(self.configuration.double("-PerfLabPanelSteps", 8))
            self.after(1.5, { [weak self] in
                guard let self, let table = self.entertainmentTable() else {
                    return
                }
                self.scroll(table, steps: steps, pixels: -500, interval: 0.3, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    (self.context.bindings.entertainment() as! EntertainmentViewController<Context>).show(.stickers)
                    self.mark("stickers tab")
                    self.after(2.0, { [weak self] in
                        guard let self, let table = self.entertainmentTable() else {
                            return
                        }
                        self.scroll(table, steps: steps, pixels: -500, interval: 0.3, completion: { [weak self] in
                            guard let self else {
                                return
                            }
                            (self.context.bindings.entertainment() as! EntertainmentViewController<Context>).show(.emoji)
                            self.after(1.0, { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.closePanel(button)
                                self.after(2.0, { [weak self] in
                                    self?.runReactions()
                                })
                            })
                        })
                    })
                })
            })
        })
    }

    private func closePanel(_ button: ImageButton) {
        if let popover = button.popover {
            popover.hide()
        } else if self.context.bindings.entertainment().view.window != nil {
            button.send(event: .Click)
        }
    }

    private func runReactions() {
        self.beginPhase("reactions")
        guard let controller = self.chatController else {
            self.runSearch()
            return
        }
        guard let pickerSignal = controller.genericView.historyVisibleReactionPicker() else {
            self.mark("no reactable message")
            self.runSearch()
            return
        }
        self.actionDisposable.set((pickerSignal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] picker in
            guard let self else {
                return
            }
            guard let picker else {
                self.mark("no reaction picker")
                self.runSearch()
                return
            }
            let frame = self.context.window.frame
            picker.setFrameOrigin(NSMakePoint(frame.midX - picker.frame.width / 2, frame.midY - picker.frame.height / 2))
            picker.orderFront(nil)
            self.mark("reaction picker shown \(Int(picker.frame.width))x\(Int(picker.frame.height))")
            self.after(2.5, { [weak self] in
                picker.orderOut(nil)
                self?.after(2.0, { [weak self] in
                    self?.runSearch()
                })
            })
        }))
    }

    private func searchView() -> SearchView? {
        let root = self.context.bindings.mainController().view
        return self.views(of: SearchView.self, in: root).first(where: { $0.window != nil && !$0.isHidden })
    }

    private func runSearch() {
        self.beginPhase("search")
        if self.context.layout == .single {
            self.navigation.close(animated: false)
        }
        guard let search = self.searchView() else {
            self.mark("no chat list search field")
            self.runSwitch()
            return
        }
        search.change(state: .Focus, false)
        let query = Array(self.configuration.string("-PerfLabSearch", "tele"))
        func typeQuery(_ count: Int) {
            if self.finished {
                return
            }
            guard count <= query.count else {
                self.after(3.0, { [weak self] in
                    guard let self else {
                        return
                    }
                    search.setString("")
                    search.cancel(false)
                    self.after(2.0, { [weak self] in
                        self?.runSwitch()
                    })
                })
                return
            }
            search.setString(String(query.prefix(count)))
            self.after(0.4, {
                typeQuery(count + 1)
            })
        }
        typeQuery(1)
    }

    private func runSwitch() {
        self.beginPhase("switch")
        let set = Array(self.chats.prefix(Int(self.configuration.double("-PerfLabSwitchChats", 4))))
        let rounds = Int(self.configuration.double("-PerfLabSwitchRounds", 3))
        var order: [ActiveUseChat] = []
        for _ in 0 ..< rounds {
            order.append(contentsOf: set)
        }
        func step(_ index: Int) {
            guard index < order.count else {
                self.runIdle()
                return
            }
            self.open(order[index], completion: { [weak self] controller in
                guard let self else {
                    return
                }
                if let controller {
                    self.wheel(controller.genericView, delta: 600)
                }
                self.after(1.5, {
                    step(index + 1)
                })
            })
        }
        step(0)
    }

    private func runIdle() {
        self.activeEnd = self.elapsed
        self.beginPhase("idle")
        self.navigation.close(animated: false)
        AppLabs.hooks.showChatList(self.context)
        let idle = self.configuration.double("-PerfLabIdleSeconds", 30)
        self.after(idle, { [weak self] in
            guard let self else {
                return
            }
            self.beginPhase("afterIdle")
            self.dumpCategories(name: "afterIdle", completion: { [weak self] in
                self?.finish()
            })
        })
    }

    private func runTool(_ path: String, _ arguments: [String], completion: @escaping (Int32) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.main.async {
                completion(status)
            }
        }
        do {
            try process.run()
        } catch {
            completion(-1)
        }
    }

    private func dumpCategories(name: String? = nil, completion: (() -> Void)?) {
        guard !self.dumpInFlight else {
            if let completion {
                self.after(0.5, { [weak self] in
                    self?.dumpCategories(name: name, completion: completion)
                })
            }
            return
        }
        self.dumpInFlight = true
        self.lastDumpAt = self.elapsed
        self.dumpIndex += 1
        let time = self.elapsed
        let phase = self.phase
        let json = self.artifacts.appendingPathComponent("\(name ?? "dump\(self.dumpIndex)").footprint.json")
        try? FileManager.default.removeItem(at: json)
        self.runTool("/usr/bin/footprint", ["-p", "\(ProcessInfo.processInfo.processIdentifier)", "-j", json.path], completion: { [weak self] _ in
            guard let self else {
                return
            }
            self.dumpInFlight = false
            if let data = try? Data(contentsOf: json), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let processes = root["processes"] as? [[String: Any]], let process = processes.first, let categories = process["categories"] as? [String: [String: Any]] {
                var sizes: [(String, Double)] = []
                for (category, values) in categories {
                    let dirty = (values["dirty"] as? NSNumber)?.doubleValue ?? 0
                    let swapped = (values["swapped"] as? NSNumber)?.doubleValue ?? 0
                    sizes.append((category, (dirty + swapped) / 1048576.0))
                }
                let footprint = ((process["footprint"] as? NSNumber)?.doubleValue ?? 0) / 1048576.0
                let dump = ActiveUseCategoryDump(time: time, phase: phase, footprint: footprint, categories: sizes.sorted(by: { $0.1 > $1.1 }))
                self.dumps.append(dump)
                if let name {
                    self.notes["categories_\(name)"] = self.describe(dump)
                }
                if name == nil {
                    try? FileManager.default.removeItem(at: json)
                }
            }
            completion?()
        })
    }

    private func describe(_ dump: ActiveUseCategoryDump, limit: Int = 10) -> String {
        return "\(activeUseRound(dump.time)) s \(dump.phase) \(activeUseRound(dump.footprint)) MB: " + dump.categories.prefix(limit).filter { $0.1 >= 0.5 }.map { "\($0.0) \(activeUseRound($0.1))" }.joined(separator: ", ")
    }

    private func finish() {
        guard !self.finished else {
            return
        }
        self.finished = true
        self.sampler?.invalidate()
        self.watchdog?.invalidate()
        self.loadDisposable.dispose()
        self.actionDisposable.dispose()
        ChatReadOnlyLab.isEnabled = false
        if var last = self.phases.last, last.end < 0 {
            last.end = self.elapsed
            last.endFootprint = self.footprintMB()
            self.phases[self.phases.count - 1] = last
        }
        let start = self.activeStart ?? 0
        let end = self.activeEnd ?? self.elapsed
        let active = self.samples.filter { $0.time >= start && $0.time <= end }
        let values = active.map { $0.footprint }
        let p50 = activeUsePercentile(values, 0.5)
        let p90 = activeUsePercentile(values, 0.9)
        let maxValue = values.max() ?? 0
        let baseline = self.phases.first(where: { $0.name == "baseline" })?.startFootprint ?? 0
        let afterIdle = self.phases.first(where: { $0.name == "afterIdle" })?.startFootprint ?? 0
        let limit = self.configuration.double("-PerfLabTargetMB", 100)
        let under = values.isEmpty ? 0 : Double(values.filter { $0 < limit }.count) / Double(values.count)
        var metrics: [String: Double] = [
            "p50MB": p50,
            "p90MB": p90,
            "maxMB": maxValue,
            "baselineMB": baseline,
            "afterIdleMB": afterIdle,
            "activeSeconds": end - start,
            "activeSamples": Double(values.count),
            "shareUnderTarget": under,
            "targetMB": limit,
            "p50MallocMB": activeUsePercentile(active.map { $0.malloc }, 0.5),
            "p90MallocMB": activeUsePercentile(active.map { $0.malloc }, 0.9)
        ]
        let activeDumps = self.dumps.filter { $0.time >= start && $0.time <= end }
        if let nearest = activeDumps.min(by: { abs($0.footprint - p90) < abs($1.footprint - p90) }) {
            self.notes["p90Categories"] = self.describe(nearest, limit: 14)
        }
        if let peak = activeDumps.max(by: { $0.footprint < $1.footprint }) {
            self.notes["maxDumpCategories"] = self.describe(peak, limit: 14)
        }
        if !activeDumps.isEmpty {
            var sums: [String: Double] = [:]
            for dump in activeDumps {
                for (category, size) in dump.categories {
                    sums[category, default: 0] += size
                }
            }
            let averages = sums.map { ($0.key, $0.value / Double(activeDumps.count)) }.sorted(by: { $0.1 > $1.1 })
            self.notes["activeCategoryAverages"] = averages.prefix(14).filter { $0.1 >= 0.5 }.map { "\($0.0) \(activeUseRound($0.1))" }.joined(separator: ", ")
            for (category, average) in averages.prefix(8) {
                metrics["avg_" + category.replacingOccurrences(of: " ", with: "")] = average
            }
            metrics["categoryDumps"] = Double(activeDumps.count)
        }
        var phaseLines: [String] = []
        for phase in self.phases {
            metrics["phase_\(phase.name)_deltaMB"] = phase.endFootprint - phase.startFootprint
            metrics["phase_\(phase.name)_maxMB"] = phase.maxFootprint
            phaseLines.append("\(phase.name) \(activeUseRound(phase.startFootprint))->\(activeUseRound(phase.endFootprint)) (\(phase.endFootprint >= phase.startFootprint ? "+" : "")\(activeUseRound(phase.endFootprint - phase.startFootprint)), max \(activeUseRound(phase.maxFootprint)), \(activeUseRound(phase.end - phase.start)) s)")
        }
        self.notes["phases"] = phaseLines.joined(separator: "; ")
        self.notes["galleryPageMs"] = self.galleryPageTimes.joined(separator: " ")
        self.notes["galleryPreloadMs"] = self.galleryPreloadTimes.joined(separator: " ")
        self.notes["glass"] = self.glassMarks.joined(separator: "; ")
        self.report.add(scenario: "summary", run: 0, metrics: metrics, notes: self.notes)
        self.report.add(scenario: "samples", run: 0, metrics: [:], notes: Dictionary(uniqueKeysWithValues: self.samples.enumerated().map { (String(format: "%04d", $0.offset), "\(activeUseRound($0.element.time)) \($0.element.phase) \(activeUseRound($0.element.footprint))/\(activeUseRound($0.element.malloc))") }))
        self.report.add(scenario: "timeline", run: 0, metrics: [:], notes: Dictionary(uniqueKeysWithValues: self.timeline.enumerated().map { (String(format: "%03d", $0.offset), $0.element) }))
        let url = self.report.write()
        var text: [String] = []
        text.append("active-use \(self.scenario)\(self.postsEvents ? " (events)" : "") \(self.configuration.label): p50 \(activeUseRound(p50)) MB, p90 \(activeUseRound(p90)) MB, max \(activeUseRound(maxValue)) MB over \(values.count) samples (\(activeUseRound(end - start)) s active), \(Int((under * 100).rounded())) % under \(Int(limit)) MB")
        text.append("baseline \(activeUseRound(baseline)) MB, after \(Int(self.configuration.double("-PerfLabIdleSeconds", 30))) s idle \(activeUseRound(afterIdle)) MB")
        text.append("phases: " + phaseLines.joined(separator: "\n        "))
        let lookups = ImageDecodeCacheLookup.counts
        text.append("image decodes at phase start (sent/main lookups/missed/released): \(self.decodeMarks.joined(separator: ", ")); end \(ImageDecodeClient.sentCount)/\(lookups.attempts)/\(lookups.misses)/\(ImageDecodeRedraw.releasedCount)\(ImageDecodeRedraw.releasesDrawn ? "" : " (drawn decodes kept)")")
        text.append("gallery open ms: \(self.notes["galleryOpenMs"] ?? "-"); page ms: \(self.notes["galleryPageMs"] ?? ""); neighbour preload ms: \(self.notes["galleryPreloadMs"] ?? "")")
        text.append("glass at phase start: " + self.glassMarks.joined(separator: "\n        "))
        if !self.heapMarks.isEmpty {
            text.append("heap at phase start: " + self.heapMarks.joined(separator: "\n        "))
        }
        if let value = self.notes["p90Categories"] {
            text.append("at p90: \(value)")
        }
        if let value = self.notes["maxDumpCategories"] {
            text.append("at max dump: \(value)")
        }
        if let value = self.notes["activeCategoryAverages"] {
            text.append("active averages: \(value)")
        }
        if let value = self.notes["categories_afterIdle"] {
            text.append("after idle: \(value)")
        }
        if let value = self.notes["error"] {
            text.append("error: \(value)")
        }
        text.append("chats: \(self.notes["chats"] ?? "")")
        text.append("repeat with: \(self.notes["repeat"] ?? "")")
        let summary = text.joined(separator: "\n")
        if let url {
            try? summary.write(to: url.deletingPathExtension().appendingPathExtension("summary.txt"), atomically: true, encoding: .utf8)
        }
        NSLog("ActiveUseLab summary\n%@", summary)
        NSLog("PerfLab report written to %@", url?.path ?? "nil")
        self.completion()
    }
}
#endif
