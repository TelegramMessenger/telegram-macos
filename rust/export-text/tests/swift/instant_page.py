import os
import pathlib
import random
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[4]
SOURCES = ROOT / "packages/ChatExportUI/Sources/ChatExport"
STUB = r"""
import Foundation
struct MediaId { let id: Int64 = 0 }
struct PixelDimensions {}
struct Button { let text: RichText }
indirect enum RichText {
    case empty, plain(String), bold(RichText), italic(RichText), underline(RichText), strikethrough(RichText), fixed(RichText)
    case url(text: RichText, url: String, webpageId: MediaId?), email(text: RichText, email: String), concat([RichText])
    case `subscript`(RichText), superscript(RichText), marked(RichText), phone(text: RichText, phone: String)
    case image(id: MediaId, dimensions: PixelDimensions), anchor(text: RichText, name: String), formula(latex: String)
    case textCustomEmoji(fileId: Int64, alt: String), textAutoEmail(text: RichText), textAutoPhone(text: RichText), textAutoUrl(text: RichText)
    case textBankCard(text: RichText), textTonAddress(text: RichText), textBotCommand(text: RichText), textCashtag(text: RichText)
    case textHashtag(text: RichText), textMention(text: RichText), textMentionName(text: RichText, peerId: Int64), textSpoiler(text: RichText)
    case textDate(text: RichText, date: Int32, format: Int32?), textButton(Button)
    var plainText: String {
        switch self {
        case .empty, .image: return ""
        case let .plain(string), let .formula(string), let .textCustomEmoji(_, string): return string
        case let .bold(t), let .italic(t), let .underline(t), let .strikethrough(t), let .fixed(t), let .subscript(t), let .superscript(t), let .marked(t): return t.plainText
        case let .url(t, _, _), let .email(t, _), let .phone(t, _), let .anchor(t, _), let .textAutoEmail(t), let .textAutoPhone(t), let .textAutoUrl(t): return t.plainText
        case let .textBankCard(t), let .textTonAddress(t), let .textBotCommand(t), let .textCashtag(t), let .textHashtag(t), let .textMention(t), let .textMentionName(t, _), let .textSpoiler(t), let .textDate(t, _, _): return t.plainText
        case let .textButton(button): return button.text.plainText
        case let .concat(texts):
            var string = ""
            for text in texts { string += text.plainText }
            return string
        }
    }
}
struct InstantPageCaption { let text: RichText, credit: RichText }
struct InstantPageTableCell { let text: RichText?, header: Bool, colspan: Int32, rowspan: Int32 }
struct InstantPageTableRow { let cells: [InstantPageTableCell] }
struct InstantPageRelatedArticle { let url: String, title: String? }
indirect enum InstantPageListItem {
    case unknown, text(RichText, String?, Bool?), blocks([InstantPageBlock], String?, Bool?)
    var num: String? { switch self { case .unknown: return nil; case let .text(_, n, _), let .blocks(_, n, _): return n } }
    var checked: Bool? { switch self { case .unknown: return nil; case let .text(_, _, c), let .blocks(_, _, c): return c } }
}
indirect enum InstantPageBlock {
    case unsupported, title(RichText), subtitle(RichText), authorDate(author: RichText, date: Int32), header(RichText), subheader(RichText)
    case heading(text: RichText, level: Int32), formula(latex: String), paragraph(RichText), preformatted(text: RichText, language: String?)
    case footer(RichText), thinking(RichText), kicker(RichText), divider, list(items: [InstantPageListItem], ordered: Bool)
    case blockQuote(blocks: [InstantPageBlock], caption: RichText, collapsed: Bool?), pullQuote(text: RichText, caption: RichText)
    case image(id: MediaId, caption: InstantPageCaption, url: String?, webpageId: MediaId?, spoiler: Bool)
    case video(id: MediaId, caption: InstantPageCaption, autoplay: Bool, loop: Bool, spoiler: Bool)
    case audio(id: MediaId, caption: InstantPageCaption), document(id: MediaId, caption: InstantPageCaption)
    case map(latitude: Double, longitude: Double, zoom: Int32, dimensions: PixelDimensions, caption: InstantPageCaption)
    case cover(InstantPageBlock), collage(items: [InstantPageBlock], caption: InstantPageCaption), slideshow(items: [InstantPageBlock], caption: InstantPageCaption)
    case webEmbed(url: String?, html: String?, dimensions: PixelDimensions?, caption: InstantPageCaption, stretchToWidth: Bool, allowScrolling: Bool, coverId: MediaId?)
    case postEmbed(url: String, webpageId: MediaId?, avatarId: MediaId?, author: String, date: Int32, blocks: [InstantPageBlock], caption: InstantPageCaption)
    case table(title: RichText, rows: [InstantPageTableRow], bordered: Bool, striped: Bool, isRtl: Bool)
    case details(title: RichText, blocks: [InstantPageBlock], expanded: Bool), relatedArticles(title: RichText, articles: [InstantPageRelatedArticle])
}
struct InstantPage { let blocks: [InstantPageBlock], isComplete: Bool }
"""
DRIVER = r"""
import Foundation
struct Words {
    var rest: IndexingIterator<[Substring]>
    mutating func word() -> Substring { rest.next()! }
    mutating func number() -> Int { Int(word())! }
    mutating func text() -> String {
        let hex = Array(word().dropFirst().utf8)
        func digit(_ c: UInt8) -> UInt8 { c < 58 ? c - 48 : c - 87 }
        return String(decoding: stride(from: 0, to: hex.count, by: 2).map { digit(hex[$0]) << 4 | digit(hex[$0 + 1]) }, as: UTF8.self)
    }
    mutating func optional() -> String? { word() == "-" ? nil : text() }
    mutating func many<T>(_ one: (inout Words) -> T) -> [T] { (0..<number()).map { _ in one(&self) } }
    mutating func rich() -> RichText {
        switch word() {
        case "p": return .plain(text())
        case "s":
            let all: [(RichText) -> RichText] = [RichText.bold, RichText.italic, RichText.underline, RichText.strikethrough, RichText.fixed, RichText.subscript, RichText.superscript, RichText.marked, { .textSpoiler(text: $0) }]
            let make = all[number()]
            return make(rich())
        case "w":
            let k = number()
            let inner = rich()
            switch k {
            case 0: return .anchor(text: inner, name: "a")
            case 1: return .textBankCard(text: inner)
            case 2: return .textTonAddress(text: inner)
            case 3: return .textBotCommand(text: inner)
            case 4: return .textCashtag(text: inner)
            case 5: return .textHashtag(text: inner)
            case 6: return .textMention(text: inner)
            case 7: return .textMentionName(text: inner, peerId: 1)
            case 8: return .textDate(text: inner, date: 0, format: nil)
            default: return .textButton(Button(text: inner))
            }
        case "u": let t = rich(); return .url(text: t, url: text(), webpageId: nil)
        case "au": return .textAutoUrl(text: rich())
        case "m": let t = rich(); return .email(text: t, email: text())
        case "am": return .textAutoEmail(text: rich())
        case "h": let t = rich(); return .phone(text: t, phone: text())
        case "ah": return .textAutoPhone(text: rich())
        case "c": return .concat(many { $0.rich() })
        case "f": return .formula(latex: text())
        case "ce": return .textCustomEmoji(fileId: 1, alt: text())
        case "i": return .image(id: MediaId(), dimensions: PixelDimensions())
        default: return .empty
        }
    }
    mutating func caption() -> InstantPageCaption { let t = rich(); return InstantPageCaption(text: t, credit: rich()) }
    mutating func item() -> InstantPageListItem {
        let kind = word()
        if kind == "unknown" { return .unknown }
        let number = optional()
        let mark = word()
        let checked: Bool? = mark == "-" ? nil : mark == "1"
        if kind == "text" { return .text(rich(), number, checked) }
        return .blocks(many { $0.block() }, number, checked)
    }
    mutating func cell() -> InstantPageTableCell {
        let header = word() == "1"
        let colspan = Int32(number()), rowspan = Int32(number())
        let text: RichText? = word() == "1" ? rich() : nil
        return InstantPageTableCell(text: text, header: header, colspan: colspan, rowspan: rowspan)
    }
    mutating func block() -> InstantPageBlock {
        switch word() {
        case "title": return .title(rich())
        case "header": return .header(rich())
        case "sub": return number() == 0 ? .subheader(rich()) : .subtitle(rich())
        case "kicker": return .kicker(rich())
        case "heading": let level = Int32(number()); return .heading(text: rich(), level: level)
        case "paragraph": return .paragraph(rich())
        case "note":
            switch number() {
            case 0: return .thinking(rich())
            case 1: return .footer(rich())
            default: return .authorDate(author: rich(), date: 0)
            }
        case "pre": return .preformatted(text: rich(), language: nil)
        case "formula": return .formula(latex: text())
        case "divider": return .divider
        case "list": let ordered = word() == "1"; return .list(items: many { $0.item() }, ordered: ordered)
        case "quote": let caption = rich(); return .blockQuote(blocks: many { $0.block() }, caption: caption, collapsed: nil)
        case "pull": let t = rich(); return .pullQuote(text: t, caption: rich())
        case "table":
            let title = rich()
            return .table(title: title, rows: many { words in InstantPageTableRow(cells: words.many { $0.cell() }) }, bordered: false, striped: false, isRtl: false)
        case "expand":
            let expanded = word() == "1"
            let title = rich()
            return .details(title: title, blocks: many { $0.block() }, expanded: expanded)
        case "cover": return .cover(block())
        case "media":
            let k = number()
            let c = caption()
            switch k {
            case 0: return .image(id: MediaId(), caption: c, url: nil, webpageId: nil, spoiler: false)
            case 1: return .video(id: MediaId(), caption: c, autoplay: false, loop: false, spoiler: false)
            case 2: return .audio(id: MediaId(), caption: c)
            case 3: return .document(id: MediaId(), caption: c)
            default: return .map(latitude: 0, longitude: 0, zoom: 1, dimensions: PixelDimensions(), caption: c)
            }
        case "collage":
            let k = number()
            let c = caption()
            let items = many { $0.block() }
            return k == 0 ? .collage(items: items, caption: c) : .slideshow(items: items, caption: c)
        case "web": let url = optional(); return .webEmbed(url: url, html: nil, dimensions: nil, caption: caption(), stretchToWidth: false, allowScrolling: false, coverId: nil)
        case "post":
            let url = text(), author = text()
            let c = caption()
            return .postEmbed(url: url, webpageId: nil, avatarId: nil, author: author, date: 0, blocks: many { $0.block() }, caption: c)
        case "related":
            let title = rich()
            return .relatedArticles(title: title, articles: many { words in let url = words.text(); return InstantPageRelatedArticle(url: url, title: words.optional()) })
        default: return .unsupported
        }
    }
}
func hex(_ text: String) -> String {
    let digits = Array("0123456789abcdef".utf8)
    var out: [UInt8] = []
    for byte in text.utf8 { out.append(digits[Int(byte >> 4)]); out.append(digits[Int(byte & 15)]) }
    return String(decoding: out, as: UTF8.self)
}
func parse(_ line: String) -> (InstantPage, [String]) {
    var words = Words(rest: line.split(separator: " ").makeIterator())
    let complete = words.word() == "1"
    let replies = words.many { $0.text() }
    return (InstantPage(blocks: words.many { $0.block() }, isComplete: complete), replies)
}
if ProcessInfo.processInfo.environment["PAGES_TIME"] != nil {
    var pages: [InstantPage] = []
    while let line = readLine() { pages.append(parse(line).0) }
    var times: [Double] = []
    var total = 0
    for _ in 0..<15 {
        let start = DispatchTime.now().uptimeNanoseconds
        for page in pages { total &+= ChatExportHtmlWriter.renderInstantPage(page).utf8.count &+ ChatExportHtmlWriter.instantPageText(page).utf8.count }
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000 / Double(pages.count))
    }
    times.sort()
    print("swift \(times[7]) us per page, \(total / 15) bytes")
    exit(0)
}
while let line = readLine() {
    let (page, replies) = parse(line)
    var calls = 0
    let html = ChatExportHtmlWriter.renderInstantPage(page) { _ in
        calls += 1
        return calls <= replies.count ? replies[calls - 1] : ""
    }
    print("\(calls) .\(hex(html)) .\(hex(ChatExportHtmlWriter.instantPageText(page)))")
}
"""

