import Foundation
import TelegramRust

final class PortableLanguageRecognition: PlatformLanguageRecognition {
    static let shared = PortableLanguageRecognition()
    private static let analyzedLength = 512

    let languages: [PlatformLanguage]

    private init() {
        let bytes = telegram_language_codes(0, [], 0).bytes ?? []
        languages = String(decoding: bytes, as: UTF8.self).split(separator: " ").map { PlatformLanguage(rawValue: String($0)) }
    }

    func sentences(in text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        guard let bytes = telegram_language_sentences(0, text, text.utf8.count).bytes, bytes.count.isMultiple(of: 8) else { return [] }
        var parts: [String] = []
        parts.reserveCapacity(bytes.count / 8)
        var start = text.startIndex, offset = 0
        let total = text.utf8.count
        for index in stride(from: 0, to: bytes.count, by: 8) {
            let raw = bytes[index ..< index + 8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard raw <= UInt64(total) else { return [] }
            let end = Int(raw)
            guard end >= offset else { return [] }
            let next = text.utf8.index(start, offsetBy: end - offset)
            parts.append(String(text[start ..< next]))
            (start, offset) = (next, end)
        }
        return parts
    }

    func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double] {
        let limit = min(maximum, languages.count)
        guard limit > 0, !text.isEmpty else { return [:] }
        let sample = text.utf8.count <= Self.analyzedLength ? text : String(text.prefix(Self.analyzedLength))
        let simple = sample.utf8.allSatisfy { $0 < 0x80 } || sample.unicodeScalars.allSatisfy(Self.isSimple)
        let input = simple ? sample : sample.precomposedStringWithCompatibilityMapping.lowercased()
        var output = [UInt64](repeating: 0, count: limit * 2)
        guard telegram_language_hypotheses(simple ? 1 : 0, input, input.utf8.count, &output, output.count * 8) == TELEGRAM_RUST_DONE else { return [:] }
        var result: [PlatformLanguage: Double] = [:]
        result.reserveCapacity(limit)
        for index in 0 ..< limit {
            let bits = output[index * 2 + 1]
            if bits == 0 { break }
            let raw = output[index * 2]
            guard raw < UInt64(languages.count) else { return [:] }
            result[languages[Int(raw)]] = Double(bitPattern: bits)
        }
        return result
    }

    func probabilityOfAnotherLanguage(in text: String, than isTarget: (PlatformLanguage) -> Bool) -> Double {
        hypotheses(for: text, maximum: 2).reduce(0) { isTarget($1.key) ? $0 : $0 + $1.value }
    }

    static func isSimple(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0 ..< 0xA0, 0xC0 ... 0x12F, 0x134 ... 0x137, 0x139 ... 0x13E, 0x141 ... 0x148, 0x14A ... 0x177, 0x179 ... 0x17E, 0x1A0, 0x1A1, 0x1AF, 0x1B0, 0x1EA0 ... 0x1EF9: return true
        case 0x400 ... 0x45F, 0x490 ... 0x4BF, 0x4D0 ... 0x52F, 0x620 ... 0x64A, 0x679 ... 0x6D3, 0x900 ... 0x939, 0x93E ... 0x94D, 0x964, 0x965: return true
        case 0x2013, 0x2014, 0x2018 ... 0x201E, 0x3001, 0x3002, 0x3041 ... 0x3096, 0x30A1 ... 0x30FC, 0x4E00 ... 0x9FFF, 0xAC00 ... 0xD7A3, 0xFE0F, 0x1F300 ... 0x1FAFF: return true
        default: return false
        }
    }
}
