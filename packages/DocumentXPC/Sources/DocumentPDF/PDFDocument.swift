import Foundation
import Svg
import TelegramRust

public final class PDFFonts {
    fileprivate let id: UInt64?
    private let files: (SvgFontStyle) -> [Data]

    public init(_ files: @escaping (SvgFontStyle) -> [Data]) {
        id = telegram_pdf_open(0, [], 0).object
        self.files = files
    }

    deinit {
        if let id {
            _ = loom_bridge_free(id)
        }
    }

    fileprivate func file(_ index: UInt8, _ style: UInt8) -> Data {
        let family: SvgFontStyle.Family = style < 4 ? .sans : style < 8 ? .serif : .mono
        return files(SvgFontStyle(family, isBold: style & 1 != 0, isItalic: style & 2 != 0)).lazy.filter { !$0.isEmpty }.dropFirst(Int(index)).first ?? Data()
    }
}

public final class PDFDocument {
    private enum Command {
        static let next: UInt8 = 0
        static let pixels: UInt8 = 1
        static let text: UInt8 = 2
        static let size: UInt8 = 3
        static let pixelsPart: UInt8 = 4
    }

    private enum Reply {
        static let isCancelled: UInt8 = 1
        static let fonts: UInt8 = 2
        static let opened: UInt8 = 3
        static let drawn: UInt8 = 4
        static let text: UInt8 = 5
        static let letters: UInt8 = 6
        static let more: UInt8 = 7
        static let size: UInt8 = 8
        static let pixels: UInt8 = 9
    }

    private static let mostPixels = 1 << 24
    private static let part = 1 << 16

    private let id: UInt64
    private let fonts: PDFFonts
    private let isCancelled: () -> Bool
    public private(set) var pageCount = 0

    public init?(_ data: Data, isCancelled: @escaping () -> Bool = { false }, fonts: PDFFonts) {
        guard let fontsId = fonts.id, let id = telegram_pdf_open(fontsId, Self.number(data.count), 8).object else { return nil }
        (self.id, self.fonts, self.isCancelled) = (id, fonts, isCancelled)
        var rest = data[...]
        while rest.count > Self.part {
            guard answer([Command.next] + rest.prefix(Self.part), Reply.more) != nil else { return nil }
            rest = rest.dropFirst(Self.part)
        }
        guard let count = answer([Command.next] + rest, Reply.opened), count.count == 8, let pages = Int(exactly: Self.word(count)) else { return nil }
        pageCount = pages
    }

    deinit { _ = loom_bridge_free(id) }

    public func size(ofPage index: Int) -> CGSize? {
        guard index >= 0, let sides = answer([Command.size] + Self.number(index), Reply.size), sides.count == 16 else { return nil }
        func side(_ bytes: ArraySlice<UInt8>) -> Double { Double(bitPattern: Self.word(bytes)) }
        return CGSize(width: side(sides.prefix(8)), height: side(sides.dropFirst(8)))
    }

    public func bgraPixels(ofPage index: Int, width: Int, height: Int) -> Data? {
        guard index >= 0, width > 0, height > 0, width <= Self.mostPixels / height,
              answer([Command.pixels] + Self.number(index) + Self.number(width) + Self.number(height), Reply.drawn) != nil else { return nil }
        let total = width * height * 4
        var pixels = Data(capacity: total)
        for start in stride(from: 0, to: total, by: Self.part) {
            let count = min(Self.part, total - start)
            guard let chunk = answer([Command.pixelsPart] + Self.number(start) + Self.number(count), Reply.pixels), chunk.count == count else { return nil }
            pixels.append(contentsOf: chunk)
        }
        return pixels
    }

    public func text(ofPage index: Int) -> String? {
        guard index >= 0 else { return nil }
        return answer([Command.text] + Self.number(index), Reply.text).map { String(decoding: $0, as: UTF8.self) }
    }

    private func answer(_ command: [UInt8], _ wanted: UInt8) -> ArraySlice<UInt8>? {
        var command = command
        while let reply = telegram_pdf_step(id, command, command.count).bytes, let kind = reply.first {
            switch kind {
            case Reply.isCancelled: command = [Command.next, isCancelled() ? 1 : 0]
            case Reply.fonts:
                guard reply.count == 3 else { return nil }
                command = [Command.next] + fonts.file(reply[2], reply[1])
            case Reply.letters:
                guard reply.count == 6 else { return nil }
                command = [Command.next] + Self.letters(reply)
            default: return kind == wanted ? reply.dropFirst() : nil
            }
        }
        return nil
    }

    private static func letters(_ request: [UInt8]) -> [UInt8] {
        let encoding = String.Encoding(rawValue: UInt(word(request[1 ..< 5]))), lead = request[5]
        return (UInt8.min ... .max).reduce(into: []) { bytes, trail in
            let text = String(data: Data(lead == 0 ? [trail] : [lead, trail]), encoding: encoding).map { Array($0.utf8) }.flatMap { $0.count < 255 ? $0 : nil }
            bytes += [text.map { UInt8($0.count) } ?? 255] + (text ?? [])
        }
    }

    private static func number(_ value: Int) -> [UInt8] { (0 ..< 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

    private static func word(_ bytes: ArraySlice<UInt8>) -> UInt64 { bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) } }
}
