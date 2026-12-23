import XCTest
@testable import SceneEffects

final class PremiumSceneTests: XCTestCase {
    func testOnlyKnownScenesHaveADocument() {
        for name in ["goldenStar", "premiumStar", "businessCoin", "affiliateCoin"] {
            XCTAssertEqual(PremiumScene.look("scene:" + name)?.document, "star")
        }
        for name in ["swirlStars", "fasterStars", "badgeStars"] {
            XCTAssertEqual(PremiumScene.look("premiumScene:" + name)?.document, "particles")
        }
        for image in ["", "unknown", "scene", "scene:", "scene:unknown", "premiumScene:dataRain", "sticker:goldenStar"] {
            XCTAssertNil(PremiumScene.look(image), image)
        }
    }
}
