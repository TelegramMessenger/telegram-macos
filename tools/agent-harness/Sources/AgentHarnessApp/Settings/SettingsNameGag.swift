import AppKit
import TGUIKit

struct SettingsNameMotion {
    static let gray: CGFloat = 0.42
    static let stay: CFTimeInterval = 0.8
    static let blow: CGFloat = 34
    private static let pull: CGFloat = 300
    private static let wobble: CGFloat = 520
    private(set) var open: CGFloat = 0
    private(set) var ink: CGFloat = 0
    private(set) var punch: CGFloat = 0
    private(set) var strain: CGFloat = 0
    private(set) var glow: CGFloat = 0
    private(set) var wanted = false
    private(set) var struck = false
    private(set) var braced = false
    private(set) var tension: CGFloat = 0
    private var speed: CGFloat = 0
    private var swing: CGFloat = 0
    private var hold: CFTimeInterval = 0
    private var clock: Double = 0

    var resting: Bool {
        return !wanted && open == 0 && speed == 0 && punch == 0 && swing == 0 && strain == 0 && glow == 0
    }

    var shade: CGFloat {
        return min(1, max(0, open)) * (SettingsNameMotion.gray + (1 - SettingsNameMotion.gray) * max(ink, glow))
    }

    var size: CGFloat {
        return max(0.01, (0.5 + 0.5 * open) * (1 + 0.45 * punch))
    }

    func shiver(_ lane: Int) -> CGFloat {
        let turn = clock * 2 * .pi
        let seat = Double(lane)
        return strain * CGFloat(0.6 * sin(turn * 21 + seat * 2.1) + 0.4 * sin(turn * 34 + seat * 4.7))
    }

    mutating func pull(_ tension: CGFloat = 0) {
        guard !struck, !braced else { return }
        wanted = true
        self.tension = min(1, max(0, tension))
    }

    mutating func drop() {
        guard !struck, !braced else { return }
        wanted = false
        tension = 0
    }

    mutating func brace() {
        guard !struck else { return }
        wanted = true
        braced = true
        tension = 1
    }

    mutating func bang() {
        wanted = true
        tension = 0
        struck = true
        hold = SettingsNameMotion.stay
        swing += SettingsNameMotion.blow
    }

    mutating func snap() {
        self = SettingsNameMotion()
    }

    mutating func step(_ passed: CFTimeInterval) {
        var left = min(0.05, max(0, passed))
        while left > 0 {
            let slice = min(left, 0.004)
            advance(CGFloat(slice))
            left -= slice
            if struck {
                hold -= slice
                if hold <= 0 {
                    struck = false
                    wanted = false
                }
            }
        }
    }

    private mutating func advance(_ slice: CGFloat) {
        let goal: CGFloat = wanted ? 1 : 0
        let grip: CGFloat = wanted ? 0.6 : 1
        speed += (SettingsNameMotion.pull * (goal - open) - 2 * grip * sqrt(SettingsNameMotion.pull) * speed) * slice
        open += speed * slice
        if open < 0 {
            open = 0
            speed = 0
        } else if abs(goal - open) < 0.002 && abs(speed) < 0.05 {
            open = goal
            speed = 0
        }
        swing += (-SettingsNameMotion.wobble * punch - 2 * 0.34 * sqrt(SettingsNameMotion.wobble) * swing) * slice
        punch += swing * slice
        if abs(punch) < 0.01 && abs(swing) < 0.3 {
            punch = 0
            swing = 0
        }
        let tone: CGFloat = struck ? 1 : 0
        ink += (tone - ink) * min(1, (struck ? 30 : 9) * slice)
        if abs(tone - ink) < 0.004 {
            ink = tone
        }
        let fight: CGFloat = wanted && !struck ? (0.45 + 0.55 * tension) * min(1, max(0, open)) : 0
        strain += (fight - strain) * min(1, (fight > strain ? 8 : 24) * slice)
        if fight == 0, strain < 0.004 {
            strain = 0
        }
        clock = strain > 0 ? clock + Double(slice) : 0
        let aim: CGFloat = wanted && !struck ? tension : 0
        glow += (aim - glow) * min(1, 14 * slice)
        if abs(aim - glow) < 0.004 {
            glow = aim
        }
    }
}

