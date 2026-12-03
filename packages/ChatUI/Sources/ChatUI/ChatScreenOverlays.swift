import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramContext
import TelegramTheme
import TelegramMediaUtils
import LoomCore
import LoomUI

struct ChatScreenText: Equatable {
    var text: String
    var size: CGFloat
    var weight: String
    var color: NSColor
    var frame: NSRect
    var lines: Int
    var center: Bool

    static func measure(_ attributed: NSAttributedString, lines: Int, width: CGFloat, center: Bool) -> ChatScreenText {
        let layout = TextViewLayout(attributed, maximumNumberOfLines: lines > 0 ? Int32(lines) : INT32_MAX, truncationType: .end, alignment: center ? .center : .left)
        layout.measure(width: width)
        let font = (attributed.length > 0 ? attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil) ?? .normal(.text)
        let color = (attributed.length > 0 ? attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil) ?? presentation.colors.text
        let weight = (font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat ?? 0
        return ChatScreenText(text: attributed.string, size: font.pointSize, weight: weight >= NSFont.Weight.medium.rawValue - 0.01 ? "medium" : "regular", color: color, frame: NSRect(origin: .zero, size: layout.layoutSize), lines: lines, center: center)
    }

    static func measure(_ string: String, font: NSFont, color: NSColor, lines: Int, width: CGFloat, center: Bool = false) -> ChatScreenText {
        measure(.initialize(string: string, color: color, font: font), lines: lines, width: width, center: center)
    }

    func at(_ origin: NSPoint) -> ChatScreenText {
        var copy = self
        copy.frame.origin = origin
        return copy
    }

    var value: Value {
        .record(LoomRecord([
            "t": .string(text),
            "s": .double(Double(size)),
            "w": .string(weight),
            "c": .string(color.loomSRGBHex),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "tw": .double(Double(frame.width)),
            "th": .double(Double(frame.height)),
            "n": .int(lines),
            "center": .bool(center),
        ]))
    }
}

struct ChatScreenEdge: Equatable {
    var id: String
    var frame: NSRect
    var solid: String
    var fadeHeight: CGFloat
    var colors: [String]
    var stops: [Double]
    var fadesDown: Bool
    var blur: NSRect?
    var blurEdgeSize: CGFloat
    var blurRadius: CGFloat
    var horizontal: (colors: [String], stops: [Double])?

    static func == (lhs: ChatScreenEdge, rhs: ChatScreenEdge) -> Bool {
        lhs.id == rhs.id && lhs.frame == rhs.frame && lhs.solid == rhs.solid && lhs.fadeHeight == rhs.fadeHeight && lhs.colors == rhs.colors && lhs.stops == rhs.stops && lhs.fadesDown == rhs.fadesDown && lhs.blur == rhs.blur && lhs.blurEdgeSize == rhs.blurEdgeSize && lhs.blurRadius == rhs.blurRadius && lhs.horizontal?.colors == rhs.horizontal?.colors && lhs.horizontal?.stops == rhs.horizontal?.stops
    }

    static func smootherstep(_ t: CGFloat) -> CGFloat {
        t * t * t * (t * (t * 6 - 15) + 10)
    }

    static func make(id: String, color: NSColor, alpha: CGFloat, edge: EdgeEffectView.Edge, edgeSize: CGFloat, rect: NSRect, blur: EdgeEffectView.Blur?, horizontalFade: CGFloat) -> ChatScreenEdge {
        let height = rect.height
        let solidFraction = max(0, min(1, 1.0 - edgeSize / max(1, height)))
        let fadeHeight = (1.0 - solidFraction) * max(0, height)
        let steps = 32
        let solid = color.withAlphaComponent(alpha).loomSRGBHex
        var colors: [String] = []
        var stops: [Double] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            colors.append(color.withAlphaComponent(alpha * (1.0 - smootherstep(t))).loomSRGBHex)
            stops.append(Double(t))
        }
        var horizontal: (colors: [String], stops: [Double])?
        let clamped = max(0, min(0.5, horizontalFade))
        if clamped > 0 {
            var hColors: [String] = []
            var hStops: [Double] = []
            let fadeSteps = 12
            for i in 0...fadeSteps {
                let t = CGFloat(i) / CGFloat(fadeSteps)
                hColors.append(NSColor.white.withAlphaComponent(smootherstep(t)).loomSRGBHex)
                hStops.append(Double(clamped * t))
            }
            hColors.append(NSColor.white.loomSRGBHex)
            hStops.append(Double(1 - clamped))
            for i in 0...fadeSteps {
                let t = CGFloat(i) / CGFloat(fadeSteps)
                hColors.append(NSColor.white.withAlphaComponent(1 - smootherstep(t)).loomSRGBHex)
                hStops.append(Double(1 - clamped + clamped * t))
            }
            horizontal = (hColors, hStops)
        }
        return ChatScreenEdge(id: id, frame: rect, solid: solid, fadeHeight: fadeHeight, colors: colors, stops: stops, fadesDown: edge == .bottom, blur: blur.map { $0.rect.offsetBy(dx: -rect.minX, dy: -rect.minY) }, blurEdgeSize: blur?.edgeSize ?? 0, blurRadius: blur?.radius ?? 0, horizontal: horizontal)
    }

