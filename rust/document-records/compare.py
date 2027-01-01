import argparse
import base64
import json
import os
from pathlib import Path
import random
import re
import struct
import subprocess
import sys
import tempfile

crate = Path(__file__).resolve().parent
repository = crate.parents[1]
revision_before_switch = "a12b576316b31f77e4b8670e3c0385fdd161de5f"
sources = "packages/DocumentXPC/Sources/"
modules = ["DocumentRecords", "DocumentMessages", "DocumentContactCore"]
suffix = ".exe" if os.name == "nt" else ""

package = """// swift-tools-version:5.5
import PackageDescription

let package = Package(name: "Reference", platforms: [.macOS("15.0")], targets: [
    .target(name: "DocumentRecords"),
    .target(name: "DocumentMessages", dependencies: ["DocumentRecords"]),
    .target(name: "DocumentContactCore", dependencies: ["DocumentRecords"]),
    .executableTarget(name: "Reference", dependencies: ["DocumentRecords", "DocumentMessages", "DocumentContactCore"])
])
"""

reference = r"""import DocumentContactCore
import DocumentMessages
import DocumentRecords
import Foundation

struct Dump {
    var bytes: [UInt8] = []
    mutating func put(_ text: String) { bytes.append(contentsOf: text.utf8) }
    mutating func number(_ value: Int) { put(String(value)); put(" ") }
    mutating func bits(_ value: Double) { put(String(value.isNaN ? 0x7ff8_0000_0000_0000 : value.bitPattern, radix: 16)); put(" ") }
    mutating func flag(_ value: Bool) { put(value ? "+" : "-") }
    mutating func data<D: DataProtocol>(_ value: D) { number(value.count); bytes.append(contentsOf: value); put(";") }
    mutating func quoted(_ value: String?) { if let value { data(Array(value.utf8)) } else { put("!") } }
    mutating func maybe(_ value: Data?) { if let value { data(value) } else { put("!") } }
    mutating func optional(_ value: Int?) { if let value { number(value) } else { put("! ") } }
    mutating func size(_ value: CGSize) { bits(Double(value.width)); bits(Double(value.height)) }
    mutating func point(_ value: CGPoint) { bits(Double(value.x)); bits(Double(value.y)) }
    mutating func rect(_ value: CGRect) { point(value.origin); size(value.size) }
    mutating func birthday(_ value: DateComponents?) {
        guard let value else { return put("!") }
        for part in [value.era, value.year, value.month, value.day] { optional(part.map { min($0, Int(UInt32.max)) }) }
    }

    mutating func card(_ card: DocumentContactSource) {
        for name in [card.givenName, card.familyName, card.middleName, card.namePrefix, card.nameSuffix, card.organizationName, card.jobTitle] { quoted(name) }
        birthday(card.birthday)
        for items in [card.phones, card.emails, card.urls, card.postalAddresses, card.socialProfiles, card.instantMessages] {
            number(items.count)
            for item in items {
                quoted(item.label)
                quoted(item.value)
                quoted(item.identifier)
            }
        }
    }

    mutating func preview(_ value: DocumentImagePreview?) {
        guard let value else { return put("!") }
        number(value.width)
        number(value.height)
        size(value.size)
        data(value.data)
    }

    mutating func pdf(_ value: DocumentPDFMetadata) {
        number(value.pageCount)
        for item in [value.pageSize, value.renderedSize, value.imageSize] { size(item) }
        quoted(value.text)
    }

    mutating func wallpaper(_ value: DocumentWallpaperMetadata?) {
        guard let value else { return put("!") }
        for item in [value.imageSize.w, value.imageSize.h, value.scale, value.offset.x, value.offset.y] { bits(item) }
        number(value.neatSpot)
        for slot in value.slots { for item in [slot.pixel.x, slot.pixel.y, slot.pixel.w, slot.pixel.h] { bits(item) } }
        maybe(sorted(value))
    }
}

func sorted<T: Encodable>(_ value: T) -> Data? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try? encoder.encode(value)
}

let locked = DocumentMarkdownLockdown(imageWithAlt: "{alt}", image: "image")
let questions: [DocumentImportRequest] = [.text(Data([1]), .html), .text(Data([1]), .sanitizedHTML), .text(Data([1]), .inlineMarkdown), .text(Data([1]), .inlineMarkdown, locked), .contact(Data([1]))]

func integers(_ data: Data) -> [Int] {
    var reader = DocumentWireReader(data: data, offset: 0), result: [Int] = []
    while let value = try? reader.integer() { result.append(Int(Int32(truncatingIfNeeded: value))) }
    return result
}

struct Input {
    var rest: Data

    mutating func word() -> Int? {
        guard rest.count >= 4 else { return nil }
        defer { rest = rest.dropFirst(4) }
        return rest.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    mutating func content() -> Data? {
        guard let count = word(), count <= rest.count else { return nil }
        defer { rest = rest.dropFirst(count) }
        return rest.prefix(count)
    }

    mutating func string() -> String? { content().flatMap { String(validating: $0, as: UTF8.self) } }

    mutating func optional() -> String?? {
        guard let flag = word() else { return nil }
        guard flag != 0 else { return .some(nil) }
        return string().map(Optional.some)
    }
}

func markdown(_ data: Data) -> DocumentMarkdownText? {
    var input = Input(rest: data)
    guard let text = input.string(), let count = input.word() else { return nil }
    var runs: [DocumentMarkdownText.Run] = []
    for _ in 0 ..< count {
        guard let location = input.word(), let length = input.word(), let inline = input.word(), let depth = input.word() else { return nil }
        var components: [DocumentMarkdownText.Component] = []
        for _ in 0 ..< depth {
            guard let identity = input.word(), let kind = input.word(), let value = input.word(), let hint = input.optional(), let columns = input.content() else { return nil }
            components.append(.init(identity: identity, kind: kind, value: value, hint: hint, columns: columns.map(Int.init)))
        }
        guard let link = input.optional(), let image = input.optional(), let alternate = input.optional() else { return nil }
        runs.append(.init(location: location, length: length, components: components, inline: UInt(inline), link: link, image: image, alternate: alternate))
    }
    return DocumentMarkdownText(text: text, runs: runs)
}

func hash(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
}

func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

func answer(_ kind: UInt8, _ input: Data) -> [UInt8] {
    var dump = Dump()
    switch kind {
    case UInt8(ascii: "v"):
        guard let cards = DocumentVCardParser.sources(input) else { dump.put("!"); break }
        dump.number(cards.count)
        for card in cards { dump.card(card) }
        dump.maybe(DocumentVCardParser.contact(input) { $0.hasPrefix("0") ? nil : "+" + $0 }.flatMap(DocumentContactWire.encode))
    case UInt8(ascii: "c"):
        dump.maybe(DocumentContactWire.decode(input).flatMap(DocumentContactWire.encode))
    case UInt8(ascii: "t"):
        guard let value = DocumentTextWire.decode(input) else { dump.put("!"); break }
        dump.maybe(DocumentTextWire.encode(value))
        dump.flag(value.isSanitized)
        for span in value.spans ?? [] {
            dump.quoted(span.text)
            dump.optional(span.run?.location)
        }
    case UInt8(ascii: "i"):
        guard let value = DocumentInlineMarkdownWire.decode(input) else { dump.put("!"); break }
        dump.maybe(DocumentInlineMarkdownWire.encode(value))
    case UInt8(ascii: "p"):
        guard let value = DocumentPDFWire.decode(input) else { dump.put("!"); break }
        dump.pdf(value)
        dump.maybe(DocumentPDFWire.encode(value))
    case UInt8(ascii: "r"):
        guard let value = DocumentRasterFrame.header(input, colorSpaces: 7) else { dump.put("!"); break }
        for item in [value.width, value.height, value.row, value.pixelCount, value.pixelOffset, value.bits, value.pixelBits, Int(value.info), value.color] { dump.number(item) }
        dump.pdf(value.metadata)
        dump.maybe(DocumentRasterFrame.encode(metadata: value.metadata, bits: value.bits, pixelBits: value.pixelBits, info: value.info, color: value.color, profile: value.profile))
    case UInt8(ascii: "n"):
        guard let value = DocumentNaturalFrame.decode(input) else { dump.put("!"); break }
        for item in [value.width, value.height, value.pixelOffset] { dump.number(item) }
        dump.maybe(DocumentNaturalFrame.encode(value.metadata))
    case UInt8(ascii: "f"):
        guard let value = DocumentImageWire.decodeInput(input) else { dump.put("!"); break }
        dump.size(value.size)
        dump.bits(Double(value.scale))
        dump.flag(value.allowSVG)
        dump.maybe(DocumentImageWire.encode(value))
    case UInt8(ascii: "g"):
        guard let value = DocumentImageWire.decodePreview(input) else { dump.put("!"); break }
        dump.preview(value)
        dump.maybe(DocumentImageWire.encode(value))
    case UInt8(ascii: "w"):
        guard let value = DocumentWallpaperWire.decodeInput(input) else { dump.put("!"); break }
        dump.size(value.size)
        dump.bits(Double(value.scale))
        dump.flag(value.render)
        dump.data(value.data)
        dump.preview(value.pattern)
        dump.maybe(DocumentWallpaperWire.encode(value))
    case UInt8(ascii: "x"):
        guard let value = DocumentWallpaperWire.decodeResult(input) else { dump.put("!"); break }
        dump.preview(value.image)
        dump.wallpaper(value.metadata)
    case UInt8(ascii: "j"):
        guard let values = DocumentRecordWire.decodeRecognitions(input) else { dump.put("!"); break }
        for value in values {
            dump.quoted(value.kind.rawValue)
            dump.quoted(value.text)
            for item in [value.topLeft, value.topRight, value.bottomLeft, value.bottomRight] { dump.point(item) }
            dump.rect(value.boundingBox)
        }
        dump.maybe(sorted(values))
    case UInt8(ascii: "s"):
        guard let value = DocumentRecordWire.decode(DocumentSubject.self, data: input), value.isValid else { dump.put("!"); break }
        dump.number(value.width)
        dump.number(value.height)
        dump.rect(value.rect)
        dump.maybe(sorted(value))
    case UInt8(ascii: "q"):
        guard let value = DocumentImportRequest(input) else { dump.put("!"); break }
        switch value {
        case let .text(data, format, lockdown):
            dump.number(Int(format.rawValue))
            dump.quoted(lockdown?.imageWithAlt)
            dump.quoted(lockdown?.image)
            dump.data(data)
        case let .contact(data): dump.data(data)
        }
        dump.maybe(value.encode())
    case UInt8(ascii: "a"):
        for question in questions {
            switch DocumentImportReply(input, answering: question) {
            case .text: dump.put("t")
            case .inlineMarkdown: dump.put("i")
            case .contact: dump.put("c")
            case .rejected: dump.put("r")
            case nil: dump.put("!")
            }
        }
    case UInt8(ascii: "l"):
        let link = text(input)
        dump.flag(DocumentTextPolicy.safeLink(link) != nil)
        dump.flag(DocumentTextPolicy.isSimpleASCIIWebLink(link.utf8))
        dump.quoted(URL(string: link)?.host)
    case UInt8(ascii: "m"):
        guard let record = markdown(input), record.isValid else { dump.put("!"); break }
        dump.put("+")
        dump.flag(record.isSanitized)
    case UInt8(ascii: "d"):
        let sizes = integers(input.prefix(12))
        guard sizes.count == 3, let value = DocumentSubject.crop(bgra: input.dropFirst(12), width: sizes[0], height: sizes[1], bytesPerRow: sizes[2]) else { dump.put("!"); break }
        dump.number(value.subject.width)
        dump.number(value.subject.height)
        dump.rect(value.subject.rect)
        dump.data(value.rgba)
    case UInt8(ascii: "y"):
        dump.flag(DocumentReceivedMedia.requiresPDFService(input, isLocal: false))
    case UInt8(ascii: "k"):
        let values = integers(input)
        guard values.count == 11 else { dump.put("!"); break }
        let layout = DocumentSurfaceLayout(width: values[0], height: values[1], pixelBytes: values[2], bytesPerRow: values[3], allocationSize: values[4], planeCount: values[5], pixelFormat: UInt32(truncatingIfNeeded: values[6]))
        dump.flag(layout.isBitmap)
        dump.flag(layout.isValid(width: values[7], height: values[8], pixelBytes: values[9], format: UInt32(truncatingIfNeeded: values[10])))
    default: dump.put("?")
    }
    return dump.bytes
}

func cases(_ data: Data) -> [(UInt8, Data)] {
    var result: [(UInt8, Data)] = [], offset = 0
    while offset < data.count {
        let count = (1 ... 4).reduce(0) { $0 | Int(data[offset + $1]) << (8 * ($1 - 1)) }
        result.append((data[offset], Data(data[offset + 5 ..< offset + 5 + count])))
        offset += 5 + count
    }
    return result
}

func peak() -> Int? {
    let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)
    return status?.split(separator: "\n").first { $0.hasPrefix("VmHWM") }.flatMap { Int($0.filter(\.isNumber)) }
}

func measure(_ work: () -> Int) {
    try? "5".write(toFile: "/proc/self/clear_refs", atomically: false, encoding: .utf8)
    let before = peak(), start = DispatchTime.now().uptimeNanoseconds
    var times: [UInt64] = [], result = 0
    while times.count < 5 || DispatchTime.now().uptimeNanoseconds - start < 500_000_000 {
        let start = DispatchTime.now().uptimeNanoseconds
        result = max(result, work())
        times.append(DispatchTime.now().uptimeNanoseconds - start)
    }
    precondition(result > 0)
    times.sort()
    print(times[0], times[times.count / 2], peak().flatMap { peak in before.map { peak - $0 } } ?? -1)
}

func work(_ kind: UInt8, _ input: Data) -> (() -> Int)? {
    switch kind {
    case UInt8(ascii: "v"): return { DocumentVCardParser.contact(input) { $0 }.flatMap(DocumentContactWire.encode)?.count ?? 0 }
    case UInt8(ascii: "V"): return { DocumentVCardParser.sources(input)?.count ?? 0 }
    case UInt8(ascii: "t"): return { DocumentTextWire.decode(input)?.runs.count ?? 0 }
    case UInt8(ascii: "T"): return DocumentTextWire.decode(input).map { value in { DocumentTextWire.encode(value)?.count ?? 0 } }
    case UInt8(ascii: "u"): return DocumentTextWire.decode(input).map { value in { value.spans?.count ?? 0 } }
    case UInt8(ascii: "z"): return DocumentTextWire.decode(input).map { value in { value.isSanitized ? 1 : 0 } }
    case UInt8(ascii: "i"): return { DocumentInlineMarkdownWire.decode(input)?.entities.count ?? 0 }
    case UInt8(ascii: "I"): return DocumentInlineMarkdownWire.decode(input).map { value in { DocumentInlineMarkdownWire.encode(value)?.count ?? 0 } }
    case UInt8(ascii: "p"): return { DocumentPDFWire.decode(input)?.pageCount ?? 0 }
    case UInt8(ascii: "j"): return { DocumentRecordWire.decodeRecognitions(input)?.count ?? 0 }
    case UInt8(ascii: "J"): return DocumentRecordWire.decodeRecognitions(input).map { value in { DocumentRecordWire.encodeRecognitions(value)?.count ?? 0 } }
    case UInt8(ascii: "x"): return { DocumentWallpaperWire.decodeResult(input)?.metadata?.slots.count ?? 0 }
    case UInt8(ascii: "d"):
        let sizes = integers(input.prefix(12)), pixels = Data(input.dropFirst(12))
        return { DocumentSubject.crop(bgra: pixels, width: sizes[0], height: sizes[1], bytesPerRow: sizes[2])?.rgba.count ?? 0 }
    case UInt8(ascii: "l"):
        let links = text(input).split(separator: "\n").map(String.init)
        return { links.reduce(0) { $0 + (DocumentTextPolicy.safeLink($1) == nil ? 0 : 1) } }
    default: return nil
    }
}

let arguments = CommandLine.arguments
let input = cases(try Data(contentsOf: URL(fileURLWithPath: arguments[2])))
var output = Data()
switch arguments[1] {
case "hash":
    for (kind, data) in input {
        withUnsafeBytes(of: hash(answer(kind, data)).littleEndian) { output.append(contentsOf: $0) }
    }
case "dump":
    for (kind, data) in input {
        let bytes = answer(kind, data)
        withUnsafeBytes(of: UInt32(bytes.count).littleEndian) { output.append(contentsOf: $0) }
        output.append(contentsOf: bytes)
    }
default:
    let (kind, data) = input[Int(arguments[3])!]
    measure(work(kind, data)!)
}
if arguments[1] != "time" { try output.write(to: URL(fileURLWithPath: arguments[3])) }
"""


