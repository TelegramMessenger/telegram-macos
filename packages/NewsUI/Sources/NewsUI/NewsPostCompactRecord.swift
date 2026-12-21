import QuartzCore
import LoomAppKit
import TelegramTheme
import LoomCore
import LoomUI
import TelegramUtils
import Postbox
import TelegramCore

struct NewsPostRowTimes: Equatable {
    var fade: Double = 0

    mutating func advance(from previous: NewsPostRowItem, to item: NewsPostRowItem, now: Double) {
        if previous.feedback?.fading != true, item.feedback?.fading == true {
            fade = now
        }
        if item.feedback?.fading != true {
            fade = 0
        }
    }
}

struct NewsPostFresh: Equatable {
    let at: Double
    let delay: Double
    let first: Bool
    let last: Bool
    let landing: Bool

    var value: Value {
        .record(LoomRecord([
            "at": .double(at),
            "delay": .double(delay),
            "first": .bool(first),
            "last": .bool(last),
            "landing": .bool(landing),
        ]))
    }
}

struct NewsPostCascade: Equatable {
    let at: Double
    let delay: Double

    var value: Value {
        .record(["at": .double(at), "delay": .double(delay)])
    }
}

struct NewsPostBurst: Equatable {
    let kind: String
    let at: Double

    static let duration: Double = 1.0

    var value: Value {
        .record(["kind": .string(kind), "at": .double(at)])
    }
}

struct NewsReactionPulse: Equatable {
    let id: String
    let at: Double

    static let duration: Double = 1.0
}

struct NewsPostRowState: Equatable {
    var burst: NewsPostBurst?
    var reactionPulse: NewsReactionPulse?
    var reactionIcons: [String: String] = [:]
    var concealedReaction: String?
    var canReact = false
    var morphing = false
    var switches = 0
    var firstTileVisible = true
    var fresh: NewsPostFresh?
    var cascade: NewsPostCascade?
    var avatar = NewsStickyAvatars.RowAvatar.own
    var quiet = false
    var files: [Int: Double] = [:]
}

private extension CGRect {
    var slotFields: [String: Value] {
        ["y": .double(Double(minY)), "w": .double(Double(width)), "h": .double(Double(height))]
    }
}

extension NewsPostRowItem {
    var compactLayoutFrames: (text: CGRect, thumbnail: CGRect?) {
        let inset = compactLayout.inset
        let top = compactLayout.padding
        let text = CGRect(origin: CGPoint(x: inset, y: top + headerHeight + 4), size: compactTextSize)
        let thumbnail = hasThumbnail ? CGRect(x: width - inset - compactLayout.side, y: top, width: compactLayout.side, height: compactLayout.side) : nil
        return (text, thumbnail)
    }

    var thumbnailImage: (name: String, spec: NewsRowImages.Spec)? {
        guard hasThumbnail, let media = post.media, let message = post.mediaMessage else { return nil }
        let size = CGSize(width: compactLayout.side, height: compactLayout.side)
        return NewsRowImages.image(account: context.account, message: message, media: media, size: size)
    }

