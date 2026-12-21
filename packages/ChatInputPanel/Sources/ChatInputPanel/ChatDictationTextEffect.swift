import Cocoa
import QuartzCore
import LoomCore
import LoomUI
import InputTextView
import PlatformServices

public final class ChatDictationTextEffect {
    private struct Reveal {
        var range: NSRange
        var start: CFTimeInterval
        var layer: CALayer?
        var symbol: Int
        var swapAt: CFTimeInterval
        var peak: Float = 1
    }

    private struct GlyphImage {
        let image: CGImage
        let size: NSSize
    }

    public static let scrambleDuration: CFTimeInterval = 0.3
    public static let resolveDuration: CFTimeInterval = 0.16
    private static let fadeIn: CFTimeInterval = 0.06
    private static let stagger: CFTimeInterval = 0.022
    private static let maxStagger: CFTimeInterval = 0.3
    private static let swapInterval: CFTimeInterval = 0.055
    private static let inPlaceLimit = 4, maxReveals = 64
    public static let allSymbols: [String] = ["ᔑ", "ʖ", "ᓵ", "↸", "ᒷ", "⎓", "⊣", "⍑", "╎", "⋮", "ꖌ", "ꖎ", "ᒲ", "リ", "ᑑ", "∷", "ᓭ", "ℸ", "⚍", "⍊", "∴", "⨅", "⟟", "⟒", "⏃", "⋏", "⍜", "⌇", "⊑", "⍀", "⟊", "☊"]

