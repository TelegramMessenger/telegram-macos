#if DEBUG
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import PerfLab
import ChatUI
import PeerInfoUI
import PeerMediaUI
import InlineStickerLayer
import TelegramLinks
import LockdownMode

enum SessionSoakLab {
    private static var session: SessionSoakLabSession?
    private static var didStart = false

    static func startIfRequested(context: AccountContext, outputDirectory: URL) {
        guard !self.didStart, let configuration = PerfLabConfiguration.fromLaunchArguments(defaultOutputDirectory: outputDirectory), configuration.lab == "session-soak" else {
            return
        }
        self.didStart = true
        Queue.mainQueue().after(configuration.double("-PerfLabStartDelay", 4.0), {
            let session = SessionSoakLabSession(context: context, configuration: configuration, completion: {
                SessionSoakLab.session = nil
                if configuration.quitWhenDone {
                    NSApp.terminate(nil)
                }
            })
            SessionSoakLab.session = session
            session.start()
        })
    }
}

private struct SessionSoakCandidate {
    let peerId: PeerId
    let title: String
    let kind: String
    var media: Int
}

private final class SessionSoakTracked {
    let kind: String
    let owner: String
    weak var object: AnyObject?

    init(kind: String, owner: String, object: AnyObject) {
        self.kind = kind
        self.owner = owner
        self.object = object
    }
}

private struct SessionSoakHeapRow {
    let count: Int
    let bytes: Int
}

private func sessionSoakRound(_ value: Double) -> String {
    return String(format: "%.1f", value)
}

private final class SessionSoakLabSession {
    private let context: AccountContext
    private let configuration: PerfLabConfiguration
    private let completion: () -> Void
    private let report: PerfLabReport
    private let monitor = PerfLabProcessMonitor()
    private let artifacts: URL
    private let loadDisposable = MetaDisposable()
    private var chats: [SessionSoakCandidate] = []
    private var tracked: [SessionSoakTracked] = []
    private var points: [String: [String: Double]] = [:]
    private var checks: [(name: String, passed: Bool, detail: String)] = []
    private var timeline: [String] = []
    private var sampler: SwiftSignalKit.Timer?
    private var watchdog: SwiftSignalKit.Timer?
    private var phase = "start"
    private var peakFootprint: Double = 0
    private var peakPhase = ""
    private var finished = false
    private let startedAt = CACurrentMediaTime()
    private var leakSummaries: [String: String] = [:]
    private var series: [String] = []
    private var recentFootprints: [Double] = []
    private var spikeDumpInFlight = false
    private var spikeDumps = 0
    private var spikes: [String] = []
    private var graphicsSpikeMB: Double = 0
    private var chatLimit = 0
    private var completedChats = 0
    private var lastSeriesFootprint: Double = 0

    init(context: AccountContext, configuration: PerfLabConfiguration, completion: @escaping () -> Void) {
        self.context = context
        self.configuration = configuration
        self.completion = completion
        self.report = PerfLabReport(configuration: configuration)
        let artifactsPath = configuration.string("-PerfLabArtifacts", "")
        if artifactsPath.isEmpty {
            self.artifacts = configuration.outputDirectory.appendingPathComponent("session-soak-\(configuration.label)")
        } else {
            self.artifacts = URL(fileURLWithPath: artifactsPath)
        }
    }

    private var now: Double {
        return CACurrentMediaTime()
    }

    private func mark(_ text: String) {
        let line = "\(sessionSoakRound(self.now - self.startedAt)) [\(self.phase)] \(text)"
        self.timeline.append(line)
        NSLog("SessionSoakLab %@", line)
    }

    private func after(_ seconds: Double, _ f: @escaping () -> Void) {
        Queue.mainQueue().after(seconds, { [weak self] in
            guard let self, !self.finished else {
                return
            }
            f()
        })
    }

    private func waitUntil(timeout: Double, _ predicate: @escaping () -> Bool, completion: @escaping (Double?) -> Void) {
        let start = self.now
        func poll() {
            if self.finished {
                return
            }
            if predicate() {
                completion(self.now - start)
            } else if self.now - start > timeout {
                completion(nil)
            } else {
                Queue.mainQueue().after(0.05, poll)
            }
        }
        poll()
    }

    private func check(_ name: String, _ passed: Bool, _ detail: String) {
        self.checks.append((name, passed, detail))
        self.mark("\(passed ? "PASS" : "FAIL") \(name): \(detail)")
    }

    private var navigation: NavigationViewController {
        return self.context.bindings.rootNavigation()
    }

