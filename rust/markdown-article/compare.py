import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys

crate = Path(__file__).resolve().parent
repository = crate.parents[1]
documents = "packages/DocumentXPC/Sources/"
pages = "packages/InstantPageRendering/Sources/InstantPageCore/"
suffix = ".exe" if os.name == "nt" else ""

folders = {
    "DocumentRecords": documents + "DocumentRecords",
    "DocumentMessages": documents + "DocumentMessages",
}
files = {
    "DocumentTextCore": [
        documents + "DocumentTextCore/" + name + ".swift"
        for name in ["DocumentTextBorder", "DocumentMarkdownPreparation", "DocumentMarkdownReader"]
    ],
    "DocumentXPC": [
        documents + "DocumentXPC/" + name + ".swift"
        for name in ["DocumentMarkdownWire", "DocumentPreparedMarkdown", "DocumentFormulaRaster", "DocumentPreparedMarkdownWire"]
    ],
    "InstantPageCore": [pages + "Article/MarkdownArticle.swift", pages + "MarkdownAnchors.swift"],
}

package = f"""// swift-tools-version:5.9
import PackageDescription

let rust = Target.Dependency.product(name: "TelegramRust", package: "TelegramRust")
let package = Package(name: "Reference", platforms: [.macOS("15.0")], dependencies: [
    .package(name: "TelegramRust", path: "{(repository / "packages/TelegramRust").as_posix()}")
], targets: [
    .target(name: "Postbox"),
    .target(name: "TextDetection"),
    .target(name: "TelegramCore", dependencies: ["Postbox"]),
    .target(name: "TelegramMediaResources", dependencies: ["TelegramCore"]),
    .target(name: "DocumentRecords", dependencies: [rust]),
    .target(name: "DocumentMessages", dependencies: ["DocumentRecords"]),
    .target(name: "DocumentTextCore", dependencies: ["DocumentRecords", "TextDetection", rust]),
    .target(name: "DocumentXPC", dependencies: ["DocumentRecords", "DocumentMessages"]),
    .target(name: "InstantPageCore", dependencies: ["DocumentRecords", "Postbox", "TelegramCore", "TelegramMediaResources"]),
    .executableTarget(name: "Reference", dependencies: ["DocumentTextCore", "DocumentXPC", "InstantPageCore"])
])
"""

