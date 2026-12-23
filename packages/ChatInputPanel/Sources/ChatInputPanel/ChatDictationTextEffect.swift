import Foundation
import LoomAppKit
import LoomCore
import LoomUI
import InputTextView
import PlatformServices

public final class ChatDictationTextEffect {
    private struct Reveal {
        let range: NSRange
        var motion: Value
        var ghost: LoomTextGhost?
        var symbol: Int?
    }

    public static let scrambleDuration: TimeInterval = 0.3
    private static let inPlaceLimit = 4, maxReveals = 64
    public static let allSymbols: [String] = ["ᔑ", "ʖ", "ᓵ", "↸", "ᒷ", "⎓", "⊣", "⍑", "╎", "⋮", "ꖌ", "ꖎ", "ᒲ", "リ", "ᑑ", "∷", "ᓭ", "ℸ", "⚍", "⍊", "∴", "⨅", "⟟", "⟒", "⏃", "⋏", "⍜", "⌇", "⊑", "⍀", "⟊", "☊"]

    public static let symbols: [String] = {
        let available = allSymbols.filter(Platform.current.fonts.typeface(named: nil, size: LoomFont.systemFontSize).renders)
        return available.isEmpty ? ["∴", "⋮", "∷"] : available
    }()

    private struct Shimmer {
        var range: NSRange
        var length: Int
        var motion: Value
        var expected: String?
    }

    private func motion(_ event: String, _ args: [Value]) -> LoomRecord { ChatInputRootPlanner.shared.resolve(event, args, document: nil, cache: false) }

    private struct WaveGlyph {
        let range: NSRange
        let ghost: LoomTextGhost
        let distance: Double
        let position: Int
    }

    private struct Wave {
        var range: NSRange
        var origin: Int
        var start: TimeInterval
        var tint: PlatformColor
        var text: String?
        var glyphs: [WaveGlyph] = []
        var animation: Value = .null
        var arrivals: [NSRange]?
        var expected: String?
    }

    private static let maxWaveGlyphs = 160

    private weak var editor: InputEditingSession?
    private let animationsEnabled: Bool
    private var reveals: [Reveal] = []
    private var shimmer: Shimmer?
    private var wave: Wave?
    private var finishing: ChatDictationTextEffect?
    private var editObserver: NSObjectProtocol?
    private var pending: (text: String, animated: NSRange, kept: Int)?
    private var ticker: LoomFrameLink?
    private var images: [String: (image: CGImage, size: NSSize)] = [:]

    public init(editor: InputEditingSession, animationsEnabled: Bool) {
        self.editor = editor
        self.animationsEnabled = animationsEnabled
    }

    deinit {
        ticker?.invalidate()
        clearAttributes()
        if let editObserver { NotificationCenter.default.removeObserver(editObserver) }
    }

    var canAnimate: Bool { animationsEnabled && !Platform.current.accessibility.reduceMotion }

    static func changedRange(from previous: String, to current: String) -> NSRange {
        let before = Array(previous)
        let after = Array(current)
        var prefix = 0
        while prefix < min(before.count, after.count), before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(before.count, after.count) - prefix,
              before[before.count - suffix - 1] == after[after.count - suffix - 1] {
            suffix += 1
        }
        let start = current.index(current.startIndex, offsetBy: prefix)
        let end = current.index(current.endIndex, offsetBy: -suffix)
        return NSRange(start ..< end, in: current)
    }

    static func animatedRange(from previous: String, to current: String) -> NSRange {
        let changed = changedRange(from: previous, to: current)
        let suffix = (current as NSString).length - NSMaxRange(changed)
        let replaced = (previous as NSString).length - changed.location - suffix
        guard replaced > inPlaceLimit else { return changed }
        let skip = min(replaced, changed.length)
        return NSRange(location: changed.location + skip, length: changed.length - skip)
    }

    func cancelReveal() {
        pending = nil
        stopTicking()
        clearAttributes()
        reveals.removeAll()
        endWave()
        endShimmer()
        finishing = nil
    }

