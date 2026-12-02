import AppKit
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InputDataUI
import EntertainmentUI
import LoomCore
import LoomUI
import InlineStickerLayer
import TelegramMedia
import TLottie
import TelegramMediaUtils

extension TLottieBridge: @retroactive LottieRendererBridge {}
private final class LabFrameRenderer: LottieFrameRenderer {
    let bridge: TLottieBridge
    init(_ bridge: TLottieBridge) { self.bridge = bridge }
    func renderFrame(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32) {
        bridge.renderFrame(with: index, into: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
    }
    func endFrame() -> Int32 { bridge.endFrame() }
}

enum EmojiScrollProbe {
    struct Cell {
        var firstVisible: Int
        var lastVisible: Int
        var content: Int?
        var playing: Int?
    }

    struct Result {
        var mode = ""
        var frames = 0
        var cellFrames = 0
        var emptyFrames = 0
        var noLayerFrames = 0
        var lateEmptyFrames = 0
        var settledCellFrames = 0
        var settledStillFrames = 0
        var cells = 0
        var neverContent = 0
        var contentLatency: [Int] = []
        var playLatency: [Int] = []
        var maxPlaying = 0
        var playingFrames = 0
        var playingAfter = 0
        var visibleAfter = 0
        var instrPerFrame = 0.0
        var cpuPercent = 0.0
        var footprintMB = 0.0
        var peakMB = 0.0
        var settledMB = 0.0
        var duringMaxMB = 0.0
        var startMB = 0.0
        var trace: [Int] = []
        var liveAfter = 0
        var liveSettled = 0
        var contexts = 0
    }

    static let lateFrames = 3
    static let settledFrames = 36

    private static func seedStickers(packs: Int, perPack: Int) {
        let account = LabAccount.account
        let namespace = Namespaces.ItemCollection.CloudStickerPacks
        let names = ["smart_guy", "fly_dollar", "gift", "keychain", "keyboard_typing", "swap_money", "write_words", "chiken_born", "sad", "success", "monkey_unsee", "monkey_see", "think_spectacular", "freeze_duck", "direct_messages", "birthday_cake"]
        let payloads = names.compactMap { try? Data(contentsOf: Repo.url("Resources/tgs/\($0).tgs")) }
        guard !payloads.isEmpty else { fatalError("no .tgs payloads") }
        var infos: [(ItemCollectionId, ItemCollectionInfo)] = []
        var items: [ItemCollectionId: [ItemCollectionItem]] = [:]
        for p in 0 ..< packs {
            let id = ItemCollectionId(namespace: namespace, id: 970_000 + Int64(p))
            let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: 1, title: "Lab Stickers \(p + 1)", shortName: "labstickers\(p)", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: Int32(p + 1), count: Int32(perPack))
            infos.append((id, info))
            var list: [ItemCollectionItem] = []
            for i in 0 ..< perPack {
                let fileId = 980_000 + Int64(p * 1000 + i)
                let resource = LocalFileMediaResource(fileId: fileId)
                account.postbox.mediaBox.storeResourceData(resource.id, data: payloads[(p * 5 + i) % payloads.count])
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "\u{1F600}", packReference: .id(id: id.id, accessHash: 1), maskData: nil), .Animated, .FileName(fileName: "sticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512))], alternativeRepresentations: [])
                list.append(StickerPackItem(index: ItemCollectionItemIndex(index: Int32(i), id: fileId), file: file, indexKeys: []))
            }
            items[id] = list
        }
        var done = false
        _ = account.postbox.transaction { transaction -> Void in
            transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
            for (id, list) in items {
                transaction.replaceItemCollectionItems(collectionId: id, items: list)
            }
        }.start(completed: { done = true })
        _ = Measure.spin(until: { done }, timeout: 60)
        Measure.pump(0.5)
    }