def length(value):
    return struct.pack("<I", value)


def numbers(*values):
    return struct.pack(f"<{len(values)}d", *values)


def string(text):
    data = text.encode() if isinstance(text, str) else text
    return length(len(data)) + data


def card(index, photo=""):
    name = ["Петрова;Анна;;;", "Example;Alice;Jane;Dr.;Jr.", "山田;太郎;;;", "Müller;Jörg;;;"][index % 4]
    lines = [
        "BEGIN:VCARD",
        "VERSION:3.0",
        f"N:{name}",
        f"FN:{name.replace(';', ' ').strip()}",
        f"ORG:Кафе Ёлка\\, склад {index};отдел",
        "TITLE:Lead \\; design",
        f"item1.TEL;type=CELL;type=pref:+1415555{index % 10000:04}",
        "item1.X-ABLabel:Дача",
        f"TEL;TYPE=HOME,VOICE:+442079460{index % 1000:03}",
        f"EMAIL;TYPE=INTERNET;TYPE=WORK:user{index}@example.org",
        f"ADR;TYPE=HOME:;;{index} Main St\\nFlat 2;London;;SW1;UK",
        "BDAY:1985-04-12",
        f"URL;TYPE=HOME:https://example.org/{index}",
        f"X-SOCIALPROFILE;type=twitter:https://twitter.com/u{index}",
        f"IMPP;X-SERVICE-TYPE=Telegram:telegram:u{index}",
        "NOTE:A long note that is folded over a number of lines because every address book does ",
        " that with the texts people write about each other and nobody reads them again",
        *photo.splitlines(),
        "END:VCARD",
    ]
    return "".join(line + "\r\n" for line in lines)