    private func clearAttributes() {
        guard let editor, !reveals.isEmpty || shimmer != nil || wave != nil else { return }
        let length = editor.editorString.utf16.count
        if length > 0 { editor.clearEffectColor(forCharacterRange: NSMakeRange(0, length)) }
    }

    private func endWave(clearingAll: Bool = false) {
        guard let current = wave else { return }
        wave = nil
        guard let editor else { return }
        let length = editor.editorString.utf16.count
        if clearingAll {
            if length > 0 { editor.clearEffectColor(forCharacterRange: NSMakeRange(0, length)) }
            return
        }
        for glyph in current.glyphs where NSMaxRange(glyph.range) <= length { editor.clearEffectColor(forCharacterRange: glyph.range) }
    }

    func ripple(range: NSRange, from origin: Int, after delay: TimeInterval, tint: PlatformColor) {
        guard canAnimate, let editor, editor.editorWindow != nil else { return }
        let clamped = NSIntersectionRange(range, NSMakeRange(0, editor.editorString.utf16.count))
        guard clamped.length > 0 else { return }
        beginWave(Wave(range: clamped, origin: origin, start: PlatformClock.now + delay, tint: tint), deadlines: [delay, delay + 1.2])
    }

    public func arrive(ranges: [NSRange], within range: NSRange, text: String, tint: PlatformColor) {
        guard canAnimate, editor?.editorWindow != nil, let first = ranges.first, range.length > 0 else { return }
        beginWave(Wave(range: range, origin: first.location, start: PlatformClock.now, tint: tint, arrivals: ranges, expected: text), deadlines: [0.1, 0.82])
    }

    private func beginWave(_ next: Wave, deadlines: [Double]) {
        endWave()
        wave = next
        finishing = self
        startTicking()
        for deadline in deadlines {
            DispatchQueue.main.asyncAfter(deadline: .now() + deadline) { [weak self] in self?.step() }
        }
    }

    private func endShimmer() {
        shimmer = nil
        if let editObserver {
            NotificationCenter.default.removeObserver(editObserver)
            self.editObserver = nil
        }
    }

    public func finish(range: NSRange) {
        guard canAnimate, let editor, editor.editorWindow != nil else { return cancelReveal() }
        pending = nil
        let now = PlatformClock.now
        let settle = moveReveals("finish", at: now)
        finishing = self
        let length = editor.editorString.utf16.count
        let clamped = NSIntersectionRange(range, NSMakeRange(0, length))
        guard clamped.length > 0 else { return step() }
        updateShimmer("finish", clamped, length, editor, now: now, delay: settle)
    }

    func loopShimmer(range: NSRange, after delay: TimeInterval = 0) {
        guard canAnimate, let editor, editor.editorWindow != nil else { return }
        let length = editor.editorString.utf16.count
        let clamped = NSIntersectionRange(range, NSMakeRange(0, length))
        guard clamped.length > 0 else { return }
        if let current = shimmer, current.range != clamped { removeShimmerAttributes(current.range) }
        updateShimmer("loop", clamped, length, editor, delay: delay)
    }

    func settleShimmer(range: NSRange, text: String?) {
        guard let current = shimmer, let editor else { return }
        updateShimmer("settle", text == nil ? current.range : range, text?.utf16.count ?? current.length, editor, text: text ?? current.expected)
    }

    private func updateShimmer(_ event: String, _ range: NSRange, _ length: Int, _ editor: InputEditingSession,
                               now: Double = PlatformClock.now, delay: Double = 0, text: String? = nil) {
        let plan = motion("shimmerTransition", [shimmer?.motion ?? .null, .string(event), .double(now), .double(delay), .int(range.length)])
        guard let deadline = plan["deadline"]?.asDouble else { return }
        shimmer = Shimmer(range: range, length: length, motion: .record(plan), expected: text)
        finishing = self
        runShimmer(in: editor, until: deadline)
    }

    public func redraw() { step() }

