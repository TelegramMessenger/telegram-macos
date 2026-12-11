import Cocoa
import CoreText
import InAppSettings
import InstantPageRendering
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import HostedRows
import TGUIKit

protocol ChatLoomRichDocumentHost: HostedRowItem {
    var context: any AccountContextProtocol { get }
    var chatInteraction: ChatInteraction { get }
    var message: Message? { get }
    var presentation: TelegramPresentationTheme { get }
    var richDocumentLayout: InstantPageV2Layout { get }
    var richDocumentDownload: AutomaticMediaDownloadSettings { get }
    var richDocumentAutoplay: AutoplayMediaPreferences { get }
    var richDocumentMediaCorners: ImageCorners? { get }
    var richDocumentBubbled: Bool { get }
}

protocol ChatLoomRichRevealHost: ChatLoomRichDocumentHost {
    var isStreaming: Bool { get }
    var richCostMap: InstantPageV2RevealCostMap? { get }
    var loomRevealedRichContentSize: CGSize { get }
    func loomApplyRevealProgress(cursor: Int, draftCursors: [InstantPageV2RevealCostMap.DraftSegmentKey: Int])
    func loomFinishReveal()
}

enum ChatLoomRichShowMore {
    private static var expanded: Set<MessageId> = []
    private static let lock = NSLock()

    static func isExpanded(_ messageId: MessageId) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return expanded.contains(messageId)
    }

    static func setExpanded(_ messageId: MessageId, _ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if value {
            expanded.insert(messageId)
        } else {
            expanded.remove(messageId)
        }
    }
}

extension ChatLoomDrawnRichText {
    static func cutMask(_ data: (CGImage, NSEdgeInsets), bands: [CGRect], incoming: Bool, bubble: CGRect, richTop: CGFloat) -> CGImage? {
        let zones = bands.map { CGRect(x: 0, y: richTop - bubble.minY + $0.minY, width: bubble.width, height: $0.height) }
        let size = bubble.size
        let cuts = ChatUnsupportedPapercutEdges.resolveBands(zones, backgroundSize: size)
        guard !cuts.isEmpty else { return nil }
        return ChatLoomDrawnRichTextImages.composedCut(data, size: size, cuts: cuts, incoming: incoming)
    }

    static func cutBackdrop(_ backdrop: ChatLoomBubbleBackdrop, mask: CGImage) -> ChatLoomBubbleBackdrop {
        ChatLoomBubbleBackdrop(frame: backdrop.frame, fill: backdrop.fill, mask: backdrop.fill, slice: "slice 0.0 0.0 0.0 0.0",
                               assetScale: System.backingScale, maskName: ChatLoomDrawnGeneratedImages.name(mask))
    }

    static func panels(_ items: [InstantPageV2UnsupportedItem], context: any AccountContextProtocol, origin: CGPoint, chrome: inout ChatLoomDrawnChrome) -> Bool {
        let blurred = !context.isLite(.blur)
        var index = 0
        for unsupported in items {
            guard let layout = unsupported.layout as? ChatUnsupportedPapercutLayout else { return false }
            for panel in layout.frostedPanels(in: unsupported.frame, offsetBy: origin) {
                index += 1
                var element = ChatLoomDrawnElement.rect("rtPanel\(index)", panel.rect, color: blurred ? .clear : panel.flatColor, radius: panel.cornerRadius)
                element.continuous = false
                element.clip = true
                if blurred { element.material = panel.blurTint }
                if let mask = panel.mask {
                    element.custom = "rtMaskPanel"
                    element.extra = ["mn": .string(ChatLoomDrawnGeneratedImages.name(mask))]
                }
                guard chrome.element(element) else { return false }
            }
        }
        return true
    }

    static func mediaControl(argument: String, item: HostedRowItem, size: NSSize) -> LoomNativeControl? {
        guard let item = item as? ChatLoomRichDocumentHost else { return nil }
        let parts = argument.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let index = Int(parts[1]) else { return nil }
        switch parts[0] {
        case "m":
            guard parts.count == 6, let media = item.richDocumentLayout.allMedias().first(where: { $0.index == index }) else { return nil }
            return ChatLoomDrawnRichTextMediaControl(item: item, media: media, isFile: parts[2] == "1", spoiler: parts[3] == "1",
                                                     square: parts[4] == "1", flags: parts[5], size: size)
        case "model":
            guard let media = item.richDocumentLayout.allMedias().first(where: { $0.index == index }),
                  let file = media.media as? TelegramMediaFile,
                  let (parent, parameters) = mediaConfig(item)(file, size, index, true) else { return nil }
            return ChatLoomDrawnRichMediaStatus.modelControl(file: file, message: parent, parameters: parameters, context: item.context)
        default:
            return nil
        }
    }