    public static let symbols: [String] = {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize) as CTFont
        let available = allSymbols.filter { symbol in
            let fallback = CTFontCreateForString(font, symbol as CFString, CFRange(location: 0, length: symbol.utf16.count))
            return !(CTFontCopyPostScriptName(fallback) as String).contains("LastResort")
        }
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
        let layer, tint: CALayer
        let distance: Double
        let position: Int
    }

    private struct Wave {
        var range: NSRange
        var origin: Int
        var start: CFTimeInterval
        var tint: NSColor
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
    private var images: [String: GlyphImage] = [:]

    public init(editor: InputEditingSession, animationsEnabled: Bool) {
        self.editor = editor
        self.animationsEnabled = animationsEnabled
    }

    deinit {
        ticker?.invalidate()
        clearAttributes()
        reveals.forEach { $0.layer?.removeFromSuperlayer() }
        wave?.glyphs.forEach { $0.layer.removeFromSuperlayer() }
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
        reveals.forEach { $0.layer?.removeFromSuperlayer() }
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        current.glyphs.forEach { $0.layer.removeFromSuperlayer() }
        CATransaction.commit()
        guard let editor else { return }
        let length = editor.editorString.utf16.count
        if clearingAll {
            if length > 0 { editor.clearEffectColor(forCharacterRange: NSMakeRange(0, length)) }
            return
        }
        for glyph in current.glyphs where NSMaxRange(glyph.range) <= length { editor.clearEffectColor(forCharacterRange: glyph.range) }
    }

    func ripple(range: NSRange, from origin: Int, after delay: CFTimeInterval, tint: NSColor) {
        guard canAnimate, let editor, editor.editorWindow != nil else { return }
        let clamped = NSIntersectionRange(range, NSMakeRange(0, editor.editorString.utf16.count))
        guard clamped.length > 0 else { return }
        beginWave(Wave(range: clamped, origin: origin, start: CACurrentMediaTime() + delay, tint: tint), deadlines: [delay, delay + 1.2])
    }

    public func arrive(ranges: [NSRange], within range: NSRange, text: String, tint: NSColor) {
        guard canAnimate, editor?.editorWindow != nil, let first = ranges.first, range.length > 0 else { return }
        beginWave(Wave(range: range, origin: first.location, start: CACurrentMediaTime(), tint: tint, arrivals: ranges, expected: text), deadlines: [0.1, 0.82])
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
        let now = CACurrentMediaTime()
        for index in reveals.indices {
            let elapsed = now - reveals[index].start
            if elapsed < Self.scrambleDuration {
                reveals[index].peak = elapsed <= 0 ? 0 : Float(min(1, elapsed / Self.fadeIn))
                reveals[index].start = now - Self.scrambleDuration
            }
        }
        finishing = self
        let length = editor.editorString.utf16.count
        let clamped = NSIntersectionRange(range, NSMakeRange(0, length))
        guard clamped.length > 0 else { return step() }
        let settle = reveals.map { $0.start + Self.scrambleDuration + Self.resolveDuration - now }.max() ?? 0
        updateShimmer("finish", clamped, length, editor, now: now, delay: settle)
    }

    func loopShimmer(range: NSRange, after delay: CFTimeInterval = 0) {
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
                               now: Double = CACurrentMediaTime(), delay: Double = 0, text: String? = nil) {
        let plan = motion("shimmerTransition", [shimmer?.motion ?? .null, .string(event), .double(now), .double(delay), .int(range.length)])
        guard let deadline = plan["deadline"]?.asDouble else { return }
        shimmer = Shimmer(range: range, length: length, motion: .record(plan), expected: text)
        finishing = self
        runShimmer(in: editor, until: deadline)
    }

    public func redraw() { step() }

    private func runShimmer(in editor: InputEditingSession, until deadline: CFTimeInterval) {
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
            } else {
                reveal.layer?.removeFromSuperlayer()
                if reveal.range.location < length {
                    editor.clearEffectColor(forCharacterRange: NSIntersectionRange(reveal.range, NSMakeRange(0, length)))
                }
            }
        }
        let now = CACurrentMediaTime()
        var index = animated.location
        var count = 0
        while index < NSMaxRange(animated), index < length, updated.count < Self.maxReveals {
            let character = text.rangeOfComposedCharacterSequence(at: index)
            index = NSMaxRange(character)
            if text.substring(with: character).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let start = now + min(Double(count) * Self.stagger, Self.maxStagger)
            updated.append(Reveal(range: character, start: start, layer: nil, symbol: Int.random(in: 0 ..< Self.symbols.count), swapAt: start))
            count += 1
        }
        reveals = updated
        step()
        if reveals.isEmpty { return stopTicking() }
        startTicking()
        let total = Self.maxStagger + Self.scrambleDuration + Self.resolveDuration + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + total) { [weak self] in self?.step() }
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
            reveals.forEach { $0.layer?.removeFromSuperlayer() }
            reveals.removeAll()
            wave?.glyphs.forEach { $0.layer.removeFromSuperlayer() }
            wave = nil
            endShimmer()
            finishing = nil
            return
        }
        let now = CACurrentMediaTime()
        let length = storage.length
        let fallback = editor.editorTextColor ?? NSColor.textColor
        let scale = editor.editorWindow?.backingScaleFactor ?? 2
        let total = Self.scrambleDuration + Self.resolveDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var running: [Reveal] = []
        for var reveal in reveals {
            guard NSMaxRange(reveal.range) <= length else {
                reveal.layer?.removeFromSuperlayer()
                continue
            }
            let elapsed = now - reveal.start
            if elapsed >= total {
                editor.clearEffectColor(forCharacterRange: reveal.range)
                reveal.layer?.removeFromSuperlayer()
                continue
            }
            let color = (storage.attribute(.foregroundColor, at: reveal.range.location, effectiveRange: nil) as? NSColor) ?? fallback
            if elapsed < 0 {
                editor.setEffectColor(color.withAlphaComponent(0), forCharacterRange: reveal.range)
                reveal.layer?.opacity = 0
                running.append(reveal)
                continue
            }
            let rect = editor.textRect(forCharacterRange: reveal.range) ?? .zero
            let font = (storage.attribute(.font, at: reveal.range.location, effectiveRange: nil) as? NSFont) ?? editor.editorFont ?? NSFont.normal(.text)
            if reveal.layer == nil, reveal.peak > 0, let parent = editor.effectHostLayer {
                let layer = CALayer()
                layer.name = "dictationScramble"
                layer.contentsScale = scale
                layer.contentsGravity = .center
                parent.addSublayer(layer)
                reveal.layer = layer
            }
            if reveal.layer != nil, now >= reveal.swapAt || reveal.layer?.contents == nil {
                var next = Int.random(in: 0 ..< Self.symbols.count)
                if next == reveal.symbol { next = (next + 1) % Self.symbols.count }
                reveal.symbol = next
                reveal.swapAt = now + Self.swapInterval * Double.random(in: 0.7 ... 1.3)
                if let glyph = image(Self.symbols[next], font: font, color: color, scale: scale) {
                    reveal.layer?.contents = glyph.image
                    let size = NSSize(width: max(rect.width, glyph.size.width), height: max(rect.height, glyph.size.height))
                    reveal.layer?.frame = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
                }
            } else if let layer = reveal.layer {
                let size = layer.bounds.size
                layer.frame = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
            }
            if elapsed < Self.scrambleDuration {
                editor.setEffectColor(color.withAlphaComponent(0), forCharacterRange: reveal.range)
                reveal.layer?.opacity = Float(min(1, elapsed / Self.fadeIn))
            } else {
                let progress = (elapsed - Self.scrambleDuration) / Self.resolveDuration
                let eased = 1 - pow(1 - progress, 3)
                editor.setEffectColor(color.withAlphaComponent(color.alphaComponent * CGFloat(eased)), forCharacterRange: reveal.range)
                reveal.layer?.opacity = reveal.peak * Float(1 - eased)
            }
            running.append(reveal)
        }
        CATransaction.commit()
        reveals = running
        stepWave(now: now, editor: editor, storage: storage)
        stepShimmer(now: now, editor: editor, storage: storage, fallback: fallback)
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

    private func stepShimmer(now: CFTimeInterval, editor: InputEditingSession, storage: NSAttributedString, fallback: NSColor) {
        guard let current = shimmer else { return }
        let length = storage.length
        let band = motion("shimmerBand", [current.motion, .double(now)])
        let finished = band["finished"] != .bool(false)
        if let expected = current.expected, !finished, length != current.length || storage.string != expected { return }
        let range = NSIntersectionRange(current.range, NSMakeRange(0, length))
        let active = Set(reveals.map { $0.range.location } + (wave?.glyphs.map { $0.range.location } ?? []))
        let characters = Self.characterRanges(in: storage.string as NSString, range: range)
        if finished || range.length == 0 || length != current.length {
            for character in characters where !active.contains(character.location) { editor.clearEffectColor(forCharacterRange: character) }
            endShimmer()
            return
        }
        guard band["started"] == .bool(true), let travel = band["travel"]?.asDouble, let depth = band["depth"]?.asDouble else { return }
        let center = -10 + Double(characters.count + 20) * travel
        for (position, character) in characters.enumerated() where !active.contains(character.location) {
            let distance = (Double(position) - center) / 5
            let factor = 1 - depth * (1 - exp(-distance * distance))
            if factor > 0.995 {
                editor.clearEffectColor(forCharacterRange: character)
            } else {
                let color = (storage.attribute(.foregroundColor, at: character.location, effectiveRange: nil) as? NSColor) ?? fallback
                editor.setEffectColor(color.withAlphaComponent(color.alphaComponent * factor), forCharacterRange: character)
            }
        }
    }

    private func stepWave(now: CFTimeInterval, editor: InputEditingSession, storage: NSAttributedString) {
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
        inCATransaction {
            for (glyph, pose) in zip(current.glyphs, poses) {
                guard let values = pose.asList, values.count == 4, let y = values[0].asDouble, let scale = values[1].asDouble,
                      let tint = values[2].asDouble, let opacity = values[3].asDouble else { continue }
                glyph.layer.transform = CATransform3DScale(CATransform3DMakeTranslation(0, y, 0), scale, scale, 1)
                glyph.tint.opacity = Float(tint)
                glyph.layer.opacity = Float(opacity)
            }
        }
    }

    private func startWave(_ pending: Wave, editor: InputEditingSession, storage: NSAttributedString) -> Wave? {
        guard let parent = editor.effectHostLayer else { return nil }
        let text = storage.string as NSString
        let range = NSIntersectionRange(pending.range, NSMakeRange(0, text.length))
        guard range.length > 0 else { return nil }
        let scale = editor.editorWindow?.backingScaleFactor ?? 2
        let space = editor.editorWindow?.colorSpace?.cgColorSpace ?? CGColorSpaceCreateDeviceRGB()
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for candidate in candidates {
            guard let image = snapshot(characters: candidate.range, rect: candidate.rect, in: editor, scale: scale, space: space) else { continue }
            let layer = CALayer()
            layer.name = "dictationWave"
            layer.contentsScale = scale
            layer.contents = image
            layer.frame = candidate.rect
            let mask = CALayer()
            mask.contentsScale = scale
            mask.contents = image
            mask.frame = layer.bounds
            let tint = CALayer()
            tint.frame = layer.bounds
            tint.backgroundColor = pending.tint.cgColor
            tint.mask = mask
            tint.opacity = 0.9
            layer.addSublayer(tint)
            parent.addSublayer(layer)
            let distance = pending.arrivals == nil ? Double(abs(candidate.position - originPosition)) : Double(glyphs.count)
            glyphs.append(WaveGlyph(range: candidate.range, layer: layer, tint: tint, distance: distance, position: candidate.position))
        }
        CATransaction.commit()
        guard !glyphs.isEmpty else { return nil }
        let fallback = editor.editorTextColor ?? NSColor.textColor
        for glyph in glyphs {
            let color = (storage.attribute(.foregroundColor, at: glyph.range.location, effectiveRange: nil) as? NSColor) ?? fallback
            editor.setEffectColor(color.withAlphaComponent(0), forCharacterRange: glyph.range)
        }
        let font = (storage.attribute(.font, at: glyphs[0].range.location, effectiveRange: nil) as? NSFont) ?? editor.editorFont ?? NSFont.normal(.text)
        var started = pending
        started.text = storage.string
        started.glyphs = glyphs
        started.animation = .record(motion("dictationGlyphPlan", [
            .bool(pending.arrivals != nil), .int(characters.count), loomD(font.pointSize),
            .list(glyphs.map { [.double($0.distance), .int($0.position)] })
        ]))
        return started
    }

    private static func pixelAligned(_ rect: NSRect, scale: CGFloat) -> NSRect {
        let minX = floor(rect.minX * scale) / scale
        let minY = floor(rect.minY * scale) / scale
        return NSRect(x: minX, y: minY, width: ceil(rect.maxX * scale) / scale - minX, height: ceil(rect.maxY * scale) / scale - minY)
    }

    private func snapshot(characters: NSRange, rect: NSRect, in editor: InputEditingSession, scale: CGFloat, space: CGColorSpace) -> CGImage? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        let deep = editor.editorWindow?.canRepresent(.p3) == true
        return Self.glyphBitmap(width: Int(round(rect.width * scale)), height: Int(round(rect.height * scale)), scale: scale, space: space, deep: deep, flippedHeight: rect.height) {
            editor.drawText(characterRange: characters, relativeTo: rect)
        }
    }

    private static func glyphBitmap(width: Int, height: Int, scale: CGFloat, space: CGColorSpace, deep: Bool = false, flippedHeight: CGFloat? = nil, draw: () -> Void) -> CGImage? {
        let bitmapInfo = deep ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo) else { return nil }
        context.scaleBy(x: scale, y: scale)
        if let flippedHeight {
            context.translateBy(x: 0, y: flippedHeight)
            context.scaleBy(x: 1, y: -1)
        }
        drawGlyphs(in: context, flipped: flippedHeight != nil, draw)
        return context.makeImage()
    }

    public static func drawGlyphs(in context: CGContext, flipped: Bool, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: flipped)
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func image(_ symbol: String, font: NSFont, color: NSColor, scale: CGFloat) -> GlyphImage? {
        let key = "\(symbol)|\(font.fontName)|\(font.pointSize)|\(color.description)|\(scale)"
        if let cached = images[key] { return cached }
        let string = LoomCoreTextBackend.Label(symbol, font: font, color: color)
        let bounds = string.size
        let size = NSSize(width: ceil(bounds.width) + 2, height: ceil(bounds.height) + 2)
        guard size.width > 0, size.height > 0 else { return nil }
        let bitmap = Self.glyphBitmap(width: Int(size.width * scale), height: Int(size.height * scale), scale: scale, space: CGColorSpaceCreateDeviceRGB()) {
            string.draw(at: NSPoint(x: 1, y: 1))
        }
        guard let image = bitmap else { return nil }
        if images.count > 256 { images.removeAll() }
        let glyph = GlyphImage(image: image, size: size)
        images[key] = glyph
        return glyph
    }

}