    var statusBadge: (emoji: Int64?, kind: String?, size: CGSize)? {
        guard let size = statusSize else { return nil }
        let peer = badgePeer
        if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
            return (peer.id.toInt64(), nil, size)
        }
        if peer.isVerified { return (nil, "verified", size) }
        if peer.isScam { return (nil, "scam", size) }
        if peer.isFake { return (nil, "fake", size) }
        if peer.isPremium { return (nil, "premium", size) }
        return nil
    }

    var imageSpecs: [String: NewsRowImages.Spec] {
        currentRecordParts.imageSpecs
    }

    var galleryTileNames: [String] {
        currentRecordParts.galleryTileNames
    }

    private var currentRecordParts: NewsPostRecordParts {
        let payload = currentPayload ?? buildPayload(width: payloadWidth ?? width, reason: "record")
        if payload.parts.matches(width: payload.measure.width) {
            return payload.parts
        }
        return makeRecordParts(payload.measure)
    }

    func headerFields(showsSelection: Bool = true) -> [String: Value] {
        let status = statusBadge
        var fields = [String: Value](minimumCapacity: 15)
        fields["identity"] = .string(post.identity)
        fields["name"] = .string(nameText)
        fields["date"] = .int(Int(post.message.timestamp))
        fields["dateText"] = .string(NewsPostDates.string(post.timestamp))
        fields["statusEmoji"] = status?.emoji.map { .int(Int($0)) } ?? .null
        fields["statusKind"] = status?.kind.map(Value.string) ?? .null
        fields["statusW"] = .double(Double(status?.size.width ?? 0))
        fields["statusH"] = .double(Double(status?.size.height ?? 0))
        fields["selected"] = .bool(showsSelection && isActive)
        fields["active"] = .bool(showsSelection && usesSelectedForeground)
        if post.timestamp != post.message.timestamp {
            fields["timeDate"] = .int(Int(post.timestamp))
        }
        return fields
    }

    func makeRecordParts(_ measure: NewsPostRowMeasure) -> NewsPostRecordParts {
        let expandedMode = isExpanded
        let thumbnail = expandedMode ? nil : thumbnailImage
        var specs: [String: NewsRowImages.Spec] = [:]
        if let thumbnail {
            specs[thumbnail.name] = thumbnail.spec
        }
        var fields = headerFields()
        let compactText = expandedMode ? nil : compactBody
        fields["text"] = compactText?.spans ?? .list([])
        fields["textPH"] = .double(0)
        if post.translating { fields["translating"] = .double(Double(measure.compactTextSize.height)) }
        if !expandedMode { fields["compact"] = compactLayout.value }
        fields["fontSize"] = .double(Double(theme.fontSize))
        fields["header"] = .double(Double(measure.headerHeight))
        fields["thumb"] = .string(thumbnail?.name ?? "")
        fields["files"] = expandedMode ? .list([]) : .list(NewsPostFile.items(post).enumerated().map { $0.element.value(id: $0.offset) })
        fields["thumbDuration"] = .string(thumbnail?.spec.duration ?? "")
        fields["thumbProtected"] = .bool(thumbnail?.spec.isProtected ?? false)
        fields["thumbKind"] = .string(thumbnail?.spec.mediaKind ?? "")
        fields["kind"] = .string("post")
        fields["mode"] = .string(expandedMode ? "expanded" : "compact")
        fields["height"] = .double(Double(measure.height))
        fields["width"] = .double(Double(measure.width))
        fields["swipes"] = .bool(swipes)
        fields["fading"] = .bool(feedback?.fading == true)
        fields["label"] = .string(accessibilityLabel)
        fields["value"] = .string(compactText?.text.spoken ?? accessibilityValue)
        fields["reader"] = .bool(post.locksDisplayMode)
        fields["cardMatch"] = isReader ? .string(NewsPostFeedbackRowItem.cardMatch(post.identity)) : .null
        let gallery = (expandedMode || hasThumbnail) ? post.galleryItems : []
        let expanded = expandedMode ? measure.expandedLayout.map { layout in
            expandedParts(layout, gallery: gallery, statusWidth: fields["statusW"] ?? .null, nameHeight: measure.nameHeight, specs: &specs)
        } : nil
        let sharesMedia: Bool
        if isReader {
            sharesMedia = false
        } else if let thumbnail = expandedMode ? thumbnailImage : thumbnail, let first = gallery.first {
            sharesMedia = first.0.id == post.mediaMessage?.id && post.media?.isEqual(to: first.1) == true && thumbnail.spec.drawsWholePicture
        } else {
            sharesMedia = false
        }
        return NewsPostRecordParts(width: measure.width, themeIdentity: ObjectIdentifier(theme), imageSpecs: specs,
                                   fields: fields, sharesMedia: sharesMedia, expanded: expanded)
    }

    private func expandedParts(_ layout: NewsExpandedPostLayout, gallery: [(Message, Media)], statusWidth: Value, nameHeight: CGFloat, specs: inout [String: NewsRowImages.Spec]) -> NewsPostExpandedParts {
        var fields: [String: Value] = [:]
        fields["nameH"] = .double(Double(nameHeight))
        fields["columnW"] = .double(Double(layout.columnWidth))
        fields["hasMore"] = .bool(layout.hasMore)
        fields["moreY"] = .double(Double(layout.bodyFrame.maxY))
        fields["statusW"] = statusWidth
        fields["galleryY"] = .double(Double(layout.galleryY))
        fields["galleryH"] = .double(Double(layout.gallerySize.height))
        fields["galleryW"] = .double(Double(layout.gallerySize.width))
        fields["grid"] = .bool(layout.isGrid)
        fields["gridW"] = .double(Double(layout.gallerySize.width))
        fields["username"] = isReader ? post.peer.addressName.flatMap { $0.isEmpty ? nil : Value.string($0) } ?? .null : .null
        fields["moreInline"] = moreInlineValue(layout)
        let tiles = tileParts(layout, gallery: gallery, specs: &specs)
        let files = layout.files.enumerated().map { index, file in
            let thumbnail = file.thumbnail(account: context.account)
            if let thumbnail {
                specs[thumbnail.name] = thumbnail.spec
            }
            return file.value(id: index, thumb: thumbnail?.name ?? "")
        }
        fields["files"] = files.isEmpty ? .null : .record(LoomRecord([
            "y": .double(Double(layout.filesY)),
            "rows": .list(files),
        ]))
        fields["actions"] = actionsValue(layout)
        return NewsPostExpandedParts(fields: fields, tiles: tiles.map(\.fields), tileNames: tiles.map(\.name),
                                     mount: layout.body?.mountKey(recommendation: post.recommendation(for: post.message.id), surface: post.surface), body: drawnBodyValue(layout), bodyFrame: layout.bodyFrame,
                                     previewFrame: layout.preview == nil ? nil : layout.previewFrame, preview: drawnPreviewValue(layout),
                                     reactions: layout.reactions?.chips.map { ($0, chipFields($0)) }, reactionsY: layout.reactionsY)
    }

    private func tileParts(_ layout: NewsExpandedPostLayout, gallery: [(Message, Media)], specs: inout [String: NewsRowImages.Spec]) -> [(fields: [String: Value], name: String)] {
        var tiles: [(fields: [String: Value], name: String)] = []
        tiles.reserveCapacity(min(gallery.count, layout.galleryItems.count))
        for (index, ((message, media), frame)) in zip(gallery, layout.galleryItems).enumerated() {
            let (name, spec) = NewsRowImages.image(account: context.account, message: message, media: media, size: frame.size, fits: isReader)
            var tile: [String: Value] = [:]
            tile["id"] = .int(index)
            tile["x"] = .double(Double(layout.isGrid ? frame.minX : frame.minX + layout.bodyFrame.minX))
            if layout.isGrid {
                tile["y"] = .double(Double(frame.minY))
            }
            tile["w"] = .double(Double(frame.width))
            tile["h"] = .double(Double(frame.height))
            specs[name] = spec
            tile["image"] = .string(name)
            let drawing = spec.drawingSize
            if isReader, spec.drawsWholePicture, abs(drawing.width - frame.width) > 1 || abs(drawing.height - frame.height) > 1 {
                tile["blur"] = .string(NewsRowImages.blurName(name))
            }
            tile["duration"] = .string(spec.duration)
            tile["protected"] = .bool(spec.isProtected)
            tile["mediaKind"] = .string(spec.mediaKind)
            tiles.append((tile, name))
        }
        return tiles
    }

    private func slotValue(source: String, mount: String, frame: CGRect) -> Value {
        var slot = frame.slotFields
        slot["source"] = .string(source)
        slot["mount"] = .string(mount)
        return .record(LoomRecord(slot))
    }

    private func drawnBodyValue(_ layout: NewsExpandedPostLayout) -> Value? {
        guard let body = layout.body, let spans = body.registration?.spans else { return nil }
        var fields = layout.bodyFrame.slotFields
        fields["s"] = spans
        fields["tx"] = .double(Double(body.textOrigin.x))
        fields["ty"] = .double(Double(body.textOrigin.y))
        return .record(LoomRecord(fields))
    }

    private func drawnPreviewValue(_ layout: NewsExpandedPostLayout) -> Value? {
        guard let content = layout.preview, let preview = content.drawnPreview, let registration = content.previewRegistration else { return nil }
        var fields = layout.previewFrame.slotFields
        fields["parts"] = registration.parts
        fields["under"] = preview.under
        fields["over"] = preview.over
        fields["anchors"] = preview.anchors
        fields["ox"] = .double(Double(preview.origin.x))
        fields["oy"] = .double(Double(preview.origin.y))
        return .record(LoomRecord(fields))
    }

    private func chipFields(_ chip: NewsPostReactionChip) -> [String: Value] {
        var fields: [String: Value] = [
            "id": .string(chip.id), "count": .string(chip.count), "chosen": .bool(chip.chosen),
            "w": .double(Double(chip.width)), "stars": .bool(chip.reaction == .stars), "emoji": .null, "file": .null,
        ]
        if case let .builtin(emoji) = chip.reaction {
            fields["emoji"] = .string(emoji)
        }
        return fields
    }

    private func reactionsValue(_ reactions: [(chip: NewsPostReactionChip, fields: [String: Value])], y: CGFloat, state: NewsPostRowState) -> Value {
        let icons = state.reactionIcons
        let chips: [Value] = reactions.map { chip, prepared in
            var fields = prepared
            fields["concealed"] = .bool(state.concealedReaction == chip.id)
            switch chip.reaction {
            case .builtin:
                if let icon = icons[chip.id] {
                    fields["file"] = .string(icon)
                }
            case let .custom(fileId):
                fields["file"] = .string(icons[chip.id] ?? "emoji:\(fileId)")
            case .stars:
                break
            }
            return .record(LoomRecord(fields))
        }
        return .record([
            "y": .double(Double(y)),
            "pulse": state.reactionPulse.map { .record(["id": .string($0.id), "at": .double($0.at)]) } ?? .null,
            "motion": .bool(!NewsMorphMotion.reducesMotion),
            "chips": .list(chips),
            "canReact": .bool(state.canReact),
        ])
    }

    private func moreInlineValue(_ layout: NewsExpandedPostLayout) -> Value {
        guard let point = layout.moreInline else { return .null }
        return .record(["x": .double(Double(point.x)), "y": .double(Double(point.y)), "w": .double(Double(NewsExpandedPostLayout.moreInlineWidth))])
    }

    private func actionsValue(_ layout: NewsExpandedPostLayout) -> Value {
        guard isReader, let y = layout.actionsY else { return .null }
        let attributes = post.message.attributes
        let thread = attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first
        let forwards = attributes.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }.first
        let views = attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first
        var fields: [String: Value] = [:]
        fields["y"] = .double(Double(y))
        fields["comments"] = .bool(thread != nil)
        fields["commentCount"] = thread.map { .int(Int($0.count)) } ?? .null
        fields["forward"] = .bool(!post.message.isCopyProtected())
        fields["forwards"] = forwards.map { .int(Int($0)) } ?? .null
        fields["views"] = views.map { .int(Int($0)) } ?? .null
        fields["feedback"] = .bool(feedback != nil)
        fields["liked"] = .bool(feedback?.liked == true)
        return .record(LoomRecord(fields))
    }

    private func expandedValue(_ parts: NewsPostExpandedParts, key: Int, shares: Bool, state: NewsPostRowState) -> Value {
        var fields = parts.fields
        fields["body"] = parts.body ?? (parts.mount.map { slotValue(source: "news-body:\(key)", mount: $0, frame: parts.bodyFrame) } ?? .null)
        fields["preview"] = parts.preview ?? .null
        fields["tiles"] = .list(parts.tiles.enumerated().map { index, tile in
            var tile = tile
            tile["match"] = .string(index == 0 && shares ? "news_media_\(key)" : "news_tile_\(key)_\(index)")
            return .record(LoomRecord(tile))
        })
        if !state.files.isEmpty, case let .record(files)? = fields["files"], case let .list(rows)? = files["rows"] {
            var patched = files.dictionary
            patched["rows"] = .list(rows.map { row in
                guard case let .record(fields) = row, let id = fields["id"]?.asInt, let progress = state.files[id] else { return row }
                var updated = fields.dictionary
                updated["progress"] = .double(progress)
                return .record(LoomRecord(updated))
            })
            fields["files"] = .record(LoomRecord(patched))
        }
        fields["avatarMode"] = .string(state.avatar.mode.rawValue)
        fields["avatarX"] = .double(Double(state.avatar.x))
        fields["bar"] = isReader ? .record(LoomRecord(["burst": state.burst?.value ?? .null, "motion": .bool(!NewsMorphMotion.reducesMotion)])) : .null
        fields["reactions"] = parts.reactions.map { reactionsValue($0, y: parts.reactionsY, state: state) } ?? .null
        return .record(LoomRecord(fields))
    }

    func record(key: Int, width: CGFloat, times: NewsPostRowTimes, avatar: String, state: NewsPostRowState) -> Value {
        let started = NewsFeedTrace.enabled ? CACurrentMediaTime() : 0
        let attached = currentPayload
        let prepared = NewsFeedTrace.enabled && (attached?.parts.matches(width: width > 0 ? width : self.width) ?? false)
        if width > 0 {
            _ = makeSize(width)
        }
        let value = recordValue(parts: currentRecordParts, key: key, times: times, avatar: avatar, state: state)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("record \(post.identity) parts \(prepared ? "hit" : (attached == nil ? "restored" : "built")) \(NewsFeedTrace.ms(from: started, digits: 3)) ms")
        }
        return value
    }

    func recordValue(parts: NewsPostRecordParts, key: Int, times: NewsPostRowTimes, avatar: String, state: NewsPostRowState) -> Value {
        let shares = parts.sharesMedia && state.firstTileVisible
        var fields = parts.fields
        let appearAt: Double = state.cascade?.at ?? feedback?.appearTime ?? 0
        let appearDelay: Double = state.cascade?.delay ?? NewsFeedbackTiming.appearDelay
        fields["key"] = .int(key)
        fields["thumbMatch"] = .string(shares ? "news_media_\(key)" : "news_thumb_\(key)")
        fields["avatar"] = .string(avatar)
        fields["hides"] = .bool(hidesSeparator || state.fresh.map { !$0.last } ?? false)
        fields["fadeAt"] = .double(times.fade)
        fields["appearAt"] = .double(appearAt)
        fields["appearDelay"] = .double(appearDelay)
        fields["morphing"] = .bool(state.morphing)
        fields["quiet"] = .bool(state.quiet)
        fields["switches"] = .int(state.switches)
        fields["fresh"] = state.fresh?.value ?? .null
        fields["x"] = parts.expanded.map { expandedValue($0, key: key, shares: shares, state: state) } ?? .null
        return .record(LoomRecord(fields))
    }

    #if DEBUG
    func checkRoundTrip(_ released: NewsPostRowPayload) {
        let state = NewsPostRowState()
        let times = NewsPostRowTimes()
        let before = recordValue(parts: released.parts, key: 0, times: times, avatar: "", state: state)
        let light = recordValue(parts: released.parts.released(compactTextHeight: released.measure.compactTextSize.height), key: 0, times: times, avatar: "", state: state)
        let rebuilt = makePayload(width: released.measure.width)
        let after = recordValue(parts: rebuilt.parts, key: 0, times: times, avatar: "", state: state)
        let record = NewsPostRowPayload.withoutHostIdentity(before) == NewsPostRowPayload.withoutHostIdentity(after)
        let shape = NewsPostRowPayload.shape(before) == NewsPostRowPayload.shape(light)
        let height = rebuilt.measure.height == released.measure.height
        NewsFeedTrace.log("payload check \(post.identity) record \(record) shape \(shape) height \(height)")
    }
    #endif
}

