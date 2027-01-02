import Foundation
import PlatformServices
import ChatCore
import InputTextView
import LoomApp
import LoomUI
import TelegramCore
import TelegramMedia; import OnDeviceSpeech
import TelegramTheme
import TelegramUtils
import InlineText
import Colors; import FoundationUtils
import InputView

struct ChatLoomDrawnAudio {
    enum Kind: String, CaseIterable {
        case file, music, voice, round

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
        case number(CGFloat), string(String), bool(Bool), null
        case image(LoomPixelImage), text(String)
        case record([String: Field]), list([Field]), value(Value)
    }

    static func resolve(_ fields: [String: Field], images: ChatLoomBubbleImages, prefix: [LoomPixelImage] = [], spans: [String: Value] = [:]) -> (fields: [String: Value], names: [String])? {
        var pictures = prefix
        let ordered = fields.sorted(by: { $0.key < $1.key })
        func collect(_ field: Field) {
            switch field {
            case let .image(image): pictures.append(image)
            case let .record(fields):
                for (_, item) in fields.sorted(by: { $0.key < $1.key }) { collect(item) }
            case let .list(items): items.forEach(collect)
            default: break
            }
        }
        for (_, item) in ordered { collect(item) }
        guard let names = images.admit(pictures) else { return nil }
        var cursor = prefix.count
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
        var resolved: [String: Value] = [:]
        for (name, item) in ordered { resolved[name] = value(item) }
        return (resolved, names)
    }

    struct Entry {
        let suffix: String
        let text: ChatLoomTextBubble.Text
        let placed: Bool
        var shimmer = false
        var isFileAction = false
    }

    enum MediaRegion: String {
        case button, waveform, transcribe, transcription
        case cover, thumb, name, action, player, caption
    }