# Combining marks that Foundation on Linux doesn't join to a line feed before them, unlike the crate's Unicode table.
NEWER_MARKS = """897 cc0 cc7 cc8 cca ccb 1715 1734 1acf 1ad0 1ad1 1ad2 1ad3 1ad4 1ad5 1ad6 1ad7 1ad8 1ad9 1ada
1adb 1adc 1add 1ae0 1ae1 1ae2 1ae3 1ae4 1ae5 1ae6 1ae7 1ae8 1ae9 1aea 1aeb 1b3b 1b3d 1b43 1b44 1baa
1bf2 1bf3 a953 a9c0 10d69 10d6a 10d6b 10d6c 10d6d 10efa 10efb 10efc 111c0 11235 1134d 113b8 113bb 113bc 113bd 113be
113bf 113c0 113c2 113c5 113c7 113c8 113c9 113ce 113cf 113d0 113d2 113e1 113e2 116b6 1171e 1193d 11b60 11b62 11b63 11b64
11b66 11f41 11f5a 1611e 1611f 16120 16121 16122 16123 16124 16125 16126 16127 16128 16129 1612d 1612e 1612f 16ff0 16ff1
1d166 1d16d 1e5ee 1e5ef 1e6e3 1e6e6 1e6ee 1e6ef 1e6f5"""

