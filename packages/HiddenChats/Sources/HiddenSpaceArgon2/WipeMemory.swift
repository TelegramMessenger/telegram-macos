#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public func wipeMemory(_ bytes: inout [UInt8]) {
    #if canImport(Darwin)
    _ = memset_s(&bytes, bytes.count, 0, bytes.count)
    #elseif canImport(Glibc)
    explicit_bzero(&bytes, bytes.count)
    #else
    overwrite(&bytes, with: 0)
    #endif
}

#if !canImport(Darwin) && !canImport(Glibc)
@inline(never)
private func overwrite(_ values: inout [UInt8], with zero: UInt8) {
    var index = values.startIndex
    while index != values.endIndex {
        values[index] = zero
        values.formIndex(after: &index)
    }
}
#endif
