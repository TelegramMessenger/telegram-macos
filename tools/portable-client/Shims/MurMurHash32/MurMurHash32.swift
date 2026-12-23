import Foundation
@_exported import MurMurHashC

public func murMurHash32Data(_ data: Data) -> Int32 {
    return murMurHashBytes32([UInt8](data), Int32(data.count))
}
