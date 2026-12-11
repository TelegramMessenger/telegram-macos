import Cocoa
import TGUIKit
import TelegramTheme
import ColorPalette
import Localization
import InlineStickerLayer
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
}

struct NewsPostCascade: Equatable {
    let at: Double
    let delay: Double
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
    var reactions: NewsReactionAccess?
    var morphing = false
    var switches = 0
    var firstTileVisible = true
    var fresh: NewsPostFresh?
    var cascade: NewsPostCascade?
    var avatar = NewsStickyAvatars.RowAvatar.own
    var quiet = false
    var files: [Int: Double] = [:]
}

enum NewsRowCascade {
    static let track = NewsFeedbackMotion.Track(response: 0.45, bounce: 0)

    static func value(_ cascade: NewsPostCascade?) -> Value {
        guard let cascade else { return .null }
        var record: [String: Value] = [:]
        record["at"] = .double(cascade.at)
        record["delay"] = .double(cascade.delay)
        record["duration"] = .double(track.duration)
        record["times"] = .list(track.times.map(Value.double))
        record["opacity"] = .list(track.progress.map(Value.double))
        record["y"] = .list(track.progress.map { Value.double(12 * (1 - $0)) })
        return .record(LoomRecord(record))
    }
}

enum NewsPostCompactMotion {
    static let record: Value = {
        let appear = NewsFeedbackMotion.Track(response: 0.45, bounce: 0)
        let lens = NewsFeedbackMotion.Track(response: 0.45, bounce: 0)
        let lensOpacity = NewsFeedbackMotion.Track(response: 0.315, bounce: 0)
        let total = NewsPostRowItem.freshDuration
        let fadeIn = 0.35 / total
        let hold = (3.4 + 0.35) / total
        var fresh: [String: Value] = [:]
        fresh["lens"] = lens.track(["scale": (1.3, 1)])
        fresh["lensOpacity"] = lensOpacity.track(["opacity": (0, 1)])
        fresh["duration"] = .double(total)
        fresh["times"] = .list([.double(0), .double(fadeIn), .double(hold), .double(1)])
        fresh["opacity"] = .list([.double(0), .double(1), .double(1), .double(0)])
        var record: [String: Value] = [:]
        record["appear"] = appear.track(["opacity": (0, 1), "y": (12, 0)])
        record["appearDelay"] = .double(NewsFeedbackTiming.appearDelay)
        record["fade"] = .double(NewsFeedbackTiming.fadeOut)
        record["fresh"] = .record(LoomRecord(fresh))
        return .record(LoomRecord(record))
    }()
}

private func newsHex(_ color: NSColor) -> String {
    let c = color.usingColorSpace(.sRGB) ?? color
    func byte(_ v: CGFloat) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
    return String(format: "#%02x%02x%02x%02x", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent), byte(c.alphaComponent))
}

func newsPostSpans(_ text: NSAttributedString) -> Value {
    var out: [Value] = []
    text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
        var span: [String: Value] = ["text": .string(text.attributedSubstring(from: range).string)]
        if let value = attrs[.strikethroughStyle] as? Int, value != 0 { span["strike"] = .bool(true) }
        if let value = attrs[.underlineStyle] as? Int, value != 0 { span["underline"] = .bool(true) }
        if attrs[TextInputAttributes.spoiler] != nil { span["spoiler"] = .bool(true) }
        if let sticker = attrs[TextInputAttributes.embedded] as? InlineStickerItem, case let .attribute(emoji) = sticker.source {
            span["emoji"] = .string("\(emoji.fileId)")
        }
        out.append(.record(LoomRecord(span)))
    }
    return .list(Array(out.prefix(LoomSpans.maxSpans)))
}

extension NewsPostRowItem {
    var compactHeaderHeight: CGFloat {
        headerHeight
    }

    var compactLayoutFrames: (text: CGRect, thumbnail: CGRect?) {
        let inset = NewsPostRowItem.horizontalInset
        let top = NewsPostRowItem.verticalInset
        let text = CGRect(origin: CGPoint(x: inset, y: top + compactHeaderHeight + 4), size: compactTextSize)
        let thumbnail = hasThumbnail ? CGRect(x: width - inset - NewsPostRowItem.thumbnailSize, y: top, width: NewsPostRowItem.thumbnailSize, height: NewsPostRowItem.thumbnailSize) : nil
        return (text, thumbnail)
    }

