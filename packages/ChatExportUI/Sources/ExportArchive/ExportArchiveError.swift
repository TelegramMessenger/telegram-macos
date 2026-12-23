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
            return ExportFiles.diskFullCodes.contains(code)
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