PIECES = ["a", "B", "word", " ", " ", "<", ">", "&", '"', "'", "\n", "\r\n", "\r", "\t", ":", "/", "?", "#", ".", "+", "-", "@",
          "http", "https://", "HTTP:", "javascript:", "mailto:", "tel:", "tg://", "://", "привет", "🎉", "\u0301", "\u200d", "\u2028", "Ω", "1", "7"]


def text(rng, most=6):
    return "x" + "".join(rng.choice(PIECES) for _ in range(rng.randrange(most))).encode().hex()


def optional(rng, value):
    return f"+ {value}" if rng.random() < 0.6 else "-"


def rich(rng, depth=0):
    kinds = ["p", "p", "p", "p", "f", "ce", "i", "e"]
    if depth < 3:
        kinds += ["s", "s", "w", "u", "au", "m", "am", "h", "ah", "c", "c"]
    kind = rng.choice(kinds)
    if kind in ("p", "f", "ce"):
        return f"{kind} {text(rng)}"
    if kind in ("i", "e"):
        return kind
    if kind in ("s", "w"):
        return f"{kind} {rng.randrange(9 if kind == 's' else 10)} {rich(rng, depth + 1)}"
    if kind in ("u", "m", "h"):
        return f"{kind} {rich(rng, depth + 1)} {text(rng)}"
    if kind == "c":
        return many(rng, lambda r: rich(r, depth + 1), 4, "c ")
    return f"{kind} {rich(rng, depth + 1)}"