stubs = {
    "Postbox": """
public protocol Media: AnyObject {}
public struct MediaId: Hashable {
    public let namespace: Int32, id: Int64
    public init(namespace: Int32, id: Int64) { (self.namespace, self.id) = (namespace, id) }
}
""",
    "TextDetection": """
public struct DetectedLink { public let range: Range<Int>, url: String? }
public enum TextDetector { public static func links(in text: String) -> [DetectedLink] { [] } }
""",
    "TelegramMediaResources": """
import TelegramCore

public final class InstantPageExternalMediaResource: TelegramMediaResource { public init(url: String) {} }
""",
    "TelegramCore": """
import Foundation
import Postbox

public indirect enum RichText: Equatable {
    case empty
    case plain(String)
    case bold(RichText), italic(RichText), underline(RichText), strikethrough(RichText), fixed(RichText)
    case `subscript`(RichText), superscript(RichText), marked(RichText)
    case url(text: RichText, url: String, webpageId: MediaId?)
    case concat([RichText])
    case image(id: MediaId, dimensions: PixelDimensions)
    case email(text: RichText, email: String), phone(text: RichText, phone: String), anchor(text: RichText, name: String)
    case textAutoEmail(text: RichText), textAutoPhone(text: RichText), textAutoUrl(text: RichText), textBankCard(text: RichText)
    case textTonAddress(text: RichText), textBotCommand(text: RichText), textCashtag(text: RichText), textHashtag(text: RichText)
    case textMention(text: RichText), textMentionName(text: RichText, peerId: Int64), textSpoiler(text: RichText)
    case textDate(text: RichText, date: Int32, format: Int?)
    case textCustomEmoji(fileId: Int64, alt: String), formula(latex: String), textButton(Int)

    public var plainText: String { plainText(image: "") }

    public func plainText(image: String) -> String {
        switch self {
        case .empty: return ""
        case .image: return image
        case let .plain(text): return text
        case let .concat(texts): return texts.map { $0.plainText(image: image) }.joined()
        case let .url(text, _, _): return text.plainText(image: image)
        case let .bold(text), let .italic(text), let .underline(text), let .strikethrough(text): return text.plainText(image: image)
        case let .fixed(text), let .subscript(text), let .superscript(text), let .marked(text): return text.plainText(image: image)
        default: fatalError()
        }
    }
}

public indirect enum InstantPageBlock: Equatable {
    case title(RichText), header(RichText), subheader(RichText), paragraph(RichText)
    case formula(latex: String)
    case details(title: RichText, blocks: [InstantPageBlock], expanded: Bool)
    case heading(text: RichText, level: Int32)
    case preformatted(text: RichText, language: String?)
    case divider
    case anchor(String)
    case list(items: [InstantPageListItem], ordered: Bool)
    case blockQuote(blocks: [InstantPageBlock], caption: RichText, collapsed: Bool?)
    case table(title: RichText, rows: [InstantPageTableRow], bordered: Bool, striped: Bool, compact: Bool)
    case image(id: MediaId, caption: InstantPageCaption, url: String?, webpageId: MediaId?, spoiler: Bool)
}

public indirect enum InstantPageListItem: Equatable {
    case unknown
    case text(RichText, String?, Bool?)
    case blocks([InstantPageBlock], String?, Bool?)
}

public final class InstantPageCaption: Equatable {
    public let text: RichText, credit: RichText
    public init(text: RichText, credit: RichText) { (self.text, self.credit) = (text, credit) }
    public static func == (a: InstantPageCaption, b: InstantPageCaption) -> Bool { a.text == b.text && a.credit == b.credit }
}

public final class InstantPageTableCell: Equatable {
    public let text: RichText?, header: Bool, alignment: TableHorizontalAlignment
    public init(text: RichText?, header: Bool, alignment: TableHorizontalAlignment, verticalAlignment: TableVerticalAlignment, colspan: Int32, rowspan: Int32) {
        (self.text, self.header, self.alignment) = (text, header, alignment)
        precondition(verticalAlignment == .top && colspan == 1 && rowspan == 1)
    }
    public static func == (a: InstantPageTableCell, b: InstantPageTableCell) -> Bool { (a.text, a.header, a.alignment) == (b.text, b.header, b.alignment) }
}

public final class InstantPageTableRow: Equatable {
    public let cells: [InstantPageTableCell]
    public init(cells: [InstantPageTableCell]) { self.cells = cells }
    public static func == (a: InstantPageTableRow, b: InstantPageTableRow) -> Bool { a.cells == b.cells }
}

public enum TableHorizontalAlignment: Int32 { case left, center, right }
public enum TableVerticalAlignment: Int32 { case top, middle, bottom }

public struct PixelDimensions: Equatable {
    public let width: Int32, height: Int32
    public init(width: Int32, height: Int32) { (self.width, self.height) = (width, height) }
}

public enum Namespaces { public enum Media { public static let CloudImage: Int32 = 0, CloudFile: Int32 = 2, LocalImage: Int32 = 5, LocalWebpage: Int32 = 7 } }
public protocol TelegramMediaResource: AnyObject {}
public final class LocalFileMediaResource: TelegramMediaResource { public init(fileId: Int64, size: Int64? = nil, isSecretRelated: Bool = false) {} }
public struct TelegramMediaImageRepresentation { public init(dimensions: PixelDimensions, resource: TelegramMediaResource, progressiveSizes: [Int32], immediateThumbnailData: Data?) {} }

public final class TelegramMediaImage: Media {
    public struct Flags: OptionSet { public let rawValue: Int32; public init(rawValue: Int32) { self.rawValue = rawValue } }
    public init(imageId: MediaId, representations: [TelegramMediaImageRepresentation], immediateThumbnailData: Data?, reference: Int?, partialReference: Int?, flags: Flags) {}
}

public final class TelegramMediaFile: Media {
    public let fileId = MediaId(namespace: 0, id: 1), fileName: String? = nil
    public init() {}
}

public enum EngineMedia { case other(Media); public init(_ media: Media) { self = .other(media) } }
public final class InstantPage {
    public let blocks: [InstantPageBlock], media: [MediaId: EngineMedia]
    public init(blocks: [InstantPageBlock], media: [MediaId: EngineMedia], isComplete: Bool, rtl: Bool, url: String, views: Int32?) { (self.blocks, self.media) = (blocks, media) }
}

public final class TelegramMediaWebpageLoadedContent {
    public let title: String?, text: String?
    public init(url: String, displayUrl: String, hash: Int32, type: String?, websiteName: String?, title: String?, text: String?, embedUrl: String?, embedType: String?, embedSize: PixelDimensions?, duration: Int?, author: String?, isMediaLargeByDefault: Bool?, imageIsVideoCover: Bool, image: TelegramMediaImage?, file: TelegramMediaFile?, story: Int?, attributes: [Int], instantPage: InstantPage?) { (self.title, self.text) = (title, text) }
}

public enum TelegramMediaWebpageContent { case Loaded(TelegramMediaWebpageLoadedContent) }
public final class TelegramMediaWebpage: Media { public let content: TelegramMediaWebpageContent; public init(webpageId: MediaId, content: TelegramMediaWebpageContent) { self.content = content } }
""",
}

