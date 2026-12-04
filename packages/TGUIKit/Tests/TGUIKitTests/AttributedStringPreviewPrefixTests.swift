import XCTest
import AppKit
import CoreText
@testable import TGUIKit
@testable import LoomNative

final class AttributedStringPreviewPrefixTests: XCTestCase {
    private let font = NSFont.systemFont(ofSize: 13)

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    private func text(_ string: String) -> NSMutableAttributedString {
        return NSMutableAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.gray])
    }

    private func repeated(_ unit: String, length: Int) -> String {
        var result = ""
        while (result as NSString).length < length {
            result += unit
        }
        return result
    }

    private func visibleCount(_ string: String) -> Int {
        return string.filter { $0.unicodeScalars.contains { !$0.properties.isWhitespace && $0.properties.generalCategory != .control && !$0.properties.isDefaultIgnorableCodePoint } }.count
    }

    private func assertCut(_ source: NSAttributedString, limit: Int, file: StaticString = #filePath, line: UInt = #line) {
        let cut = source.previewPrefix(visibleCharacters: limit)
        let full = source.string as NSString
        XCTAssertLessThan(cut.length, source.length, file: file, line: line)
        XCTAssertEqual(full.substring(to: cut.length), cut.string, file: file, line: line)
        XCTAssertEqual(full.rangeOfComposedCharacterSequence(at: cut.length).location, cut.length, file: file, line: line)
        XCTAssertEqual(visibleCount(cut.string), limit, file: file, line: line)
    }

    func testShortTextIsReturnedAsIs() {
        let short = text("short")
        XCTAssertTrue(short.previewPrefix(lines: 2) === short)
        let exact = text(String(repeating: "a", count: NSAttributedString.previewCharactersPerLine))
        XCTAssertTrue(exact.previewPrefix(lines: 1) === exact)
        let fewVisible = text(String(repeating: " \n\u{200B}", count: 2000) + "end")
        XCTAssertTrue(fewVisible.previewPrefix(visibleCharacters: 10) === fewVisible)
    }

    func testCutKeepsWholeGraphemeClusters() {
        let units = ["👨‍👩‍👧‍👦", "🇺🇦", "👍🏽", "e\u{301}", "ก\u{E34}\u{E4C}", "❤️‍🔥", "а", "1\u{FE0F}\u{20E3}", "😀"]
        for unit in units {
            for prefix in ["", "x", "xx"] {
                assertCut(text(prefix + repeated(unit, length: 6000)), limit: 100)
                assertCut(text(prefix + repeated(unit + " ", length: 6000)), limit: 37)
            }
        }
    }

    func testRightToLeftText() {
        let arabic = "مَرْحَبًا بِكُمْ فِي الْقَنَاةِ، هَذَا نَصٌّ طَوِيلٌ "
        let hebrew = "שָׁלוֹם עוֹלָם, זֶה טֶקְסְט אָרֹךְ "
        let mixed = arabic + "Telegram 2026 " + hebrew + "(١٢٣) "
        for unit in [arabic, hebrew, mixed] {
            for limit in [1, 50, 333] {
                assertCut(text(repeated(unit, length: 5000)), limit: limit)
            }
        }
    }

    func testInvisibleCharactersDoNotCount() {
        let leading = String(repeating: " \n\t\u{200B}\u{200F}", count: 600)
        let source = text(leading + repeated("word ", length: 5000))
        let cut = source.previewPrefix(visibleCharacters: 40)
        XCTAssertGreaterThan(cut.length, (leading as NSString).length)
        XCTAssertEqual(visibleCount(cut.string), 40)
    }

    func testZeroWidthCharactersDoNotCount() {
        let fillers = String(repeating: "\u{3164}", count: 800)
        let source = text(fillers + repeated("real text ", length: 5000))
        let cut = source.previewPrefix(lines: 1)
        XCTAssertGreaterThan(cut.length, (fillers as NSString).length)
        XCTAssertTrue(cut.string.contains("real text"))
        XCTAssertEqual(visibleCount(cut.string), NSAttributedString.previewCharactersPerLine)
        for invisible in ["\u{3164}", "\u{FFA0}", "\u{1D173}", "\u{E0001}", "\u{200B}", "\u{FEFF}", "\u{2028}", "\u{0085}", "\u{00AD}"] {
            let mixed = text(String(repeating: invisible + " ", count: 600) + repeated("word ", length: 5000))
            let mixedCut = mixed.previewPrefix(visibleCharacters: 50)
            XCTAssertTrue(mixedCut.string.contains("word"), invisible.unicodeScalars.map { String($0.value, radix: 16) }.joined())
            XCTAssertEqual(visibleCount(mixedCut.string), 50)
        }
        XCTAssertEqual(text("\u{3164}\u{FFA0}\u{1D173}\u{200B}ab").previewPrefix(visibleCharacters: 1).string, "\u{3164}\u{FFA0}\u{1D173}\u{200B}a")
    }

    private func tokenColor(_ layout: TextViewLayout) -> NSColor? {
        guard let line = layout.lines.last else {
            return nil
        }
        let key = kCTForegroundColorAttributeName as String
        for run in CTLineGetGlyphRuns(line.line) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            if let value = attributes[key] {
                if let color = value as? NSColor {
                    return color
                }
                return NSColor(cgColor: value as! CGColor)
            }
        }
        return nil
    }

    func testEllipsisTakesTheVisibleColorNextToTheTruncation() {
        let emoji = text("Hello there ")
        for index in 0 ..< 300 {
            emoji.append(NSAttributedString(string: "🤡", attributes: [.font: font, .foregroundColor: NSColor.gray, TextInputAttributes.embedded: "emoji-\(index)"]))
        }
        let emojiLayout = TextViewLayout(emoji, maximumNumberOfLines: 1)
        emojiLayout.measure(width: 200)
        XCTAssertEqual(tokenColor(emojiLayout), NSColor.gray)

        let draft = NSMutableAttributedString(string: "Draft: ", attributes: [.font: font, .foregroundColor: NSColor.red])
        draft.append(text(repeated("draft text ", length: 2000)))
        let draftLayout = TextViewLayout(draft, maximumNumberOfLines: 1)
        draftLayout.measure(width: 200)
        XCTAssertEqual(tokenColor(draftLayout), NSColor.gray)

        let colored = text(repeated("gray words ", length: 500))
        colored.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 0, length: colored.length - 3))
        let coloredLayout = TextViewLayout(colored, maximumNumberOfLines: 2)
        coloredLayout.measure(width: 200)
        XCTAssertEqual(tokenColor(coloredLayout), NSColor.blue)

        let leadingEmoji = NSMutableAttributedString()
        for index in 0 ..< 200 {
            leadingEmoji.append(NSAttributedString(string: "🤡", attributes: [.font: font, .foregroundColor: NSColor.clear, TextInputAttributes.embedded: "lead-\(index)"]))
        }
        leadingEmoji.append(text(" tail"))
        let leadingLayout = TextViewLayout(leadingEmoji, maximumNumberOfLines: 1)
        leadingLayout.measure(width: 200)
        XCTAssertEqual(tokenColor(leadingLayout), NSColor.gray)

        let fixed = TextViewLayout(draft, maximumNumberOfLines: 1, truncatingColor: .green)
        fixed.measure(width: 200)
        XCTAssertEqual(tokenColor(fixed), NSColor.green)
    }

    func testAttributesSpanningTheCutAreClipped() {
        let source = text(repeated("abcdefghij ", length: 5000))
        let spanning = NSRange(location: 80, length: 200)
        source.addAttribute(TextInputAttributes.spoiler, value: true, range: spanning)
        source.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: NSRange(location: 90, length: 3000))
        source.addAttribute(.strikethroughStyle, value: 1, range: NSRange(location: 20, length: 10))
        let cut = source.previewPrefix(visibleCharacters: 100)
        XCTAssertEqual(cut.length, 109)
        for index in 0 ..< cut.length {
            XCTAssertEqual(NSDictionary(dictionary: cut.attributes(at: index, effectiveRange: nil)), NSDictionary(dictionary: source.attributes(at: index, effectiveRange: nil)))
        }
        var spoilerRange = NSRange()
        XCTAssertNotNil(cut.attribute(TextInputAttributes.spoiler, at: 108, longestEffectiveRange: &spoilerRange, in: cut.range))
        XCTAssertEqual(spoilerRange, NSRange(location: 80, length: 29))
        var boldRange = NSRange()
        XCTAssertEqual(cut.attribute(.font, at: 100, longestEffectiveRange: &boldRange, in: cut.range) as? NSFont, NSFont.boldSystemFont(ofSize: 13))
        XCTAssertEqual(boldRange, NSRange(location: 90, length: 19))
    }

    func testEmbeddedItemAtTheCutIsKeptWhole() {
        let source = text(repeated("ab ", length: 5000))
        source.addAttribute(TextInputAttributes.embedded, value: "item", range: NSRange(location: 99, length: 6))
        let cut = source.previewPrefix(visibleCharacters: 67)
        XCTAssertEqual(cut.length, 105)
        var range = NSRange()
        XCTAssertEqual(cut.attribute(TextInputAttributes.embedded, at: 99, effectiveRange: &range) as? String, "item")
        XCTAssertEqual(range, NSRange(location: 99, length: 6))
    }

    private func isCountedMark(_ scalar: Unicode.Scalar) -> Bool {
        let category = scalar.properties.generalCategory
        let isVariationSelector = (scalar.value >= 0xFE00 && scalar.value <= 0xFE0F) || (scalar.value >= 0xE0100 && scalar.value <= 0xE01EF)
        return (category == .nonspacingMark || category == .enclosingMark) && !isVariationSelector
    }

    private func arabicMarks(_ count: Int) -> String {
        let marks: [UInt32] = (Array(0x064B ... 0x0652) + Array(0x06D6 ... 0x06ED)).filter { Unicode.Scalar($0)!.properties.generalCategory == .nonspacingMark }
        var result = String.UnicodeScalarView()
        for index in 0 ..< count {
            result.append(Unicode.Scalar(marks[index % marks.count])!)
        }
        return String(result)
    }

    func testCombiningMarkPayloadIsBounded() {
        var payload = ""
        while (payload as NSString).length < 4000 {
            payload += "\u{0628}" + arabicMarks(25) + " " + arabicMarks(20) + "\u{200F}" + arabicMarks(15)
        }
        let source = text(payload)
        let cut = source.previewPrefix(lines: 2)
        XCTAssertFalse(cut === source)
        XCTAssertLessThan(cut.length, source.length)
        var totalMarks = 0
        var clusterMarks = 0
        var baseIsInvisible = false
        var isFirstScalar = true
        let string = cut.string as NSString
        var location = 0
        while location < string.length {
            let cluster = string.rangeOfComposedCharacterSequence(at: location)
            clusterMarks = 0
            isFirstScalar = true
            baseIsInvisible = false
            for scalar in string.substring(with: cluster).unicodeScalars {
                if isFirstScalar {
                    baseIsInvisible = scalar.properties.isWhitespace || scalar.properties.generalCategory == .control || scalar.properties.isDefaultIgnorableCodePoint
                    isFirstScalar = false
                }
                if isCountedMark(scalar) {
                    clusterMarks += 1
                    XCTAssertFalse(baseIsInvisible)
                }
            }
            XCTAssertLessThanOrEqual(clusterMarks, 4)
            totalMarks += clusterMarks
            location = NSMaxRange(cluster)
        }
        XCTAssertLessThanOrEqual(totalMarks, 2 * NSAttributedString.previewMarksPerLine)
        XCTAssertGreaterThan(totalMarks, 0)
    }

    func testSingleHugeClusterIsReducedQuickly() {
        let source = text("a" + String(repeating: "\u{0301}", count: 100000))
        let started = Date()
        let cut = source.previewPrefix(lines: 2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertEqual(cut.string, "a" + String(repeating: "\u{0301}", count: 4))
        XCTAssertEqual(NSDictionary(dictionary: cut.attributes(at: 0, effectiveRange: nil)), NSDictionary(dictionary: source.attributes(at: 0, effectiveRange: nil)))
    }

    func testInvisibleBaseLosesAllMarksAndDoesNotCount() {
        let source = text(String(repeating: " " + arabicMarks(20), count: 300) + repeated("word ", length: 5000))
        let cut = source.previewPrefix(visibleCharacters: 40)
        XCTAssertFalse(cut.string.unicodeScalars.contains { isCountedMark($0) })
        XCTAssertTrue(cut.string.hasPrefix(String(repeating: " ", count: 300) + "word"))
        XCTAssertEqual(visibleCount(cut.string), 40)
    }

    func testEmojiSelectorsAndKeycapsAreUnchanged() {
        let units = ["1\u{FE0F}\u{20E3}", "❤️‍🔥", "ก\u{E34}\u{E4C}"]
        for unit in units {
            let source = text(repeated(unit, length: 6000))
            let cut = source.previewPrefix(visibleCharacters: 100)
            XCTAssertEqual(cut.string, (source.string as NSString).substring(to: cut.length))
            XCTAssertEqual(visibleCount(cut.string), 100)
        }
        let fourMarks = text(repeated("e\u{301}\u{302}\u{303}\u{304}", length: 6000))
        let fourMarksCut = fourMarks.previewPrefix(visibleCharacters: 100)
        XCTAssertEqual(fourMarksCut.string, (fourMarks.string as NSString).substring(to: fourMarksCut.length))
        XCTAssertEqual(visibleCount(fourMarksCut.string), 50)
        let keycap = text("1\u{FE0F}\u{20E3}" + repeated("x", length: 2000))
        XCTAssertTrue(keycap.previewPrefix(visibleCharacters: 100).string.hasPrefix("1\u{FE0F}\u{20E3}x"))
    }

    func testAttributesSurviveMarkRemoval() {
        let marks = String(repeating: "\u{0301}", count: 10)
        let source = text("ab" + marks + "cd" + " " + marks + "ef" + repeated("g", length: 3000))
        source.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 1, length: 12))
        source.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 14, length: 12))
        let cut = source.previewPrefix(visibleCharacters: 100)
        let expectedPrefix = "ab" + String(repeating: "\u{0301}", count: 4) + "cd" + " " + "ef"
        XCTAssertTrue(cut.string.hasPrefix(expectedPrefix))
        func color(_ index: Int) -> NSColor? {
            return cut.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
        }
        XCTAssertEqual(color(0), NSColor.gray)
        for index in 1 ... 6 {
            XCTAssertEqual(color(index), NSColor.red)
        }
        XCTAssertEqual(color(7), NSColor.gray)
        XCTAssertEqual(color(8), NSColor.blue)
        XCTAssertEqual(color(9), NSColor.blue)
        XCTAssertEqual(color(10), NSColor.gray)
    }

    func testShortTextWithFewMarksKeepsIdentity() {
        let source = text("e\u{0301}a\u{0301}\u{0302}")
        XCTAssertTrue(source.previewPrefix(lines: 2) === source)
    }

    func testShortTextWithManyMarksIsBounded() {
        let source = text("a" + String(repeating: "\u{0301}", count: 20) + " " + String(repeating: "\u{0301}", count: 20))
        XCTAssertEqual(source.previewPrefix(lines: 2).string, "a" + String(repeating: "\u{0301}", count: 4) + " ")
    }

    func testLeadingMarksWithoutBaseAreRemoved() {
        let source = text(String(repeating: "\u{064B}", count: 30) + "word")
        XCTAssertEqual(source.previewPrefix(lines: 2).string, "word")
    }

    func testLineBudgetBoundsStackedMarks() {
        let source = text(repeated("a" + String(repeating: "\u{0301}", count: 4), length: 4000))
        let cut = source.previewPrefix(lines: 2)
        let marks = cut.string.unicodeScalars.filter { $0.properties.generalCategory == .nonspacingMark }.count
        XCTAssertLessThanOrEqual(marks, 2 * NSAttributedString.previewMarksPerLine)
        XCTAssertGreaterThan(marks, 2 * NSAttributedString.previewMarksPerLine - 4)
    }

    func testMarksAfterEmbeddedItemAreCapped() {
        let source = text("🤡" + String(repeating: "\u{0301}", count: 790) + " word")
        source.addAttribute(TextInputAttributes.embedded, value: "item", range: NSRange(location: 0, length: 2))
        let cut = source.previewPrefix(lines: 2)
        XCTAssertEqual(cut.string, "🤡" + String(repeating: "\u{0301}", count: 4) + " word")
        XCTAssertNotNil(cut.attribute(TextInputAttributes.embedded, at: 0, effectiveRange: nil))
    }

    func testEmbeddedItemMarksAreNotRemoved() {
        let marks = String(repeating: "\u{0301}", count: 10)
        let source = text("🤡" + marks + repeated("ab ", length: 3000))
        source.addAttribute(TextInputAttributes.embedded, value: "item", range: NSRange(location: 0, length: 2 + marks.utf16.count))
        let cut = source.previewPrefix(visibleCharacters: 50)
        XCTAssertTrue(cut.string.hasPrefix("🤡" + marks + "ab"))
    }

    private func previewSample(_ unit: String, emoji: Bool) -> NSAttributedString {
        let source = text(repeated(unit, length: 4000) + "end")
        let string = source.string as NSString
        var location = 0
        var index = 0
        while location < string.length {
            let range = string.range(of: "🤡", options: [], range: NSRange(location: location, length: string.length - location))
            guard range.location != NSNotFound else {
                break
            }
            if emoji {
                source.addAttribute(TextInputAttributes.embedded, value: "emoji-\(index)", range: range)
            }
            index += 1
            location = NSMaxRange(range)
        }
        source.addAttribute(TextInputAttributes.spoiler, value: true, range: NSRange(location: 12, length: 8))
        source.addAttribute(TextInputAttributes.spoiler, value: true, range: NSRange(location: 60, length: 140))
        source.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular), range: NSRange(location: 10, length: 20))
        source.addAttribute(.strikethroughStyle, value: true, range: NSRange(location: 25, length: 3900))
        return source
    }

    private func render(_ layout: TextViewLayout) -> (Data, Bool) {
        let width = Int(ceil(layout.layoutSize.width)) + 40
        let height = Int(ceil(layout.layoutSize.height)) + 40
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.textMatrix = .identity
        for line in layout.lines {
            context.textPosition = CGPoint(x: 20 + line.frame.minX, y: CGFloat(height) - 20 - line.frame.minY)
            CTLineDraw(line.line, context)
        }
        let data = Data(bytes: context.data!, count: width * height * 4)
        return (data, data.contains { $0 != 0 })
    }

    func testPreviewLayoutLooksIdentical() {
        let samples = [
            "The quick brown fox jumps over the lazy dog, again and again. ",
            "Это длинный пост канала 🤡 с текстом, ссылками и эмодзи 🙂 и ещё немного слов. ",
            "مَرْحَبًا بِكُمْ فِي الْقَنَاةِ 🤡 هَذَا نَصٌّ طَوِيلٌ جِدًّا وَفِيهِ كَلِمَاتٌ كَثِيرَةٌ ",
            "שָׁלוֹם עוֹלָם 🤡 Telegram 2026 זֶה טֶקְסְט אָרֹךְ (١٢٣) ",
            "iiiiiiiiiijjjjjjjjjjllllllllll|||||||||| ",
            "👨‍👩‍👧‍👦🇺🇦👍🏽❤️‍🔥🤡e\u{301} ",
        ]
        for sample in samples {
            for emoji in [false, true] {
                let source = previewSample(sample, emoji: emoji)
                for lines in [1, 2, 3] {
                    let cut = source.previewPrefix(lines: lines)
                    if cut === source {
                        continue
                    }
                    for width: CGFloat in [120, 240, 480, 900] {
                        let full = TextViewLayout(source, maximumNumberOfLines: Int32(lines))
                        let short = TextViewLayout(cut, maximumNumberOfLines: Int32(lines))
                        full.measure(width: width)
                        short.measure(width: width)
                        let context = "\(sample.prefix(12)) emoji \(emoji) lines \(lines) width \(width)"
                        XCTAssertEqual(full.layoutSize, short.layoutSize, context)
                        XCTAssertEqual(full.lines.count, short.lines.count, context)
                        for (a, b) in zip(full.lines, short.lines) {
                            XCTAssertEqual(a.frame, b.frame, context)
                            XCTAssertEqual(a.range.location, b.range.location, context)
                            XCTAssertEqual(a.isRTL, b.isRTL, context)
                            XCTAssertEqual(CTLineGetGlyphCount(a.line), CTLineGetGlyphCount(b.line), context)
                        }
                        XCTAssertEqual(full.embeddedItems.map(\.range), short.embeddedItems.map(\.range), context)
                        XCTAssertEqual(full.embeddedItems.map(\.rect), short.embeddedItems.map(\.rect), context)
                        XCTAssertEqual(full.spoilerRects(false).map { $0.0 }, short.spoilerRects(false).map { $0.0 }, context)
                        let fullImage = render(full)
                        let shortImage = render(short)
                        XCTAssertTrue(fullImage.1, context)
                        XCTAssertTrue(fullImage.0 == shortImage.0, context)
                    }
                }
            }
        }
    }

    func testEllipsisAfterAPrefixAndOneLongWordTakesTheWordsColor() {
        let font = NSFont.systemFont(ofSize: 13)
        for body in ["Pneumonoultramicroscopicsilicovolcanoconiosisxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "01234567890123456789012345678901234567890123456789012345678901234567890123456789", "ааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааа"] {
            let draft = NSMutableAttributedString(string: "Draft: ", attributes: [.font: font, .foregroundColor: NSColor.red])
            draft.append(NSAttributedString(string: body, attributes: [.font: font, .foregroundColor: NSColor.gray]))
            let layout = TextViewLayout(draft, maximumNumberOfLines: 1)
            layout.measure(width: 200)
            var token: NSColor?
            if let line = layout.lines.last {
                for run in CTLineGetGlyphRuns(line.line) as! [CTRun] {
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    if let value = attributes[kCTForegroundColorAttributeName as String] {
                        token = value as? NSColor ?? NSColor(cgColor: value as! CGColor)
                        break
                    }
                }
            }
            XCTAssertEqual(token, NSColor.gray, body)
        }
    }
}
