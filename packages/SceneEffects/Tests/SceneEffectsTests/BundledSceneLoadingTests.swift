import LoomAppKit
import SceneSimulation
import SceneKit
import XCTest
@testable import SceneEffects

final class BundledSceneLoadingTests: XCTestCase {
    func testRemotePremiumScenesUseBundledTextures() throws {
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Resources/premium").resolvingSymlinksInPath()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, nodes, texture) in [
            ("star2", ["coins_left", "coins_right"], "badgestar.png"),
            ("badge", ["particles_left", "particles_right"], "badgestar.png"),
            ("coin", ["coins_left", "coins_right"], "coin_anim.png"),
            ("lightspeed", ["particles"], "lightstreak.png"),
            ("swirl", ["particles"], "particles.png")
        ] {
            let file = directory.appendingPathComponent("\(name).scn")
            try FileManager.default.copyItem(at: assets.appendingPathComponent(file.lastPathComponent), to: file)
            let scene = try XCTUnwrap(BundledScene.scene(at: file, assets: assets))
            for node in nodes {
                let particles = scene.rootNode.childNode(withName: node, recursively: true)?.particleSystems?.first
                XCTAssertEqual(particles?.particleImage as? URL, assets.appendingPathComponent(texture), "\(name) \(node)")
            }
            if name == "star2" {
                let star = scene.rootNode.childNode(withName: "star", recursively: true)?.geometry?.firstMaterial
                XCTAssertEqual(star?.diffuse.contents as? URL, assets.appendingPathComponent("texture.jpg"))
                XCTAssertEqual(star?.emission.contents as? URL, assets.appendingPathComponent("diagonal_shine.png"))
            }
        }
    }

    func testEmittersStayInASceneThatLoadsBeforeItIsShown() throws {
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Resources/premium").resolvingSymlinksInPath()
        for name in ["fasterStars", "badgeStars", "swirlStars"] {
            let effect = try XCTUnwrap(PremiumParticleScene("premiumScene:\(name)"))
            let scene = try XCTUnwrap(BundledScene.scene(at: assets.appendingPathComponent("\(effect.rawValue).scn"), assets: assets))
            let nodes = try effect.nodes.map { try XCTUnwrap(scene.rootNode.childNode(withName: $0, recursively: false)) }
            let particles = LoomSceneParticles(view: SCNView(frame: .zero))
            particles.install(scene, names: effect.nodes)
            XCTAssertTrue(particles.ready)
            XCTAssertTrue(nodes.allSatisfy { $0.parent === scene.rootNode })
            particles.setOpacity(effect.opacity, reduced: false)
            XCTAssertTrue(nodes.allSatisfy { $0.parent === scene.rootNode })
            particles.setOpacity(0, reduced: true)
            XCTAssertTrue(nodes.allSatisfy { $0.parent == nil })
            particles.setOpacity(effect.opacity, reduced: true)
            XCTAssertTrue(nodes.allSatisfy { $0.parent === scene.rootNode })
        }
    }
}
