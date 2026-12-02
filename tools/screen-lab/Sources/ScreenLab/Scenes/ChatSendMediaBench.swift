import AppKit
import ChatUI
import Postbox
import SwiftSignalKit
import TelegramCore

struct ChatSendMediaBench {
    typealias Controller = ChatController<LabAccountContext>

    enum Kind: String, CaseIterable {
        case photo
        case video
        case album
        case file
    }

    private struct Sent {
        let local: [MessageId]
        let cloud: [MessageId]
        let cloudMedia: [Media]
    }

    private struct Frame {
        var found = false
        var images = 0
        var empty = 0
        var faded = 0
        var rowRecreated = false
        var layersSwapped = 0
    }

    let controller: Controller
    let peerId: PeerId
    let accountId: PeerId
    let context: LabAccountContext
    let window: NSWindow
    let cloudBase: Int32

    private var postbox: Postbox { context.account.postbox }
    private var shots: String? { ProcessInfo.processInfo.environment["CHATUPDATE_SHOT"] }
    private var frames: Int { Int(ProcessInfo.processInfo.environment["CHATUPDATE_SENDMEDIA_FRAMES"] ?? "") ?? 90 }

    func run() -> Bool {
        if ProcessInfo.processInfo.environment["CHATUPDATE_SENDTEXT"] == "1" {
            let passed = sendText(slot: 50)
            print("chatupdate sendtext success=\(passed)")
            return passed
        }
        let requested = ProcessInfo.processInfo.environment["CHATUPDATE_SENDMEDIA"].map { $0.split(separator: ",").compactMap { Kind(rawValue: String($0)) } } ?? Kind.allCases
        var passed = true
        for (index, kind) in requested.enumerated() {
            passed = send(kind, slot: Int32(index)) && passed
        }
        print("chatupdate sendmedia success=\(passed)")
        return passed
    }