    func start() {
        try? FileManager.default.createDirectory(at: self.artifacts, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: self.configuration.outputDirectory, withIntermediateDirectories: true)
        ChatReadOnlyLab.isEnabled = true
        let timeout = self.configuration.double("-PerfLabTimeout", 1500)
        self.watchdog = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
            guard let self, !self.finished else {
                return
            }
            self.check("finishedInTime", false, "lab did not finish within \(Int(timeout)) s")
            self.finish()
        }, queue: Queue.mainQueue())
        self.watchdog?.start()
        self.sampler = SwiftSignalKit.Timer(timeout: 0.25, repeat: true, completion: { [weak self] in
            guard let self else {
                return
            }
            let value = Double(self.monitor.snapshot().footprint) / 1048576.0
            if value > self.peakFootprint {
                self.peakFootprint = value
                self.peakPhase = self.phase
            }
            self.recentFootprints.append(value)
            if self.recentFootprints.count > 8 {
                self.recentFootprints.removeFirst()
            }
            if let floor = self.recentFootprints.min(), value - floor >= 40, !self.spikeDumpInFlight, self.spikeDumps < Int(self.configuration.double("-PerfLabSpikeDumps", 8)) {
                self.dumpSpike(value: value, floor: floor)
                self.recentFootprints = [value]
            }
            if abs(value - self.lastSeriesFootprint) >= 4 {
                self.lastSeriesFootprint = value
                self.series.append("\(sessionSoakRound(self.now - self.startedAt)) \(self.phase) \(sessionSoakRound(value))/\(sessionSoakRound(self.mallocInUse()))")
            }
        }, queue: Queue.mainQueue())
        self.sampler?.start()
        self.mark("start, account \(self.context.peerId.toInt64()), screen P3 \(self.context.window.screen?.canRepresent(.p3) == true), artifacts \(self.artifacts.path)")
        self.context.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.context.bindings.mainViewController.showChatList()
        self.navigation.close(animated: false)
        self.loadDisposable.set((self.candidates() |> deliverOnMainQueue).start(next: { [weak self] candidates in
            guard let self else {
                return
            }
            let limit = Int(self.configuration.double("-PerfLabChats", 10))
            self.chatLimit = limit
            self.chats = Array(candidates.dropFirst(Int(self.configuration.double("-PerfLabSkipChats", 0))).prefix(limit + 5))
            self.mark("\(candidates.count) eligible chats, first \(self.chats.count): " + self.chats.map { "\($0.title) (\($0.kind), \($0.media) media)" }.joined(separator: ", "))
            self.report.add(scenario: "selection", run: 0, metrics: ["eligible": Double(candidates.count), "limit": Double(limit)], notes: Dictionary(uniqueKeysWithValues: self.chats.enumerated().map { ("chat\($0.offset)", "\($0.element.title) | \($0.element.kind) | \($0.element.media) media | \($0.element.peerId.toInt64())") }))
            guard !self.chats.isEmpty || limit == 0 else {
                self.check("chatsFound", false, "no chat without unread state")
                self.finish()
                return
            }
            self.phase = "settle"
            self.after(self.configuration.double("-PerfLabSettleSeconds", 12), { [weak self] in
                self?.runBaseline()
            })
        }))
    }

    private func candidates() -> Signal<[SessionSoakCandidate], NoError> {
        let context = self.context
        let accountPeerId = context.peerId
        let contentSettings = context.contentSettings
        let list: Signal<[SessionSoakCandidate], NoError> = context.engine.messages.chatList(group: .root, count: 300)
        |> take(1)
        |> map { chatList -> [SessionSoakCandidate] in
            var result: [SessionSoakCandidate] = []
            for item in chatList.items.reversed() {
                guard case let .chatList(peerId) = item.id, let peer = item.renderedPeer.peer, peerId != accountPeerId else {
                    continue
                }
                if let counters = item.readCounters, counters.isUnread || counters.count != 0 || counters.markedUnread {
                    continue
                }
                if item.hasUnseenMentions || item.hasUnseenReactions || item.hasUnseenPollVotes || item.hasFailed {
                    continue
                }
                if (item.storyStats?.unseenCount ?? 0) > 0 || item.draft != nil || item.forumTopicData != nil || item.displayAsTopicList || item.mediaDraftContentType != nil {
                    continue
                }
                let rawPeer = peer._asPeer()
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
                result.append(SessionSoakCandidate(peerId: peerId, title: rawPeer.displayTitle, kind: kind, media: 0))
            }
            return result
        }
        let postbox = context.account.postbox
        return list
        |> mapToSignal { candidates -> Signal<[SessionSoakCandidate], NoError> in
            return postbox.transaction { transaction -> [SessionSoakCandidate] in
                let withMedia = candidates.enumerated().map { offset, candidate -> SessionSoakCandidate in
                    var candidate = candidate
                    if offset < 120 {
                        candidate.media = transaction.getMessageIndicesWithTag(peerId: candidate.peerId, threadId: nil, namespace: Namespaces.Message.Cloud, tag: .photoOrVideo).count
                    }
                    return candidate
                }
                let rank: (SessionSoakCandidate) -> Int = { candidate in
                    switch candidate.kind {
                    case "supergroup", "group":
                        return candidate.media >= 10 ? 0 : 3
                    case "channel":
                        return candidate.media >= 10 ? 1 : 4
                    default:
                        return candidate.media >= 10 ? 2 : 5
                    }
                }
                return withMedia.enumerated().sorted(by: { lhs, rhs in
                    let l = rank(lhs.element)
                    let r = rank(rhs.element)
                    if l != r {
                        return l < r
                    }
                    return lhs.offset < rhs.offset
                }).map { $0.element }
            }
        }
    }

    private func runBaseline() {
        self.phase = "baseline"
        self.sample("baseline", completion: { [weak self] in
            self?.memgraph("baseline", completion: { [weak self] in
                guard let self else {
                    return
                }
                self.peakFootprint = 0
                self.after(3.0, { [weak self] in
                    self?.runChat(index: 0)
                })
            })
        })
    }

    private func track(_ object: AnyObject?, kind: String, owner: String) {
        guard let object else {
            return
        }
        if self.tracked.contains(where: { $0.object === object }) {
            return
        }
        self.tracked.append(SessionSoakTracked(kind: kind, owner: owner, object: object))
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

    private func trackTree(_ root: NSView, owner: String) {
        for table in self.views(of: TableView.self, in: root) {
            self.track(table, kind: "TableView", owner: owner)
        }
        for tabs in self.views(of: GlassTabsView.self, in: root) {
            self.track(tabs, kind: "GlassTabsView", owner: owner)
        }
        for view in self.views(of: NSView.self, in: root) {
            let name = String(describing: type(of: view))
            if name.hasPrefix("PeerInfoView") || name.hasPrefix("PeerMediaContainerView") || name.hasPrefix("ChatControllerView") || name.hasPrefix("PeerMediaControllerView") {
                self.track(view, kind: name.components(separatedBy: "<").first ?? name, owner: owner)
            }
        }
    }

    private func runChat(index: Int) {
        guard index < self.chats.count, self.completedChats < self.chatLimit else {
            self.check("chatsOpened", self.completedChats == self.chatLimit, "\(self.completedChats) of \(self.chatLimit) chats opened")
            self.runGifts()
            return
        }
        let chat = self.chats[index]
        let owner = "chat\(index)"
        self.phase = "\(owner)-open"
        self.mark("open \(chat.title) (\(chat.kind), \(chat.media) media)")
        let navigation = self.navigation
        let openedAt = self.now
        let animated = self.context.layout == .single
        if LockdownMode.requiresChatAuthorization(scope: .baseline) {
            navigation.push(ChatController(context: self.context, chatLocation: .peer(chat.peerId)), animated)
        } else {
            navigateToChat(navigation: navigation, context: self.context, chatLocation: .peer(chat.peerId), animated: animated, navigationStyle: animated ? .push : ViewControllerStyle.none)
        }
        self.waitUntil(timeout: 20, {
            guard let controller = navigation.controller as? ChatController, controller.chatLocation.peerId == chat.peerId else {
                return false
            }
            return controller.view.window != nil && controller.genericView.tableView.count > 2
        }, completion: { [weak self] elapsed in
            guard let self else {
                return
            }
            guard let controller = navigation.controller as? ChatController, controller.chatLocation.peerId == chat.peerId else {
                self.mark("chat did not open, top is \(type(of: navigation.controller)), modals \(hasModals(self.context.window))")
                self.report.add(scenario: owner, run: 0, metrics: [:], notes: ["error": "chat did not open", "title": chat.title])
                self.closeToChatList(completion: { [weak self] in
                    self?.runChat(index: index + 1)
                })
                return
            }
            if elapsed == nil {
                self.mark("history rows: \(controller.genericView.tableView.count) after 20 s")
            }
            self.track(controller, kind: "ChatController", owner: owner)
            self.track(controller.chatInteraction, kind: "ChatInteraction", owner: owner)
            self.trackTree(controller.view, owner: owner)
            let openSeconds = self.now - openedAt
            self.after(1.5, { [weak self] in
                self?.scrollHistory(controller: controller, owner: owner, completion: { [weak self] seen, steps in
                    guard let self else {
                        return
                    }
                    self.trackTree(controller.view, owner: owner)
                    controller.chatInteraction.scrollToLatest(false)
                    self.after(2.0, { [weak self] in
                        self?.openProfile(controller: controller, chat: chat, owner: owner, completion: { [weak self] profileMetrics, profileNotes in
                            guard let self else {
                                return
                            }
                            var metrics = profileMetrics
                            metrics["openSeconds"] = openSeconds
                            metrics["messagesSeen"] = Double(seen)
                            metrics["scrollSteps"] = Double(steps)
                            var notes = profileNotes
                            notes["title"] = chat.title
                            notes["kind"] = chat.kind
                            notes["media"] = "\(chat.media)"
                            self.closeToChatList(completion: { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.phase = "\(owner)-closed"
                                self.after(1.0, { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    let snapshot = self.monitor.snapshot()
                                    metrics["footprintClosedMB"] = Double(snapshot.footprint) / 1048576.0
                                    metrics["mallocClosedMB"] = self.mallocInUse()
                                    self.report.add(scenario: owner, run: 0, metrics: metrics, notes: notes)
                                    self.completedChats += 1
                                    self.mark("closed, footprint \(sessionSoakRound(metrics["footprintClosedMB"] ?? 0)) MB, malloc \(sessionSoakRound(metrics["mallocClosedMB"] ?? 0)) MB")
                                    self.runChat(index: index + 1)
                                })
                            })
                        })
                    })
                })
            })
        })
    }

    private func visibleMessageIds(_ table: TableView) -> [MessageId] {
        let range = table.visibleRows()
        guard range.location != NSNotFound, range.length > 0 else {
            return []
        }
        var result: [MessageId] = []
        for row in range.location ..< min(table.count, range.location + range.length) {
            if let item = table.item(at: row) as? ChatRowItem {
                result.append(contentsOf: item.messages.map { $0.id })
            }
        }
        return result
    }

    private func scrollHistory(controller: ChatController, owner: String, completion: @escaping (Int, Int) -> Void) {
        self.phase = "\(owner)-history"
        let table = controller.genericView.tableView
        let target = Int(self.configuration.double("-PerfLabScrollMessages", 150))
        let maxSteps = Int(self.configuration.double("-PerfLabScrollMaxSteps", 70))
        let stepPixels = self.configuration.double("-PerfLabScrollStep", 700)
        var seen = Set<MessageId>()
        var steps = 0
        var stalled = 0
        var sign: Double = 1
        var flipped = false
        var lowest = self.visibleMessageIds(table).map { $0.id }.min()
        func tick() {
            if self.finished {
                return
            }
            for id in self.visibleMessageIds(table) {
                seen.insert(id)
            }
            if seen.count >= target || steps >= maxSteps || stalled >= 10 {
                self.mark("history: \(seen.count) messages in \(steps) steps")
                completion(seen.count, steps)
                return
            }
            if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(stepPixels * sign), wheel2: 0, wheel3: 0), let nsEvent = NSEvent(cgEvent: event) {
                table.scrollWheel(with: nsEvent)
            }
            steps += 1
            Queue.mainQueue().after(0.35, {
                let current = self.visibleMessageIds(table).map { $0.id }.min()
                if let current, current < (lowest ?? Int32.max) {
                    lowest = current
                    stalled = 0
                } else {
                    stalled += 1
                    if !flipped, steps == 2, stalled == 2 {
                        flipped = true
                        sign = -sign
                    }
                }
                tick()
            })
        }
        tick()
    }

    private func postWheel(_ delta: Double, over view: NSView) {
        guard let window = view.window, let content = window.contentView else {
            return
        }
        let point = view.convert(NSMakePoint(view.bounds.midX, view.bounds.midY), to: nil)
        let local = content.superview?.convert(point, from: nil) ?? point
        let target: NSResponder = content.hitTest(local) ?? view
        if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0), let nsEvent = NSEvent(cgEvent: event) {
            target.scrollWheel(with: nsEvent)
        }
    }

    private func outerTable(in root: NSView) -> TableView? {
        return self.views(of: TableView.self, in: root).first
    }

    private func scrollProfile(controller: ViewController, owner: String, tab: PeerMediaCollectionMode, completion: @escaping ([String: Double], [String: String]) -> Void) {
        var metrics: [String: Double] = [:]
        var notes: [String: String] = [:]
        guard let outer = self.outerTable(in: controller.view) else {
            notes["profileError"] = "no table"
            completion(metrics, notes)
            return
        }
        var sign: Double = -1
        var steps = 0
        let maxOffset: () -> CGFloat = {
            return max(0, outer.documentSize.height - outer.frame.height)
        }
        func enter() {
            if self.finished {
                return
            }
            if outer.contentView.bounds.minY >= maxOffset() - 1 || steps >= 14 {
                metrics["profileEnterSteps"] = Double(steps)
                self.selectTab(controller: controller, tab: tab, notes: &notes)
                self.after(1.5, {
                    self.trackTree(controller.view, owner: owner)
                    scrollGrid(remaining: Int(self.configuration.double("-PerfLabGridSteps", 10)))
                })
                return
            }
            let before = outer.contentView.bounds.minY
            self.postWheel(600 * sign, over: outer)
            steps += 1
            Queue.mainQueue().after(0.3, {
                if steps == 1, outer.contentView.bounds.minY < before {
                    sign = -sign
                }
                enter()
            })
        }
        func scrollGrid(remaining: Int) {
            if self.finished {
                return
            }
            guard remaining > 0 else {
                self.trackTree(controller.view, owner: owner)
                for table in PeerMediaGridDebug.tables.allObjects where table.window != nil {
                    self.track(table, kind: "PeerMediaGridTable", owner: owner)
                }
                metrics["profileTables"] = Double(self.views(of: TableView.self, in: controller.view).count)
                completion(metrics, notes)
                return
            }
            self.postWheel(500 * sign, over: outer)
            Queue.mainQueue().after(0.3, {
                scrollGrid(remaining: remaining - 1)
            })
        }
        enter()
    }

    private func selectTab(controller: ViewController, tab: PeerMediaCollectionMode, notes: inout [String: String]) {
        let id = Int64(tab.rawValue)
        let tabs = self.views(of: GlassTabsView.self, in: controller.view)
        if let tabsView = tabs.first(where: { $0.contains(id) }) {
            tabsView.didSelect?(id)
            notes["tab"] = "\(tab)"
        } else {
            notes["tab"] = tabs.isEmpty ? "no tabs" : "no \(tab) tab"
        }
        self.mark("profile tab: \(notes["tab"] ?? "")")
    }

    private func openProfile(controller: ChatController, chat: SessionSoakCandidate, owner: String, completion: @escaping ([String: Double], [String: String]) -> Void) {
        self.phase = "\(owner)-profile"
        let navigation = self.navigation
        controller.chatInteraction.openInfo(chat.peerId, false, nil, nil)
        self.waitUntil(timeout: 8, {
            return (navigation.controller as? PeerInfoController)?.view.window != nil
        }, completion: { [weak self] elapsed in
            guard let self else {
                return
            }
            guard elapsed != nil, let info = navigation.controller as? PeerInfoController else {
                self.mark("profile did not open")
                completion([:], ["profileError": "did not open"])
                return
            }
            self.track(info, kind: "PeerInfoController", owner: owner)
            self.after(1.5, { [weak self] in
                guard let self else {
                    return
                }
                self.snapshot(name: "\(owner)-profile")
                self.trackTree(info.view, owner: owner)
                self.scrollProfile(controller: info, owner: owner, tab: .photoOrVideo, completion: { [weak self] metrics, notes in
                    guard let self else {
                        return
                    }
                    self.phase = "\(owner)-deep"
                    self.sample("\(owner)Deep", completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        let leave = { [weak self] in
                            guard let self else {
                                return
                            }
                            navigation.back()
                            self.waitUntil(timeout: 5, {
                                return navigation.controller === controller
                            }, completion: { [weak self] _ in
                                self?.after(1.0, {
                                    completion(metrics, notes)
                                })
                            })
                        }
                        if self.configuration.string("-PerfLabDeepMemgraph", "").split(separator: ",").contains(Substring(owner)) {
                            self.memgraph("\(owner)Deep", completion: leave)
                        } else {
                            leave()
                        }
                    })
                })
            })
        })
    }

    private func closeToChatList(completion: @escaping () -> Void) {
        let navigation = self.navigation
        if navigation.stackCount > 1 {
            navigation.back()
            self.after(0.8, { [weak self] in
                self?.closeToChatList(completion: completion)
            })
        } else {
            completion()
        }
    }

    private func runGifts() {
        guard self.configuration.double("-PerfLabGifts", 1) != 0 else {
            self.runReturn()
            return
        }
        let owner = "gifts"
        self.phase = "gifts-open"
        let navigation = self.navigation
        PeerInfoController.push(navigation: navigation, context: self.context, peerId: self.context.peerId, animated: self.context.layout == .single, mediaMode: .gifts)
        self.waitUntil(timeout: 8, {
            return (navigation.controller as? PeerInfoController)?.view.window != nil
        }, completion: { [weak self] elapsed in
            guard let self else {
                return
            }
            guard elapsed != nil, let info = navigation.controller as? PeerInfoController else {
                self.mark("own profile did not open")
                self.report.add(scenario: owner, run: 0, metrics: [:], notes: ["error": "own profile did not open"])
                self.closeToChatList(completion: { [weak self] in
                    self?.runReturn()
                })
                return
            }
            self.track(info, kind: "PeerInfoController", owner: owner)
            self.after(2.5, { [weak self] in
                guard let self else {
                    return
                }
                self.trackTree(info.view, owner: owner)
                self.scrollProfile(controller: info, owner: owner, tab: .gifts, completion: { [weak self] metrics, notes in
                    guard let self else {
                        return
                    }
                    self.phase = "gifts-deep"
                    self.sample("giftsDeep", completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.report.add(scenario: owner, run: 0, metrics: metrics, notes: notes)
                        self.closeToChatList(completion: { [weak self] in
                            self?.runReturn()
                        })
                    })
                })
            })
        })
    }

    private func runReturn() {
        self.phase = "afterReturn"
        self.after(2.0, { [weak self] in
            guard let self else {
                return
            }
            let alive = self.aliveTracked()
            self.mark("after return: \(alive.count) of \(self.tracked.count) tracked objects alive")
            self.sample("afterReturn", completion: { [weak self] in
                guard let self else {
                    return
                }
                let idle = self.configuration.double("-PerfLabIdleSeconds", 60)
                self.phase = "idle"
                self.mark("idle \(Int(idle)) s")
                self.after(idle, { [weak self] in
                    guard let self else {
                        return
                    }
                    self.phase = "afterIdle"
                    self.sample("afterIdle", completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.memgraph("afterIdle", completion: { [weak self] in
                            self?.probePostboxCaches(completion: { [weak self] in
                                self?.analyse()
                            })
                        })
                    })
                })
            })
        })
    }

    private func probePostboxCaches(completion: @escaping () -> Void) {
        let postbox = self.context.account.postbox
        let before = self.mallocInUse()
        postbox.clearCaches()
        _ = (postbox.transaction { _ in } |> deliverOnMainQueue).start(completed: { [weak self] in
            guard let self else {
                return
            }
            let after = self.mallocInUse()
            self.mark("postbox memory caches: malloc \(sessionSoakRound(before)) -> \(sessionSoakRound(after)) MB")
            postbox.releaseMemory()
            _ = (postbox.transaction { _ in } |> deliverOnMainQueue).start(completed: { [weak self] in
                guard let self else {
                    return
                }
                let released = self.mallocInUse()
                self.mark("database page cache: malloc \(sessionSoakRound(after)) -> \(sessionSoakRound(released)) MB")
                self.report.add(scenario: "postboxCaches", run: 0, metrics: ["mallocBeforeMB": before, "mallocAfterMB": after, "freedMB": before - after, "pageCacheFreedMB": after - released], notes: [:])
                completion()
            })
        })
    }

    private func aliveTracked() -> [SessionSoakTracked] {
        return self.tracked.filter { $0.object != nil }
    }

    private func mallocInUse() -> Double {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Double(stats.size_in_use) / 1048576.0
    }

    private func ledgerPeak() -> Double {
        var vmInfo = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &vmInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(vmInfo.ledger_phys_footprint_peak) / 1048576.0 : 0
    }

    private func runTool(_ path: String, _ arguments: [String], output: URL, completion: @escaping (Int32) -> Void) {
        FileManager.default.createFile(atPath: output.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: output) else {
            completion(-1)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = handle
        process.terminationHandler = { process in
            try? handle.close()
            let status = process.terminationStatus
            DispatchQueue.main.async {
                completion(status)
            }
        }
        do {
            try process.run()
        } catch {
            try? handle.close()
            completion(-1)
        }
    }

    private static let categoryMetrics: [(String, String)] = [
        ("CoreAnimation", "coreAnimationMB"),
        ("IOSurface", "ioSurfaceMB"),
        ("CG Image", "cgImageMB"),
        ("IOAccelerator", "ioAcceleratorMB"),
        ("IOAccelerator (graphics)", "ioAcceleratorGraphicsMB"),
        ("Malloc Small", "mallocSmallMB"),
        ("Malloc Tiny", "mallocTinyMB"),
        ("Malloc Medium", "mallocMediumMB"),
        ("Malloc Large", "mallocLargeMB"),
        ("CG Raster Data", "cgRasterDataMB"),
        ("Image IO", "imageIOMB"),
        ("SQLite page cache", "sqliteMB")
    ]

    private func sample(_ name: String, dumpCategories: Bool = true, completion: @escaping () -> Void) {
        let snapshot = self.monitor.snapshot()
        var metrics: [String: Double] = [
            "footprintMB": Double(snapshot.footprint) / 1048576.0,
            "mallocInUseMB": self.mallocInUse(),
            "ledgerPeakMB": self.ledgerPeak(),
            "samplerPeakMB": self.peakFootprint,
            "trackedAlive": Double(self.aliveTracked().count),
            "tracked": Double(self.tracked.count)
        ]
        guard dumpCategories else {
            self.points[name] = metrics
            self.report.add(scenario: "point-\(name)", run: 0, metrics: metrics)
            self.mark("point \(name): footprint \(sessionSoakRound(metrics["footprintMB"] ?? 0)) MB, malloc \(sessionSoakRound(metrics["mallocInUseMB"] ?? 0)) MB")
            completion()
            return
        }
        let json = self.artifacts.appendingPathComponent("\(name).footprint.json")
        try? FileManager.default.removeItem(at: json)
        self.runTool("/usr/bin/footprint", ["-p", "\(ProcessInfo.processInfo.processIdentifier)", "-j", json.path], output: self.artifacts.appendingPathComponent("\(name).footprint.txt"), completion: { [weak self] _ in
            guard let self else {
                return
            }
            var notes: [String: String] = [:]
            if let data = try? Data(contentsOf: json), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let processes = root["processes"] as? [[String: Any]], let process = processes.first, let categories = process["categories"] as? [String: [String: Any]] {
                var sizes: [(String, Double)] = []
                for (category, values) in categories {
                    let dirty = (values["dirty"] as? NSNumber)?.doubleValue ?? 0
                    let swapped = (values["swapped"] as? NSNumber)?.doubleValue ?? 0
                    sizes.append((category, (dirty + swapped) / 1048576.0))
                }
                for (category, key) in SessionSoakLabSession.categoryMetrics {
                    metrics[key] = sizes.first(where: { $0.0 == category })?.1 ?? 0
                }
                metrics["toolFootprintMB"] = ((process["footprint"] as? NSNumber)?.doubleValue ?? 0) / 1048576.0
                notes["categories"] = sizes.filter { $0.1 >= 0.5 }.sorted(by: { $0.1 > $1.1 }).map { "\($0.0) \(sessionSoakRound($0.1))" }.joined(separator: ", ")
            }
            self.points[name] = metrics
            self.report.add(scenario: "point-\(name)", run: 0, metrics: metrics, notes: notes)
            self.mark("point \(name): footprint \(sessionSoakRound(metrics["footprintMB"] ?? 0)) MB, malloc \(sessionSoakRound(metrics["mallocInUseMB"] ?? 0)) MB, CA \(sessionSoakRound(metrics["coreAnimationMB"] ?? 0)), IOSurface \(sessionSoakRound(metrics["ioSurfaceMB"] ?? 0)), CG Image \(sessionSoakRound(metrics["cgImageMB"] ?? 0)), IOAccel gfx \(sessionSoakRound(metrics["ioAcceleratorGraphicsMB"] ?? 0))")
            completion()
        })
    }

    private func dumpSpike(value: Double, floor: Double) {
        self.spikeDumpInFlight = true
        self.spikeDumps += 1
        let name = "spike\(self.spikeDumps)-\(self.phase)"
        let json = self.artifacts.appendingPathComponent("\(name).footprint.json")
        let phase = self.phase
        let started = self.now - self.startedAt
        self.runTool("/usr/bin/footprint", ["-p", "\(ProcessInfo.processInfo.processIdentifier)", "-j", json.path], output: self.artifacts.appendingPathComponent("\(name).footprint.txt"), completion: { [weak self] _ in
            guard let self else {
                return
            }
            self.spikeDumpInFlight = false
            var text = ""
            var graphics: Double = 0
            if let data = try? Data(contentsOf: json), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let processes = root["processes"] as? [[String: Any]], let process = processes.first, let categories = process["categories"] as? [String: [String: Any]] {
                var sizes: [(String, Double)] = []
                for (category, values) in categories {
                    let dirty = (values["dirty"] as? NSNumber)?.doubleValue ?? 0
                    let swapped = (values["swapped"] as? NSNumber)?.doubleValue ?? 0
                    sizes.append((category, (dirty + swapped) / 1048576.0))
                }
                text = sizes.filter { $0.1 >= 1 }.sorted(by: { $0.1 > $1.1 }).map { "\($0.0) \(sessionSoakRound($0.1))" }.joined(separator: ", ")
                graphics = sizes.filter { $0.0.hasPrefix("Owned physical footprint") && $0.0.contains("graphics") }.reduce(0, { $0 + $1.1 })
            }
            self.spikes.append("\(sessionSoakRound(started)) \(phase) \(sessionSoakRound(value)) MB (floor \(sessionSoakRound(floor))): \(text)")
            self.graphicsSpikeMB = max(self.graphicsSpikeMB, graphics)
            self.mark("spike \(sessionSoakRound(value)) MB over \(sessionSoakRound(floor)) MB: \(text)")
        })
    }

    private func snapshot(name: String) {
        guard self.configuration.double("-PerfLabSnapshots", 0) != 0 else {
            return
        }
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
            return
        }
        let createImage = unsafeBitCast(symbol, to: CreateImage.self)
        guard let image = createImage(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(self.context.window.windowNumber), CGWindowImageOption.boundsIgnoreFraming.rawValue | CGWindowImageOption.bestResolution.rawValue)?.takeRetainedValue() else {
            return
        }
        let rep = NSBitmapImageRep(cgImage: image)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: self.artifacts.appendingPathComponent("\(name).png"))
        }
    }

    private func memgraphURL(_ name: String) -> URL {
        return self.artifacts.appendingPathComponent("\(name).memgraph")
    }

    private func memgraph(_ name: String, completion: @escaping () -> Void) {
        guard self.configuration.double("-PerfLabMemgraph", 1) != 0 else {
            completion()
            return
        }
        let url = self.memgraphURL(name)
        try? FileManager.default.removeItem(at: url)
        let output = self.artifacts.appendingPathComponent("\(name).leaks.txt")
        let started = self.now
        self.mark("memgraph \(name)")
        self.runTool("/usr/bin/leaks", ["\(ProcessInfo.processInfo.processIdentifier)", "--outputGraph=\(url.path)"], output: output, completion: { [weak self] status in
            guard let self else {
                return
            }
            let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
            let summary = text.components(separatedBy: "\n").first(where: { $0.contains("leaks for") }) ?? "status \(status)"
            self.leakSummaries[name] = summary.trimmingCharacters(in: .whitespaces)
            self.mark("memgraph \(name) done in \(sessionSoakRound(self.now - started)) s: \(summary)")
            completion()
        })
    }

    private func parseHeap(_ text: String) -> [String: SessionSoakHeapRow] {
        var result: [String: SessionSoakHeapRow] = [:]
        let regex = try? NSRegularExpression(pattern: "^\\s*(\\d+)\\s+(\\d+)\\s+[\\d.]+\\s+(.+)$")
        for line in text.components(separatedBy: "\n") {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = regex?.firstMatch(in: line, range: range), match.numberOfRanges == 4, let countRange = Range(match.range(at: 1), in: line), let bytesRange = Range(match.range(at: 2), in: line), let restRange = Range(match.range(at: 3), in: line) else {
                continue
            }
            let rest = String(line[restRange])
            let name = rest.components(separatedBy: "  ").first?.trimmingCharacters(in: .whitespaces) ?? rest
            let count = Int(line[countRange]) ?? 0
            let bytes = Int(line[bytesRange]) ?? 0
            let previous = result[name]
            result[name] = SessionSoakHeapRow(count: count + (previous?.count ?? 0), bytes: bytes + (previous?.bytes ?? 0))
        }
        return result
    }

    private static let screenClasses: [String] = ["ChatController<", "ChatControllerView", "ChatInteraction", "PeerInfoController<", "PeerInfoView<", "PeerMediaController<", "PeerMediaContainerView", "PeerMediaGiftsController", "PeerMediaPhotosController", "GlassTabsView", "TableView", "ChatHistoryEntryId", "ChatRowItem", "ChatMessageItem", "ChatMediaItem"]

    private func analyse() {
        self.phase = "analyse"
        let baseline = self.memgraphURL("baseline")
        let after = self.memgraphURL("afterIdle")
        guard FileManager.default.fileExists(atPath: baseline.path), FileManager.default.fileExists(atPath: after.path) else {
            self.evaluate(heapBefore: [:], heapAfter: [:])
            return
        }
        let baselineHeap = self.artifacts.appendingPathComponent("baseline.heap.txt")
        let afterHeap = self.artifacts.appendingPathComponent("afterIdle.heap.txt")
        let diffHeap = self.artifacts.appendingPathComponent("afterIdle.heap-diff.txt")
        self.runTool("/usr/bin/heap", ["-q", baseline.path], output: baselineHeap, completion: { [weak self] _ in
            self?.runTool("/usr/bin/heap", ["-q", after.path], output: afterHeap, completion: { [weak self] _ in
                self?.runTool("/usr/bin/heap", ["-q", "-s", "--diffFrom=\(baseline.path)", after.path], output: diffHeap, completion: { [weak self] _ in
                    guard let self else {
                        return
                    }
                    let before = self.parseHeap((try? String(contentsOf: baselineHeap, encoding: .utf8)) ?? "")
                    let afterRows = self.parseHeap((try? String(contentsOf: afterHeap, encoding: .utf8)) ?? "")
                    let diffRows = self.parseHeap((try? String(contentsOf: diffHeap, encoding: .utf8)) ?? "")
                    var notes: [String: String] = [:]
                    let newObjects = diffRows.sorted(by: { $0.value.bytes > $1.value.bytes }).prefix(40)
                    notes["newSinceBaselineByBytes"] = newObjects.map { "\($0.key) \($0.value.count)/\($0.value.bytes / 1024)K" }.joined(separator: "; ")
                    notes["newSinceBaselineByCount"] = diffRows.sorted(by: { $0.value.count > $1.value.count }).prefix(40).map { "\($0.key) \($0.value.count)" }.joined(separator: "; ")
                    var growth: [(String, Int, Int)] = []
                    for (name, row) in afterRows {
                        let previous = before[name] ?? SessionSoakHeapRow(count: 0, bytes: 0)
                        growth.append((name, row.count - previous.count, row.bytes - previous.bytes))
                    }
                    notes["growthByBytes"] = growth.sorted(by: { $0.2 > $1.2 }).prefix(40).map { "\($0.0) \($0.1 >= 0 ? "+" : "")\($0.1)/\($0.2 / 1024)K" }.joined(separator: "; ")
                    var metrics: [String: Double] = [
                        "newObjects": Double(diffRows.values.reduce(0, { $0 + $1.count })),
                        "newBytesMB": Double(diffRows.values.reduce(0, { $0 + $1.bytes })) / 1048576.0,
                        "heapBaselineMB": Double(before.values.reduce(0, { $0 + $1.bytes })) / 1048576.0,
                        "heapAfterIdleMB": Double(afterRows.values.reduce(0, { $0 + $1.bytes })) / 1048576.0
                    ]
                    var screenNotes: [String] = []
                    for pattern in SessionSoakLabSession.screenClasses {
                        let b = before.filter { $0.key.contains(pattern) }.values.reduce(0, { $0 + $1.count })
                        let a = afterRows.filter { $0.key.contains(pattern) }.values.reduce(0, { $0 + $1.count })
                        let key = pattern.replacingOccurrences(of: "<", with: "")
                        metrics["count_\(key)_baseline"] = Double(b)
                        metrics["count_\(key)_afterIdle"] = Double(a)
                        screenNotes.append("\(pattern) \(b)->\(a)")
                    }
                    notes["screenClasses"] = screenNotes.joined(separator: "; ")
                    for (name, summary) in self.leakSummaries {
                        notes["leaks_\(name)"] = summary
                    }
                    self.report.add(scenario: "heap", run: 0, metrics: metrics, notes: notes)
                    self.evaluate(heapBefore: before, heapAfter: afterRows)
                })
            })
        })
    }

    private func evaluate(heapBefore: [String: SessionSoakHeapRow], heapAfter: [String: SessionSoakHeapRow]) {
        let alive = self.aliveTracked()
        var byKind: [String: Int] = [:]
        for item in alive {
            byKind[item.kind, default: 0] += 1
        }
        var aliveMetrics: [String: Double] = ["alive": Double(alive.count), "tracked": Double(self.tracked.count)]
        for (kind, count) in byKind {
            aliveMetrics["alive_\(kind)"] = Double(count)
        }
        var aliveNotes: [String: String] = [:]
        if !alive.isEmpty {
            aliveNotes["alive"] = alive.map { "\($0.owner):\($0.kind)" }.joined(separator: ", ")
        }
        self.report.add(scenario: "retained", run: 0, metrics: aliveMetrics, notes: aliveNotes)
        let screens = alive.filter { $0.kind == "ChatController" || $0.kind == "PeerInfoController" || $0.kind == "ChatInteraction" }
        self.check("retainedControllers", screens.isEmpty, screens.isEmpty ? "no ChatController, ChatInteraction or PeerInfoController of a closed screen is alive" : screens.map { "\($0.owner):\($0.kind)" }.joined(separator: ", "))
        self.check("retainedViews", alive.isEmpty, "\(alive.count) of \(self.tracked.count) tracked controllers, views and tables alive after \(Int(self.configuration.double("-PerfLabIdleSeconds", 60))) s idle")
        if !heapBefore.isEmpty, !heapAfter.isEmpty {
            var grown: [String] = []
            for pattern in ["ChatController<", "PeerInfoController<", "PeerMediaController<", "ChatInteraction", "PeerInfoView<", "ChatControllerView"] {
                let b = heapBefore.filter { $0.key.contains(pattern) }.values.reduce(0, { $0 + $1.count })
                let a = heapAfter.filter { $0.key.contains(pattern) }.values.reduce(0, { $0 + $1.count })
                if a > b {
                    grown.append("\(pattern) \(b)->\(a)")
                }
            }
            self.check("heapScreenInstances", grown.isEmpty, grown.isEmpty ? "screen class instance counts at idle match the baseline" : grown.joined(separator: ", "))
        }
        if let baseline = self.points["baseline"], let idle = self.points["afterIdle"] {
            let limit = self.configuration.double("-PerfLabFootprintLimit", 40)
            let growth = (idle["footprintMB"] ?? 0) - (baseline["footprintMB"] ?? 0)
            self.check("footprintAfterIdle", growth <= limit, "\(sessionSoakRound(idle["footprintMB"] ?? 0)) MB after idle vs \(sessionSoakRound(baseline["footprintMB"] ?? 0)) MB baseline (+\(sessionSoakRound(growth)) MB, limit \(Int(limit)) MB), peak \(sessionSoakRound(self.peakFootprint)) MB in \(self.peakPhase)")
            let mallocGrowth = (idle["mallocInUseMB"] ?? 0) - (baseline["mallocInUseMB"] ?? 0)
            self.mark("malloc in use +\(sessionSoakRound(mallocGrowth)) MB")
        }
        self.finish()
    }

    private func finish() {
        guard !self.finished else {
            return
        }
        self.finished = true
        self.sampler?.invalidate()
        self.watchdog?.invalidate()
        self.loadDisposable.dispose()
        ChatReadOnlyLab.isEnabled = false
        var metrics: [String: Double] = ["passed": Double(self.checks.filter { $0.passed }.count), "failed": Double(self.checks.filter { !$0.passed }.count), "peakFootprintMB": self.peakFootprint, "durationSeconds": self.now - self.startedAt]
        var notes: [String: String] = ["peakPhase": self.peakPhase]
        metrics["spikes"] = Double(self.spikes.count)
        metrics["graphicsSpikeMB"] = self.graphicsSpikeMB
        if let first = self.spikes.first {
            notes["firstSpike"] = first
        }
        for check in self.checks {
            metrics["check_\(check.name)"] = check.passed ? 1 : 0
            notes[check.name] = "\(check.passed ? "PASS" : "FAIL") \(check.detail)"
        }
        self.report.add(scenario: "checks", run: 0, metrics: metrics, notes: notes)
        self.report.add(scenario: "spikes", run: 0, metrics: ["count": Double(self.spikes.count), "graphicsDriverMB": self.graphicsSpikeMB], notes: Dictionary(uniqueKeysWithValues: self.spikes.enumerated().map { (String(format: "%02d", $0.offset), $0.element) }))
        self.report.add(scenario: "series", run: 0, metrics: [:], notes: Dictionary(uniqueKeysWithValues: self.series.enumerated().map { (String(format: "%04d", $0.offset), $0.element) }))
        self.report.add(scenario: "timeline", run: 0, metrics: [:], notes: Dictionary(uniqueKeysWithValues: self.timeline.enumerated().map { (String(format: "%03d", $0.offset), $0.element) }))
        let url = self.report.write()
        NSLog("PerfLab report written to %@", url?.path ?? "nil")
        self.completion()
    }
}
#endif
