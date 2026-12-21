import Foundation

enum ImageDecodeWords {
    static let chunkWords = 8192

    static func combine(_ data: Data, into hasher: inout Hasher) {
        let source = data as NSData
        let whole = data.count / 8 * 8
        var words = [UInt64](repeating: 0, count: min(chunkWords, whole / 8))
        var offset = 0
        while offset < whole {
            let length = min(words.count * 8, whole - offset)
            source.getBytes(&words, range: NSRange(location: offset, length: length))
            for index in 0 ..< length / 8 {
                hasher.combine(words[index])
            }
            offset += length
        }
        var tail = [UInt8](repeating: 0, count: data.count - whole)
        if !tail.isEmpty { source.getBytes(&tail, range: NSRange(location: whole, length: tail.count)) }
        for byte in tail {
            hasher.combine(byte)
        }
    }
}
