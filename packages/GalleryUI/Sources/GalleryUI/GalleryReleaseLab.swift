#if DEBUG
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import MediaPlayerCore
import VideoPreload
import TelegramContext
import ChatModeTypes
import PerfLab

public enum GalleryReleaseLab {
    private static var session: AnyObject?
    private static var didStart = false

    @discardableResult
    public static func startIfRequested(context: any AccountContextProtocol, outputDirectory: URL) -> Bool {
        guard !self.didStart, let configuration = PerfLabConfiguration.fromLaunchArguments(defaultOutputDirectory: outputDirectory), configuration.lab == "gallery-release" else {
            return false
        }
        self.didStart = true
        Queue.mainQueue().after(configuration.double("-PerfLabStartDelay", 4.0), {
            let session = GalleryReleaseLabSession(context: context, configuration: configuration, completion: {
                GalleryReleaseLab.session = nil
                if configuration.quitWhenDone {
                    NSApp.terminate(nil)
                }
            })
            GalleryReleaseLab.session = session
            session.start()
        })
        return true
    }
}

private enum GalleryReleaseLabKind: String {
    case video
    case photo
    case gif
    case other
}

private func galleryReleaseLabKind(_ message: Message) -> (kind: GalleryReleaseLabKind, file: TelegramMediaFile?) {
    for media in message.media {
        if media is TelegramMediaImage {
            return (.photo, nil)
        }
        if let file = media as? TelegramMediaFile {
            if file.isVideo && !file.isAnimated && !file.isInstantVideo {
                return (.video, file)
            }
            if file.isAnimated {
                return (.gif, file)
            }
            return (.other, file)
        }
    }
    return (.other, nil)
}

private func galleryReleaseLabStatusName(_ status: MediaPlayerStatus?) -> String {
    guard let status else {
        return "none"
    }
    switch status.status {
    case .playing:
        return "playing"
    case .paused:
        return "paused"
    case let .buffering(initial, whilePlaying):
        return whilePlaying ? "buffering-playing" : (initial ? "buffering-initial" : "buffering")
    }
}

private func galleryReleaseLabPlayerKind(_ file: TelegramMediaFile) -> String {
    if isHLSVideo(file: file) {
        return "hls"
    }
    return shouldUseChunkedVideoPlayer(file: file) ? "chunked" : "native"
}

private func galleryReleaseLabRound(_ value: Double) -> String {
    return String(format: "%.2f", value)
}

private func galleryReleaseLabDirtyMB(tag: Int32) -> Double {
    var address: mach_vm_address_t = 0
    var size: mach_vm_size_t = 0
    var depth: natural_t = 0
    var pages: UInt64 = 0
    while true {
        var info = vm_region_submap_info_data_64_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_region_submap_info_data_64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                mach_vm_region_recurse(mach_task_self_, &address, &size, &depth, $0, &count)
            }
        }
        if result != KERN_SUCCESS {
            break
        }
        if info.is_submap != 0 {
            depth += 1
            continue
        }
        if Int32(info.user_tag) == tag {
            pages += UInt64(info.pages_dirtied) + UInt64(info.pages_swapped_out)
        }
        address += size
    }
    return Double(pages) * Double(vm_page_size) / 1048576.0
}

private struct GalleryReleaseLabSelection {
    let peerId: PeerId
    let source: String
    let messages: [Message]
}

private final class GalleryReleaseLabTrackedVideo {
    weak var item: MGalleryVideoItem?
    let messageId: MessageId
    let offset: Int
    let isCached: Bool
    let duration: Double
    var disposable: Disposable?
    var log: [(time: Double, status: MediaPlayerStatus)] = []
    weak var playedPlayer: NSView?
    var playedPlayerClass: String = ""
    var savedResume: Double?
    var positionAtLeave: Double?

    init(item: MGalleryVideoItem, messageId: MessageId, offset: Int, isCached: Bool, duration: Double) {
        self.item = item
        self.messageId = messageId
        self.offset = offset
        self.isCached = isCached
        self.duration = duration
    }

    var latest: MediaPlayerStatus? {
        return self.log.last?.status
    }

    var isPlaying: Bool {
        guard self.item != nil, let latest = self.latest else {
            return false
        }
        if case .playing = latest.status {
            return true
        }
        return false
    }

    func position(now: Double) -> Double {
        guard let latest = self.latest else {
            return 0
        }
        if case .playing = latest.status, latest.generationTimestamp > 0 {
            return latest.timestamp + (now - latest.generationTimestamp) * latest.baseRate
        }
        return latest.timestamp
    }

    func advanced(since start: Double, now: Double) -> Double {
        var value = self.position(now: now) - start
        if value < 0, let duration = self.latest?.duration, duration > 0, duration < 30 {
            value += duration
        }
        return value
    }

    func firstPlaying(after time: Double) -> (time: Double, status: MediaPlayerStatus)? {
        for entry in self.log where entry.time >= time {
            if case .playing = entry.status.status {
                return entry
            }
        }
        return nil
    }
}

private final class GalleryReleaseLabSession {
    private let context: any AccountContextProtocol
    private let configuration: PerfLabConfiguration
    private let completion: () -> Void
    private let report: PerfLabReport
    private let monitor = PerfLabProcessMonitor()
    private let loadDisposable = MetaDisposable()
    private var selection: GalleryReleaseLabSelection?
    private var tracked: [GalleryReleaseLabTrackedVideo] = []
    private var startIndex = 0
    private var direction = 1
    private var footprints: [String: Double] = [:]
    private var pageCaches: [String: Double] = [:]
    private var pageCallDurations: [String: [Double]] = [:]
    private var checks: [(name: String, passed: Bool, detail: String)] = []
    private var timeline: [String] = []
    private var sampler: SwiftSignalKit.Timer?
    private var watchdog: SwiftSignalKit.Timer?
    private var lastSampleAt: Double = 0
    private var overlapRun: Double = 0
    private var worstOverlap: Double = 0
    private var maxSimultaneous = 0
    private var foreignRun: Double = 0
    private var worstForeign: Double = 0
    private var pipItem: MGalleryVideoItem?
    private var finished = false
    private let startedAt = CACurrentMediaTime()
    private weak var viewerRef: GalleryViewer?
    private var neighbourViolations: [String] = []

    init(context: any AccountContextProtocol, configuration: PerfLabConfiguration, completion: @escaping () -> Void) {
        self.context = context
        self.configuration = configuration
        self.completion = completion
        self.report = PerfLabReport(configuration: configuration)
    }

    private var now: Double {
        return CACurrentMediaTime()
    }

    private func mark(_ text: String) {
        let line = "\(galleryReleaseLabRound(self.now - self.startedAt)) \(text)"
        self.timeline.append(line)
        NSLog("GalleryReleaseLab %@", line)
    }

