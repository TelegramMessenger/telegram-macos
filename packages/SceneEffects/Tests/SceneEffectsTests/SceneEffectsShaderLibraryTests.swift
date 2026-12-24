import Metal
import LoomUI
import XCTest
@testable import InteractiveDiamond
@testable import SceneEffects

final class SceneEffectsShaderLibraryTests: XCTestCase {
    private static let diamondFunctions: Set<String> = ["diamondVertex", "diamondFragment", "gramDiamondCompositeVertex", "gramDiamondCompositeFragment"]
    func testTheBundleLibraryHoldsTheDiamondShadersAndDustNeedsTheBuiltInEffects() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let names = Set(try XCTUnwrap(gramDiamondMetalLibrary(device: device)).functionNames)
        XCTAssertEqual(Self.diamondFunctions.subtracting(names), [])
        #if arch(arm64)
        XCTAssertEqual(DustLayer.isAvailable, try LoomShaders.isAvailable && DustEffectsTests.appleChipGeneration() >= 2)
        XCTAssertEqual(AppleChip.generation, try DustEffectsTests.appleChipGeneration())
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
