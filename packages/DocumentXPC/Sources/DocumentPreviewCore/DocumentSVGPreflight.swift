import DocumentMessages
import Foundation

public enum DocumentSVGPreflight {
    public static func isAcceptable(_ data: Data) -> Bool {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8),
              !text.contains("<!ENTITY"), !text.contains("<!DOCTYPE") else { return false }
        let document = text.drop { $0 == "\u{feff}" || $0.isWhitespace }
        guard document.hasPrefix("<?xml") else { return true }
        guard let end = document.range(of: "?>") else { return false }
        let declaration = document[..<end.lowerBound]
        guard let encodingKey = declaration.range(of: "encoding") else { return true }
        let assignment = declaration[encodingKey.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard assignment.first == "=" else { return false }
        let quoted = assignment.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quote = quoted.first, quote == "\"" || quote == "'",
              let endQuote = quoted.dropFirst().firstIndex(of: quote) else { return false }
        let encoding = quoted[quoted.index(after: quoted.startIndex) ..< endQuote].lowercased()
        return ["utf-8", "utf8", "us-ascii", "ascii"].contains(encoding)
    }

    public static func isRenderable(prepared data: Data) -> Bool {
        var reader = DocumentWireReader(data: data, offset: 0)
        guard let width = try? reader.integer(), let height = try? reader.integer() else { return false }
        return (1...8192).contains(width) && (1...8192).contains(height)
    }

    public static func isValid(prepared data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return false }
        func word(_ offset: Int) -> UInt32 {
            return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
        guard (1...4096).contains(Int(word(0))) && (1...4096).contains(Int(word(4))) else { return false }
        var offset = 8
        while offset < bytes.count {
            let command = bytes[offset]
            offset += 1
            let count: Int
            let floats: [Int]
            switch command {
            case 1: count = 1; floats = []
            case 2: count = 11; floats = [1, 5]
            case 3, 7 ... 10: count = 0; floats = []
            case 4, 5: count = 8; floats = [0, 4]
            case 6: count = 24; floats = [0, 4, 8, 12, 16, 20]
            default: return false
            }
            guard count <= bytes.count - offset else { return false }
            for index in floats {
                let value = Float(bitPattern: word(offset + index))
                guard value.isFinite, abs(value) <= 1_000_000 else { return false }
            }
            if command == 2 && (bytes[offset + 9] > 2 || bytes[offset + 10] > 2) { return false }
            offset += count
        }
        return true
    }
}
