import Foundation
@testable import PlatformServices

struct AACReader {
    enum Failure: Error { case ended, unexpected(String) }

    struct Channel {
        var books: [[Int]] = []
        var factors: [[Int]] = []
        var lines = [Double](repeating: 0, count: 1024)
    }

    struct Frame {
        var sequence = 0
        var shape = 0
        var bands = 0
        var groups = [1]
        var mixed: [[Bool]] = []
        var channels: [Channel] = []
    }

    private let rate: Int
    private var bytes: [UInt8] = []
    private var position = 0

    init(rate: Int) { self.rate = rate }

    static func frames(_ packets: [Data], rate: Int, channels: Int) throws -> [Frame] {
        var reader = AACReader(rate: rate)
        return try packets.map { packet in
            let frame = try reader.frame(packet)
            guard frame.channels.count == channels else { throw Failure.unexpected("\(frame.channels.count) channels") }
            return frame
        }
    }

    static func sound(_ frames: [Frame], channel: Int) -> [Double] {
        var (output, overlap, shape) = ([Double](), [Double](repeating: 0, count: 1024), 0)
        for frame in frames {
            var block = [Double](repeating: 0, count: 2048)
            var first = 0
            for (start, weights) in windows(frame.sequence, shape, frame.shape) {
                let part = inverse(Array(frame.channels[channel].lines[first ..< first + weights.count / 2]))
                for index in weights.indices { block[start + index] += part[index] * weights[index] }
                first += weights.count / 2
            }
            output += zip(overlap, block).map { ($0 + $1) / 32768 }
            (overlap, shape) = (Array(block[1024...]), frame.shape)
        }
        return output
    }

    private static func inverse(_ lines: [Double]) -> [Double] {
        let count = lines.count, turn = 8 * count
        let cosines = (0 ..< turn).map { cos(2 * Double.pi * Double($0) / Double(turn)) }
        let used = lines.indices.filter { lines[$0] != 0 }
        return (0 ..< 2 * count).map { index in
            used.reduce(0) { $0 + lines[$1] * cosines[(2 * index + 1 + count) * (2 * $1 + 1) % turn] } / Double(count)
        }
    }

    static func windows(_ sequence: Int, _ left: Int, _ right: Int) -> [(start: Int, weights: [Double])] {
        if sequence == 2 {
            return (0 ..< 8).map { (448 + 128 * $0, slopes[$0 == 0 ? left : right].short + slopes[right].short.reversed()) }
        }
        let flat = [Double](repeating: 0, count: 448), ones = [Double](repeating: 1, count: 448)
        let rise = sequence == 3 ? flat + slopes[left].short + ones : slopes[left].long
        return [(0, rise + (sequence == 1 ? flat + slopes[right].short + ones : slopes[right].long).reversed())]
    }

    private static let slopes = [(long: sine(1024), short: sine(128)), (long: kaiser(1024, 4), short: kaiser(128, 6))]

    private static func sine(_ size: Int) -> [Double] { (0 ..< size).map { sin(Double.pi * (Double($0) + 0.5) / Double(2 * size)) } }

    private static func kaiser(_ size: Int, _ alpha: Double) -> [Double] {
        let weights = (0 ... size).map { index -> Double in
            let offset = 2 * Double(index) / Double(size) - 1, half = Double.pi * alpha * (1 - offset * offset).squareRoot() / 2
            var (term, sum) = (1.0, 1.0)
            for step in 1 ... 40 {
                term *= half * half / Double(step * step)
                sum += term
            }
            return sum
        }
        let total = weights.reduce(0, +)
        return (0 ..< size).map { (weights[0 ... $0].reduce(0, +) / total).squareRoot() }
    }

    private mutating func bits(_ count: Int) throws -> Int {
        guard position + count <= bytes.count * 8 else { throw Failure.ended }
        var value = 0
        for index in position ..< position + count {
            let byte = Int(bytes[index / 8]), shift = 7 - index % 8
            value = 2 * value + (byte >> shift) % 2
        }
        position += count
        return value
    }

    private mutating func symbol(_ book: [Int: Int]) throws -> Int {
        var code = 1
        for _ in 0 ..< 19 {
            code = try code << 1 | bits(1)
            if let symbol = book[code] { return symbol }
        }
        throw Failure.unexpected("no code")
    }