additions = {
    "DocumentXPC": """
import DocumentRecords
import Foundation

public func preparedMarkdown(_ data: Data) -> DocumentPreparedMarkdown? { DocumentPreparedMarkdownWire.decode(data) }
public func preparedMessage(_ value: DocumentPreparedMarkdown) -> Data? { DocumentPreparedMarkdownWire.encode(value) }
""",
    "InstantPageCore": r"""
public let markdownTaskListUncheckedNumber = "\u{001f}tg-md-task:unchecked"
public let markdownTaskListCheckedNumber = "\u{001f}tg-md-task:checked"
""",
}

reference = r"""import DocumentRecords
import DocumentTextCore
import DocumentXPC
import Foundation
import InstantPageCore
import Postbox
import TelegramCore

struct Dump {
    var bytes: [UInt8] = []

    mutating func count(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { bytes += $0 } }
    mutating func string(_ text: String) { count(text.utf8.count); bytes += Array(text.utf8) }
    mutating func optional(_ text: String?) { bytes.append(text == nil ? 0 : 1); if let text { string(text) } }
    mutating func text(_ kind: UInt8, _ text: RichText) { bytes.append(kind); self.text(text) }

    mutating func text(_ value: RichText) {
        switch value {
        case .empty: bytes.append(0)
        case let .plain(words): bytes.append(1); string(words)
        case let .bold(inner): text(2, inner)
        case let .italic(inner): text(3, inner)
        case let .underline(inner): text(4, inner)
        case let .strikethrough(inner): text(5, inner)
        case let .fixed(inner): text(6, inner)
        case let .subscript(inner): text(7, inner)
        case let .superscript(inner): text(8, inner)
        case let .marked(inner): text(9, inner)
        case let .url(inner, link, _): bytes.append(10); string(link); text(inner)
        case let .concat(texts): bytes.append(11); count(texts.count); for inner in texts { text(inner) }
        case let .image(id, size): bytes.append(12); for number in [Int(id.id), Int(size.width), Int(size.height)] { count(number) }
        default: fatalError()
        }
    }

    mutating func blocks(_ blocks: [InstantPageBlock]) { count(blocks.count); for item in blocks { block(item) } }

    mutating func label(_ kind: UInt8, _ number: String?, _ isDone: Bool?) {
        bytes.append(kind)
        optional(number)
        bytes.append(isDone.map { $0 ? 2 : 1 } ?? 0)
    }

    mutating func block(_ value: InstantPageBlock) {
        switch value {
        case let .title(words): text(0, words)
        case let .header(words): text(1, words)
        case let .heading(words, level): bytes += [2, UInt8(level)]; text(words)
        case let .paragraph(words): text(3, words)
        case let .preformatted(words, language): bytes.append(4); optional(language); text(words)
        case .divider: bytes.append(5)
        case let .anchor(name): bytes.append(6); string(name)
        case let .blockQuote(quoted, _, _): bytes.append(7); blocks(quoted)
        case let .list(items, isOrdered):
            bytes += [8, isOrdered ? 1 : 0]
            count(items.count)
            for item in items {
                switch item {
                case let .text(words, number, isDone): label(0, number, isDone); text(words)
                case let .blocks(inner, number, isDone): label(1, number, isDone); blocks(inner)
                case .unknown: fatalError()
                }
            }
        case let .table(_, rows, _, _, _):
            bytes.append(9)
            count(rows.count)
            for row in rows {
                count(row.cells.count)
                for cell in row.cells { text((cell.header ? 4 : 0) | UInt8(cell.alignment.rawValue), cell.text!) }
            }
        case let .image(id, _, _, _, _): bytes.append(10); count(Int(id.id))
        default: fatalError()
        }
    }
}

struct Reader {
    let bytes: [UInt8]
    var place = 0, sizes: [PixelDimensions] = [], links: [String] = []

    init(_ data: Data) { bytes = Array(data) }

    mutating func byte() -> UInt8 { place += 1; return bytes[place - 1] }
    mutating func count() -> Int { (0 ..< 4).reduce(0) { $0 | Int(byte()) << (8 * $1) } }
    mutating func number() -> Double { Double(bitPattern: UInt64(count()) | UInt64(count()) << 32) }
    mutating func string() -> String { let count = count(); place += count; return String(decoding: bytes[place - count ..< place], as: UTF8.self) }
    mutating func optional() -> String? { byte() == 0 ? nil : string() }

    mutating func many<T>(_ read: (inout Self) -> T) -> [T] {
        let count = count()
        var items: [T] = []
        items.reserveCapacity(count)
        for _ in 0 ..< count { items.append(read(&self)) }
        return items
    }

    mutating func article() -> [InstantPageBlock] {
        _ = (optional(), optional())
        links = many { $0.string() }
        sizes = many { reader in
            _ = (reader.string(), reader.count(), reader.count(), reader.count(), reader.count())
            let size = PixelDimensions(width: Int32(reader.number().rounded(.up)), height: Int32(reader.number().rounded(.up)))
            _ = (reader.number(), reader.number(), reader.number())
            return size
        }
        return many { $0.block() }
    }

    mutating func piece() -> RichText {
        let flags = byte(), tags = (0 ..< byte()).map { _ in byte() }
        let link = flags & 16 != 0 ? links[count()] : nil
        var text: RichText
        if flags & 32 != 0 {
            let index = count()
            text = .image(id: MediaId(namespace: 5, id: Int64(index + 1)), dimensions: sizes[index])
        } else {
            text = .plain(string())
        }
        if flags & 1 != 0 { text = .bold(text) }
        if flags & 2 != 0 { text = .italic(text) }
        if flags & 4 != 0 { text = .strikethrough(text) }
        if flags & 8 != 0 { text = .fixed(text) }
        if let link { text = .url(text: text, url: link, webpageId: nil) }
        for tag in tags { text = tag == 0 ? .underline(text) : tag == 1 ? .subscript(text) : tag == 2 ? .superscript(text) : .marked(text) }
        return text
    }

    mutating func text() -> RichText {
        let pieces = many { $0.piece() }
        return pieces.isEmpty ? .empty : pieces.count == 1 ? pieces[0] : .concat(pieces)
    }

    mutating func item() -> InstantPageListItem {
        let label = byte(), isDone = label < 2 ? nil : label == 3
        let number = label == 1 ? String(count()) : isDone.map { $0 ? markdownTaskListCheckedNumber : markdownTaskListUncheckedNumber }
        return byte() == 0 ? .text(text(), number, isDone) : .blocks(many { $0.block() }, number, isDone)
    }

    mutating func row() -> InstantPageTableRow {
        let isHeader = byte() == 1
        return InstantPageTableRow(cells: many { reader in
            let side = TableHorizontalAlignment(rawValue: Int32(reader.byte()))!
            return InstantPageTableCell(text: reader.text(), header: isHeader, alignment: side, verticalAlignment: .top, colspan: 1, rowspan: 1)
        })
    }

    mutating func block() -> InstantPageBlock {
        let kind = byte()
        switch kind {
        case 0: return .anchor(string())
        case 1: return .title(text())
        case 2: return .header(text())
        case 3 ... 6: return .heading(text: text(), level: Int32(kind))
        case 7: return .paragraph(text())
        case 8: let language = optional(); return .preformatted(text: text(), language: language)
        case 9: return .divider
        case 10: return .blockQuote(blocks: many { $0.block() }, caption: .empty, collapsed: nil)
        case 11, 12: return .list(items: many { $0.item() }, ordered: kind == 12)
        case 13: return .table(title: .empty, rows: many { $0.row() }, bordered: true, striped: false, compact: false)
        default: return .image(id: MediaId(namespace: 5, id: Int64(count() + 1)), caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)
        }
    }
}

let file = URL(fileURLWithPath: "/guide.md")

func filtered(_ link: String) -> String? { link.contains("blocked") ? nil : link.contains("shown") ? "shown" : link }

func answer(_ message: Data, hasFilter: Bool) -> (article: InstantPage?, drawn: [String])? {
    guard let prepared = preparedMarkdown(message), prepared.markdown.isValid else { return nil }
    var drawn: [String] = []
    let formulas = prepared.formulas.map { formula in
        MarkdownFormulaDescriptor(placeholder: formula.placeholder, latex: formula.latex, block: formula.block) {
            guard let raster = formula.raster, raster.isValid else { return nil }
            return MarkdownFormulaDrawing(size: raster.image.size) { id in
                drawn.append(formula.latex)
                precondition(id.id == drawn.count)
                return TelegramMediaImage(imageId: id, representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            }
        }
    }
    let images = MarkdownArticleImages(store: { _, _ in fatalError() }, size: { _ in fatalError() })
    return (markdownArticle(from: prepared.markdown, formulas: formulas, documentURL: file, images: images, link: hasFilter ? filtered : nil), drawn)
}

func dumped(_ message: Data, hasFilter: Bool) -> [UInt8] {
    guard let (article, drawn) = answer(message, hasFilter: hasFilter) else { return Array("!".utf8) }
    guard let article else { return Array("?".utf8) }
    guard case let .Loaded(content) = markdownWebpage(article: article, file: TelegramMediaFile(), fileURL: file).content else { fatalError() }
    var dump = Dump()
    dump.string(content.title!)
    dump.optional(content.text)
    dump.count(drawn.count)
    for formula in drawn { dump.string(formula) }
    dump.blocks(article.blocks)
    return dump.bytes
}

func message(_ document: Data) -> Data? {
    guard let source = markdownPreparedSource(data: document), let markdown = DocumentMarkdownReader.read(source.text) else { return nil }
    let runs = markdown.runs.map { DocumentMarkdownText.Run(location: $0.location, length: $0.length, components: $0.components, inline: $0.inline, link: DocumentTextPolicy.safeLink($0.link), image: nil, alternate: $0.alternate) }
    let image = DocumentImagePreview(data: Data(repeating: 7, count: 24), width: 2, height: 3, size: CGSize(width: 2.5, height: 3.25))
    let formulas = source.formulasByPlaceholder.values.sorted { $0.placeholder < $1.placeholder }.map { DocumentPreparedMarkdown.Formula(placeholder: $0.placeholder, latex: $0.latex, block: $0.mode == .block, image: image) }
    return preparedMessage(DocumentPreparedMarkdown(markdown: DocumentMarkdownText(text: markdown.text, runs: runs), formulas: formulas))
}

func time(_ work: () -> Void) -> Double {
    var times: [UInt64] = []
    let start = DispatchTime.now().uptimeNanoseconds
    while times.count < 15 || DispatchTime.now().uptimeNanoseconds - start < 300_000_000 {
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        times.append(DispatchTime.now().uptimeNanoseconds - start)
    }
    times.sort()
    return Double(times[times.count / 2]) / 1000
}

func parts(_ path: String) throws -> [(kind: UInt8, bytes: Data)] {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    var parts: [(UInt8, Data)] = [], place = 0
    while place < data.count {
        let count = (1 ... 4).reduce(0) { $0 | Int(data[place + $1]) << (8 * ($1 - 1)) }
        parts.append((data[place], data.subdata(in: place + 5 ..< place + 5 + count)))
        place += 5 + count
    }
    return parts
}

let arguments = CommandLine.arguments
var output = Dump()
switch arguments[1] {
case "answers":
    for (kind, bytes) in try parts(arguments[2]) {
        let answer = dumped(bytes, hasFilter: kind == 1)
        output.bytes.append(kind)
        output.count(answer.count)
        output.bytes += answer
    }
case "messages":
    for path in try String(contentsOfFile: arguments[2], encoding: .utf8).split(separator: "\n") {
        let message = try message(Data(contentsOf: URL(fileURLWithPath: String(path)))) ?? Data()
        output.bytes.append(0)
        output.count(message.count)
        output.bytes += message
    }
default:
    for (message, article) in try zip(parts(arguments[2]), parts(arguments[4])) {
        let read = { () -> [InstantPageBlock]? in
            guard !article.bytes.isEmpty else { return nil }
            var reader = Reader(article.bytes)
            return reader.article()
        }
        precondition(answer(message.bytes, hasFilter: false)?.article?.blocks == read())
        let before = time { _ = answer(message.bytes, hasFilter: false) }, after = time { _ = read() }
        output.bytes += Array("\(before) \(after)\n".utf8)
    }
}
try Data(output.bytes).write(to: URL(fileURLWithPath: arguments[3]))
"""