    static func mediaConfig(_ item: ChatLoomRichDocumentHost) -> (Media, CGSize, Int, Bool) -> (parent: Message, parameters: ChatMediaLayoutParameters)? {
        return { [weak item] media, size, mediaIndex, isFile in
            guard let item = item, let message = item.message else { return nil }
            let context = item.context
            let interaction = item.chatInteraction
            let parent = message.withUpdatedMedia([media])
            let presentation = ChatMediaPresentation.make(for: parent, account: context.account, renderType: .bubble, theme: item.presentation)
            let automaticDownload = item.richDocumentDownload.isDownloable(message.withUpdatedMedia([media]))
            if let map = media as? TelegramMediaMap {
                let scale: CGFloat = 2.0
                var pw = max(1, Int((size.width > 0 ? size.width : 320) * scale))
                var ph = max(1, Int((size.height > 0 ? size.height : 120) * scale))
                let maxW = 1280
                if pw > maxW {
                    ph = Int(CGFloat(ph) * CGFloat(maxW) / CGFloat(pw))
                    pw = maxW
                }
                let resource = MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: Int32(pw), height: Int32(ph), zoom: 15)
                let parameters = ChatMediaMapLayoutParameters(map: map, resource: resource, presentation: presentation, automaticDownload: true, execute: {
                    openLocationPreview(context: context, map: map, peer: parent.effectiveAuthor, messageId: parent.id)
                }, imageSize: size.width > 0 && size.height > 0 ? size : nil, cornerRadius: item.richDocumentBubbled ? 0 : 8)
                return (parent, parameters)
            }
            if isFile, let file = media as? TelegramMediaFile {
                let parameters = ChatMediaLayoutParameters.layout(
                    for: file,
                    isWebpage: true,
                    chatInteraction: interaction,
                    presentation: presentation,
                    automaticDownload: automaticDownload,
                    isIncoming: parent.isIncoming(context.account, true),
                    isFile: true,
                    autoplayMedia: item.richDocumentAutoplay,
                    isChatRelated: true,
                    isCopyProtected: message.isCopyProtected(cachedData: interaction.presentation.cachedData)
                )
                return (parent, parameters)
            }
            if let file = media as? TelegramMediaFile, file.isMusic || file.isVoice {
                var audioParent = parent
                var isWebpage = true
                if file.isMusic {
                    let medias = item.richDocumentLayout.allMedias().filter { ($0.media as? TelegramMediaFile)?.isMusic == true }
                    let messages = expandSharedMediaMessages([message], where: sharedMediaPredicate(for: .music))
                    if let index = medias.firstIndex(where: { $0.index == mediaIndex }), index < messages.count {
                        audioParent = messages[index]
                        isWebpage = false
                    }
                }
                let parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: isWebpage, chatInteraction: interaction, presentation: presentation, automaticDownload: automaticDownload, isIncoming: audioParent.isIncoming(context.account, true), autoplayMedia: item.richDocumentAutoplay, isChatRelated: true)
                parameters.feedInteraction = interaction
                parameters.chatLocationInput = interaction.chatLocationInput
                parameters.chatMode = interaction.mode
                return (audioParent, parameters)
            }
            weak var weakParameters: ChatMediaGalleryParameters?
            let parameters = ChatMediaGalleryParameters(
                showMedia: { [weak item] _ in
                    guard let item, let realParent = item.message else { return }
                    let medias = item.richDocumentLayout.allMedias().filter {
                        $0.media is TelegramMediaImage || (($0.media as? TelegramMediaFile)?.isVideo ?? false)
                    }
                    guard let firstIndex = medias.firstIndex(where: { $0.index == mediaIndex })
                        ?? medias.firstIndex(where: { $0.media.isEqual(to: media) }) else { return }
                    showInstantViewGallery(context: item.context, medias: medias, firstIndex: firstIndex, firstStableId: nil, parent: realParent, nil, weakParameters)
                },
                showMessage: { _ in },
                isWebpage: true,
                media: media,
                automaticDownload: automaticDownload,
                autoplayMedia: item.richDocumentAutoplay
            )
            parameters.feedInteraction = interaction
            weakParameters = parameters
            return (parent, parameters)
        }
    }
}