    func value(motion: ChatInputRootGlassLoomHost.Motion) -> Value {
        let blurRect = blur ?? .zero
        return .record(LoomRecord([
            "id": .string(id),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(max(0, frame.width))),
            "h": .double(Double(max(0, frame.height))),
            "solid": .string(solid),
            "fh": .double(Double(fadeHeight)),
            "colors": .list(colors.map { .string($0) }),
            "stops": .list(stops.map { .double($0) }),
            "sy": .double(fadesDown ? 0 : 1),
            "ey": .double(fadesDown ? 1 : 0),
            "blur": .bool(blur != nil),
            "bx": .double(Double(blurRect.minX)),
            "by": .double(Double(blurRect.minY)),
            "bw": .double(Double(max(0, blurRect.width))),
            "bh": .double(Double(max(0, blurRect.height))),
            "be": .double(Double(blurEdgeSize)),
            "br": .double(Double(blurRadius)),
            "fade": .string(fadesDown ? "bottom" : "top"),
            "hfade": .bool(horizontal != nil),
            "hcolors": .list((horizontal?.colors ?? []).map { .string($0) }),
            "hstops": .list((horizontal?.stops ?? []).map { .double($0) }),
            "d": .double(motion.isAnimated ? motion.duration : 0),
            "c": .string(motion.curve),
        ]))
    }
}

final class ChatScreenViewControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class ChatScreenOverlays {
    struct Toast: Equatable {
        var id: Int
        var frame: NSRect
        var text: ChatScreenText
        var exits = true
    }

    static let toastTransition = "bounce@0.5"
    static let toastExit = "fade"

    struct StarUndo: Equatable {
        var frame: NSRect
        var countdown: Int
        var title: ChatScreenText
        var info: ChatScreenText
        var undo: ChatScreenText
        var undoColor: NSColor
    }

    struct VideoTip: Equatable {
        var id: Int
        var frame: NSRect
        var published: Bool
        var title: ChatScreenText
        var info: ChatScreenText?
        var action: ChatScreenText?
        var actionFrame: NSRect?
    }

    var push: ((ContainedViewLayoutTransition) -> Void)?
    var register: ((String, LoomNativeControl?) -> Void)?

    private(set) var toast: Toast?
    private(set) var star: StarUndo?
    private(set) var video: VideoTip?

    private var revision = 0
    private let toastDismiss = MetaDisposable()
    private var toastAction: (() -> Void)?
    private var starTimer: SwiftSignalKit.Timer?
    private var starCount: Int32 = 0
    private var starMessageId: EngineMessage.Id?
    private var starComplete: (() -> Void)?
    private var starUndo: (() -> Void)?
    private var videoTimer: SwiftSignalKit.Timer?
    private var videoComplete: (() -> Void)?
    private var videoView: (() -> Void)?

    static let toastHorizontalPadding: CGFloat = 18
    static let toastVerticalPadding: CGFloat = 8
    static let toastMinHeight: CGFloat = 36

    deinit {
        toastDismiss.dispose()
        starTimer?.invalidate()
        videoTimer?.invalidate()
    }

    private func next() -> Int {
        revision += 1
        return revision
    }