    static func swipeOption(_ id: String, _ title: String, icon: String, color: NSColor, iconColor: NSColor, removes: Bool = false) -> Value {
        .record([
            "id": .string(id), "title": .string(title), "icon": .string(icon),
            "color": .string(newsHex(color)), "iconColor": .string(newsHex(iconColor)), "textColor": .string(newsHex(theme.colors.grayText)),
            "destructive": .bool(false), "fill": .bool(removes),
        ])
    }

    var thumbnailImage: (name: String, spec: NewsRowImages.Spec)? {
        guard hasThumbnail, let media = post.media, let message = post.mediaMessage else { return nil }
        let square = CGSize(width: NewsPostRowItem.thumbnailSize, height: NewsPostRowItem.thumbnailSize)
        return (NewsRowImages.name(message: message, media: media, size: square), NewsRowImages.Spec(account: context.account, message: message, media: media, square: square))
    }

    var statusPresentation: (source: String, icon: String, size: CGSize)? {
        statusPresentation(selected: usesSelectedForeground)
    }

    func statusPresentation(selected: Bool) -> (source: String, icon: String, size: CGSize)? {
        guard let size = statusSize else { return nil }
        let peer = badgePeer
        if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
            return ("peerStatus:\(peer.id.toInt64())" + (selected ? ":selected" : ""), "", size)
        }
        let suffix = selected ? "Active" : ""
        if peer.isVerified { return ("", "icon.peerVerified" + suffix, size) }
        if peer.isScam { return ("", "icon.peerScam" + suffix, size) }
        if peer.isFake { return ("", "icon.peerFake" + suffix, size) }
        if peer.isPremium { return ("", "icon.peerPremium" + suffix, size) }
        return nil
    }

    var swipeLeading: Value {
        guard !isReader, !post.locksDisplayMode else { return .list([]) }
        let colors = theme.colors
        return .list([NewsPostRowItem.swipeOption("displayMode", isExpanded ? L.news.postRowItemCollapse : L.news.postRowItemExpand, icon: isExpanded ? "icon.newsCompact" : "icon.newsExpanded", color: colors.revealAction_accent_background, iconColor: colors.revealAction_accent_foreground)])
    }

    var swipeTrailing: Value {
        guard swipes else { return .list([]) }
        let colors = theme.colors
        if isReader {
            return .list([NewsPostRowItem.swipeOption("swipeNotInterested", L.news.postRowItemNotInterested, icon: "icon.newsNotInterested", color: colors.revealAction_destructive_background, iconColor: colors.revealAction_destructive_foreground, removes: true)])
        }
        return .list([
            NewsPostRowItem.swipeOption("interesting", L.news.postRowItemInteresting, icon: "icon.newsInteresting", color: colors.revealAction_accent_background, iconColor: colors.revealAction_accent_foreground),
            NewsPostRowItem.swipeOption("notInterested", L.news.postRowItemNotInterested, icon: "icon.newsNotInterested", color: colors.revealAction_destructive_background, iconColor: colors.revealAction_destructive_foreground),
        ])
    }

    var imageSpecs: [String: NewsRowImages.Spec] {
        currentRecordParts.imageSpecs
    }

    var galleryTileNames: [String] {
        currentRecordParts.galleryTileNames
    }

    var sharedMediaMatches: Bool {
        guard let thumbnail = thumbnailImage, let first = post.galleryItems.first else { return false }
        return first.0.id == post.mediaMessage?.id && post.media?.isEqual(to: first.1) == true && thumbnail.spec.drawsWholePicture
    }

    private var currentRecordParts: NewsPostRecordParts {
        let payload = ensurePayload()
        if payload.parts.matches(width: payload.measure.width) {
            return payload.parts
        }
        return makeRecordParts(payload.measure)
    }

    func makeRecordParts(_ measure: NewsPostRowMeasure) -> NewsPostRecordParts {
        let status = statusPresentation
        let expandedMode = isExpanded
        let thumbnail = expandedMode ? nil : thumbnailImage
        var specs: [String: NewsRowImages.Spec] = [:]
        if let thumbnail {
            specs[thumbnail.name] = thumbnail.spec
        }
        var fields: [String: Value] = [:]
        let compactText = expandedMode ? nil : compactBody.text
        fields["text"] = compactText.map { $0.length > 0 ? newsPostSpans($0) : .list([]) } ?? .list([])
        fields["textPH"] = .double(0)
        fields["fontSize"] = .double(Double(theme.fontSize))
        fields["header"] = .double(Double(measure.headerHeight))
        fields["status"] = .string(status?.source ?? "")
        fields["statusIcon"] = .string(status?.icon ?? "")
        fields["statusW"] = .double(Double(status?.size.width ?? 0))
        fields["statusH"] = .double(Double(status?.size.height ?? 0))
        fields["thumb"] = .string(thumbnail?.name ?? "")
        fields["files"] = expandedMode ? .list([]) : .list(NewsPostFile.items(post).enumerated().map { $0.element.value(id: $0.offset) })
        fields["thumbDuration"] = .string(thumbnail?.spec.duration ?? "")
        fields["thumbProtected"] = .bool(thumbnail?.spec.isProtected ?? false)
        fields["thumbLabel"] = .string(thumbnail?.spec.accessibilityLabel ?? "")
        fields["kind"] = .string("post")
        fields["mode"] = .string(expandedMode ? "expanded" : "compact")
        fields["height"] = .double(Double(measure.contentHeight + NewsPostRowItem.verticalInset * 2))
        fields["width"] = .double(Double(measure.width))
        fields["name"] = .string(nameText.string)
        fields["date"] = .int(Int(post.message.timestamp))
        fields["identity"] = .string(post.identity)
        fields["active"] = .bool(usesSelectedForeground)
        fields["selected"] = .bool(isActive)
        fields["leading"] = isReader ? .list([]) : swipeLeading
        fields["trailing"] = isReader ? .list([]) : swipeTrailing
        fields["fading"] = .bool(feedback?.fading == true)
        fields["label"] = .string(accessibilityLabel ?? "")
        fields["value"] = .string(compactText.map(TGUIKitAccessibility.spokenText) ?? accessibilityValue ?? "")
        fields["motion"] = NewsPostCompactMotion.record
        fields["reader"] = .bool(post.locksDisplayMode)
        fields["cardMatch"] = isReader ? .string(NewsPostFeedbackRowItem.cardMatch(post.identity)) : .null
        var tileNames: [String] = []
        let gallery = (expandedMode || hasThumbnail) ? post.galleryItems : []
        let expanded = expandedMode ? measure.expandedLayout.map { layout -> NewsPostExpandedParts in
            let parts = expandedParts(layout, gallery: gallery, status: status, nameHeight: measure.nameHeight, specs: &specs)
            for file in layout.files {
                if let thumb = file.thumbnail(account: context.account) {
                    specs[thumb.name] = thumb.spec
                }
            }
            tileNames = parts.tileNames
            return parts
        } : nil
        let sharesMedia: Bool
        if isReader {
            sharesMedia = false
        } else if let thumbnail = expandedMode ? thumbnailImage : thumbnail, let first = gallery.first {
            sharesMedia = first.0.id == post.mediaMessage?.id && post.media?.isEqual(to: first.1) == true && thumbnail.spec.drawsWholePicture
        } else {
            sharesMedia = false
        }
        return NewsPostRecordParts(width: measure.width, themeIdentity: ObjectIdentifier(theme), imageSpecs: specs, galleryTileNames: tileNames,
                                   fields: fields, sharesMedia: sharesMedia, expanded: expanded)
    }

    private func expandedParts(_ layout: NewsExpandedPostLayout, gallery: [(Message, Media)], status: (source: String, icon: String, size: CGSize)?, nameHeight: CGFloat, specs: inout [String: NewsRowImages.Spec]) -> NewsPostExpandedParts {
        var fields: [String: Value] = [:]
        fields["nameH"] = .double(Double(nameHeight))
        fields["columnW"] = .double(Double(layout.columnWidth))
        fields["hasMore"] = .bool(layout.hasMore)
        fields["moreTitle"] = .string(L.news.expandedPostViewShowMore)
        fields["moreY"] = .double(Double(layout.bodyFrame.maxY))
        fields["moreClip"] = .double(layout.hasMore ? 26 : 0)
        fields["statusW"] = .double(Double(status?.size.width ?? 0))
        fields["galleryY"] = .double(Double(layout.galleryFrame.minY))
        fields["galleryH"] = .double(Double(layout.gallerySize.height))
        fields["galleryW"] = .double(Double(layout.gallerySize.width))
        fields["selection"] = .string(newsHex(selectionBackgroundColor))
        fields["grid"] = .bool(layout.isGrid)
        fields["gridW"] = .double(Double(layout.gallerySize.width))
        fields["username"] = isReader ? post.peer.addressName.flatMap { $0.isEmpty ? nil : Value.string($0) } ?? .null : .null
        fields["moreInline"] = moreInlineValue(layout)
        fields["files"] = layout.files.isEmpty ? .null : .record(LoomRecord([
            "y": .double(Double(layout.filesFrame.minY)),
            "rows": .list(layout.files.enumerated().map { $0.element.value(id: $0.offset, thumb: $0.element.thumbnail(account: context.account)?.name ?? "") }),
        ]))
        let tiles = tileParts(layout, gallery: gallery, specs: &specs)
        let actions = actionsParts(layout)
        return NewsPostExpandedParts(fields: fields, tiles: tiles.map(\.fields), tileNames: tiles.map(\.name),
                                     hasBody: layout.body != nil, body: drawnBodyValue(layout), bodyFrame: layout.bodyFrame,
                                     previewFrame: layout.preview == nil ? nil : layout.previewFrame, preview: drawnPreviewValue(layout), bar: barParts(),
                                     reactions: reactionParts(layout), actions: actions?.fields, actionsHaveReactions: actions?.hasReactions ?? false)
    }

    private func tileParts(_ layout: NewsExpandedPostLayout, gallery: [(Message, Media)], specs: inout [String: NewsRowImages.Spec]) -> [(fields: [String: Value], name: String)] {
        var tiles: [(fields: [String: Value], name: String)] = []
        tiles.reserveCapacity(min(gallery.count, layout.galleryItems.count))
        for (index, ((message, media), frame)) in zip(gallery, layout.galleryItems).enumerated() {
            let spec = NewsRowImages.Spec(account: context.account, message: message, media: media, square: frame.size, fits: isReader)
            var tile: [String: Value] = [:]
            tile["id"] = .int(index)
            tile["x"] = .double(Double(layout.isGrid ? frame.minX - 60 : frame.minX))
            if layout.isGrid {
                tile["y"] = .double(Double(frame.minY))
            }
            tile["w"] = .double(Double(frame.width))
            tile["h"] = .double(Double(frame.height))
            let name = NewsRowImages.name(message: message, media: media, size: frame.size)
            specs[name] = spec
            tile["image"] = .string(name)
            let drawing = spec.drawingSize
            if isReader, spec.drawsWholePicture, abs(drawing.width - frame.width) > 1 || abs(drawing.height - frame.height) > 1 {
                tile["blur"] = .string(NewsRowImages.blurName(name))
            }
            tile["duration"] = .string(spec.duration)
            tile["protected"] = .bool(spec.isProtected)
            tile["label"] = .string(spec.accessibilityLabel)
            tiles.append((tile, name))
        }
        return tiles
    }

    private func slotValue(source: String, frame: CGRect) -> Value {
        var slot: [String: Value] = [:]
        slot["source"] = .string(source)
        slot["y"] = .double(Double(frame.minY))
        slot["w"] = .double(Double(frame.width))
        slot["h"] = .double(Double(frame.height))
        return .record(LoomRecord(slot))
    }

    private func drawnBodyValue(_ layout: NewsExpandedPostLayout) -> Value? {
        guard let body = layout.body, let spans = body.registration?.spans else { return nil }
        var fields: [String: Value] = [:]
        fields["s"] = spans
        fields["tx"] = .double(Double(body.textOrigin.x))
        fields["ty"] = .double(Double(body.textOrigin.y))
        fields["y"] = .double(Double(layout.bodyFrame.minY))
        fields["w"] = .double(Double(layout.bodyFrame.width))
        fields["h"] = .double(Double(layout.bodyFrame.height))
        return .record(LoomRecord(fields))
    }

    private func drawnPreviewValue(_ layout: NewsExpandedPostLayout) -> Value? {
        guard let content = layout.preview, let preview = content.drawnPreview, let registration = content.previewRegistration else { return nil }
        var fields: [String: Value] = [:]
        fields["parts"] = registration.parts
        fields["under"] = preview.under
        fields["over"] = preview.over
        fields["anchors"] = preview.anchors
        fields["ox"] = .double(Double(preview.origin.x))
        fields["oy"] = .double(Double(preview.origin.y))
        fields["y"] = .double(Double(layout.previewFrame.minY))
        fields["w"] = .double(Double(layout.previewFrame.width))
        fields["h"] = .double(Double(layout.previewFrame.height))
        return .record(LoomRecord(fields))
    }

    private func barParts() -> [String: Value]? {
        guard isReader else { return nil }
        var bar: [String: Value] = [:]
        bar["share"] = .bool(!post.message.isCopyProtected())
        bar["feedback"] = .bool(feedback != nil)
        bar["liked"] = .bool(feedback?.liked == true)
        bar["views"] = NewsPostRowItem.compactCount(post.message.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first)
        bar["forwards"] = NewsPostRowItem.compactCount(post.message.attributes.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }.first)
        return bar
    }

    static func compactCount(_ count: Int?) -> Value {
        guard let count, count > 0 else { return .null }
        return .string(count.prettyNumber)
    }

    private func reactionParts(_ layout: NewsExpandedPostLayout) -> NewsPostReactionParts? {
        guard let reactions = layout.reactions else { return nil }
        let colors = theme.colors
        let surface = theme.chat.bubbleBackgroundColor(true, true)
        let chips = reactions.chips.map { chip -> NewsPostReactionParts.Chip in
            let stars = chip.reaction == .stars
            let selection = stars ? GOLD : colors.accent
            let chipBg = surface.blended(withFraction: stars ? 0.2 : 0.15, of: stars ? GOLD : colors.accent) ?? colors.accent.withAlphaComponent(0.15)
            let chipFg = stars ? GOLD : (colors.isDark ? colors.text : colors.accent)
            var fields: [String: Value] = [
                "id": .string(chip.id), "count": .string(chip.count), "chosen": .bool(chip.chosen),
                "w": .double(Double(chip.width)), "h": .double(Double(NewsPostReactionsLayout.chipHeight)), "stars": .bool(stars), "emoji": .null, "file": .null,
                "bg": .string(newsHex(stars ? GOLD.withAlphaComponent(0.2) : colors.accent.withAlphaComponent(0.15))),
                "fg": .string(newsHex(stars ? GOLD : (colors.isDark ? colors.text : colors.accent))),
                "selection": .string(newsHex(selection)),
                "fgSelected": .string(newsHex(stars ? NSColor.white : colors.underSelectedColor)),
                "chipBg": .string(newsHex(chipBg)),
                "chipFg": .string(newsHex(chipFg)),
            ]
            switch chip.reaction {
            case let .builtin(emoji):
                fields["emoji"] = .string(emoji)
            case .custom:
                break
            case .stars:
                fields["starIcon"] = .string("icon.newsReactionStar")
            }
            return NewsPostReactionParts.Chip(id: chip.id, reaction: chip.reaction, fields: fields)
        }
        return NewsPostReactionParts(y: Double(layout.reactionsY), chips: chips, chosen: Set(reactions.chips.filter(\.chosen).map(\.id)))
    }

    private func reactionsValue(_ parts: NewsPostReactionParts, key: Int, state: NewsPostRowState) -> Value {
        let icons = state.reactionIcons
        let chips: [Value] = parts.chips.map { chip in
            var fields = chip.fields
            fields["concealed"] = .bool(state.concealedReaction == chip.id)
            switch chip.reaction {
            case .builtin:
                if let icon = icons[chip.id] {
                    fields["file"] = .string(icon)
                }
            case let .custom(fileId):
                fields["file"] = .string(icons[chip.id] ?? "emoji:\(fileId)")
            case .stars:
                fields["starEffect"] = .string("starsEffect:\(key)")
            }
            return .record(LoomRecord(fields))
        }
        let access = state.reactions
        let canReact = access?.canReact == true
        let add: [Value] = canReact ? (access?.addable ?? []).prefix(24).map { emoji in
            let id = "b:" + emoji
            return .record(["title": .string(emoji), "id": .list([.string("react:" + id), .int(key)]), "checked": .bool(parts.chosen.contains(id))])
        } : []
        return .record([
            "y": .double(parts.y),
            "pulse": state.reactionPulse.map { .record(["id": .string($0.id), "at": .double($0.at)]) } ?? .null,
            "motion": .bool(!NewsMorphMotion.reducesMotion),
            "chips": .list(chips),
            "canReact": .bool(canReact),
            "canAdd": .bool(!add.isEmpty),
            "add": .list(add),
        ])
    }

    private func moreInlineValue(_ layout: NewsExpandedPostLayout) -> Value {
        guard let point = layout.moreInline else { return .null }
        return .record(["x": .double(Double(point.x)), "y": .double(Double(point.y)), "w": .double(Double(NewsExpandedPostLayout.moreInlineWidth)), "title": .string(NewsExpandedPostLayout.moreInlineTitle)])
    }

    private func actionsParts(_ layout: NewsExpandedPostLayout) -> (fields: [String: Value], hasReactions: Bool)? {
        guard isReader, let y = layout.actionsY else { return nil }
        let attributes = post.message.attributes
        let thread = attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first
        let forwards = attributes.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }.first
        let views = attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first
        let reactions = post.message.effectiveReactions(isTags: false) ?? []
        let total = reactions.reduce(0) { $0 + Int($1.count) }
        func count(_ value: Int?) -> Value {
            guard let value, value > 0 else { return .null }
            return .string(value.prettyNumber)
        }
        var fields: [String: Value] = [:]
        fields["y"] = .double(Double(y))
        fields["comments"] = .bool(thread != nil)
        fields["commentCount"] = count(thread.map { Int($0.count) })
        fields["forward"] = .bool(!post.message.isCopyProtected())
        fields["forwards"] = count(forwards)
        fields["reactions"] = count(total)
        fields["reacted"] = .bool(reactions.contains { $0.isSelected })
        fields["views"] = count(views)
        fields["feedback"] = .bool(feedback != nil)
        fields["liked"] = .bool(feedback?.liked == true)
        return (fields, total > 0)
    }

    private func expandedValue(_ parts: NewsPostExpandedParts, key: Int, shares: Bool, state: NewsPostRowState) -> Value {
        var fields = parts.fields
        if let body = parts.body {
            fields["body"] = body
        } else {
            fields["body"] = parts.hasBody ? slotValue(source: "news-body:\(key)", frame: parts.bodyFrame) : .null
        }
        fields["preview"] = parts.preview ?? parts.previewFrame.map { slotValue(source: "news-preview:\(key)", frame: $0) } ?? .null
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
        if var bar = parts.bar {
            bar["burst"] = state.burst?.value ?? .null
            bar["motion"] = .bool(!NewsMorphMotion.reducesMotion)
            fields["bar"] = .record(LoomRecord(bar))
        } else {
            fields["bar"] = .null
        }
        fields["reactions"] = parts.reactions.map { reactionsValue($0, key: key, state: state) } ?? .null
        if var actions = parts.actions {
            let canReact = state.reactions?.canReact == true
            actions["showsReactions"] = .bool(parts.actionsHaveReactions || canReact)
            actions["canReact"] = .bool(canReact)
            fields["actions"] = .record(LoomRecord(actions))
        } else {
            fields["actions"] = .null
        }
        return .record(LoomRecord(fields))
    }

    private func freshValue(_ fresh: NewsPostFresh?) -> Value {
        guard let fresh else { return .null }
        var record: [String: Value] = [:]
        record["at"] = .double(fresh.at)
        record["delay"] = .double(fresh.delay)
        record["top"] = .double(fresh.first ? Double(NewsPostRowItem.blockCornerRadius) : 0)
        record["bottom"] = .double(fresh.last ? Double(NewsPostRowItem.blockCornerRadius) : 0)
        record["firstInset"] = .double(fresh.first ? Double(NewsPostRowItem.blockInsets.top) : 0)
        record["lastInset"] = .double(fresh.last ? Double(NewsPostRowItem.blockInsets.bottom) : 0)
        record["kind"] = .string(fresh.landing ? "landing" : "fresh")
        return .record(LoomRecord(record))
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
            NewsFeedTrace.log("record \(post.identity) parts \(prepared ? "hit" : (attached == nil ? "restored" : "built")) \(String(format: "%.3f", (CACurrentMediaTime() - started) * 1000)) ms")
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
        fields["time"] = .string(timeText.string)
        fields["hides"] = .bool(hidesSeparator || state.fresh.map { !$0.last } ?? false)
        fields["fadeAt"] = .double(times.fade)
        fields["appearAt"] = .double(appearAt)
        fields["appearDelay"] = .double(appearDelay)
        fields["morph"] = state.morphing ? NewsMorphMotion.record : NewsMorphMotion.idle
        fields["quiet"] = .bool(state.quiet)
        fields["switches"] = .int(state.switches)
        fields["fresh"] = freshValue(state.fresh)
        fields["x"] = parts.expanded.map { expandedValue($0, key: key, shares: shares, state: state) } ?? .null
        return .record(LoomRecord(fields))
    }

    #if DEBUG || LOOM_BENCH
    func checkRoundTrip(_ released: NewsPostRowPayload) {
        let state = NewsPostRowState()
        let times = NewsPostRowTimes()
        let before = recordValue(parts: released.parts, key: 0, times: times, avatar: "", state: state)
        let light = recordValue(parts: released.parts.released(compactTextHeight: released.measure.compactTextSize.height), key: 0, times: times, avatar: "", state: state)
        let rebuilt = makePayload(width: released.measure.width)
        let after = recordValue(parts: rebuilt.parts, key: 0, times: times, avatar: "", state: state)
        let record = NewsPostRowPayload.withoutHostIdentity(before) == NewsPostRowPayload.withoutHostIdentity(after)
        let shape = NewsPostRowPayload.shape(before) == NewsPostRowPayload.shape(light)
        let height = rebuilt.measure.contentHeight == released.measure.contentHeight
        NewsFeedTrace.log("payload check \(post.identity) record \(record) shape \(shape) height \(height)")
    }
    #endif
}

