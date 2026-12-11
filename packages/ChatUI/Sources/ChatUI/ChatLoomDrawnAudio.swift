import Cocoa
import CoreText
import ChatHistoryModel
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import ColorPalette
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

struct ChatLoomDrawnAudio {
    enum Kind: String, CaseIterable {
        case file
        case music
        case voice
        case round

        var family: ChatLoomBubbleFamilies {
            switch self {
            case .file: return .files
            case .music: return .music
            case .voice: return .voice
            case .round: return .roundVideo
            }
        }
    }

    indirect enum Field {
        case number(CGFloat)
        case string(String)
        case bool(Bool)
        case image(CGImage)
        case text(String)
        case record([String: Field])
        case list([Field])
        case value(Value)
        case null
    }

    struct Entry {
        let suffix: String
        let text: ChatLoomTextBubble.Text
        let placed: Bool
        var shimmer = false
        var isFileAction = false
    }

    enum FileName {
        case legacy(TextNodeLayout, TextNode)
        case prepared(LoomHostTextLayout, NSColor)

        var size: CGSize {
            switch self {
            case let .legacy(layout, _): return layout.size
            case let .prepared(layout, _): return layout.size
            }
        }

        func draw(in context: CGContext, scale: CGFloat, background: NSColor) {
            let rect = CGRect(origin: .zero, size: size)
            switch self {
            case let .legacy(_, node):
                node.draw(rect, in: context, backingScaleFactor: scale, backgroundColor: background)
            case let .prepared(layout, color):
                if !System.supportsTransparentFontDrawing, scale == 1 {
                    context.setFillColor(background.cgColor)
                    context.fill(rect)
                }
                context.setAllowsAntialiasing(true)
                if System.supportsTransparentFontDrawing { context.setShouldAntialias(true) }
                context.setAllowsFontSmoothing(scale == 1)
                context.setShouldSmoothFonts(scale == 1)
                context.setAllowsFontSubpixelPositioning(true)
                context.setShouldSubpixelPositionFonts(true)
                context.setFillColor(color.cgColor)
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                for (line, origin) in zip(layout.lines, layout.origins) {
                    context.textPosition = origin
                    for run in line.chatGlyphRuns {
                        CTRunDraw(run, context, CFRange(location: 0, length: CTRunGetGlyphCount(run)))
                    }
                }
            }
        }
    }

    enum MediaRegion: String {
        case button
        case waveform
        case transcribe
        case transcription
        case cover
        case thumb
        case name
        case action
        case player
        case caption
    }