    private static func gunzip(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18 else { return nil }
        let flags = bytes[3]
        var start = 10
        if flags & 0x04 != 0, bytes.count > start + 2 { start += 2 + Int(bytes[start]) + Int(bytes[start + 1]) << 8 }
        if flags & 0x08 != 0 { while start < bytes.count, bytes[start] != 0 { start += 1 }; start += 1 }
        if flags & 0x10 != 0 { while start < bytes.count, bytes[start] != 0 { start += 1 }; start += 1 }
        if flags & 0x02 != 0 { start += 2 }
        guard start < bytes.count - 8 else { return nil }
        return try? (Data(bytes[start ..< bytes.count - 8]) as NSData).decompressed(using: .zlib) as Data
    }

    static func installRenderer() {
        LottieRenderHooks.install(LottieRenderHooks(makeRendererFromData: { data, _, _ in
            let json = data.starts(with: [0x1f, 0x8b]) ? gunzip(data) : data
            guard let json, let string = String(data: json, encoding: .utf8) else { return nil }
            return TLottieBridge(json: string).map(LabFrameRenderer.init)
        }))
        makeLottieRenderer = { data, color, _ in
            let json = data.starts(with: [0x1f, 0x8b]) ? gunzip(data) : data
            guard let json, let string = String(data: json, encoding: .utf8), let bridge = TLottieBridge(json: string) else { return nil }
            if let color { bridge.setColor(color, forKeyPath: "") }
            return bridge
        }
    }