    private func footprint(_ name: String) {
        let value = Double(self.monitor.snapshot().footprint) / 1048576.0
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        let malloc = Double(stats.size_in_use) / 1048576.0
        let cgImage = galleryReleaseLabDirtyMB(tag: VM_MEMORY_CGIMAGE)
        self.footprints[name] = value
        self.footprints[name + "MallocInUse"] = malloc
        self.footprints[name + "CGImage"] = cgImage
        var pageCache = ""
        if let pager = self.viewer?.pager {
            self.pageCaches["pageTemplates_\(name)"] = Double(pager.labTemplateImageCount)
            self.pageCaches["reusablePageControllers_\(name)"] = Double(pager.labReusableViewControllerCount)
            pageCache = ", page templates \(pager.labTemplateImageCount), reusable page controllers \(pager.labReusableViewControllerCount)"
        }
        self.mark("footprint \(name) \(galleryReleaseLabRound(value)) MB, malloc in use \(galleryReleaseLabRound(malloc)) MB, CG Image \(galleryReleaseLabRound(cgImage)) MB\(pageCache)")
        let dumps = self.configuration.string("-PerfLabFootprintDump", "").split(separator: ",").map(String.init)
        if dumps.contains(name) {
            let process = Process()
            process.launchPath = "/usr/bin/footprint"
            process.arguments = ["-p", "\(ProcessInfo.processInfo.processIdentifier)", "-j", self.configuration.outputDirectory.appendingPathComponent("gallery-release-\(self.configuration.label)-\(name).footprint-json").path]
            try? process.run()
        }
    }

