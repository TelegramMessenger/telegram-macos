import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import AvatarUI
import ShortPeerRow
import TelegramTheme
import TelegramUtils
import TelegramMediaResources
import LoomCore
import LoomUI

enum ChatHeaderTitleParts {
    static let emptyActivity: Value = .record(["on": .bool(false), "kind": .string("")])
    static let hostedAvatar: Value = .record(["mode": .string("hosted"), "live": .string(""), "liveOn": .bool(false)])
    static let emptyMark: Value = .record(["on": .bool(false), "image": .string("")])
    static let emptyTopic: Value = .record(["on": .bool(false), "image": .string("")])

    static func themeKey() -> String {
        String(UInt(bitPattern: ObjectIdentifier(theme).hashValue), radix: 36)
    }
}

enum ChatHeaderActivityLoom {
    static let typingFrames = 42
    static let recordingFrames = 42
    static let uploadingFrames = 105
    static let stickerFrames = 120
    static let height: CGFloat = 20

    static func size(_ animation: ChatActivityAnimation) -> NSSize {
        switch animation {
        case .choosingSticker:
            return choosingStickerActivitySize
        default:
            return NSMakeSize(26, 20)
        }
    }

    static func offsetY(_ animation: ChatActivityAnimation) -> CGFloat {
        animation == .choosingSticker ? -1 : -4
    }

    private static func n(_ value: CGFloat) -> Value {
        .double(Double(value))
    }

    private static func list(_ values: [CGFloat]) -> Value {
        .list(values.map { .double(Double($0)) })
    }

    private static func samples(_ count: Int) -> [CGFloat] {
        (0 ..< count).map { CGFloat($0) / CGFloat(count) }
    }

    static func shapeColor(_ color: NSColor) -> NSColor {
        NSColor(rgb: color.rgb)
    }

    static func value(animation: ChatActivityAnimation, layout: TextViewLayout?, theme activity: ActivitiesTheme?) -> Value {
        guard let layout, let activity, animation != .none else { return ChatHeaderTitleParts.emptyActivity }
        let indicator = size(animation)
        let color = activity.textColor
        var fields: [String: Value] = [
            "on": .bool(true),
            "text": .string(layout.attributedString.string),
            "color": .string(color.loomSRGBHex),
            "shape": .string(shapeColor(color).loomSRGBHex),
            "iw": n(indicator.width),
            "ih": n(indicator.height),
            "iy": n(offsetY(animation)),
            "w": n(layout.layoutSize.width + indicator.width),
            "h": n(layout.layoutSize.height),
        ]
        switch animation {
        case .text, .none:
            fields["kind"] = .string("typing")
            fields["d"] = .double(0.7)
            fields["dots"] = typing()
        case .recording:
            fields["kind"] = .string("recording")
            fields["d"] = .double(0.7)
            fields["arcs"] = recording()
        case .uploading:
            fields["kind"] = .string("uploading")
            fields["d"] = .double(1.75)
            fields["base"] = .string(NSColor(rgb: activity.backgroundColor.rgb).loomSRGBHex)
            fields["overlay"] = .string(NSColor(rgb: color.rgb, alpha: 0.3).loomSRGBHex)
            uploading(&fields)
        case .choosingSticker:
            fields["kind"] = .string("sticker")
            fields["d"] = .double(2.0)
            sticker(&fields)
        }
        return .record(LoomRecord(fields))
    }

    static func typing() -> Value {
        let values = samples(typingFrames)
        let frames = values.map { typingDotsFrame($0) }
        let maxDiameter: CGFloat = 5
        return .list((0 ..< 3).map { index in
            let rest = frames[0][index].rect
            return .record([
                "k": .string(String(index)),
                "x": n(rest.midX - maxDiameter / 2),
                "y": n(height - rest.midY - maxDiameter / 2),
                "s": list(frames.map { $0[index].rect.width / maxDiameter }),
                "o": list(frames.map { $0[index].alpha }),
            ])
        })
    }

