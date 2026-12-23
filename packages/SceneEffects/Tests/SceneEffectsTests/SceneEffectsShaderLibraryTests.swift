import Metal
import LoomAppKit
import XCTest
@testable import SceneEffects

final class SceneEffectsShaderLibraryTests: XCTestCase {
    private static let dustFunctions: Set<String> = ["dustEffectInitializeParticle", "dustEffectUpdateParticle", "dustEffectVertex", "dustEffectFragment"]
    private static let themeDissolveFunctions: Set<String> = ["themeDissolveVertex", "themeDissolveFragment"]
    private static let diamondFunctions: Set<String> = ["diamondVertex", "diamondFragment", "gramDiamondCompositeVertex", "gramDiamondCompositeFragment"]
    func testTheBundleLibraryHoldsTheDustThemeDissolveAndDiamondShaders() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let names = Set(try XCTUnwrap(DustShaders.library(device: device)).functionNames)
        XCTAssertEqual(Self.dustFunctions.union(Self.themeDissolveFunctions).union(Self.diamondFunctions).subtracting(names), [])
        let theme = try XCTUnwrap(ThemeDissolveRenderer.shared).library
        XCTAssertEqual(Self.themeDissolveFunctions.subtracting(theme.functionNames), [])
        XCTAssertNotNil(ThemeDissolveRenderer.shared)
        let compiled = names.contains("dustEffectUpdateParticle")
        XCTAssertEqual(DustLayer.DustComputeState(device: device) != nil, compiled)
        #if arch(arm64)
        XCTAssertEqual(DustLayer.isAvailable, try compiled && DustEffectsTests.appleChipGeneration() >= 2)
        XCTAssertEqual(LoomAppleSilicon.generation, try DustEffectsTests.appleChipGeneration())
        #else
        XCTAssertFalse(DustLayer.isAvailable)
        #endif
    }
}
