import DocumentRecords
@testable import DocumentTextCore
import XCTest

final class DocumentRTFParserTests: XCTestCase {
    private let head = #"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0\fswiss\fcharset0 Helvetica;}{\f1\fmodern\fcharset0 Courier New;}{\f2\fswiss\fcharset204 Arial;}}{\colortbl;\red255\green0\blue0;\red0\green0\blue0;}"#

    private func parse(_ source: String, sanitized: Bool = true) -> DocumentAttributedText? {
        DocumentRTFParser.importText(data: Data(source.utf8), sanitized: sanitized)
    }

    private func text(_ body: String) -> String? {
        parse(head + body + "}")?.text
    }

    private func pieces(_ value: DocumentAttributedText?, where matches: (DocumentTextRun) -> Bool) -> [String] {
        guard let value else { return [] }
        let units = Array(value.text.utf16)
        return value.runs.filter(matches).map { String(decoding: units[$0.location ..< $0.location + $0.length], as: UTF16.self) }
    }

    private func work(_ data: Data) -> Int {
        var work = 0
        _ = DocumentRTFParser.importText(data: data, sanitized: true, work: &work)
        return work
    }

    func testStylesFollowGroupsAndToggles() throws {
        let value = try XCTUnwrap(parse(head + #"\f0\fs24 a\b b\i c\b0 d\i0 e{\ul f}\strike g\strike0\f1\fs20 h\plain i}"#))
        XCTAssertEqual(value.text, "abcdefghi")
        XCTAssertEqual(pieces(value) { $0.bold }, ["b", "c"])
        XCTAssertEqual(pieces(value) { $0.italic }, ["c", "d"])
        XCTAssertEqual(pieces(value) { $0.underline == 1 }, ["f"])
        XCTAssertEqual(pieces(value) { $0.strikethrough == 1 }, ["g"])
        XCTAssertEqual(pieces(value) { $0.monospaced && $0.fontSize == 10 && $0.fontName == "Courier New" }, ["h"])
        XCTAssertEqual(pieces(value) { $0.fontName == "Helvetica" && $0.fontSize == 12 && !$0.bold }.last, "i")
    }

    func testColoursAndAlignmentCoverTheirText() throws {
        let value = try XCTUnwrap(parse(head + #"\pard\qc a\cf1 b\cf2 c\cf9 d\par\pard e\qr f\par}"#))
        XCTAssertEqual(value.text, "abcd\nef\n")
        XCTAssertEqual(pieces(value) { $0.foreground == [1, 0, 0, 1] }, ["b"])
        XCTAssertEqual(pieces(value) { $0.alignment == 1 }.joined(), "abcd\n")
        XCTAssertEqual(pieces(value) { $0.alignment == 2 }.joined(), "ef\n")
        let exact = #"{\rtf1{\colortbl;\red0\green0\blue0;}{\*\expandedcolortbl;\cssrgb\c100000\c50000\c0\c25000;}\cf1 a}"#
        XCTAssertEqual(parse(exact)?.runs.first?.foreground, [1, 0.5, 0, 0.25])
    }

    func testCharactersOfEveryEncodingAreRead() {
        XCTAssertEqual(text(#"\'93caf\'e9\'94 \f2 \'cf\'f0\'e8\'e2\'e5\'f2"#), "“café” Привет")
        XCTAssertEqual(parse(#"{\rtf1\ansi\ansicpg1251 \'cf\'f0\'e8}"#)?.text, "При")
        XCTAssertEqual(text(#"\uc1\u1055?\u1088\'f0\uc0\u1080 \uc2\u1074ab{\uc0\u1077 x}\u1090cd!"#), "Привеxт!")
        XCTAssertEqual(text(#"\u-10179?\u-8704?|\u-10179?x\u-8704?"#), "😀|\u{fffd}x\u{fffd}")
        XCTAssertEqual(text(#"a\tab b\~c\emdash\bullet\lquote\rquote\{\}\\"#), "a\tb\u{a0}c—•‘’{}\\")
        XCTAssertEqual(parse(#"{\rtf1\ansi\ansicpg65001 \'d0\'9f\'d1\'80}"#)?.text, "Пр")
    }

    func testEastAsianPagesAreRead() throws {
        for (page, bytes, expected) in [(932, #"\'93\'fa\'96\'7b\'b1"#, "日本ｱ"), (936, #"\'d6\'d0\'ce\'c4"#, "中文"), (949, #"\'c7\'d1\'b1\'db"#, "한글"), (950, #"\'a4\'a4\'a4\'e5"#, "中文")] {
            XCTAssertEqual(parse("{\\rtf1\\ansicpg\(page) \(bytes)}")?.text, expected, "\(page)")
        }
        let fonts = #"{\rtf1\ansi\deff0{\fonttbl{\f0\fcharset0 A;}{\f1\fcharset128 B;}}"#
        let value = try XCTUnwrap(parse(fonts + #"\f1\'93\'fa\b x\'96\'7b\plain y\f1\'93\b a}"#))
        XCTAssertTrue(value.text.hasPrefix("日x本y"), value.text)
        XCTAssertTrue(value.text.hasSuffix("a"), value.text)
        XCTAssertEqual(pieces(value) { $0.bold }, ["x本", "a"])
    }

    func testAByteOrderMarkStaysWhereItIsWritten() {
        XCTAssertEqual(text(#"\u65279?\u-257?a\u65279?b"#), "\u{feff}\u{feff}a\u{feff}b")
    }

    func testObjectCharactersAreLeftOutOfPastedText() {
        XCTAssertEqual(text(#"a\u-4?b"#), "ab")
        XCTAssertEqual(parse(head + #"a\u-4?b}"#, sanitized: false)?.text, "a\u{fffc}b")
    }

    func testDamagedBytesCostOnlyThemselves() {
        XCTAssertEqual(parse(#"{\rtf1\ansicpg932 \'93\'fa\'ff\'96\'7b\'93\'fa}"#)?.text, "日\u{fffd}本日")
    }

    func testFallbackSkippingStopsAtGroups() {
        XCTAssertEqual(text(#"\uc3\u1055 a}b"#), "П")
        XCTAssertEqual(text(#"{\uc3\u1055 a}bc"#), "Пbc")
        XCTAssertEqual(text(#"\uc1\u1055{q}r"#), "Пqr")
        XCTAssertEqual(text(#"\uc1\u1055\par s\u1055\b t"#), "П\nsПt")
        XCTAssertEqual(text(#"\uc99999999999\u1055 abc"#), "П")
        XCTAssertEqual(text(#"\uc-5\u1055 abc"#), "Пabc")
    }

    func testLinksPassTheSharedCheck() throws {
        func field(_ address: String, _ shown: String) -> String { #"{\field{\*\fldinst{HYPERLINK "\#(address)"}}{\fldrslt \#(shown)}}"# }
        let body = field("https://t.me/x?a=1&b=2", #"o\b n"#) + " " + field("javascript:alert(1)", "js") + field("tg://resolve?domain=x", "tg") + field("https://", "empty")
        let value = try XCTUnwrap(parse(head + body + "}"))
        XCTAssertEqual(value.text, "on jstgempty")
        XCTAssertTrue(value.isSanitized)
        XCTAssertEqual(pieces(value) { $0.link == "https://t.me/x?a=1&b=2" }, ["o", "n"])
        XCTAssertEqual(pieces(value) { $0.link == "tg://resolve?domain=x" }, ["tg"])
        XCTAssertEqual(pieces(value) { $0.link == nil }, [" js", "empty"])
        XCTAssertNil(parse(head + #"{\field{\*\fldinst PAGE}{\fldrslt 7}}{\field{\*\fldinst HYPERLINK \\l "mark"}{\fldrslt here}}}"#)?.runs.first?.link)
        let long = "https://t.me/" + String(repeating: "a", count: 9_000)
        XCTAssertNil(parse(head + field(long, "x") + "}", sanitized: false)?.runs.first?.link)
    }

    func testTablesBecomeLinesAndServicePartsStayOut() {
        XCTAssertEqual(text(#"x\par\trowd\cellx1000\cellx2000\pard\intbl a\cell b\cell\row\pard y"#), "x\na\nb\ny")
        let hidden = #"{\info{\title T}}{\header h}{\footer f}{\stylesheet{\s0 Normal;}}{\*\unknown u}{\pict\pngblip 8950}{\object{\*\objdata 01}{\result r}}{\comment c}{\shp{\*\shpinst{\sp{\sn n}{\sv v}}}}"#
        XCTAssertEqual(text(hidden + "z"), "z")
        XCTAssertEqual(text("a{\\pict\\bin5 }}}}}b}c\\bin2 xyz"), "acz")
    }

    func testThePicturesOfAFolderLeaveNoNameOrMark() {
        XCTAssertEqual(text(#"a {{\NeXTGraphic one.tif \width240 \height300}\'ac}. {{\NeXTGraphic two.tif}\'ac\'e9}\'ac"#), "a . \u{e9}\u{ac}")
    }

    func testListsStylesAndHiddenTextGiveWhatAppKitGives() throws {
        let list = #"{\*\listtable{\list{\listlevel\levelnfc23{\leveltext\'01\u8226 ?;}{\levelnumbers;}}\listid1}}{\*\listoverridetable{\listoverride\listid1\listoverridecount0\ls1}}\pard\ls1\ilvl0 {\listtext\tab\u8226 ?\tab}one\par{\listtext\tab\u8226 ?\tab}two\par\pard end"#
        XCTAssertEqual(text(list), "one\ntwo\nend")
        XCTAssertEqual(text(#"\pard{\pntext 1.\tab}{\*\pn\pnlvlbody{\pntxta .}}old\par"#), "old\n")
        let styled = #"{\rtf1\deff0{\fonttbl{\f0 Helvetica;}{\f1 Courier;}}{\stylesheet{\s0 Normal;}{\s1\b\fs40\f1 Head;}}\pard\plain\s1 head\par}"#
        let value = try XCTUnwrap(parse(styled))
        XCTAssertEqual(value.text, "head\n")
        XCTAssertEqual(value.runs.map(\.bold), [false])
        XCTAssertEqual(value.runs.map(\.fontSize), [12])
        XCTAssertEqual(text(#"a\v b\v0 c{\*\cs1 d}"#), "abcd")
    }

    func testOnlyRichTextIsAccepted() {
        for source in ["", "hello", "{\\rt", "{\\html1 a}", " {\\rtf1 a}"] { XCTAssertNil(parse(source), source) }
        XCTAssertEqual(parse("{\\rtf1 a} rest {\\b x}")?.text, "a")
        XCTAssertEqual(parse("{\\rtf1 {\\b a")?.text, "a")
        XCTAssertNil(DocumentRTFParser.importText(data: Data(count: DocumentTextPolicy.maximumInputBytes + 1), sanitized: true))
    }

    func testDepthTextRunsAndTablesAreBounded() throws {
        let deep = { (depth: Int) in "{\\rtf1 " + String(repeating: "{", count: depth) + "a" }
        XCTAssertEqual(parse(deep(DocumentRTFParser.maximumDepth - 1))?.text, "a")
        XCTAssertNil(parse(deep(DocumentRTFParser.maximumDepth)))
        let exact = String(repeating: "a", count: DocumentTextPolicy.maximumTextUnits)
        XCTAssertEqual(parse("{\\rtf1 " + exact + "}")?.text.utf16.count, DocumentTextPolicy.maximumTextUnits)
        XCTAssertNil(parse("{\\rtf1 " + exact + "a}"))
        let runs = { (count: Int) in "{\\rtf1 " + String(repeating: "\\b a\\b0 a", count: count / 2) + "}" }
        XCTAssertEqual(parse(runs(DocumentLimits.maximumRuns))?.runs.count, DocumentLimits.maximumRuns)
        XCTAssertNil(parse(runs(DocumentLimits.maximumRuns + 2)))
        let fonts = (0 ... DocumentRTFParser.maximumFonts).map { "{\\f\($0) F\($0);}" }.joined()
        let last = DocumentRTFParser.maximumFonts
        let value = try XCTUnwrap(parse("{\\rtf1{\\fonttbl\(fonts)}\\f\(last - 1) a\\f\(last) b}"))
        XCTAssertEqual(value.runs.map(\.fontName), ["F\(last - 1)", nil])
        let address = "https://t.me/" + String(repeating: "a", count: 8_000), most = DocumentRTFParser.maximumLinkBytes / address.utf8.count
        let fields = (0 ..< most + 5).map { "{\\field{\\*\\fldinst{HYPERLINK \"\(address)\"}}{\\fldrslt \($0)}} " }.joined()
        let linked = try XCTUnwrap(parse("{\\rtf1 \(fields)}", sanitized: false))
        XCTAssertEqual(linked.runs.filter { $0.link != nil }.count, most)
        XCTAssertTrue(linked.text.hasSuffix(" \(most + 4) "))
        let colors = String(repeating: "\\red255;", count: DocumentRTFParser.maximumColors + 1)
        let painted = try XCTUnwrap(parse("{\\rtf1{\\colortbl\(colors)}\\cf\(last - 1) a\\cf\(last) b}"))
        XCTAssertEqual(painted.runs.map(\.foreground), [[1, 0, 0, 1], nil])
    }

    func testWorkGrowsWithTheLength() {
        let units = ["{", "}", "{}", "\\b\\b0", "\\b a\\b0 ", "\\'", "\\'e9", "\\u1055?", "\\uc255\\u1 ", "\\par ", "{\\b a}\\par ", "\\bin1 ", "\\*", "\\", "{\\field{\\*\\fldinst{HYPERLINK \"https://t.me\"}}{\\fldrslt a}}", "{\\f1 a;}", "\\f1", String(repeating: "z", count: 40)]
        for prefix in ["{\\rtf1 ", "{\\rtf1{\\fonttbl", "{\\rtf1{\\colortbl", "{\\rtf1{\\*\\fldinst ", "{\\rtf1\\", "{\\rtf1\\ansicpg932 "] {
            for unit in units {
                for size in [20_000, 200_000] {
                    let source = Data((prefix + String(repeating: unit, count: size / unit.utf8.count)).utf8)
                    XCTAssertLessThanOrEqual(work(source), source.count * 3 + 16, "\(prefix)\(unit) \(size)")
                }
            }
        }
        let full = DocumentTextPolicy.maximumInputBytes - 16
        XCTAssertLessThanOrEqual(work(Data(("{\\rtf1 " + String(repeating: "{", count: full)).utf8)), DocumentRTFParser.maximumDepth + 16)
        let toggles = Data(("{\\rtf1 " + String(repeating: "\\b\\b0", count: full / 5)).utf8)
        XCTAssertLessThanOrEqual(work(toggles), toggles.count * 2)
    }

    func testDamagedFilesNeverCrash() {
        let body = #"\pard\qc\f1\fs20 a\b b{\i\ul c}\par{\field{\*\fldinst{HYPERLINK "https://t.me/x"}}{\fldrslt\cf1 link}}\uc1\u-10179?\u-8704?\f2 \'cf\'f0{\pict\bin3 abc}\trowd\cellx9\intbl d\cell\row\'"#
        let source = [UInt8]((head + body + "}").utf8)
        for end in 0 ... source.count {
            let value = DocumentRTFParser.importText(data: Data(source[0 ..< end]), sanitized: true)
            XCTAssertTrue(value?.isSanitized ?? (end < 5), "\(end)")
        }
        var seed: UInt64 = 0x9e37_79b9_7f4a_7c15
        func random(_ bound: Int) -> Int {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Int(seed % UInt64(bound))
        }
        let marks = Array("{}\\'*;-019 u\u{0}".utf8)
        for _ in 0 ..< 3_000 {
            var bytes = source
            for _ in 0 ... random(8) {
                let place = random(bytes.count)
                switch random(4) {
                case 0: bytes[place] = UInt8(random(256))
                case 1: bytes[place] = marks[random(marks.count)]
                case 2: bytes.remove(at: place)
                default: bytes.insert(marks[random(marks.count)], at: place)
                }
            }
            let value = DocumentRTFParser.importText(data: Data(bytes), sanitized: true)
            XCTAssertTrue(value?.isSanitized ?? true)
            XCTAssertLessThanOrEqual(work(Data(bytes)), bytes.count * 2 + 16)
        }
    }

    func testFastASCIIBatchSkippedRunsAndPackedControlWords() throws {
        let skipped = "{\\pict\\pngblip " + String(repeating: "abcdef0123456789", count: 500) + "}"
        let longUnknown = "{\\*\\averylongunknowncontrolword12345 hidden text}"
        let doc = head + skipped + longUnknown + #"\pard\f0\fs24\cf1 Hello\u8212? world\emdash plain ASCII run {\b bold} \u-10179?after\bin2 XYok\par}"#
        let parsed = try XCTUnwrap(parse(doc))
        XCTAssertEqual(parsed.text, "Hello— world—plain ASCII run bold \u{fffd}afterok\n")
        XCTAssertEqual(pieces(parsed) { $0.bold }, ["bold"])
        XCTAssertEqual(pieces(parsed) { $0.foreground == [1, 0, 0, 1] }.joined(), parsed.text)
        XCTAssertLessThanOrEqual(work(Data(doc.utf8)), doc.utf8.count * 2 + 16)

        let exactColor = #"{\rtf1{\colortbl;\red0\green0\blue0;}{\*\expandedcolortbl;\csgenericrgb\c50000\c25000\c100000\c100000;}\cf1 tinted}"#
        let tinted = try XCTUnwrap(parse(exactColor))
        XCTAssertEqual(tinted.text, "tinted")
        XCTAssertEqual(tinted.runs.first?.foreground, [0.5, 0.25, 1.0, 1.0])

        XCTAssertEqual(text(#"\u-10179?\u-8704?|\u-10179?\b x\b0|\u-10179?"#), "😀|\u{fffd}x|\u{fffd}")
        XCTAssertEqual(parse(head + #"\u-10179?\u-4?\u-8704?}"#, sanitized: true)?.text, "😀")
        XCTAssertEqual(parse(head + #"\u-10179?\u-4?\u-8704?}"#, sanitized: false)?.text, "\u{fffd}\u{fffc}\u{fffd}")
        XCTAssertEqual(text(#"\u128?\u2047?\u2048?\u55295?\u57344?\u65535?"#), "\u{80}\u{7ff}\u{800}\u{d7ff}\u{e000}\u{ffff}")
    }
}