    static func run(modes: [String]) -> Bool {
        Bootstrap.install()
        let cacheDirectory = ProcessInfo.processInfo.environment["EMOJISCROLL_LOTTIE_CACHE"] ?? NSTemporaryDirectory() + "emojiscroll-lottie-\(getpid())/"
        if ProcessInfo.processInfo.environment["EMOJISCROLL_LOTTIE_CACHE"] == nil {
            try? FileManager.default.removeItem(atPath: cacheDirectory)
        }
        setLottieFrameCacheDirectory(cacheDirectory.hasSuffix("/") ? cacheDirectory : cacheDirectory + "/")
        defer {
            if ProcessInfo.processInfo.environment["EMOJISCROLL_LOTTIE_CACHE"] == nil {
                try? FileManager.default.removeItem(atPath: cacheDirectory)
            }
        }
        installRenderer()
        LabImageDecoder.install()
        _ = LabLoom.environment
        LoomView.framesIgnoreOcclusion = true
        let env0 = ProcessInfo.processInfo.environment
        EmojiPanelScene.prepare()
        let account = LabAccount.account
        if env0["EMOJISCROLL_NO_PREVIEWS"] == nil {
            account.postbox.mediaBox.fetchCachedResourceRepresentation = { [weak account] resource, representation in
                guard let account else { return .complete() }
                return fetchCachedResourceRepresentation(account: account, resource: resource, representation: representation)
            }
        }
        if modes.contains("stickers") { seedStickers(packs: 30, perPack: 40) }
        if modes.contains("previewtest") {
            let account = LabAccount.account
            var layers: [InlineStickerItemLayer] = []
            let t0 = CACurrentMediaTime()
            for i in 0 ..< 16 {
                let fileId = 960_000 + Int64(i)
                let id = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: 950_000)
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil, resource: LocalFileMediaResource(fileId: fileId), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: "AnimatedSticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "\u{1F600}", packReference: .id(id: id.id, accessHash: 1))], alternativeRepresentations: [])
                let layer = InlineStickerItemLayer(account: account, file: file, size: NSMakeSize(30, 30), playPolicy: .loop, fetchMode: .whileVisible)
                layer.isVisibleForFetching = true
                layer.isPlayable = false
                layers.append(layer)
            }
            for step in 0 ..< 40 {
                Measure.pump(0.025)
                let n = layers.filter { $0.contents != nil }.count
                if n == layers.count || step == 39 { print(String(format: "previewtest %d/%d previews after %.0f ms", n, layers.count, (CACurrentMediaTime() - t0) * 1000)); break }
            }
            return true
        }
        let env = ProcessInfo.processInfo.environment
        let speed = env["EMOJISCROLL_SPEED"].flatMap(Double.init).map { CGFloat($0) } ?? 8
        let maxFrames = env["EMOJISCROLL_FRAMES"].flatMap(Int.init) ?? 240
        var failed = false
        for mode in modes {
            let window = PerfSide.window(NSMakeSize(350, 400), index: 0)
            window._canBecomeKey = false
            if env["EMOJISCROLL_ONSCREEN"] != nil { window.setFrameOrigin(NSPoint(x: 40, y: 40)) }
            guard let host = window.contentView else { return false }
            Measure.pump(0.3)
            let result: Result? = autoreleasepool {
                guard let controller = makeController(mode) else { return nil }
                controller.view.frame = host.bounds
                controller.viewWillAppear(false)
                host.addSubview(controller.view)
                controller.viewDidAppear(false)
                guard let view = controller.loomView else { return nil }
                let ready = Measure.spin(until: {
                    guard !view.hasPendingUpdate, let scroll = view.firstScroll() else { return false }
                    return scroll.contentSize.height > host.bounds.height * 4
                }, timeout: 15)
                guard ready, let scroll = view.firstScroll() else { print("emojiscroll \(mode): not ready"); return nil }
                if let y = view.contentOffset(of: "pack_950000", in: scroll) {
                    view.scroll(scroll, toOffset: max(0, y - 20), animated: false)
                }
                pump(1.5)
                let r = fling(view: view, scroll: scroll, mode: mode, speed: speed, maxFrames: maxFrames)
                controller.viewWillDisappear(false)
                controller.view.removeFromSuperview()
                controller.viewDidDisappear(false)
                return r
            }
            window.close()
            guard let result else { print("emojiscroll \(mode): did not open"); failed = true; continue }
            report(result, speed: speed)
            if !check(result) { failed = true }
        }
        return !failed
    }

    private static func makeController(_ mode: String) -> LoomScreenController? {
        switch mode {
        case "stickers":
            return StickersPanelController(LabAccount.context!, mode: .common, chat: StickersPanelChat())
        case "reactions":
            return EmojiesController(LabAccount.context!, mode: .reactions, panel: EmojiesPanel(), ignorePremium: true)
        default:
            return EmojiesController(LabAccount.context!, mode: .emoji, panel: EmojiesPanel())
        }
    }

    private static func pump(_ seconds: Double) {
        let end = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < end {
            autoreleasepool { Measure.pump(min(0.05, max(0, end - CACurrentMediaTime()))) }
        }
    }

    private static func fling(view: LoomView, scroll: Element, mode: String, speed: CGFloat, maxFrames: Int) -> Result {
        var result = Result()
        result.mode = mode
        var cells: [String: Cell] = [:]
        let frame = 1.0 / 120
        var probeInstr = 0.0
        var probeCPU = 0.0
        result.startMB = Measure.footprintKB() / 1024
        let i0 = Measure.counters().instructions
        let c0 = Measure.processCPU()
        let t0 = CACurrentMediaTime()
        var deadline = t0
        var index = 0
        while index < maxFrames, scroll.scrollOffset.y + view.bounds.height < scroll.contentSize.height - speed { autoreleasepool {
            view.scroll(scroll, by: speed)
            deadline += frame
            let wait = deadline - CACurrentMediaTime()
            if wait > 0 { RunLoop.current.run(until: Date().addingTimeInterval(wait)) }
            CATransaction.flush()
            let p0 = Measure.counters().instructions
            let pc = Measure.processCPU()
            observe(view: view, scroll: scroll, frame: index, cells: &cells, result: &result)
            if index % 8 == 0 {
                let mb = Measure.footprintKB() / 1024
                result.duringMaxMB = max(result.duringMaxMB, mb)
                if ProcessInfo.processInfo.environment["EMOJISCROLL_TRACE"] != nil { result.trace.append(Int(mb)) }
            }
            probeInstr += Measure.counters().instructions - p0
            probeCPU += Measure.processCPU() - pc
            index += 1
        } }
        let wall = (CACurrentMediaTime() - t0) * 1000
        result.frames = index
        result.instrPerFrame = (Measure.counters().instructions - i0 - probeInstr) / Double(max(1, index))
        result.cpuPercent = (Measure.processCPU() - c0 - probeCPU) / max(1, wall) * 100
        result.footprintMB = Measure.footprintKB() / 1024
        result.duringMaxMB = max(result.duringMaxMB, result.footprintMB)
        for (_, cell) in cells {
            result.cells += 1
            if let c = cell.content { result.contentLatency.append(c - cell.firstVisible) } else { result.neverContent += 1 }
            if cell.lastVisible - cell.firstVisible >= settledFrames {
                result.playLatency.append(cell.playing.map { $0 - cell.firstVisible } ?? Int.max)
            }
        }
        pump(ProcessInfo.processInfo.environment["EMOJISCROLL_AFTER"].flatMap(Double.init) ?? 0.6)
        var still = Result()
        var after: [String: Cell] = [:]
        autoreleasepool { observe(view: view, scroll: scroll, frame: 0, cells: &after, result: &still) }
        result.playingAfter = after.values.filter { $0.playing != nil }.count
        result.visibleAfter = after.count
        result.peakMB = Measure.footprintKB(peak: true) / 1024
        result.contexts = InlineStickerPlayerCounters.created
        result.liveAfter = InlineStickerPlayerCounters.created - InlineStickerPlayerCounters.destroyed
        if ProcessInfo.processInfo.environment["EMOJISCROLL_RELIEF"] != nil { _ = malloc_zone_pressure_relief(nil, 0) }
        pump(ProcessInfo.processInfo.environment["EMOJISCROLL_SETTLE"].flatMap(Double.init) ?? 3)
        result.settledMB = Measure.footprintKB() / 1024
        result.liveSettled = InlineStickerPlayerCounters.created - InlineStickerPlayerCounters.destroyed
        if let hold = ProcessInfo.processInfo.environment["EMOJISCROLL_HOLD"].flatMap(Double.init) {
            print("emojiscroll hold pid=\(getpid())")
            fflush(stdout)
            Measure.pump(hold)
        }
        return result
    }

    private static func observe(view: LoomView, scroll: Element, frame: Int, cells: inout [String: Cell], result: inout Result) {
        guard let root = view.layer else { return }
        let viewport = view.rect(of: scroll).intersection(view.visibleRect)
        var stickers: [(CGRect, Bool, Bool)] = []
        func walk(_ l: CALayer) {
            if l.isHidden { return }
            if let s = l as? InlineStickerItemLayer {
                let r = s.convert(s.bounds, to: root)
                if r.intersects(viewport) {
                    stickers.append((r, s.contents != nil, s.playerState == .playing))
                }
                return
            }
            l.sublayers?.forEach(walk)
        }
        walk(root)
        var playing = 0
        func visit(_ e: Element) {
            if e.kind == .media {
                let name = e.style.image
                if !name.hasPrefix("lottie:") {
                    let r = view.rect(of: e)
                    if r.width > 8, r.height > 8, viewport.contains(CGPoint(x: r.midX, y: r.midY)) {
                        let center = CGPoint(x: r.midX, y: r.midY)
                        let match = stickers.first { $0.0.contains(center) }
                        let hasContent = match?.1 ?? false
                        let isPlaying = match?.2 ?? false
                        var cell = cells[name] ?? Cell(firstVisible: frame, lastVisible: frame)
                        cell.lastVisible = frame
                        if hasContent, cell.content == nil { cell.content = frame }
                        if isPlaying, cell.playing == nil { cell.playing = frame }
                        cells[name] = cell
                        result.cellFrames += 1
                        if match == nil { result.noLayerFrames += 1 }
                        if !hasContent {
                            result.emptyFrames += 1
                            if frame - cell.firstVisible >= lateFrames { result.lateEmptyFrames += 1 }
                        }
                        if frame - cell.firstVisible >= settledFrames {
                            result.settledCellFrames += 1
                            if !isPlaying { result.settledStillFrames += 1 }
                        }
                        if isPlaying { playing += 1 }
                    }
                }
                return
            }
            for c in e.children { visit(c) }
        }
        visit(view.runtime.root)
        result.maxPlaying = max(result.maxPlaying, playing)
        result.playingFrames += playing
    }

    private static func percentile(_ values: [Int], _ p: Double) -> String {
        guard !values.isEmpty else { return "-" }
        let sorted = values.sorted()
        let v = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
        return v == Int.max ? "never" : String(v)
    }

    private static func report(_ r: Result, speed: CGFloat) {
        let empty = Double(r.emptyFrames) / Double(max(1, r.cellFrames)) * 100
        let late = Double(r.lateEmptyFrames) / Double(max(1, r.cellFrames)) * 100
        let still = Double(r.settledStillFrames) / Double(max(1, r.settledCellFrames)) * 100
        let startedInScroll = r.playLatency.filter { $0 != Int.max }.count
        print(String(format: "emojiscroll %@ speed=%.0fpt/frame frames=%d cells=%d cellFrames=%d empty=%.1f%% noLayer=%.1f%% lateEmpty(>=%df)=%.1f%% neverContent=%d contentFrames p50=%@ p95=%@ | settled(>=%df) cells=%d startedDuringScroll=%d stillFrames=%.1f%% playFrames p50=%@ p95=%@ maxPlaying=%d meanPlaying=%.1f | after 0.6s playing=%d/%d | mainMInstr/frame=%.2f cpu=%.0f%% startMB=%.1f footprintMB=%.1f duringMaxMB=%.1f peakMB=%.1f settledMB=%.1f playersCreated=%d",
                     r.mode, Double(speed), r.frames, r.cells, r.cellFrames, empty, Double(r.noLayerFrames) / Double(max(1, r.cellFrames)) * 100, lateFrames, late, r.neverContent, percentile(r.contentLatency, 0.5), percentile(r.contentLatency, 0.95),
                     settledFrames, r.playLatency.count, startedInScroll, still, percentile(r.playLatency, 0.5), percentile(r.playLatency, 0.95), r.maxPlaying, Double(r.playingFrames) / Double(max(1, r.frames)),
                     r.playingAfter, r.visibleAfter, r.instrPerFrame, r.cpuPercent, r.startMB, r.footprintMB, r.duringMaxMB, r.peakMB, r.settledMB, r.contexts))
        print("emojiscroll \(r.mode) players live after=\(r.liveAfter) settled=\(r.liveSettled)")
        if !r.trace.isEmpty { print("emojiscroll \(r.mode) trace \(r.trace.map(String.init).joined(separator: " "))") }
        fflush(stdout)
    }

    private static func check(_ r: Result) -> Bool {
        guard ProcessInfo.processInfo.environment["EMOJISCROLL_CHECK"] == "1" else { return true }
        var ok = true
        let late = Double(r.lateEmptyFrames) / Double(max(1, r.cellFrames))
        if late > 0.05 {
            print(String(format: "emojiscroll %@ FAIL: %.1f%% of visible cell-frames were still empty %d+ frames after the cell appeared", r.mode, late * 100, lateFrames))
            ok = false
        }
        let started = r.playLatency.filter { $0 != Int.max }.count
        if !r.playLatency.isEmpty, Double(started) / Double(r.playLatency.count) < 0.8 {
            print("emojiscroll \(r.mode) FAIL: only \(started) of \(r.playLatency.count) cells visible for \(settledFrames)+ frames started playing during the scroll")
            ok = false
        }
        if r.visibleAfter > 0, Double(r.playingAfter) / Double(r.visibleAfter) < 0.9 {
            print("emojiscroll \(r.mode) FAIL: only \(r.playingAfter) of \(r.visibleAfter) visible cells play after the scroll stopped")
            ok = false
        }
        print("emojiscroll \(r.mode) check: \(ok ? "pass" : "FAIL")")
        return ok
    }
}