struct SettingsNameCipher {
    static let all = ["ᔑ", "ʖ", "ᓵ", "↸", "ᒷ", "⎓", "⊣", "⍑", "╎", "⋮", "ꖌ", "ꖎ", "ᒲ", "リ", "ᑑ", "∷", "ᓭ", "ℸ", "⚍", "⍊", "∴", "⨅", "⟟", "⟒", "⏃", "⋏", "⍜", "⌇", "⊑", "⍀", "⟊", "☊"]
    static let symbols: [String] = {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize) as CTFont
        let found = all.filter { symbol in
            let fallback = CTFontCreateForString(font, symbol as CFString, CFRange(location: 0, length: symbol.utf16.count))
            return !(CTFontCopyPostScriptName(fallback) as String).contains("LastResort")
        }
        return found.isEmpty ? ["∴", "⋮", "∷"] : found
    }()
    static let stride: CGFloat = 3
    static let gap: CFTimeInterval = 0.035
    static let idle: CFTimeInterval = 0.12
    static let change: CFTimeInterval = 0.09
    private(set) var solved = false
    private(set) var flip: CGFloat = 1
    private(set) var gone: String?
    private var symbol = Int.random(in: 0 ..< SettingsNameCipher.symbols.count)
    private var travel: CGFloat = 0
    private var since: CFTimeInterval = 0

    func shown(_ letter: String) -> String {
        return solved ? letter : SettingsNameCipher.symbols[symbol]
    }

    mutating func step(_ passed: CFTimeInterval) {
        let passed = max(0, passed)
        since += passed
        guard flip < 1 else { return }
        flip = min(1, flip + CGFloat(passed / SettingsNameCipher.change))
        if flip >= 1 {
            gone = nil
        }
    }

    mutating func drag(_ moved: CGFloat) -> Bool {
        guard !solved else { return false }
        travel += max(0, moved)
        guard since >= SettingsNameCipher.gap, travel >= SettingsNameCipher.stride || since >= SettingsNameCipher.idle else { return false }
        gone = SettingsNameCipher.symbols[symbol]
        shuffle()
        travel = 0
        since = 0
        flip = 0
        return true
    }

    mutating func solve() -> Bool {
        guard !solved else { return false }
        gone = SettingsNameCipher.symbols[symbol]
        solved = true
        flip = 0
        return true
    }

    private mutating func shuffle() {
        let count = SettingsNameCipher.symbols.count
        guard count > 1 else { return }
        symbol = (symbol + Int.random(in: 1 ..< count)) % count
    }
}

struct SettingsNamePlace: Equatable {
    let frame: NSRect
    let text: NSAttributedString
    let scale: CGFloat
    let limit: CGFloat
}

struct SettingsNameCut: Equatable {
    static let pair = "ct"
    let index: Int
    let cut: CGFloat
    let slot: CGFloat
    let gap: CGFloat

    static func measure(_ text: NSAttributedString, adding letter: String, scale: CGFloat) -> SettingsNameCut? {
        let found = (text.string as NSString).range(of: pair)
        guard found.location != NSNotFound, !letter.isEmpty, scale > 0 else { return nil }
        let index = found.location + 1
        let added = NSAttributedString(string: letter, attributes: text.attributes(at: found.location, effectiveRange: nil))
        let joined = NSMutableAttributedString(attributedString: text)
        joined.insert(added, at: index)
        let whole = CTLineCreateWithAttributedString(text)
        let longer = CTLineCreateWithAttributedString(joined)
        let lead = CTLineCreateWithAttributedString(text.attributedSubstring(from: NSMakeRange(0, index)))
        let rest = CTLineCreateWithAttributedString(text.attributedSubstring(from: NSMakeRange(index, text.length - index)))
        let pen = CTLineGetOffsetForStringIndex(whole, index, nil)
        let ends = CTLineGetBoundsWithOptions(lead, .useGlyphPathBounds).maxX
        let starts = pen + CTLineGetBoundsWithOptions(rest, .useGlyphPathBounds).minX
        let slot = CTLineGetOffsetForStringIndex(longer, index, nil)
        let after = CTLineGetOffsetForStringIndex(longer, index + added.length, nil)
        func snap(_ value: CGFloat) -> CGFloat {
            return (value * scale).rounded() / scale
        }
        let gap = snap(after - pen)
        guard gap > 0, ends.isFinite, starts.isFinite else { return nil }
        return SettingsNameCut(index: index, cut: snap((ends + starts) / 2), slot: snap(slot), gap: gap)
    }
}

struct SettingsNameLetters: Equatable {
    let cuts: [CGFloat]
    let edges: [CGFloat]
    let spaces: [CGFloat]
    let widths: [CGFloat]
    let split: Int

