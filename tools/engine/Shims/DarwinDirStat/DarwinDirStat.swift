import Foundation
import PortablePOSIX

public struct darwin_dirstat {
    public var total_size: Int64 = 0
    public var descendants: UInt64 = 0

    public init() {
    }
}

public func dirstat_np(_ path: String, _ flags: Int32, _ value: inout darwin_dirstat, _ size: Int) -> Int32 {
    value = darwin_dirstat()
    return posix_dirstat(path, &value.total_size, &value.descendants)
}
