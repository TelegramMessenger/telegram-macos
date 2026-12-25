import Foundation

enum ImageDecodeWords {
    static let chunkWords = 8192

    static func combine(_ data: Data, into hasher: inout Hasher) {
        let whole = data.count / 8 * 8
        var words = [UInt64](repeating: 0, count: min(chunkWords, whole / 8))
        var offset = 0
        while offset < whole {
            let length = min(words.count * 8, whole - offset)
            (data.dropFirst(offset).prefix(length) as NSData).getBytes(&words, length: length)
            for index in 0 ..< length / 8 {
                hasher.combine(words[index])
            }
            offset += length
        }
        for byte in data.dropFirst(whole) {
            hasher.combine(byte)
        }
    }
}