struct NewsPostRowMeasure {
    let width: CGFloat
    let height: CGFloat
    let headerHeight: CGFloat
    let nameHeight: CGFloat
    let compactTextSize: CGSize
    let expandedLayout: NewsExpandedPostLayout?
}

final class NewsPostRowPayload {
    let measure: NewsPostRowMeasure
    let parts: NewsPostRecordParts

    var expandedLayout: NewsExpandedPostLayout? { measure.expandedLayout }

    init(measure: NewsPostRowMeasure, parts: NewsPostRecordParts) {
        self.measure = measure
        self.parts = parts
    }

    #if DEBUG
    static let checksRoundTrip = ProcessInfo.processInfo.environment["TG_NEWS_PAYLOAD_CHECK"] == "1"

    static func withoutHostIdentity(_ value: Value) -> Value {
        switch value {
        case let .list(items):
            return .list(items.map(withoutHostIdentity))
        case let .record(record):
            var fields: [String: Value] = [:]
            for key in record.keys where key != "gen" && key != "host" {
                fields[key] = record[key].map(withoutHostIdentity) ?? .null
            }
            return .record(LoomRecord(fields))
        default:
            return value
        }
    }

    static func shape(_ value: Value) -> [String] {
        guard case let .record(record) = value else { return [] }
        var keys = record.keys
        if case let .record(expanded)? = record["x"] {
            keys += expanded.keys.map { "x." + $0 }
        }
        return keys.sorted()
    }
    #endif
}

