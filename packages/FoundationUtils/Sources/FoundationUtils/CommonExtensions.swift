import Foundation

public func freeSystemGigabytes(at path: String = "/") -> UInt64? {
    let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path)
    
    if let freeBytes = attrs?[FileAttributeKey.systemFreeSize] as? UInt64 {
        return freeBytes / 1073741824
    }
    return nil
}

public extension Int32 {
    static var secondsInDay: Int32 {
        return 60 * 60 * 24
    }
    static var secondsInWeek: Int32 {
        return secondsInDay * 7
    }
    static var secondsInMonth: Int32 {
        return secondsInDay * 31
    }
}

public func arc4random64() -> Int64 {
    return Int64.random(in: Int64.min ... Int64.max)
}