    static func toastSize(_ text: ChatScreenText, maxWidth: CGFloat) -> NSSize {
        NSMakeSize(min(maxWidth, text.frame.width + toastHorizontalPadding * 2), max(toastMinHeight, text.frame.height + toastVerticalPadding * 2))
    }

    func showToast(text: NSAttributedString, action: (() -> Void)?, timeout: Double, width: CGFloat, y: CGFloat, animated: Bool) {
        toastDismiss.set(nil)
        let maxWidth = max(80, width - 24)
        let measured = ChatScreenText.measure(text, lines: 3, width: max(40, maxWidth - ChatScreenOverlays.toastHorizontalPadding * 2), center: true)
        let size = ChatScreenOverlays.toastSize(measured, maxWidth: maxWidth)
        let frame = NSRect(x: round((width - size.width) / 2), y: y, width: size.width, height: size.height)
        toastAction = action
        let id = next()
        if animated {
            toast = Toast(id: id, frame: frame.offsetBy(dx: 0, dy: -12), text: measured)
            push?(.immediate)
        }
        toast = Toast(id: id, frame: frame, text: measured)
        push?(animated ? .animated(duration: 0.25, curve: .spring) : .immediate)
        let signal: Signal<Void, NoError> = .single(Void()) |> delay(timeout, queue: .mainQueue())
        toastDismiss.set(signal.start(next: { [weak self] in
            self?.removeToast(animated: true)
        }))
    }

    func tapToast() {
        guard toast != nil else { return }
        let action = toastAction
        action?()
        if action != nil {
            removeToast(animated: true)
        }
    }