def many(rng, one, most, head=""):
    items = [one(rng) for _ in range(rng.randrange(most))]
    return head + " ".join([str(len(items)), *items])


def caption(rng):
    return f"{rich(rng, 1)} {rich(rng, 1)}"


def item(rng, depth):
    kind = rng.choice(["text", "text", "blocks", "unknown"]) if depth < 3 else "text"
    if kind == "unknown":
        return kind
    number = "-" if rng.random() < 0.5 else "+ x" + rng.choice(["", "1", "+5", "-3", " 2", "07", "2147483648", "x", "IV"]).encode().hex()
    body = rich(rng, 1) if kind == "text" else many(rng, lambda r: block(r, depth + 1), 3)
    return f"{kind} {number} {rng.choice('-01')} {body}"


def cell(rng):
    body = f"1 {rich(rng, 1)}" if rng.random() < 0.8 else "0"
    return f"{rng.choice('01')} {rng.randrange(-1, 4)} {rng.randrange(-1, 4)} {body}"


def block(rng, depth=0):
    kinds = ["title", "header", "sub", "kicker", "heading", "paragraph", "paragraph", "note", "pre", "formula", "divider",
             "media", "web", "related", "pull", "table", "other"]
    if depth < 3:
        kinds += ["list", "list", "quote", "expand", "cover", "collage", "post"]
    kind = rng.choice(kinds)
    inner = lambda r: block(r, depth + 1)
    if kind in ("title", "header", "kicker", "paragraph", "pre"):
        return f"{kind} {rich(rng)}"
    if kind == "sub":
        return f"sub {rng.randrange(2)} {rich(rng)}"
    if kind == "note":
        return f"note {rng.randrange(3)} {rich(rng)}"
    if kind == "heading":
        return f"heading {rng.randrange(-2, 10)} {rich(rng)}"
    if kind == "formula":
        return f"formula {text(rng)}"
    if kind == "list":
        return f"list {rng.choice('01')} {many(rng, lambda r: item(r, depth), 4)}"
    if kind == "quote":
        return f"quote {rich(rng, 1)} {many(rng, inner, 3)}"
    if kind == "pull":
        return f"pull {rich(rng)} {rich(rng)}"
    if kind == "table":
        return f"table {rich(rng)} {many(rng, lambda r: many(r, cell, 4), 4)}"
    if kind == "expand":
        return f"expand {rng.choice('01')} {rich(rng, 1)} {many(rng, inner, 3)}"
    if kind == "cover":
        return f"cover {inner(rng)}"
    if kind == "media":
        return f"media {rng.randrange(5)} {caption(rng)}"
    if kind == "collage":
        return f"collage {rng.randrange(2)} {caption(rng)} {many(rng, inner, 3)}"
    if kind == "web":
        return f"web {optional(rng, text(rng))} {caption(rng)}"
    if kind == "post":
        return f"post {text(rng)} {text(rng)} {caption(rng)} {many(rng, inner, 3)}"
    if kind == "related":
        return f"related {rich(rng, 1)} {many(rng, lambda r: f'{text(r)} {optional(r, text(r))}', 3)}"
    return kind