    static func measure(_ text: NSAttributedString, cut: SettingsNameCut, scale: CGFloat) -> SettingsNameLetters? {
        let string = text.string as NSString
        var ranges: [NSRange] = []
        string.enumerateSubstrings(in: NSMakeRange(0, string.length), options: [.byComposedCharacterSequences, .substringNotRequired]) { _, range, _, _ in
            ranges.append(range)
        }
        guard ranges.count > 1, let split = ranges.firstIndex(where: { $0.location == cut.index }), split > 0 else { return nil }
        let whole = CTLineCreateWithAttributedString(text)
        func ink(_ range: NSRange) -> CGRect {
            return CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(text.attributedSubstring(from: range)), .useGlyphPathBounds)
        }
        var cuts: [CGFloat] = []
        var edges: [CGFloat] = []
        var spaces: [CGFloat] = []
        for range in ranges.dropFirst() {
            let index = range.location
            let lead = ink(NSMakeRange(0, index))
            let rest = ink(NSMakeRange(index, string.length - index))
            guard !lead.isNull, !rest.isNull else { return nil }
            let end = lead.maxX
            let start = CTLineGetOffsetForStringIndex(whole, index, nil) + rest.minX
            guard end.isFinite, start.isFinite else { return nil }
            cuts.append(index == cut.index ? cut.cut : ((end + start) / 2 * scale).rounded() / scale)
            edges.append(end)
            spaces.append(max(0, start - end))
        }
        let widths = ranges.map { range -> CGFloat in
            let bounds = ink(range)
            return bounds.isNull ? 0 : bounds.width
        }
        guard zip(cuts, cuts.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        return SettingsNameLetters(cuts: cuts, edges: edges, spaces: spaces, widths: widths, split: split)
    }
}

struct SettingsNameSqueeze {
    static let home: CGFloat = 160
    static let homeDamping: CGFloat = 0.45
    static let link: CGFloat = 450
    static let linkDamping: CGFloat = 0.12
    static let grip: CGFloat = 500
    static let weight: CGFloat = 0.5
    static let drag: CGFloat = 10
    static let bounce: CGFloat = 0.35
    static let gravity: CGFloat = 50
    static let gain: CGFloat = 1.6
    static let lift: ClosedRange<CGFloat> = 13 ... 15.5
    static let carry: CGFloat = 0.35
    static let drift: CGFloat = 2.5
    static let jelly: CGFloat = 1600
    static let flattest: CGFloat = 0.45
    static let stall: CFTimeInterval = 0.14
    static let fade: ClosedRange<CFTimeInterval> = 0.35 ... 0.65
    static let limit: CFTimeInterval = 3
    let masses: [CGFloat]
    let spaces: [CGFloat]
    let split: Int
    let width: CGFloat
    let start: CGFloat
    let pinch: CGFloat
    let kick: CGFloat
    let spin: CGFloat
    private(set) var offsets: [CGFloat]
    private(set) var speeds: [CGFloat]
    private(set) var glyph: CGPoint
    private(set) var form: CGFloat = 1
    private(set) var angle: CGFloat = 0
    private(set) var popped = false
    private(set) var flown: CFTimeInterval = 0
    private(set) var clock: CFTimeInterval = 0
    private var glyphSpeed = CGVector.zero
    private var formSpeed: CGFloat = 0
    private var pinned: CFTimeInterval = 0

    init(offsets: [CGFloat], masses: [CGFloat], spaces: [CGFloat], split: Int, width: CGFloat, glyph: CGFloat, pinch: CGFloat, kick: CGFloat, spin: CGFloat) {
        let count = offsets.count
        self.offsets = offsets
        self.speeds = Array(repeating: 0, count: count)
        self.masses = (0 ..< count).map { $0 < masses.count ? max(0.25, masses[$0]) : 1 }
        self.spaces = (0 ..< max(0, count - 1)).map { $0 < spaces.count ? max(0, spaces[$0]) : 0 }
        self.split = min(max(1, split), max(1, count - 1))
        self.width = max(0.1, width)
        self.start = glyph
        self.glyph = CGPoint(x: glyph, y: 0)
        self.pinch = pinch
        self.kick = kick
        self.spin = spin
    }

    var opacity: CGFloat {
        guard popped else { return 1 }
        let fade = SettingsNameSqueeze.fade
        let time = CGFloat(min(1, max(0, (flown - fade.lowerBound) / (fade.upperBound - fade.lowerBound))))
        return 1 - time * time * (3 - 2 * time)
    }

