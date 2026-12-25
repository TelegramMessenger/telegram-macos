import Foundation

enum WindowsText {
    static let maxUTF8Bytes = 1024

    static func sanitize(_ text: String, maxUTF8Bytes: Int = maxUTF8Bytes) -> String {
        guard !text.isEmpty, maxUTF8Bytes > 0 else { return "" }
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(min(text.unicodeScalars.count, maxUTF8Bytes))
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                if !scalars.isEmpty { pendingSpace = true }
                continue
            }
            if scalar.value < 32 || scalar.value == 127 || (0x80 ... 0x9F).contains(scalar.value) {
                continue
            }
            if pendingSpace {
                if scalar == " " { continue }
                if scalars.last != " " { scalars.append(" ") }
                pendingSpace = false
            }
            scalars.append(scalar)
        }
        let cleaned = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        var result = ""
        var usedBytes = 0
        for character in cleaned {
            let count = character.utf8.count
            if usedBytes + count > maxUTF8Bytes { break }
            result.append(character)
            usedBytes += count
        }
        return result
    }
}
