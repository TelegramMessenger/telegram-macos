import Foundation
import PlatformServices

public struct WindowsTextPicture: Equatable {
    public let width: Int
    public let height: Int
    public let gray: [UInt8]
}

public struct WindowsTextWord {
    public let text: String
    public let frame: CGRect

    public init(text: String, frame: CGRect) {
        self.text = text
        self.frame = frame
    }
}

public struct WindowsTextPage {
    public let lines: [[WindowsTextWord]]
    public let angle: Double

    public init(lines: [[WindowsTextWord]], angle: Double = 0) {
        self.lines = lines
        self.angle = angle
    }
}

public protocol WindowsTextHost: AnyObject {
    var languages: [String] { get }
    var maximumSide: Int { get }
    func read(_ picture: WindowsTextPicture, language: String) -> WindowsTextPage?
}

public final class WindowsTextReader {
    public typealias Reading = (text: String, topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint, boundingBox: CGRect)

    public enum Failure: Error {
        case picture, cancelled, unavailable
    }

    private static let maximumPixels = 1 << 26, maximumLines = 4096, maximumOtherScripts = 4, enlargedSide = 1600
    private static let otherScripts: Set<String> = ["ar", "be", "bg", "el", "fa", "he", "hi", "ja", "kk", "ko", "mk", "mn", "ru", "sr", "th", "uk", "zh"]
    private static let lookalikes = Set("аегдиопрстуіјѕАБВГЕЖЗИКЛМНОПРСТУХШЫЬЮІЈЅ".unicodeScalars)

    private let host: WindowsTextHost
    private let lock = NSLock()
    private var isCancelled = false

    public init(host: WindowsTextHost) { self.host = host }

    public func cancel() { lock.withLock { isCancelled = true } }

    public func read(_ image: PlatformImage) throws -> [Reading] {
        let languages = host.languages
        guard !languages.isEmpty else { return [] }
        guard let picture = WindowsTextPicture(image, maximumPixels: Self.maximumPixels, maximumSide: host.maximumSide, enlargedSide: Self.enlargedSide)
        else { throw Failure.picture }
        let page = try page(of: picture, languages: languages)
        return page.lines.lazy.compactMap { Self.reading($0, angle: page.angle, in: picture) }.prefix(Self.maximumLines).map { $0 }
    }

    private func page(of picture: WindowsTextPicture, languages: [String]) throws -> WindowsTextPage {
        var best: (page: WindowsTextPage, own: [Unicode.Scalar], letters: Int)?, answered = false
        func read(_ language: String) throws -> WindowsTextPage? {
            guard !lock.withLock({ isCancelled }) else { throw Failure.cancelled }
            let page = host.read(picture, language: language)
            guard !lock.withLock({ isCancelled }) else { throw Failure.cancelled }
            answered = answered || page != nil
            return page
        }
        for language in languages.lazy.filter(Self.hasOtherScript).prefix(Self.maximumOtherScripts) {
            guard let page = try read(language) else { continue }
            let letters = page.lines.joined().flatMap(\.text.unicodeScalars).filter(\.properties.isAlphabetic), own = letters.filter { !Self.isLatin($0) }
            if own.count > best?.own.count ?? -1 { best = (page, own, letters.count) }
        }
        let mixed = best.flatMap { !$0.own.isEmpty && $0.own.count * 10 >= $0.letters ? $0 : nil }
        if let mixed, !mixed.own.allSatisfy(Self.lookalikes.contains) { return mixed.page }
        let latin = languages.filter { !Self.hasOtherScript($0) }
        if let language = latin.first, let page = try read(language), !page.lines.isEmpty || best == nil,
           mixed.map({ Self.isLikelier(page, in: ["en"] + latin, than: $0.page) }) ?? true { return page }
        guard answered else { throw Failure.unavailable }
        return best?.page ?? WindowsTextPage(lines: [])
    }

    private static func hasOtherScript(_ language: String) -> Bool {
        let parts = language.lowercased().split(separator: "-").map(String.init)
        return otherScripts.contains(parts.first ?? "") && !parts.contains("latn")
    }

    private static func isLikelier(_ latin: WindowsTextPage, in languages: [String], than page: WindowsTextPage) -> Bool {
        let doubtful = page.lines.joined().filter { $0.text.unicodeScalars.contains(where: lookalikes.contains) }
        let same = latin.lines.joined().filter { word in doubtful.contains { isMiddle(of: $0.frame, in: word.frame) } }
        guard let own = likelihood(of: doubtful, in: hasOtherScript), let other = likelihood(of: same, in: { code in languages.contains { $0.hasPrefix(code) } }) else { return false }
        return other > own
    }

    private static func isMiddle(of inner: CGRect, in outer: CGRect) -> Bool {
        let x = inner.origin.x + inner.size.width / 2 - outer.origin.x, y = inner.origin.y + inner.size.height / 2 - outer.origin.y
        return x >= 0 && x < outer.size.width && y >= 0 && y < outer.size.height
    }

    private static func likelihood(of words: [WindowsTextWord], in isAsked: (String) -> Bool) -> Double? {
        let languages = Platform.current.languageRecognition.hypotheses(for: words.map(\.text).joined(separator: " "), maximum: .max)
        return languages.filter { isAsked($0.key.rawValue) }.values.max()
    }