    static func recording() -> Value {
        let values = samples(recordingFrames)
        let frames = values.map { recordingArcsFrame($0) }
        let center = NSMakePoint(recordingActivityArcCenter.x, height - recordingActivityArcCenter.y)
        let cosine = cos(recordingActivityArcAngle)
        let sine = sin(recordingActivityArcAngle)
        return .list((0 ..< 3).map { index in
            let radii = frames.map { $0[index].radius }
            let size = 2 * (radii.max() ?? 0) + 3
            return .record([
                "k": .string(String(index)),
                "size": n(size),
                "x": n(center.x - size / 2),
                "y": n(center.y - size / 2),
                "w": list(radii.map { 2 * $0 + 3 }),
                "capX": n(center.x - 1.5),
                "capY": n(center.y - 1.5),
                "cx": list(radii.map { $0 * cosine }),
                "cu": list(radii.map { -$0 * sine }),
                "cd": list(radii.map { $0 * sine }),
                "o": list(frames.map { $0[index].alpha }),
            ])
        })
    }

    static func uploading(_ fields: inout [String: Value]) {
        let track = uploadingActivityTrack
        let top = height - track.maxY
        let last = uploadingBarFrame(CGFloat(uploadingFrames - 1) / CGFloat(uploadingFrames))
        let first = uploadingBarFrame(0)
        fields["track"] = .record(["x": n(track.minX), "y": n(top), "w": n(track.width), "h": n(track.height)])
        fields["bar"] = .record([
            "x": n(first.minX),
            "y": n(top),
            "w": n(first.width),
            "h": n(first.height),
            "xs": list([0, last.minX - first.minX]),
        ])
    }

    static func sticker(_ fields: inout [String: Value]) {
        let count = CGFloat(stickerFrames)
        let stretch = count / (count - 1)
        let keys: [CGFloat] = [0, 0.25, 0.5, 0.75, (count - 1) / count]
        let frames = keys.map { choosingStickerFrame($0) }
        let rest = choosingStickerFrame(0.25)
        let offsets = frames.map { $0.leftEye.midX - rest.leftEye.midX }
        let heights = frames.map { $0.leftEye.height }
        let pupils = frames.map { $0.leftPupil.midX - $0.leftEye.midX }
        fields["t"] = list(keys.map { min(1, $0 * stretch) })
        fields["left"] = n(rest.leftEye.midX)
        fields["right"] = n(rest.rightEye.midX)
        fields["ox"] = list(offsets)
        fields["eo"] = list(heights.map { ($0 + 1) / 7 })
        fields["ei"] = list(heights.map { ($0 - 1) / 10 })
        fields["px"] = list(pupils)
    }
}

enum ChatHeaderTitleStatusMark {
    static func image(_ peer: Peer) -> CGImage? {
        guard peer.isFake || peer.isScam || peer.isPremium || peer.isVerified else { return nil }
        guard (peer.isPremium && peer.emojiStatus == nil) || !peer.isPremium || peer.isFake || peer.isScam || peer.isVerified else { return nil }
        if peer.isVerified {
            return theme.icons.verifyDialog
        } else if peer.isScam {
            return theme.icons.scam
        } else if peer.isFake {
            return theme.icons.fake
        } else if peer.isPremium {
            let under = theme.colors.accent
            return theme.resourceCache.image(Int32(under.rgb + 1004), {
                generatePremium(false, color: under, small: true)
            })
        }
        return nil
    }

    static func isStatic(_ peer: Peer) -> Bool {
        if peer.isFake || peer.isScam {
            return true
        }
        return peer.emojiStatus == nil
    }
}

struct ChatHeaderTitleAvatarSpec {
    let peer: Peer
    let representation: TelegramMediaImageRepresentation?
    let nameColor: PeerNameColor?
    let letters: [String]
    let disableForum: Bool

    var deleted: Bool {
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            return true
        }
        return false
    }

    var key: String {
        let photo = representation?.resource.id.stringRepresentation ?? "-"
        let color = nameColor.map { String(describing: $0) } ?? "-"
        return "\(peer.id.toInt64()):\(photo):\(letters.joined(separator: ",")):\(color):\(disableForum ? 1 : 0):\(deleted ? 1 : 0)"
    }

    static func plain(_ peer: Peer) -> ChatHeaderTitleAvatarSpec {
        ChatHeaderTitleAvatarSpec(peer: peer, representation: peer.smallProfileImage, nameColor: peer.namePeerColor, letters: TelegramUtilsHooks.shared.peerLetters(peer), disableForum: true)
    }
}

enum ChatHeaderTitleAvatarSource {
    case peer(ChatHeaderTitleAvatarSpec)
    case icon(String)
}

