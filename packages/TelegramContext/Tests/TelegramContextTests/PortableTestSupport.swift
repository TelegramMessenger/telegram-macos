import Foundation

func liveBlocks() -> Int {
    #if os(macOS)
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return Int(statistics.blocks_in_use)
    #else
    return 0
    #endif
}

#if !canImport(ObjectiveC)
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
