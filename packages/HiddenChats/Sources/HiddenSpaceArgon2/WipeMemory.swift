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

func wipeMemory(_ words: inout [UInt64]) { overwrite(&words, with: 0) }

func wipeMemory(_ blocks: inout ContiguousArray<Argon2Block>) { overwrite(&blocks, with: Argon2Block()) }

@inline(never)
private func overwrite<Values: MutableCollection>(_ values: inout Values, with zero: Values.Element) {
    var index = values.startIndex
    while index != values.endIndex {
        values[index] = zero
        values.formIndex(after: &index)
    }
}
