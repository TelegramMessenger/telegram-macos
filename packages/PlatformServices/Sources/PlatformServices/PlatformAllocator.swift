import Foundation

#if canImport(Glibc)
@_silgen_name("malloc_trim") private func malloc_trim(_ padding: Int) -> Int32
@_silgen_name("mallopt") private func mallopt(_ option: Int32, _ value: Int32) -> Int32
#endif

public enum PlatformAllocator {
    public static func shareFewPools() {
        #if canImport(Glibc)
        let mostPools: Int32 = -8
        _ = mallopt(mostPools, 4)
        #endif
    }

    public static func releaseFreeMemory() -> Int {
        #if canImport(Darwin)
        return malloc_zone_pressure_relief(nil, 0)
        #elseif canImport(Glibc)
        let usage = Platform.current.processUsage, before = usage.memoryBytes ?? 0
        _ = malloc_trim(0)
        return max(0, before - (usage.memoryBytes ?? before))
        #else
        return 0
        #endif
    }
}