def old_card(index, photo):
    return f"""BEGIN:VCARD
VERSION:2.1
N;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=D0=9F=D0=B5=D1=82;=D0=90=D0=BD=D0=BD=D0=B0;;;
ORG;CHARSET=windows-1251;ENCODING=QUOTED-PRINTABLE:=CA=E0=F4=E5=20=
=A8=EB=EA=E0
TEL;CELL:{index}
PHOTO;ENCODING=BASE64;JPEG:{photo}
END:VCARD
""".replace("\n", "\r\n")


def units(text):
    return len(text.encode("utf-16-le")) // 2


def ranges(text, count):
    step, start = len(text) // count, 0
    for index in range(count):
        size = units(text[index * step:(index + 1) * step])
        yield start, size
        start += size


def attributed(text, runs):
    return b"DOCTEXT\x03" + string(text) + length(len(runs)) + b"".join(runs)


def styled_run(index, start, size):
    has_link = index % 7 == 0
    flags = (index % 2 == 0) | 2 | (index % 3 == 0) << 2 | (index % 5 == 0) << 3 | 64 | has_link << 8
    name = string("Helvetica Neue") if index % 2 == 0 else b""
    link = string(f"https://example.org/page/{index}?q={index * 7}") if has_link else b""
    return struct.pack("<III", start, size, flags) + name + numbers(12 + index % 7, 0.1, 0.2, 0.3, 1) + link