final class ChatLoomDrawnRichTextMediaControl: LoomNativeControl {
    private let content: ChatMediaContentView

    init?(item: ChatLoomRichDocumentHost, media: InstantPageMedia, isFile: Bool, spoiler: Bool, square: Bool, flags: String, size: NSSize) {
        guard size.width > 0, size.height > 0,
              let (parent, parameters) = ChatLoomDrawnRichText.mediaConfig(item)(media.media, size, media.index, isFile) else { return nil }
        if spoiler { parameters.forceSpoiler = true }
        _ = parameters.makeLabelsForWidth(size.width)
        var position: LayoutPositionFlags = []
        if flags.contains("t") { position.insert(.top) }
        if flags.contains("b") { position.insert(.bottom) }
        if flags.contains("l") { position.insert(.left) }
        if flags.contains("r") { position.insert(.right) }
        if !position.isEmpty {
            parameters.bubbleCorners = { [weak item] in
                item?.richDocumentMediaCorners
            }
        }
        let contentClass: ChatMediaContentView.Type
        if isFile, media.media is TelegramMediaFile {
            contentClass = ChatFileContentView.self
        } else {
            contentClass = ChatLayoutUtils.contentNode(for: media.media)
        }
        let view = contentClass.init(frame: NSRect(origin: .zero, size: size))
        (view as? ChatInteractiveContentView)?.squareCorners = square
        view.update(with: media.media, size: size, context: item.context, parent: parent, parameters: parameters, animated: false,
                    positionFlags: position.isEmpty ? nil : position)
        view.updateLayout(size: size, transition: .immediate)
        self.content = view
    }

    var view: NSView { content }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

extension ChatLoomDrawnRichTextReveal {
    static var streams: [AnyHashable: Entry] = [:]

    static func prune(now: Double, keeping: AnyHashable) {
        let freed = streams.filter { $0.key != keeping && $0.value.item == nil && now - $0.value.drawn > freedLifetime }.map { $0.key }
        for key in freed {
            streams.removeValue(forKey: key)
            scheduled.removeValue(forKey: key)
        }
    }

    struct Entry {
        weak var item: (any ChatLoomRichRevealHost)?
        var streams: [Key: Stream]
        var drawn: Double
    }

    static func isActive(_ item: any ChatLoomRichRevealHost) -> Bool {
        ChatLoomDrawnRichText.engineReveal && streams[item.stableId] != nil
    }

    static func end(_ item: any ChatLoomRichRevealHost) {
        guard streams.removeValue(forKey: item.stableId) != nil else { return }
        scheduled[item.stableId] = nil
        item.loomFinishReveal()
    }

    static func observe(_ streams: [Key: Stream], item: any ChatLoomRichRevealHost, costMap: InstantPageV2RevealCostMap, now: Double) -> [Key: Stream] {
        func fresh(_ length: Int, noAnimate: Bool) -> Stream {
            Stream(start: now, initialCount: noAnimate ? length : 0, initialLength: length, observations: noAnimate ? [] : [(now, length)],
                   finalized: nil, latest: length, noAnimate: noAnimate)
        }
        if costMap.draftSegments.isEmpty {
            var stream = streams[.main] ?? fresh(costMap.total, noAnimate: instant)
            if item.isStreaming, stream.latest != costMap.total {
                stream.observations.append((now, costMap.total))
                stream.latest = costMap.total
            }
            if !item.isStreaming, stream.finalized == nil {
                stream.finalized = (now, costMap.total)
                stream.latest = costMap.total
            }
            return [.main: stream]
        }
        var next: [Key: Stream] = [:]
        for segment in costMap.draftSegments {
            let key = Key.segment(segment.key)
            if segment.noAnimate || instant {
                next[key] = fresh(segment.cost, noAnimate: true)
                continue
            }
            var stream = streams[key] ?? fresh(segment.cost, noAnimate: false)
            if stream.latest != segment.cost {
                stream.observations.append((now, segment.cost))
                stream.latest = segment.cost
            }
            next[key] = stream
        }
        return next
    }