    func removeToast(animated: Bool) {
        guard var leaving = toast else { return }
        toastDismiss.set(nil)
        toastAction = nil
        leaving.exits = animated
        if animated {
            leaving.frame = leaving.frame.offsetBy(dx: 0, dy: -12)
        }
        toast = leaving
        push?(animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
        toast = nil
        push?(.immediate)
    }

    func layoutToast(width: CGFloat, y: CGFloat) -> Bool {
        guard var current = toast else { return false }
        let maxWidth = max(80, width - 24)
        let size = ChatScreenOverlays.toastSize(current.text, maxWidth: maxWidth)
        let frame = NSRect(x: round((width - size.width) / 2), y: y, width: size.width, height: size.height)
        guard frame != current.frame else { return false }
        current.frame = frame
        toast = current
        return true
    }

    func updateStars(context: any AccountContextProtocol, messageId: EngineMessage.Id, count: Int32, width: CGFloat, y: CGFloat, complete: @escaping () -> Void, undo: @escaping () -> Void) -> Bool {
        let animated = star != nil
        if starMessageId != messageId {
            starCount = count
        } else {
            starCount += count
        }
        starMessageId = messageId
        starComplete = complete
        starUndo = undo
        starTimer?.invalidate()
        starTimer = .init(timeout: 5, repeat: false, completion: { [weak self] in
            self?.starComplete?()
        }, queue: .mainQueue())
        starTimer?.start()

        let dark = TelegramThemeHooks.shared.darkAppearance()
        let undoText = ChatScreenText.measure(L.chatReaction.undo, font: .medium(.title), color: dark.colors.accent, lines: 1, width: .greatestFiniteMagnitude)
        let title = ChatScreenText.measure(L.chatReaction.undoStarsSent, font: .medium(.text), color: .white, lines: 1, width: .greatestFiniteMagnitude)
        let info = ChatScreenText.measure(L.chatReaction.undoReacted(Int(starCount)), font: .normal(.text), color: NSColor.white.withAlphaComponent(0.7), lines: 1, width: .greatestFiniteMagnitude)
        let width0 = 10 + 30 + 10 + max(title.frame.width, info.frame.width) + 10 + undoText.frame.width + 5 + 30 + 10
        let size = NSMakeSize(width0, 44)
        let timerX = size.width - 30 - 10
        let undoX = timerX - undoText.frame.width - 5
        star = StarUndo(
            frame: NSRect(x: round((width - size.width) / 2), y: y, width: size.width, height: size.height),
            countdown: next(),
            title: title.at(NSMakePoint(50, 5)),
            info: info.at(NSMakePoint(50, size.height - info.frame.height - 5)),
            undo: undoText.at(NSMakePoint(undoX, round((size.height - undoText.frame.height) / 2))),
            undoColor: dark.colors.accent
        )
        return animated
    }

    func tapStar() {
        guard star != nil else { return }
        starUndo?()
        starComplete?()
        starTimer?.invalidate()
    }

    func removeStar(animated: Bool) {
        guard star != nil else { return }
        starTimer?.invalidate()
        starTimer = nil
        starMessageId = nil
        starCount = 0
        starComplete = nil
        starUndo = nil
        star = nil
        push?(animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }

    func layoutStar(width: CGFloat, y: CGFloat) -> Bool {
        guard var current = star else { return false }
        let frame = NSRect(x: round((width - current.frame.width) / 2), y: y, width: current.frame.width, height: current.frame.height)
        guard frame != current.frame else { return false }
        current.frame = frame
        star = current
        return true
    }

    func showVideo(context: any AccountContextProtocol, source: ChatVideoProcessingTooltip.Source, width: CGFloat, y: CGFloat, backingScale: CGFloat, complete: @escaping () -> Void) -> Bool {
        let animated = video != nil
        videoComplete = complete
        videoTimer?.invalidate()
        videoTimer = .init(timeout: 5, repeat: false, completion: { [weak self] in
            self?.videoComplete?()
        }, queue: .mainQueue())
        videoTimer?.start()

        let title: ChatScreenText
        var info: ChatScreenText?
        var action: ChatScreenText?
        var actionSize: NSSize?
        let published: Bool
        switch source {
        case let .proccessing(message):
            published = false
            videoView = nil
            register?("screen:videoThumb", nil)
            let text = message.forwardInfo != nil ? L.chat.videoProccessingImprovingInfoForward : L.chat.videoProccessingImprovingInfo
            info = ChatScreenText.measure(text, font: .normal(.text), color: NSColor.white.withAlphaComponent(0.85), lines: 0, width: 300)
            title = ChatScreenText.measure(L.chat.videoProccessingImproving, font: .medium(.text), color: .white, lines: 1, width: 300)
        case let .published(message):
            published = true
            let thumb = TransformImageView(frame: NSMakeRect(0, 0, 30, 30))
            if let file = message.media.first as? TelegramMediaFile {
                thumb.set(arguments: .init(corners: .init(radius: 4), imageSize: file.dimensions?.size ?? thumb.frame.size, boundingSize: thumb.frame.size, intrinsicInsets: .init()))
                thumb.setSignal(chatMessageVideo(account: context.account, fileReference: FileMediaReference.message(message: MessageReference(message), media: file), scale: backingScale))
            }
            register?("screen:videoThumb", ChatScreenViewControl(view: thumb))
            let button = TextButton()
            button.set(font: .medium(.title), for: .Normal)
            button.set(color: theme.colors.accent, for: .Normal)
            button.set(text: L.chat.videoProccessingPublishedView, for: .Normal)
            actionSize = button.frame.size
            action = ChatScreenText.measure(L.chat.videoProccessingPublishedView, font: .medium(.title), color: theme.colors.accent, lines: 1, width: .greatestFiniteMagnitude)
            videoView = {
                if context.bindings.rootNavigation().controller is ChatScheduleControllerKind {
                    context.bindings.rootNavigation().back()
                }
                let controller = context.bindings.rootNavigation().controller as? ChatControllerKind
                controller?.chatInteraction.focusMessageId(message.id, .init(messageId: message.id, string: nil), .CenterEmpty)
            }
            title = ChatScreenText.measure(L.chat.videoProccessingPublished, font: .medium(.text), color: .white, lines: 1, width: 300)
        }
        var width0: CGFloat = 10 + 30 + 10 + 10
        if let info {
            width0 += max(title.frame.width, info.frame.width)
        } else {
            width0 += title.frame.width
        }
        if let actionSize {
            width0 += actionSize.width + 10
        }
        var height: CGFloat = 7 + 7 + title.frame.height
        if let info {
            height += info.frame.height + 3
        }
        let size = NSMakeSize(max(300, width0), max(44, height))
        let placedTitle: ChatScreenText
        let placedInfo: ChatScreenText?
        if let info {
            placedTitle = title.at(NSMakePoint(50, 7))
            placedInfo = info.at(NSMakePoint(50, size.height - info.frame.height - 7))
        } else {
            placedTitle = title.at(NSMakePoint(50, round((size.height - title.frame.height) / 2)))
            placedInfo = nil
        }
        var actionFrame: NSRect?
        var placedAction: ChatScreenText?
        if let actionSize, let action {
            let frame = NSRect(x: size.width - 10 - actionSize.width, y: round((size.height - actionSize.height) / 2), width: actionSize.width, height: actionSize.height)
            actionFrame = frame
            placedAction = action.at(NSMakePoint(round((actionSize.width - action.frame.width) / 2), round((actionSize.height - action.frame.height) / 2)))
        }
        video = VideoTip(id: video?.id ?? next(), frame: NSRect(x: round((width - size.width) / 2), y: y, width: size.width, height: size.height), published: published, title: placedTitle, info: placedInfo, action: placedAction, actionFrame: actionFrame)
        return animated
    }

    func tapVideo() {
        guard video != nil else { return }
        videoComplete?()
        videoTimer?.invalidate()
    }

    func tapVideoAction() {
        videoView?()
    }

    func removeVideo(animated: Bool) {
        guard video != nil else { return }
        videoTimer?.invalidate()
        videoTimer = nil
        video = nil
        push?(animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }

    func layoutVideo(width: CGFloat, y: CGFloat) -> Bool {
        guard var current = video else { return false }
        let frame = NSRect(x: round((width - current.frame.width) / 2), y: y, width: current.frame.width, height: current.frame.height)
        guard frame != current.frame else { return false }
        current.frame = frame
        video = current
        return true
    }

    var pressRects: [NSRect] {
        [star?.frame, video?.frame].compactMap { $0 }
    }

    var interactiveRects: [NSRect] {
        [toast?.frame, star?.frame, video?.frame].compactMap { $0 }
    }

    func values(motion: ChatInputRootGlassLoomHost.Motion) -> [Value] {
        let d: Value = .double(motion.isAnimated ? motion.duration : 0)
        let c: Value = .string(motion.curve)
        let toasts: [Value] = toast.map { t in
            [Value.record(LoomRecord([
                "id": .int(t.id),
                "x": .double(Double(t.frame.minX)),
                "y": .double(Double(t.frame.minY)),
                "w": .double(Double(t.frame.width)),
                "h": .double(Double(t.frame.height)),
                "text": t.text.at(NSMakePoint(round((t.frame.width - t.text.frame.width) / 2), round((t.frame.height - t.text.frame.height) / 2))).value,
                "tr": .string(ChatScreenOverlays.toastTransition + "|" + (t.exits ? ChatScreenOverlays.toastExit : "")),
                "d": d,
                "c": c,
            ]))]
        } ?? []
        let stars: [Value] = star.map { s in
            [Value.record(LoomRecord([
                "x": .double(Double(s.frame.minX)),
                "y": .double(Double(s.frame.minY)),
                "w": .double(Double(s.frame.width)),
                "h": .double(Double(s.frame.height)),
                "countdown": .int(s.countdown),
                "accent": .string(s.undoColor.loomSRGBHex),
                "title": s.title.value,
                "info": s.info.value,
                "undo": s.undo.value,
                "d": d,
                "c": c,
            ]))]
        } ?? []
        let videos: [Value] = video.map { v in
            [Value.record(LoomRecord([
                "id": .int(v.id),
                "x": .double(Double(v.frame.minX)),
                "y": .double(Double(v.frame.minY)),
                "w": .double(Double(v.frame.width)),
                "h": .double(Double(v.frame.height)),
                "published": .bool(v.published),
                "title": v.title.value,
                "hasInfo": .bool(v.info != nil),
                "info": v.info?.value ?? .null,
                "hasAction": .bool(v.action != nil),
                "action": v.action?.value ?? .null,
                "ax": .double(Double(v.actionFrame?.minX ?? 0)),
                "ay": .double(Double(v.actionFrame?.minY ?? 0)),
                "aw": .double(Double(v.actionFrame?.width ?? 0)),
                "ah": .double(Double(v.actionFrame?.height ?? 0)),
                "d": d,
                "c": c,
            ]))]
        } ?? []
        return [.list(toasts), .list(stars), .list(videos)]
    }
}