    private static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x370 || (0x1E00 ... 0x1EFF).contains(scalar.value) || (0xFB00 ... 0xFB06).contains(scalar.value)
    }

    private static func isUnspaced(_ scalar: Unicode.Scalar?) -> Bool {
        guard let value = scalar?.value else { return false }
        return (0x2E80 ... 0x31FF).contains(value) || (0x3400 ... 0x9FFF).contains(value) || (0xF900 ... 0xFAFF).contains(value)
            || (0xFF00 ... 0xFFEF).contains(value) || (0x20000 ... 0x3FFFF).contains(value)
    }

    private static func reading(_ words: [WindowsTextWord], angle: Double, in picture: WindowsTextPicture) -> Reading? {
        let words = words.filter { word in
            !word.text.isEmpty && [word.frame.origin.x, word.frame.origin.y, word.frame.size.width, word.frame.size.height].allSatisfy(\.isFinite)
        }
        guard let first = words.first else { return nil }
        let text = words.dropFirst().reduce(first.text) { text, word in
            text + (isUnspaced(text.unicodeScalars.last) && isUnspaced(word.text.unicodeScalars.first) ? "" : " ") + word.text
        }
        let across = words.flatMap { [$0.frame.origin.x, $0.frame.origin.x + $0.frame.size.width] }.sorted(), down = words.flatMap { [$0.frame.origin.y, $0.frame.origin.y + $0.frame.size.height] }.sorted()
        let (left, right, top, bottom) = (across[0], across[across.count - 1], down[0], down[down.count - 1])
        let turn = (angle.isFinite ? angle : 0) * .pi / 180, middle = CGPoint(x: Double(picture.width) / 2, y: Double(picture.height) / 2)
        func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let x = Double(x - middle.x), y = Double(y - middle.y)
            return CGPoint(x: min(1, max(0, 0.5 + (x * cos(turn) - y * sin(turn)) / Double(picture.width))),
                           y: min(1, max(0, 0.5 - (x * sin(turn) + y * cos(turn)) / Double(picture.height))))
        }
        let (topLeft, topRight, bottomLeft, bottomRight) = (place(left, top), place(right, top), place(left, bottom), place(right, bottom))
        let xs = [topLeft.x, topRight.x, bottomLeft.x, bottomRight.x].sorted(), ys = [topLeft.y, topRight.y, bottomLeft.y, bottomRight.y].sorted()
        return (text, topLeft, topRight, bottomLeft, bottomRight, CGRect(origin: CGPoint(x: xs[0], y: ys[0]), size: CGSize(width: xs[3] - xs[0], height: ys[3] - ys[0])))
    }
}

extension WindowsTextPicture {
    init?(_ image: PlatformImage, maximumPixels: Int, maximumSide: Int, enlargedSide: Int) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, maximumSide > 0, width <= maximumPixels / height, let pixels = image.pixels?.premultipliedRGBA,
              pixels.count == width * height * 4 else { return nil }
        let gray = Self.gray([UInt8](pixels), count: width * height)
        let longest = max(width, height), step = (longest - 1) / maximumSide + 1
        if step > 1 {
            guard min(width, height) >= step else { return nil }
            self = Self.shrunk(gray, width: width, height: height, step: step)
        } else if longest <= enlargedSide, longest <= maximumSide / 2 {
            self = Self.doubled(gray, width: width, height: height)
        } else {
            self.init(width: width, height: height, gray: gray)
        }
    }

    private static func gray(_ pixels: [UInt8], count: Int) -> [UInt8] {
        var gray = [UInt8](repeating: 0, count: count), light = 0, cover = 0
        for index in 0 ..< count {
            let start = index * 4
            let value = (Int(pixels[start]) * 77 + Int(pixels[start + 1]) * 150 + Int(pixels[start + 2]) * 29) >> 8
            gray[index] = UInt8(value)
            light += value
            cover += Int(pixels[start + 3])
        }
        guard cover < count * 255, light * 2 < cover else { return gray }
        for index in 0 ..< count { gray[index] = UInt8(min(255, Int(gray[index]) + 255 - Int(pixels[index * 4 + 3]))) }
        return gray
    }

    private static func shrunk(_ gray: [UInt8], width: Int, height: Int, step: Int) -> WindowsTextPicture {
        let (columns, rows) = (width / step, height / step)
        var result = [UInt8](repeating: 0, count: columns * rows)
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                var sum = 0
                for y in row * step ..< (row + 1) * step {
                    for x in column * step ..< (column + 1) * step { sum += Int(gray[y * width + x]) }
                }
                result[row * columns + column] = UInt8(sum / (step * step))
            }
        }
        return WindowsTextPicture(width: columns, height: rows, gray: result)
    }

    private static func doubled(_ gray: [UInt8], width: Int, height: Int) -> WindowsTextPicture {
        var result = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0 ..< height * 2 {
            let near = row / 2 * width, far = min(height - 1, max(0, row / 2 + (row % 2) * 2 - 1)) * width
            for column in 0 ..< width * 2 {
                let x = column / 2, other = min(width - 1, max(0, x + (column % 2) * 2 - 1))
                let sum = 9 * Int(gray[near + x]) + 3 * Int(gray[near + other]) + 3 * Int(gray[far + x]) + Int(gray[far + other])
                result[row * width * 2 + column] = UInt8((sum + 8) >> 4)
            }
        }
        return WindowsTextPicture(width: width * 2, height: height * 2, gray: result)
    }
}