def case(rng):
    replies = many(rng, lambda r: text(r), 3)
    return f"{rng.choice('01')} {replies} {many(rng, block, 4)}"


def ordinary(rng):
    words = ["the", "release", "is", "ready", "and", "people", "can", "read", "it", "today", "в", "новой", "версии", "R&D", "<b>"]
    def sentence():
        return "p x" + " ".join(rng.choice(words) for _ in range(rng.randrange(8, 30))).encode().hex()
    def para():
        return f"paragraph c 3 {sentence()} s 0 {sentence()} u {sentence()} x" + "https://telegram.org/blog".encode().hex()
    items = " ".join(f"text - - {sentence()}" for _ in range(5))
    cells = " ".join(f"0 1 1 1 {sentence()}" for _ in range(3))
    blocks = [f"title {sentence()}", *[para() for _ in range(8)], f"list 0 5 {items}", f"table {sentence()} 3 " + " ".join(f"3 {cells}" for _ in range(3))]
    return f"1 0 {len(blocks)} " + " ".join(blocks)


def cut(source, start, end):
    return source[source.index(start):source.index(end)]


def build(folder):
    writer = (SOURCES / "ChatExportHtmlWriter.swift").read_text()
    assets = (SOURCES / "ChatExportHtmlAssets.swift").read_text()
    escaping = cut(assets, "    static func escape(_", "    static func userpicHtml")
    swift = (STUB + "enum ExportHTMLAssets {\n" + escaping + "}\nenum ChatExportHtmlWriter {\n"
             + cut(writer, "    static func renderInstantPage(_ page: InstantPage) ->", "    static func renderEntities(")
             + cut(writer, "    private static func hasScheme", "    // MARK: - IO") + "}\n")
    (folder / "app.swift").write_text(swift)
    (folder / "main.swift").write_text(DRIVER)
    subprocess.run(["swiftc", "-O", "-o", folder / "swift", folder / "app.swift", folder / "main.swift"], check=True)
    subprocess.run(["cargo", "build", "--offline", "--release", "-p", "telegram-export-text", "--example", "instant_pages"],
                   cwd=ROOT / "rust", check=True)
    target = pathlib.Path(os.environ.get("CARGO_TARGET_DIR", ROOT / "rust/target"))
    return folder / "swift", target / "release/examples/instant_pages"


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 100000
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    rng = random.Random(seed)
    with tempfile.TemporaryDirectory() as folder:
        swift, rust = build(pathlib.Path(folder))
        differences = answers = 0
        if os.environ.get("PAGES_TIME"):
            data = "".join(ordinary(rng) + "\n" for _ in range(200))
            for program in (swift, rust):
                print(subprocess.run([program], input=data, capture_output=True, text=True, check=True).stdout.strip())
            return 0
        recorded = []
        scalars = [n for n in range(0x110000) if not 0xD800 <= n < 0xE000]
        sweep = [f"1 0 1 paragraph p x{('a' + chr(10) + chr(n) + 'b' + chr(n) + chr(10) + 'c').encode().hex()}" for n in scalars]
        total = count + len(sweep)
        sweep_set, odd = set(sweep), 0
        newer = {int(code, 16) for code in NEWER_MARKS.split()}
        for start in range(0, total, 20000):
            cases = [case(rng) for _ in range(max(0, min(20000, count - start)))] + sweep[max(0, start - count):max(0, start + 20000 - count)]
            data = "".join(line + "\n" for line in cases)
            a = subprocess.run([swift], input=data, capture_output=True, text=True, check=True).stdout.splitlines()
            b = subprocess.run([rust], input=data, capture_output=True, text=True, check=True).stdout.splitlines()
            answers += min(len(a), len(b))
            for line, x, y in zip(cases, a, b):
                if x != y:
                    if line in sweep_set and ord(bytes.fromhex(line.split()[-1][1:]).decode()[2]) in newer:
                        odd += 1
                        continue
                    differences += 1
                    if differences <= 3:
                        print(f"case {line}\n  swift {x}\n  rust  {y}")
            if not recorded:
                recorded = [f"{line}\t{x}\n" for line, x in zip(cases, a) if len(line) < 400][:400]
    print(f"seed {seed}: {count} random pages and {len(sweep)} pages with every scalar, {answers} answers, {differences} differences, {odd} known ones at newer combining marks")
    if len(sys.argv) > 3:
        pathlib.Path(sys.argv[3]).write_text("".join(recorded))
    return int(bool(differences) or answers != total)


if __name__ == "__main__":
    raise SystemExit(main())