    let kind: Kind
    weak var item: ChatHistoryMessageRow?
    let message: Message
    let file: TelegramMediaFile
    weak var live: ChatLoomDrawnAudioLive?
    let messageId: MessageId
    var stableId: UInt32
    let backdrop: ChatLoomBubbleBackdrop?
    let fillMode: String
    var content: CGRect
    var entries: [Entry] = []
    var marks: [ChatLoomTextBubble.Check] = []
    var boxes: [ChatLoomTextBubble.Box] = []
    var reactions: CGRect?
    var regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    var mediaRegions: [(region: MediaRegion, frame: CGRect)] = []
    var thumbs: [(message: MessageId, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies = []
    var body: [String: Field] = [:]
    var blurredBoxes: Set<Int> = []
    var slotPrefix = ""
    var stampFrame: CGRect?
    var tracks: [Track] = []
    var textRuns: [ChatLoomDrawnTextRun] = []
    var inlineKeyboard: InlineKeyboard? = nil

    struct InlineKeyboard {
        let buttons: [ChatLoomDrawnElement]
        let textSuffixes: [String]
        let anchors: [(id: String, frame: CGRect)]
    }

    struct Track {
        let slot: String
        let kind: Kind
        let message: Message
        let file: TelegramMediaFile
        let parameters: ChatMediaLayoutParameters
    }
    var chrome: ChatLoomDrawnRowChrome?

    static let usesChrome = true
    static let usesNativeInteractions = true
    static let leftInset: CGFloat = 50
    static let thumbLeftInset: CGFloat = 80
    static let waveformHeight: CGFloat = 20
    static let transcribeSize = NSSize(width: 25, height: 25)
    static let transcriptionTop: CGFloat = 45
    static let progressSize: CGFloat = 40
    static let thumbSize: CGFloat = 70
    static let pillTextHeight: CGFloat = {
        let layout = TextViewLayout(.initialize(string: "0:00", color: .white, font: .normal(10.0)), maximumNumberOfLines: 1, truncationType: .end, alwaysStaticItems: true)
        layout.measure(width: 50)
        return layout.layoutSize.height
    }()

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    static func attachmentDragTarget(in audio: LoomRecord, at point: CGPoint) -> (id: String, frame: CGRect)? {
        for value in audio["slots"]?.asList ?? [.record(audio)] {
            guard case let .record(track) = value, track["kind"]?.asString == Kind.file.rawValue,
                  let id = track["id"]?.asString, let x = track["cx"]?.asFiniteDouble, let y = track["cy"]?.asFiniteDouble,
                  let width = track["cw"]?.asFiniteDouble, let height = track["ch"]?.asFiniteDouble,
                  let top = track["top"]?.asFiniteDouble else { continue }
            let content = CGRect(x: x, y: y, width: width, height: height)
            let origin = CGPoint(x: x, y: y + top)
            let hit = CGRect(origin: origin, size: CGSize(width: thumbSize, height: thumbSize))
            guard content.contains(point), hit.contains(point) else { continue }
            let previewSize = track["thumb"]?.isTruthy == true ? thumbSize : progressSize
            let frame = CGRect(origin: origin, size: CGSize(width: previewSize, height: previewSize)).intersection(content)
            if !frame.isEmpty { return (id, frame) }
        }
        return nil
    }

    private static let textShape = LoomShape.of(sorted: ["f", "k", "s", "sh", "x", "y"])
    private static let boxShape = LoomShape.of(sorted: ["bh", "bi", "bl", "bw", "bx", "by", "c", "h", "r", "w", "x", "y"])
    private static let rowShape = LoomShape.of(sorted: ["audio", "boxes", "marks", "texts"])
    private static let rowWithBubbleShape = LoomShape.of(sorted: ["audio", "boxes", "bubble", "marks", "texts"])
    private static let rowWithChromeShape = LoomShape.of(sorted: ["audio", "boxes", "chrome", "marks", "texts"])
    private static let rowWithBubbleAndChromeShape = LoomShape.of(sorted: ["audio", "boxes", "bubble", "chrome", "marks", "texts"])

    static func make(_ row: HostedRowItem, width: CGFloat, textOffset: CGFloat, live: ChatLoomDrawnAudioLive?) -> Self? {
        (row as? ChatHistoryMessageRow)?.audioRow(width: width, live: live)
    }

    mutating func add(_ suffix: String, _ layout: ChatDrawnSelectableText, at origin: CGPoint, placed: Bool = true, isFileAction: Bool = false) -> CGRect? {
        if let legacy = layout as? TextViewLayout {
            guard let used = ChatLoomTextBubble.textFamilies(legacy) else { return nil }
            families.formUnion(used)
        }
        let rect = CGRect(origin: origin, size: layout.layoutSize)
        guard Self.valid(rect) else { return nil }
        entries.append(Entry(suffix: slotPrefix + suffix, text: ChatLoomTextBubble.Text(layout, drawingSize: layout.layoutSize, origin: origin), placed: placed, isFileAction: isFileAction))
        return rect
    }

    mutating func addCaption(_ suffix: String, host: ChatHostSelectableText?, layout: ChatCompactCaption.Layout, frame: CGRect) -> Bool {
        guard Self.valid(frame) else { return false }
        if let host {
            guard add(suffix, host, at: frame.origin) != nil else { return false }
        } else {
            entries += layout.parts(origin: frame.origin, prefix: suffix + "-").map {
                .init(suffix: $0.suffix, text: $0.text, placed: true)
            }
        }
        mediaRegions.append((.caption, frame))
        if !layout.families.isEmpty {
            let runs = layout.runs(origin: frame.origin, prefix: suffix + "-")
            textRuns += runs
            regions += runs.map { (region: $0.region, frame: $0.frame) }
            families.formUnion(layout.families)
        }
        return true
    }

    mutating func addMarkup(_ markup: ChatCompactChrome.Markup, origin: CGPoint, outer: CGFloat) {
        var extras = ChatLoomTextBubble.Extras()
        var families = self.families
        guard ChatCompactChrome.addMarkup(markup, origin: origin, outer: outer, families: &families, extras: &extras, pressable: true) else { return }
        self.families = families
        inlineKeyboard = InlineKeyboard(buttons: extras.rich, textSuffixes: extras.parts.map(\.suffix), anchors: extras.anchors)
        entries += extras.parts.map { Entry(suffix: $0.suffix, text: $0.text, placed: false) }
    }

    mutating func mark(_ image: CGImage, at rect: CGRect) -> Bool {
        guard Self.valid(rect) else { return false }
        marks.append(ChatLoomTextBubble.Check(image: image, frame: rect))
        return true
    }

    static func barDuration(stableId: UInt32, index: Int) -> CGFloat {
        var hash = UInt64(stableId) &* 0x9E3779B97F4A7C15 &+ UInt64(index) &* 0xBF58476D1CE4E5B9
        hash ^= hash >> 31
        return 0.25 + 0.25 * CGFloat(hash % 1000) / 1000
    }

    static func barScale(elapsed: CFTimeInterval, duration: CGFloat) -> CGFloat {
        let d = Double(duration)
        guard d > 0, elapsed >= 0 else { return 1 }
        let t = elapsed.truncatingRemainder(dividingBy: 2 * d)
        let u = t < d ? t / d : (2 * d - t) / d
        return 1 + 3 * CGFloat(pow(u, 1.7))
    }

    static func playIcon(_ presentation: ChatMediaPresentation, playing: Bool) -> CGImage {
        playing ? presentation.pauseThumb : presentation.playThumb
    }

    static func progressColors(_ presentation: ChatMediaPresentation) -> [String: Field] {
        [
            "bg": .string(ChatLoomTextBubble.color(presentation.activityBackground)),
            "fg": .string(ChatLoomTextBubble.color(presentation.activityForeground)),
            "cut": .bool(presentation.blendingMode == .clear)
        ]
    }

    private mutating func addTranscription(_ data: ChatMediaVoiceLayoutParameters.TranscribeData?, presentation: ChatMediaPresentation,
                                           control: CGRect?, live: ChatLoomDrawnAudioLive?, isRound: Bool) -> Bool {
        guard let data else { return true }
        let state: String
        switch data.state {
        case .possible: state = "possible"
        case .locked: state = "locked"
        case let .state(inner):
            switch inner {
            case .collapsed: state = "collapsed"
            case .revealed: state = data.isPending ? "expandedPending" : "expanded"
            case .loading: state = "possiblePending"
            }
        }
        if let control {
            guard Self.valid(control) else { return false }
            let glyph = isRound ? data.fontColor : presentation.activityBackground
            let icon = live?.transcribeGlyph(stableId: stableId, state: state, color: glyph)
            let blurred = isRound && presentation.isBubble && presentation.presentation.hasWallpaper
            body["tc"] = .record([
                "x": .number(control.minX), "y": .number(control.minY), "w": .number(control.width), "h": .number(control.height),
                "c": .string(ChatLoomTextBubble.color(blurred ? presentation.presentation.blurServiceColor : data.backgroundColor)),
                "bl": .bool(blurred),
                "pending": .bool(state.hasSuffix("Pending")), "pc": .string(ChatLoomTextBubble.color(glyph)),
                "img": .string(icon?.image ?? ""), "s": .string(icon?.animation ?? "")
            ])
            mediaRegions.append((.transcribe, control.offsetBy(dx: content.minX, dy: content.minY)))
        }
        if let size = data.size {
            let top = Self.transcriptionTop
            if let text = data.text {
                guard text.blocks.count == 1, let block = text.blocks.first, block.isRevealed, !block.canReveal,
                      !text.appendingAnimation else { return false }
                let origin = CGPoint(x: content.minX, y: content.minY + top)
                guard let rect = add("tr", block.text, at: origin) else { return false }
                entries[entries.count - 1].shimmer = data.isTranslateLoading
                mediaRegions.append((.transcription, rect))
                if data.isPending, let last = block.text.lines.last {
                    let dots = data.dotsSize
                    let x = last.frame.maxX + dots.width > size.width ? -3 : last.frame.maxX
                    let frame = CGRect(x: x, y: top + size.height - dots.height + 1, width: dots.width, height: dots.height)
                    body["dots"] = .value(ChatLoomDrawnTypingDots.value(frame: frame, color: data.fontColor))
                }
            } else {
                let dots = data.dotsSize
                let frame = CGRect(x: 0, y: top + size.height - dots.height + 1, width: dots.width, height: dots.height)
                body["dots"] = .value(ChatLoomDrawnTypingDots.value(frame: frame, color: data.fontColor))
            }
        }
        return true
    }

    mutating func addVoice(_ item: ChatHistoryMessageRow, parameters source: ChatMediaLayoutParameters?, size: NSSize, file: TelegramMediaFile, message: Message, live: ChatLoomDrawnAudioLive?) -> Bool {
        guard let parameters = source as? ChatMediaVoiceLayoutParameters else { return false }
        return addVoice(scale: item.presentation.scaleFactor, presentation: parameters.presentation, waveform: parameters.waveform,
                        waveformWidth: parameters.waveformWidth, duration: parameters.durationLayout, transcription: parameters.transcribeData,
                        size: size, message: message, live: live)
    }

    mutating func addVoice(scale: CGFloat, presentation: ChatMediaPresentation, waveform: AudioWaveform?, waveformWidth: CGFloat,
                           duration: ChatDrawnSelectableText, transcription: ChatMediaVoiceLayoutParameters.TranscribeData?,
                           size: NSSize, message: Message, live: ChatLoomDrawnAudioLive?) -> Bool {
        let center = floorToScreenPixels(scale, 40 / 2.0)
        let wave = CGRect(x: Self.leftInset, y: center - Self.waveformHeight - 2, width: waveformWidth, height: Self.waveformHeight)
        guard Self.valid(wave), size.width > 0, size.height > 0 else { return false }
        guard add("du", duration, at: CGPoint(x: content.minX + Self.leftInset, y: content.minY + center + 2), placed: false) != nil else { return false }
        let background = presentation.grayText.withAlphaComponent(0.4)
        let foreground = presentation.waveformForeground
        var fields = Self.progressColors(presentation)
        let extra: [String: Field] = [
            "kind": .string(Kind.voice.rawValue),
            "cx": .number(content.minX), "cy": .number(content.minY), "cw": .number(size.width), "ch": .number(size.height),
            "play": .image(presentation.playThumb), "pause": .image(presentation.pauseThumb),
            "wx": .number(wave.minX), "wy": .number(wave.minY), "ww": .number(wave.width), "wh": .number(wave.height),
            "wb": .string(live?.waveform(stableId: stableId, waveform: waveform, size: wave.size, color: background) ?? ""),
            "wf": .string(live?.waveform(stableId: stableId, waveform: waveform, size: wave.size, color: foreground) ?? ""),
            "dx": .number(Self.leftInset), "dy": .number(center + 2),
            "du": .text(slotPrefix + "du"),
            "dw": .number(duration.layoutSize.width),
            "gc": .string(ChatLoomTextBubble.color(presentation.grayText)),
            "uc": .string(ChatLoomTextBubble.color(presentation.activityBackground))
        ]
        fields.merge(extra) { _, new in new }
        if let unread = message.consumableContent, !unread.consumed {
            fields["ux"] = .number(Self.leftInset + duration.layoutSize.width + 3)
            fields["uy"] = .number(wave.maxY + 10)
        }
        body.merge(fields) { _, new in new }
        mediaRegions.append((.button, CGRect(x: content.minX, y: content.minY, width: Self.progressSize, height: Self.progressSize)))
        mediaRegions.append((.waveform, wave.offsetBy(dx: content.minX, dy: content.minY)))
        let control = transcription.map { _ in
            CGRect(origin: CGPoint(x: wave.maxX + 10, y: 0), size: Self.transcribeSize)
        }
        return addTranscription(transcription, presentation: presentation, control: control, live: live, isRound: false)
    }

    mutating func addMusic(_ item: ChatHistoryMessageRow, parameters source: ChatMediaLayoutParameters?, size: NSSize, file: TelegramMediaFile, message: Message, live: ChatLoomDrawnAudioLive?) -> Bool {
        guard let parameters = source as? ChatMediaMusicLayoutParameters else { return false }
        let bars = (0 ..< 4).map { Field.number(Self.barDuration(stableId: message.stableId, index: $0)) }
        body["bd"] = .list(bars)
        let presentation = parameters.presentation
        let center = floorToScreenPixels(item.presentation.scaleFactor, size.height / 2.0)
        let name = parameters.nameLayout
        let duration = parameters.durationLayout
        guard add("mn", name, at: CGPoint(x: content.minX + Self.leftInset, y: content.minY + center - name.layoutSize.height - 2), placed: false) != nil,
              add("du", duration, at: CGPoint(x: content.minX + Self.leftInset, y: content.minY + center + 2), placed: false) != nil else { return false }
        var fields = Self.progressColors(presentation)
        let extra: [String: Field] = [
            "kind": .string(Kind.music.rawValue),
            "cx": .number(content.minX), "cy": .number(content.minY), "cw": .number(size.width), "ch": .number(size.height),
            "ph": .image(item.presentation.icons.chatMusicPlaceholder),
            "cover": .string(live?.cover(message: message, file: file) ?? ""),
            "nx": .number(Self.leftInset), "ny": .number(center - name.layoutSize.height - 2),
            "dx": .number(Self.leftInset), "dy": .number(center + 2),
            "mn": .text(slotPrefix + "mn"), "du": .text(slotPrefix + "du"),
            "bc": .string(ChatLoomTextBubble.color(NSColor.black.withAlphaComponent(0.5)))
        ]
        fields.merge(extra) { _, new in new }
        body.merge(fields) { _, new in new }
        mediaRegions.append((.cover, CGRect(x: content.minX, y: content.minY, width: Self.progressSize, height: Self.progressSize)))
        return true
    }

    mutating func addFile(_ item: ChatHistoryMessageRow, presentation: ChatMediaPresentation, name: FileName, fileName: String,
                          download: ChatDrawnSelectableText, finder: ChatDrawnSelectableText, save: ChatDrawnSelectableText, hasThumb: Bool, hasModelPreview: Bool,
                          size: NSSize, file: TelegramMediaFile, message: Message, live: ChatLoomDrawnAudioLive?) -> Bool {
        let left = hasThumb ? Self.thumbLeftInset : Self.leftInset
        let top = hasModelPreview ? max(0, size.height - (hasThumb ? Self.thumbSize : Self.progressSize)) : 0
        let center = top + floorToScreenPixels(item.presentation.scaleFactor, (size.height - top) / 2)
        let nameFrame = CGRect(x: left, y: hasThumb ? center - name.size.height - 2 : top + 1, width: name.size.width, height: name.size.height)
        let action = CGPoint(x: left, y: hasThumb ? center + 2 : top + 20)
        if hasModelPreview {
            let model = CGRect(x: 0, y: 0, width: size.width, height: max(0, top - ChatFileLayoutParameters.modelPreviewSpacing))
            guard Self.valid(model) else { return false }
            body["model"] = .record(["s": .string(live?.modelSource(stableId: stableId) ?? ""), "h": .number(model.height)])
            mediaRegions.append((.player, model.offsetBy(dx: content.minX, dy: content.minY)))
        }
        guard Self.valid(nameFrame) else { return false }
        guard add("fd", download, at: CGPoint(x: content.minX + action.x, y: content.minY + action.y), placed: false, isFileAction: true) != nil,
              add("ff", finder, at: CGPoint(x: content.minX + action.x, y: content.minY + action.y), placed: false, isFileAction: true) != nil,
              add("fs", save, at: CGPoint(x: content.minX + action.x, y: content.minY + action.y), placed: false, isFileAction: true) != nil else { return false }
        var fields = Self.progressColors(presentation)
        let extra: [String: Field] = [
            "kind": .string(Kind.file.rawValue),
            "cx": .number(content.minX), "cy": .number(content.minY), "cw": .number(size.width), "ch": .number(size.height),
            "thumb": .bool(hasThumb), "top": .number(top),
            "ts": .string(hasThumb ? (live?.thumb(message: message, file: file) ?? "") : ""),
            "nm": .string(live?.fileName(stableId: stableId, name: name, key: "\(fileName.hashValue):\(ChatLoomTextBubble.color(presentation.text))", color: item.presentation.chat.backgroundColor(item.isIncoming, item.renderType == .bubble), scale: item.presentation.scaleFactor) ?? ""),
            "nx": .number(nameFrame.minX), "ny": .number(nameFrame.minY), "nw": .number(nameFrame.width), "nh": .number(nameFrame.height),
            "ax": .number(action.x), "ay": .number(action.y),
            "fd": .text(slotPrefix + "fd"), "ff": .text(slotPrefix + "ff"), "fs": .text(slotPrefix + "fs"),
            "gc": .string(ChatLoomTextBubble.color(presentation.grayText)),
            "thumbIcon": .image(playerPlayThumb),
            "tbg": .string(ChatLoomTextBubble.color(NSColor.blackTransparent)), "tfg": .string(ChatLoomTextBubble.color(.white))
        ]
        fields.merge(extra) { _, new in new }
        body.merge(fields) { _, new in new }
        let primary = CGRect(x: content.minX, y: content.minY + top, width: hasThumb ? Self.thumbSize : Self.progressSize, height: hasThumb ? Self.thumbSize : Self.progressSize)
        mediaRegions.append((hasThumb ? .thumb : .button, primary))
        if hasThumb { thumbs.append((message.id, primary)) }
        mediaRegions.append((.name, nameFrame.offsetBy(dx: content.minX, dy: content.minY)))
        mediaRegions.append((.action, CGRect(x: content.minX + action.x, y: content.minY + action.y, width: max(download.layoutSize.width, finder.layoutSize.width, save.layoutSize.width), height: download.layoutSize.height)))
        return true
    }

    static func roundPlayerSource(_ message: Message, source: () -> String?) -> String {
        ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(message) ? "" : source() ?? ""
    }

    mutating func addRound(_ item: ChatHistoryMessageRow, parameters source: ChatMediaLayoutParameters?, size: NSSize, file: TelegramMediaFile, message: Message, live: ChatLoomDrawnAudioLive?) -> Bool {
        guard let parameters = source as? ChatMediaVideoMessageLayoutParameters else { return false }
        let presentation = parameters.presentation
        guard size.width > 0, size.height > 0 else { return false }
        var fields = Self.progressColors(presentation)
        let control: CGRect?
        var pill = CGPoint(x: 0, y: 0)
        if parameters.transcribeData != nil {
            let s = Self.transcribeSize
            if presentation.isBubble, !presentation.isIncoming {
                control = CGRect(x: 0, y: size.height - s.height, width: s.width, height: s.height)
                pill.x = s.width + 2
            } else {
                control = CGRect(x: size.width - s.width, y: size.height - s.height, width: s.width, height: s.height)
            }
        } else {
            control = nil
        }
        let viewOnce = ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(message)
        let extra: [String: Field] = [
            "kind": .string(Kind.round.rawValue),
            "cx": .number(content.minX), "cy": .number(content.minY), "cw": .number(size.width), "ch": .number(size.height),
            "player": .string(Self.roundPlayerSource(message) { live?.playerSource(stableId: stableId) }),
            "spoiler": .string(viewOnce ? (live?.secretThumb(message: message, file: file) ?? "") : ""),
            "pbl": .bool(item.presentation.shouldBlurService && !TelegramUtilsHooks.shared.isLite(.blur)),
            "pbc": .string(ChatLoomTextBubble.color(item.presentation.blurServiceColor)),
            "ring": .string(ChatLoomTextBubble.color(item.presentation.colors.background)),
            "mute": .image(ChatLoomRoundVideo.mutedThumb),
            "mx": .number(floor((size.width - 30) / 2)), "my": .number(10),
            "px": .number(pill.x),
            "pc": .string(ChatLoomTextBubble.color(item.presentation.chatServiceItemColor)),
            "pt": .string(ChatLoomTextBubble.color(item.presentation.chatServiceItemTextColor)),
            "pph": .number(Self.pillTextHeight + 6), "pty": .number(item.presentation.scaleFactor == 2 ? 0.5 : 1),
            "tbg": .string(ChatLoomTextBubble.color(NSColor.blackTransparent)), "tfg": .string(ChatLoomTextBubble.color(.white)),
            "rc": .string(ChatLoomTextBubble.color(NSColor.white.withAlphaComponent(0.8)))
        ]
        fields.merge(extra) { _, new in new }
        body.merge(fields) { _, new in new }
        mediaRegions.append((.player, content))
        return addTranscription(parameters.transcribeData, presentation: presentation, control: control, live: live, isRound: true)
    }

    func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages,
               shape: ChatLoomBubbleShape, remainingEntries: Int, remainingCost: Int) -> ChatLoomTextBubble.Admission {
        let textUse = families.intersection([.links, .entities, .richText])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        let batch = entries.compactMap { entry -> (id: String, layout: LoomHostTextLayout)? in
            let id = "\(prefix).\(entry.suffix)"
            let table: (ranges: [(range: NSRange, target: String)], values: [String: ChatLoomTextBubble.Link])
            if entry.isFileAction || textUse.contains(.links) {
                table = ChatLoomTextBubble.links(entry.text.layout, prefix: id)
            } else {
                table = ([], [:])
            }
            guard let layout = ChatLoomTextBubble.hostLayout(entry.text.layout, drawingSize: entry.text.drawingSize, paletteIdentity: palette,
                                                              families: textUse, links: table.ranges, fold: entry.text.fold) else { return nil }
            if !entry.isFileAction {
                links.merge(table.values) { current, _ in current }
            }
            return (id: id, layout: layout)
        }
        guard batch.count == entries.count else { return .unsupported }
        let admitted: ChatLoomAdmittedTexts
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost) {
        case let .success(result): admitted = result
        case let .failure(failure): return failure.admission
        }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        let cost = admitted.cost

        var pictures: [CGImage] = []
        if let backdrop { pictures += [backdrop.fill, backdrop.mask] }
        let markStart = pictures.count
        pictures += marks.map(\.image)
        let barIndices = boxes.map { box in box.bar.map { bar -> Int in pictures.append(bar.image); return pictures.count - 1 } }
        let bodyStart = pictures.count
        func collect(_ field: Field) {
            switch field {
            case let .image(image): pictures.append(image)
            case let .record(fields):
                for (_, item) in fields.sorted(by: { $0.key < $1.key }) { collect(item) }
            case let .list(items): items.forEach(collect)
            default: break
            }
        }
        for (_, item) in body.sorted(by: { $0.key < $1.key }) { collect(item) }
        guard let names = images.admit(pictures) else { return .imagesRejected }
        var chromeValue: Value?
        var chromeRegistrations: [ChatLoomTextBubble.Registration] = []
        var chromeCost = 0
        if let chrome {
            guard let admittedChrome = chrome.admit(key: key, prefix: "\(prefix).c", palette: palette, registry: registry, images: images,
                                                    remainingEntries: remainingEntries - batch.count, remainingCost: remainingCost - cost) else { return .unsupported }
            chromeValue = admittedChrome.value
            chromeRegistrations = admittedChrome.registrations
            chromeCost = admittedChrome.cost
            links.merge(admittedChrome.links) { current, _ in current }
        }

        guard let spanList = admitted.makeSpans() else { return .generationRejected }
        var spans: [String: Value] = [:]
        spans.reserveCapacity(entries.count)
        for (entry, span) in zip(entries, spanList) {
            spans[entry.suffix] = span
        }

        var cursor = bodyStart
        func value(_ field: Field) -> Value {
            switch field {
            case let .number(number): return .double(Double(number))
            case let .string(string): return .string(string)
            case let .bool(bool): return .bool(bool)
            case .image:
                let name = names[cursor]
                cursor += 1
                return .string(name)
            case let .text(suffix): return spans[suffix] ?? .null
            case let .record(fields):
                var record: [String: Value] = [:]
                for (name, item) in fields.sorted(by: { $0.key < $1.key }) { record[name] = value(item) }
                return .record(LoomRecord(record))
            case let .list(items): return .list(items.map(value))
            case let .value(record): return record
            case .null: return .null
            }
        }
        var audio: [String: Value] = ["k": .int(key), "id": .string("\(key)"), "g": .string(prefix)]
        for (name, item) in body.sorted(by: { $0.key < $1.key }) { audio[name] = value(item) }
        if let inlineKeyboard {
            audio["mk"] = ChatLoomDrawnElement.values(inlineKeyboard.buttons, names: [String]()[...], key: key)
            audio["mkt"] = .list(inlineKeyboard.textSuffixes.map { spans[$0] ?? .null })
        }
        if case let .list(slots)? = audio["slots"] {
            audio["slots"] = .list(slots.enumerated().map { index, slot in
                guard case var .record(fields) = slot else { return slot }
                fields["k"] = .int(key)
                fields["id"] = .string("\(key)/\(index)")
                return .record(fields)
            })
        }

        let audioValue: Value = .record(LoomRecord(audio))
        let bubbleValue: Value? = backdrop.map {
            ChatLoomDrawnRecord.backdrop($0, fill: names[0], mask: names[1], direct: shape == .direct, fillMode: fillMode)
        }
        let textsValue: Value = .list(entries.filter(\.placed).map { entry in
            .record(LoomRecord(shape: Self.textShape, values: [
                entry.text.flags, .string(entry.suffix), spans[entry.suffix] ?? .null, .bool(entry.shimmer),
                ChatLoomDrawnRecord.number(entry.text.origin.x), ChatLoomDrawnRecord.number(entry.text.origin.y)
            ]))
        })
        let marksValue: Value = .list(marks.enumerated().map { index, mark in
            ChatLoomDrawnRecord.mark(names[markStart + index], frame: mark.frame)
        })
        let boxesValue: Value = .list(zip(boxes, barIndices).enumerated().map { index, pair in
            let (box, barIndex) = pair
            let bar = box.bar?.frame ?? .zero
            return .record(LoomRecord(shape: Self.boxShape, values: [
                ChatLoomDrawnRecord.number(bar.height), barIndex.map { .string(names[$0]) } ?? .null,
                .bool(blurredBoxes.contains(index)), ChatLoomDrawnRecord.number(bar.width),
                ChatLoomDrawnRecord.number(bar.minX), ChatLoomDrawnRecord.number(bar.minY),
                ChatLoomDrawnRecord.color(box.color), ChatLoomDrawnRecord.number(box.frame.height),
                ChatLoomDrawnRecord.number(box.radius), ChatLoomDrawnRecord.number(box.frame.width),
                ChatLoomDrawnRecord.number(box.frame.minX), ChatLoomDrawnRecord.number(box.frame.minY)
            ]))
        })
        let rowRecord: LoomRecord
        switch (bubbleValue, chromeValue) {
        case let (bubble?, chrome?):
            rowRecord = LoomRecord(shape: Self.rowWithBubbleAndChromeShape, values: [audioValue, boxesValue, bubble, chrome, marksValue, textsValue])
        case let (bubble?, nil):
            rowRecord = LoomRecord(shape: Self.rowWithBubbleShape, values: [audioValue, boxesValue, bubble, marksValue, textsValue])
        case let (nil, chrome?):
            rowRecord = LoomRecord(shape: Self.rowWithChromeShape, values: [audioValue, boxesValue, chrome, marksValue, textsValue])
        case (nil, nil):
            rowRecord = LoomRecord(shape: Self.rowShape, values: [audioValue, boxesValue, marksValue, textsValue])
        }
        let registrations = admitted.registrations(appending: chromeRegistrations)
        committed = true
        if let item {
            for track in tracks {
                live?.track(key: key, slot: track.slot, prefix: prefix, kind: track.kind, item: item, parameters: track.parameters, message: track.message, file: track.file)
            }
        }
        var registered = ChatLoomTextBubble.Registered(verificationSnapshot: nil, value: .record(rowRecord),
                                                       registrations: registrations, cost: cost + chromeCost, links: links,
                                                       regions: regions, families: families, textRuns: textRuns)
        registered.anchors = inlineKeyboard?.anchors ?? []
        return .registered(Self.usesNativeInteractions ? withInteractiveTexts(registered) : registered)
    }
}

enum ChatLoomRoundVideo {
    static let mutedThumb: CGImage = generateImage(NSMakeSize(30, 30), contextGenerator: { size, ctx in
        ctx.clear(NSMakeRect(0, 0, 30, 30))
        ctx.setFillColor(NSColor.blackTransparent.cgColor)
        ctx.round(size, size.width / 2.0)
        ctx.fill(CGRect(origin: CGPoint(), size: size))
        let icon = TelegramThemeHooks.shared.image(.iconVideoMessageMutedIcon).precomposed()
        ctx.draw(icon, in: NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2), icon.backingSize.width, icon.backingSize.height))
    })!
}
