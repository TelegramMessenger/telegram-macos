import AppKit
import XCTest
import TGUIKit
@testable import AgentHarnessApp

@MainActor
final class SettingsNameGagTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
    }

    private func run(_ motion: inout SettingsNameMotion, for seconds: Double, each: ((SettingsNameMotion) -> Void)? = nil) {
        for _ in 0 ..< Int((seconds * 120).rounded()) {
            motion.step(1.0 / 120)
            each?(motion)
        }
    }

    func testAPullOpensRoomForTheLetterAndShowsItGray() {
        var motion = SettingsNameMotion()
        XCTAssertTrue(motion.resting)
        motion.pull()
        XCTAssertFalse(motion.resting)
        var highest: CGFloat = 0
        run(&motion, for: 1) { highest = max(highest, $0.open) }
        XCTAssertEqual(motion.open, 1)
        XCTAssertGreaterThan(highest, 1.02)
        XCTAssertLessThan(highest, 1.2)
        XCTAssertEqual(motion.shade, SettingsNameMotion.gray, accuracy: 0.001)
        XCTAssertEqual(motion.size, 1, accuracy: 0.001)
        XCTAssertFalse(motion.resting)
    }

    func testTheNeighboursPressBackAndShakeHarderTheFurtherTheBrainIsPulled() {
        var motion = SettingsNameMotion()
        motion.pull()
        run(&motion, for: 1)
        let light = motion.strain
        XCTAssertEqual(light, 0.45, accuracy: 0.01)
        motion.pull(1)
        var lanes: [[CGFloat]] = [[], [], []]
        run(&motion, for: 1) { now in
            for lane in 0 ..< 3 {
                lanes[lane].append(now.shiver(lane))
            }
        }
        XCTAssertEqual(motion.strain, 1, accuracy: 0.01)
        for lane in lanes {
            XCTAssertLessThanOrEqual(lane.map { abs($0) }.max() ?? 2, 1.0001)
            XCTAssertGreaterThan(lane.max() ?? 0, 0.5)
            XCTAssertLessThan(lane.min() ?? 0, -0.5)
            XCTAssertGreaterThan(zip(lane, lane.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count, 20)
        }
        XCTAssertGreaterThan(zip(lanes[0], lanes[1]).map { abs($0 - $1) }.max() ?? 0, 0.5)
        motion.pull(4)
        XCTAssertEqual(motion.tension, 1)
        motion.bang()
        run(&motion, for: 0.3)
        XCTAssertEqual(motion.strain, 0)
        XCTAssertEqual(motion.shiver(0), 0)
    }

    func testTheShakingEndsWithTheLetter() {
        var motion = SettingsNameMotion()
        motion.pull(1)
        run(&motion, for: 0.6)
        XCTAssertGreaterThan(motion.strain, 0.8)
        motion.drop()
        run(&motion, for: 1)
        XCTAssertEqual(motion.strain, 0)
        XCTAssertTrue(motion.resting)
    }

    func testLettingGoBeforeTheBangClosesTheNameWithoutCrossingTheLetters() {
        var motion = SettingsNameMotion()
        motion.pull()
        run(&motion, for: 0.2)
        motion.drop()
        var lowest: CGFloat = 1
        run(&motion, for: 0.8) { lowest = min(lowest, $0.open) }
        XCTAssertEqual(lowest, 0)
        XCTAssertTrue(motion.resting)
        XCTAssertEqual(motion.shade, 0)
    }

    func testTheBangInksTheLetterPunchesItAndThenTakesItAway() {
        var motion = SettingsNameMotion()
        motion.pull()
        run(&motion, for: 0.6)
        motion.bang()
        motion.drop()
        var largest: CGFloat = 0
        var darkest: CGFloat = 0
        run(&motion, for: 0.3) {
            largest = max(largest, $0.size)
            darkest = max(darkest, $0.shade)
        }
        XCTAssertGreaterThan(largest, 1.25)
        XCTAssertLessThan(largest, 1.6)
        XCTAssertGreaterThan(darkest, 0.97)
        XCTAssertTrue(motion.struck)
        XCTAssertEqual(motion.open, 1, accuracy: 0.01)
        run(&motion, for: SettingsNameMotion.stay - 0.3 + 0.05)
        XCTAssertFalse(motion.struck)
        XCTAssertFalse(motion.wanted)
        run(&motion, for: 1)
        XCTAssertTrue(motion.resting)
    }

    func testAPullRightAfterTheBangDoesNotKeepTheLetter() {
        var motion = SettingsNameMotion()
        motion.pull()
        run(&motion, for: 0.5)
        motion.bang()
        run(&motion, for: 0.2)
        motion.pull()
        run(&motion, for: 2)
        XCTAssertTrue(motion.resting)
    }

    func testABangWithoutAPullStillShowsTheLetter() {
        var motion = SettingsNameMotion()
        motion.bang()
        run(&motion, for: 0.4)
        XCTAssertGreaterThan(motion.open, 0.9)
        XCTAssertGreaterThan(motion.shade, 0.9)
        run(&motion, for: 2)
        XCTAssertTrue(motion.resting)
    }

    func testALongPauseBetweenFramesMovesNoFurtherThanAShortOne() {
        var motion = SettingsNameMotion()
        motion.pull()
        motion.step(30)
        XCTAssertLessThan(motion.open, 0.5)
        XCTAssertGreaterThan(motion.open, 0)
    }

    func testTheSlotSwapsSymbolsQuicklyWhileDraggedAndShowsTheLetterOnlyAtTheBang() {
        XCTAssertGreaterThan(SettingsNameCipher.symbols.count, 3)
        XCTAssertFalse(SettingsNameCipher.symbols.contains("k"))
        var cipher = SettingsNameCipher()
        var shown = cipher.shown("k")
        XCTAssertTrue(SettingsNameCipher.symbols.contains(shown))
        XCTAssertNil(cipher.gone)
        XCTAssertEqual(cipher.flip, 1)
        cipher.step(SettingsNameCipher.gap)
        XCTAssertFalse(cipher.drag(SettingsNameCipher.stride * 0.6))
        XCTAssertEqual(cipher.shown("k"), shown)
        XCTAssertTrue(cipher.drag(SettingsNameCipher.stride * 0.6))
        XCTAssertNotEqual(cipher.shown("k"), shown)
        XCTAssertEqual(cipher.gone, shown)
        XCTAssertEqual(cipher.flip, 0)
        shown = cipher.shown("k")
        cipher.step(SettingsNameCipher.gap / 2)
        XCTAssertEqual(cipher.flip, CGFloat(SettingsNameCipher.gap / 2 / SettingsNameCipher.change), accuracy: 0.001)
        XCTAssertFalse(cipher.drag(100))
        XCTAssertEqual(cipher.shown("k"), shown)
        cipher.step(SettingsNameCipher.gap)
        XCTAssertTrue(cipher.drag(0))
        shown = cipher.shown("k")
        cipher.step(SettingsNameCipher.change)
        XCTAssertEqual(cipher.flip, 1)
        XCTAssertNil(cipher.gone)
        cipher.step(SettingsNameCipher.idle - SettingsNameCipher.change + 0.001)
        XCTAssertTrue(cipher.drag(0))
        XCTAssertNotEqual(cipher.shown("k"), shown)
        for _ in 0 ..< 200 {
            shown = cipher.shown("k")
            cipher.step(SettingsNameCipher.gap)
            XCTAssertTrue(cipher.drag(SettingsNameCipher.stride))
            XCTAssertNotEqual(cipher.shown("k"), shown)
            XCTAssertTrue(SettingsNameCipher.symbols.contains(cipher.shown("k")))
        }
        XCTAssertFalse(cipher.solved)
        let last = cipher.shown("k")
        XCTAssertTrue(cipher.solve())
        XCTAssertEqual(cipher.shown("k"), "k")
        XCTAssertEqual(cipher.gone, last)
        XCTAssertEqual(cipher.flip, 0)
        XCTAssertFalse(cipher.solve())
        cipher.step(1)
        XCTAssertFalse(cipher.drag(100))
        XCTAssertEqual(cipher.shown("k"), "k")
        XCTAssertNil(cipher.gone)
    }

    func testTheSignDarkensFromGrayToTheTextColourAsThePullGrows() {
        var motion = SettingsNameMotion()
        var previous: CGFloat = 0
        for step in 0 ... 10 {
            let tension = CGFloat(step) / 10
            motion.pull(tension)
            run(&motion, for: 0.5)
            XCTAssertEqual(motion.shade, SettingsNameMotion.gray + (1 - SettingsNameMotion.gray) * tension, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(motion.shade, previous - 0.0001)
            previous = motion.shade
        }
        XCTAssertEqual(motion.shade, 1, accuracy: 0.001)
        motion.pull(0.2)
        run(&motion, for: 0.5)
        XCTAssertEqual(motion.shade, SettingsNameMotion.gray + (1 - SettingsNameMotion.gray) * 0.2, accuracy: 0.01)
        motion.drop()
        run(&motion, for: 1)
        XCTAssertEqual(motion.glow, 0)
        XCTAssertTrue(motion.resting)
    }

    func testEverySymbolFitsTheRoomMadeForTheLetter() throws {
        let cut = try XCTUnwrap(SettingsNameCut.measure(name(), adding: "k", scale: 2))
        for symbol in SettingsNameCipher.symbols {
            let layout = TextViewLayout(name(symbol), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            XCTAssertEqual(layout.lines.count, 1, symbol)
            XCTAssertGreaterThan(layout.layoutSize.width, 2, symbol)
            XCTAssertLessThan(layout.layoutSize.width, cut.gap * 3, symbol)
        }
    }

    private func name(_ string: String = "Dictator") -> NSAttributedString {
        return .initialize(string: string, color: .black, font: .bold(24))
    }

    func testTheNameIsCutBetweenTheTwoLettersOnAWholePixel() throws {
        let text = name()
        for scale in [CGFloat(1), 2] {
            let cut = try XCTUnwrap(SettingsNameCut.measure(text, adding: "k", scale: scale))
            XCTAssertEqual(cut.index, 3)
            let line = CTLineCreateWithAttributedString(text)
            let before = CTLineGetOffsetForStringIndex(line, 2, nil)
            let pen = CTLineGetOffsetForStringIndex(line, 3, nil)
            let after = CTLineGetOffsetForStringIndex(line, 4, nil)
            XCTAssertGreaterThan(cut.cut, before + (pen - before) * 0.7)
            XCTAssertLessThan(cut.cut, pen + (after - pen) * 0.3)
            for value in [cut.cut, cut.slot, cut.gap] {
                XCTAssertEqual((value * scale).rounded(), value * scale, accuracy: 0.0001)
            }
            let letter = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(name("k")), nil, nil, nil)
            XCTAssertEqual(cut.gap, CGFloat(letter), accuracy: 2)
            XCTAssertEqual(cut.slot, pen, accuracy: 1.5)
        }
    }

    func testANameWithoutThePairGetsNoLetter() {
        XCTAssertNil(SettingsNameCut.measure(name("Teleharness"), adding: "k", scale: 2))
        XCTAssertNil(SettingsNameCut.measure(name(), adding: "", scale: 2))
        XCTAssertNil(SettingsNameCut.measure(name(), adding: "k", scale: 0))
    }

    private struct Stage {
        let window: NSWindow
        let host: View
        let title: TextView
        let gag: SettingsNameGag
    }

    private func stage() throws -> Stage {
        try XCTSkipUnless(SettingsMotion.enabled, "Reduce Motion is on")
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 120), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = View(frame: NSMakeRect(0, 0, 400, 120))
        let sparks = View(frame: host.bounds)
        let title = TextView()
        let layout = TextViewLayout(name(), maximumNumberOfLines: 1)
        layout.measure(width: 300)
        title.update(layout, origin: NSMakePoint(40, 30))
        host.addSubview(title)
        host.addSubview(sparks)
        window.contentView = host
        let gag = SettingsNameGag(host: host, title: title, sparks: sparks)
        gag.visible = { _ in true }
        return Stage(window: window, host: host, title: title, gag: gag)
    }

    private func speaking(in view: NSView) -> [String] {
        var result: [String] = []
        for child in view.subviews {
            if let text = child as? TextView, text.isAccessibilityElement() {
                result.append(text.accessibilityValue() as? String ?? "")
            }
            result += speaking(in: child)
        }
        return result
    }

    private func run(_ gag: SettingsNameGag, for seconds: Double) {
        for _ in 0 ..< Int((seconds * 120).rounded()) {
            gag.advance(1.0 / 120)
        }
    }

    func testAClickOnTheBrainLeavesTheNameAlone() throws {
        let stage = try stage()
        defer { stage.gag.stop() }
        var pressed = true
        stage.gag.held = { pressed }
        stage.gag.begin { NSPoint(x: 60, y: 60) }
        run(stage.gag, for: 0.3)
        XCTAssertFalse(stage.gag.active)
        XCTAssertFalse(stage.title.isHidden)
        pressed = false
        run(stage.gag, for: 0.1)
        stage.gag.end()
        XCTAssertFalse(stage.gag.active)
    }

    func testADragPutsTheLetterInAndABangTakesItOutAgain() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        var pressed = true
        var spot = NSPoint(x: 60, y: 60)
        gag.luck = { 0 }
        gag.held = { pressed }
        gag.begin { spot }
        spot.x += 4
        run(gag, for: 0.1)
        XCTAssertFalse(gag.active)
        spot.x += 40
        run(gag, for: 1)
        let cut = try XCTUnwrap(gag.cut)
        let split = try XCTUnwrap(gag.letters?.split)
        XCTAssertEqual(gag.pieces.count, 8)
        XCTAssertTrue(stage.title.isHidden)
        XCTAssertEqual(speaking(in: stage.host), ["Dictator"])
        XCTAssertTrue(gag.pieces.allSatisfy { $0.superview === stage.host })
        XCTAssertEqual(gag.pieces.first?.frame.minX, stage.title.frame.minX)
        for (piece, next) in zip(gag.pieces, gag.pieces.dropFirst()) {
            XCTAssertEqual(piece.frame.maxX, next.frame.minX)
        }
        XCTAssertEqual(gag.pieces[split].frame.minX, stage.title.frame.minX + (stage.title.textLayout?.lines.first?.frame.minX ?? 0) + cut.cut)
        XCTAssertEqual(gag.pieces.last?.frame.maxX, stage.title.frame.maxX)
        XCTAssertEqual(gag.motion.shade, SettingsNameMotion.gray + (1 - SettingsNameMotion.gray) * 44 / SettingsNameGag.full, accuracy: 0.01)
        let opacity = CGFloat(gag.extra.layer?.opacity ?? 0)
        XCTAssertLessThanOrEqual(opacity, gag.motion.shade + 0.001)
        XCTAssertGreaterThanOrEqual(opacity, gag.motion.shade * 0.3 - 0.001)
        var heads: [CGFloat] = []
        var tails: [CGFloat] = []
        for _ in 0 ..< 60 {
            gag.advance(1.0 / 120)
            heads.append(gag.pieces[0].layer?.transform.m41 ?? -9)
            tails.append(gag.pieces[split].layer?.transform.m41 ?? -9)
            for (index, piece) in gag.pieces.enumerated() {
                XCTAssertEqual(piece.layer?.transform.m41, (index < split ? heads : tails).last)
            }
        }
        let reach = SettingsNameGag.press + SettingsNameGag.tremble
        XCTAssertGreaterThanOrEqual(heads.min() ?? -1, 0)
        XCTAssertLessThanOrEqual(heads.max() ?? 9, reach)
        XCTAssertGreaterThan((heads.max() ?? 0) - (heads.min() ?? 0), 0.3)
        XCTAssertLessThanOrEqual(tails.max() ?? 99, cut.gap)
        XCTAssertGreaterThanOrEqual(tails.min() ?? 0, cut.gap - reach)
        XCTAssertGreaterThan((tails.max() ?? 0) - (tails.min() ?? 0), 0.3)
        func glyph() -> String {
            return gag.extra.textLayout?.attributedString.string ?? ""
        }
        XCTAssertTrue(SettingsNameCipher.symbols.contains(glyph()))
        XCTAssertEqual(gag.extra.frame.midX, stage.title.frame.minX + cut.slot + cut.gap / 2, accuracy: 0.51)
        var before = glyph()
        var changes = 0
        var faintest: Float = 1
        var ghostShown = false
        for _ in 0 ..< 60 {
            spot.y += 2
            gag.advance(1.0 / 120)
            XCTAssertTrue(SettingsNameCipher.symbols.contains(glyph()))
            guard glyph() != before else { continue }
            changes += 1
            before = glyph()
            faintest = min(faintest, gag.extra.layer?.opacity ?? 1)
            ghostShown = ghostShown || (gag.ghost.layer?.opacity ?? 0) > 0
        }
        XCTAssertGreaterThanOrEqual(changes, 10)
        XCTAssertLessThan(faintest, Float(gag.motion.shade) * 0.5)
        XCTAssertTrue(ghostShown)
        before = glyph()
        var idleChange = false
        for _ in 0 ..< Int(((SettingsNameCipher.idle + 0.03) * 120).rounded()) {
            gag.advance(1.0 / 120)
            idleChange = idleChange || glyph() != before
        }
        XCTAssertTrue(idleChange)
        spot.x = 60 + SettingsNameGag.full * 2
        run(gag, for: 0.6)
        XCTAssertTrue(SettingsNameCipher.symbols.contains(glyph()))
        XCTAssertEqual(gag.motion.glow, 1, accuracy: 0.01)
        let leaving = glyph()
        gag.bang()
        XCTAssertEqual(glyph(), SettingsNameGag.letter)
        XCTAssertEqual(gag.ghost.textLayout?.attributedString.string, leaving)
        XCTAssertGreaterThan(gag.ghost.layer?.opacity ?? 0, 0.5)
        XCTAssertEqual(gag.extra.frame.minX, stage.title.frame.minX + cut.slot, accuracy: 0.0001)
        XCTAssertEqual(gag.extra.frame.minY, stage.title.frame.minY, accuracy: 0.0001)
        run(gag, for: 0.15)
        XCTAssertGreaterThan(gag.extra.layer?.opacity ?? 0, 0.95)
        XCTAssertEqual(gag.ghost.layer?.opacity ?? 1, 0)
        run(gag, for: 0.55)
        XCTAssertTrue(gag.motion.struck)
        XCTAssertEqual(gag.pieces[split].layer?.transform.m41 ?? 0, cut.gap, accuracy: 0.0001)
        XCTAssertEqual(gag.pieces[0].layer?.transform.m41 ?? 1, 0, accuracy: 0.0001)
        spot.x += 60
        run(gag, for: SettingsNameMotion.stay + 1)
        XCTAssertFalse(gag.active)
        XCTAssertFalse(stage.title.isHidden)
        XCTAssertTrue(gag.pieces.allSatisfy { $0.superview == nil })
        XCTAssertNil(gag.extra.superview)
        XCTAssertNil(gag.ghost.superview)
        XCTAssertEqual(speaking(in: stage.host), ["Dictator"])
        spot.x += 60
        run(gag, for: 0.3)
        XCTAssertFalse(gag.active)
        pressed = false
        run(gag, for: 0.05)
        pressed = true
        spot.x += 1
        run(gag, for: 0.05)
        spot.x += 30
        run(gag, for: 0.3)
        XCTAssertTrue(gag.active)
        pressed = false
        run(gag, for: 1)
        XCTAssertFalse(gag.active)
    }

    private func picture(_ view: NSView) throws -> (pixels: [UInt8], width: Int, height: Int, scale: CGFloat) {
        view.layoutSubtreeIfNeeded()
        view.display()
        CATransaction.flush()
        let scale = view.window?.backingScaleFactor ?? 2
        let width = Int(view.bounds.width * scale)
        let height = Int(view.bounds.height * scale)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { raw in
            let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: scale, y: scale)
            view.layer?.render(in: context)
        }
        return (pixels, width, height, scale)
    }

    private func column(_ picture: (pixels: [UInt8], width: Int, height: Int, scale: CGFloat), _ x: Int) -> [UInt8] {
        var result: [UInt8] = []
        for y in 0 ..< picture.height {
            let start = (y * picture.width + x) * 4
            result.append(contentsOf: picture.pixels[start ..< start + 4])
        }
        return result
    }

    func testThePiecesCoverTheNamePixelForPixelAndTheTailMovesWhole() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        let plain = try picture(stage.host)
        XCTAssertTrue(plain.pixels.contains { $0 != 0 })
        var spot = NSPoint(x: 60, y: 60)
        gag.luck = { 0 }
        gag.held = { true }
        gag.begin { spot }
        spot.x += 40
        gag.advance(0)
        let cut = try XCTUnwrap(gag.cut)
        XCTAssertEqual(gag.motion.open, 0)
        let split = try picture(stage.host)
        XCTAssertEqual(split.pixels, plain.pixels)
        run(gag, for: 0.5)
        gag.bang()
        var waited = 0
        while gag.motion.punch != 0 || gag.motion.strain != 0 || gag.motion.ink != 1 || (gag.ghost.layer?.opacity ?? 0) != 0 {
            gag.advance(1.0 / 120)
            waited += 1
            XCTAssertLessThan(waited, 90)
            guard waited < 90 else { break }
        }
        XCTAssertTrue(gag.motion.struck)
        XCTAssertEqual(gag.motion.open, 1)
        let open = try picture(stage.host)
        let scale = plain.scale
        let left = Int((stage.title.frame.minX * scale).rounded())
        let right = Int((stage.title.frame.maxX * scale).rounded())
        let seam = Int(((stage.title.frame.minX + cut.cut) * scale).rounded())
        let shift = Int((cut.gap * scale).rounded())
        XCTAssertGreaterThan(shift, 0)
        for x in left ..< seam {
            XCTAssertEqual(column(open, x), column(plain, x), "head column \(x)")
        }
        var inked = 0
        for x in seam ..< right {
            let was = column(plain, x)
            XCTAssertEqual(column(open, x + shift), was, "tail column \(x)")
            inked += was.contains { $0 != 0 } ? 1 : 0
        }
        XCTAssertGreaterThan(inked, 20)
        var letter = 0
        for x in seam ..< seam + shift where column(open, x).contains(where: { $0 != 0 }) {
            letter += 1
        }
        XCTAssertGreaterThan(letter, shift / 3)
    }

    func testARefreshWhileTheSignsChangeKeepsTheOutgoingSignFading() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        var spot = NSPoint(x: 60, y: 60)
        gag.held = { true }
        gag.begin { spot }
        spot.x += 40
        run(gag, for: 0.5)
        var swapped = false
        for _ in 0 ..< 30 where !swapped {
            spot.y += 4
            gag.advance(1.0 / 120)
            swapped = (gag.ghost.layer?.opacity ?? 0) > 0
        }
        XCTAssertTrue(swapped)
        let fading = gag.ghost.layer?.opacity ?? 0
        let relaid = TextViewLayout(name(), maximumNumberOfLines: 1)
        relaid.measure(width: 300)
        stage.title.update(relaid)
        gag.refresh()
        XCTAssertEqual(gag.ghost.layer?.opacity ?? 0, fading, accuracy: 0.0001)
        gag.advance(1.0 / 240)
        XCTAssertGreaterThan(gag.ghost.layer?.opacity ?? 0, 0)
        stage.title.setFrameOrigin(NSMakePoint(44, 30))
        gag.refresh()
        XCTAssertEqual(gag.pieces.first?.frame.minX, 44)
        XCTAssertEqual(gag.ghost.layer?.opacity ?? 1, 0)
    }

    func testABangForAWindowThatIsNoLongerShownLeavesTheNameAlone() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        gag.visible = { _ in false }
        gag.bang()
        XCTAssertFalse(gag.active)
        XCTAssertFalse(stage.title.isHidden)
        var spot = NSPoint(x: 60, y: 60)
        gag.held = { true }
        gag.begin { spot }
        spot.x += 60
        run(gag, for: 0.3)
        XCTAssertFalse(gag.active)
    }

    func testANewPullWhileTheNameClosesAfterTheBangShowsSignsNotTheLetter() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        var pressed = true
        var spot = NSPoint(x: 60, y: 60)
        gag.luck = { 0 }
        gag.held = { pressed }
        gag.begin { spot }
        spot.x += 60
        run(gag, for: 0.4)
        gag.bang()
        pressed = false
        gag.end()
        run(gag, for: SettingsNameMotion.stay + 0.05)
        XCTAssertTrue(gag.active)
        XCTAssertFalse(gag.motion.struck)
        XCTAssertEqual(gag.extra.textLayout?.attributedString.string, SettingsNameGag.letter)
        pressed = true
        gag.begin { spot }
        XCTAssertTrue(SettingsNameCipher.symbols.contains(gag.extra.textLayout?.attributedString.string ?? ""))
        spot.x += 30
        run(gag, for: 0.3)
        XCTAssertTrue(gag.active)
        XCTAssertTrue(SettingsNameCipher.symbols.contains(gag.extra.textLayout?.attributedString.string ?? ""))
    }

    func testLeavingTheWindowPutsTheNameBackAtOnce() throws {
        let stage = try stage()
        let gag = stage.gag
        var spot = NSPoint(x: 60, y: 60)
        gag.held = { true }
        gag.begin { spot }
        spot.y += 50
        run(gag, for: 0.2)
        XCTAssertTrue(gag.active)
        gag.stop()
        XCTAssertFalse(gag.active)
        XCTAssertFalse(stage.title.isHidden)
        XCTAssertTrue(gag.motion.resting)
    }

    func testANameWithNoRoomToGrowStaysAsItIs() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        gag.limit = stage.title.frame.maxX + 4
        gag.luck = { 0 }
        var spot = NSPoint(x: 60, y: 60)
        gag.held = { true }
        gag.begin { spot }
        spot.x += 50
        run(gag, for: 0.3)
        XCTAssertFalse(gag.active)
        XCTAssertFalse(stage.title.isHidden)
        gag.bang()
        XCTAssertFalse(gag.active)
    }

    func testTheNameIsCutBetweenEveryPairOfLettersOnAWholePixel() throws {
        let text = name()
        for scale in [CGFloat(1), 2] {
            let cut = try XCTUnwrap(SettingsNameCut.measure(text, adding: "k", scale: scale))
            let letters = try XCTUnwrap(SettingsNameLetters.measure(text, cut: cut, scale: scale))
            XCTAssertEqual(letters.split, 3)
            XCTAssertEqual(letters.widths.count, 8)
            XCTAssertEqual(letters.cuts.count, 7)
            XCTAssertEqual(letters.cuts[letters.split - 1], cut.cut)
            XCTAssertTrue(zip(letters.cuts, letters.cuts.dropFirst()).allSatisfy { $0 < $1 })
            for (index, value) in letters.cuts.enumerated() {
                XCTAssertEqual((value * scale).rounded(), value * scale, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(value, letters.edges[index] - 1 / scale)
                XCTAssertLessThanOrEqual(value, letters.edges[index] + letters.spaces[index] + 1 / scale)
                XCTAssertGreaterThanOrEqual(letters.spaces[index], 0)
                XCTAssertLessThan(letters.spaces[index], cut.gap / 2)
            }
            XCTAssertTrue(letters.widths.allSatisfy { $0 > 1 && $0 < cut.gap * 2 })
        }
        XCTAssertNil(SettingsNameLetters.measure(name("Dictator"), cut: SettingsNameCut(index: 0, cut: 0, slot: 0, gap: 10), scale: 2))
    }

    private func squeeze(width: CGFloat = 0.8, pinch: CGFloat = 0.6, kick: CGFloat = 0, spin: CGFloat = 8) throws -> SettingsNameSqueeze {
        let text = name()
        let cut = try XCTUnwrap(SettingsNameCut.measure(text, adding: "k", scale: 2))
        let letters = try XCTUnwrap(SettingsNameLetters.measure(text, cut: cut, scale: 2))
        let gap = cut.gap
        let glyph = (cut.slot + gap / 2 - letters.edges[letters.split - 1]) / gap
        return SettingsNameSqueeze(offsets: letters.widths.indices.map { $0 < letters.split ? 0 : 1 }, masses: letters.widths.map { $0 / gap }, spaces: letters.spaces.map { $0 / gap }, split: letters.split, width: width, glyph: glyph, pinch: pinch, kick: kick, spin: spin)
    }

    private func run(_ squeeze: inout SettingsNameSqueeze, for seconds: Double, each: ((SettingsNameSqueeze, Double) -> Void)? = nil) {
        for frame in 0 ..< Int((seconds * 120).rounded()) {
            squeeze.step(1.0 / 120)
            each?(squeeze, Double(frame + 1) / 120)
        }
    }

    func testTheLettersSqueezeTheSignUntilItPopsOutAndFliesUp() throws {
        var squeeze = try squeeze()
        XCTAssertEqual(squeeze.opacity, 1)
        var popped: Double?
        var flattest: CGFloat = 1
        var highest: CGFloat = 0
        var lowest: CGFloat = 0
        var turned: CGFloat = 0
        var bursts = 0
        var drift: CGFloat?
        for frame in 1 ... 240 {
            if squeeze.step(1.0 / 120) {
                bursts += 1
            }
            if !squeeze.popped {
                flattest = min(flattest, squeeze.form)
                XCTAssertEqual(squeeze.glyph.y, 0)
                XCTAssertEqual(squeeze.opacity, 1)
                XCTAssertGreaterThan(squeeze.room, 0)
            } else if popped == nil {
                popped = Double(frame) / 120
            }
            highest = max(highest, squeeze.glyph.y)
            lowest = min(lowest, squeeze.glyph.y)
            if drift == nil, squeeze.flown >= SettingsNameSqueeze.fade.upperBound {
                drift = abs(squeeze.glyph.x - squeeze.start)
            }
            turned = max(turned, abs(squeeze.angle))
        }
        let when = try XCTUnwrap(popped)
        XCTAssertEqual(bursts, 1)
        XCTAssertGreaterThan(when, 0.08)
        XCTAssertLessThan(when, 0.35)
        XCTAssertLessThan(flattest, 0.75)
        XCTAssertGreaterThan(squeeze.stretch, 0)
        XCTAssertGreaterThan(highest, 1)
        XCTAssertLessThan(highest, 2.5)
        XCTAssertLessThan(lowest, -1)
        XCTAssertGreaterThan(turned, 2)
        XCTAssertLessThan(try XCTUnwrap(drift), 1.5)
        XCTAssertGreaterThanOrEqual(squeeze.flown, SettingsNameSqueeze.fade.upperBound)
        XCTAssertEqual(squeeze.opacity, 0)
    }

    func testTheSignStretchesTallWhileSqueezedAndWobblesBackAfterItPops() throws {
        var squeeze = try squeeze()
        var tallest: CGFloat = 1
        var widest: CGFloat = 0
        run(&squeeze, for: 1) { now, _ in
            if !now.popped {
                tallest = max(tallest, now.stretch)
                XCTAssertEqual(now.stretch, 1 / max(SettingsNameSqueeze.flattest, now.form).squareRoot(), accuracy: 0.0001)
            } else {
                widest = max(widest, now.form)
            }
        }
        XCTAssertGreaterThan(tallest, 1.12)
        XCTAssertLessThan(tallest, 1 / SettingsNameSqueeze.flattest.squareRoot() + 0.001)
        XCTAssertGreaterThan(widest, 1.03)
        XCTAssertEqual(squeeze.form, 1, accuracy: 0.01)
    }

    func testTheLettersNeverRunIntoEachOther() throws {
        var squeeze = try squeeze()
        run(&squeeze, for: 1.5) { now, _ in
            for index in 0 ..< now.offsets.count - 1 where now.popped || index != now.split - 1 {
                XCTAssertGreaterThanOrEqual(now.offsets[index + 1] - now.offsets[index] + now.spaces[index], -0.0001, "letters \(index) and \(index + 1)")
            }
            XCTAssertTrue(now.offsets.allSatisfy { $0.isFinite && abs($0) < 1.5 })
        }
    }

    func testWhileTheNameClosesTheTailBunchesUpBehindTheLetterThatHitsTheSign() throws {
        var squeeze = try squeeze()
        var bunched: CGFloat = 0
        run(&squeeze, for: 0.4) { now, _ in
            guard !now.popped else { return }
            bunched = max(bunched, now.offsets[now.split] - (now.offsets.last ?? 0))
        }
        XCTAssertGreaterThan(bunched, 0.08)
    }

    func testTheClackRunsThroughTheNameAndEveryLetterComesHome() throws {
        var squeeze = try squeeze()
        let split = squeeze.split
        var reached: [Int: Double] = [:]
        var tailLowest: CGFloat = 0
        var settled: Double?
        run(&squeeze, for: 2) { now, time in
            for index in 0 ..< split where reached[index] == nil && now.offsets[index] < -0.02 {
                reached[index] = time
            }
            if now.popped {
                tailLowest = min(tailLowest, now.offsets[split ..< now.offsets.count].min() ?? 0)
            }
            if settled == nil, now.settled {
                settled = time
            }
        }
        let near = try XCTUnwrap(reached[split - 1])
        let far = try XCTUnwrap(reached[0])
        XCTAssertLessThan(near, far)
        XCTAssertLessThan(tailLowest, -0.05)
        let done = try XCTUnwrap(settled)
        XCTAssertLessThan(done, 1.3)
        XCTAssertTrue(squeeze.offsets.allSatisfy { $0 == 0 })
        XCTAssertTrue(squeeze.speeds.allSatisfy { $0 == 0 })
    }

    func testASignTooThinToFlattenStillGetsSqueezedOut() throws {
        var squeeze = try squeeze(width: 0.12)
        run(&squeeze, for: 0.6)
        XCTAssertTrue(squeeze.popped)
        run(&squeeze, for: 2)
        XCTAssertTrue(squeeze.settled)
    }

    func testTheKickAndTheSpinSendTheSignTheirWay() throws {
        var left = try squeeze(kick: -0.8, spin: -9)
        var right = try squeeze(kick: 0.8, spin: 9)
        run(&left, for: 0.6)
        run(&right, for: 0.6)
        XCTAssertLessThan(left.glyph.x, right.glyph.x)
        XCTAssertLessThan(left.angle, 0)
        XCTAssertGreaterThan(right.angle, 0)
    }

    func testALongPauseBetweenSqueezeFramesMovesNoFurtherThanAShortOne() throws {
        var long = try squeeze()
        var short = try squeeze()
        long.step(30)
        short.step(0.05)
        XCTAssertEqual(long.offsets, short.offsets)
        XCTAssertEqual(long.clock, short.clock, accuracy: 0.0000001)
    }

    private func drag(_ stage: Stage, luck: Double) -> (spot: () -> NSPoint, move: (CGFloat) -> Void) {
        var spot = NSPoint(x: 60, y: 60)
        stage.gag.luck = { luck }
        stage.gag.held = { true }
        stage.gag.begin { spot }
        spot.x += 60
        run(stage.gag, for: 0.5)
        return ({ spot }, { spot.y += $0 })
    }

    private func inkRows(_ picture: (pixels: [UInt8], width: Int, height: Int, scale: CGFloat)) -> [Int] {
        return (0 ..< picture.height).filter { row in
            (0 ..< picture.width).contains { picture.pixels[(row * picture.width + $0) * 4 + 3] > 40 }
        }
    }

    private func glyph(_ gag: SettingsNameGag) -> String {
        return gag.extra.textLayout?.attributedString.string ?? ""
    }

    func testOneBangInFiveGetsTheLetter() throws {
        XCTAssertEqual(SettingsNameGag.chance, 0.2)
        for (luck, lucky) in [(0.0, true), (0.19, true), (0.2, false), (0.99, false)] {
            let stage = try stage()
            let gag = stage.gag
            _ = drag(stage, luck: luck)
            XCTAssertTrue(gag.active)
            gag.bang()
            XCTAssertEqual(gag.squeeze == nil, lucky, "luck \(luck)")
            XCTAssertEqual(gag.motion.struck, lucky, "luck \(luck)")
            XCTAssertEqual(glyph(gag) == SettingsNameGag.letter, lucky, "luck \(luck)")
            gag.stop()
        }
    }

    func testAMissedBangSqueezesTheSignOutOfTheNameAndPutsTheNameBack() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        let plain = try picture(stage.host)
        let band = inkRows(plain)
        let pull = drag(stage, luck: 0.9)
        _ = try picture(stage.host)
        gag.advance(1.0 / 120)
        let cut = try XCTUnwrap(gag.cut)
        let split = try XCTUnwrap(gag.letters?.split)
        let sign = glyph(gag)
        XCTAssertTrue(SettingsNameCipher.symbols.contains(sign))
        gag.bang()
        XCTAssertNotNil(gag.squeeze)
        XCTAssertFalse(gag.motion.struck)
        var lifted: CGFloat = 0
        var flewOut = false
        var checked = false
        var headLeft: CGFloat = 0
        var ripple: CGFloat = 0
        var turned = false
        var frames = 0
        while gag.active, frames < 240 {
            pull.move(3)
            gag.advance(1.0 / 120)
            frames += 1
            guard gag.active else { break }
            XCTAssertEqual(glyph(gag), sign)
            XCTAssertEqual(gag.ghost.layer?.opacity ?? 1, 0)
            XCTAssertLessThanOrEqual(gag.motion.open, 0)
            let tail = gag.pieces[split ..< gag.pieces.count].compactMap { $0.layer?.transform.m41 }
            ripple = max(ripple, (tail.max() ?? 0) - (tail.min() ?? 0))
            headLeft = min(headLeft, gag.pieces[0].layer?.transform.m41 ?? 0)
            let height = (gag.squeeze?.glyph.y ?? 0) * cut.gap
            if height > lifted {
                lifted = height
            } else if !checked, lifted > cut.gap {
                checked = true
                let rows = inkRows(try picture(stage.host))
                let reach = Int(cut.gap * plain.scale * 0.25)
                flewOut = rows.contains { $0 < (band.min() ?? 0) - reach || $0 > (band.max() ?? 0) + reach }
                XCTAssertTrue(flewOut, "peak \(lifted) band \(band.min() ?? -1)...\(band.max() ?? -1) rows \(rows.min() ?? -1)...\(rows.max() ?? -1) reach \(reach)")
            }
            turned = turned || abs(gag.extra.layer?.transform.m12 ?? 0) > 0.1
        }
        XCTAssertFalse(gag.active)
        XCTAssertLessThan(frames, 180)
        XCTAssertGreaterThan(ripple, 0.4)
        XCTAssertLessThan(headLeft, -0.3)
        XCTAssertTrue(flewOut)
        XCTAssertTrue(turned)
        XCTAssertFalse(stage.title.isHidden)
        XCTAssertTrue(gag.pieces.allSatisfy { $0.superview == nil })
        XCTAssertNil(gag.extra.superview)
        XCTAssertEqual(speaking(in: stage.host), ["Dictator"])
        run(gag, for: 0.3)
        XCTAssertFalse(gag.active)
    }

    func testTheSqueezeStartsExactlyWhereTheStrainingNameWas() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        let pull = drag(stage, luck: 0.9)
        _ = try picture(stage.host)
        var waited = 0
        repeat {
            pull.move(2)
            gag.advance(1.0 / 240)
            waited += 1
        } while ((gag.ghost.layer?.opacity ?? 0) == 0 || gag.motion.open != 1) && waited < 200
        XCTAssertLessThan(waited, 200)
        XCTAssertGreaterThan(gag.ghost.layer?.opacity ?? 0, 0.05)
        XCTAssertGreaterThan(gag.pieces.last?.layer?.transform.m41 ?? 0, 1)
        let before = try picture(stage.host)
        gag.bang()
        XCTAssertNotNil(gag.squeeze)
        let after = try picture(stage.host)
        var different = 0
        for index in stride(from: 0, to: before.pixels.count, by: 4) where before.pixels[index ..< index + 4] != after.pixels[index ..< index + 4] {
            different += 1
        }
        XCTAssertEqual(different, 0)
        var fadedOut = false
        for _ in 0 ..< 30 {
            gag.advance(1.0 / 240)
            fadedOut = fadedOut || (gag.ghost.layer?.opacity ?? 1) == 0
        }
        XCTAssertTrue(fadedOut)
    }

    func testAMissAfterTheNameClosedOpensItAgainAndThenSqueezesTheSignOut() throws {
        for released in [true, false] {
            let stage = try stage()
            let gag = stage.gag
            var pressed = true
            var spot = NSPoint(x: 60, y: 60)
            gag.luck = { 0.9 }
            gag.held = { pressed }
            if released {
                gag.begin { spot }
                spot.x += 60
                run(gag, for: 0.5)
                pressed = false
                gag.end()
                run(gag, for: 0.2)
                XCTAssertLessThan(gag.motion.open, 0.3)
            }
            gag.bang()
            XCTAssertTrue(gag.active, "released \(released)")
            XCTAssertNil(gag.squeeze)
            gag.bang()
            XCTAssertNil(gag.squeeze)
            var opened = 0
            while gag.squeeze == nil, opened < 120 {
                gag.advance(1.0 / 120)
                opened += 1
            }
            XCTAssertNotNil(gag.squeeze, "released \(released)")
            XCTAssertLessThan(opened, 60)
            XCTAssertFalse(gag.motion.struck)
            XCTAssertNotEqual(gag.extra.textLayout?.attributedString.string, SettingsNameGag.letter)
            var popped = false
            for _ in 0 ..< 240 where gag.active {
                gag.advance(1.0 / 120)
                popped = popped || gag.squeeze?.popped == true
            }
            XCTAssertTrue(popped)
            XCTAssertFalse(gag.active)
            XCTAssertFalse(stage.title.isHidden)
            gag.stop()
        }
    }

    func testANewDragDuringTheSqueezeWaitsForTheNameToComeBack() throws {
        let stage = try stage()
        let gag = stage.gag
        defer { gag.stop() }
        var pressed = true
        var spot = NSPoint(x: 60, y: 60)
        gag.luck = { 0.9 }
        gag.held = { pressed }
        gag.begin { spot }
        spot.x += 60
        run(gag, for: 0.5)
        gag.bang()
        pressed = false
        run(gag, for: 0.05)
        pressed = true
        gag.begin { spot }
        spot.x += 80
        run(gag, for: 0.1)
        XCTAssertNotNil(gag.squeeze)
        XCTAssertFalse(gag.motion.wanted)
        var frames = 0
        while gag.squeeze != nil, frames < 240 {
            spot.y += 1
            gag.advance(1.0 / 120)
            frames += 1
        }
        XCTAssertNil(gag.squeeze)
        spot.x += 20
        run(gag, for: 0.5)
        XCTAssertTrue(gag.active)
        XCTAssertTrue(gag.motion.wanted)
        XCTAssertTrue(SettingsNameCipher.symbols.contains(glyph(gag)))
    }
}