final class ChatHeaderTitlePartsImages {
    static let prefix = "chatHeaderPart:"
    private let account: Account
    private var images: [String: CGImage] = [:]
    private var topics: [String: TelegramMediaFile] = [:]
    private var avatars: [String: ChatHeaderTitleAvatarSpec] = [:]

    init(account: Account) {
        self.account = account
    }

    func avatar(_ spec: ChatHeaderTitleAvatarSpec) -> String {
        let name = Self.prefix + "avatar:" + spec.key + ":" + ChatHeaderTitleParts.themeKey()
        if avatars[name] == nil {
            avatars = [name: spec]
        }
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func register(_ kind: String, _ image: CGImage) -> String {
        let name = Self.prefix + kind + ":" + String(UInt(bitPattern: ObjectIdentifier(image).hashValue), radix: 36)
        if images[name] == nil {
            images = images.filter { !$0.key.hasPrefix(Self.prefix + kind + ":") }
            images[name] = image
        }
        return name
    }

    func topic(_ file: TelegramMediaFile) -> String {
        let name = Self.prefix + "topic:" + file.resource.id.stringRepresentation + ":" + ChatHeaderTitleParts.themeKey()
        if topics[name] == nil {
            topics = [name: file]
        }
        return name
    }

    static func icon(_ kind: String, side: CGFloat) -> String {
        prefix + "icon:" + kind + ":" + String(Int(side)) + ":" + ChatHeaderTitleParts.themeKey()
    }

    static func hole(side: CGFloat) -> (path: String, width: CGFloat, height: CGFloat, y: CGFloat) {
        let inset: CGFloat = 2
        let radius = side / 2 + inset
        let left = ChatHeaderTitleLoomView.companionOffset - inset
        let cx = left + radius
        let cy = radius
        let k = radius * 0.5522847498
        func f(_ value: CGFloat) -> String {
            String(format: "%.4f", Double(value))
        }
        let rect = "M0 \(f(inset)) H\(f(side)) V\(f(side + inset)) H0 Z"
        let circle = "M\(f(cx + radius)) \(f(cy)) C\(f(cx + radius)) \(f(cy + k)) \(f(cx + k)) \(f(cy + radius)) \(f(cx)) \(f(cy + radius)) C\(f(cx - k)) \(f(cy + radius)) \(f(cx - radius)) \(f(cy + k)) \(f(cx - radius)) \(f(cy)) C\(f(cx - radius)) \(f(cy - k)) \(f(cx - k)) \(f(cy - radius)) \(f(cx)) \(f(cy - radius)) C\(f(cx + k)) \(f(cy - radius)) \(f(cx + radius)) \(f(cy - k)) \(f(cx + radius)) \(f(cy)) Z"
        return (rect + " " + circle, left + radius * 2, radius * 2, -inset)
    }

    static func plain(side: CGFloat) -> (path: String, width: CGFloat, height: CGFloat, y: CGFloat) {
        let value = String(format: "%.4f", Double(side))
        return ("M0 0 H\(value) V\(value) H0 Z", side, side, 0)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = images[name] {
            update(image, false)
            return nil
        }
        let rest = name.dropFirst(Self.prefix.count)
        if rest.hasPrefix("icon:") {
            let parts = rest.split(separator: ":")
            guard parts.count >= 3, let side = Int(parts[2]) else { return nil }
            let disposable = (Self.iconSignal(String(parts[1]), side: CGFloat(side)) |> deliverOnMainQueue).start(next: { image in
                update(image, false)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        if rest.hasPrefix("topic:"), let file = topics[name] {
            return Self.topicImage(file, side: 30, update: update)
        }
        if rest.hasPrefix("avatar:"), let spec = avatars[name] {
            let disposable = (Self.avatarSignal(spec, account: account, size: size, scale: scale) |> deliverOnMainQueue).start(next: { image, animated in
                update(image, animated)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        return nil
    }

    static func avatarSignal(_ spec: ChatHeaderTitleAvatarSpec, account: Account, size: CGSize, scale: CGFloat) -> Signal<(CGImage?, Bool), NoError> {
        if spec.deleted {
            let icon = theme.icons.deletedAccount
            return generateEmptyPhoto(size, type: .icon(colors: theme.colors.peerColors(Int(spec.peer.id.id._internalGetInt64Value() % 7)), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(size.height - 20, 50))), cornerRadius: nil), bubble: spec.peer.isMonoForum) |> map { ($0, false) }
        }
        let photo: PeerPhoto = .peer(spec.peer, spec.representation, spec.nameColor, spec.letters, nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(12), synchronousLoad: false, disableForum: spec.disableForum)
    }

    static func iconSignal(_ kind: String, side: CGFloat) -> Signal<CGImage?, NoError> {
        let size = NSMakeSize(side, side)
        let icon: CGImage
        let inset: CGFloat
        switch kind {
        case "replies":
            icon = theme.icons.chat_replies_avatar
            inset = 14
        case "notes":
            icon = theme.icons.chat_my_notes
            inset = 4
        default:
            icon = theme.icons.searchSaved
            inset = 12
        }
        return generateEmptyPhoto(size, type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(size.width - inset, size.height - inset)), cornerRadius: nil), bubble: false)
    }

    static func topicImage(_ file: TelegramMediaFile, side: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let size = NSMakeSize(side, side)
        if let resource = file.resource as? LocalBundleResource {
            guard let image = NSImage(named: resource.name)?.precomposed(resource.color, scale: System.backingScale) else { return nil }
            let fitted = resource.resize ? image.backingSize.aspectFitted(size) : image.backingSize
            update(generateImage(size, scale: System.backingScale, rotatedContext: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.draw(image, in: CGRect(origin: CGPoint(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2), size: fitted))
            }), false)
            return nil
        }
        guard let resource = file.resource as? ForumTopicIconResource, let make = TelegramUtilsHooks.shared.topicImage else { return nil }
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets(), emptyColor: nil)
        let disposable = (make(resource.title, resource.bgColors, resource.strokeColors) |> map { data -> CGImage? in
            let context = data.execute(arguments, data.data)
            context?.isContent = true
            return context?.generateDisplayImage()
        } |> deliverOnMainQueue).start(next: { image in
            update(image, false)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

enum ChatHeaderStoryRingLoom {
    static let maxOuterInset: CGFloat = 3
    static let dashEnd: Double = 0.0333

    struct Ring: Equatable {
        var hasUnseen: Bool
        var closeFriends: Bool
        var live: Bool
        var total: Int
        var unseen: Int
    }

    private static func f(_ value: CGFloat) -> String {
        String(format: "%.4f", Double(value))
    }

    private static func round4(_ value: CGFloat) -> CGFloat {
        (value * 10000).rounded() / 10000
    }

    static func activeColors(_ ring: Ring) -> [NSColor] {
        if theme.colors.parent.isMonochrome {
            let accent = theme.colors.accent
            let muted = theme.colors.darkGrayText
            if ring.live {
                return [accent, accent]
            }
            return ring.closeFriends ? [muted, accent] : [accent, muted]
        }
        if ring.live {
            return [NSColor(rgb: 0xFF3777), NSColor(rgb: 0xFF2D55)]
        }
        if ring.closeFriends {
            return [NSColor(rgb: 0x7CD636), NSColor(rgb: 0x26B470)]
        }
        return [NSColor(rgb: 0x34C76F), NSColor(rgb: 0x3DA1FD)]
    }

    static func inactiveColors() -> [NSColor] {
        if theme.colors.isDark {
            let color = theme.colors.grayText.withAlphaComponent(0.5)
            return [color, color]
        }
        return [NSColor(rgb: 0xD8D8E1), NSColor(rgb: 0xD8D8E1)]
    }

    static func loadingColors(_ ring: Ring) -> [NSColor] {
        if ring.hasUnseen {
            return ring.closeFriends ? [NSColor(rgb: 0x7CD636), NSColor(rgb: 0x26B470)] : [NSColor(rgb: 0x34C76F), NSColor(rgb: 0x3DA1FD)]
        }
        return inactiveColors()
    }

    static func arcs(center: CGPoint, radius: CGFloat, segments: [(start: CGFloat, end: CGFloat)]) -> (path: String, bounds: CGRect) {
        var commands: [String] = []
        let cg = CGMutablePath()
        func point(_ angle: CGFloat) -> CGPoint {
            CGPoint(x: round4(center.x + cos(angle) * radius), y: round4(center.y + sin(angle) * radius))
        }
        for segment in segments {
            let sweep = segment.end - segment.start
            let pieces = max(1, Int(ceil(abs(sweep) / (.pi / 2) - 1e-9)))
            let step = sweep / CGFloat(pieces)
            let k = 4.0 / 3.0 * tan(step / 4)
            var current = segment.start
            let first = point(current)
            commands.append("M\(f(first.x)) \(f(first.y))")
            cg.move(to: first)
            for _ in 0 ..< pieces {
                let next = current + step
                let a = CGPoint(x: cos(current), y: sin(current))
                let b = CGPoint(x: cos(next), y: sin(next))
                let c1 = CGPoint(x: round4(center.x + radius * (a.x - k * a.y)), y: round4(center.y + radius * (a.y + k * a.x)))
                let c2 = CGPoint(x: round4(center.x + radius * (b.x + k * b.y)), y: round4(center.y + radius * (b.y - k * b.x)))
                let end = point(next)
                commands.append("C\(f(c1.x)) \(f(c1.y)) \(f(c2.x)) \(f(c2.y)) \(f(end.x)) \(f(end.y))")
                cg.addCurve(to: end, control1: c1, control2: c2)
                current = next
            }
        }
        return (commands.joined(separator: " "), cg.boundingBoxOfPath)
    }

    static func circle(center: CGPoint, radius: CGFloat) -> (path: String, bounds: CGRect) {
        arcs(center: center, radius: radius, segments: [(0, .pi / 2), (.pi / 2, .pi), (.pi, .pi * 1.5), (.pi * 1.5, .pi * 2)])
    }

    private static func stroke(_ key: String, colors: [NSColor], path: (path: String, bounds: CGRect), width: CGFloat) -> Value {
        .record([
            "k": .string(key),
            "colors": .list(colors.map { .string($0.loomSRGBHex) }),
            "path": .string(path.path),
            "lw": .double(Double(width)),
            "x": .double(Double(path.bounds.minX)),
            "y": .double(Double(path.bounds.minY)),
            "w": .double(Double(path.bounds.width)),
            "h": .double(Double(path.bounds.height)),
        ])
    }

    static func value(_ ring: Ring, available: CGFloat, loading: Bool) -> Value {
        let diameter = available + maxOuterInset * 2
        let size = diameter
        let center = CGPoint(x: size / 2, y: size / 2)
        let lineWidth: CGFloat = ring.hasUnseen ? 2 : 1
        let active = activeColors(ring)
        let inactive = inactiveColors()
        var passes: [Value] = []
        let spacing: CGFloat = 3
        var segmented = false
        if !ring.live, ring.total > 1, spacing >= 2, ring.total < 50 {
            let radius = (diameter - lineWidth) * 0.5
            let angularSpacing = spacing / radius
            let circleLength = CGFloat.pi * 2 * radius
            let segmentLength = (circleLength - spacing * CGFloat(ring.total)) / CGFloat(ring.total)
            let segmentAngle = segmentLength / radius
            if segmentLength >= 1 {
                segmented = true
                func range(_ from: Int, _ to: Int) -> [(start: CGFloat, end: CGFloat)] {
                    guard from < to else { return [] }
                    return (from ..< to).map { index in
                        let start = CGFloat(index) * (angularSpacing + segmentAngle) - CGFloat.pi * 0.5 + angularSpacing * 0.5
                        return (start, start + segmentAngle)
                    }
                }
                let seen = range(0, ring.total - ring.unseen)
                let fresh = range(ring.total - ring.unseen, ring.total)
                if !seen.isEmpty {
                    passes.append(stroke("seen", colors: inactive, path: arcs(center: center, radius: radius, segments: seen), width: lineWidth))
                }
                if !fresh.isEmpty {
                    passes.append(stroke("unseen", colors: active, path: arcs(center: center, radius: radius, segments: fresh), width: lineWidth))
                }
            }
        }
        if !segmented {
            let radius = (diameter - lineWidth) * 0.5
            let colors = ring.live || ring.hasUnseen ? active : inactive
            passes.append(stroke("full", colors: colors, path: circle(center: center, radius: radius), width: lineWidth))
        }
        let dashRadius = (diameter - 2) * 0.5
        let dash = stroke("dash", colors: loadingColors(ring), path: circle(center: center, radius: dashRadius), width: lineWidth)
        let count = 1.0 / dashEnd
        return .record([
            "on": .bool(true),
            "size": .double(Double(size)),
            "loading": .bool(loading),
            "passes": .list(passes),
            "dash": dash,
            "dashEnd": .double(dashEnd),
            "count": .double(Double(Int(count))),
            "step": .double(360 / count),
        ])
    }
}

struct ChatHeaderTitlePartsInput {
    var activity: ChatActivitiesModel?
    var avatar: ChatHeaderTitleAvatarSource?
    var avatarHidden: Bool
    var avatarSize: CGFloat
    var hasCompanions: Bool
    var story: PeerExpiringStoryListContext.State?
    var live: CGImage?
    var topicFile: TelegramMediaFile?
    var statusPeer: Peer?
    var statusSize: NSSize
}

extension ChatHeaderTitleLoomView {
    static func avatarSource(_ chatInteraction: ChatInteraction, peerView: PeerView?) -> ChatHeaderTitleAvatarSource? {
        let context = chatInteraction.interactionContext
        if let avatarPeer = chatInteraction.mode.customChatContents?.avatarPeer {
            return .peer(.plain(avatarPeer))
        }
        guard let peerView, let peer = peerViewMainPeer(peerView) else {
            return nil
        }
        if peer.id == repliesPeerId {
            return .icon("replies")
        } else if peer.id == context.peerId, chatInteraction.mode.isSavedMessagesThread {
            return .icon("notes")
        } else if peer.id == context.peerId {
            return .icon("saved")
        }
        if peer.isMonoForum, let main = peerViewMonoforumMainPeer(peerView) {
            return .peer(ChatHeaderTitleAvatarSpec(peer: peer, representation: main.smallProfileImage, nameColor: main.namePeerColor, letters: TelegramUtilsHooks.shared.peerLetters(main), disableForum: !main.groupAccess.canManageDirect))
        }
        return .peer(.plain(peer))
    }

    static func topicFile(_ presentation: ChatPresentationInterfaceState) -> TelegramMediaFile? {
        guard let threadInfo = presentation.threadInfo, threadInfo.info.icon == nil, let make = TelegramUtilsHooks.shared.topicFile else { return nil }
        return make(threadInfo.info.title, threadInfo.info.iconColor, presentation.chatLocation.threadId == 1)
    }

    func installParts() {
        guard let view = loomScreen?.view else { return }
        view.inactivePauseRootId = documentKey.isEmpty ? "activities" : documentKey + "|activities"
        view.pausesWhenInactive = true
    }

    func fillParts(_ state: inout ChatHeaderTitleLoomState, _ input: ChatHeaderTitlePartsInput) {
        guard let images = images as? ChatHeaderTitleImages else { return }
        let parts = images.parts
        if let model = input.activity {
            state.act = ChatHeaderActivityLoom.value(animation: model.rendered.animation, layout: model.rendered.layout, theme: model.theme)
        } else {
            state.act = ChatHeaderTitleParts.emptyActivity
        }
        if let peer = input.statusPeer, ChatHeaderTitleStatusMark.isStatic(peer), let image = ChatHeaderTitleStatusMark.image(peer) {
            let size = image.backingSize
            var rect = NSRect(origin: .zero, size: input.statusSize).focus(size)
            rect.origin.x = 0
            state.mark = .record([
                "on": .bool(true),
                "image": .string(parts.register("status", image)),
                "x": .double(Double(rect.minX)),
                "y": .double(Double(rect.minY)),
                "w": .double(Double(size.width)),
                "h": .double(Double(size.height)),
            ])
        } else {
            state.mark = ChatHeaderTitleParts.emptyMark
        }
        if let file = input.topicFile {
            state.topicIcon = .record(["on": .bool(true), "image": .string(parts.topic(file))])
        } else {
            state.topicIcon = ChatHeaderTitleParts.emptyTopic
        }
        state.av = avatarValue(input, parts: parts)
    }

    private func avatarValue(_ input: ChatHeaderTitlePartsInput, parts: ChatHeaderTitlePartsImages) -> Value {
        guard let source = input.avatar else {
            drawsAvatar = false
            ringShown = nil
            return ChatHeaderTitleParts.hostedAvatar
        }
        drawsAvatar = true
        let size = input.avatarSize
        var fields: [String: Value] = ["live": .string(""), "liveOn": .bool(false)]
        if let live = input.live {
            let liveSize = live.backingSize
            fields["liveOn"] = .bool(true)
            fields["live"] = .string(parts.register("live", live))
            fields["liveW"] = .double(Double(liveSize.width))
            fields["liveH"] = .double(Double(liveSize.height))
            fields["liveX"] = .double(Double((size - liveSize.width) / 2))
            fields["liveY"] = .double(Double(size - liveSize.height))
        }
        if input.avatarHidden {
            ringShown = nil
            fields["mode"] = .string("none")
            return .record(LoomRecord(fields))
        }
        let story = input.story.flatMap { $0.items.isEmpty ? nil : $0 }
        let inset: CGFloat = story != nil ? ChatHeaderStoryRingLoom.maxOuterInset : 0
        let side = size - inset * 2
        let image: String
        switch source {
        case let .peer(spec):
            image = parts.avatar(spec)
        case let .icon(kind):
            image = ChatHeaderTitlePartsImages.icon(kind, side: size)
        }
        fields["mode"] = .string("drawn")
        fields["image"] = .string(image)
        fields["size"] = .double(Double(size))
        fields["side"] = .double(Double(side))
        fields["inset"] = .double(Double(inset))
        let appear = ringShown == false && story != nil
        let insetMoves = ringShown != nil && ringShown != (story != nil)
        fields["ia"] = .double(insetMoves ? 0.2 : 0)
        ringShown = story != nil
        if let story {
            let ring = ChatHeaderStoryRingLoom.Ring(hasUnseen: story.hasUnseen, closeFriends: story.hasUnseenCloseFriends, live: story.hasLiveItems, total: story.items.count, unseen: story.unseenCount)
            var value = ChatHeaderStoryRingLoom.value(ring, available: size - inset * 2, loading: false)
            if case var .record(record) = value {
                record["appear"] = .bool(appear)
                value = .record(record)
            }
            fields["ring"] = value
        } else {
            fields["ring"] = .record(["on": .bool(false)])
        }
        let hole = input.hasCompanions ? ChatHeaderTitlePartsImages.hole(side: size) : ChatHeaderTitlePartsImages.plain(side: size)
        fields["holeOn"] = .bool(input.hasCompanions)
        fields["holePath"] = .string(hole.path)
        fields["holeW"] = .double(Double(hole.width))
        fields["holeH"] = .double(Double(hole.height))
        fields["holeY"] = .double(Double(hole.y))
        return .record(LoomRecord(fields))
    }

    func loadingParts(_ value: Value) -> Value {
        guard storyLoading, case var .record(fields) = value, case var .record(ring)? = fields["ring"], ring["on"] == .bool(true) else { return value }
        ring["loading"] = .bool(true)
        fields["ring"] = .record(ring)
        return .record(fields)
    }

    static func avatarElementId(documentKey: String) -> String {
        documentKey.isEmpty ? "avatar" : documentKey + "|avatar"
    }

    var avatarInteractionView: NSView? {
        guard drawsAvatar else { return nil }
        return loomScreen?.view.interactionView(id: ChatHeaderTitleLoomView.avatarElementId(documentKey: documentKey))
    }

    var avatarImageInteractionView: NSView? {
        guard drawsAvatar else { return nil }
        return loomScreen?.view.interactionView(id: "avatar.image")
    }

    func pushStoryLoading(_ signal: Signal<Never, NoError>) -> Disposable {
        let show = DispatchWorkItem { [weak self] in
            self?.setStoryLoading(true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: show)
        let finish: () -> Void = { [weak self] in
            show.cancel()
            self?.setStoryLoading(false)
        }
        let disposable = (signal |> deliverOnMainQueue).start(completed: finish)
        return ActionDisposable {
            disposable.dispose()
            Queue.mainQueue().async(finish)
        }
    }
}

extension ChatHeaderBubblesView {
    var storyTransitionControl: NSView? {
        loomTitleView?.avatarInteractionView ?? avatarStoryControl
    }

    func pushStoryLoading(signal: Signal<Never, NoError>) -> Disposable {
        if let title = loomTitleView, title.drawsAvatar {
            return title.pushStoryLoading(signal)
        }
        return avatarStoryControl.pushLoadingStatus(signal: signal)
    }
}