    private static func table(_ book: AACCodebook) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: book.codes.enumerated().map { (1 << Int($1 & 31) | Int($1 >> 5), $0) })
    }

    private static let factors = table(AACCodebook.factors)
    private static let spectrum = AACCodebook.spectrum.map(table)

    mutating func frame(_ packet: Data) throws -> Frame {
        (bytes, position) = (Array(packet), 0)
        var frame = Frame()
        let element = try bits(3)
        guard element < 2, try bits(4) == 0 else { throw Failure.unexpected("element \(element)") }
        if element == 1 {
            guard try bits(1) == 1 else { throw Failure.unexpected("two windows") }
            try window(&frame)
            let mask = try bits(2)
            guard mask < 3 else { throw Failure.unexpected("mask") }
            frame.mixed = try frame.groups.map { _ in try (0 ..< frame.bands).map { _ in try mask == 1 ? bits(1) == 1 : mask == 2 } }
        }
        for _ in 0 ... element { try channel(&frame) }
        guard try bits(3) == 7, bytes.count * 8 - position < 8, try bits(bytes.count * 8 - position) == 0 else { throw Failure.unexpected("end") }
        if element == 1 { unmix(&frame) }
        return frame
    }

    private mutating func window(_ frame: inout Frame) throws {
        guard try bits(1) == 0 else { throw Failure.unexpected("reserved bit") }
        (frame.sequence, frame.shape) = try (bits(2), bits(1))
        frame.bands = try bits(frame.sequence == 2 ? 4 : 6)
        guard frame.bands <= widths(frame).count else { throw Failure.unexpected("\(frame.bands) bands") }
        if frame.sequence == 2 {
            for _ in 1 ..< 8 {
                if try bits(1) == 1 { frame.groups[frame.groups.count - 1] += 1 } else { frame.groups.append(1) }
            }
        } else if try bits(1) != 0 { throw Failure.unexpected("prediction") }
    }

    private func widths(_ frame: Frame) -> [Int] { AACBands.widths(rate: rate, isShort: frame.sequence == 2) ?? [] }

    private mutating func channel(_ frame: inout Frame) throws {
        var channel = Channel(), factor = try bits(8)
        if frame.mixed.isEmpty { try window(&frame) }
        let width = frame.sequence == 2 ? 3 : 5
        for _ in frame.groups {
            var books: [Int] = []
            while books.count < frame.bands {
                let book = try bits(4)
                var (length, part) = (0, 0)
                repeat {
                    part = try bits(width)
                    length += part
                } while part == 1 << width - 1
                guard book < 12, length > 0, books.count + length <= frame.bands else { throw Failure.unexpected("section") }
                books += [Int](repeating: book, count: length)
            }
            channel.books.append(books)
        }
        for books in channel.books {
            channel.factors.append(try books.map { book in
                guard book > 0 else { return 0 }
                factor += try symbol(Self.factors) - 60
                guard (0 ... 255).contains(factor) else { throw Failure.unexpected("factor \(factor)") }
                return factor
            })
        }
        guard try bits(3) == 0 else { throw Failure.unexpected("tools") }
        var first = 0
        for (group, count) in frame.groups.enumerated() {
            var offset = 0
            for (band, width) in widths(frame).prefix(frame.bands).enumerated() {
                if channel.books[group][band] > 0 {
                    let scale = pow(2, Double(channel.factors[group][band] - 100) / 4)
                    for window in first ..< first + count {
                        let values = try levels(channel.books[group][band], count: width)
                        for (index, value) in values.enumerated() {
                            channel.lines[window * 128 + offset + index] = (value < 0 ? -1 : 1) * pow(Double(abs(value)), 4 / 3) * scale
                        }
                    }
                }
                offset += width
            }
            first += count
        }
        frame.channels.append(channel)
    }

    private mutating func levels(_ book: Int, count: Int) throws -> [Int] {
        let (base, size) = [(3, 4), (3, 4), (3, 4), (3, 4), (9, 2), (9, 2), (8, 2), (8, 2), (13, 2), (13, 2), (17, 2)][book - 1]
        let isSigned = [1, 2, 5, 6].contains(book)
        var result: [Int] = []
        while result.count < count {
            var symbol = try symbol(Self.spectrum[book - 1])
            var part = (0 ..< size).map { _ -> Int in
                defer { symbol /= base }
                return symbol % base - (isSigned ? base / 2 : 0)
            }
            part.reverse()
            if !isSigned { for index in part.indices where part[index] != 0 { part[index] *= try bits(1) == 1 ? -1 : 1 } }
            if book == 11 {
                for index in part.indices where abs(part[index]) == 16 {
                    var width = 4
                    while try bits(1) == 1 { width += 1 }
                    guard width < 13 else { throw Failure.unexpected("escape") }
                    part[index] = try part[index].signum() * (1 << width | bits(width))
                }
            }
            result += part
        }
        return result
    }

    private func unmix(_ frame: inout Frame) {
        var first = 0
        for (group, count) in frame.groups.enumerated() {
            var offset = 0
            for (band, width) in widths(frame).prefix(frame.bands).enumerated() {
                if frame.mixed[group][band] {
                    for line in (first ..< first + count).flatMap({ $0 * 128 + offset ..< $0 * 128 + offset + width }) {
                        let (middle, side) = (frame.channels[0].lines[line], frame.channels[1].lines[line])
                        (frame.channels[0].lines[line], frame.channels[1].lines[line]) = (middle + side, middle - side)
                    }
                }
                offset += width
            }
            first += count
        }
    }
}