    let kind: Kind
    weak var item: ChatHistoryMessageRow?
    weak var live: ChatLoomDrawnAudioLive?
    let backdrop: ChatLoomBubbleBackdrop?
    let fillMode: String
    var content: CGRect
    var entries: [Entry] = []
    var marks: [ChatLoomTextBubble.Check] = []
    var boxes: [ChatLoomTextBubble.Box] = []
    var regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    var mediaRegions: [(region: MediaRegion, frame: CGRect)] = []
    var thumbs: [(message: EngineMessage.Id, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies = []
    var body: [String: Field] = [:]
    var stamp: ChatLoomVisualBubble.Pill?
    var slotPrefix = ""
    var stampFrame: CGRect?
    var tracks: [Track] = []
    var textRuns: [ChatLoomDrawnTextRun] = []
    var inlineKeyboard: (buttons: [ChatLoomDrawnElement], textSuffixes: [String], anchors: [(id: String, frame: CGRect)])?

    typealias Track = (slot: String, kind: Kind, message: EngineRawMessage, file: TelegramMediaFile, parameters: ChatMediaLayoutParameters)
    var chrome: ChatLoomDrawnRowChrome?

    static var leftInset: CGFloat { ChatHistoryMetrics.current.fileTextInset }
    static let thumbLeftInset: CGFloat = 80
    static let waveformHeight: CGFloat = 18
    static let transcribeSize = NSSize(width: 25, height: 25)
    static let transcriptionTop: CGFloat = 45
    static var progressSize: CGFloat { ChatHistoryMetrics.current.fileButton }
    static let fileTextBlock: CGFloat = 38
    static let fileActionGap: CGFloat = 19
    static let thumbSize: CGFloat = 70
    static let pillTextHeight = TelegramTextLayout(LoomCoreTextBackend.Label("0:00", font: .normal(10), color: .white), width: 50, lineLimit: 1).size.height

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
    private static let rowShape = LoomShape.of(sorted: ["audio", "boxes", "marks", "texts"])
    private static let rowWithBubbleShape = LoomShape.of(sorted: ["audio", "boxes", "bubble", "marks", "texts"])
    private static let rowWithChromeShape = LoomShape.of(sorted: ["audio", "boxes", "chrome", "marks", "texts"])
    private static let rowWithBubbleAndChromeShape = LoomShape.of(sorted: ["audio", "boxes", "bubble", "chrome", "marks", "texts"])

    mutating func add(_ suffix: String, _ layout: ChatDrawnSelectableText, at origin: CGPoint, placed: Bool = true, isFileAction: Bool = false) -> CGRect? {
        if !(layout is ChatHostSelectableText) {
            guard let used = ChatLoomTextBubble.textFamilies(layout) else { return nil }
            families.formUnion(used)
        }
        let rect = CGRect(origin: origin, size: layout.layoutSize)
        guard ChatLoomDrawnRecord.validNonNegativeRect(rect) else { return nil }
        entries.append(Entry(suffix: slotPrefix + suffix, text: ChatLoomTextBubble.Text(layout, drawingSize: layout.layoutSize, origin: origin), placed: placed, isFileAction: isFileAction))
        return rect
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

    private mutating func setTrackFields(_ kind: Kind, presentation: ChatMediaPresentation, size: NSSize) {
        body["bg"] = .string(ChatLoomTextBubble.color(presentation.activityBackground))
        body["fg"] = .string(ChatLoomTextBubble.color(presentation.activityForeground))
        body["cut"] = .bool(presentation.cutsOut)
        body["kind"] = .string(kind.rawValue)
        body["cx"] = .number(content.minX)
        body["cy"] = .number(content.minY)
        body["cw"] = .number(size.width)
        body["ch"] = .number(size.height)
        body["bs"] = .number(Self.progressSize)
    }

    private mutating func addTranscription(_ data: ChatMediaVoiceLayoutParameters.TranscribeData?, presentation: ChatMediaPresentation,
                                           control: CGRect?, stableId: UInt32, isRound: Bool) -> Bool {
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
            guard ChatLoomDrawnRecord.validRect(control) else { return false }
            let glyph = isRound ? data.fontColor : presentation.activityBackground
            let icon = live?.transcribeGlyph(stableId: stableId, state: state, color: glyph)
            let blurred = isRound && presentation.isBubble && presentation.presentation.hasWallpaper
            body["tc"] = .record([
                "x": .number(control.minX), "y": .number(control.minY), "w": .number(control.width), "h": .number(control.height),
                "c": blurred ? .null : .string(ChatLoomTextBubble.color(data.backgroundColor)),
                "bl": .bool(blurred), "state": .string(state), "round": .bool(isRound),
                "pending": .bool(state.hasSuffix("Pending")), "pc": .string(ChatLoomTextBubble.color(glyph)),
                "img": .string(icon?.image ?? ""), "s": .string(icon?.animation ?? "")
            ])
            mediaRegions.append((.transcribe, control.offsetBy(dx: content.minX, dy: content.minY)))
        }
        if let size = data.size {
            let top = Self.transcriptionTop
            if let text = data.text {
                let origin = CGPoint(x: content.minX, y: content.minY + top)
                guard let rect = add("tr", text, at: origin) else { return false }
                entries[entries.count - 1].shimmer = data.isTranslateLoading
                mediaRegions.append((.transcription, CGRect(origin: origin, size: size)))
                if !isRound {
                    body["transcript"] = .record(["w": .number(size.width), "h": .number(size.height), "textH": .number(rect.height), "preview": .bool(text.isTruncated)])
                }
                if data.isPending {
                    let dots = data.dotsSize
                    let x = text.lastLineMaxX + dots.width > size.width ? -3 : text.lastLineMaxX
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

    mutating func addVoice(_ item: ChatHistoryMessageRow, parameters source: ChatMediaLayoutParameters?, size: NSSize, message: EngineRawMessage) -> Bool {
        guard let parameters = source as? ChatMediaVoiceLayoutParameters else { return false }
        let duration = parameters.durationLabel(width: max(1, size.width - Self.leftInset))
        return addVoice(scale: item.presentation.scaleFactor, presentation: parameters.presentation, waveform: parameters.waveform,
                        waveformWidth: parameters.waveformWidth, duration: duration, transcription: nil,
                        size: size, message: message)
    }

    mutating func addVoice(scale: CGFloat, presentation: ChatMediaPresentation, waveform: AudioWaveform?, waveformWidth: CGFloat,
                           duration: ChatDrawnSelectableText, transcription: ChatMediaVoiceLayoutParameters.TranscribeData?,
                           size: NSSize, message: EngineRawMessage) -> Bool {
        let center = floorToScreenPixels(scale, Self.progressSize / 2.0)
        let wave = CGRect(x: Self.leftInset, y: center - Self.waveformHeight + 2, width: waveformWidth, height: Self.waveformHeight)
        guard ChatLoomDrawnRecord.validRect(wave), size.width > 0, size.height > 0 else { return false }
        guard add("du", duration, at: CGPoint(x: content.minX + Self.leftInset, y: content.minY + center + 2), placed: false) != nil else { return false }
        setTrackFields(.voice, presentation: presentation, size: size)
        let levels = waveform.map(ChatLoomDrawnAudioImages.waveformLevels)
        let extra: [String: Field] = [
            "play": .image(presentation.playThumb), "pause": .image(presentation.pauseThumb),
            "wx": .number(wave.minX), "wy": .number(wave.minY), "ww": .number(wave.width), "wh": .number(wave.height),
            "wp": levels.map { .list($0.samples.map { .number(CGFloat($0)) }) } ?? .null,
            "wm": .number(CGFloat(levels?.maximum ?? 0)),
            "wfc": .string(ChatLoomTextBubble.color(presentation.waveformForeground)),
            "wbc": .string(ChatLoomTextBubble.color(presentation.waveformBackground)),
            "dx": .number(Self.leftInset), "dy": .number(center + 2),
            "du": .text(slotPrefix + "du"),
            "dw": .number(duration.layoutSize.width),
            "gc": .string(ChatLoomTextBubble.color(presentation.grayText)),
            "uc": .string(ChatLoomTextBubble.color(presentation.activityBackground))
        ]
        body.merge(extra) { _, new in new }
        if let unread = message.consumableContent, !unread.consumed {
            body["ux"] = .number(Self.leftInset + duration.layoutSize.width + 3)
            body["uy"] = .number(wave.maxY + 10)
        }
        mediaRegions.append((.button, CGRect(x: content.minX, y: content.minY, width: Self.progressSize, height: Self.progressSize)))
        mediaRegions.append((.waveform, wave.offsetBy(dx: content.minX, dy: content.minY)))
        let control = transcription.map { _ in
            CGRect(origin: CGPoint(x: wave.maxX + 8, y: 0), size: Self.transcribeSize)
        }
        return addTranscription(transcription, presentation: presentation, control: control, stableId: message.stableId, isRound: false)
    }

    mutating func addMusic(_ item: ChatHistoryMessageRow, parameters source: ChatMediaLayoutParameters?, size: NSSize, file: TelegramMediaFile, message: EngineRawMessage) -> Bool {
        guard let parameters = source as? ChatMediaMusicLayoutParameters else { return false }
        let bars = (0 ..< 4).map { Field.number(Self.barDuration(stableId: message.stableId, index: $0)) }
        body["bd"] = .list(bars)
        let presentation = parameters.presentation
        let center = floorToScreenPixels(item.presentation.scaleFactor, size.height / 2.0)
        let name = parameters.nameLayout
        let duration = parameters.durationLayout
        guard add("mn", name, at: CGPoint(x: content.minX + Self.leftInset, y: content.minY + center - name.layoutSize.height - 2), placed: false) != nil,
              add("du", duration, at: CGPoint(x: content.minX + Self.leftInset, y: content.minY + center + 2), placed: false) != nil else { return false }
        setTrackFields(.music, presentation: presentation, size: size)
        let extra: [String: Field] = [
            "ph": .image(item.presentation.icons[.chatMusicPlaceholder]),
            "cover": .string(live?.images.cover(message: message, file: file) ?? ""),
            "nx": .number(Self.leftInset), "ny": .number(center - name.layoutSize.height - 2),
            "dx": .number(Self.leftInset), "dy": .number(center + 2),
            "mn": .text(slotPrefix + "mn"), "du": .text(slotPrefix + "du"),
            "bc": .string(ChatLoomTextBubble.color(PlatformColor.black.withAlphaComponent(0.5)))
        ]
        body.merge(extra) { _, new in new }
        mediaRegions.append((.cover, CGRect(x: content.minX, y: content.minY, width: Self.progressSize, height: Self.progressSize)))
        return true
    }

    mutating func addFile(_ item: ChatHistoryMessageRow, presentation: ChatMediaPresentation, name: LoomHostTextLayout,
                          download: ChatDrawnSelectableText, finder: ChatDrawnSelectableText, hasThumb: Bool, hasModel: Bool = false,
                          size: NSSize, file: TelegramMediaFile, message: EngineRawMessage) -> Bool {
        let left = hasThumb ? Self.thumbLeftInset : Self.leftInset, side = hasThumb ? Self.thumbSize : Self.progressSize
        let top = hasModel ? size.height - side : 0
        let center = top + floorToScreenPixels(item.presentation.scaleFactor, (size.height - top) / 2)
        let textTop = top + floor((Self.progressSize - Self.fileTextBlock) / 2)
        let nameFrame = CGRect(x: left, y: hasThumb ? center - name.size.height - 2 : textTop, width: name.size.width, height: name.size.height)
        let action = CGPoint(x: left, y: hasThumb ? center + 2 : textTop + Self.fileActionGap)
        let label = LoomCoreTextBackend.Label(file.shownFileName, font: .medium(.text), color: presentation.text.cgColor)
        let title = ChatHostSelectableText(host: name, label: label, interactions: TextViewInteractions(), mayItems: false)
        let placedName = nameFrame.offsetBy(dx: content.minX, dy: content.minY)
        guard add("fn", title, at: placedName.origin, isFileAction: true) != nil else { return false }
        if !System.supportsTransparentFontDrawing, item.presentation.scaleFactor == 1 {
            let background = item.presentation.chat.bubble(item.isIncoming, item.renderType == .bubble).background
            boxes.append(.init(frame: placedName, color: background, radius: 0, bar: nil))
        }
        guard add("fd", download, at: CGPoint(x: content.minX + action.x, y: content.minY + action.y), placed: false, isFileAction: true) != nil,
              add("ff", finder, at: CGPoint(x: content.minX + action.x, y: content.minY + action.y), placed: false, isFileAction: true) != nil else { return false }
        setTrackFields(.file, presentation: presentation, size: size)
        let extra: [String: Field] = [
            "thumb": .bool(hasThumb), "top": .number(top),
            "ts": .string(hasThumb ? (live?.images.thumb(message: message, file: file) ?? "") : ""),
            "ax": .number(action.x), "ay": .number(action.y),
            "fd": .text(slotPrefix + "fd"), "ff": .text(slotPrefix + "ff"),
            "gc": .string(ChatLoomTextBubble.color(presentation.grayText)),
            "thumbIcon": .image(playerPlayThumb),
            "tbg": .string(ChatLoomTextBubble.color(PlatformColor.blackTransparent)), "tfg": .string(ChatLoomTextBubble.color(.white))
        ]
        body.merge(extra) { _, new in new }
        if hasModel {
            body["model"] = .record(["s": .string(live?.modelSource(message, file: file, ink: presentation.grayText) ?? ""), "h": .number(top - ChatFileLayoutParameters.modelPreviewSpacing)])
        }
        let primary = CGRect(x: content.minX, y: content.minY + top, width: side, height: side)
        mediaRegions.append((hasThumb ? .thumb : .button, primary))
        if hasThumb { thumbs.append((message.id, primary)) }
        mediaRegions.append((.name, placedName))
        mediaRegions.append((.action, CGRect(x: content.minX + action.x, y: content.minY + action.y, width: max(download.layoutSize.width, finder.layoutSize.width), height: download.layoutSize.height)))
        return true
    }

    static let muteSide: CGFloat = 30

    static func roundPlayerSource(_ message: EngineRawMessage, source: () -> String?) -> String {
        ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(message) ? "" : source() ?? ""
    }

    static func videoLayoutFacts(_ file: TelegramMediaFile) -> Value {
        guard let layout = file.videoMessageLayout else { return .null }
        let reference = Double(file.videoSize.height) * 10
        func rect(_ r: TelegramMediaVideoDisplayMetadata.Rect) -> Value {
            .list([r.x, r.y, r.w].map { .double(Double($0) / reference) })
        }
        let events = layout.events.map { event -> Value in
            let instant = Value.bool(event.isInstant)
            switch event.data {
            case let .trackMap(a, b): return .list([.string("map"), instant, rect(a), b.map(rect) ?? .null])
            case let .shape(shape): return .list([.string("shape"), instant, .int(Int(shape.rawValue))])
            case let .layout(swapped, pip): return .list([.string("layout"), instant, .bool(swapped), .bool(pip)])
            case let .pipCorner(left, bottom): return .list([.string("corner"), instant, .bool(left), .bool(bottom)])
            case let .pipMove(x, y): return .list([.string("move"), instant, .double(Double(x) / reference), .double(Double(y) / reference)])
            }
        }
        return .record(["aspect": .double(Double(layout.aspect)), "events": .list(events), "opening": .int(layout.events.prefix { $0.pts == 0 }.count)])
    }

    mutating func addRound(_ item: ChatHistoryMessageRow, parameters source: ChatMediaLayoutParameters?, size: NSSize, file: TelegramMediaFile, message: EngineRawMessage) -> Bool {
        guard let parameters = source as? ChatMediaVideoMessageLayoutParameters else { return false }
        let presentation = parameters.presentation
        guard size.width > 0, size.height > 0 else { return false }
        setTrackFields(.round, presentation: presentation, size: size)
        let control: CGRect?
        var pill = CGPoint(x: 0, y: 0)
        if parameters.transcribeData != nil {
            let s = Self.transcribeSize, leading = presentation.isBubble && !presentation.isIncoming
            control = CGRect(x: leading ? 0 : size.width - s.width, y: size.height - s.height, width: s.width, height: s.height)
            if leading { pill.x = s.width + 2 }
        } else { control = nil }
        let muteSize = themeImage(.iconVideoMessageMutedIcon).size
        let viewOnce = ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(message)
        let extra: [String: Field] = [
            "layout": .value(viewOnce ? .null : Self.videoLayoutFacts(file)),
            "player": .string(Self.roundPlayerSource(message) { live?.playerSource(stableId: message.stableId) }),
            "spoiler": .string(viewOnce ? (live?.images.secret(message: message, file: file) ?? "") : ""),
            "pbl": .bool(stamp?.blur == true),
            "ring": .string(ChatLoomTextBubble.color(item.presentation.colors.background)),
            "mute": .string("icon.roundVideoMute"),
            "muteW": .number(muteSize.width), "muteH": .number(muteSize.height),
            "mx": .number(floor((size.width - Self.muteSide) / 2)), "muteSide": .number(Self.muteSide), "my": .number(10),
            "px": .number(pill.x),
            "pph": .number(stamp?.frame.height ?? Self.pillTextHeight + 6), "pty": .number(item.presentation.scaleFactor == 2 ? 0.5 : 1),
            "tbg": .string(ChatLoomTextBubble.color(PlatformColor.blackTransparent)), "tfg": .string(ChatLoomTextBubble.color(.white)),
            "rc": .string(ChatLoomTextBubble.color(PlatformColor.white.withAlphaComponent(0.8)))
        ]
        body.merge(extra) { _, new in new }
        mediaRegions.append((.player, content))
        return addTranscription(parameters.transcribeData, presentation: presentation, control: control, stableId: message.stableId, isRound: true)
    }

    func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages,
               shape: ChatLoomBubbleShape, remainingEntries: Int, remainingCost: Int) -> ChatLoomTextBubble.Admission {
        let textUse = families.intersection([.links, .entities, .richText])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        let batch = entries.compactMap { entry -> (id: String, layout: LoomHostTextLayout)? in
            let id = "\(prefix).\(entry.suffix)"
            guard let layout = ChatLoomTextBubble.hostLayout(for: entry.text, id: id, palette: palette, families: textUse,
                                                        fold: entry.text.fold, fileAction: entry.isFileAction, links: &links) else { return nil }
            return (id: id, layout: layout)
        }
        guard batch.count == entries.count else { return .unsupported }
        return ChatLoomAdmittedTexts.withAdmission(batch, in: registry, images: images, remainingEntries: remainingEntries,
                                                    remainingCost: remainingCost) { admitted in
            var pictures: [LoomPixelImage] = []
            guard ChatLoomBubbleBackdrop.append(backdrop, to: &pictures) else { return .unsupported }
            let markStart = pictures.count
            pictures += marks.map(\.image)
            guard let spanList = admitted.makeSpans() else { return .generationRejected }
            var spans: [String: Value] = [:]
            spans.reserveCapacity(entries.count)
            for (entry, span) in zip(entries, spanList) {
                spans[entry.suffix] = span
            }

            guard let (resolved, names) = Self.resolve(body, images: images, prefix: pictures, spans: spans) else { return .imagesRejected }
            guard let attachedChrome = ChatLoomDrawnRowChrome.admitAttachment(chrome, key: key, prefix: prefix, palette: palette,
                                                                             images: images, body: admitted, links: &links) else { return .unsupported }
            let chromeValue = chrome.map { _ in attachedChrome.value }

            var audio = resolved
            audio["k"] = .int(key)
            audio["id"] = .string("\(key)")
            audio["g"] = .string(prefix)
            if case var .record(model)? = audio["model"], let source = model["s"]?.asString {
                model["s"] = .string("\(source):\(key)")
                audio["model"] = .record(model)
            }
            if let inlineKeyboard {
                audio["mk"] = ChatLoomDrawnElement.values(inlineKeyboard.buttons, names: [String]()[...], key: key)
                audio["mkt"] = .list(inlineKeyboard.textSuffixes.map { spans[$0] ?? .null })
            }
            if case var .list(slots)? = audio["slots"] {
                for index in slots.indices {
                    guard case var .record(fields) = slots[index] else { return .unsupported }
                    fields["k"] = .int(key)
                    fields["id"] = .string("\(key)/\(index)")
                    if let live, let item {
                        guard tracks.indices.contains(index), let status = live.track(tracks[index], key: key, prefix: prefix, item: item) else { return .imagesRejected }
                        fields["l"] = status
                    }
                    slots[index] = .record(fields)
                }
                audio["slots"] = .list(slots)
            } else if let live, let item, let track = tracks.first {
                guard let status = live.track(track, key: key, prefix: prefix, item: item) else { return .imagesRejected }
                audio["l"] = status
            }

            let audioValue: Value = .record(LoomRecord(audio))
            let bubbleValue: Value? = backdrop.map {
                ChatLoomDrawnRecord.backdrop($0, fill: names[0], mask: names[1], direct: shape == .direct, fillMode: fillMode)
            }
            var texts: [ChatLoomDrawnText] = []
            var transcript: ChatLoomDrawnText?
            var time: ChatLoomDrawnText?
            var placed: [Value] = []
            for entry in entries where entry.placed {
                placed.append(.record(LoomRecord(shape: Self.textShape, values: [
                    entry.text.flags, .string(entry.suffix), spans[entry.suffix] ?? .null, .bool(entry.shimmer),
                    ChatLoomDrawnRecord.number(entry.text.origin.x), ChatLoomDrawnRecord.number(entry.text.origin.y)
                ])))
                guard !entry.isFileAction else { continue }
                let text = entry.text
                let frame = CGRect(origin: text.origin, size: text.fold?.size ?? text.drawingSize)
                switch entry.suffix {
                case "d": time = .init(frame: stampFrame ?? frame, layout: text.layout, role: .time, selectable: false)
                case "tr": transcript = .init(frame: frame, layout: text.layout, role: .body)
                default: texts.append(.init(frame: frame, layout: text.layout, role: .caption))
                }
            }
            let textsValue = Value.list(placed)
            let marksValue: Value = .list(marks.enumerated().map { index, mark in
                ChatLoomDrawnRecord.mark(names[markStart + index], frame: mark.frame)
            })
            let boxesValue: Value = .list(boxes.map {
                ChatLoomDrawnRecord.box(frame: $0.frame, color: $0.color, radius: $0.radius, bar: $0.bar)
            })
            var rowRecord: LoomRecord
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
            if let stamp { rowRecord["pill"] = stamp.value }
            var registered = admitted.registered(.record(rowRecord), chrome: attachedChrome, links: links,
                                                 regions: (chrome?.regions ?? []) + regions, families: families)
            registered.textRuns = textRuns
            registered.anchors = inlineKeyboard?.anchors ?? []
            if let transcript { texts.append(transcript) }
            for entry in entries where !entry.placed && !entry.isFileAction {
                let text = entry.text
                let frame = CGRect(origin: text.origin, size: text.fold?.size ?? text.drawingSize)
                texts.append(.init(frame: frame, layout: text.layout, role: .other, selectable: false))
            }
            let chromeTexts = chrome?.texts ?? []
            texts.append(contentsOf: chromeTexts.lazy.filter { $0.role != .time })
            if let date = time ?? chromeTexts.last(where: { $0.role == .time }) { texts.append(date) }
            registered.texts = texts
            return .registered(registered)
        }
    }
}