    var stretch: CGFloat {
        return 1 / max(SettingsNameSqueeze.flattest, form).squareRoot()
    }

    var room: CGFloat {
        return spaces[split - 1] + offsets[split] - offsets[split - 1]
    }

    var settled: Bool {
        if clock >= SettingsNameSqueeze.limit {
            return true
        }
        return popped && flown >= SettingsNameSqueeze.fade.upperBound && offsets.allSatisfy { abs($0) < 0.003 } && speeds.allSatisfy { abs($0) < 0.03 }
    }

    @discardableResult
    mutating func step(_ passed: CFTimeInterval) -> Bool {
        var left = min(0.05, max(0, passed))
        var burst = false
        while left > 0 {
            let slice = min(left, 0.001)
            burst = advance(CGFloat(slice)) || burst
            left -= slice
        }
        return burst
    }

    private mutating func advance(_ slice: CGFloat) -> Bool {
        let count = offsets.count
        clock += CFTimeInterval(slice)
        var forces = Array(repeating: CGFloat(0), count: count)
        let home = SettingsNameSqueeze.home
        let homeDamping = 2 * SettingsNameSqueeze.homeDamping * home.squareRoot()
        for index in 0 ..< count {
            forces[index] -= masses[index] * (home * offsets[index] + homeDamping * speeds[index])
        }
        let link = SettingsNameSqueeze.link
        for index in 0 ..< count - 1 where index != split - 1 {
            let damping = 2 * SettingsNameSqueeze.linkDamping * (link * min(masses[index], masses[index + 1])).squareRoot()
            let pull = link * (offsets[index + 1] - offsets[index]) + damping * (speeds[index + 1] - speeds[index])
            forces[index] += pull
            forces[index + 1] -= pull
        }
        var burst = false
        var shove: CGFloat = 0
        if !popped {
            let grip = SettingsNameSqueeze.grip
            let half = width / 2
            let inner = max(0, offsets[split - 1] - (glyph.x - half))
            let outer = max(0, glyph.x + half - (spaces[split - 1] + offsets[split]))
            forces[split - 1] -= grip * inner
            forces[split] += grip * outer
            shove = grip * (inner - outer)
            form = min(1, max(SettingsNameSqueeze.flattest, 1 - (inner + outer) / width))
            if inner > 0, outer > 0 {
                pinned += CFTimeInterval(slice)
            }
            if form < pinch || pinned > SettingsNameSqueeze.stall {
                let energy = grip * (inner * inner + outer * outer) / 2
                let lift = SettingsNameSqueeze.lift
                let drift = SettingsNameSqueeze.drift
                popped = true
                burst = true
                glyphSpeed = CGVector(dx: min(drift, max(-drift, glyphSpeed.dx * SettingsNameSqueeze.carry + kick)), dy: min(lift.upperBound, max(lift.lowerBound, SettingsNameSqueeze.gain * (2 * energy / SettingsNameSqueeze.weight).squareRoot())))
                formSpeed = 0
            }
        }
        for index in 0 ..< count {
            speeds[index] += forces[index] / masses[index] * slice
            offsets[index] += speeds[index] * slice
        }
        for index in 0 ..< count - 1 where popped || index != split - 1 {
            let gap = offsets[index + 1] - offsets[index] + spaces[index]
            guard gap < 0 else { continue }
            let first = masses[index]
            let second = masses[index + 1]
            let closing = speeds[index + 1] - speeds[index]
            if closing < 0 {
                let impulse = -(1 + SettingsNameSqueeze.bounce) * closing / (1 / first + 1 / second)
                speeds[index] -= impulse / first
                speeds[index + 1] += impulse / second
            }
            offsets[index] += gap * second / (first + second)
            offsets[index + 1] -= gap * first / (first + second)
        }
        if popped {
            flown += CFTimeInterval(slice)
            glyphSpeed.dy -= SettingsNameSqueeze.gravity * slice
            glyph.x += glyphSpeed.dx * slice
            glyph.y += glyphSpeed.dy * slice
            angle += spin * slice
            let jelly = SettingsNameSqueeze.jelly
            formSpeed += (-jelly * (form - 1) - 2 * 0.2 * jelly.squareRoot() * formSpeed) * slice
            form += formSpeed * slice
        } else {
            glyphSpeed.dx += (shove / SettingsNameSqueeze.weight - SettingsNameSqueeze.drag * glyphSpeed.dx) * slice
            glyph.x += glyphSpeed.dx * slice
        }
        if settled {
            offsets = Array(repeating: 0, count: count)
            speeds = Array(repeating: 0, count: count)
        }
        return burst
    }
}

