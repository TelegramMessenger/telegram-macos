import DocumentRecords
import DocumentTextCore
import XCTest

final class DocumentPortableHTMLTests: XCTestCase {
    func testSpaceBeforeLinkKeepsItsOwnStyle() throws {
        let html = "Hello 😀 <a href=\"https://example.org\"><b>Привет</b></a><img src=\"https://example.org/x.png\">!"
        for sanitized in [false, true] {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: sanitized))
            XCTAssertEqual(value.text, "Hello 😀 Привет!")
            XCTAssertTrue(value.runs.allSatisfy { $0.fontName == nil && $0.fontSize == nil && $0.attachment == nil })
            if sanitized { XCTAssertTrue(value.isSanitized) }
            let link = try XCTUnwrap(value.runs.first { $0.link != nil })
            XCTAssertTrue(link.bold)
            XCTAssertEqual(NSRange(location: link.location, length: link.length), (value.text as NSString).range(of: "Привет"))
        }
    }

    func testSpacesAndReferencesKeepTheirPlacesAmongLetters() throws {
        let texts = [
            "a  b \n\t c\u{0C}d": "a b c d", "<p> ё  <b> 👍 </b> й</p>": "ё 👍 й\n", "a\u{A0} \u{A0}b\u{2028}c": "a\u{A0} \u{A0}b\u{2028}c",
            "<pre>a  b\n\tё</pre>": "a  b\n\tё\n", "a&#32;&#32;b&Tab;": "a b&Tab;", "x &lt; y &amp;&amp; z": "x < y && z", "1 < 2 & 3 <4": "1 < 2 & 3 <4",
            "&thetasym;&Alpha;&notit;&not;&copyx": "ϑΑ&notit;¬©x", "&unknown;&#x1F44D;&#0;&#150;": "&unknown;👍\u{FFFD}–", "e\u{301}&#x301;<i>\u{301}</i>": "e\u{301}\u{301}\u{301}",
            "<TABLE><Tr><tD>1<td>ж</TABLE>z": "1\tж\nz", "a<!-- > -- -->b<?x?>c<script>ж<b></SCRIPT >d": "abcd",
        ]
        for (html, text) in texts {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: false), html)
            XCTAssertEqual(Array(value.text.unicodeScalars), Array(text.unicodeScalars), html)
            XCTAssertEqual(value.runs.reduce(0) { $0 + $1.length }, value.text.utf16.count, html)
        }
    }

    func testStylesAndLinksAreReadFromAttributes() throws {
        func runs(_ html: String) throws -> [DocumentTextRun] { try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: false), html).runs }
        for css in ["font-weight:bold", " FONT-WEIGHT : 700", "color:red;\tfont-weight:600!important", "\u{A0}font-weight:bolder"] {
            XCTAssertEqual(try runs("<span STYLE='\(css)'>ж</span>").map(\.bold), [true], css)
        }
        XCTAssertEqual(try runs("<span style=\"\u{301}font-weight:bold\">ж</span>").map(\.bold), [false])
        XCTAssertEqual(try runs("<a title='>' HREF=\"http://e.com/ж?a=1&amp;b&copy=2&lt;\">x</a>").map(\.link), ["http://e.com/ж?a=1&b&copy=2<"])
    }

    func testTheLengthOfAnAttributeIsCountedInCharactersNotBytes() throws {
        for unit in ["a", "ж", "👍"] {
            for (count, isKept) in [(8_192, true), (8_193, false)] {
                let html = "<b title=\"\(String(repeating: unit, count: count))\" style=\"font-style:italic\">x</b>"
                let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: false))
                XCTAssertEqual(value.runs.map(\.italic), [isKept], "\(unit) \(count)")
            }
        }
    }
}