    static func plan(_ item: any ChatLoomRichRevealHost, pieces: [ChatLoomDrawnRichTextContent.Piece]) -> Plan? {
        let costMap = item.richCostMap ?? item.richDocumentLayout.computeRevealCostMap()
        let now = CACurrentMediaTime()
        let previous = streams[item.stableId]
        prune(now: now, keeping: item.stableId)
        let updated = observe(previous?.streams ?? [:], item: item, costMap: costMap, now: now)
        if !item.isStreaming, let previous, !observed(previous.streams, updated), now - previous.drawn > horizon {
            end(item)
            return Plan(pieces: pieces, keyframes: [:])
        }
        streams[item.stableId] = Entry(item: item, streams: updated, drawn: now)
        let runs = updated.mapValues { simulate($0, now: now) }
        if !item.isStreaming, !costMap.draftSegments.isEmpty || runs.values.allSatisfy(\.complete) {
            end(item)
            return Plan(pieces: pieces, keyframes: [:])
        }
        var times = Set<Double>()
        for run in runs.values { run.samples.forEach { times.insert($0.time) } }
        let timeline = times.sorted()
        guard !timeline.isEmpty else { return nil }
        func counts(at time: Double) -> (main: Int, draft: [InstantPageV2RevealCostMap.DraftSegmentKey: Int]) {
            var main = 0
            var draft: [InstantPageV2RevealCostMap.DraftSegmentKey: Int] = [:]
            for (key, run) in runs {
                let count = run.samples.last(where: { $0.time <= time })?.count ?? run.samples.first?.count ?? 0
                switch key {
                case .main: main = count
                case let .segment(segment): draft[segment] = count
                }
            }
            return (main, draft)
        }
        let layout = item.richDocumentLayout
        var reveals: [[InstantPageV2ItemReveal]] = []
        var sizes: [CGSize] = []
        for time in timeline {
            let state = counts(at: time)
            reveals.append(costMap.resolvedReveal(revealedCount: state.main, layout: layout, draftCursors: state.draft))
            sizes.append(costMap.revealedContentSize(revealedCount: state.main, layout: layout, draftCursors: state.draft))
        }
        let current = counts(at: timeline[0])
        let previousSize = item.loomRevealedRichContentSize
        item.loomApplyRevealProgress(cursor: current.main, draftCursors: current.draft)
        if previousSize != item.loomRevealedRichContentSize {
            DispatchQueue.main.async { [weak item] in item?.noteHeightOfRow(animated: false) }
        }
        var change: Double?
        for index in 1 ..< max(1, timeline.count) where sizes[index] != sizes[0] {
            change = timeline[index]
            break
        }
        if change == nil, let last = timeline.last, last > 0 { change = last }
        schedule(item, after: change)

        var keyframes: [String: [Keyframe]] = [:]
        var kept: [ChatLoomDrawnRichTextContent.Piece] = []
        var textIds: [Int: [String]] = [:]
        for piece in pieces {
            guard let id = pieceId(piece), let top = topIndex(id) else {
                kept.append(piece)
                continue
            }
            guard top < reveals[0].count else {
                kept.append(piece)
                continue
            }
            let first = reveals[0][top]
            if case .hidden = first { continue }
            let all = reveals.map { $0[top] }
            if all.allSatisfy({
                switch $0 {
                case .full: return true
                case let .details(_, _, cursor, _): return cursor >= costMap.total
                default: return false
                }
            }) {
                kept.append(piece)
                continue
            }
            guard case .text = layout.items[top] else { return nil }
            if case .text = piece {
                textIds[top, default: []].append(id)
            } else if case .element = piece {
                guard all.allSatisfy({ if case .hidden = $0 { return false }; return true }) else { return nil }
            } else {
                return nil
            }
            kept.append(piece)
        }
        for (top, ids) in textIds {
            guard ids.count == 1, let id = ids.first else { return nil }
            var frames: [Keyframe] = []
            for (index, time) in timeline.enumerated() {
                guard let count = characters(reveals[index][top]) else { return nil }
                if frames.last?.count != count { frames.append(Keyframe(time: time, count: count)) }
            }
            keyframes[id] = frames
        }
        return Plan(pieces: kept, keyframes: keyframes)
    }

    static func schedule(_ item: any ChatLoomRichRevealHost, after delay: Double?) {
        guard let delay, delay > 0 else { return }
        let fire = CACurrentMediaTime() + delay
        if let existing = scheduled[item.stableId], existing <= fire { return }
        scheduled[item.stableId] = fire
        let stableId = item.stableId
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak item] in
            guard scheduled[stableId] == fire else { return }
            scheduled[stableId] = nil
            if let item { ChatLoomDrawnRichTextRefresh.invalidate(item) }
        }
    }
}
