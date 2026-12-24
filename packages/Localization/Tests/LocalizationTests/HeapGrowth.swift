import XCTest

func withHeapGrowth<Result>(blocks: Int = .max, bytes: Int = .max, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Result) rethrows -> Result {
    #if canImport(Darwin)
    var before = malloc_statistics_t()
    var after = malloc_statistics_t()
    malloc_zone_statistics(nil, &before)
    let result = try body()
    malloc_zone_statistics(nil, &after)
    XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), blocks, file: file, line: line)
    XCTAssertLessThan(Int(after.size_in_use) - Int(before.size_in_use), bytes, file: file, line: line)
    return result
    #else
    return try body()
    #endif
}