    private func check(_ name: String, _ passed: Bool, _ detail: String) {
        self.checks.append((name, passed, detail))
        self.mark("\(passed ? "PASS" : "FAIL") \(name): \(detail)")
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

    func start() {
        let timeout = self.configuration.double("-PerfLabTimeout", 240)
        self.watchdog = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
            guard let self, !self.finished else {
                return
            }
            self.check("finishedInTime", false, "lab did not finish within \(Int(timeout)) s")
            self.finish()
        }, queue: Queue.mainQueue())
        self.watchdog?.start()
        self.mark("start, account \(self.context.peerId.toInt64())")
        if self.keepsPageTemplates {
            GalleryPageController.labRestoreTemplateImageCache()
            self.mark("page templates: AppKit default (-PerfLabPageTemplates keep)")
        }
        self.findMedia()
    }

    private func loadMedia(peerId: PeerId) -> Signal<[Message], NoError> {
        let count = Int(self.configuration.double("-PerfLabHistoryCount", 150))
        return self.context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: count, fixedCombinedReadStates: nil, tag: .tag(.photoOrVideo))
        |> filter { !$0.0.isLoading }
        |> take(1)
        |> map { view -> [Message] in
            return view.0.entries.map { $0.message }
        }
        |> timeout(20.0, queue: Queue.mainQueue(), alternate: .single([]))
        |> deliverOnMainQueue
    }

    private func isCached(_ file: TelegramMediaFile) -> Bool {
        return self.context.account.postbox.mediaBox.completedResourceStoragePath(file.resource) != nil
    }

    private func pickRun(_ messages: [Message]) -> [Message]? {
        let sorted = messages.sorted(by: { MessageIndex($0) < MessageIndex($1) })
        let minDuration = self.configuration.double("-PerfLabMinDuration", 8.0)
        guard sorted.count >= 4 else {
            return nil
        }
        var best: (score: Int, start: Int)?
        for start in 0 ... sorted.count - 4 {
            let first = galleryReleaseLabKind(sorted[start])
            guard first.kind == .video, let firstFile = first.file, (firstFile.duration ?? 0) >= minDuration else {
                continue
            }
            let window = Array(sorted[start ..< start + 4])
            let kinds = window.map { galleryReleaseLabKind($0) }
            let videos = kinds.filter { $0.kind == .video }
            guard videos.count >= 2 else {
                continue
            }
            if let firstId = Int32(self.configuration.string("-PerfLabFirstMessageId", "")), sorted[start].id.id != firstId {
                continue
            }
            var score = 0
            let preferred = self.configuration.string("-PerfLabPrefer", "")
            if galleryReleaseLabPlayerKind(firstFile) == preferred {
                score += 1000
            }
            if kinds[1].kind == .video, let file = kinds[1].file, (file.duration ?? 0) >= 4 {
                score += 100
                if galleryReleaseLabPlayerKind(file) == preferred {
                    score += 200
                }
            }
            if self.isCached(firstFile) {
                score += 50
            }
            for video in videos {
                if let file = video.file, self.isCached(file) {
                    score += 10
                }
            }
            if best == nil || score >= best!.score {
                best = (score, start)
            }
        }
        guard let best else {
            return nil
        }
        return Array(sorted[best.start ..< best.start + 4])
    }

    private func videoSummary(_ messages: [Message]) -> String {
        var counts: [String: Int] = [:]
        for message in messages {
            let info = galleryReleaseLabKind(message)
            guard info.kind == .video, let file = info.file else {
                continue
            }
            counts[galleryReleaseLabPlayerKind(file), default: 0] += 1
            if (file.duration ?? 0) >= 30 {
                counts["30s+", default: 0] += 1
            }
            if self.isCached(file) {
                counts["cached", default: 0] += 1
            }
        }
        return counts.sorted(by: { $0.key < $1.key }).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }

    private func videoCount(_ messages: [Message]) -> Int {
        return messages.filter { galleryReleaseLabKind($0).kind == .video }.count
    }

    private func findMedia() {
        let source = self.configuration.string("-PerfLabSource", "auto")
        if let raw = Int64(self.configuration.string("-PerfLabPeerId", "")) {
            let peerId = PeerId(raw)
            self.loadDisposable.set(self.loadMedia(peerId: peerId).start(next: { [weak self] messages in
                guard let self else {
                    return
                }
                if let run = self.pickRun(messages) {
                    self.selected(GalleryReleaseLabSelection(peerId: peerId, source: "peer", messages: run))
                } else {
                    self.failSelection("peer \(raw): \(messages.count) media, \(self.videoCount(messages)) videos, no usable run")
                }
            }))
            return
        }
        if source == "channel" {
            self.findInChannels(savedDetail: "skipped")
            return
        }
        let peerId = self.context.peerId
        self.loadDisposable.set(self.loadMedia(peerId: peerId).start(next: { [weak self] messages in
            guard let self else {
                return
            }
            let videos = self.videoCount(messages)
            let detail = "saved: \(messages.count) media, \(videos) videos (\(self.videoSummary(messages)))"
            self.mark(detail)
            if videos >= 3, let run = self.pickRun(messages) {
                self.selected(GalleryReleaseLabSelection(peerId: peerId, source: "saved", messages: run))
            } else {
                self.findInChannels(savedDetail: detail)
            }
        }))
    }

    private func findInChannels(savedDetail: String) {
        let signal = self.context.account.viewTracker.tailChatListView(groupId: .root, count: 100)
        |> filter { !$0.0.entries.isEmpty }
        |> take(1)
        |> map { view -> [(PeerId, String)] in
            var result: [(PeerId, String)] = []
            for entry in view.0.entries.reversed() {
                if case let .MessageEntry(data) = entry, let channel = data.renderedPeer.chatMainPeer as? TelegramChannel, case .broadcast = channel.info {
                    result.append((channel.id, channel.title))
                }
            }
            return result
        }
        |> timeout(15.0, queue: Queue.mainQueue(), alternate: .single([]))
        |> deliverOnMainQueue
        self.loadDisposable.set(signal.start(next: { [weak self] channels in
            guard let self else {
                return
            }
            self.mark("channels in the chat list: \(channels.count)")
            self.tryChannel(Array(channels.prefix(Int(self.configuration.double("-PerfLabChannelLimit", 12)))), index: 0, savedDetail: savedDetail)
        }))
    }

    private func tryChannel(_ channels: [(PeerId, String)], index: Int, savedDetail: String) {
        guard index < channels.count else {
            self.failSelection("\(savedDetail); no broadcast channel among \(channels.count) with a usable run")
            return
        }
        let (peerId, title) = channels[index]
        self.loadDisposable.set(self.loadMedia(peerId: peerId).start(next: { [weak self] messages in
            guard let self else {
                return
            }
            self.mark("channel \(index): \(messages.count) media, \(self.videoCount(messages)) videos")
            if let run = self.pickRun(messages) {
                self.selected(GalleryReleaseLabSelection(peerId: peerId, source: "channel:\(title)", messages: run))
            } else {
                self.tryChannel(channels, index: index + 1, savedDetail: savedDetail)
            }
        }))
    }

    private func failSelection(_ detail: String) {
        self.check("mediaFound", false, detail)
        self.finish()
    }

    private func selected(_ selection: GalleryReleaseLabSelection) {
        self.selection = selection
        var kinds: [String] = []
        var cachedVideos = 0
        for message in selection.messages {
            let info = galleryReleaseLabKind(message)
            var text = "\(message.id.id):\(info.kind.rawValue)"
            if info.kind == .video, let file = info.file {
                let cached = self.isCached(file)
                if cached {
                    cachedVideos += 1
                }
                text += "(\(Int(file.duration ?? 0))s,\(galleryReleaseLabPlayerKind(file))\(cached ? ",cached" : ""))"
            }
            kinds.append(text)
        }
        self.check("mediaFound", true, "\(selection.source): \(kinds.joined(separator: " "))")
        self.report.add(scenario: "selection", run: 0, metrics: [
            "videos": Double(self.videoCount(selection.messages)),
            "cachedVideos": Double(cachedVideos)
        ], notes: [
            "source": selection.source,
            "peerId": "\(selection.peerId.toInt64())",
            "messages": kinds.joined(separator: " ")
        ])
        self.after(2.0, { [weak self] in
            self?.openGallery()
        })
    }

    private var viewer: GalleryViewer? {
        return getGalleryViewer()
    }

    private func openGallery() {
        guard let selection = self.selection, let first = selection.messages.first else {
            return
        }
        self.footprint("beforeOpen")
        self.mark("open gallery on \(first.id.id)")
        showChatGallery(context: self.context, message: first, nil, nil, type: .history, reversed: false, chatMode: ChatMode.history, chatLocation: ChatLocation.peer(selection.peerId))
        self.waitUntil(timeout: 20.0, { [weak self] in
            guard let self, let viewer = self.viewer else {
                return false
            }
            return viewer.pager.selectedItem?.entry.message?.id == first.id && viewer.pager.items.count >= 4
        }, completion: { [weak self] elapsed in
            guard let self else {
                return
            }
            guard let elapsed, let viewer = self.viewer else {
                self.check("galleryOpened", false, "the gallery did not select \(first.id.id) with 4+ items within 20 s (viewer \(self.viewer != nil), items \(self.viewer?.pager.items.count ?? 0))")
                self.finish()
                return
            }
            self.viewerRef = viewer
            self.check("galleryOpened", true, "selected after \(galleryReleaseLabRound(elapsed)) s, \(viewer.pager.items.count) items")
            self.prepareTracking(viewer: viewer)
        })
    }

    private func prepareTracking(viewer: GalleryViewer) {
        guard let selection = self.selection else {
            return
        }
        let items = viewer.pager.items
        let current = viewer.pager.currentIndex
        self.startIndex = current
        let secondId = selection.messages[1].id
        if current + 1 < items.count, items[current + 1].entry.message?.id == secondId {
            self.direction = 1
        } else if current - 1 >= 0, items[current - 1].entry.message?.id == secondId {
            self.direction = -1
        } else {
            self.direction = current + 3 < items.count ? 1 : -1
            self.mark("the pager order does not match the history run; paging \(self.direction > 0 ? "forward" : "backward") through the pager's own items")
        }
        let reachable = self.direction > 0 ? current + 3 < items.count : current - 3 >= 0
        guard reachable else {
            self.check("pagerHasRun", false, "current \(current) of \(items.count), direction \(self.direction)")
            self.finish()
            return
        }
        for offset in -1 ... 4 {
            let index = current + offset * self.direction
            guard index >= 0, index < items.count, let item = items[index] as? MGalleryVideoItem, let message = item.entry.message else {
                continue
            }
            let file = item.media
            let tracked = GalleryReleaseLabTrackedVideo(item: item, messageId: message.id, offset: offset, isCached: self.isCached(file), duration: file.duration ?? 0)
            tracked.disposable = (item.labVideoController.status |> deliverOnMainQueue).start(next: { [weak self, weak tracked] status in
                guard let self, let tracked else {
                    return
                }
                tracked.log.append((self.now, status))
                if case .playing = status.status, let item = tracked.item, tracked.playedPlayer == nil || tracked.playedPlayer !== item.labVideoController.mediaPlayer {
                    let controller = item.labVideoController
                    if !controller.isPlayerReleased, let player = controller.mediaPlayer {
                        tracked.playedPlayer = player
                        tracked.playedPlayerClass = String(describing: type(of: player))
                    }
                }
            })
            self.tracked.append(tracked)
        }
        self.mark("tracking \(self.tracked.count) videos at offsets \(self.tracked.map { "\($0.offset)" }.joined(separator: ","))")
        self.startSampler()
        self.waitFirstPlay()
    }

    private func trackedVideo(offset: Int) -> GalleryReleaseLabTrackedVideo? {
        return self.tracked.first(where: { $0.offset == offset })
    }

    private func startSampler() {
        self.lastSampleAt = self.now
        self.sampler = SwiftSignalKit.Timer(timeout: 0.1, repeat: true, completion: { [weak self] in
            self?.sample()
        }, queue: Queue.mainQueue())
        self.sampler?.start()
    }

    private func sample() {
        let now = self.now
        let dt = now - self.lastSampleAt
        self.lastSampleAt = now
        let playing = self.tracked.filter { $0.isPlaying }
        self.maxSimultaneous = max(self.maxSimultaneous, playing.count)
        if playing.count > 1 {
            self.overlapRun += dt
            self.worstOverlap = max(self.worstOverlap, self.overlapRun)
        } else {
            self.overlapRun = 0
        }
        let expected: MGalleryItem? = self.pipItem ?? self.viewer?.pager.selectedItem
        let foreign = playing.contains(where: { $0.item !== expected })
        if foreign {
            self.foreignRun += dt
            self.worstForeign = max(self.worstForeign, self.foreignRun)
        } else {
            self.foreignRun = 0
        }
    }

    private func describeItems() -> String {
        guard let viewer = self.viewer else {
            return "no viewer"
        }
        let items = viewer.pager.items
        let current = viewer.pager.currentIndex
        var parts: [String] = []
        for offset in -1 ... 4 {
            let index = self.startIndex + offset * self.direction
            guard index >= 0, index < items.count else {
                continue
            }
            let item = items[index]
            let marker = index == current ? "*" : ""
            if let video = item as? MGalleryVideoItem {
                let controller = video.labVideoController
                let tracked = self.tracked.first(where: { $0.item === video })
                let status = tracked?.latest
                let resume = video.labResumeTimestamp.map { galleryReleaseLabRound($0) } ?? "-"
                let player = controller.mediaPlayer.map { String(describing: type(of: $0)) } ?? "nil"
                parts.append("\(marker)\(offset):video loaded=\(controller.isLoaded() ? 1 : 0) played=\(controller.hasPlayed ? 1 : 0) released=\(controller.isPlayerReleased ? 1 : 0) status=\(galleryReleaseLabStatusName(status))@\(galleryReleaseLabRound(tracked?.position(now: self.now) ?? 0)) resume=\(resume) player=\(player)")
            } else if item is MGalleryGIFItem {
                parts.append("\(marker)\(offset):gif")
            } else if item is MGalleryPhotoItem {
                parts.append("\(marker)\(offset):photo")
            } else {
                parts.append("\(marker)\(offset):\(String(describing: type(of: item)))")
            }
        }
        return parts.joined(separator: " | ")
    }

    private func verifyNeighbours(step: String, currentOffset: Int) -> Int {
        var violations = 0
        for tracked in self.tracked {
            guard let item = tracked.item else {
                continue
            }
            let controller = item.labVideoController
            let distance = abs(tracked.offset - currentOffset)
            if distance > 1 && controller.hasPlayed && !controller.isPlayerReleased {
                violations += 1
                self.neighbourViolations.append("\(step): offset \(tracked.offset) played at distance \(distance) but kept its player")
            }
            if distance <= 1 && controller.isPlayerReleased {
                violations += 1
                self.neighbourViolations.append("\(step): offset \(tracked.offset) at distance \(distance) is still released")
            }
        }
        return violations
    }

    private func recordStep(_ name: String, currentOffset: Int, verify: Bool = true, extra: [String: Double] = [:]) {
        let violations = verify ? self.verifyNeighbours(step: name, currentOffset: currentOffset) : 0
        var metrics = extra
        metrics["currentOffset"] = Double(currentOffset)
        metrics["pagerIndex"] = Double(self.viewer?.pager.currentIndex ?? -1)
        metrics["releasedVideos"] = Double(self.tracked.filter { $0.item?.labVideoController.isPlayerReleased == true }.count)
        metrics["playingVideos"] = Double(self.tracked.filter { $0.isPlaying }.count)
        metrics["violations"] = Double(violations)
        metrics["footprintMB"] = Double(self.monitor.snapshot().footprint) / 1048576.0
        let items = self.describeItems()
        self.mark("\(name): \(items)")
        self.report.add(scenario: name, run: 0, metrics: metrics, notes: ["items": items])
    }

    private func waitFirstPlay() {
        guard let first = self.trackedVideo(offset: 0) else {
            self.check("firstIsVideo", false, "no video item at the opened index")
            self.finish()
            return
        }
        let openedAt = self.now
        self.waitUntil(timeout: self.configuration.double("-PerfLabFirstPlayTimeout", 15.0), {
            return first.isPlaying
        }, completion: { [weak self] elapsed in
            guard let self else {
                return
            }
            guard let elapsed else {
                self.check("firstPlays", false, "the opened video did not reach .playing within 15 s (status \(galleryReleaseLabStatusName(first.latest)))")
                self.closeAndFinish()
                return
            }
            self.check("firstPlays", true, "playing after \(galleryReleaseLabRound(elapsed)) s (\(galleryReleaseLabRound(self.now - openedAt)) s after tracking)")
            self.after(self.configuration.double("-PerfLabPlaySeconds", 3.0), { [weak self] in
                guard let self else {
                    return
                }
                self.footprint("playingFirst")
                first.positionAtLeave = first.position(now: self.now)
                self.mark("first at \(galleryReleaseLabRound(first.positionAtLeave ?? 0)) s, \(first.playedPlayerClass)")
                self.recordStep("opened", currentOffset: 0, extra: ["ttPlaySeconds": elapsed, "positionAtLeave": first.positionAtLeave ?? 0])
                self.pageForward(step: 1)
            })
        })
    }

    private var keepsPageTemplates: Bool {
        return self.configuration.string("-PerfLabPageTemplates", "") == "keep"
    }

    private func checkPageMemory(_ name: String, point: String, baseline: String) {
        let templates = self.pageCaches["pageTemplates_\(point)"] ?? 0
        let cgImage = self.footprints[point + "CGImage"] ?? 0
        let cgImageBaseline = self.footprints[baseline + "CGImage"] ?? 0
        let growth = cgImage - cgImageBaseline
        self.check(name, templates == 0 && growth <= 2.0, "\(Int(templates)) page template snapshots, CG Image \(galleryReleaseLabRound(cgImage)) MB at \(point) vs \(galleryReleaseLabRound(cgImageBaseline)) MB at \(baseline) (+\(galleryReleaseLabRound(growth)) MB, limit 2 MB), \(Int(self.pageCaches["reusablePageControllers_\(point)"] ?? 0)) reusable page controllers")
    }

    private func timedPageCall(_ phase: String, _ f: () -> Void) {
        let start = self.now
        f()
        self.pageCallDurations[phase, default: []].append((self.now - start) * 1000.0)
    }

    private func page(forward: Bool, viewer: GalleryViewer) {
        self.timedPageCall("gif", {
            if forward {
                viewer.pager.next()
            } else {
                viewer.pager.prev()
            }
        })
    }

    private func page(forward: Bool) {
        guard let viewer = self.viewer else {
            return
        }
        self.timedPageCall("video", {
            if (self.direction > 0) == forward {
                viewer.pager.next()
            } else {
                viewer.pager.prev()
            }
        })
    }

    private func pageForward(step: Int) {
        guard step <= 3 else {
            self.after(self.configuration.double("-PerfLabAwaySeconds", 5.0) - 1.5, { [weak self] in
                self?.pagedAway()
            })
            return
        }
        if step == 2, let second = self.trackedVideo(offset: 1) {
            second.positionAtLeave = second.position(now: self.now)
        }
        self.page(forward: true)
        self.mark("forward \(step)")
        self.after(1.5, { [weak self] in
            guard let self else {
                return
            }
            self.recordStep("forward\(step)", currentOffset: step)
            self.pageForward(step: step + 1)
        })
    }

    private func pagedAway() {
        self.footprint("pagedAway")
        self.checkPageMemory("pagedAwayImageMemory", point: "pagedAway", baseline: "beforeOpen")
        var details: [String] = []
        var releasedOk = true
        var expected = 0
        for tracked in self.tracked {
            guard let item = tracked.item else {
                continue
            }
            let controller = item.labVideoController
            let distance = abs(tracked.offset - 3)
            tracked.savedResume = item.labResumeTimestamp
            if distance > 1 && controller.hasPlayed {
                expected += 1
                if !controller.isPlayerReleased {
                    releasedOk = false
                }
                details.append("offset \(tracked.offset): released=\(controller.isPlayerReleased ? 1 : 0) resume=\(tracked.savedResume.map { galleryReleaseLabRound($0) } ?? "-") playerFreed=\(tracked.playedPlayer == nil ? 1 : 0)")
            }
        }
        let first = self.trackedVideo(offset: 0)
        self.check("distantReleased", releasedOk && expected > 0, "\(expected) played videos more than one page away: \(details.joined(separator: "; "))")
        let freed = self.tracked.filter { $0.item?.labVideoController.isPlayerReleased == true }
        let leaked = freed.filter { $0.playedPlayer != nil }
        self.check("releasedPlayersFreed", !freed.isEmpty && leaked.isEmpty, "\(freed.count - leaked.count) of \(freed.count) released players deallocated" + (leaked.isEmpty ? "" : "; still alive: \(leaked.map { "offset \($0.offset) \($0.playedPlayerClass)" }.joined(separator: ", "))"))
        if let first, let resume = first.savedResume, let leave = first.positionAtLeave {
            self.check("resumeSaved", abs(resume - leave) <= 1.0, "first video saved \(galleryReleaseLabRound(resume)) s, left at \(galleryReleaseLabRound(leave)) s")
        } else {
            self.check("resumeSaved", false, "first video has no saved resume position (released \(first?.item?.labVideoController.isPlayerReleased == true))")
        }
        self.recordStep("pagedAway", currentOffset: 3, extra: [
            "footprintBeforeOpenMB": self.footprints["beforeOpen"] ?? 0,
            "footprintPlayingMB": self.footprints["playingFirst"] ?? 0,
            "firstResume": first?.savedResume ?? -1,
            "firstPositionAtLeave": first?.positionAtLeave ?? -1
        ])
        self.pageBack(step: 2)
    }

    private func pageBack(step: Int) {
        self.page(forward: false)
        self.mark("back to offset \(step)")
        let pagedAt = self.now
        if step == 0 {
            self.returned(at: pagedAt)
            return
        }
        self.after(1.5, { [weak self] in
            guard let self else {
                return
            }
            if step == 1, let second = self.trackedVideo(offset: 1), let resume = second.savedResume {
                if let played = second.firstPlaying(after: pagedAt) {
                    self.check("secondResumed", abs(played.status.timestamp - resume) <= 1.0, "second video resumed at \(galleryReleaseLabRound(played.status.timestamp)) s, saved \(galleryReleaseLabRound(resume)) s, playing after \(galleryReleaseLabRound(played.time - pagedAt)) s")
                } else {
                    self.check("secondResumed", false, "second video did not play within 1.5 s of returning (status \(galleryReleaseLabStatusName(second.latest)), saved \(galleryReleaseLabRound(resume)) s)")
                }
            }
            self.recordStep("back\(step)", currentOffset: step)
            self.pageBack(step: step - 1)
        })
    }

    private func returned(at pagedAt: Double) {
        guard let first = self.trackedVideo(offset: 0) else {
            self.closeAndFinish()
            return
        }
        let timeout = self.configuration.double("-PerfLabResumeTimeout", 2.0)
        self.waitUntil(timeout: 6.0, {
            return first.firstPlaying(after: pagedAt) != nil
        }, completion: { [weak self] _ in
            guard let self else {
                return
            }
            let restored = first.item.map { !$0.labVideoController.isPlayerReleased } ?? false
            self.check("restoredOnReturn", restored, "first video player \(restored ? "restored" : "still released") (\(first.item.flatMap { $0.labVideoController.mediaPlayer.map { String(describing: type(of: $0)) } } ?? "nil"))")
            if let played = first.firstPlaying(after: pagedAt) {
                let latency = played.time - pagedAt
                self.check("playsAfterReturn", latency <= timeout, "playing \(galleryReleaseLabRound(latency)) s after returning (limit \(galleryReleaseLabRound(timeout)) s)")
                if let resume = first.savedResume {
                    self.check("resumedNearSaved", abs(played.status.timestamp - resume) <= 1.0, "resumed at \(galleryReleaseLabRound(played.status.timestamp)) s, saved \(galleryReleaseLabRound(resume)) s")
                } else {
                    self.check("resumedNearSaved", false, "no saved position")
                }
                let startPosition = played.status.timestamp
                self.after(2.0, { [weak self] in
                    guard let self else {
                        return
                    }
                    let position = first.position(now: self.now)
                    let advanced = first.advanced(since: startPosition, now: self.now)
                    self.check("advancesAfterReturn", first.isPlaying && advanced >= 1.0, "position \(galleryReleaseLabRound(position)) s, advanced \(galleryReleaseLabRound(advanced)) s since the resume (loops under 30 s), status \(galleryReleaseLabStatusName(first.latest))")
                    self.footprint("afterReturn")
                    self.recordStep("returned", currentOffset: 0, extra: ["playLatency": latency, "resumedAt": startPosition, "savedResume": first.savedResume ?? -1])
                    self.enterPictureInPicture()
                })
            } else {
                self.check("playsAfterReturn", false, "no .playing status within 6 s of returning (status \(galleryReleaseLabStatusName(first.latest)) @\(galleryReleaseLabRound(first.position(now: self.now))))")
                self.check("resumedNearSaved", false, "never played")
                self.footprint("afterReturn")
                self.recordStep("returned", currentOffset: 0)
                self.enterPictureInPicture()
            }
        })
    }

    private func enterPictureInPicture() {
        guard let first = self.trackedVideo(offset: 0), let item = first.item else {
            self.closeAndFinish()
            return
        }
        if !first.isPlaying {
            item.labVideoController.play()
        }
        self.pipItem = item
        self.mark("enter PiP")
        item.labVideoController.togglePictureInPicture()
        self.after(3.0, { [weak self] in
            guard let self else {
                return
            }
            let controller = item.labVideoController
            var othersKept: [String] = []
            for tracked in self.tracked where tracked.item !== item {
                if let other = tracked.item, other.labVideoController.hasPlayed, !other.labVideoController.isPlayerReleased {
                    othersKept.append("offset \(tracked.offset)")
                }
            }
            let ok = hasPictureInPicture && self.viewer == nil && controller.isPictureInPicture && !controller.isPlayerReleased && othersKept.isEmpty
            self.check("pictureInPictureKeepsOnlyItsItem", ok, "pip \(hasPictureInPicture ? 1 : 0), gallery closed \(self.viewer == nil ? 1 : 0), item in pip \(controller.isPictureInPicture ? 1 : 0), item released \(controller.isPlayerReleased ? 1 : 0), item status \(galleryReleaseLabStatusName(first.latest)), others kept: \(othersKept.isEmpty ? "none" : othersKept.joined(separator: ", "))")
            self.check("pictureInPicturePlays", first.isPlaying, "status \(galleryReleaseLabStatusName(first.latest)) @\(galleryReleaseLabRound(first.position(now: self.now)))")
            let released = self.tracked.filter { $0.item !== item && $0.item?.labVideoController.isPlayerReleased == true }
            let alive = released.filter { $0.playedPlayer != nil }
            self.check("pictureInPictureFreesOthers", alive.isEmpty, "\(released.count - alive.count) of \(released.count) released players deallocated (\(released.map { "offset \($0.offset) \($0.playedPlayerClass)" }.joined(separator: ", ")))")
            self.footprint("pictureInPicture")
            self.report.add(scenario: "pip", run: 0, metrics: [
                "footprintMB": self.footprints["pictureInPicture"] ?? 0,
                "playingVideos": Double(self.tracked.filter { $0.isPlaying }.count),
                "releasedVideos": Double(self.tracked.filter { $0.item?.labVideoController.isPlayerReleased == true }.count)
            ], notes: [:])
            self.exitPictureInPicture()
        })
    }

    private func exitPictureInPicture() {
        guard let first = self.trackedVideo(offset: 0), let item = first.item else {
            self.closeAndFinish()
            return
        }
        self.mark("exit PiP")
        item.labVideoController.togglePictureInPicture()
        self.after(3.0, { [weak self] in
            guard let self else {
                return
            }
            self.pipItem = nil
            let controller = item.labVideoController
            let viewer = self.viewer
            let ok = !hasPictureInPicture && viewer != nil && viewer?.pager.selectedItem === item && !controller.isPictureInPicture && !controller.isPlayerReleased
            self.check("pictureInPictureExit", ok, "pip \(hasPictureInPicture ? 1 : 0), gallery shown \(viewer != nil ? 1 : 0), same item selected \(viewer?.pager.selectedItem === item ? 1 : 0), released \(controller.isPlayerReleased ? 1 : 0), status \(galleryReleaseLabStatusName(first.latest)) @\(galleryReleaseLabRound(first.position(now: self.now)))")
            self.recordStep("pipExited", currentOffset: 0, verify: false)
            self.jumpAway()
        })
    }

    private func jumpAway() {
        guard let viewer = self.viewer, let first = self.trackedVideo(offset: 0), let item = first.item else {
            self.closeGallery()
            return
        }
        let items = viewer.pager.items
        let farIndex = self.startIndex + 3 * self.direction
        guard farIndex >= 0, farIndex < items.count, viewer.pager.selectedItem === item else {
            self.check("jumpReleasesShown", false, "cannot jump: far index \(farIndex) of \(items.count), first selected \(viewer.pager.selectedItem === item)")
            self.closeGallery()
            return
        }
        let position = first.position(now: self.now)
        let lastStatusAge = first.log.last.map { self.now - $0.time } ?? -1
        self.mark("jump to offset 3 from \(galleryReleaseLabRound(position)) s (status \(galleryReleaseLabStatusName(first.latest)), last status \(galleryReleaseLabRound(lastStatusAge)) s old)")
        viewer.pager.select(by: items[farIndex])
        self.after(1.5, { [weak self] in
            guard let self else {
                return
            }
            let controller = item.labVideoController
            first.savedResume = item.labResumeTimestamp
            self.check("jumpReleasesShown", controller.isPlayerReleased, "first video \(controller.isPlayerReleased ? "released" : "kept its player") after a jump from it to offset 3 (pager index \(self.viewer?.pager.currentIndex ?? -1))")
            if let resume = first.savedResume {
                self.check("jumpResumeSaved", abs(resume - position) <= 1.0, "saved \(galleryReleaseLabRound(resume)) s, left at \(galleryReleaseLabRound(position)) s")
            } else {
                self.check("jumpResumeSaved", false, "no saved position")
            }
            self.recordStep("jumpedAway", currentOffset: 3, extra: ["positionAtJump": position, "savedResume": first.savedResume ?? -1, "lastStatusAge": lastStatusAge])
            self.jumpBack()
        })
    }

    private func jumpBack() {
        guard let viewer = self.viewer, let first = self.trackedVideo(offset: 0), let item = first.item else {
            self.closeGallery()
            return
        }
        let jumpedAt = self.now
        self.mark("jump back to offset 0")
        viewer.pager.select(by: item)
        let timeout = self.configuration.double("-PerfLabResumeTimeout", 2.0)
        self.waitUntil(timeout: 6.0, {
            return first.firstPlaying(after: jumpedAt) != nil
        }, completion: { [weak self] _ in
            guard let self else {
                return
            }
            let restored = !item.labVideoController.isPlayerReleased
            guard let played = first.firstPlaying(after: jumpedAt) else {
                self.check("jumpBackPlays", false, "no .playing status within 6 s (restored \(restored), status \(galleryReleaseLabStatusName(first.latest)))")
                self.recordStep("jumpedBack", currentOffset: 0)
                self.closeGallery()
                return
            }
            let latency = played.time - jumpedAt
            self.check("jumpBackPlays", restored && latency <= timeout, "restored \(restored), playing \(galleryReleaseLabRound(latency)) s after the jump (limit \(galleryReleaseLabRound(timeout)) s)")
            if let resume = first.savedResume {
                self.check("jumpBackResumedNearSaved", abs(played.status.timestamp - resume) <= 1.0, "resumed at \(galleryReleaseLabRound(played.status.timestamp)) s, saved \(galleryReleaseLabRound(resume)) s")
            }
            let startPosition = played.status.timestamp
            self.after(2.0, { [weak self] in
                guard let self else {
                    return
                }
                let position = first.position(now: self.now)
                let advanced = first.advanced(since: startPosition, now: self.now)
                self.check("jumpBackAdvances", first.isPlaying && advanced >= 1.0, "position \(galleryReleaseLabRound(position)) s, advanced \(galleryReleaseLabRound(advanced)) s (loops under 30 s), status \(galleryReleaseLabStatusName(first.latest))")
                self.recordStep("jumpedBack", currentOffset: 0, extra: ["playLatency": latency, "resumedAt": startPosition])
                self.closeGallery()
            })
        })
    }

    private func closeGallery() {
        self.mark("close gallery")
        closeGalleryViewer(true)
        self.after(self.configuration.double("-PerfLabCloseSeconds", 10.0), { [weak self] in
            guard let self else {
                return
            }
            self.footprint("afterClose")
            let playing = self.tracked.filter { $0.isPlaying }
            let livePlayers = self.tracked.filter { $0.playedPlayer != nil }
            let viewerFreed = self.viewerRef == nil
            self.check("closedSilently", self.viewer == nil && !hasPictureInPicture && playing.isEmpty, "gallery \(self.viewer == nil ? "closed" : "still open"), pip \(hasPictureInPicture ? 1 : 0), playing after close: \(playing.map { "offset \($0.offset)" }.joined(separator: ", "))")
            self.report.add(scenario: "closed", run: 0, metrics: [
                "footprintMB": self.footprints["afterClose"] ?? 0,
                "viewerFreed": viewerFreed ? 1 : 0,
                "livePlayers": Double(livePlayers.count),
                "liveItems": Double(self.tracked.filter { $0.item != nil }.count)
            ], notes: ["livePlayers": livePlayers.map { "offset \($0.offset) \($0.playedPlayerClass)" }.joined(separator: ", ")])
            self.runGifPhase()
        })
    }

    private var gifPlayerLog: [(time: Double, status: MediaPlayerStatus)] = []
    private let gifStatusDisposable = MetaDisposable()

    private func gifStatus(_ item: MGalleryGIFItem) -> MediaPlayerStatus? {
        var result: MediaPlayerStatus?
        _ = (item.labPlayer.status |> take(1)).start(next: { status in
            result = status
        })
        return result
    }

    private func gifPosition(_ status: MediaPlayerStatus?) -> Double {
        guard let status else {
            return 0
        }
        if case .playing = status.status, status.generationTimestamp > 0 {
            var value = status.timestamp + (self.now - status.generationTimestamp) * status.baseRate
            if status.duration > 0 {
                value = value.truncatingRemainder(dividingBy: status.duration)
            }
            return value
        }
        return status.timestamp
    }

    private func describeGifs(_ viewer: GalleryViewer) -> String {
        let current = viewer.pager.currentIndex
        return viewer.pager.items.enumerated().map { index, item -> String in
            let marker = index == current ? "*" : ""
            if let gif = item as? MGalleryGIFItem {
                let status = self.gifStatus(gif)
                return "\(marker)\(index):gif played=\(gif.labHasPlayed ? 1 : 0) released=\(gif.labIsReleased ? 1 : 0) status=\(galleryReleaseLabStatusName(status))@\(galleryReleaseLabRound(self.gifPosition(status))) resume=\(gif.labResumeTimestamp.map { galleryReleaseLabRound($0) } ?? "-")"
            }
            return "\(marker)\(index):\(String(describing: type(of: item)))"
        }.joined(separator: " | ")
    }

    private func runGifPhase() {
        guard self.configuration.double("-PerfLabGif", 1) != 0 else {
            self.finish()
            return
        }
        let signal = self.context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: self.context.peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 100, fixedCombinedReadStates: nil, tag: .tag(.gif))
        |> filter { !$0.0.isLoading }
        |> take(1)
        |> map { view -> [Message] in
            return view.0.entries.map { $0.message }
        }
        |> timeout(15.0, queue: Queue.mainQueue(), alternate: .single([]))
        |> deliverOnMainQueue
        self.loadDisposable.set(signal.start(next: { [weak self] messages in
            self?.startGifGallery(messages)
        }))
    }

    private func startGifGallery(_ messages: [Message]) {
        var gifs: [(Message, TelegramMediaFile)] = []
        for message in messages.sorted(by: { MessageIndex($0) > MessageIndex($1) }) {
            let info = galleryReleaseLabKind(message)
            if info.kind == .gif, let file = info.file, self.isCached(file), (file.duration ?? 0) >= 2 {
                gifs.append((message, file))
            }
        }
        var medias: [Media] = gifs.prefix(4).map { $0.1 }
        if medias.count < 4, let selection = self.selection {
            for message in selection.messages {
                if let image = message.media.first(where: { $0 is TelegramMediaImage }), medias.count < 4 {
                    medias.append(image)
                }
            }
        }
        guard gifs.count >= 2, medias.count >= 4, let parent = gifs.first?.0 else {
            self.mark("gif phase skipped: \(messages.count) saved GIFs, \(gifs.count) cached of 2 s or longer")
            self.report.add(scenario: "gif", run: 0, metrics: ["skipped": 1, "savedGifs": Double(messages.count), "cachedGifs": Double(gifs.count)], notes: [:])
            self.finish()
            return
        }
        self.mark("gif phase: \(gifs.count) cached GIFs, gallery of \(medias.count) medias, GIFs \(gifs.prefix(4).map { "\(galleryReleaseLabRound($0.1.duration ?? 0))s/\(Int($0.1.dimensions?.width ?? 0))x\(Int($0.1.dimensions?.height ?? 0))" }.joined(separator: ","))")
        self.footprint("gifBeforeOpen")
        showGalleryMedia(context: self.context, medias: medias, parent: parent, firstIndex: 0)
        self.waitUntil(timeout: 10.0, { [weak self] in
            guard let viewer = self?.viewer else {
                return false
            }
            return viewer.pager.items.count == medias.count && viewer.pager.selectedItem is MGalleryGIFItem
        }, completion: { [weak self] elapsed in
            guard let self else {
                return
            }
            guard elapsed != nil, let viewer = self.viewer, let gif = viewer.pager.selectedItem as? MGalleryGIFItem else {
                self.check("gifGalleryOpened", false, "no GIF gallery within 10 s")
                self.closeAndFinish()
                return
            }
            self.check("gifGalleryOpened", true, "\(viewer.pager.items.count) items, current \(viewer.pager.currentIndex)")
            let start = viewer.pager.currentIndex
            self.waitUntil(timeout: 8.0, { [weak self] in
                guard let self, let status = self.gifStatus(gif) else {
                    return false
                }
                if case .playing = status.status {
                    return true
                }
                return false
            }, completion: { [weak self] elapsed in
                guard let self else {
                    return
                }
                self.check("gifPlays", elapsed != nil, elapsed.map { "playing after \(galleryReleaseLabRound($0)) s" } ?? "status \(galleryReleaseLabStatusName(self.gifStatus(gif)))")
                self.gifFirstPlayer = gif.labPlayer
                _ = (gif.view.get() |> take(1)).start(next: { [weak self] view in
                    self?.gifFirstPlayerView = (view as? MGalleryGIFContainerView)?.player
                })
                self.after(3.0, { [weak self] in
                    self?.gifPageForward(gif: gif, start: start, step: 1)
                })
            })
        })
    }

    private func gifPageForward(gif: MGalleryGIFItem, start: Int, step: Int) {
        guard let viewer = self.viewer else {
            self.closeAndFinish()
            return
        }
        if step == 1 {
            self.footprint("gifPlaying")
            self.mark("gif opened: \(self.describeGifs(viewer))")
        }
        guard step <= 3 else {
            self.after(3.5, { [weak self] in
                guard let self, let viewer = self.viewer else {
                    return
                }
                self.footprint("gifPagedAway")
                self.checkPageMemory("gifPagedAwayImageMemory", point: "gifPagedAway", baseline: "gifBeforeOpen")
                let pagedAway = self.footprints["gifPagedAway"] ?? 0
                let steady = self.footprints["gifForward1"] ?? 0
                self.check("gifPagedAwayFootprint", pagedAway - steady <= 12.0, "footprint \(galleryReleaseLabRound(pagedAway)) MB three pages away vs \(galleryReleaseLabRound(steady)) MB with two GIFs live (+\(galleryReleaseLabRound(pagedAway - steady)) MB, limit 12 MB)")
                let items = viewer.pager.items
                var released: [String] = []
                var kept: [String] = []
                for (index, item) in items.enumerated() {
                    guard let other = item as? MGalleryGIFItem, abs(index - viewer.pager.currentIndex) > 1 else {
                        continue
                    }
                    if other.labIsReleased {
                        released.append("\(index)")
                    } else if other.labHasPlayed {
                        kept.append("\(index)")
                    }
                }
                let resume = gif.labResumeTimestamp
                self.check("gifDistantReleased", gif.labIsReleased && kept.isEmpty, "released GIFs at \(released.joined(separator: ",")), played and kept: \(kept.isEmpty ? "none" : kept.joined(separator: ","))")
                self.check("gifReleasedPlayerFreed", self.gifFirstPlayer == nil && self.gifFirstPlayerView == nil, "the first GIF's played MediaPlayer \(self.gifFirstPlayer == nil ? "was deallocated" : "is still alive"), its MediaPlayerView \(self.gifFirstPlayerView == nil ? "was deallocated" : "is still alive")")
                if let resume, let leave = self.gifLeavePosition {
                    self.check("gifResumeSaved", abs(resume - leave) <= 0.5, "saved \(galleryReleaseLabRound(resume)) s, paused at \(galleryReleaseLabRound(leave)) s")
                } else {
                    self.check("gifResumeSaved", false, "saved \(resume.map { galleryReleaseLabRound($0) } ?? "-"), paused at \(self.gifLeavePosition.map { galleryReleaseLabRound($0) } ?? "-")")
                }
                let snapshot = self.describeGifs(viewer)
                self.mark("gif paged away: \(snapshot)")
                self.report.add(scenario: "gifPagedAway", run: 0, metrics: ["footprintMB": self.footprints["gifPagedAway"] ?? 0, "resume": resume ?? -1, "leave": self.gifLeavePosition ?? -1], notes: ["items": snapshot])
                self.gifStatusDisposable.set((gif.labPlayer.status |> deliverOnMainQueue).start(next: { [weak self] status in
                    guard let self else {
                        return
                    }
                    self.gifPlayerLog.append((self.now, status))
                }))
                self.gifPageBack(gif: gif, start: start, step: 2)
            })
            return
        }
        self.page(forward: true, viewer: viewer)
        self.after(1.5, { [weak self] in
            guard let self, let viewer = self.viewer else {
                return
            }
            if step == 1 {
                self.gifLeavePosition = self.gifStatus(gif)?.timestamp
            }
            self.footprint("gifForward\(step)")
            self.mark("gif forward \(step): \(self.describeGifs(viewer))")
            self.gifPageForward(gif: gif, start: start, step: step + 1)
        })
    }

    private var gifLeavePosition: Double?
    private var gifReturnContent: [String] = []
    private var gifBlankReturns = 0
    private weak var gifFirstPlayer: MediaPlayer?
    private weak var gifFirstPlayerView: NSView?

    private func gifPageBack(gif: MGalleryGIFItem, start: Int, step: Int) {
        guard let viewer = self.viewer else {
            self.closeAndFinish()
            return
        }
        self.page(forward: false, viewer: viewer)
        let pagedAt = self.now
        if let shown = viewer.pager.selectedItem as? MGalleryGIFItem {
            var hasContent = false
            _ = (shown.view.get() |> take(1)).start(next: { view in
                hasContent = view.layer?.contents != nil
            })
            self.gifReturnContent.append("\(viewer.pager.currentIndex):\(hasContent ? 1 : 0)")
            if !hasContent {
                self.gifBlankReturns += 1
            }
        }
        if step > 0 {
            self.after(1.5, { [weak self] in
                guard let self, let viewer = self.viewer else {
                    return
                }
                self.footprint("gifBack\(step)")
                self.mark("gif back \(step): \(self.describeGifs(viewer))")
                self.gifPageBack(gif: gif, start: start, step: step - 1)
            })
            return
        }
        self.waitUntil(timeout: 6.0, { [weak self] in
            guard let self else {
                return true
            }
            return self.gifPlayerLog.contains(where: { entry in
                if entry.time >= pagedAt, case .playing = entry.status.status {
                    return true
                }
                return false
            })
        }, completion: { [weak self] _ in
            guard let self else {
                return
            }
            let played = self.gifPlayerLog.first(where: { entry in
                if entry.time >= pagedAt, case .playing = entry.status.status {
                    return true
                }
                return false
            })
            let resume = self.gifLeavePosition ?? 0
            if let played {
                let latency = played.time - pagedAt
                self.check("gifPlaysAfterReturn", latency <= 2.0 && !gif.labIsReleased, "playing \(galleryReleaseLabRound(latency)) s after returning on the fresh player, released \(gif.labIsReleased ? 1 : 0)")
                self.check("gifResumedNearSaved", abs(played.status.timestamp - resume) <= 1.0, "resumed at \(galleryReleaseLabRound(played.status.timestamp)) s, paused at \(galleryReleaseLabRound(resume)) s")
            } else {
                self.check("gifPlaysAfterReturn", false, "the fresh player did not reach .playing within 6 s (status \(galleryReleaseLabStatusName(self.gifStatus(gif))), released \(gif.labIsReleased ? 1 : 0))")
            }
            self.after(2.0, { [weak self] in
                guard let self, let viewer = self.viewer else {
                    return
                }
                let status = self.gifStatus(gif)
                var playing = false
                if case .playing = status?.status {
                    playing = true
                }
                self.check("gifKeepsPlaying", playing, "status \(galleryReleaseLabStatusName(status)) 2 s after returning")
                self.footprint("gifReturned")
                let items = self.describeGifs(viewer)
                self.mark("gif returned: \(items)")
                self.report.add(scenario: "gifReturned", run: 0, metrics: ["footprintMB": self.footprints["gifReturned"] ?? 0], notes: ["items": items])
                self.gifStatusDisposable.set(nil)
                self.after(self.configuration.double("-PerfLabGifIdleSeconds", 8.0), { [weak self] in
                    guard let self else {
                        return
                    }
                    self.footprint("gifIdle")
                    self.checkPageMemory("gifIdleImageMemory", point: "gifIdle", baseline: "gifBeforeOpen")
                    self.check("gifContentOnReturn", self.gifBlankReturns == 0 && !self.gifReturnContent.isEmpty, "preview image present the moment each page back returned (index:present) \(self.gifReturnContent.joined(separator: " "))")
                    closeGalleryViewer(true)
                    self.gifClosed()
                })
            })
        })
    }

    private func gifClosed() {
        self.after(5.0, { [weak self] in
            guard let self else {
                return
            }
            self.footprint("gifAfterClose")
            self.check("gifGalleryClosed", self.viewer == nil, "gallery \(self.viewer == nil ? "closed" : "still open")")
            self.finish()
        })
    }

    private func closeAndFinish() {
        if self.viewer != nil {
            closeGalleryViewer(false)
        }
        closePipVideo()
        self.after(2.0, { [weak self] in
            self?.finish()
        })
    }

    private func finish() {
        guard !self.finished else {
            return
        }
        self.finished = true
        self.pipItem = nil
        self.sampler?.invalidate()
        self.sampler = nil
        self.watchdog?.invalidate()
        self.watchdog = nil
        if self.viewer != nil {
            closeGalleryViewer(false)
        }
        if hasPictureInPicture {
            closePipVideo()
        }
        if self.selection != nil && !self.tracked.isEmpty {
            self.checks.append(("singlePlayer", self.maxSimultaneous <= 1 || self.worstOverlap < 0.5, "max \(self.maxSimultaneous) videos playing at once, longest overlap \(galleryReleaseLabRound(self.worstOverlap)) s, longest non-current playback \(galleryReleaseLabRound(self.worstForeign)) s"))
            self.checks.append(("onlyCurrentPlays", self.worstForeign < 0.5, "longest playback of a video that was not the current item \(galleryReleaseLabRound(self.worstForeign)) s"))
            self.checks.append(("stepInvariants", self.neighbourViolations.isEmpty, self.neighbourViolations.isEmpty ? "every step: played items more than one page away released, neighbours live" : self.neighbourViolations.joined(separator: "; ")))
        }
        for tracked in self.tracked {
            tracked.disposable?.dispose()
        }
        var metrics: [String: Double] = [:]
        var notes: [String: String] = [:]
        var failed = 0
        for check in self.checks {
            metrics["check_\(check.name)"] = check.passed ? 1 : 0
            notes[check.name] = "\(check.passed ? "PASS" : "FAIL") \(check.detail)"
            if !check.passed {
                failed += 1
            }
        }
        metrics["checksPassed"] = Double(self.checks.count - failed)
        metrics["checksFailed"] = Double(failed)
        metrics["maxSimultaneousPlaying"] = Double(self.maxSimultaneous)
        metrics["longestOverlapSeconds"] = self.worstOverlap
        metrics["longestForeignPlaybackSeconds"] = self.worstForeign
        for (name, value) in self.footprints {
            metrics["footprint_\(name)MB"] = value
        }
        for (name, value) in self.pageCaches {
            metrics[name] = value
        }
        for (phase, durations) in self.pageCallDurations where !durations.isEmpty {
            metrics["pageCall_\(phase)MeanMs"] = durations.reduce(0, +) / Double(durations.count)
            metrics["pageCall_\(phase)MaxMs"] = durations.max() ?? 0
            notes["pageCall_\(phase)"] = durations.map { galleryReleaseLabRound($0) }.joined(separator: ",")
        }
        self.report.add(scenario: "checks", run: 0, metrics: metrics, notes: notes)
        self.report.add(scenario: "timeline", run: 0, metrics: [:], notes: ["events": self.timeline.joined(separator: "\n")])
        let url = self.report.write()
        NSLog("PerfLab report written to %@", url?.path ?? "nil")
        self.loadDisposable.dispose()
        self.gifStatusDisposable.dispose()
        Queue.mainQueue().after(1.0, self.completion)
    }
}
#endif
