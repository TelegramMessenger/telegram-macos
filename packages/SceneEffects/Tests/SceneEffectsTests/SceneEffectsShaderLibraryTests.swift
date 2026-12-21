import Metal
import XCTest
@testable import SceneEffects

final class SceneEffectsShaderLibraryTests: XCTestCase {
    private static let dustFunctions: Set<String> = ["dustEffectInitializeParticle", "dustEffectUpdateParticle", "dustEffectVertex", "dustEffectFragment"]
    private static let themeDissolveFunctions: Set<String> = ["themeDissolveVertex", "themeDissolveFragment"]
    private static let diamondFunctions: Set<String> = ["diamondVertex", "diamondFragment", "gramDiamondCompositeVertex", "gramDiamondCompositeFragment"]
    private static let liquidGlassFunctions: Set<String> = ["liquidGlassShapesVertex", "liquidGlassShapesContentFragment", "liquidGlassCrestKernel", "liquidGlassRadialKernel"]
    func testTheBundleLibraryHoldsTheDustThemeDissolveDiamondAndLiquidGlassShaders() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let names = Set(try XCTUnwrap(metalLibrary(device: device)).functionNames)
        XCTAssertEqual(Self.dustFunctions.union(Self.themeDissolveFunctions).union(Self.diamondFunctions).union(Self.liquidGlassFunctions).subtracting(names), [])
        let theme = try XCTUnwrap(ThemeDissolveRenderer.library(device))
        XCTAssertEqual(Self.themeDissolveFunctions.subtracting(theme.functionNames), [])
        XCTAssertNotNil(ThemeDissolveRenderer.shared)
        let compiled = names.contains("dustEffectUpdateParticle")
        XCTAssertEqual(DustLayer.DustComputeState(device: device) != nil, compiled)
        #if arch(arm64)
        XCTAssertEqual(DustLayer.isAvailable, try compiled && DustEffectsTests.appleChipGeneration() >= 2)
        if isChipM2OrHigher() { XCTAssertTrue(DustLayer.isAvailable) }
        #else
        XCTAssertFalse(DustLayer.isAvailable)
        #endif
    }
}