def swift_text(path, revision):
    return git("show", f"{revision}:{path}")


def git(*command):
    return subprocess.run(["git", *command], cwd=repository, check=True, stdout=subprocess.PIPE).stdout.decode()


def swift_files(folder, revision):
    return git("ls-tree", "--name-only", revision, folder + "/").splitlines()


def task_separator(source):
    old = """    guard let (state, markerLength) = markdownTaskListMarker(in: text.plainText) else {
        return nil
    }
    return (state, markdownDroppingPrefixLength(markerLength, from: text))"""
    new = r'''    let plain = text.plainText(image: "\u{fffc}")
    let separator = plain.dropFirst(3).first
    let probe: String
    if let separator, separator.isWhitespace, separator.unicodeScalars.count == 1 || separator == "\r\n" {
        probe = String(plain.prefix(3)) + " "
    } else {
        probe = plain
    }
    guard let (state, length) = markdownTaskListMarker(in: probe) else { return nil }
    return (state, markdownDroppingPrefixLength(length + (separator == "\r\n" ? 1 : 0), from: text))'''
    if source.count(old) != 1:
        raise SystemExit("Expected one task list marker check in MarkdownArticle.swift")
    return source.replace(old, new)


def build_swift(out, revision):
    subprocess.run(["bash", str(repository / "rust/app/build.sh")], check=True)
    modules = {name: swift_files(folder, revision) for name, folder in folders.items()} | files
    texts = {(module, Path(path).name): swift_text(path, revision) for module, paths in modules.items() for path in paths}
    article = ("InstantPageCore", "MarkdownArticle.swift")
    texts[article] = task_separator(texts[article])
    texts |= {(module, "Addition.swift"): text for module, text in (stubs | additions).items()}
    texts["Reference", "main.swift"] = reference
    shutil.rmtree(out / "swift", ignore_errors=True)
    for (module, name), text in texts.items():
        path = out / "swift/Sources" / module / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_text(text, encoding="utf-8")
    (out / "swift/Package.swift").write_text(package, encoding="utf-8")
    subprocess.run(["swift", "build", "-c", "release", "--scratch-path", str(out / "build")], cwd=out / "swift", check=True)
    return out / "build/release" / ("Reference" + suffix)


