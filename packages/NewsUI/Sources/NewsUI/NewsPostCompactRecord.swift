import Cocoa
import TGUIKit
import TelegramTheme
import ColorPalette
import Localization
import InlineStickerLayer
import LoomCore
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
}

struct NewsPostCascade: Equatable {
    let at: Double
    let delay: Double
}

struct NewsPostRowState: Equatable {
    var morphing = false
    var firstTileVisible = true
    var fresh: NewsPostFresh?
    var cascade: NewsPostCascade?
    var avatar = NewsStickyAvatars.RowAvatar.own
    var quiet = false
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
        max(NewsPostRowItem.avatarSize, nameLayout?.size.height ?? 0)
    }

    var compactLayoutFrames: (text: CGRect, thumbnail: CGRect?) {
        let inset = NewsPostRowItem.horizontalInset
        let top = NewsPostRowItem.verticalInset
        let text = CGRect(origin: CGPoint(x: inset, y: top + compactHeaderHeight + 4), size: compactBodyLayout?.size ?? .zero)
        let thumbnail = hasThumbnail ? CGRect(x: width - inset - NewsPostRowItem.thumbnailSize, y: top, width: NewsPostRowItem.thumbnailSize, height: NewsPostRowItem.thumbnailSize) : nil
        return (text, thumbnail)
    }

    static func swipeOption(_ id: String, _ title: String, icon: String, color: NSColor, iconColor: NSColor) -> Value {
        .record([
            "id": .string(id), "title": .string(title), "icon": .string(icon),
            "color": .string(newsHex(color)), "iconColor": .string(newsHex(iconColor)), "textColor": .string(newsHex(theme.colors.grayText)),
            "destructive": .bool(false), "fill": .bool(false),
        ])
    }

    var thumbnailImage: (name: String, spec: NewsRowImages.Spec)? {
        guard hasThumbnail, let media = post.media, let message = post.mediaMessage else { return nil }
        let square = CGSize(width: NewsPostRowItem.thumbnailSize, height: NewsPostRowItem.thumbnailSize)
        return (NewsRowImages.name(message: message, media: media, size: square), NewsRowImages.Spec(account: context.account, message: message, media: media, square: square))
    }

    var statusPresentation: (source: String, icon: String, size: CGSize)? {
        guard let size = statusSize else { return nil }
        let peer = badgePeer
        if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
            return ("peerStatus:\(peer.id.toInt64())" + (usesSelectedForeground ? ":selected" : ""), "", size)
        }
        let suffix = usesSelectedForeground ? "Active" : ""
        if peer.isVerified { return ("", "icon.peerVerified" + suffix, size) }
        if peer.isScam { return ("", "icon.peerScam" + suffix, size) }
        if peer.isFake { return ("", "icon.peerFake" + suffix, size) }
        if peer.isPremium { return ("", "icon.peerPremium" + suffix, size) }
        return nil
    }

    var swipeLeading: Value {
        let colors = theme.colors
        return .list([NewsPostRowItem.swipeOption("displayMode", isExpanded ? L.news.postRowItemCollapse : L.news.postRowItemExpand, icon: isExpanded ? "icon.newsCompact" : "icon.newsExpanded", color: colors.revealAction_accent_background, iconColor: colors.revealAction_accent_foreground)])
    }

    var swipeTrailing: Value {
        guard swipes else { return .list([]) }
        let colors = theme.colors
        return .list([
            NewsPostRowItem.swipeOption("interesting", L.news.postRowItemInteresting, icon: "icon.newsInteresting", color: colors.revealAction_accent_background, iconColor: colors.revealAction_accent_foreground),
            NewsPostRowItem.swipeOption("notInterested", L.news.postRowItemNotInterested, icon: "icon.newsNotInterested", color: colors.revealAction_destructive_background, iconColor: colors.revealAction_destructive_foreground),
        ])
    }

    var imageSpecs: [String: NewsRowImages.Spec] {
        var specs: [String: NewsRowImages.Spec] = [:]
        if let thumbnail = thumbnailImage {
            specs[thumbnail.name] = thumbnail.spec
        }
        guard isExpanded, let layout = expandedLayout else { return specs }
        for ((message, media), frame) in zip(post.galleryItems, layout.galleryItems) {
            specs[NewsRowImages.name(message: message, media: media, size: frame.size)] = NewsRowImages.Spec(account: context.account, message: message, media: media, square: frame.size)
        }
        return specs
    }

    var galleryTileNames: [String] {
        guard isExpanded, let layout = expandedLayout else { return [] }
        return zip(post.galleryItems, layout.galleryItems).map { NewsRowImages.name(message: $0.0.0, media: $0.0.1, size: $0.1.size) }
    }

    var sharedMediaMatches: Bool {
        guard let thumbnail = thumbnailImage, let first = post.galleryItems.first else { return false }
        return first.0.id == post.mediaMessage?.id && post.media?.isEqual(to: first.1) == true && thumbnail.spec.drawsWholePicture
    }

    private func compactFields(key: Int, shares: Bool) -> [String: Value] {
        let status = statusPresentation
        let thumbnail = thumbnailImage
        var fields: [String: Value] = [:]
        fields["text"] = compactBody.text.length > 0 ? newsPostSpans(compactBody.text) : .list([])
        fields["fontSize"] = .double(Double(theme.fontSize))
        fields["header"] = .double(Double(compactHeaderHeight))
        fields["status"] = .string(status?.source ?? "")
        fields["statusIcon"] = .string(status?.icon ?? "")
        fields["statusW"] = .double(Double(status?.size.width ?? 0))
        fields["statusH"] = .double(Double(status?.size.height ?? 0))
        fields["thumb"] = .string(thumbnail?.name ?? "")
        fields["thumbDuration"] = .string(thumbnail?.spec.duration ?? "")
        fields["thumbProtected"] = .bool(thumbnail?.spec.isProtected ?? false)
        fields["thumbLabel"] = .string(thumbnail?.spec.accessibilityLabel ?? "")
        fields["thumbMatch"] = .string(shares ? "news_media_\(key)" : "news_thumb_\(key)")
        return fields
    }

    private func tileValues(key: Int, layout: NewsExpandedPostLayout, shares: Bool) -> [Value] {
        var tiles: [Value] = []
        for (index, ((message, media), frame)) in zip(post.galleryItems, layout.galleryItems).enumerated() {
            let spec = NewsRowImages.Spec(account: context.account, message: message, media: media, square: frame.size)
            var tile: [String: Value] = [:]
            tile["id"] = .int(index)
            tile["x"] = .double(Double(frame.minX))
            tile["w"] = .double(Double(frame.width))
            tile["h"] = .double(Double(frame.height))
            tile["image"] = .string(NewsRowImages.name(message: message, media: media, size: frame.size))
            tile["duration"] = .string(spec.duration)
            tile["protected"] = .bool(spec.isProtected)
            tile["label"] = .string(spec.accessibilityLabel)
            tile["match"] = .string(index == 0 && shares ? "news_media_\(key)" : "news_tile_\(key)_\(index)")
            tiles.append(.record(LoomRecord(tile)))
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

    private func expandedValue(key: Int, shares: Bool, avatar: NewsStickyAvatars.RowAvatar) -> Value {
        guard isExpanded, let layout = expandedLayout else { return .null }
        let status = statusPresentation
        var fields: [String: Value] = [:]
        fields["nameH"] = .double(Double(nameLayout?.size.height ?? 0))
        fields["columnW"] = .double(Double(layout.columnWidth))
        fields["body"] = layout.body == nil ? .null : slotValue(source: "news-body:\(key)", frame: layout.bodyFrame)
        fields["preview"] = layout.preview == nil ? .null : slotValue(source: "news-preview:\(key)", frame: layout.previewFrame)
        fields["hasMore"] = .bool(layout.hasMore)
        fields["moreTitle"] = .string(L.news.expandedPostViewShowMore)
        fields["moreY"] = .double(Double(layout.bodyFrame.maxY))
        fields["moreClip"] = .double(layout.hasMore ? 26 : 0)
        fields["statusW"] = .double(Double(status?.size.width ?? 0))
        fields["galleryY"] = .double(Double(layout.galleryFrame.minY))
        fields["galleryH"] = .double(Double(layout.gallerySize.height))
        fields["galleryW"] = .double(Double(layout.gallerySize.width))
        fields["tiles"] = .list(tileValues(key: key, layout: layout, shares: shares))
        fields["selection"] = .string(newsHex(selectionBackgroundColor))
        fields["avatarMode"] = .string(avatar.mode.rawValue)
        fields["avatarX"] = .double(Double(avatar.x))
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
        return .record(LoomRecord(record))
    }

    func record(key: Int, width: CGFloat, times: NewsPostRowTimes, avatar: String, state: NewsPostRowState) -> Value {
        if width > 0 {
            _ = makeSize(width)
        }
        let shares = sharedMediaMatches && state.firstTileVisible
        var fields = compactFields(key: key, shares: shares)
        let appearAt: Double = state.cascade?.at ?? feedback?.appearTime ?? 0
        let appearDelay: Double = state.cascade?.delay ?? NewsFeedbackTiming.appearDelay
        fields["key"] = .int(key)
        fields["kind"] = .string("post")
        fields["mode"] = .string(isExpanded ? "expanded" : "compact")
        fields["height"] = .double(Double(height))
        fields["width"] = .double(Double(self.width))
        fields["avatar"] = .string(avatar)
        fields["name"] = .string(nameText.string)
        fields["time"] = .string(timeText.string)
        fields["active"] = .bool(usesSelectedForeground)
        fields["selected"] = .bool(isActive)
        fields["hides"] = .bool(hidesSeparator || state.fresh.map { !$0.last } ?? false)
        fields["leading"] = swipeLeading
        fields["trailing"] = swipeTrailing
        fields["fading"] = .bool(feedback?.fading == true)
        fields["fadeAt"] = .double(times.fade)
        fields["appearAt"] = .double(appearAt)
        fields["appearDelay"] = .double(appearDelay)
        fields["label"] = .string(accessibilityLabel ?? "")
        fields["value"] = .string(accessibilityValue ?? "")
        fields["motion"] = NewsPostCompactMotion.record
        fields["morph"] = state.morphing ? NewsMorphMotion.record : NewsMorphMotion.idle
        fields["quiet"] = .bool(state.quiet)
        fields["fresh"] = freshValue(state.fresh)
        fields["x"] = expandedValue(key: key, shares: shares, avatar: state.avatar)
        return .record(LoomRecord(fields))
    }
}
