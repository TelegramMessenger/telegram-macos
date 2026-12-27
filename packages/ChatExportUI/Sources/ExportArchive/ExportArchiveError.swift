import Foundation

public enum ExportArchiveError: Error, Equatable {
    case cancelled
    case randomUnavailable(Int32)
    case crypto(Int32)
    case io(operation: String, path: String, code: Int32)
    case sizeChanged(String)
    case invalidName(String)
    case insufficientSpace(required: Int64, available: Int64)
    case lowDiskSpace(available: Int64)
    case notADirectory(String)
    case invalidPassword

    public var path: String? {
        switch self {
        case let .io(_, path, _), let .sizeChanged(path), let .invalidName(path), let .notADirectory(path):
            return path
        default:
            return nil
        }
    }

    public var isDiskFull: Bool {
        if case let .io(_, _, code) = self {
            #if os(Windows)
            return code == ENOSPC
            #else
            return code == ENOSPC || code == EDQUOT
            #endif
        }
        return false
    }

    public var isPermissionDenied: Bool {
        if case let .io(_, _, code) = self {
            return code == EACCES || code == EPERM || code == EROFS
        }
        return false
    }
}

package enum ExportWire {
    package static func appendU32(_ value: UInt32, to out: inout [UInt8]) {
        out.append(UInt8(truncatingIfNeeded: value))
        out.append(UInt8(truncatingIfNeeded: value >> 8))
        out.append(UInt8(truncatingIfNeeded: value >> 16))
        out.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    package static func appendU64(_ value: UInt64, to out: inout [UInt8]) {
        for shift in stride(from: 0, to: 64, by: 8) {
            out.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }

    static func appendBytes(_ bytes: [UInt8], to out: inout [UInt8]) {
        appendU32(UInt32(bytes.count), to: &out)
        out.append(contentsOf: bytes)
    }

    package static func appendString(_ string: String, to out: inout [UInt8]) {
        appendU32(UInt32(string.utf8.count), to: &out)
        out.append(contentsOf: string.utf8)
    }

    static func readU32(_ bytes: [UInt8], at offset: inout Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        let value = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        offset += 4
        return value
    }

    static func readI32(_ bytes: [UInt8], at offset: inout Int) -> Int32 {
        Int32(bitPattern: readU32(bytes, at: &offset))
    }

    static func readU64(_ bytes: [UInt8], at offset: inout Int) -> UInt64 {
        guard offset + 8 <= bytes.count else { return 0 }
        var value: UInt64 = 0
        for index in 0 ..< 8 {
            value |= UInt64(bytes[offset + index]) << (index * 8)
        }
        offset += 8
        return value
    }

    static func readI64(_ bytes: [UInt8], at offset: inout Int) -> Int64 {
        Int64(bitPattern: readU64(bytes, at: &offset))
    }

    static func readString(_ bytes: [UInt8], at offset: inout Int) -> String {
        let count = Int(readU32(bytes, at: &offset))
        guard count >= 0, offset + count <= bytes.count else { return "" }
        let text = String(decoding: bytes[offset ..< offset + count], as: UTF8.self)
        offset += count
        return text
    }

    static func decodeError(_ bytes: [UInt8], at offset: inout Int) -> ExportArchiveError {
        guard offset < bytes.count else { return .io(operation: "export", path: "", code: EIO) }
        let tag = bytes[offset]
        offset += 1
        switch tag {
        case 1: return .cancelled
        case 2: return .randomUnavailable(readI32(bytes, at: &offset))
        case 3:
            let operation = readString(bytes, at: &offset)
            let path = readString(bytes, at: &offset)
            let code = readI32(bytes, at: &offset)
            return .io(operation: operation, path: path, code: code)
        case 4: return .sizeChanged(readString(bytes, at: &offset))
        case 5: return .invalidName(readString(bytes, at: &offset))
        case 6:
            let required = readI64(bytes, at: &offset)
            let available = readI64(bytes, at: &offset)
            return .insufficientSpace(required: required, available: available)
        case 7: return .lowDiskSpace(available: readI64(bytes, at: &offset))
        case 8: return .notADirectory(readString(bytes, at: &offset))
        case 9: return .invalidPassword
        default: return .io(operation: "export", path: "", code: EIO)
        }
    }
}
