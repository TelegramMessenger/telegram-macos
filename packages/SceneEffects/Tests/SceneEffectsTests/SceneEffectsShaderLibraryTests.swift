import Metal
import LoomUI
import XCTest
@testable import InteractiveDiamond
@testable import SceneEffects

final class SceneEffectsShaderLibraryTests: XCTestCase {
    private static let diamondFunctions: Set<String> = ["diamondVertex", "diamondFragment", "gramDiamondCompositeVertex", "gramDiamondCompositeFragment"]

    private static func appleChipGeneration() throws -> Int {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/sysctl")
        process.arguments = ["-n", "machdep.cpu.brand_string"]
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let brand = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return brand.split(whereSeparator: \.isWhitespace).compactMap { $0.first == "M" ? Int($0.dropFirst()) : nil }.first ?? 0
    }

    func testTheBundleLibraryHoldsTheDiamondShadersAndDustNeedsTheBuiltInEffects() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let names = Set(try XCTUnwrap(gramDiamondMetalLibrary(device: device)).functionNames)
        XCTAssertEqual(Self.diamondFunctions.subtracting(names), [])
        #if arch(arm64)
        XCTAssertEqual(DustLayer.isAvailable, try LoomShaders.isAvailable && Self.appleChipGeneration() >= 2)
        XCTAssertEqual(AppleChip.generation, try Self.appleChipGeneration())
        #else
        XCTAssertFalse(DustLayer.isAvailable)
        #endif
    }

    func testDiamondUniformsHaveTheLayoutOfTheShaders() {
        XCTAssertEqual(MemoryLayout<DiamondRenderer.StarUniforms>.stride, 128)
        XCTAssertEqual(MemoryLayout<DiamondRenderer.Uniforms>.stride, 480)
        XCTAssertEqual(MemoryLayout<DiamondRenderer.Uniforms>.offset(of: \.parameters), 192)
    }
}
