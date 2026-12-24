import Darwin
import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

extension RegistrySharingTests {
    func testMergedRegistryDoesNotCopyTheBaseTables() {
        let probe = probeLibrary("probe")
        let actions = (0..<400).map { LoomFunction("tap\($0)", kind: .action, summary: "Base action") }
        let pure = (0..<200).map { LoomFunction("value\($0)", summary: "Base value") }
        let sources = (0..<100).map { LoomFunction("feed\($0)", kind: .source, summary: "Base source") }
        let big = LoomLibrary(name: "big", summary: "Large base registry", functions: actions + pure + sources)
        let base = LoomLibraries([big, probe])
        for function in big.functions {
            switch function.kind {
            case .action: base.implementAction(function.name) { _, _ in }
            case .pure: base.implement(function.name) { _ in .null }
            case .source: base.implementSource(function.name) { _, _, _ in {} }
            case .async: base.implementAsync(function.name) { _, _ in }
            }
        }
        let screen = LoomLibraries([probe])
        install(Probe("screen"), in: screen)

        let count = 200
        func sample(_ make: () -> LoomLibraries) -> (bytes: Int, blocks: Int) {
            autoreleasepool {
                var results: [LoomLibraries] = []
                results.reserveCapacity(count)
                var before = malloc_statistics_t()
                var after = malloc_statistics_t()
                malloc_zone_statistics(nil, &before)
                for _ in 0..<count { results.append(make()) }
                withExtendedLifetime(results) { malloc_zone_statistics(nil, &after) }
                return ((Int(after.size_in_use) - Int(before.size_in_use)) / count,
                        (Int(after.blocks_in_use) - Int(before.blocks_in_use)) / count)
            }
        }
        func shared() -> LoomLibraries { base.merged(with: screen) }
        func copied() -> LoomLibraries { base.merged(with: base.merged(with: screen)) }

        _ = sample(shared)
        _ = sample(copied)
        let measured = sample(shared)
        let control = sample(copied)
        XCTAssertLessThan(measured.bytes, 1_024)
        XCTAssertLessThan(measured.blocks, 4)
        XCTAssertGreaterThanOrEqual(control.bytes, 16 * 1_024)
    }
}