    private func runShimmer(in editor: InputEditingSession, until deadline: TimeInterval) {
        if editObserver == nil {
            editObserver = editor.observeTextChanges { [weak self] in
                guard let self else { return }
                if let expected = self.shimmer?.expected, self.editor?.editorString == expected { return }
                self.cancelReveal()
            }
        }
        startTicking()
        step()
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) { [weak self] in self?.step() }
    }

    private func removeShimmerAttributes(_ range: NSRange) {
        guard let editor else { return }
        let clamped = NSIntersectionRange(range, NSMakeRange(0, editor.editorString.utf16.count))
        if clamped.length > 0 { editor.clearEffectColor(forCharacterRange: clamped) }
    }

    func revealChange(from previous: String, to current: String) {
        guard canAnimate, let editor, editor.editorWindow != nil else { return cancelReveal() }
        let changed = Self.changedRange(from: previous, to: current)
        let animated = Self.animatedRange(from: previous, to: current)
        if editor.editorString == current {
            pending = nil
            apply(animated: animated, keptBefore: changed.location, in: editor)
        } else {
            pending = (current, animated, changed.location)
            DispatchQueue.main.async { [weak self] in
                guard let self, let pending = self.pending, pending.text == current, let editor = self.editor, editor.editorString == current else { return }
                self.pending = nil
                self.apply(animated: pending.animated, keptBefore: pending.kept, in: editor)
            }
        }
    }

    private func apply(animated: NSRange, keptBefore: Int, in editor: InputEditingSession) {
        let text = editor.editorString as NSString
        let length = text.length
        var updated: [Reveal] = []
        for reveal in reveals {
            if NSMaxRange(reveal.range) <= keptBefore, NSMaxRange(reveal.range) <= length {
                updated.append(reveal)
            } else if reveal.range.location < length {
                editor.clearEffectColor(forCharacterRange: NSIntersectionRange(reveal.range, NSMakeRange(0, length)))
            }
        }
        var index = animated.location
        while index < NSMaxRange(animated), index < length, updated.count < Self.maxReveals {
            let character = text.rangeOfComposedCharacterSequence(at: index)
            index = NSMaxRange(character)
            if text.substring(with: character).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            updated.append(Reveal(range: character, motion: .null))
        }
        reveals = updated
        let total = moveReveals("begin", at: PlatformClock.now)
        step()
        if reveals.isEmpty { return stopTicking() }
        startTicking()
        DispatchQueue.main.asyncAfter(deadline: .now() + total + 0.05) { [weak self] in self?.step() }
    }

    @discardableResult
    private func moveReveals(_ event: String, at now: TimeInterval) -> Double {
        guard !reveals.isEmpty else { return 0 }
        let plan = motion("dictationReveals", [.string(event), .list(reveals.map(\.motion)), .double(now), .int(Int.random(in: 0 ..< 1 << 30)), .int(Self.symbols.count)])
        guard let motions = plan["reveals"]?.asList, motions.count == reveals.count else { return 0 }
        for index in motions.indices { reveals[index].motion = motions[index] }
        return plan["settle"]?.asDouble ?? 0
    }

    private func startTicking() {
        if ticker == nil {
            ticker = LoomScreenFrames.shared.link(maxFps: 120, { [weak self] _ in self?.step() })
        }
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
    }

    private func step() {
        guard let editor, let storage = editor.textStorage else {
            stopTicking()
            reveals.removeAll()
            wave = nil
            endShimmer()
            finishing = nil
            return
        }
        let now = PlatformClock.now
        let length = storage.length
        let scale = editor.editorWindow?.backingScaleFactor ?? 2
        reveals.removeAll { NSMaxRange($0.range) > length }
        moveReveals("step", at: now)
        var running: [Reveal] = []
        for var reveal in reveals {
            guard case let .record(pose) = reveal.motion, let shown = pose["text"]?.asDouble else {
                editor.clearEffectColor(forCharacterRange: reveal.range)
                continue
            }
            let color = editor.textColor(at: reveal.range.location)
            editor.setEffectColor(color.withAlphaComponent(color.alphaComponent * shown), forCharacterRange: reveal.range)
            if let symbol = pose["shows"]?.asInt, let opacity = pose["ghost"]?.asDouble {
                let rect = editor.textRect(forCharacterRange: reveal.range) ?? .zero, ghost = reveal.ghost ?? LoomTextGhost(scale: scale, name: "dictationScramble")
                if reveal.ghost == nil { editor.attach(ghost) }
                if reveal.symbol != symbol, let glyph = image(Self.symbols[symbol], font: editor.textFont(at: reveal.range.location), color: color, scale: scale) {
                    ghost.mark(glyph.image)
                    ghost.center(in: rect, atLeast: glyph.size)
                    reveal.symbol = symbol
                } else {
                    ghost.center(in: rect)
                }
                ghost.opacity = opacity
                reveal.ghost = ghost
            }
            running.append(reveal)
        }
        reveals = running
        stepWave(now: now, editor: editor, storage: storage)
        stepShimmer(now: now, editor: editor, storage: storage)
        if reveals.isEmpty && shimmer == nil && wave == nil {
            stopTicking()
            finishing = nil
        }
    }

    private static func characterRanges(in text: NSString, range: NSRange) -> [NSRange] {
        var characters: [NSRange] = []
        var index = range.location
        while index < NSMaxRange(range) {
            let character = text.rangeOfComposedCharacterSequence(at: index)
            index = NSMaxRange(character)
            characters.append(character)
        }
        return characters
    }

    private func stepShimmer(now: TimeInterval, editor: InputEditingSession, storage: NSAttributedString) {
        guard let current = shimmer else { return }
        let length = storage.length
        let range = NSIntersectionRange(current.range, NSMakeRange(0, length))
        let characters = Self.characterRanges(in: storage.string as NSString, range: range)
        let band = motion("shimmerBand", [current.motion, .double(now), .int(characters.count)])
        let finished = band["finished"] != .bool(false)
        if let expected = current.expected, !finished, length != current.length || storage.string != expected { return }
        let active = Set(reveals.map { $0.range.location } + (wave?.glyphs.map { $0.range.location } ?? []))
        if finished || range.length == 0 || length != current.length {
            for character in characters where !active.contains(character.location) { editor.clearEffectColor(forCharacterRange: character) }
            endShimmer()
            return
        }
        for (character, factor) in zip(characters, band["factors"]?.asList ?? []) where !active.contains(character.location) {
            let factor = factor.asDouble ?? 1
            if factor > 0.995 {
                editor.clearEffectColor(forCharacterRange: character)
            } else {
                let color = editor.textColor(at: character.location)
                editor.setEffectColor(color.withAlphaComponent(color.alphaComponent * factor), forCharacterRange: character)
            }
        }
    }

    private func stepWave(now: TimeInterval, editor: InputEditingSession, storage: NSAttributedString) {
        guard var current = wave, now >= current.start else { return }
        if current.text == nil {
            if let expected = current.expected, storage.length != expected.utf16.count || storage.string != expected {
                if now - current.start > 0.6 { wave = nil }
                return
            }
            guard let started = startWave(current, editor: editor, storage: storage) else {
                wave = nil
                return
            }
            current = started
            wave = current
        }
        let elapsed = now - current.start
        if storage.length != current.text?.utf16.count || storage.string != current.text { return endWave(clearingAll: true) }
        let dimming = shimmer.flatMap { $0.range == current.range ? $0.motion : nil }
        let frame = motion("dictationGlyphs", [current.animation, .double(elapsed), dimming ?? .null, .double(now)])
        guard let poses = frame["poses"]?.asList, poses.count == current.glyphs.count else { return endWave() }
        for (glyph, pose) in zip(current.glyphs, poses) {
            guard let values = pose.asList, values.count == 4, let y = values[0].asDouble, let scale = values[1].asDouble,
                  let tint = values[2].asDouble, let opacity = values[3].asDouble else { continue }
            glyph.ghost.pose(y: y, scale: scale)
            glyph.ghost.tintOpacity = tint
            glyph.ghost.opacity = opacity
        }
    }

    private func startWave(_ pending: Wave, editor: InputEditingSession, storage: NSAttributedString) -> Wave? {
        let text = storage.string as NSString
        let range = NSIntersectionRange(pending.range, NSMakeRange(0, text.length))
        guard range.length > 0 else { return nil }
        let scale = editor.editorWindow?.backingScaleFactor ?? 2
        let visible = editor.visibleEditorRect
        let characters = Self.characterRanges(in: text, range: range)
        let originPosition = characters.firstIndex(where: { NSLocationInRange(pending.origin, $0) }) ?? 0
        var candidates: [(position: Int, range: NSRange, rect: NSRect)] = []
        for (position, character) in characters.enumerated() {
            guard !text.substring(with: character).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let arrivals = pending.arrivals, !arrivals.contains(where: { NSIntersectionRange($0, character).length > 0 }) {
                continue
            }
            guard editor.hasGlyphs(forCharacterRange: character), let bounds = editor.textRect(forCharacterRange: character) else { continue }
            guard bounds.intersects(visible) else { continue }
            candidates.append((position, character, Self.pixelAligned(bounds.insetBy(dx: -3, dy: -2), scale: scale)))
        }
        if pending.arrivals == nil {
            candidates.sort { abs($0.position - originPosition) < abs($1.position - originPosition) }
        }
        candidates = Array(candidates.prefix(Self.maxWaveGlyphs))
        guard !candidates.isEmpty else { return nil }
        for candidate in candidates { editor.clearEffectColor(forCharacterRange: candidate.range) }
        var glyphs: [WaveGlyph] = []
        for candidate in candidates {
            guard let ghost = editor.ghost(of: candidate.range, in: candidate.rect, tint: pending.tint, name: "dictationWave") else { continue }
            ghost.tintOpacity = 0.9
            editor.attach(ghost)
            let distance = pending.arrivals == nil ? Double(abs(candidate.position - originPosition)) : Double(glyphs.count)
            glyphs.append(WaveGlyph(range: candidate.range, ghost: ghost, distance: distance, position: candidate.position))
        }
        guard !glyphs.isEmpty else { return nil }
        for glyph in glyphs {
            editor.setEffectColor(editor.textColor(at: glyph.range.location).withAlphaComponent(0), forCharacterRange: glyph.range)
        }
        var started = pending
        started.text = storage.string
        started.glyphs = glyphs
        started.animation = .record(motion("dictationGlyphPlan", [
            .bool(pending.arrivals != nil), .int(characters.count), loomD(editor.textFont(at: glyphs[0].range.location).pointSize),
            .list(glyphs.map { [.double($0.distance), .int($0.position)] })
        ]))
        return started
    }

    private static func pixelAligned(_ rect: NSRect, scale: CGFloat) -> NSRect {
        let minX = floor(rect.minX * scale) / scale
        let minY = floor(rect.minY * scale) / scale
        return NSRect(x: minX, y: minY, width: ceil(rect.maxX * scale) / scale - minX, height: ceil(rect.maxY * scale) / scale - minY)
    }

    private func image(_ symbol: String, font: LoomFont, color: PlatformColor, scale: CGFloat) -> (image: CGImage, size: NSSize)? {
        let key = "\(symbol)|\(font.fontName)|\(font.pointSize)|\(color.loomSRGBHex)|\(scale)"
        if let cached = images[key] { return cached }
        let string = LoomCoreTextBackend.Label(symbol, font: font, color: color.cgColor)
        let size = NSSize(width: ceil(string.size.width) + 2, height: ceil(string.size.height) + 2)
        guard let image = LoomRaster.text(size: size, scale: scale, flipped: false, draw: { string.draw(at: NSPoint(x: 1, y: 1)) }) else { return nil }
        if images.count > 256 { images.removeAll() }
        images[key] = (image, size)
        return (image, size)
    }
}
