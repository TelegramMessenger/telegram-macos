@_exported import Foundation
@_exported import PortablePOSIX
#if canImport(FoundationNetworking)
@_exported import FoundationNetworking
#endif

#if !canImport(Darwin)
public let kCFAbsoluteTimeIntervalSince1970 = Date.timeIntervalBetween1970AndReferenceDate

public func CFAbsoluteTimeGetCurrent() -> Double {
    return Date().timeIntervalSinceReferenceDate
}

public func CACurrentMediaTime() -> Double {
    return ProcessInfo.processInfo.systemUptime
}

public extension NSMutableString {
    func appendFormat(_ format: String, _ values: CVarArg...) {
        self.append(String(format: format, arguments: values))
    }
}

public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
    return try body()
}
#endif

public extension NSNumber {
    var isBoolean: Bool {
        return ["B", "c"].contains(String(cString: self.objCType))
    }
}

public func posix_open(_ path: String, _ flags: Int32) -> Int32 {
    return posix_open(path, flags, 0)
}

public func posix_fcntl(_ descriptor: Int32, _ command: Int32) -> Int32 {
    return posix_fcntl(descriptor, command, 0)
}

public final class LAContext {
    public init() {
    }
}