struct NewsPostRecordParts {
    let width: CGFloat
    let themeIdentity: ObjectIdentifier
    let imageSpecs: [String: NewsRowImages.Spec]
    fileprivate var fields: [String: Value]
    fileprivate let sharesMedia: Bool
    fileprivate var expanded: NewsPostExpandedParts?

    var galleryTileNames: [String] { expanded?.tileNames ?? [] }

    func matches(width: CGFloat) -> Bool {
        self.width == width && themeIdentity == ObjectIdentifier(theme)
    }

    func released(compactTextHeight: CGFloat) -> NewsPostRecordParts {
        var parts = self
        if case let .list(spans)? = fields["text"], !spans.isEmpty {
            parts.fields["text"] = .list([])
            parts.fields["textPH"] = .double(Double(compactTextHeight))
        }
        parts.expanded = expanded?.released()
        return parts
    }
}

fileprivate struct NewsPostExpandedParts {
    let fields: [String: Value]
    let tiles: [[String: Value]]
    let tileNames: [String]
    let mount: String?
    var body: Value?
    let bodyFrame: CGRect
    let previewFrame: CGRect?
    var preview: Value?
    let reactions: [(chip: NewsPostReactionChip, fields: [String: Value])]?
    let reactionsY: CGFloat

    static func placeholder(_ frame: CGRect) -> Value {
        var fields = frame.slotFields
        fields["ph"] = .bool(true)
        return .record(LoomRecord(fields))
    }

    func released() -> NewsPostExpandedParts {
        var parts = self
        parts.body = mount != nil ? NewsPostExpandedParts.placeholder(bodyFrame) : nil
        parts.preview = previewFrame.map(NewsPostExpandedParts.placeholder)
        return parts
    }
}