final class DocumentHTMLParserCoverageTests: XCTestCase {
    private func text(_ source: String) throws -> String {
        let parsed = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(source.utf8), sanitized: false), source)
        return String(parsed.text.unicodeScalars)
    }

    private static let html4Names: [(String, String)] = [
        ("AElig", "\u{00C6}"),
        ("Aacute", "\u{00C1}"),
        ("Acirc", "\u{00C2}"),
        ("Agrave", "\u{00C0}"),
        ("Alpha", "\u{0391}"),
        ("Aring", "\u{00C5}"),
        ("Atilde", "\u{00C3}"),
        ("Auml", "\u{00C4}"),
        ("Beta", "\u{0392}"),
        ("Ccedil", "\u{00C7}"),
        ("Chi", "\u{03A7}"),
        ("Dagger", "\u{2021}"),
        ("Delta", "\u{0394}"),
        ("ETH", "\u{00D0}"),
        ("Eacute", "\u{00C9}"),
        ("Ecirc", "\u{00CA}"),
        ("Egrave", "\u{00C8}"),
        ("Epsilon", "\u{0395}"),
        ("Eta", "\u{0397}"),
        ("Euml", "\u{00CB}"),
        ("Gamma", "\u{0393}"),
        ("Iacute", "\u{00CD}"),
        ("Icirc", "\u{00CE}"),
        ("Igrave", "\u{00CC}"),
        ("Iota", "\u{0399}"),
        ("Iuml", "\u{00CF}"),
        ("Kappa", "\u{039A}"),
        ("Lambda", "\u{039B}"),
        ("Mu", "\u{039C}"),
        ("Ntilde", "\u{00D1}"),
        ("Nu", "\u{039D}"),
        ("OElig", "\u{0152}"),
        ("Oacute", "\u{00D3}"),
        ("Ocirc", "\u{00D4}"),
        ("Ograve", "\u{00D2}"),
        ("Omega", "\u{03A9}"),
        ("Omicron", "\u{039F}"),
        ("Oslash", "\u{00D8}"),
        ("Otilde", "\u{00D5}"),
        ("Ouml", "\u{00D6}"),
        ("Phi", "\u{03A6}"),
        ("Pi", "\u{03A0}"),
        ("Prime", "\u{2033}"),
        ("Psi", "\u{03A8}"),
        ("Rho", "\u{03A1}"),
        ("Scaron", "\u{0160}"),
        ("Sigma", "\u{03A3}"),
        ("THORN", "\u{00DE}"),
        ("Tau", "\u{03A4}"),
        ("Theta", "\u{0398}"),
        ("Uacute", "\u{00DA}"),
        ("Ucirc", "\u{00DB}"),
        ("Ugrave", "\u{00D9}"),
        ("Upsilon", "\u{03A5}"),
        ("Uuml", "\u{00DC}"),
        ("Xi", "\u{039E}"),
        ("Yacute", "\u{00DD}"),
        ("Yuml", "\u{0178}"),
        ("Zeta", "\u{0396}"),
        ("aacute", "\u{00E1}"),
        ("acirc", "\u{00E2}"),
        ("acute", "\u{00B4}"),
        ("aelig", "\u{00E6}"),
        ("agrave", "\u{00E0}"),
        ("alefsym", "\u{2135}"),
        ("alpha", "\u{03B1}"),
        ("amp", "\u{0026}"),
        ("and", "\u{2227}"),
        ("ang", "\u{2220}"),
        ("apos", "\u{0027}"),
        ("aring", "\u{00E5}"),
        ("asymp", "\u{2248}"),
        ("atilde", "\u{00E3}"),
        ("auml", "\u{00E4}"),
        ("bdquo", "\u{201E}"),
        ("beta", "\u{03B2}"),
        ("brvbar", "\u{00A6}"),
        ("bull", "\u{2022}"),
        ("cap", "\u{2229}"),
        ("ccedil", "\u{00E7}"),
        ("cedil", "\u{00B8}"),
        ("cent", "\u{00A2}"),
        ("chi", "\u{03C7}"),
        ("circ", "\u{02C6}"),
        ("clubs", "\u{2663}"),
        ("cong", "\u{2245}"),
        ("copy", "\u{00A9}"),
        ("crarr", "\u{21B5}"),
        ("cup", "\u{222A}"),
        ("curren", "\u{00A4}"),
        ("dArr", "\u{21D3}"),
        ("dagger", "\u{2020}"),
        ("darr", "\u{2193}"),
        ("deg", "\u{00B0}"),
        ("delta", "\u{03B4}"),
        ("diams", "\u{2666}"),
        ("divide", "\u{00F7}"),
        ("eacute", "\u{00E9}"),
        ("ecirc", "\u{00EA}"),
        ("egrave", "\u{00E8}"),
        ("empty", "\u{2205}"),
        ("emsp", "\u{2003}"),
        ("ensp", "\u{2002}"),
        ("epsilon", "\u{03B5}"),
        ("equiv", "\u{2261}"),
        ("eta", "\u{03B7}"),
        ("eth", "\u{00F0}"),
        ("euml", "\u{00EB}"),
        ("euro", "\u{20AC}"),
        ("exist", "\u{2203}"),
        ("fnof", "\u{0192}"),
        ("forall", "\u{2200}"),
        ("frac12", "\u{00BD}"),
        ("frac14", "\u{00BC}"),
        ("frac34", "\u{00BE}"),
        ("frasl", "\u{2044}"),
        ("gamma", "\u{03B3}"),
        ("ge", "\u{2265}"),
        ("gt", "\u{003E}"),
        ("hArr", "\u{21D4}"),
        ("harr", "\u{2194}"),
        ("hearts", "\u{2665}"),
        ("hellip", "\u{2026}"),
        ("iacute", "\u{00ED}"),
        ("icirc", "\u{00EE}"),
        ("iexcl", "\u{00A1}"),
        ("igrave", "\u{00EC}"),
        ("image", "\u{2111}"),
        ("infin", "\u{221E}"),
        ("int", "\u{222B}"),
        ("iota", "\u{03B9}"),
        ("iquest", "\u{00BF}"),
        ("isin", "\u{2208}"),
        ("iuml", "\u{00EF}"),
        ("kappa", "\u{03BA}"),
        ("lArr", "\u{21D0}"),
        ("lambda", "\u{03BB}"),
        ("lang", "\u{27E8}"),
        ("laquo", "\u{00AB}"),
        ("larr", "\u{2190}"),
        ("lceil", "\u{2308}"),
        ("ldquo", "\u{201C}"),
        ("le", "\u{2264}"),
        ("lfloor", "\u{230A}"),
        ("lowast", "\u{2217}"),
        ("loz", "\u{25CA}"),
        ("lrm", "\u{200E}"),
        ("lsaquo", "\u{2039}"),
        ("lsquo", "\u{2018}"),
        ("lt", "\u{003C}"),
        ("macr", "\u{00AF}"),
        ("mdash", "\u{2014}"),
        ("micro", "\u{00B5}"),
        ("middot", "\u{00B7}"),
        ("minus", "\u{2212}"),
        ("mu", "\u{03BC}"),
        ("nabla", "\u{2207}"),
        ("nbsp", "\u{00A0}"),
        ("ndash", "\u{2013}"),
        ("ne", "\u{2260}"),
        ("ni", "\u{220B}"),
        ("not", "\u{00AC}"),
        ("notin", "\u{2209}"),
        ("nsub", "\u{2284}"),
        ("ntilde", "\u{00F1}"),
        ("nu", "\u{03BD}"),
        ("oacute", "\u{00F3}"),
        ("ocirc", "\u{00F4}"),
        ("oelig", "\u{0153}"),
        ("ograve", "\u{00F2}"),
        ("oline", "\u{203E}"),
        ("omega", "\u{03C9}"),
        ("omicron", "\u{03BF}"),
        ("oplus", "\u{2295}"),
        ("or", "\u{2228}"),
        ("ordf", "\u{00AA}"),
        ("ordm", "\u{00BA}"),
        ("oslash", "\u{00F8}"),
        ("otilde", "\u{00F5}"),
        ("otimes", "\u{2297}"),
        ("ouml", "\u{00F6}"),
        ("para", "\u{00B6}"),
        ("part", "\u{2202}"),
        ("permil", "\u{2030}"),
        ("perp", "\u{22A5}"),
        ("phi", "\u{03C6}"),
        ("pi", "\u{03C0}"),
        ("piv", "\u{03D6}"),
        ("plusmn", "\u{00B1}"),
        ("pound", "\u{00A3}"),
        ("prime", "\u{2032}"),
        ("prod", "\u{220F}"),
        ("prop", "\u{221D}"),
        ("psi", "\u{03C8}"),
        ("quot", "\u{0022}"),
        ("rArr", "\u{21D2}"),
        ("radic", "\u{221A}"),
        ("rang", "\u{27E9}"),
        ("raquo", "\u{00BB}"),
        ("rarr", "\u{2192}"),
        ("rceil", "\u{2309}"),
        ("rdquo", "\u{201D}"),
        ("real", "\u{211C}"),
        ("reg", "\u{00AE}"),
        ("rfloor", "\u{230B}"),
        ("rho", "\u{03C1}"),
        ("rlm", "\u{200F}"),
        ("rsaquo", "\u{203A}"),
        ("rsquo", "\u{2019}"),
        ("sbquo", "\u{201A}"),
        ("scaron", "\u{0161}"),
        ("sdot", "\u{22C5}"),
        ("sect", "\u{00A7}"),
        ("shy", "\u{00AD}"),
        ("sigma", "\u{03C3}"),
        ("sigmaf", "\u{03C2}"),
        ("sim", "\u{223C}"),
        ("spades", "\u{2660}"),
        ("sub", "\u{2282}"),
        ("sube", "\u{2286}"),
        ("sum", "\u{2211}"),
        ("sup", "\u{2283}"),
        ("sup1", "\u{00B9}"),
        ("sup2", "\u{00B2}"),
        ("sup3", "\u{00B3}"),
        ("supe", "\u{2287}"),
        ("szlig", "\u{00DF}"),
        ("tau", "\u{03C4}"),
        ("there4", "\u{2234}"),
        ("theta", "\u{03B8}"),
        ("thetasym", "\u{03D1}"),
        ("thinsp", "\u{2009}"),
        ("thorn", "\u{00FE}"),
        ("tilde", "\u{02DC}"),
        ("times", "\u{00D7}"),
        ("trade", "\u{2122}"),
        ("uArr", "\u{21D1}"),
        ("uacute", "\u{00FA}"),
        ("uarr", "\u{2191}"),
        ("ucirc", "\u{00FB}"),
        ("ugrave", "\u{00F9}"),
        ("uml", "\u{00A8}"),
        ("upsih", "\u{03D2}"),
        ("upsilon", "\u{03C5}"),
        ("uuml", "\u{00FC}"),
        ("weierp", "\u{2118}"),
        ("xi", "\u{03BE}"),
        ("yacute", "\u{00FD}"),
        ("yen", "\u{00A5}"),
        ("yuml", "\u{00FF}"),
        ("zeta", "\u{03B6}"),
        ("zwj", "\u{200D}"),
        ("zwnj", "\u{200C}"),
    ]

    func testAllHTML4NamesDecodeAsInABrowser() throws {
        for (name, expected) in Self.html4Names {
            let input = "&" + name + ";"
            XCTAssertEqual(try text(input), expected, "&" + name + ";")
        }
    }

    func testNumericReferencesWithoutASemicolonDecodeAsInABrowser() throws {
        XCTAssertEqual(try text("&#233; &#233 &#xE9; &#xe9 &#X1F44D"), "é é é é \u{1F44D}")
        XCTAssertEqual(try text("&#0; &#x0; &#x110000;"), "\u{FFFD} \u{FFFD} \u{FFFD}")
        XCTAssertEqual(try text("a&#x41=b"), "aA=b")
    }

    func testWindows1252RangeDecodesAsInABrowser() throws {
        let expected = ["\u{20AC}", "\u{81}", "\u{201A}", "\u{192}", "\u{201E}", "\u{2026}", "\u{2020}", "\u{2021}",
                        "\u{2C6}", "\u{2030}", "\u{160}", "\u{2039}", "\u{152}", "\u{8D}", "\u{17D}", "\u{8F}",
                        "\u{90}", "\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}", "\u{2022}", "\u{2013}", "\u{2014}",
                        "\u{2DC}", "\u{2122}", "\u{161}", "\u{203A}", "\u{153}", "\u{9D}", "\u{17E}", "\u{178}"]
        for (offset, scalar) in expected.enumerated() {
            let code = 0x80 + offset
            XCTAssertEqual(try text("&#\(code);"), scalar, "&#\(code);")
            XCTAssertEqual(try text("&#\(code)"), scalar, "&#\(code) without a semicolon")
        }
    }

    func testQueryParameterNamedReferenceStaysIntactInAnAttribute() throws {
        let intact = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<a href=\"http://e.com/x?a=1&copy=2\">x</a>".utf8), sanitized: false))
        XCTAssertEqual(intact.text, "x")
        XCTAssertEqual(intact.runs.first?.link, "http://e.com/x?a=1&copy=2")
        let decoded = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<a href=\"http://e.com/?a=1&amp;b&copy;\">c</a>".utf8), sanitized: false))
        XCTAssertEqual(decoded.runs.first?.link, "http://e.com/?a=1&b\u{a9}")
    }

    func testConditionalCommentsDeclarationsAndMalformedComments() throws {
        XCTAssertEqual(try text("a<!-- comment -->b"), "ab")
        XCTAssertEqual(try text("a<!-->b"), "ab")
        XCTAssertEqual(try text("a<!--->b"), "ab")
        XCTAssertEqual(try text("a<!-- --!>b"), "ab")
        XCTAssertEqual(try text("a<!DOCTYPE html>b"), "ab")
        XCTAssertEqual(try text("<![if !supportLists]>a<![endif]>"), "a")
        XCTAssertEqual(try text("<![if !IE]>b<![endif]>"), "b")
        XCTAssertEqual(try text("<?xml:namespace prefix = v ns = \"urn:schemas-microsoft-com:office:office\" />c"), "c")
        XCTAssertEqual(try text("<?processing instructions end?>d"), "d")
    }

    func testEveryBrIsALineBreak() throws {
        XCTAssertEqual(try text("a<br>b"), "a\nb")
        XCTAssertEqual(try text("a<Br>b"), "a\nb")
        XCTAssertEqual(try text("a<br >b"), "a\nb")
        XCTAssertEqual(try text("a<br/>b"), "a\nb")
        XCTAssertEqual(try text("a<br><br>b"), "a\n\nb")
    }
}