def inline(text, count):
    entities = []
    for index, (start, size) in enumerate(ranges(text, count)):
        style = [0, 1, 2, 3, 4, 5, 7, 8][index % 8]
        link = string(f"https://example.org/{index}") if style == 7 else b""
        entities.append(struct.pack("<III", start, size, style) + link)
    return b"DOCINLN\x01" + length(0) + string(text) + length(count) + b"".join(entities)


def marks(words):
    point = lambda: [random.random(), random.random()]
    return [{
        "kind": "text",
        "text": f"{random.choice(words)} line {index}",
        "topLeft": point(),
        "topRight": point(),
        "bottomLeft": point(),
        "bottomRight": point(),
        "boundingBox": [[random.random() / 2, 0.1], [0.25, random.random() / 2]],
    } for index in range(4096)]


def wallpaper():
    slot = lambda: {"x": random.random() * 1000, "y": random.random() * 1000, "w": 12.5, "h": random.random() * 9}
    return {
        "version": 1,
        "imageSize": {"w": 1024, "h": 1024},
        "scale": 2.5,
        "offset": {"x": -3.25, "y": 7},
        "neatSpot": 3,
        "slots": [{"i": index, "pixel": slot()} for index in range(4096)],
    }


def compact(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode()


def timed_cases():
    random.seed(5)
    words = ["text", "Привет", "quiet", "漢字", "window", "😀 ok", "house", "straße"]
    body = lambda count: " ".join(random.choice(words) for _ in range(count))
    data = base64.b64encode(random.randbytes(184000)).decode()
    photo = "PHOTO;ENCODING=b;TYPE=JPEG:" + "\n ".join(data[at:at + 72] for at in range(0, len(data), 72))
    text, latin = body(160_000), " ".join(random.choice(["text", "quiet", "window"]) for _ in range(160_000))
    style = lambda text: attributed(text, [styled_run(index, *place) for index, place in enumerate(ranges(text, 16384))])
    styled, short = style(text), body(60_000)
    plain = numbers(12, 0, 0, 0, 1)
    simple = attributed(latin, [struct.pack("<III", index * 50, 50, 0b1000110) + plain for index in range(16384)])
    entities, found = inline(short, 20_000), compact(marks(words))
    page = b"DOCPDF\0\x02" + length(9) + numbers(595, 842, 1190, 1684, 595, 842) + string(text)
    side, row = 4096, random.randbytes(3600 * 4)
    blank = lambda count: bytes(count * 4)
    subject = (blank(200) + row + blank(side - 3800)) * 3700
    picture = struct.pack("<III", side, side, side * 4) + blank(side * 200) + subject + blank(side * 196)
    addresses = [
        "https://Example.org/{}",
        "https://user@example.org:443/{}",
        "https://пример.рф/{}",
        "http://example.org/путь/{}",
        "tg://resolve?domain={}&a=ы",
    ]
    return [
        ("card with a photo of 184 KB", b"v", card(1, photo).encode()),
        ("16 cards", b"v", "".join(map(card, range(16))).encode()),
        ("address book with 360 cards", b"V", "".join(map(card, range(360))).encode()),
        ("100 cards of version 2.1", b"V", "".join(old_card(index, data[:2000]) for index in range(100)).encode()),
        ("text with 16,384 runs, read", b"t", styled),
        ("the same, write", b"T", styled),
        ("the same, cut into spans", b"u", styled),
        ("shared text with 16,384 runs, check", b"z", style(short)),
        ("Latin text with 16,384 runs, read", b"t", simple),
        ("message with 20,000 entities, read", b"i", entities),
        ("the same, write", b"I", entities),
        ("text of a PDF page, read", b"p", page),
        ("4,096 recognized lines, read", b"j", found),
        ("the same, write", b"J", found),
        ("wallpaper with 4,096 places, read", b"x", b"DOCWALO\x01" + length(0) + string(compact(wallpaper()))),
        ("subject cut out of 4096 x 4096", b"d", picture),
        ("100,000 plain links", b"l", "\n".join(f"https://example.org/page/{index}?q=a%20b#c" for index in range(100_000)).encode()),
        ("20,000 other links", b"l", "\n".join(random.choice(addresses).format(index) for index in range(20_000)).encode()),
    ]


def contact_source(text):
    split_url = 'if let index = trimmed.firstIndex(of: ";") { return String(trimmed[..<index]) }'
    if text.count(split_url) != 1:
        raise SystemExit("Expected the original Swift URL rule in DocumentVCardParser.swift")
    return text.replace(split_url, 'if trimmed.first == ";" { return "" }')


def address_source(text):
    street = '[trim(parts, 0), trim(parts, 2), trim(parts, 1)]'
    last = 'return DocumentContactSource.postalText(street: street, city: trim(parts, 3), country: trim(parts, 6))'
    added = 'case "ADR":\n'
    label = 'if property.parameters["LABEL"] != nil { return "LABEL" }'
    if any(text.count(rule) != 1 for rule in (street, last, added, label)):
        raise SystemExit("Expected the original Swift address rules in DocumentVCardParser.swift")
    text = text.replace(street, '[0, 2, 1, 3, 4, 5, 6].map { trim(parts, $0) }').replace(last, 'return street')
    return text.replace(label, '').replace(added, added + 'guard !addressValue(decoded).isEmpty else { continue }\n')


def profile_source(text):
    hidden = 'value.hasPrefix("x-apple:") ? "" : value'
    if text.count(hidden) != 1:
        raise SystemExit("Expected the original Swift profile rule in DocumentVCardParser.swift")
    user = "String(value.dropFirst(8))"
    decoded = f'{user}.removingPercentEncoding?.replacingOccurrences(of: "\\0", with: "%00")'
    return text.replace(hidden, f'value.hasPrefix("x-apple:") ? {decoded} ?? {user} : value')


def messenger_source(text):
    rule = 'if let colon = value.firstIndex(of: ":") { username = String(value[value.index(after: colon)...]) }'
    if text.count(rule) != 1:
        raise SystemExit("Expected the original Swift messenger rule in DocumentVCardParser.swift")
    return text.replace(rule, r'''if let colon = value.firstIndex(of: ":") {
                let user = String(value[value.index(after: colon)...])
                let schemes = ["xmpp", "skype", "aim", "msnim", "ymsgr", "x-apple"]
                if user.contains("%"), !user.hasPrefix("//"), schemes.contains(value[..<colon].lowercased()) {
                    username = user.removingPercentEncoding?.replacingOccurrences(of: "\0", with: "%00") ?? user
                } else { username = user }
            }''')


def phone_source(text):
    trimmed = "let value = decoded.unescaped.trimmed\n                guard !value.isEmpty else { continue }\n                phones.append"
    if text.count(trimmed) != 1:
        raise SystemExit("Expected the original Swift phone rule in DocumentVCardParser.swift")
    return text.replace(trimmed, """var value = decoded.unescaped.trimmed
                if property.parameters["VALUE"]?.uppercased() == "URI", value.lowercased().hasPrefix("tel:") { value = String(value.dropFirst(4)) }
                guard !value.isEmpty else { continue }
                phones.append""")


def group_source(text):
    group = "group = head[..<dot.lowerBound].string"
    if text.count(group) != 1:
        raise SystemExit("Expected the original Swift group rule in DocumentVCardParser.swift")
    return text.replace(group, """let bytes = head[..<dot.lowerBound].string.utf8
            group = String(decoding: bytes.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)""")


def soft_break_source(text):
    rule = 'return line.contains(.hyphen) && line.string.range(of: "QUOTED-PRINTABLE", options: .caseInsensitive) != nil'
    if text.count(rule) != 1:
        raise SystemExit("Expected the original Swift soft break rule in DocumentVCardParser.swift")
    return text.replace(rule, '''let end = line.range(of: .colon, skipping: .quoted)?.lowerBound ?? line.endIndex
        let head = line[..<end]
        return head.contains(.hyphen) && head.string.range(of: "QUOTED-PRINTABLE", options: .caseInsensitive) != nil''')


def build_swift(out, revision):
    with tempfile.TemporaryDirectory(dir=out) as temporary:
        folder = Path(temporary)
        for module in modules:
            target = folder / "Sources" / module
            target.mkdir(parents=True)
            for name, text in swift_sources(sources + module, revision):
                if re.search(r"(?m)^[ \t]*(?:[@\w()]+[ \t]+)*import[ \t]+(?:\w+[ \t]+)?C?TelegramRust\b", text):
                    raise SystemExit(f"{revision}:{name} uses TelegramRust. Choose a revision before the Rust switch.")
                if name == "DocumentVCardParser.swift":
                    text = group_source(phone_source(profile_source(address_source(contact_source(text)))))
                    text = soft_break_source(messenger_source(text))
                (target / name).write_text(text, encoding="utf-8")
        (folder / "Sources/Reference").mkdir()
        (folder / "Sources/Reference/main.swift").write_text(reference, encoding="utf-8")
        (folder / "Package.swift").write_text(package, encoding="utf-8")
        subprocess.run(["swift", "build", "-c", "release", "--scratch-path", str(out / "build")], cwd=folder, check=True)
    return out / "build/release" / ("Reference" + suffix)


def swift_sources(folder, revision):
    git = lambda *command: subprocess.run(["git", *command], cwd=repository, check=True, stdout=subprocess.PIPE).stdout.decode()
    try:
        paths = git("ls-tree", "--name-only", revision, folder + "/").splitlines()
    except subprocess.CalledProcessError:
        raise SystemExit(f"Cannot read {revision}. Fetch the full loom history or choose --revision.") from None
    if not paths:
        raise SystemExit(f"{revision} has no Swift sources for {folder}")
    return [(Path(path).name, git("show", f"{revision}:{path}")) for path in paths]


def build_rust(out):
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
    subprocess.run(["cargo", "build", "--release", "--example", "compare_records"], cwd=crate, env=env, check=True)
    return out / "target/release/examples" / ("compare_records" + suffix)


def write_cases(path, cases):
    path.write_bytes(b"".join(kind + string(case) for kind, case in cases))


def split(data, has_kinds):
    parts, at = [], 0
    while at < len(data):
        start = at + 4 + has_kinds
        end = start + struct.unpack_from("<I", data, start - 4)[0]
        parts.append((data[at:at + 1], data[start:end]) if has_kinds else data[start:end])
        at = end
    return parts


def answer(program, mode, path):
    answers = path.with_suffix(f".{program.stem}.{mode}")
    subprocess.run([str(program), mode, str(path), str(answers)], check=True)
    return answers.read_bytes()


def fingerprints(program, path):
    data = answer(program, "hash", path)
    return struct.unpack(f"<{len(data) // 8}Q", data)


def compare(swift, rust, path):
    cases = split(path.read_bytes(), True)
    if not cases:
        raise SystemExit("no generated cases")
    expected, found = fingerprints(swift, path), fingerprints(rust, path)
    if len(expected) != len(cases) or len(found) != len(cases):
        raise SystemExit(f"expected {len(cases)} replies each, got Swift {len(expected)} and Rust {len(found)}")
    different = [case for case, left, right in zip(cases, expected, found) if left != right]
    for kind in sorted({kind for kind, _ in cases}):
        count, faults = (sum(case[0] == kind for case in some) for some in (cases, different))
        print(f"kind {kind.decode()}: {count} examples, {faults} different")
    if different:
        short = path.with_name("different.bin")
        write_cases(short, sorted(different, key=lambda case: len(case[1]))[:10])
        answers = [split(answer(program, "dump", short), False) for program in (swift, rust)]
        for (kind, case), left, right in zip(split(short.read_bytes(), True), *answers):
            print(f"{kind.decode()} {case[:300]!r}\n  Swift {left[:600]!r}\n  Rust  {right[:600]!r}")
    return len(different)


def measured(program, path, index):
    result = subprocess.run([str(program), "time", str(path), str(index)], check=True, stdout=subprocess.PIPE)
    least, _, memory = map(int, result.stdout.split())
    return least / 1000, memory


def least_in_turns(programs, path, index, rounds=3):
    turns = [[measured(program, path, index) for program in programs] for _ in range(rounds)]
    return [tuple(map(min, zip(*of_a_program))) for of_a_program in zip(*turns)]


def print_times(swift, rust, out):
    path, cases = out / "timed.bin", timed_cases()
    write_cases(path, [case[1:] for case in cases])
    for index, (name, _, _) in enumerate(cases):
        (before, swift_memory), (after, rust_memory) = least_in_turns((swift, rust), path, index)
        print(f"{name}: Swift {before:,.0f} us and {swift_memory:,} KB, Rust {after:,.0f} us and {rust_memory:,} KB")


def main():
    parser = argparse.ArgumentParser(description="Compare the Swift records of documents with the Rust ones")
    parser.add_argument("out", type=Path, help="folder for the programs and the examples")
    parser.add_argument("--revision", default=revision_before_switch,
                        help="commit with independent Swift records (default: %(default)s)")
    parser.add_argument("--seed", type=int, default=2)
    parser.add_argument("--share", type=int, default=2, help="how many times 56,500 examples")
    parser.add_argument("--time", action="store_true", help="measure both")
    parser.add_argument("--record", action="store_true", help="write the answers of Swift into the tests")
    arguments = parser.parse_args()
    if not arguments.record and arguments.share <= 0:
        parser.error("--share must be positive")
    sys.stdout.reconfigure(line_buffering=True)
    out = arguments.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    swift, rust = build_swift(out, arguments.revision), build_rust(out)
    seed, share = (1, 1) if arguments.record else (arguments.seed, arguments.share)
    path = out / "cases.bin"
    subprocess.run([str(rust), "cases", str(seed), str(share), str(path)], check=True)
    if arguments.record:
        count = len(split(path.read_bytes(), True))
        if not count:
            raise SystemExit("no generated cases")
        values = fingerprints(swift, path)
        if len(values) != count:
            raise SystemExit(f"expected {count} Swift replies, got {len(values)}")
        answers = b"".join(length(value & 0xFFFFFFFF) for value in values)
        (crate / "tests/swift.hashes").write_bytes(answers)
        return
    faults = compare(swift, rust, path)
    if arguments.time:
        print_times(swift, rust, out)
    raise SystemExit(1 if faults else 0)


if __name__ == "__main__":
    main()