    private func jpeg(width: Int, height: Int, hue: CGFloat) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let ctx = graphics.cgContext
        ctx.setFillColor(NSColor(hue: hue, saturation: 0.6, brightness: 0.85, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(NSColor(hue: hue + 0.3, saturation: 0.7, brightness: 0.6, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        graphics.flushGraphics()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    private func store(_ resource: TelegramMediaResource, _ data: Data) {
        postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
    }

    private func representation(_ resource: TelegramMediaResource, _ size: PixelDimensions) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: size, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    }

    private func media(_ kind: Kind, seed: Int64, cloud: Bool) -> Media? {
        let size = PixelDimensions(width: 1280, height: 960)
        let hue = CGFloat(seed % 17) / 17
        guard let data = jpeg(width: 320, height: 240, hue: hue) else { return nil }
        let id = 9_100_000 + seed + (cloud ? 500_000 : 0)
        switch kind {
        case .photo, .album:
            let resource: TelegramMediaResource = cloud
                ? CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: 1, sizeSpec: "y", size: Int64(data.count), fileReference: nil)
                : LocalFileMediaResource(fileId: id)
            store(resource, data)
            return TelegramMediaImage(imageId: MediaId(namespace: cloud ? Namespaces.Media.CloudImage : Namespaces.Media.LocalImage, id: id),
                                      representations: [representation(resource, size)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        case .video, .file:
            let thumbnail: TelegramMediaResource = cloud
                ? CloudDocumentSizeMediaResource(datacenterId: 2, documentId: id, accessHash: 1, sizeSpec: "m", fileReference: nil)
                : LocalFileMediaResource(fileId: id + 1)
            store(thumbnail, data)
            let resource: TelegramMediaResource = cloud
                ? CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 1, size: 4_800_000, fileReference: nil, fileName: nil)
                : LocalFileMediaResource(fileId: id)
            let attributes: [TelegramMediaFileAttribute] = kind == .video
                ? [.Video(duration: 12, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "clip\(seed).mp4")]
                : [.FileName(fileName: "document\(seed).pdf")]
            return TelegramMediaFile(fileId: MediaId(namespace: cloud ? Namespaces.Media.CloudFile : Namespaces.Media.LocalFile, id: id), partialReference: nil,
                                     resource: resource, previewRepresentations: [representation(thumbnail, kind == .video ? size : PixelDimensions(width: 320, height: 240))],
                                     videoThumbnails: [], immediateThumbnailData: nil, mimeType: kind == .video ? "video/mp4" : "application/pdf",
                                     size: 4_800_000, attributes: attributes, alternativeRepresentations: [])
        }
    }

    private func transact<T>(_ body: @escaping (Transaction) -> T) -> T? {
        var result: T?
        let disposable = (postbox.transaction(body) |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        guard Measure.spin(until: { result != nil }, timeout: 10) else { return nil }
        return result
    }

    private func probe(_ ids: [MessageId]) -> ChatHistoryBenchmarkMediaRow? {
        for id in ids {
            if let row = controller.benchmarkDrawnMediaRow(id) { return row }
        }
        return nil
    }

    private func alpha(_ layer: CALayer, until top: CALayer?) -> Float {
        var value: Float = 1
        var current: CALayer? = layer
        while let layer = current {
            value *= (layer.presentation() ?? layer).opacity
            if layer === top { break }
            current = layer.superlayer
        }
        return value
    }

    private func send(_ kind: Kind, slot: Int32) -> Bool {
        let count = kind == .album ? 2 : 1
        let globals = (0 ..< count).map { Int64(7_790_000 + Int(slot) * 10 + $0) }
        let localMedia = (0 ..< count).compactMap { media(kind, seed: Int64(slot) * 10 + Int64($0), cloud: false) }
        guard localMedia.count == count else { return false }
        let now = Int32(Date().timeIntervalSince1970)
        let flags: StoreMessageFlags = ProcessInfo.processInfo.environment["CHATUPDATE_SENDMEDIA_FAILED"] == "1" ? [.Unsent, .Failed] : [.Unsent]
        var local: [MessageId] = []
        let localMeter = EventMeter()
        let (localSample, drawn) = Sample.take {
            let ids = transact { transaction -> [Int64: MessageId] in
                transaction.addMessages(zip(globals, localMedia).map { global, media in
                    StoreMessage(peerId: peerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: global,
                                 groupingKey: kind == .album ? 7_790_100 + Int64(slot) : nil, threadId: nil, timestamp: now, flags: flags,
                                 tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountId, text: "", attributes: [], media: [media])
                }, location: .Random)
            }
            local = globals.compactMap { ids?[$0] }
            guard local.count == count else { return false }
            return Measure.spin(until: {
                window.displayIfNeeded()
                guard let row = probe(local) else { return false }
                return row.images.count >= count && row.images.allSatisfy(\.filled)
            }, timeout: 20)
        }
        let localCosts = localMeter.finish()
        print("chatupdate event=sendmedia-\(kind.rawValue)-local success=\(drawn) wallMs=\(localSample.wall) mainCPUMs=\(localSample.main) mainMInstr=\(localSample.instructions) \(localCosts.fields)")
        guard local.count == count else {
            print("chatupdate sendmedia kind=\(kind.rawValue) the local message was not stored")
            return false
        }
        Measure.pump(0.4)
        window.displayIfNeeded()
        guard drawn, let before = probe(local) else {
            print("chatupdate sendmedia kind=\(kind.rawValue) the local media row never drew its image images=\(probe(local)?.images.map { "\($0.name):\($0.filled)" } ?? [])")
            return false
        }
        if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/sendmedia-\(kind.rawValue)-local.png") }
        let cloudIds = (0 ..< count).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: cloudBase + slot * 10 + Int32($0)) }
        let cloudMedia = (0 ..< count).compactMap { media(kind, seed: Int64(slot) * 10 + Int64($0), cloud: true) }
        guard cloudMedia.count == count else { return false }
        var committed = false
        var disposable: Disposable?
        defer { disposable?.dispose() }
        let watched = before.images.compactMap(\.layer).map(ObjectIdentifier.init)
        var samples: [Frame] = []
        var reachedCloud = false
        let cloudMeter = EventMeter()
        let (cloudSample, _) = Sample.take {
            disposable = (postbox.transaction { transaction -> Void in
                for (index, id) in local.enumerated() {
                    transaction.updateMessage(id) { message in
                        .update(StoreMessage(id: cloudIds[index], customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey,
                                             threadId: nil, timestamp: message.timestamp + 1, flags: [], tags: message.tags, globalTags: message.globalTags,
                                             localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id, text: message.text,
                                             attributes: message.attributes, media: [cloudMedia[index]]))
                    }
                }
            } |> deliverOnMainQueue).start(completed: { committed = true })
            for index in 0 ..< frames {
                Measure.pump(1.0 / 120)
                window.displayIfNeeded()
                var frame = Frame()
                if let row = probe(cloudIds) ?? probe(local) {
                    frame.found = true
                    frame.rowRecreated = row.row !== before.row
                    frame.images = row.images.count
                    frame.empty = row.images.filter { !$0.filled }.count
                    frame.faded = row.images.filter { image in image.layer.map { alpha($0, until: row.rowLayer) < 0.99 } ?? true }.count
                    frame.layersSwapped = row.images.filter { image in image.layer.map { !watched.contains(ObjectIdentifier($0)) } ?? true }.count
                    if probe(cloudIds) != nil { reachedCloud = true }
                }
                samples.append(frame)
                if let shots, [0, 1, 2, 3, 4, 6, 8, 12, 16, 24, 32].contains(index) {
                    ChatHistoryScene.render(controller.view, to: "\(shots)/sendmedia-\(kind.rawValue)-frame\(index).png")
                }
            }
            return true
        }
        let cloudCosts = cloudMeter.finish()
        Measure.pump(0.5)
        window.displayIfNeeded()
        if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/sendmedia-\(kind.rawValue)-settled.png") }
        let after = probe(cloudIds)
        let missing = samples.filter { !$0.found }.count
        let empty = samples.filter { $0.empty > 0 }.count
        let faded = samples.filter { $0.faded > 0 }.count
        let recreated = samples.filter(\.rowRecreated).count
        let swapped = samples.filter { $0.layersSwapped > 0 }.count
        let settled = after.map { $0.images.count == count && $0.images.allSatisfy(\.filled) } ?? false
        let passed = committed && reachedCloud && settled && missing == 0 && empty == 0 && faded == 0 && recreated == 0
        print("chatupdate event=sendmedia-\(kind.rawValue)-cloud success=\(passed) wallMs=\(cloudSample.wall) mainCPUMs=\(cloudSample.main) mainMInstr=\(cloudSample.instructions) \(cloudCosts.fields) frames=\(samples.count)")
        print("chatupdate sendmedia kind=\(kind.rawValue) success=\(passed) frames=\(samples.count) committed=\(committed) reachedCloud=\(reachedCloud) settled=\(settled) missingFrames=\(missing) emptyImageFrames=\(empty) fadedImageFrames=\(faded) rowRecreatedFrames=\(recreated) imageLayerSwapFrames=\(swapped) before=\(before.images.map(\.name)) after=\(after?.images.map(\.name) ?? [])")
        print("chatupdate sendmedia kind=\(kind.rawValue) timeline=\(samples.map { $0.found ? "\($0.empty)\($0.faded > 0 ? "f" : "")\($0.rowRecreated ? "r" : "")\($0.layersSwapped > 0 ? "s" : "")" : "-" }.joined(separator: ","))")
        fflush(stdout)
        return passed
    }
    private func statusSample(_ ids: [MessageId], watched: inout Set<ObjectIdentifier>?) -> String {
        for id in ids {
            guard let row = controller.benchmarkStatusRow(id) else { continue }
            let alphas = row.images.map { image in image.layer.map { alpha($0, until: row.rowLayer) } ?? -1 }
            let scales = row.images.map { image -> CGFloat in
                guard let layer = image.layer else { return -1 }
                return ((layer.presentation() ?? layer).transform).m11
            }
            let ids = Set(row.images.compactMap(\.layer).map(ObjectIdentifier.init))
            var swapped = 0
            if let previous = watched { swapped = ids.subtracting(previous).count }
            watched = ids
            let sizes = row.images.map { image -> String in image.layer.map { String(format: "%.0fx%.0f@%.0f,%.0f", $0.bounds.width, $0.bounds.height, $0.position.x, $0.position.y) } ?? "?" }
            let shown = zip(zip(alphas, scales), sizes).map { String(format: "%.2f/%.2f ", $0.0, $0.1) + $1 }.joined(separator: " ")
            return "\(row.images.count)[\(shown)]\(swapped > 0 ? "+new\(swapped)" : "")"
        }
        return "-"
    }

    private func sendText(slot: Int32) -> Bool {
        let global = Int64(7_791_000 + Int(slot))
        let now = Int32(Date().timeIntervalSince1970)
        let ids = transact { transaction -> [Int64: MessageId] in
            transaction.addMessages([StoreMessage(peerId: peerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: global,
                                                  groupingKey: nil, threadId: nil, timestamp: now, flags: [.Unsent], tags: [], globalTags: [], localTags: [],
                                                  forwardInfo: nil, authorId: accountId, text: "test", attributes: [], media: [])], location: .Random)
        }
        guard let local = ids?[global] else { print("chatupdate sendtext not stored"); return false }
        guard Measure.spin(until: { window.displayIfNeeded(); return controller.benchmarkStatusRow(local) != nil }, timeout: 20) else {
            print("chatupdate sendtext row never appeared"); return false
        }
        Measure.pump(0.4)
        window.displayIfNeeded()
        let cloud = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: cloudBase + 900 + slot)
        var watched: Set<ObjectIdentifier>?
        func phase(_ name: String, _ ids: [MessageId], _ body: @escaping (Transaction) -> Void) {
            let disposable = (postbox.transaction { body($0) } |> deliverOnMainQueue).start()
            defer { disposable.dispose() }
            var line: [String] = []
            for _ in 0 ..< 40 {
                Measure.pump(1.0 / 120)
                window.displayIfNeeded()
                line.append(statusSample(ids, watched: &watched))
            }
            print("chatupdate sendtext phase=\(name) " + line.joined(separator: ","))
            if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/sendtext-\(name).png") }
        }
        print("chatupdate sendtext phase=local " + statusSample([local], watched: &watched))
        let twoStep = ProcessInfo.processInfo.environment["CHATUPDATE_SENDTEXT_TWOSTEP"] == "1"
        if twoStep {
            phase("flags", [local]) { transaction in
                transaction.updateMessage(local) { message in
                    .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: nil, threadId: nil,
                                         timestamp: message.timestamp, flags: [], tags: message.tags, globalTags: message.globalTags, localTags: message.localTags,
                                         forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: []))
                }
            }
        }
        phase("cloud", [cloud, local]) { transaction in
            transaction.updateMessage(local) { message in
                .update(StoreMessage(id: cloud, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: nil, threadId: nil,
                                     timestamp: message.timestamp + 1, flags: [], tags: message.tags, globalTags: message.globalTags, localTags: message.localTags,
                                     forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: []))
            }
        }
        phase("touch", [cloud]) { transaction in
            transaction.updateMessage(cloud) { message in
                .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: nil, threadId: nil,
                                     timestamp: message.timestamp, flags: [], tags: message.tags, globalTags: message.globalTags, localTags: message.localTags,
                                     forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes + [ViewCountMessageAttribute(count: 1)], media: []))
            }
        }
        phase("read", [cloud]) { transaction in
            transaction.applyOutgoingReadMaxId(cloud)
        }
        return true
    }
}
