import Foundation

public enum StrictJSON {
    public struct Failure: Error, Equatable {
        public let message: String
    }

    public static let maximumDepth = 32

    public static func parse(_ data: Data) -> Result<Any, Failure> {
        var parser = Parser(bytes: [UInt8](data))
        do {
            parser.skipSpace()
            let value = try parser.value(depth: 0)
            parser.skipSpace()
            guard parser.index == parser.bytes.count else {
                throw Failure(message: "extra text after the JSON value")
            }
            return .success(value)
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(Failure(message: "invalid JSON"))
        }
    }

    public static func parse(_ text: String) -> Result<Any, Failure> {
        return parse(Data(text.utf8))
    }

    public static func object(_ data: Data) -> Result<[String: Any], Failure> {
        return parse(data).flatMap { value in
            guard let object = value as? [String: Any] else {
                return .failure(Failure(message: "expected a JSON object"))
            }
            return .success(object)
        }
    }

    public static func serialize(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]) else {
            return "null"
        }
        return String(decoding: data, as: UTF8.self)
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
        }

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) {
                index += 1
            }
        }

        func fail(_ message: String) -> Failure {
            return Failure(message: "\(message) at byte \(index)")
        }

        mutating func expect(_ literal: String) throws {
            let expected = Array(literal.utf8)
            guard index + expected.count <= bytes.count, Array(bytes[index ..< index + expected.count]) == expected else {
                throw fail("expected \(literal)")
            }
            index += expected.count
        }

        mutating func value(depth: Int) throws -> Any {
            guard depth <= StrictJSON.maximumDepth else {
                throw fail("nested too deeply")
            }
            guard index < bytes.count else {
                throw fail("unexpected end")
            }
            switch bytes[index] {
            case UInt8(ascii: "{"):
                return try object(depth: depth)
            case UInt8(ascii: "["):
                return try array(depth: depth)
            case UInt8(ascii: "\""):
                return try string()
            case UInt8(ascii: "t"):
                try expect("true")
                return true
            case UInt8(ascii: "f"):
                try expect("false")
                return false
            case UInt8(ascii: "n"):
                try expect("null")
                return NSNull()
            default:
                return try number()
            }
        }

        mutating func object(depth: Int) throws -> [String: Any] {
            index += 1
            var result: [String: Any] = [:]
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
                index += 1
                return result
            }
            while true {
                skipSpace()
                guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else {
                    throw fail("expected a key")
                }
                let key = try string()
                guard result[key] == nil else {
                    throw Failure(message: "the key \"\(key.prefix(40))\" appears twice")
                }
                skipSpace()
                try expect(":")
                skipSpace()
                result[key] = try value(depth: depth + 1)
                skipSpace()
                guard index < bytes.count else {
                    throw fail("unexpected end")
                }
                if bytes[index] == UInt8(ascii: ",") {
                    index += 1
                    continue
                }
                try expect("}")
                return result
            }
        }

        mutating func array(depth: Int) throws -> [Any] {
            index += 1
            var result: [Any] = []
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
                index += 1
                return result
            }
            while true {
                skipSpace()
                result.append(try value(depth: depth + 1))
                skipSpace()
                guard index < bytes.count else {
                    throw fail("unexpected end")
                }
                if bytes[index] == UInt8(ascii: ",") {
                    index += 1
                    continue
                }
                try expect("]")
                return result
            }
        }

        mutating func hex4() throws -> UInt32 {
            guard index + 4 <= bytes.count, let value = UInt32(String(decoding: bytes[index ..< index + 4], as: UTF8.self), radix: 16) else {
                throw fail("bad \\u escape")
            }
            index += 4
            return value
        }

        mutating func string() throws -> String {
            index += 1
            var scalars = String.UnicodeScalarView()
            var start = index
            func flush(_ end: Int) throws {
                guard start < end else { return }
                guard let piece = String(bytes: bytes[start ..< end], encoding: .utf8) else {
                    throw fail("invalid UTF-8")
                }
                scalars.append(contentsOf: piece.unicodeScalars)
            }
            while true {
                guard index < bytes.count else {
                    throw fail("unterminated string")
                }
                let byte = bytes[index]
                if byte == UInt8(ascii: "\"") {
                    try flush(index)
                    index += 1
                    return String(scalars)
                }
                if byte < 0x20 {
                    throw fail("control character in a string")
                }
                if byte == UInt8(ascii: "\\") {
                    try flush(index)
                    index += 1
                    guard index < bytes.count else {
                        throw fail("unterminated escape")
                    }
                    let escape = bytes[index]
                    index += 1
                    switch escape {
                    case UInt8(ascii: "\""): scalars.append("\"")
                    case UInt8(ascii: "\\"): scalars.append("\\")
                    case UInt8(ascii: "/"): scalars.append("/")
                    case UInt8(ascii: "b"): scalars.append("\u{08}")
                    case UInt8(ascii: "f"): scalars.append("\u{0C}")
                    case UInt8(ascii: "n"): scalars.append("\n")
                    case UInt8(ascii: "r"): scalars.append("\r")
                    case UInt8(ascii: "t"): scalars.append("\t")
                    case UInt8(ascii: "u"):
                        var code = try hex4()
                        if (0xD800 ... 0xDBFF).contains(code) {
                            guard index + 6 <= bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u") else {
                                throw fail("lone surrogate")
                            }
                            index += 2
                            let low = try hex4()
                            guard (0xDC00 ... 0xDFFF).contains(low) else {
                                throw fail("lone surrogate")
                            }
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                        } else if (0xDC00 ... 0xDFFF).contains(code) {
                            throw fail("lone surrogate")
                        }
                        guard let scalar = Unicode.Scalar(code) else {
                            throw fail("bad \\u escape")
                        }
                        scalars.append(scalar)
                    default:
                        throw fail("bad escape")
                    }
                    start = index
                    continue
                }
                index += 1
            }
        }

        mutating func number() throws -> Any {
            let begin = index
            if index < bytes.count, bytes[index] == UInt8(ascii: "-") {
                index += 1
            }
            guard index < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(bytes[index]) else {
                throw fail("unexpected character")
            }
            if bytes[index] == UInt8(ascii: "0") {
                index += 1
            } else {
                while index < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(bytes[index]) {
                    index += 1
                }
            }
            var integral = true
            if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
                integral = false
                index += 1
                guard index < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(bytes[index]) else {
                    throw fail("bad number")
                }
                while index < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(bytes[index]) {
                    index += 1
                }
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
                integral = false
                index += 1
                if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                    index += 1
                }
                guard index < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(bytes[index]) else {
                    throw fail("bad number")
                }
                while index < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(bytes[index]) {
                    index += 1
                }
            }
            let text = String(decoding: bytes[begin ..< index], as: UTF8.self)
            if integral, let value = Int(text) {
                return value
            }
            guard let value = Double(text), value.isFinite else {
                throw fail("bad number")
            }
            return value
        }
    }
}
