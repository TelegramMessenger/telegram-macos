import ClientNative
import Foundation

public func Crc32(_ data: Data) -> UInt32 {
    return pc_crc32([UInt8](data), data.count)
}