struct NewsPostRowMeasure {
    let width: CGFloat
    let contentHeight: CGFloat
    let headerHeight: CGFloat
    let nameHeight: CGFloat
    let compactTextSize: CGSize
    let expandedLayout: NewsExpandedPostLayout?
}

final class NewsPostRowPayload {
    let measure: NewsPostRowMeasure
    let parts: NewsPostRecordParts

    var width: CGFloat { measure.width }
    var contentHeight: CGFloat { measure.contentHeight }
    var expandedLayout: NewsExpandedPostLayout? { measure.expandedLayout }

    init(measure: NewsPostRowMeasure, parts: NewsPostRecordParts) {
        self.measure = measure
        self.parts = parts
    }

    #if DEBUG || LOOM_BENCH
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
    let galleryTileNames: [String]
    fileprivate let fields: [String: Value]
    fileprivate let sharesMedia: Bool
    fileprivate let expanded: NewsPostExpandedParts?

    func matches(width: CGFloat) -> Bool {
        self.width == width && themeIdentity == ObjectIdentifier(theme)
    }

    func released(compactTextHeight: CGFloat) -> NewsPostRecordParts {
        var fields = self.fields
        if case let .list(spans)? = fields["text"], !spans.isEmpty {
            fields["text"] = .list([])
            fields["textPH"] = .double(Double(compactTextHeight))
        }
        return NewsPostRecordParts(width: width, themeIdentity: themeIdentity, imageSpecs: imageSpecs, galleryTileNames: galleryTileNames,
                                   fields: fields, sharesMedia: sharesMedia, expanded: expanded?.released())
    }
}

