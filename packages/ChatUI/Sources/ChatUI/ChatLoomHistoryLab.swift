#if DEBUG
import Cocoa
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import LocalAnimations
import ChatHistoryModel
import ChatModeTypes
import LoomCore

private final class ChatLoomHistoryLabHost: ViewController {
    let chat: ViewController

    init(_ chat: ViewController) {
        self.chat = chat
        super.init()
        bar = NavigationBarStyle(height: 0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        chat.navigationController = navigationController
        chat.view.frame = view.bounds
        chat.view.autoresizingMask = [.width, .height]
        view.addSubview(chat.view)
        readyOnce()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        chat.navigationController = navigationController
        chat.viewWillAppear(animated)
    }
}

@objc(LoomLabScene_chat_history) public final class ChatLoomHistoryLab: NSObject {
    @objc public var context: AnyObject? {
        didSet { seed() }
    }
    @objc public var variant: String = "list"
    @objc public let variants: [String] = ["list", "list-jump", "list-scrolled", "list-arrive", "list-arrive-bottom", "list-group", "list-group-scrolled", "list-delete", "list-edit", "list-select", "list-older", "list-goto", "list-group-select", "list-date-edge", "list-date-under", "list-down", "list-paged", "list-unread-channel-pinned", "list-unread-channel", "list-unread-megagroup", "list-unread-last", "list-media-flight", "list-photo-flight"]
    private var isGroup: Bool { variant.contains("group") }
    private var mode: String {
        let mode = String(variant.dropFirst(4)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return mode.hasPrefix("group") ? String(mode.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "-")) : mode
    }
    @objc public let width: Double = 600
    @objc public let height: Double = 800
    @objc public let navigation: Double = 1
    @objc public var settle: Double {
        if mode == "paged" { return 2.5 + 2 * ChatLoomHistoryLab.pagedProbeDuration }
        if mode == "photo-flight" { return 3.5 }
        return mode == "media-flight" ? 3 : 2.5
    }

