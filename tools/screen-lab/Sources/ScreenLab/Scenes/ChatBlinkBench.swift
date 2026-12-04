import AppKit
import ChatUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import TGUIKit

struct ChatBlinkBench {
    typealias Controller = ChatController<LabAccountContext>

    let controller: Controller
    let window: NSWindow
    let postbox: Postbox
    let peerId: PeerId
    let count: Int32
    let readId: MessageId
    let context: LabAccountContext
    let alternatePeerId: PeerId?

    private struct Ink {
        var texts = 0
        var inkedTexts = 0
        var images = 0
        var inkedImages = 0
        var textOpacity: Float = 0
        var found = false
        var top: CGFloat = .nan

        var label: String {
            found ? String(format: "t%d/%d,i%d/%d,o%.2f,y%.1f", inkedTexts, texts, inkedImages, images, textOpacity, top) : "missing"
        }
    }

    private func id(_ value: Int32) -> MessageId {
        MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: value)
    }

    private static func opacity(of layer: CALayer?) -> Float {
        var value: Float = 1
        var current = layer
        while let layer = current {
            let presented = layer.presentation() ?? layer
            if layer.isHidden || presented.isHidden { return 0 }
            value *= presented.opacity
            current = layer.superlayer
        }
        return value
    }

    private static func ink(_ layer: CALayer, inherited: Float) -> Float {
        let presented = layer.presentation() ?? layer
        if layer.isHidden || presented.isHidden { return 0 }
        if let mask = layer.mask, ink(mask, inherited: 1) == 0 { return 0 }
        let opacity = inherited * presented.opacity
        var best: Float = layer.contents != nil && presented.bounds.width > 0 && presented.bounds.height > 0 ? opacity : 0
        for sublayer in layer.sublayers ?? [] {
            best = max(best, ink(sublayer, inherited: opacity))
        }
        return best
    }

    private func sample(_ messageId: MessageId) -> Ink {
        var result = Ink()
        guard let row = controller.benchmarkStatusRow(messageId)?.row as? Element else { return result }
        result.found = true
        result.top = controller.benchmarkPresentedFrame(messageId)?.minY ?? .nan
        row.forEachDescendant { element in
            guard element.kind == .text || element.kind == .image, let layer = element.renderObject as? CALayer else { return }
            let attached = layer.superlayer != nil && element.rendered
            let value = attached ? Self.ink(layer, inherited: Self.opacity(of: layer.superlayer)) : 0
            if element.kind == .text {
                result.texts += 1
                if value > 0.5 { result.inkedTexts += 1 }
                result.textOpacity = max(result.textOpacity, value)
            } else {
                result.images += 1
                if value > 0.5 { result.inkedImages += 1 }
            }
        }
        return result
    }

    private func describe(_ messageId: MessageId) -> String {
        describe(messageId, in: controller)
    }

    private func describe(_ messageId: MessageId, in controller: Controller) -> String {
        guard let row = controller.benchmarkStatusRow(messageId)?.row as? Element else { return "missing" }
        var parts: [String] = []
        row.forEachDescendant { element in
            guard element.kind == .text || element.kind == .image else { return }
            guard let layer = element.renderObject as? CALayer else {
                parts.append("\(element.kind == .text ? "T" : "I")[nolayer r\(element.rendered ? 1 : 0)]")
                return
            }
            let presented = layer.presentation() ?? layer
            let value = layer.superlayer != nil ? Self.ink(layer, inherited: Self.opacity(of: layer.superlayer)) : -1
            let frame = presented.frame
            parts.append(String(format: "%@[%@ r%d c%d s%d o%.2f ink%.2f %.0fx%.0f@%.0f,%.0f a%d]", element.kind == .text ? "T" : "I",
                                String(describing: type(of: layer)), element.rendered ? 1 : 0, layer.contents != nil ? 1 : 0,
                                layer.sublayers?.count ?? 0, presented.opacity, value, frame.width, frame.height, frame.minX, frame.minY,
                                layer.animationKeys()?.count ?? 0))
        }
        return parts.joined(separator: " ")
    }

    private static func focusOpacity(_ row: Element) -> Float {
        var best: Float = 0
        row.forEachDescendant { element in
            guard element.kind == .rect, let layer = element.renderObject as? CALayer, layer.superlayer != nil,
                  layer.animationKeys()?.isEmpty == false else { return }
            best = max(best, (layer.presentation() ?? layer).opacity)
        }
        return best
    }

    private func openFocused(_ name: String, peerId: PeerId, target value: Int32) -> Bool {
        let target = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: value)
        guard let navigation = controller.navigationController else {
            print("chatblink event=\(name) no navigation FAIL")
            return false
        }
        let chat = Controller(context: context, chatLocation: .peer(peerId), focusTarget: ChatFocusTarget(messageId: target))
        navigation.push(chat, false)
        let begin = CACurrentMediaTime()
        var trail: [String] = []
        var firstDrawn: Int?
        var blankAfterDrawn = 0
        var focusPeak: Float = 0
        var focusFrames = 0
        var lastInk = false
        while CACurrentMediaTime() < begin + 2.0 {
            window.displayIfNeeded()
            Measure.pump(1.0 / 120)
            CATransaction.flush()
            let ms = Int((CACurrentMediaTime() - begin) * 1000)
            guard let row = chat.benchmarkStatusRow(target)?.row as? Element else {
                if firstDrawn != nil { blankAfterDrawn += 1 }
                if trail.count < 80 { trail.append("\(ms):-") }
                continue
            }
            var texts = 0
            var inked = 0
            row.forEachDescendant { element in
                guard element.kind == .text, let layer = element.renderObject as? CALayer, layer.superlayer != nil, element.rendered else { return }
                texts += 1
                if Self.ink(layer, inherited: Self.opacity(of: layer.superlayer)) > 0.5 { inked += 1 }
            }
            let ink = inked > 0
            if ink, firstDrawn == nil { firstDrawn = ms }
            if !ink, firstDrawn != nil { blankAfterDrawn += 1 }
            let focus = Self.focusOpacity(row)
            if focus > 0.02 { focusFrames += 1 }
            focusPeak = max(focusPeak, focus)
            if trail.count < 80, ink != lastInk || focus > 0.02 || trail.count < 12 {
                trail.append(String(format: "%d:t%d/%d,f%.2f", ms, inked, texts, focus))
            }
            lastInk = ink
        }
        let ok = blankAfterDrawn == 0 && focusPeak > 0.2
        print("chatblink event=\(name) firstDrawnMs=\(firstDrawn.map(String.init) ?? "never") blankAfterDrawn=\(blankAfterDrawn) focusFrames=\(focusFrames) focusPeak=\(String(format: "%.2f", focusPeak)) \(ok ? "ok" : "FAIL")")
        print("chatblink trail event=\(name) \(trail.joined(separator: " "))")
        navigation.back(animated: false)
        settle(0.4)
        return ok
    }

    private static func newsChannel(_ id: Int64, title: String, info: TelegramChannelInfo) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil,
                        title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: info, flags: [], restrictionInfo: nil, adminRights: nil,
                        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private static func newsVideo(_ photo: TelegramMediaImage, id value: Int32) -> TelegramMediaFile {
        let size = PixelDimensions(width: 1280, height: 720)
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 7_795_000 + Int64(value)), partialReference: nil,
                                 resource: LocalFileMediaResource(fileId: 7_795_000 + Int64(value)), previewRepresentations: photo.representations,
                                 videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10_700_000,
                                 attributes: [.Video(duration: 34, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "news\(value).mp4")],
                                 alternativeRepresentations: [])
    }

    private static func newsPost(_ channel: PeerId, discussion: PeerId, id value: Int32, target: Int32, video: TelegramMediaImage? = nil) -> StoreMessage {
        let url = "https://telegram.org/blog/news-\(value)"
        let body = value == target
            ? "The post opened from News. It has a link preview, a views counter and comments, like a real channel post. Read more: \(url)"
            : "Channel post \(value) " + String(repeating: "with a few more words ", count: Int(value % 5)) + url
        let start = (body as NSString).range(of: url)
        var attributes: [MessageAttribute] = [
            TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: start.location ..< start.location + start.length, type: .Url)]),
            ViewCountMessageAttribute(count: Int(1_000 + value * 7))
        ]
        attributes.append(ReplyThreadMessageAttribute(count: value % 3 == 0 ? 0 : value % 7 + 1, latestUsers: [], commentsPeerId: discussion,
                                                      maxMessageId: 40, maxReadMessageId: 20))
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 7_790_000 + Int64(value)), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: url, displayUrl: url.replacingOccurrences(of: "https://", with: ""), hash: value, type: "article", websiteName: "Telegram",
            title: "News article \(value)", text: "A short description of the linked article that takes a couple of lines in the preview.",
            embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
            image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))
        let media: [Media] = video.map { [newsVideo($0, id: value)] } ?? [webpage]
        return StoreMessage(id: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: value), customStableId: nil, globallyUniqueId: nil,
                            groupingKey: nil, threadId: nil, timestamp: 1_764_230_400 + value * 60, flags: [.Incoming], tags: [], globalTags: [],
                            localTags: [], forwardInfo: nil, authorId: channel, text: body, attributes: attributes, media: media)
    }

    private func newsOpen(_ name: String, channelId: Int64, animated: Bool, fillAfter: Double, video: Bool, newThumbnailAfter: Double? = nil,
                          above: Int32 = 45, below: Int32 = 4) -> Bool {
        let channel = Self.newsChannel(channelId, title: "News Channel \(channelId % 100)", info: .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])))
        let discussion = Self.newsChannel(channelId + 1, title: "News Discussion", info: .group(TelegramChannelGroupInfo(flags: [])))
        let target: Int32 = 1_000
        let targetId = MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: target)
        let preview = video ? ChatOpenLoomBench.benchmarkPhotos([Int32(channelId % 1000) + 500], mediaBox: postbox.mediaBox).values.first : nil
        var replacement = preview
        var pendingThumbnail: (id: MediaResourceId, data: Data)?
        if let preview, let newThumbnailAfter, let first = preview.representations.first,
           let path = postbox.mediaBox.completedResourcePath(first.resource), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            let resource = LocalFileMediaResource(fileId: 7_796_000 + channelId)
            let representation = TelegramMediaImageRepresentation(dimensions: first.dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            replacement = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 7_796_000 + channelId), representations: [representation],
                                             immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            pendingThumbnail = (resource.id, data)
        }
        let seeded = transact { transaction -> Bool in
            transaction.updatePeersInternal([channel, discussion], update: { _, updated in updated })
            _ = transaction.addMessages([Self.newsPost(channel.id, discussion: discussion.id, id: target, target: target, video: preview)], location: .Random)
            return transaction.getMessage(targetId) != nil
        } == true
        guard seeded, let navigation = controller.navigationController else {
            print("chatblink event=\(name) seeding failed FAIL")
            return false
        }
        var focus = ChatFocusTarget(messageId: targetId)!
        focus.cachedAnchor = true
        let chat = Controller(context: context, chatLocation: .peer(channel.id), focusTarget: focus)
        navigation.push(chat, animated)
        let begin = CACurrentMediaTime()
        var filled = false
        var shownAt: Int?
        var targetTop: CGFloat?
        var worstMove: CGFloat = 0
        var worstMoveMs = -1
        var blankFrames = 0
        var blankRows = Set<Int32>()
        var inkedOnce = Set<Int32>()
        var focusPeak: Float = 0
        var focusFirstMs: Int?
        var trail: [String] = []
        var blankTrail: [String] = []
        let ids = (target - above ... target + below).map { MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: $0) }
        while CACurrentMediaTime() < begin + 2.4 {
            if !filled, CACurrentMediaTime() - begin >= fillAfter {
                filled = true
                _ = transact { transaction -> Bool in
                    let messages = (target - above ... target + below).map { Self.newsPost(channel.id, discussion: discussion.id, id: $0, target: target, video: $0 == target ? replacement : nil) }
                    _ = transaction.addMessages(messages, location: .Random)
                    transaction.removeHole(peerId: channel.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: (target - above) ... Int32.max)
                    return true
                }
                trail.append("\(Int((CACurrentMediaTime() - begin) * 1000)):fill")
            }
            if filled, let thumbnail = pendingThumbnail, let delay = newThumbnailAfter, CACurrentMediaTime() - begin >= fillAfter + delay {
                pendingThumbnail = nil
                postbox.mediaBox.storeResourceData(thumbnail.id, data: thumbnail.data, synchronous: true)
                trail.append("\(Int((CACurrentMediaTime() - begin) * 1000)):thumb")
            }
            window.displayIfNeeded()
            Measure.pump(1.0 / 120)
            CATransaction.flush()
            let ms = Int((CACurrentMediaTime() - begin) * 1000)
            let viewport = chat.benchmarkHistoryViewport
            var frameBlank = false
            var rowsVisible = 0
            for messageId in ids {
                guard let rect = chat.benchmarkPresentedFrame(messageId), rect.height > 0,
                      rect.maxY > viewport.minY + 1, rect.minY < viewport.maxY - 1 else { continue }
                rowsVisible += 1
                var inked = false
                if let row = chat.benchmarkStatusRow(messageId)?.row as? Element {
                    row.forEachDescendant { element in
                        guard !inked, element.kind == .text, element.rendered, let layer = element.renderObject as? CALayer, layer.superlayer != nil else { return }
                        if Self.ink(layer, inherited: Self.opacity(of: layer.superlayer)) > 0.5 { inked = true }
                    }
                    if messageId.id == target {
                        let focus = Self.focusOpacity(row)
                        focusPeak = max(focusPeak, focus)
                        if focus > 0.02, focusFirstMs == nil { focusFirstMs = ms }
                    }
                }
                if inked {
                    inkedOnce.insert(messageId.id)
                } else if inkedOnce.contains(messageId.id) {
                    frameBlank = true
                    blankRows.insert(messageId.id)
                    if blankTrail.count < 6 { blankTrail.append("\(ms):row\(messageId.id)\(messageId.id == target ? "*" : "") \(describe(messageId, in: chat))") }
                }
            }
            if frameBlank { blankFrames += 1 }
            let top = chat.benchmarkPresentedFrame(targetId)
            let targetInked = inkedOnce.contains(target)
            if let top, targetInked {
                if shownAt == nil { shownAt = ms }
                if let start = targetTop {
                    let move = abs(top.minY - start)
                    if move > worstMove {
                        worstMove = move
                        worstMoveMs = ms
                    }
                } else {
                    targetTop = top.minY
                }
            }
            if trail.count < 70 {
                trail.append(String(format: "%d:y%@,v%d%@", ms, top.map { String(format: "%.1f", $0.minY) } ?? "-", rowsVisible, frameBlank ? "!" : ""))
            }
        }
        let highlightOk = focusFirstMs.map { first in shownAt.map { first - $0 <= 500 } ?? false } ?? false
        let ok = worstMove <= 0.5 && blankFrames == 0 && highlightOk && shownAt != nil
        print("chatblink event=\(name) shownMs=\(shownAt.map(String.init) ?? "never") targetMovePt=\(String(format: "%.1f", worstMove))@\(worstMoveMs) blankFrames=\(blankFrames) blankRows=\(blankRows.sorted().map(String.init).joined(separator: ",")) focusFirstMs=\(focusFirstMs.map(String.init) ?? "never") focusPeak=\(String(format: "%.2f", focusPeak)) loaded=\(chat.benchmarkHistoryStatus?.loadedCount ?? -1) \(ok ? "ok" : "FAIL")")
        if !ok || ProcessInfo.processInfo.environment["CHATBLINK_TRAIL"] != nil {
            print("chatblink trail event=\(name) \(trail.joined(separator: " "))")
            for line in blankTrail { print("chatblink blank event=\(name) \(line)") }
        }
        navigation.back(animated: false)
        settle(0.4)
        return ok
    }

    private func settle(_ seconds: Double) {
        let deadline = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < deadline {
            window.displayIfNeeded()
            Measure.pump(1.0 / 120)
        }
    }

    private func visible() -> [MessageId] {
        let viewport = controller.benchmarkHistoryViewport
        var ids: [MessageId] = []
        for value in 1 ... count + 4 {
            let messageId = id(value)
            guard let rect = controller.benchmarkPresentedFrame(messageId), rect.height > 0,
                  rect.minY >= viewport.minY, rect.maxY <= viewport.maxY else { continue }
            ids.append(messageId)
        }
        return ids
    }

    private func transact<T>(_ body: @escaping (Transaction) -> T) -> T? {
        var result: T?
        let disposable = (postbox.transaction(body) |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        guard Measure.spin(until: { result != nil }, timeout: 10) else { return nil }
        return result
    }

    private func restore(_ ids: [MessageId], text: ((Message) -> String)? = nil, attribute: ((Message) -> MessageAttribute?)? = nil) -> Bool {
        transact { transaction in
            for messageId in ids {
                transaction.updateMessage(messageId, update: { message in
                    var attributes = message.attributes
                    if let extra = attribute?(message) {
                        attributes.removeAll { type(of: $0) == type(of: extra) }
                        attributes.append(extra)
                    }
                    return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId,
                                                groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp,
                                                flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags,
                                                localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id,
                                                text: text?(message) ?? message.text, attributes: attributes, media: message.media))
                })
            }
            return true
        } == true
    }

    private func watch(_ name: String, _ ids: [MessageId], seconds: Double = 0.6, later: (at: Double, run: () -> Void)? = nil, action: () -> Bool) -> (blank: Int, dips: Int) {
        var baseline: [MessageId: Ink] = [:]
        for messageId in ids {
            let ink = sample(messageId)
            if ink.found, ink.inkedTexts > 0 { baseline[messageId] = ink }
        }
        var baselineDescriptions: [MessageId: String] = [:]
        for messageId in baseline.keys { baselineDescriptions[messageId] = describe(messageId) }
        guard !baseline.isEmpty, action() else {
            print("chatblink event=\(name) rows=\(baseline.count) action failed FAIL")
            return (1, 0)
        }
        var blankFrames = 0
        var dipFrames = 0
        var frames = 0
        var trail: [MessageId: [String]] = [:]
        var worst: (MessageId, Int)?
        var blanksPerRow: [MessageId: Int] = [:]
        let begin = CACurrentMediaTime()
        var pendingLater = later
        var focusPeak: Float = 0
        var focusLastMs = -1
        while CACurrentMediaTime() < begin + seconds {
            if let run = pendingLater, CACurrentMediaTime() - begin >= run.at {
                pendingLater = nil
                run.run()
            }
            window.displayIfNeeded()
            Measure.pump(1.0 / 120)
            CATransaction.flush()
            frames += 1
            var blank = false
            var dip = false
            let ms = Int((CACurrentMediaTime() - begin) * 1000)
            for (messageId, base) in baseline {
                let now = sample(messageId)
                let displaced = !(abs(now.top - base.top) <= 24)
                let rowBlank = !now.found || now.inkedTexts == 0 || (base.inkedImages > 0 && now.inkedImages == 0) || displaced
                let rowDip = now.inkedTexts < base.inkedTexts || now.inkedImages < base.inkedImages
                if rowBlank {
                    if blanksPerRow[messageId] == nil {
                        print("chatblink blank event=\(name) row=\(messageId.id) ms=\(ms) \(describe(messageId))")
                        print("chatblink before event=\(name) row=\(messageId.id) \(baselineDescriptions[messageId] ?? "-")")
                    }
                    blanksPerRow[messageId, default: 0] += 1
                }
                blank = blank || rowBlank
                dip = dip || rowDip
                if trail[messageId, default: []].count < 60 {
                    trail[messageId, default: []].append("\(ms):\(now.label)\(rowBlank ? "!" : rowDip ? "~" : "")")
                }
            }
            for messageId in baseline.keys {
                if let row = controller.benchmarkStatusRow(messageId)?.row as? Element {
                    let focus = Self.focusOpacity(row)
                    focusPeak = max(focusPeak, focus)
                    if focus > 0.02 { focusLastMs = ms }
                }
            }
            if blank { blankFrames += 1 }
            if dip { dipFrames += 1 }
        }
        for (messageId, blanks) in blanksPerRow where blanks > (worst?.1 ?? 0) {
            worst = (messageId, blanks)
        }
        let probe = worst?.0 ?? baseline.keys.sorted { $0.id < $1.id }.last!
        let ok = blankFrames == 0
        print("chatblink event=\(name) rows=\(baseline.count) frames=\(frames) blankFrames=\(blankFrames) dipFrames=\(dipFrames) blankRows=\(blanksPerRow.count) worstRow=\(worst?.0.id ?? 0) focusPeak=\(String(format: "%.2f", focusPeak)) focusLastMs=\(focusLastMs) base=\(baseline[probe]!.label) \(ok ? "ok" : "FAIL")")
        if !ok || ProcessInfo.processInfo.environment["CHATBLINK_TRAIL"] != nil {
            print("chatblink trail event=\(name) row=\(probe.id) \(trail[probe, default: []].joined(separator: " "))")
        }
        settle(0.3)
        return (blankFrames, dipFrames)
    }

    func run() -> Bool {
        setvbuf(stdout, nil, _IONBF, 0)
        settle(0.8)
        var failures: [String] = []
        func record(_ name: String, _ result: (blank: Int, dips: Int)) {
            if result.blank > 0 { failures.append(name) }
        }
        let repeats = Int(ProcessInfo.processInfo.environment["CHATBLINK_REPEAT"] ?? "") ?? 3
        let newsRuns = Int(ProcessInfo.processInfo.environment["CHATBLINK_NEWS"] ?? "") ?? 6
        func runNews() {
            for index in 0 ..< newsRuns {
                let delay = index.isMultiple(of: 2) ? 0.35 : 0.55
                let kind = index % 6
                let video = kind < 4
                let thumbnail: Double? = kind >= 2 && kind < 4 ? 0.33 : nil
                let name = "news-open-\(video ? thumbnail != nil ? "video-newthumb" : "video" : "webpage")-\(index)"
                if !newsOpen(name, channelId: 7_790_100 + Int64(index) * 10, animated: true, fillAfter: delay, video: video, newThumbnailAfter: thumbnail) { failures.append(name) }
            }
        }
        if ProcessInfo.processInfo.environment["CHATBLINK_ONLY"] == "news" {
            runNews()
            print("chatblink summary failures=\(failures.count) \(failures.joined(separator: ","))")
            return failures.isEmpty
        }
        var shown = visible()
        print("chatblink visible=\(shown.map { String($0.id) }.joined(separator: ",")) mode=\(controller.benchmarkPositionMode)")
        guard shown.count >= 3 else {
            print("chatblink too few rows visible FAIL")
            return false
        }
        for index in 0 ..< repeats {
            record("restore-same-\(index)", watch("restore-same-\(index)", shown) { restore(shown) })
        }
        let views: (Message) -> MessageAttribute? = { _ in ViewCountMessageAttribute(count: Int.random(in: 100 ... 900)) }
        record("views", watch("views", shown) { restore(shown, attribute: views) })
        record("read", watch("read", shown) {
            transact { transaction in
                transaction.applyOutgoingReadMaxId(readId)
                return true
            } == true
        })
        let editTarget = shown[shown.count / 2]
        record("edit-text", watch("edit-text", shown) {
            restore([editTarget], text: { $0.text.replacingOccurrences(of: "message", with: "massage") })
        })

        controller.benchmarkScroll(by: -controller.benchmarkHistoryViewport.height * 2.2)
        settle(0.8)
        shown = visible()
        print("chatblink scrolled visible=\(shown.map { String($0.id) }.joined(separator: ","))")
        if shown.count >= 3 {
            for index in 0 ..< repeats {
                record("restore-scrolled-\(index)", watch("restore-scrolled-\(index)", shown) { restore(shown) })
            }
        }

        shown = visible()
        if shown.count >= 3 {
            let target = shown[shown.count / 2]
            for index in 0 ..< repeats {
                record("forced-republish-\(index)", watch("forced-republish-\(index)", shown, seconds: 0.4) { controller.benchmarkRepublishDrawn(shown) })
            }
            record("focus-highlight", watch("focus-highlight", shown, seconds: 1.4) { controller.benchmarkFocusDrawn(target) })
            record("focus-forced-restore", watch("focus-forced-restore", shown, seconds: 1.4, later: (0.2, { _ = restore(shown) })) {
                controller.benchmarkFocusDrawn(target) && controller.benchmarkRepublishDrawn([target])
            })
            if controller.benchmarkJump(to: target, focus: false, animated: false) {
                settle(0.8)
                let around = visible()
                record("jump-focus", watch("jump-focus", around, seconds: 1.4) { controller.benchmarkJump(to: target, focus: true, animated: false) })
                record("jump-focus-restore", watch("jump-focus-restore", around, seconds: 1.4, later: (0.2, { _ = restore(around) })) {
                    controller.benchmarkJump(to: target, focus: true, animated: false)
                })
            }
        }

        let far = id(max(1, count - 120))
        if controller.benchmarkJump(to: far, focus: true, animated: false) {
            settle(0.25)
            shown = visible()
            print("chatblink jumped visible=\(shown.map { String($0.id) }.joined(separator: ","))")
            if shown.count >= 3 {
                record("restore-after-jump", watch("restore-after-jump", shown, seconds: 0.9) { restore(shown) })
            }
            let fresh = id(max(1, count - 170))
            if controller.benchmarkJump(to: fresh, focus: true, animated: false) {
                settle(0.12)
                let landed = visible()
                print("chatblink fresh-jump visible=\(landed.map { String($0.id) }.joined(separator: ","))")
                if landed.count >= 1 {
                    record("fresh-jump-restore", watch("fresh-jump-restore", landed, seconds: 1.6, later: (0.1, { _ = restore(landed) })) { true })
                }
            }
        }

        runNews()

        if let alternatePeerId {
            if !openFocused("open-focused-cold", peerId: alternatePeerId, target: count - 30) { failures.append("open-focused-cold") }
            if !openFocused("open-focused-warm", peerId: alternatePeerId, target: count - 30) { failures.append("open-focused-warm") }
        }

        print("chatblink summary failures=\(failures.count) \(failures.joined(separator: ","))")
        return failures.isEmpty
    }
}