final class SettingsNamePiece: View {
    private let text = TextView()

    var speaks = false {
        didSet {
            text.isAccessibilityDecorative = !speaks
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = true
        text.userInteractionEnabled = false
        text.isSelectable = false
        text.isAccessibilityDecorative = true
        addSubview(text)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    func show(_ layout: TextViewLayout, at origin: NSPoint, from: CGFloat, to: CGFloat) {
        frame = NSMakeRect(origin.x + from, origin.y, max(0, to - from), layout.layoutSize.height)
        text.update(layout, origin: NSMakePoint(-from, 0))
    }
}

struct SettingsNameFling {
    var shift: CGFloat = 0
    var size: CGFloat = 1
    var narrow: CGFloat = 1
    var tall: CGFloat = 1
    var shade: CGFloat = 0
    var center: CGFloat = 0
}

@MainActor
final class SettingsNameGag: NSObject {
    static let letter = "k"
    static let chance = 0.2
    static let slack: CGFloat = 6
    static let full: CGFloat = 184
    static let pop: CGFloat = 0.4
    static let push: CGFloat = 2.5
    static let press: CGFloat = 1
    static let tremble: CGFloat = 0.9
    static let ready: CGFloat = 0.9
    let extra = TextView()
    let ghost = TextView()
    var limit: CGFloat = .greatestFiniteMagnitude
    var held: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    var visible: (NSWindow) -> Bool = { $0.isVisible }
    var luck: () -> Double = { Double.random(in: 0 ..< 1) }
    private(set) var pieces: [SettingsNamePiece] = []
    private(set) var motion = SettingsNameMotion()
    private(set) var squeeze: SettingsNameSqueeze?
    private(set) var cut: SettingsNameCut?
    private(set) var letters: SettingsNameLetters?
    private var placed: SettingsNamePlace?
    private weak var host: NSView?
    private weak var title: TextView?
    private weak var sparks: NSView?
    private var reach: (() -> NSPoint?)?
    private var link: CADisplayLink?
    private var stamp: CFTimeInterval = 0
    private var watching = false
    private var armed = false
    private var barred = false
    private var anchor: NSPoint?
    private var seen: NSPoint?
    private var last: NSPoint?
    private var cipher = SettingsNameCipher()
    private var marks: [String: TextViewLayout] = [:]
    private var face: [NSAttributedString.Key: Any] = [:]
    private var foot: CGFloat = 0
    private var fit: CGFloat = 1
    private var ghostFoot: CGFloat = 0
    private var ghostFit: CGFloat = 1
    private var ghosted = false
    private var fling = SettingsNameFling()
    private var pending = false

    init(host: NSView, title: TextView, sparks: NSView) {
        self.host = host
        self.title = title
        self.sparks = sparks
        super.init()
        for text in [extra, ghost] {
            text.userInteractionEnabled = false
            text.isSelectable = false
            text.isAccessibilityDecorative = true
        }
    }

    var active: Bool {
        return cut != nil
    }

    func begin(_ reach: @escaping () -> NSPoint?) {
        guard SettingsMotion.enabled, let window = host?.window, visible(window) else { return }
        if cipher.solved, !motion.struck {
            cipher = SettingsNameCipher()
            seat(swapped: true)
        }
        self.reach = reach
        watching = true
        armed = true
        barred = false
        anchor = reach()
        seen = anchor
        last = anchor
        run()
    }

    func end() {
        watching = false
        reach = nil
        anchor = nil
        motion.drop()
    }

    func bang() {
        guard SettingsMotion.enabled, let window = host?.window, visible(window), squeeze == nil, !pending else { return }
        if !motion.struck, luck() >= SettingsNameGag.chance {
            guard cut != nil || build() else { return }
            armed = false
            crush()
            return
        }
        guard cut != nil || build() else { return }
        armed = false
        if cipher.solve() {
            seat(swapped: true)
        }
        motion.bang()
        apply()
        run()
        guard let layer = sparks?.layer, let host else { return }
        let ink = presentation.colors.text
        let center = host.convert(NSPoint(x: extra.frame.midX, y: extra.frame.midY), to: sparks)
        SettingsRipple.emit(in: layer, at: center, color: ink.withAlphaComponent(0.5), from: 7, to: 22, count: 1, duration: 0.45)
        SettingsRipple.burst(in: layer, at: center, color: ink.withAlphaComponent(0.8), count: 10, reach: 24)
    }

    func refresh() {
        guard cut != nil else { return }
        if build() {
            apply()
        } else {
            squeeze = nil
            motion.snap()
            clear()
        }
    }

    func stop() {
        watching = false
        reach = nil
        anchor = nil
        squeeze = nil
        pending = false
        motion.snap()
        clear()
        halt()
    }

    func advance(_ passed: CFTimeInterval) {
        guard host?.window != nil else {
            stop()
            return
        }
        cipher.step(passed)
        watch()
        if squeeze == nil, motion.wanted, cut == nil, barred || !build() {
            barred = true
            motion.snap()
        }
        if var squeeze {
            let burst = squeeze.step(passed)
            self.squeeze = squeeze.settled ? nil : squeeze
            if burst {
                puff()
            }
        }
        motion.step(passed)
        if pending, motion.open >= SettingsNameGag.ready {
            crush()
        }
        apply()
        if motion.resting, squeeze == nil {
            clear()
            if !watching {
                halt()
            }
        }
    }

    private func watch() {
        guard watching else { return }
        let spot = reach?()
        guard held() else {
            anchor = nil
            last = nil
            armed = true
            seen = spot
            motion.drop()
            return
        }
        guard armed, squeeze == nil, let spot else { return }
        guard let anchor else {
            if spot != seen {
                anchor = spot
                last = spot
            }
            return
        }
        let moved = last.map { hypot(spot.x - $0.x, spot.y - $0.y) } ?? 0
        last = spot
        let pulled = hypot(spot.x - anchor.x, spot.y - anchor.y)
        if pulled > SettingsNameGag.slack || motion.wanted {
            let tension = pulled / SettingsNameGag.full
            motion.pull(tension)
            if cipher.drag(moved), cut != nil {
                seat(swapped: true)
            }
        }
    }

    private func crush() {
        guard let cut, let letters, letters.widths.count >= 2, let title, let line = title.textLayout?.lines.first else { return }
        guard motion.open >= SettingsNameGag.ready else {
            pending = true
            motion.brace()
            apply()
            run()
            return
        }
        pending = false
        let gap = cut.gap
        let rigid = rigid(cut)
        let look = glyphLook()
        let shown = cipher.shown(SettingsNameGag.letter)
        let ink = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(NSAttributedString(string: shown, attributes: face)), .useGlyphPathBounds)
        let inkWidth = ink.isNull ? gap / 2 : ink.width
        let middle = extra.frame.midX - title.frame.minX - line.frame.minX + rigid.shift
        let edge = letters.edges[letters.split - 1]
        let dice = (0 ..< 4).map { _ in CGFloat(min(1, max(0, luck()))) }
        squeeze = SettingsNameSqueeze(
            offsets: letters.widths.indices.map { ($0 < letters.split ? rigid.head : rigid.tail) / gap },
            masses: letters.widths.map { $0 / gap },
            spaces: letters.spaces.map { $0 / gap },
            split: letters.split,
            width: inkWidth * look.width / gap,
            glyph: (middle - edge) / gap,
            pinch: 0.56 + 0.1 * dice[0],
            kick: (dice[1] * 2 - 1) * 0.8,
            spin: (dice[2] < 0.5 ? -1 : 1) * (6 + 5 * dice[3])
        )
        fling = SettingsNameFling(shift: rigid.shift, size: motion.size, narrow: 1 - 0.08 * motion.strain, tall: 1 + 0.04 * motion.strain, shade: motion.shade, center: ink.isNull ? 0 : ink.midY)
        motion.snap()
        apply()
        run()
    }

    private func puff() {
        guard let layer = sparks?.layer, let host, let squeeze, let cut else { return }
        let point = NSPoint(x: extra.frame.midX + fling.shift + (squeeze.glyph.x - squeeze.start) * cut.gap, y: extra.frame.minY + foot - fling.center * fling.size * fit * fling.tall)
        let center = host.convert(point, to: sparks)
        let ink = presentation.colors.text
        SettingsRipple.burst(in: layer, at: center, color: ink.withAlphaComponent(0.6), count: 7, reach: 14)
    }

    private func build() -> Bool {
        guard let host, let title, let whole = title.textLayout, let line = whole.lines.first, whole.lines.count == 1 else { return false }
        let text = whole.attributedString
        let scale = host.window?.backingScaleFactor ?? 2
        let place = SettingsNamePlace(frame: title.frame, text: text, scale: scale, limit: limit)
        if self.cut != nil, place == placed {
            return true
        }
        guard let cut = SettingsNameCut.measure(text, adding: SettingsNameGag.letter, scale: scale), let letters = SettingsNameLetters.measure(text, cut: cut, scale: scale) else { return false }
        let layouts = letters.widths.map { _ in TextViewLayout(text, maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment) }
        for layout in layouts {
            layout.measure(width: .greatestFiniteMagnitude)
        }
        guard layouts.allSatisfy({ $0.layoutSize == whole.layoutSize }), title.frame.maxX + cut.gap + SettingsNameGag.push * 2 <= limit else { return false }
        let origin = title.frame.origin
        let left = line.frame.minX
        let bounds = [0] + letters.cuts.map { left + $0 } + [whole.layoutSize.width]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if pieces.count != layouts.count {
            for piece in pieces {
                piece.removeFromSuperview()
            }
            pieces = layouts.map { _ in SettingsNamePiece(frame: .zero) }
            pieces.first?.speaks = true
            if self.cut != nil {
                for piece in pieces {
                    host.addSubview(piece, positioned: .below, relativeTo: ghost)
                }
            }
        }
        for (index, piece) in pieces.enumerated() {
            piece.show(layouts[index], at: origin, from: bounds[index], to: bounds[index + 1])
        }
        if self.cut == nil {
            for view in pieces + [ghost, extra] as [NSView] {
                host.addSubview(view, positioned: .above, relativeTo: title)
            }
            title.isHidden = true
        }
        if let squeeze, squeeze.offsets.count != pieces.count || squeeze.split != letters.split {
            self.squeeze = nil
        }
        self.cut = cut
        self.letters = letters
        placed = place
        face = text.attributes(at: cut.index - 1, effectiveRange: nil)
        marks = [:]
        ghosted = false
        seat(swapped: false)
        CATransaction.commit()
        return true
    }

    private func seat(swapped: Bool) {
        guard let cut, let title, let line = title.textLayout?.lines.first else { return }
        if swapped, let shown = extra.textLayout {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ghost.update(shown, origin: extra.frame.origin)
            CATransaction.commit()
            ghostFoot = foot
            ghostFit = fit
            ghosted = true
        }
        let glyph = cipher.shown(SettingsNameGag.letter)
        let layout: TextViewLayout
        if let made = marks[glyph] {
            layout = made
        } else {
            layout = TextViewLayout(NSAttributedString(string: glyph, attributes: face), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
            layout.measure(width: .greatestFiniteMagnitude)
            marks[glyph] = layout
        }
        guard let mark = layout.lines.first else { return }
        let scale = host?.window?.backingScaleFactor ?? 2
        let width = layout.layoutSize.width
        let left = line.frame.minX + cut.slot
        let place = cipher.solved ? left - mark.frame.minX : ((left + (cut.gap - width) / 2) * scale).rounded() / scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        extra.update(layout, origin: NSMakePoint(title.frame.minX + place, title.frame.minY + line.frame.minY - mark.frame.minY))
        CATransaction.commit()
        foot = mark.frame.minY
        fit = cipher.solved ? 1 : min(1, cut.gap / max(1, width))
    }

    private func clear() {
        guard cut != nil else { return }
        cut = nil
        letters = nil
        placed = nil
        squeeze = nil
        pending = false
        cipher = SettingsNameCipher()
        marks = [:]
        ghosted = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in pieces + [ghost, extra] as [NSView] {
            view.layer?.transform = CATransform3DIdentity
            view.removeFromSuperview()
        }
        title?.isHidden = false
        CATransaction.commit()
    }

    private func rigid(_ cut: SettingsNameCut) -> (head: CGFloat, tail: CGFloat, shift: CGFloat) {
        let push = SettingsNameGag.push * motion.punch
        let press = SettingsNameGag.press * motion.strain
        let head = press - push + SettingsNameGag.tremble * motion.shiver(0)
        let tail = motion.open * cut.gap + push - press + SettingsNameGag.tremble * motion.shiver(1)
        let shift = (motion.open - 1) * cut.gap / 2 + SettingsNameGag.tremble * 0.5 * motion.shiver(2)
        return (head, tail, shift)
    }

    private func glyphLook() -> (width: CGFloat, height: CGFloat, shade: CGFloat) {
        let eased = 1 - (1 - cipher.flip) * (1 - cipher.flip)
        let pop = cipher.solved ? 1 : 1 + SettingsNameGag.pop * (1 - eased)
        let fade = cipher.solved ? 1 : 0.3 + 0.7 * eased
        let size = motion.size * fit * pop
        return (size * (1 - 0.08 * motion.strain), size * (1 + 0.04 * motion.strain), motion.shade * fade)
    }

    private func apply() {
        guard let cut, let letters else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let squeeze {
            for (piece, offset) in zip(pieces, squeeze.offsets) {
                piece.layer?.transform = CATransform3DMakeTranslation(offset * cut.gap, 0, 0)
            }
            let shift = fling.shift + (squeeze.glyph.x - squeeze.start) * cut.gap
            let lift = squeeze.glyph.y * cut.gap
            let eased = 1 - (1 - cipher.flip) * (1 - cipher.flip)
            let pop = cipher.solved ? 1 : 1 + SettingsNameGag.pop * (1 - eased)
            let fade = cipher.solved ? 1 : 0.3 + 0.7 * eased
            let size = fling.size * fit * pop
            shape(extra, foot: foot, width: size * fling.narrow * squeeze.form, height: size * fling.tall * squeeze.stretch, shift: shift, lift: lift, angle: squeeze.angle, center: fling.center, opacity: fling.shade * fade * squeeze.opacity)
            let leaving = ghosted && cipher.gone != nil
            let fading = fling.size * ghostFit * (1 - 0.45 * eased)
            shape(ghost, foot: ghostFoot, width: fading * fling.narrow * squeeze.form, height: fading * fling.tall * squeeze.stretch, shift: shift, lift: lift, angle: squeeze.angle, center: fling.center, opacity: leaving ? fling.shade * (1 - eased) * squeeze.opacity : 0)
            return
        }
        let rigid = rigid(cut)
        let head = CATransform3DMakeTranslation(rigid.head, 0, 0)
        let tail = CATransform3DMakeTranslation(rigid.tail, 0, 0)
        for (index, piece) in pieces.enumerated() {
            piece.layer?.transform = index < letters.split ? head : tail
        }
        let look = glyphLook()
        let eased = 1 - (1 - cipher.flip) * (1 - cipher.flip)
        shape(extra, foot: foot, width: look.width, height: look.height, shift: rigid.shift, opacity: look.shade)
        let leaving = ghosted && cipher.gone != nil
        let fading = motion.size * ghostFit * (1 - 0.45 * eased)
        shape(ghost, foot: ghostFoot, width: fading * (1 - 0.08 * motion.strain), height: fading * (1 + 0.04 * motion.strain), shift: rigid.shift, opacity: leaving ? motion.shade * (1 - eased) : 0)
    }

    private func shape(_ view: NSView, foot: CGFloat, width: CGFloat, height: CGFloat, shift: CGFloat, lift: CGFloat = 0, angle: CGFloat = 0, center: CGFloat = 0, opacity: CGFloat) {
        guard let layer = view.layer else { return }
        let middle = CGPoint(x: (0.5 - layer.anchorPoint.x) * view.frame.width, y: foot - layer.anchorPoint.y * view.frame.height)
        let width = max(0.01, width)
        let height = max(0.01, height)
        var shape = CATransform3DMakeTranslation(-middle.x, -middle.y, 0)
        shape = CATransform3DConcat(shape, CATransform3DMakeScale(width, height, 1))
        shape = CATransform3DConcat(shape, CATransform3DMakeTranslation(middle.x, middle.y, 0))
        if angle != 0 {
            let pivot = CGPoint(x: middle.x, y: middle.y - center * height)
            shape = CATransform3DConcat(shape, CATransform3DMakeTranslation(-pivot.x, -pivot.y, 0))
            shape = CATransform3DConcat(shape, CATransform3DMakeRotation(angle, 0, 0, 1))
            shape = CATransform3DConcat(shape, CATransform3DMakeTranslation(pivot.x, pivot.y, 0))
        }
        shape = CATransform3DConcat(shape, CATransform3DMakeTranslation(shift, -lift, 0))
        layer.transform = shape
        layer.opacity = Float(min(1, max(0, opacity)))
    }

    private func run() {
        guard link == nil, let host else { return }
        let made = host.displayLink(target: self, selector: #selector(tick(_:)))
        made.add(to: .main, forMode: .common)
        link = made
        stamp = 0
    }

    private func halt() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let passed = stamp == 0 ? link.targetTimestamp - link.timestamp : link.targetTimestamp - stamp
        stamp = link.targetTimestamp
        advance(passed)
    }
}