    static let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_090))
    static let otherId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_091))
    static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_092))
    static let pagedId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_097))
    static let pagedCount: Int32 = 600
    static let memberIds = (0 ..< 3).map { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_093 + Int64($0))) }
    static let count: Int32 = 80

    private func seed() {
        guard let context = context as? any AccountContextProtocol else { return }
        let selfId = context.peerId
        let semaphore = DispatchSemaphore(value: 0)
        _ = context.account.postbox.transaction { transaction -> Void in
            ChatLoomHistoryLab.populate(transaction, selfId: selfId)
            ChatLoomHistoryLab.populateGroup(transaction, selfId: selfId)
            ChatLoomHistoryLab.populatePaged(transaction, selfId: selfId)
            for unread in UnreadChat.allCases {
                ChatLoomHistoryLab.populateUnread(transaction, chat: unread, selfId: selfId)
            }
            ChatLoomHistoryLab.dropArrivals(transaction)
        }.start(completed: {
            semaphore.signal()
        })
        _ = semaphore.wait(timeout: .now() + 5)
    }

    private static func user(_ id: PeerId, _ first: String, _ last: String) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func text(_ i: Int32) -> String {
        switch i % 9 {
        case 0: return "Short \(i)"
        case 1: return "Message \(i): a longer line of text that wraps onto a second line inside the bubble so the height differs from its neighbours."
        case 2: return "👍"
        case 3: return "Line one of \(i)\nLine two\nLine three"
        case 4: return "Link https://telegram.org in message \(i)"
        case 5: return "Reply \(i)"
        case 6: return "Forwarded \(i)"
        case 7: return "Outgoing \(i) with a few more words"
        default: return "Text \(i)"
        }
    }

    private static func dropArrivals(_ transaction: Transaction) {
        var ids: [MessageId] = []
        for i in count + 1 ... count + 20 {
            let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: i)
            if transaction.getMessage(id) != nil { ids.append(id) }
        }
        if !ids.isEmpty { transaction.deleteMessages(ids, forEachMedia: nil) }
    }

    private static func arrive(_ context: any AccountContextProtocol, index: Int32) {
        let selfId = context.peerId
        _ = context.account.postbox.transaction { transaction -> Void in
            let i = count + index
            let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: i)
            guard transaction.getMessage(id) == nil else { return }
            let outgoing = index % 2 == 0
            let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000 + i * 3 * 3600, flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: outgoing ? selfId : peerId, text: text(i), attributes: [], media: [])
            _ = transaction.addMessages([message], location: .UpperHistoryBlock)
        }.start()
    }

    static func presentedMinY(_ view: NSView) -> CGFloat? {
        guard let root = view.window?.contentView?.layer, let layer = view.layer else { return nil }
        return presentedMinY(layer, in: root)
    }

    private static func presentedMinY(_ layer: CALayer, in root: CALayer, requireCommitted: Bool = false) -> CGFloat? {
        var layer = layer
        var y: CGFloat = 0
        while layer !== root {
            guard let superlayer = layer.superlayer else { return nil }
            let presentation = layer.presentation()
            let parentPresentation = superlayer.presentation()
            let p = presentation ?? layer
            let origin = p.position.y - p.anchorPoint.y * p.bounds.height
            let parentOrigin = (parentPresentation ?? superlayer).bounds.minY
            if requireCommitted {
                let modelOrigin = layer.position.y - layer.anchorPoint.y * layer.bounds.height
                if (layer.animationKeys() ?? []).isEmpty,
                   presentation == nil || abs(origin - modelOrigin) > 0.5 { return nil }
                if (superlayer.animationKeys() ?? []).isEmpty,
                   abs(parentOrigin - superlayer.bounds.minY) > 0.5 { return nil }
            }
            y += origin - parentOrigin
            layer = superlayer
        }
        return y.isFinite ? y : nil
    }

    private static func probe(_ table: ChatHistoryViewport, ids: [Int32]) -> [Int32: CGFloat] {
        var result: [Int32: CGFloat] = [:]
        table.enumerateItems { item in
            if let item = (item as? ChatHistoryMessageRow), let id = item.message?.id.id, ids.contains(id), let view = table.viewNecessary(at: item.index), view.window != nil, !view.isHidden, let y = presentedMinY(view) {
                result[id] = y
            }
            return true
        }
        return result
    }

    private static func tableBottom(_ table: ChatHistoryViewport) -> CGFloat {
        return -table.contentInsets.bottom
    }

    private static func showsFlightArtwork(_ layer: CALayer, decoded: Bool = false, at point: CGPoint? = nil) -> Bool {
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let displayed = layer.presentation(),
              let pixel = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let data = pixel.data else { return false }
        let sample = point ?? CGPoint(x: displayed.bounds.width * 0.2, y: displayed.bounds.midY)
        pixel.translateBy(x: 0.5 - sample.x, y: 0.5 - sample.y)
        displayed.render(in: pixel)
        let rgb = data.assumingMemoryBound(to: UInt8.self)
        let channel = decoded ? 1 : 0
        return rgb[3] > 240 && Int(rgb[channel]) > Int(rgb[2]) + 70 && (!decoded || Int(rgb[1]) > Int(rgb[0]) + 70)
    }

    private static func decodedFlightArtwork() -> CGImage? {
        let format = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let bitmap = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format) else { return nil }
        bitmap.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return bitmap.makeImage()
    }

    private static func flightImage(in row: Element?) -> CALayer? {
        var image: CALayer?
        row?.forEachDescendant { child in
            if image == nil, child.kind == .image, child.style.image.hasPrefix(ChatLoomVisualStore.prefix) {
                image = child.renderObject as? CALayer
            }
        }
        return image
    }

    private static func flightUpload(in row: Element?) -> (progress: Double, layer: CALayer)? {
        var upload: (Double, CALayer)?
        row?.forEachDescendant { child in
            if child.kind == .radialProgress, child.style.text == "fetching",
               let progress = child.style.progress, let layer = child.renderObject as? CALayer {
                upload = (progress, layer)
            }
        }
        return upload
    }

    private static func visibleFlightLayer(_ layer: CALayer, reaches parent: CALayer) -> Bool {
        var current: CALayer? = layer
        while let layer = current {
            guard let displayed = layer.presentation(), displayed.opacity > 0, !displayed.isHidden, !displayed.bounds.isEmpty else { return false }
            if layer === parent { return true }
            current = layer.superlayer
        }
        return false
    }

    private static func hasRoundedFlightArtwork(_ image: CALayer) -> Bool {
        let hasMask = image.presentation()?.sublayers?.contains { layer in
            guard let mask = layer.mask as? CAShapeLayer, let path = mask.path else { return false }
            let bounds = mask.bounds
            return path.contains(CGPoint(x: bounds.midX, y: bounds.midY))
                && !path.contains(CGPoint(x: bounds.minX + 0.5, y: bounds.minY + 0.5))
        } ?? false
        return hasMask && !showsFlightArtwork(image, at: CGPoint(x: 0.5, y: 0.5))
    }

    private static func probeMediaFlight<C: AccountContextProtocol>(_ controller: ChatController<C>, context: C, photo: Bool) {
        let report = "chat-media-flight.txt"
        guard let content = controller.view.window?.contentView, let flight = controller.chatInteraction.mediaSendFlight,
              let presentation = controller.genericView.chatTheme,
              let data = LocalAnimatedSticker.duck_empty.data else {
            write(["FAIL could not prepare the sticker flight"], report)
            return
        }
        let postbox = context.account.postbox
        let media: Media
        if photo {
            media = ChatLoomDrawnVisualCorpus.photo(900_001, family: .photo)
        } else {
            let resource = LocalFileMediaResource(fileId: 9_101)
            media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_101), partialReference: nil, resource: resource,
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil,
                                      attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated,
                                                   .FileName(fileName: "sticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512))],
                                      alternativeRepresentations: [])
            postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
        }
        let history = controller.genericView.history
        controller.historyState = controller.historyState.withUpdatedStateOfHistory(true)
        history.setClipOrigin(.zero, cancel: true)
        let initialOffset = history.documentOffset.y
        let pickerCell = View(frame: NSRect(x: 30, y: 60, width: 42, height: 42))
        pickerCell.backgroundColor = .systemOrange
        content.addSubview(pickerCell)
        guard let source = ChatMediaSendFlightSource(view: pickerCell, rect: pickerCell.bounds, sourceLayer: pickerCell.layer), source.snapshot != nil else {
            pickerCell.removeFromSuperview()
            write(["FAIL no source snapshot"], report)
            return
        }
        let contentCount = content.subviews.count
        flight.launch(source, mediaId: photo ? nil : media.id)
        let parked = content.subviews.count > contentCount

        func entry(_ id: Int32, text: String, media: [Media], sent: Bool = false) -> ChatHistoryEntry {
            let author = user(context.peerId, "Lab", "Account")
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[author.id] = author
            peers[peerId] = user(peerId, "History", "Lab")
            let namespace = sent ? Namespaces.Message.Cloud : Namespaces.Message.Local
            let message = Message(stableId: UInt32(id), stableVersion: sent ? 1 : 0, id: MessageId(peerId: peerId, namespace: namespace, id: id),
                                  globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 + count * 3 * 3600 + id,
                                  flags: sent ? [] : [.Unsent], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author,
                                  text: text, attributes: [], media: media, peers: peers, associatedMessages: SimpleDictionary(),
                                  associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            return .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        let size = history.frame.size
        let outgoing = entry(9_101, text: "", media: [media])
        let destination: HostedRowItem?
        if photo {
            destination = ChatCompactMediaItem.make(size, entry: outgoing, interaction: controller.chatInteraction, presentation: presentation)
        } else {
            destination = ChatCompactStickerItem.make(size, entry: outgoing, interaction: controller.chatInteraction, presentation: presentation)
        }
        guard let unrelated = ChatCompactTextItem(size, entry: entry(9_100, text: "Unrelated outgoing message", media: []),
                                                   interaction: controller.chatInteraction, presentation: presentation, channelCommentButton: nil),
              let destination else {
            flight.cancel()
            pickerCell.removeFromSuperview()
            write(["FAIL could not make the outgoing rows"], report)
            return
        }
        func insert(_ item: HostedRowItem) {
            _ = item.makeSize(size.width, oldWidth: 0)
            let index = history.firstItem?.stableId == AnyHashable(ChatHistoryEntryId.bottom) ? 1 : 0
            history.merge(with: ChatHistoryTransition(deleted: [], inserted: [(index, item)], updated: [], animated: false, state: .none(nil)))
            flight.tableDidUpdate()
        }
        let progress = ValuePromise<Float?>(0.12)
        (destination as? ChatCompactMediaItem)?.visualLayout?.cells.first?.parameters.getUpdatingMediaProgress = { _ in progress.get() }
        func rowElement() -> Element? {
            guard let list = controller.genericView.loomHistoryList?.list, let key = list.drawnKey(for: destination) else { return nil }
            return list.realizedRowElement(key: key)
        }
        var acknowledged = false
        insert(unrelated)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { insert(destination) }
        if photo {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.29) { progress.set(0.62) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.04) {
                guard let layer = flightImage(in: rowElement()), let bitmap = decodedFlightArtwork() else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.contents = bitmap
                CATransaction.commit()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.45) {
                guard let index = history.item(stableId: destination.stableId)?.index,
                      let sent = ChatCompactMediaItem.make(size, entry: entry(9_101, text: "", media: [media], sent: true),
                                                           interaction: controller.chatInteraction, presentation: presentation) else { return }
                if let resource = (media as? TelegramMediaImage)?.representations.first?.resource,
                   let bitmap = decodedFlightArtwork(),
                   let bytes = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:]) {
                    postbox.mediaBox.storeResourceData(resource.id, data: bytes, synchronous: true)
                }
                _ = sent.makeSize(size.width, oldWidth: 0)
                history.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(index, sent)], animated: false, state: .none(nil)))
                flight.tableDidUpdate()
                acknowledged = history.item(stableId: sent.stableId) === sent && sent.message?.id.namespace == Namespaces.Message.Cloud
            }
        }
        var frames: [CGFloat] = []
        var overlay: CALayer?
        var prematureFlight = false
        var startsAtSource = false
        var droppedArtwork = false
        var artworkSamples = 0
        var roundedSamples = 0
        var bridged = false
        var revealedBeforeTimeout = false
        var startingUpload = false
        var advancingUpload = false
        var landedUpload = false
        var photoVisible = false
        let lastStep = photo ? 98 : 55
        for step in 0 ... lastStep {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.02) { [weak controller, weak content] in
                guard let controller, let content else { return }
                let moving = content.subviews.lazy.compactMap { view -> (NSView, CALayer)? in
                    guard let layer = view.layer?.sublayers?.first(where: { $0.animation(forKey: "mediaFlightY") != nil }) else { return nil }
                    return (view, layer)
                }.first
                let hasMedia = controller.genericView.history.visibleItems().contains { item, _, _ in item.stableId == destination.stableId }
                if let (host, layer) = moving {
                    overlay = layer
                    prematureFlight = prematureFlight || !hasMedia
                    if let x = (layer.animation(forKey: "mediaFlightX") as? CABasicAnimation)?.fromValue as? NSValue,
                       let y = (layer.animation(forKey: "mediaFlightY") as? CASpringAnimation)?.fromValue as? NSValue {
                        let sourceFrame = host.convert(pickerCell.bounds, from: pickerCell)
                        let dx: CGFloat = layer.position.x + x.pointValue.x - sourceFrame.midX
                        let dy: CGFloat = layer.position.y + y.pointValue.y - sourceFrame.midY
                        startsAtSource = abs(dx) < 1 && abs(dy) < 1
                    }
                    if layer.animation(forKey: "mediaFlightX") != nil, let x = layer.presentation()?.position.x { frames.append(x) }
                }
                let row = photo ? rowElement() : nil
                let upload = photo ? flightUpload(in: row) : nil
                if photo, step >= 14, step <= 49 {
                    let image = flightImage(in: row)
                    let artworkVisible = image.map { showsFlightArtwork($0) } ?? false
                    artworkSamples += 1
                    if let image, hasRoundedFlightArtwork(image) { roundedSamples += 1 }
                    droppedArtwork = droppedArtwork || !artworkVisible
                    if moving == nil, let overlay, overlay.superlayer == nil { bridged = bridged || artworkVisible }
                }
                if let upload, let overlay {
                    let movingWithRow = moving != nil && visibleFlightLayer(upload.layer, reaches: overlay)
                    startingUpload = startingUpload || (movingWithRow && abs(upload.progress - 0.12) < 0.01)
                    advancingUpload = advancingUpload || (movingWithRow && abs(upload.progress - 0.62) < 0.01)
                    if overlay.superlayer == nil, let root = controller.genericView.loomHistoryList?.list.drawnRoot?.layer {
                        landedUpload = landedUpload || (abs(upload.progress - 0.62) < 0.01 && visibleFlightLayer(upload.layer, reaches: root))
                    }
                }
                if photo, step == 68 {
                    photoVisible = flightImage(in: row).map { showsFlightArtwork($0, decoded: true) } ?? false
                    revealedBeforeTimeout = overlay?.superlayer == nil && photoVisible
                }
                guard step == lastStep else { return }
                let list = controller.genericView.loomHistoryList?.list
                let key = list?.drawnKey(for: destination)
                let element = key.flatMap { list?.realizedRowElement(key: $0) }
                let layers = element.map { ChatLoomHistoryRowMotion.renderLayers(in: $0) } ?? []
                let overlayRemoved = overlay != nil && overlay?.superlayer == nil
                let sourceRestored = pickerCell.layer?.animation(forKey: "mediaSendFlight.conceal") == nil
                let destinationRestored = !layers.isEmpty && layers.allSatisfy { $0.animation(forKey: "mediaSendFlight.conceal") == nil }
                let landed = overlayRemoved && sourceRestored && destinationRestored && hasMedia
                pickerCell.removeFromSuperview()
                let maxX = frames.max() ?? 0
                let minX = frames.min() ?? 0
                let travel = maxX - minX
                let artworkContinuous = !photo || (artworkSamples >= 20 && roundedSamples == artworkSamples && !droppedArtwork && bridged && revealedBeforeTimeout && photoVisible)
                let uploadContinuous = !photo || (startingUpload && advancingUpload && landedUpload && acknowledged && upload == nil)
                let passed = !prematureFlight && startsAtSource && travel > 20 && landed && artworkContinuous && uploadContinuous
                let status = passed ? "PASS" : "FAIL"
                write(["\(status) parked=\(parked) source=\(startsAtSource) early=\(prematureFlight) frames=\(frames.count) travel=\(travel)",
                       "landed=\(landed) media=\(hasMedia) layers=\(layers.count) initialOffset=\(initialOffset) finalOffset=\(controller.genericView.history.documentOffset.y)",
                       "artworkSamples=\(artworkSamples) roundedSamples=\(roundedSamples) droppedArtwork=\(droppedArtwork) bridged=\(bridged)",
                       "revealedBeforeTimeout=\(revealedBeforeTimeout) photoVisible=\(photoVisible)",
                       "startingUpload=\(startingUpload) advancingUpload=\(advancingUpload) landedUpload=\(landedUpload) acknowledged=\(acknowledged) finalUpload=\(upload?.progress.description ?? "none")"], report)
            }
        }
    }

    private static func position<C: AccountContextProtocol>(_ controller: ChatController<C>?) -> String {
        guard let controller else { return "-" }
        let table = controller.genericView.history
        var line = String(format: "table %.1f", table.clipBounds.minY - tableBottom(table))
        if let scroll = controller.genericView.loomHistoryList?.list.scrollElement {
            let distance = scroll.maxScrollOffset - scroll.scrollOffset.y
            line += String(format: " loom %.1f", distance)
        }
        return line
    }

    private static func write(_ lines: [String], _ name: String) {
        guard let out = ProcessInfo.processInfo.environment["TG_LOOM_LAB"] else { return }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(toFile: out + "/" + name, atomically: true, encoding: .utf8)
    }

    private static func textPoint(_ table: ChatHistoryViewport) -> NSPoint? {
        let frame = table.view.convert(table.view.bounds, to: nil).insetBy(dx: 0, dy: 120)
        let range = table.visibleRows()
        guard range.length > 0 else { return nil }
        let middle = range.location + range.length / 2
        let order = (0 ..< range.length).map { k in middle + (k % 2 == 0 ? k / 2 : -(k + 1) / 2) }
        for index in order where index >= range.location && index < range.location + range.length {
            guard let item = (table.item(at: index) as? ChatHistoryMessageRow), (item.message?.text.count ?? 0) > 20, let view = table.viewNecessary(at: index) else { continue }
            for y in stride(from: view.bounds.minY + 4, to: view.bounds.maxY - 4, by: 3) {
                for x in stride(from: view.bounds.minX + 40, to: view.bounds.maxX - 40, by: 6) {
                    let point = view.convert(NSMakePoint(x, y), to: nil)
                    if frame.contains(point), item.canMultiselectTextIn(point) {
                        return point
                    }
                }
            }
        }
        return nil
    }

    private static func selectProbe<C: AccountContextProtocol>(_ controller: ChatController<C>?, side: String) {
        guard let controller, let window = controller.view.window else { return }
        let table = controller.genericView.history
        var lines: [String] = []
        guard let start = textPoint(table) ?? Optional(NSMakePoint(table.view.convert(table.view.bounds, to: nil).midX, table.view.convert(table.view.bounds, to: nil).midY)) else {
            write(["FAIL no selectable text point"], "chat-history-select-\(side).txt")
            return
        }
        lines.append(String(format: "start %.1f,%.1f %@", start.x, start.y, position(controller)))
        let frame = table.view.convert(table.view.bounds, to: nil)
        var inside: [CGFloat] = []
        var steps: [CGFloat] = []
        var previous: CGFloat = 0
        guard let source: ChatSelectTextSource = controller.genericView.loomHistoryList else { return }
        func event(_ point: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: .leftMouseDragged, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        inside = []
        for dy in [CGFloat(-6), -20, -60, 40, 90] {
            let point = NSMakePoint(start.x + 3, max(frame.minY + 20, min(frame.maxY - 20, start.y + dy)))
            if let e = event(point) { source.selectionAutoscroll(with: e) }
            inside.append(table.clipBounds.minY)
            lines.append(String(format: "source inside %.1f %@", point.y, position(controller)))
        }
        steps = []
        previous = table.clipBounds.minY
        for over in [CGFloat(10), 10, 10, 30, 30, -10, -10] {
            let point = NSMakePoint(start.x + 3, over > 0 ? frame.maxY + over : frame.minY + over)
            if let e = event(point) { source.selectionAutoscroll(with: e) }
            let now = table.clipBounds.minY
            steps.append(now - previous)
            previous = now
            lines.append(String(format: "source %@ %.0f step %.1f %@", over > 0 ? "above" : "below", abs(over), steps.last!, position(controller)))
        }
        let insideMove = (inside.max() ?? 0) - (inside.min() ?? 0)
        lines.append(String(format: "selection source: inside move %.1f; edge steps %@", insideMove, steps.map { String(format: "%.1f", $0) }.joined(separator: " ")))
        write(lines, "chat-history-select-\(side).txt")
    }

    private static func rowAnchor(_ table: ChatHistoryViewport, at index: Int, item: HostedRowItem, list: ChatLoomHistoryList?) -> (layer: CALayer, offset: CGFloat)? {
        if let view = table.viewNecessary(at: index), view.window != nil, !view.isHidden, let layer = view.layer {
            return (layer, 0)
        }
        return list?.labRowAnchor(for: item)
    }

    private static func visibleRows(_ table: ChatHistoryViewport, list: ChatLoomHistoryList? = nil, requireCommitted: Bool = false) -> [Int32: CGFloat] {
        guard let root = table.view.window?.contentView?.layer else { return [:] }
        var result: [Int32: CGFloat] = [:]
        let range = table.visibleRows(400)
        for index in range.location ..< range.location + range.length {
            if let item = (table.item(at: index) as? ChatHistoryMessageRow), let id = item.message?.id.id,
               let anchor = rowAnchor(table, at: index, item: item, list: list),
               let y = presentedMinY(anchor.layer, in: root, requireCommitted: requireCommitted) {
                result[id] = y + anchor.offset
            }
        }
        return result
    }

    private static func detail(_ table: ChatHistoryViewport) -> String {
        var parts: [String] = []
        let range = table.visibleRows(400)
        for index in range.location ..< range.location + range.length {
            guard let item = (table.item(at: index) as? ChatHistoryMessageRow), let id = item.message?.id.id, let view = table.viewNecessary(at: index), view.window != nil, !view.isHidden else { continue }
            let document = view.superview
            let layer = document?.layer
            let p = layer?.presentation()
            let anchor = layer?.superlayer
            let keys = (layer?.animationKeys() ?? []).joined(separator: ",")
            parts.append(String(format: "%d:f%.0f d%.0f/%.0f dl%.0f/%.0f [%@] a%.0f/%.0f %@ y%.0f", id, view.frame.minY, document?.frame.minY ?? -1, document?.frame.height ?? -1, layer?.position.y ?? -1, p?.position.y ?? -1, keys, anchor?.position.y ?? -1, anchor?.presentation()?.position.y ?? -1, anchor.map { String(describing: type(of: $0)) } ?? "nil", presentedMinY(view) ?? -1))
            var hidden = false
            var opacity: Float = 1
            var l: CALayer? = view.layer
            while let x = l {
                let pr = x.presentation() ?? x
                if pr.isHidden { hidden = true }
                opacity = min(opacity, pr.opacity)
                l = x.superlayer
            }
            var v: NSView? = view
            var viewHidden = false
            while let x = v { if x.isHidden || x.alphaValue == 0 { viewHidden = true }; v = x.superview }
            parts.append(String(format: "committed-hidden %d opacity %.2f view-hidden %d", hidden ? 1 : 0, opacity, viewHidden ? 1 : 0))
            if parts.count >= 3 { break }
        }
        return parts.joined(separator: " ")
    }

    private static func sample<C: AccountContextProtocol>(_ controller: ChatController<C>, side: String, name: String, from: Double, until: Double, every: Double = 0) {
        var samples: [(Double, String, [Int32: CGFloat])] = []
        let start = CACurrentMediaTime()
        let detailed = ProcessInfo.processInfo.environment["TG_LOOM_LAB_OPEN_DETAIL"] != nil
        var observer: CFRunLoopObserver?
        let take: () -> Void = { [weak controller] in
            guard let controller, controller.view.window != nil else { return }
            let t = CACurrentMediaTime() - start
            guard t >= from else { return }
            let list = controller.genericView.loomHistoryList?.list
            let rows = visibleRows(controller.genericView.history, list: list, requireCommitted: !detailed)
            if !rows.isEmpty {
                var pos = position(controller)
                if detailed, samples.count < 2 {
                    pos += " | " + detail(controller.genericView.history)
                }
                samples.append((t, pos, rows))
            }
        }
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 3_000_000) { _, _ in take() }
        if let observer { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
        var awoken: CFRunLoopObserver?
        if detailed {
            awoken = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { [weak controller] _, _ in
                guard let controller, controller.view.window != nil, samples.count <= 2 else { return }
                let t = CACurrentMediaTime() - start
                let rows = visibleRows(controller.genericView.history, list: controller.genericView.loomHistoryList?.list)
                if !rows.isEmpty { samples.append((t, "after-waiting " + position(controller) + " | " + detail(controller.genericView.history), rows)) }
            }
            if let awoken { CFRunLoopAddObserver(CFRunLoopGetMain(), awoken, .commonModes) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + until) { [weak controller] in
            if let observer { CFRunLoopObserverInvalidate(observer) }
            if let awoken { CFRunLoopObserverInvalidate(awoken) }
            guard let final = samples.last else {
                var lines = ["FAIL no samples"]
                if let controller, controller.view.window != nil {
                    let table = controller.genericView.history
                    let list = controller.genericView.loomHistoryList?.list
                    lines.append("visible range \(table.visibleRows(400).length), rows with layer geometry \(visibleRows(table, list: list).count)")
                }
                write(lines, "chat-history-\(name)-\(side).txt")
                return
            }
            var lines: [String] = []
            var worst: CGFloat = 0
            var jumps = 0
            var previous: [Int32: CGFloat]?
            for (t, pos, rows) in samples {
                let common = rows.keys.filter { final.2[$0] != nil }
                let deviation = common.map { abs(rows[$0]! - final.2[$0]!) }.max() ?? .infinity
                var step: CGFloat = 0
                if let previous {
                    step = rows.keys.filter { previous[$0] != nil }.map { abs(rows[$0]! - previous[$0]!) }.max() ?? 0
                }
                if step > 0.5 { jumps += 1 }
                worst = max(worst, deviation.isFinite ? deviation : 10_000)
                previous = rows
                lines.append(String(format: "t+%.3f %@ rows %d off-final %.1f step %.1f", t, pos, rows.count, deviation.isFinite ? deviation : -1, step))
            }
            lines.append(String(format: "samples %d, worst distance from the final position %.1f, frames that moved %d", samples.count, worst, jumps))
            write(lines, "chat-history-\(name)-\(side).txt")
        }
    }

    private static func gotoProbe<C: AccountContextProtocol>(_ controller: ChatController<C>?, side: String) {
        guard let controller else { return }
        let table = controller.genericView.history
        var target: HostedRowItem?
        table.enumerateItems { item in
            if let item = (item as? ChatHistoryMessageRow), item.message?.id.id == 50 {
                target = item
                return false
            }
            return true
        }
        guard let target else {
            write(["FAIL message 50 is not loaded"], "chat-history-goto-\(side).txt")
            return
        }
        let id = target.stableId
        var completed: Bool?
        table.scroll(to: .center(id: id, innerId: nil, animated: true, focus: .init(focus: false), inset: 0), inset: NSEdgeInsets(), completion: { completed = $0 })
        let during = table.isAnimateScrolling
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak table] in
            guard let table, let item = table.item(stableId: id), let view = table.viewNecessary(at: item.index), let y = presentedMinY(view), let window = table.view.window else {
                write(["FAIL target row has no view"], "chat-history-goto-\(side).txt")
                return
            }
            let frame = table.view.convert(table.view.bounds, to: nil)
            let windowY = window.contentView.map { $0.frame.height - y - view.frame.height } ?? 0
            let center = windowY + view.frame.height / 2 - frame.minY
            _ = (y, center)
            write([String(format: "target 50 height %.1f table height %.1f animating-at-start %d completed %@ %@", view.frame.height, frame.height, during ? 1 : 0, completed.map { $0 ? "true" : "false" } ?? "nil", position(controller))], "chat-history-goto-\(side).txt")
        }
    }

    private static func populate(_ transaction: Transaction, selfId: PeerId) {
        if transaction.getPeer(peerId) != nil, transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Cloud) != nil {
            return
        }
        transaction.updatePeersInternal([user(peerId, "History", "Lab"), user(otherId, "Forward", "Source")], update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        var messages: [StoreMessage] = []
        let base: Int32 = 1_700_000_000
        for i in 1 ... count {
            let timestamp = base + i * 3 * 3600
            let outgoing = i % 3 == 0 || i % 9 == 7
            var attributes: [MessageAttribute] = []
            var forwardInfo: StoreMessageForwardInfo?
            var media: [Media] = []
            var text = text(i)
            if i % 9 == 5, i > 1 {
                attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: i - 1), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
            }
            if i % 9 == 6 {
                forwardInfo = StoreMessageForwardInfo(authorId: otherId, sourceId: nil, sourceMessageId: nil, date: base, authorSignature: nil, psaType: nil, flags: [])
            }
            if i % 9 == 4 {
                let range = (text as NSString).range(of: "https://telegram.org")
                attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range.location ..< range.location + range.length, type: .Url)]))
            }
            if i % 11 == 0 {
                attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil)], recentPeers: [], topPeers: []))
            }
            if i % 17 == 0 {
                media = [TelegramMediaAction(action: .historyScreenshot)]
                text = ""
            }
            messages.append(StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: i), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: outgoing ? selfId : peerId, text: text, attributes: attributes, media: media))
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 60, maxOutgoingReadId: count, maxKnownId: count, count: 14, markedUnread: false)]])
        transaction.removeHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    private static func populatePaged(_ transaction: Transaction, selfId: PeerId) {
        if transaction.getPeer(pagedId) != nil, transaction.getTopPeerMessageId(peerId: pagedId, namespace: Namespaces.Message.Cloud) != nil {
            return
        }
        transaction.updatePeersInternal([user(pagedId, "Paged", "History"), user(otherId, "Forward", "Source")], update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(pagedId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        var messages: [StoreMessage] = []
        let base: Int32 = 1_600_000_000
        for i in 1 ... pagedCount {
            let outgoing = i % 3 == 0 || i % 9 == 7
            var attributes: [MessageAttribute] = []
            var forwardInfo: StoreMessageForwardInfo?
            if i % 9 == 5, i > 1 {
                attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: pagedId, namespace: Namespaces.Message.Cloud, id: i - 1), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
            }
            if i % 9 == 6 {
                forwardInfo = StoreMessageForwardInfo(authorId: otherId, sourceId: nil, sourceMessageId: nil, date: base, authorSignature: nil, psaType: nil, flags: [])
            }
            if i % 11 == 0 {
                attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil)], recentPeers: [], topPeers: []))
            }
            messages.append(StoreMessage(id: MessageId(peerId: pagedId, namespace: Namespaces.Message.Cloud, id: i), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: base + i * 2 * 3600, flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: outgoing ? selfId : pagedId, text: text(i), attributes: attributes, media: []))
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.resetIncomingReadStates([pagedId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: pagedCount, maxOutgoingReadId: pagedCount, maxKnownId: pagedCount, count: 0, markedUnread: false)]])
        transaction.removeHole(peerId: pagedId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    private final class PagedSent: @unchecked Sendable {
        private let lock = NSLock()
        private var total: CGFloat = 0
        var value: CGFloat {
            lock.lock()
            defer { lock.unlock() }
            return total
        }
        func add(_ dy: CGFloat) {
            lock.lock()
            total += dy
            lock.unlock()
        }
    }

    private struct FlingStep {
        let dy: Int
        let phase: Int64
        let momentum: Int64
    }

    private static func fling(_ velocity: Int, dragFrames: Int, decay: Double) -> [FlingStep] {
        var steps: [FlingStep] = [FlingStep(dy: 0, phase: 1, momentum: 0)]
        for _ in 0 ..< dragFrames { steps.append(FlingStep(dy: velocity, phase: 2, momentum: 0)) }
        steps.append(FlingStep(dy: 0, phase: 4, momentum: 0))
        var v = Double(velocity)
        var first = true
        while abs(v) >= 1 {
            steps.append(FlingStep(dy: Int(v.rounded()), phase: 0, momentum: first ? 1 : 2))
            first = false
            v *= decay
        }
        steps.append(FlingStep(dy: 0, phase: 0, momentum: 3))
        return steps
    }

    private static func wheelEvent(_ s: FlingStep, windowNumber: Int, local: CGPoint, global: CGPoint) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(s.dy), wheel2: 0, wheel3: 0) else { return nil }
        cg.location = global
        cg.timestamp = CGEventTimestamp(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(s.dy))
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(s.dy))
        if phased {
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: s.phase)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: s.momentum)
        }
        let n = Int64(windowNumber)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: n)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: n)
        cg.setIntegerValueField(CGEventField(rawValue: 51)!, value: n)
        setWindowLocation?(cg, local)
        return NSEvent(cgEvent: cg)
    }

    private static let phased = ProcessInfo.processInfo.environment["TG_LOOM_LAB_PHASED"] != nil

    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setWindowLocation: SetWindowLocation? = {
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let f = dlsym(h, "CGEventSetWindowLocation") else { return nil }
        return unsafeBitCast(f, to: SetWindowLocation.self)
    }()

    static var wheelReceivers: [String: Int] = [:]
    private static var wheelTraced = false

    private static func traceWheel() {
        guard !wheelTraced else { return }
        wheelTraced = true
        let selector = #selector(NSResponder.scrollWheel(with:))
        for cls in ([NSResponder.self, NSView.self, NSScrollView.self, HostedRowView.self] as [AnyClass]) + [NSClassFromString("LoomUI.LoomView")].compactMap({ $0 }) {
            guard let method = class_getInstanceMethod(cls, selector), class_getMethodImplementation(class_getSuperclass(cls), selector) != method_getImplementation(method) || cls == NSResponder.self else { continue }
            typealias Wheel = @convention(c) (AnyObject, Selector, NSEvent) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Wheel.self)
            let name = String(describing: cls)
            let block: @convention(block) (AnyObject, NSEvent) -> Void = { object, event in
                wheelReceivers["\(name):\(type(of: object))", default: 0] += 1
                original(object, selector, event)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }

    private static var pagedProbeDuration: Double {
        let flings = Int(ProcessInfo.processInfo.environment["TG_LOOM_LAB_FLINGS"] ?? "") ?? 4
        return 0.1 + Double(flings * fling(70, dragFrames: 5, decay: 0.975).count) / 120.0 + 1.0
    }

    private static func pagedProbe<C: AccountContextProtocol>(_ controller: ChatController<C>?, side: String) {
        guard let controller, let window = controller.view.window else { return }
        let table = controller.genericView.history
        let frame = table.view.convert(table.view.bounds, to: nil)
        let local = CGPoint(x: frame.midX, y: window.frame.height - frame.midY)
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let screen = window.convertPoint(toScreen: NSMakePoint(frame.midX, frame.midY))
        let global = CGPoint(x: screen.x, y: primary - screen.y)
        let windowNumber = window.windowNumber
        let flings = Int(ProcessInfo.processInfo.environment["TG_LOOM_LAB_FLINGS"] ?? "") ?? 4
        var steps: [FlingStep] = []
        for _ in 0 ..< flings { steps += fling(70, dragFrames: 5, decay: 0.975) }
        let dt = 1.0 / 120.0
        let sent = PagedSent()
        var samples: [(t: Double, count: Int, sent: CGFloat, rows: [Int32: CGFloat], pos: String, first: Int32)] = []
        let start = CACurrentMediaTime()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 3_000_000) { [weak controller] _, _ in
            guard let controller else { return }
            let table = controller.genericView.history
            let s = sent.value
            var first: Int32 = .max
            table.enumerateItems { item in
                if let item = (item as? ChatHistoryMessageRow), let id = item.message?.id.id { first = min(first, id) }
                return true
            }
            samples.append((CACurrentMediaTime() - start, table.count, s, visibleRows(table, list: controller.genericView.loomHistoryList?.list), position(controller), first))
        }
        if let observer { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
        let target = window.contentView?.hitTest(NSMakePoint(frame.midX, frame.midY))
        if ProcessInfo.processInfo.environment["TG_LOOM_LAB_POST"] != nil { ChatLoomHistoryLab.traceWheel() }
        let direct: NSView? = ProcessInfo.processInfo.environment["TG_LOOM_LAB_POST"] != nil ? nil : (controller.genericView.loomHistoryList?.list.view ?? table.view)
        let header = "hit \(target.map { String(describing: type(of: $0)) } ?? "nil") direct \(direct.map { String(describing: type(of: $0)) } ?? "posted")"
        if let direct {
            var index = 0
            let timer = Timer(timeInterval: dt, repeats: true) { timer in
                while index < steps.count, CACurrentMediaTime() >= start + 0.1 + Double(index) * dt {
                    let step = steps[index]
                    index += 1
                    if !phased, step.dy == 0 { continue }
                    guard let e = wheelEvent(step, windowNumber: windowNumber, local: local, global: global) else { continue }
                    sent.add(CGFloat(step.dy))
                    direct.scrollWheel(with: e)
                }
                if index >= steps.count { timer.invalidate() }
            }
            RunLoop.main.add(timer, forMode: .common)
        } else {
            Thread.detachNewThread {
                for (i, step) in steps.enumerated() {
                    let at = start + 0.1 + Double(i) * dt
                    let wait = at - CACurrentMediaTime()
                    if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
                    if !phased, step.dy == 0 { continue }
                    guard let e = wheelEvent(step, windowNumber: windowNumber, local: local, global: global) else { continue }
                    sent.add(CGFloat(step.dy))
                    NSApp.postEvent(e, atStart: false)
                }
            }
        }
        let total = 0.1 + Double(steps.count) * dt + 1.0
        DispatchQueue.main.asyncAfter(deadline: .now() + total) {
            if let observer { CFRunLoopObserverInvalidate(observer) }
            var lines: [String] = [header, "receivers " + wheelReceivers.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")]
            wheelReceivers = [:]
            var previous: (count: Int, sent: CGFloat, rows: [Int32: CGFloat])?
            var travelled: CGFloat = 0
            var pages = 0
            var worstAtPage: CGFloat = 0
            var worstJerk: CGFloat = 0
            var steps: [CGFloat] = []
            for sample in samples {
                var step: CGFloat = 0
                var common = 0
                if let previous {
                    let moves = sample.rows.keys.compactMap { id in previous.rows[id].map { sample.rows[id]! - $0 } }.sorted()
                    common = moves.count
                    step = moves.isEmpty ? 0 : moves[moves.count / 2]
                    let spread = (moves.last ?? 0) - (moves.first ?? 0)
                    if spread > 0.5 { lines.append(String(format: "  spread %.1f", spread)) }
                }
                steps.append(step)
                travelled += step
                let paged = previous.map { $0.count != sample.count } ?? false
                if paged { pages += 1 }
                lines.append(String(format: "t+%.3f count %d first %d sent %.0f rows %d step %.1f %@%@", sample.t, sample.count, sample.first == .max ? -1 : sample.first, sample.sent, common, step, sample.pos, paged ? " PAGE" : ""))
                previous = (sample.count, sample.sent, sample.rows)
            }
            for i in 1 ..< max(1, steps.count - 1) {
                let expected = (steps[i - 1] + steps[i + 1]) / 2
                let jerk = abs(steps[i] - expected)
                worstJerk = max(worstJerk, jerk)
                if i < samples.count, samples[i].count != samples[i - 1].count { worstAtPage = max(worstAtPage, jerk) }
            }
            lines.append(String(format: "paged: samples %d pages %d sent %.0f travelled %.1f worst jerk %.1f worst jerk at a page %.1f", samples.count, pages, samples.last?.sent ?? 0, travelled, worstJerk, worstAtPage))
            write(lines, "chat-history-paged-\(side).txt")
        }
    }

    private static func populateGroup(_ transaction: Transaction, selfId: PeerId) {
        if transaction.getPeer(groupId) != nil, transaction.getTopPeerMessageId(peerId: groupId, namespace: Namespaces.Message.Cloud) != nil {
            return
        }
        let names = [("Alice", "Lab"), ("Bob", "Lab"), ("Carol", "Lab")]
        let members: [Peer] = zip(memberIds, names).map { user($0, $1.0, $1.1) }
        let group = TelegramGroup(id: groupId, title: "History Group", photo: [], participantCount: 4, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        transaction.updatePeersInternal(members + [group], update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(groupId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        var messages: [StoreMessage] = []
        let base: Int32 = 1_700_000_000
        for i in 1 ... count {
            let outgoing = i % 7 == 0
            let author = outgoing ? selfId : memberIds[Int(i / 3) % memberIds.count]
            messages.append(StoreMessage(id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: i), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: base + i * 600, flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: text(i), attributes: [], media: []))
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.resetIncomingReadStates([groupId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: count, maxOutgoingReadId: count, maxKnownId: count, count: 0, markedUnread: false)]])
        transaction.removeHole(peerId: groupId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    enum UnreadChat: String, CaseIterable {
        case channelPinned = "unread-channel-pinned"
        case channel = "unread-channel"
        case megagroup = "unread-megagroup"
        case last = "unread-last"

        var peerId: PeerId {
            let index = Int64(UnreadChat.allCases.firstIndex(of: self)!)
            return PeerId(namespace: self == .last ? Namespaces.Peer.CloudUser : Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_200 + index))
        }
    }

    private static func populateUnread(_ transaction: Transaction, chat: UnreadChat, selfId: PeerId) {
        let id = chat.peerId
        if transaction.getPeer(id) != nil, transaction.getTopPeerMessageId(peerId: id, namespace: Namespaces.Message.Cloud) != nil {
            return
        }
        let peer: Peer
        switch chat {
        case .last:
            peer = user(id, "Unread", "Last")
        default:
            let info: TelegramChannelInfo = chat == .megagroup ? .group(.init(flags: [])) : .broadcast(.init(flags: []))
            peer = TelegramChannel(id: id, accessHash: nil, title: "Unread \(chat.rawValue)", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
        transaction.updatePeersInternal([peer] + memberIds.enumerated().map { user($1, "Member", "\($0)") }, update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        var messages: [StoreMessage] = []
        let base: Int32 = 1_700_000_000
        for i in 1 ... count {
            let author: PeerId
            switch chat {
            case .channel, .channelPinned: author = id
            case .megagroup: author = memberIds[Int(i / 3) % memberIds.count]
            case .last: author = id
            }
            let tags: MessageTags = chat == .channelPinned && i == 5 ? [.pinned] : []
            messages.append(StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: i), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: base + i * 600, flags: [.Incoming], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: text(i), attributes: [], media: []))
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        let read: Int32 = chat == .last ? count - 1 : 60
        transaction.resetIncomingReadStates([id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: read, maxOutgoingReadId: count, maxKnownId: count, count: count - read, markedUnread: false)]])
        transaction.removeHole(peerId: id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    private func make<Context: AccountContextProtocol>(_ context: Context, loom: Bool) -> ViewController {
        let mode = self.mode
        let chatPeerId = UnreadChat(rawValue: mode)?.peerId ?? (mode == "paged" ? ChatLoomHistoryLab.pagedId : isGroup ? ChatLoomHistoryLab.groupId : ChatLoomHistoryLab.peerId)
        let focus: ChatFocusTarget? = mode == "jump" ? ChatFocusTarget(messageId: MessageId(peerId: chatPeerId, namespace: Namespaces.Message.Cloud, id: 40)) : nil
        let controller = ChatController(context: context, chatLocation: .peer(chatPeerId), focusTarget: focus)
        if loom {
            if let out = ProcessInfo.processInfo.environment["TG_LOOM_LAB"] {
                let start = CACurrentMediaTime()
                ChatLoomHistoryListHost.trace = { line in
                    let path = out + "/chat-history-trace.txt"
                    var text = String(format: "%.3f ", CACurrentMediaTime() - start) + line + "\n"
                    if line.hasPrefix("didMerge saveVisible"), ProcessInfo.processInfo.environment["TG_LOOM_LAB_OPEN_DETAIL"] != nil {
                        let frames = Thread.callStackSymbols.compactMap { frame -> String? in
                            let keep = ["CALLING_OUT", "CATransaction", "Transaction::", "displayIfNeeded", "layout", "Layout", "NSDisplayCycle", "_NSWindowDisplayCycle", "dispatch_main", "postEvent", "sendEvent", "runModal", "nextEvent", "Queue", "ChatController", "push", "Navigation"]
                            return keep.contains(where: { frame.contains($0) }) ? String(frame.dropFirst(4).prefix(150)) : nil
                        }
                        text += frames.joined(separator: "\n") + "\n"
                    }
                    if let handle = FileHandle(forWritingAtPath: path) {
                        handle.seekToEndOfFile()
                        handle.write(text.data(using: .utf8)!)
                        handle.closeFile()
                    } else {
                        try? text.write(toFile: path, atomically: true, encoding: .utf8)
                    }
                }
            }
        }
        let side = loom ? "loom" : "legacy"
        ChatLoomHistoryLab.sample(controller, side: side, name: "open", from: 0, until: 1.15)
        if mode == "select" {
            DispatchQueue.main.asyncAfter(deadline: .now() + (loom ? 1.9 : 1.4)) { [weak controller] in
                ChatLoomHistoryLab.selectProbe(controller, side: side)
            }
        }
        if loom, mode == "media-flight" || mode == "photo-flight" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak controller] in
                if let controller { ChatLoomHistoryLab.probeMediaFlight(controller, context: context, photo: mode == "photo-flight") }
            }
        }
        if mode == "paged" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3 + (loom ? ChatLoomHistoryLab.pagedProbeDuration + 0.2 : 0)) { [weak controller] in
                ChatLoomHistoryLab.pagedProbe(controller, side: side)
            }
        }
        if mode == "goto" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak controller] in
                ChatLoomHistoryLab.gotoProbe(controller, side: side)
            }
        }
        if mode.hasPrefix("date") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                guard let controller else { return }
                let table = controller.genericView.history
                var dates: [HostedRowItem] = []
                table.enumerateItems { item in
                    if item is ChatHistoryDateSeparator { dates.append(item) }
                    return true
                }
                guard dates.count > 2 else { return }
                let rect = table.rectOf(item: dates[2])
                let below: CGFloat = mode == "date-edge" ? 10 : -14
                let y = rect.maxY - below - table.clipBounds.height + table.contentInsets.top
                table.setClipOrigin(NSMakePoint(0, y), cancel: false)
            }
        }
        if mode == "down" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                guard let table = controller?.genericView.history else { return }
                table.setClipOrigin(NSMakePoint(0, table.documentOffset.y + 1500), cancel: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak controller] in
                    guard let controller else { return }
                    var completed: Bool?
                    controller.genericView.history.scroll(to: .down(true), completion: { completed = $0 })
                    let during = controller.genericView.history.isAnimateScrolling
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak controller] in
                        ChatLoomHistoryLab.write([String(format: "down: animating-at-start %d completed %@ %@", during ? 1 : 0, completed.map { $0 ? "true" : "false" } ?? "nil", ChatLoomHistoryLab.position(controller))], "chat-history-down-\(side).txt")
                    }
                }
            }
        }
        if mode == "older" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                guard let controller else { return }
                let table = controller.genericView.history
                table.setClipOrigin(NSMakePoint(0, table.documentOffset.y + 2400), cancel: false)
                ChatLoomHistoryLab.sample(controller, side: side, name: "older", from: 0, until: 1.0)
            }
        }
        if mode == "scrolled" || mode == "arrive" {
            let delta: CGFloat = 900
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                guard let table = controller?.genericView.history else { return }
                table.setClipOrigin(NSMakePoint(0, table.documentOffset.y + delta), cancel: false)
            }
        }
        if mode == "delete" || mode == "edit" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                _ = context.account.postbox.transaction { transaction -> Void in
                    if mode == "delete" {
                        let ids = [Int32(76), 78].map { MessageId(peerId: ChatLoomHistoryLab.peerId, namespace: Namespaces.Message.Cloud, id: $0) }
                        transaction.deleteMessages(ids.filter { transaction.getMessage($0) != nil }, forEachMedia: nil)
                    } else {
                        let id = MessageId(peerId: ChatLoomHistoryLab.peerId, namespace: Namespaces.Message.Cloud, id: 79)
                        transaction.updateMessage(id, update: { current in
                            let text = "Edited 79: a much longer text that now wraps onto several lines, so the row grows while it is on screen and the rows above have to stay where they are"
                            guard current.text != text else { return .skip }
                            return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: current.forwardInfo.map(StoreMessageForwardInfo.init), authorId: current.author?.id, text: text, attributes: current.attributes, media: current.media))
                        })
                    }
                }.start()
            }
        }
        if mode == "delete" || mode == "edit", let out = ProcessInfo.processInfo.environment["TG_LOOM_LAB"] {
            let side = loom ? "loom" : "legacy"
            let ids = Array(Int32(1) ... ChatLoomHistoryLab.count)
            var lines: [String] = []
            for step in 0 ..< 16 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.25 + Double(step) * 0.04) { [weak controller] in
                    guard let table = controller?.genericView.history else { return }
                    let now = ChatLoomHistoryLab.probe(table, ids: ids)
                    lines.append(String(format: "t+%.2f ", 1.25 + Double(step) * 0.04) + now.keys.sorted().map { String(format: "%d:%.1f", $0, now[$0]!) }.joined(separator: " "))
                    if step == 15 {
                        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
                        try? (lines.joined(separator: "\n") + "\n").write(toFile: out + "/chat-history-\(mode)-frames-\(side).txt", atomically: true, encoding: .utf8)
                    }
                }
            }
        }
        if mode == "arrive" || mode == "arrive-bottom" {
            let side = loom ? "loom" : "legacy"
            let out = ProcessInfo.processInfo.environment["TG_LOOM_LAB"]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak controller] in
                guard let table = controller?.genericView.history else { return }
                let ids = Array(Int32(1) ... ChatLoomHistoryLab.count)
                let before = ChatLoomHistoryLab.probe(table, ids: ids)
                var lines: [String] = []
                var worst: CGFloat = 0
                for k in 1 ... 3 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(k - 1) * 0.12) {
                        ChatLoomHistoryLab.arrive(context, index: Int32(k))
                    }
                }
                for step in 0 ..< 12 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.02 + Double(step) * 0.05) { [weak table] in
                        guard let table else { return }
                        let now = ChatLoomHistoryLab.probe(table, ids: ids)
                        var moves: [CGFloat] = []
                        for (id, y) in now { if let y0 = before[id] { moves.append(y - y0) } }
                        let spread = (moves.max() ?? 0) - (moves.min() ?? 0)
                        let shift = moves.isEmpty ? 0 : moves.reduce(0, +) / CGFloat(moves.count)
                        if mode == "arrive" { worst = max(worst, moves.map { abs($0) }.max() ?? 0) } else { worst = max(worst, spread) }
                        lines.append(String(format: "t+%.2f rows %d meanShift %.1f spread %.1f", 0.02 + Double(step) * 0.05, moves.count, shift, spread))
                        if step == 11, let out {
                            lines.append(String(format: "worst %.1f (%@)", worst, mode == "arrive" ? "max move of a visible row, scrolled up" : "max relative move between visible rows, at the bottom"))
                            try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
                            try? (lines.joined(separator: "\n") + "\n").write(toFile: out + "/chat-history-\(mode)-\(side).txt", atomically: true, encoding: .utf8)
                        }
                    }
                }
            }
        }
        if loom, let out = ProcessInfo.processInfo.environment["TG_LOOM_LAB"] {
            for delay in [1.0, 1.45, 2.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak controller] in
                    guard let host = controller?.genericView.loomHistoryList else { return }
                    let path = out + "/chat-history-geometry.txt"
                    let line = String(format: "t+%.2f ", delay) + host.geometry + "\n"
                    if let handle = FileHandle(forWritingAtPath: path) {
                        handle.seekToEndOfFile()
                        handle.write(line.data(using: .utf8)!)
                        handle.closeFile()
                    } else {
                        try? line.write(toFile: path, atomically: true, encoding: .utf8)
                    }
                }
            }
        }
        return ChatLoomHistoryLabHost(controller)
    }

    @objc public func legacy() -> NSObject {
        guard let context = context as? any AccountContextProtocol else { return NSObject() }
        return make(context, loom: false)
    }

    @objc public func loom(_ environment: AnyObject) -> NSObject? {
        guard let context = context as? any AccountContextProtocol else { return nil }
        return make(context, loom: true)
    }
}
#endif