def build_rust(out):
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
    subprocess.run(["cargo", "build", "--release", "--example", "compare_articles"], cwd=crate, env=env, check=True)
    return out / "target/release/examples" / ("compare_articles" + suffix)


def answers(program, mode, given, *more):
    result = given.with_suffix(f".{program.stem}.{mode}")
    subprocess.run([str(program), mode, str(given), str(result), *map(str, more)], check=True)
    return result


def split(path):
    data, parts, at = path.read_bytes(), [], 0
    while at < len(data):
        if len(data) - at < 5:
            raise SystemExit(f"incomplete frame header in {path.name}")
        end = at + 5 + struct.unpack_from("<I", data, at + 1)[0]
        if end > len(data):
            raise SystemExit(f"incomplete frame body in {path.name}")
        parts.append(data[at + 5:end])
        at = end
    return parts


def fingerprint(answer):
    value = 0xCBF29CE484222325
    for byte in answer:
        value = (value ^ byte) * 0x100000001B3 & 0xFFFFFFFFFFFFFFFF
    return struct.pack("<Q", value)[:4]


def compare(swift, rust, path, name):
    cases, expected, found = (split(name) for name in (path, answers(swift, "answers", path), answers(rust, "answers", path)))
    if not cases or len(expected) != len(cases) or len(found) != len(cases):
        raise SystemExit(f"expected {len(cases)} nonempty replies, got Swift {len(expected)} and Rust {len(found)}")
    different = [case for case in zip(cases, expected, found) if case[1] != case[2]]
    refused = sum(answer in (b"!", b"?") for answer in expected)
    print(f"{len(cases)} {name}, {refused} refused by Swift, {len(different)} different")
    for case, left, right in sorted(different, key=lambda case: len(case[0]))[:5]:
        print(f"{case[:300]!r}\n  Swift {left[:600]!r}\n  Rust  {right[:600]!r}")
    return len(different)