fileprivate struct NewsPostExpandedParts {
    let fields: [String: Value]
    let tiles: [[String: Value]]
    let tileNames: [String]
    let hasBody: Bool
    let body: Value?
    let bodyFrame: CGRect
    let previewFrame: CGRect?
    let preview: Value?
    let bar: [String: Value]?
    let reactions: NewsPostReactionParts?
    let actions: [String: Value]?
    let actionsHaveReactions: Bool

    static func placeholder(_ frame: CGRect) -> Value {
        .record(LoomRecord(["ph": .bool(true), "y": .double(Double(frame.minY)), "w": .double(Double(frame.width)), "h": .double(Double(frame.height))]))
    }

    func released() -> NewsPostExpandedParts {
        NewsPostExpandedParts(fields: fields, tiles: tiles, tileNames: tileNames, hasBody: hasBody,
                              body: hasBody ? NewsPostExpandedParts.placeholder(bodyFrame) : nil, bodyFrame: bodyFrame,
                              previewFrame: previewFrame, preview: previewFrame.map(NewsPostExpandedParts.placeholder),
                              bar: bar, reactions: reactions, actions: actions, actionsHaveReactions: actionsHaveReactions)
    }
}

fileprivate struct NewsPostReactionParts {
    struct Chip {
        let id: String
        let reaction: MessageReaction.Reaction
        let fields: [String: Value]
    }

    let y: Double
    let chips: [Chip]
    let chosen: Set<String>
}