def print_times(swift, rust, path, names):
    before = [line.split() for line in answers(swift, "time", path, answers(rust, "articles", path)).read_text().splitlines()]
    after = answers(rust, "time", path).read_text().split()
    for name, message, (old, blocks), new in zip(names, split(path), before, after):
        if not message:
            continue
        old, blocks, new = map(float, (old, blocks, new))
        print(f"{name}: Swift {old:,.0f} us, Rust {new:,.0f} us and its blocks in Swift {blocks:,.0f} us, {old / (new + blocks):.1f} times")


def main():
    parser = argparse.ArgumentParser(description="Compare the Swift articles of Markdown documents with the Rust ones")
    parser.add_argument("out", type=Path, help="folder for the programs and the messages")
    parser.add_argument("--revision", default="83dd0ecd6d4d21f105f88aa4f98d2d1c79ab909e", help="commit that still has the Swift code")
    parser.add_argument("--seed", type=int, default=2)
    parser.add_argument("--share", type=int, default=2, help="how many times 12,000 random messages")
    parser.add_argument("--time", type=Path, nargs="+", default=[], help="Markdown documents to compare and to measure")
    parser.add_argument("--record", action="store_true", help="write the answers of Swift into the tests")
    arguments = parser.parse_args()
    if not arguments.record and arguments.share <= 0:
        parser.error("--share must be positive")
    sys.stdout.reconfigure(line_buffering=True)
    out = arguments.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    swift, rust = build_swift(out, arguments.revision), build_rust(out)
    seed, share = (1, 1) if arguments.record else (arguments.seed, arguments.share)
    path = out / "random.bin"
    subprocess.run([str(rust), "cases", f"{seed},{share}", str(path)], check=True)
    if arguments.record:
        cases = split(path)
        expected = split(answers(swift, "answers", path))
        if not cases or len(expected) != len(cases):
            raise SystemExit(f"expected {len(cases)} nonempty Swift replies, got {len(expected)}")
        (crate / "tests/swift.hashes").write_bytes(b"".join(map(fingerprint, expected)))
        return
    faults = compare(swift, rust, path, "random messages")
    if arguments.time:
        names = out / "documents.txt"
        names.write_text("\n".join(str(path.resolve()) for path in arguments.time), encoding="utf-8")
        messages = answers(swift, "messages", names)
        faults += compare(swift, rust, messages, "documents")
        print_times(swift, rust, messages, [path.name for path in arguments.time])
    raise SystemExit(1 if faults else 0)


if __name__ == "__main__":
    main()
