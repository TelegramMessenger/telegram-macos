import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTelegramAddons
@testable import LoomCompilerXPC

final class SandboxEffectsTests: XCTestCase {
    func compile(_ source: String) throws -> Document {
        try LoomCompiler.compile(source, prelude: LoomAddonPrelude.source, libraries: LoomPluginLibraries.declarations(), trust: .user)
    }

    func refusal(_ source: String, _ profile: LoomSandboxViews.Profile = .plugin) throws -> String? {
        LoomSandboxViews.violation(try compile(source), profile: profile)
    }

    let pile = """
    import p2d
    state pieces = range(40)
    state falling = false
    on clear() { falling = true; p2d.burst(100, 200, 12, 300, ["secondary", "#8e8e93"]) }
    VStack {
        if falling {
            Physics(gravity: [0, 2600], hz: 120, maxBodies: 300) {
                for i in pieces key i { Text("ab").offset(x: i * 8, y: 0).body(.dynamic, restitution: 0.3, spin: 90).id("p" + str(i)) }
                Circle().frame(width: 30, height: 30).offset(x: 300, y: 260).body(.kinematic, velocity: [-900, 0]).id("chomper")
            }.frame(width: 360, height: 300)
        }
        Particles(birthRate: 300, lifetime: 0.8, lifetimeRange: 0.4, velocity: 120, duration: 0.3, color: "secondary").frame(width: 40, height: 40)
    }
    """

    func testOneShotPhysicsAndParticlesAreAcceptedInPages() throws {
        let document = try compile(pile)
        XCTAssertNil(LoomSandboxViews.violation(document, profile: .plugin))
        XCTAssertNil(LoomPluginLibraries.declarations().violation(document, trust: .user), "p2d is an add-on library")
    }

    func testContinuousFormsAreRefusedWithAReason() throws {
        let tick = try refusal("state t = 0\non tick(dt) { t += dt }\nPhysics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }")
        XCTAssertTrue(tick?.contains("on tick is a continuous game loop") == true, tick ?? "")
        let camera = try refusal("Physics(camera: .fixed(at: [0, 0])) { Rectangle().frame(width: 10, height: 10).body(.dynamic) }")
        XCTAssertTrue(camera?.contains("Physics(camera:) belongs to games that run continuously") == true, camera ?? "")
        XCTAssertTrue(try refusal("Physics(timeScale: 4) { Rectangle().frame(width: 10, height: 10) }")?.contains("timeScale") == true)
        XCTAssertTrue(try refusal("Physics(maxBodies: 1000) { Rectangle().frame(width: 10, height: 10) }")?.contains("at most 300 bodies") == true)
        XCTAssertTrue(try refusal("Physics(hz: 240) { Rectangle().frame(width: 10, height: 10) }")?.contains("120") == true)
        XCTAssertNil(try refusal("VStack { Physics { Text(\"a\") }\nPhysics { Text(\"b\") } }"), "several containers are separate worlds")
        let five = (0..<5).map { _ in "Physics { Text(\"a\") }" }.joined(separator: "\n")
        XCTAssertTrue(try refusal("VStack {\n\(five)\n}")?.contains("at most 4 Physics containers") == true)
        XCTAssertNotNil(try refusal("VStack { for i in [1, 2] key i { Physics { Text(\"a\") } } }"))
        XCTAssertFalse(LoomSandboxViews.deniedProps(.plugin).contains(.game), "Sprite is checked by LoomSandboxEffects")
        XCTAssertTrue(LoomSandboxViews.deniedProps(.pluginBackground).contains(.game))
        XCTAssertTrue(LoomSandboxViews.deniedProps(.overlay).contains(.game))
    }

    func testContinuousContainersAllowGameLoops() throws {
        XCTAssertNil(try refusal("""
        import p2d
        state t = 0
        on tick(dt) { t += dt }
        on fixedTick(dt) { }
        on walk() { p2d.steer("cow", 200, 100, 60) }
        VStack {
            Physics(continuous: true, gravity: [0, 0], world: [800, 600], camera: .follow("cow"), tickHz: 30, timeScale: 1) {
                Rectangle().frame(width: 10, height: 10).body(.dynamic).id("cow")
            }.frame(height: 200)
            Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }.frame(height: 100)
        }
        """))
        XCTAssertTrue(try refusal("Physics(continuous: true, hz: 120) { Rectangle().frame(width: 10, height: 10) }")?.contains("at most 60 times") == true)
        XCTAssertTrue(try refusal("Physics(continuous: true, maxBodies: 400) { Rectangle().frame(width: 10, height: 10) }")?.contains("at most 320 bodies") == true)
        let mixed = try refusal("VStack {\nPhysics(continuous: true) { Text(\"a\") }\nPhysics(world: [10, 10]) { Text(\"b\") }\n}")
        XCTAssertTrue(mixed?.contains("add continuous: true") == true, mixed ?? "")
        XCTAssertTrue(LoomSandboxViews.effectsGuide.contains("continuous: true"))
    }

    let cow = """
    pixels cowArt(palette: ["w": "#ffffff", "k": "#222222"], size: [8, 4], data: \"\"\"
    wkkw wwww
    wwww wkkw
    kwwk kwwk
    .ww. .ww.
    \"\"\")
    spritesheet cow(image: "cowArt", frame: 4, clips: ["idle": ["frames": [0]], "walk": ["frames": [0, 1], "fps": 8]])
    """

    func testSpritesNeedPixelsArtAndAContinuousWorld() throws {
        XCTAssertNil(try refusal(cow + "\nstate clip = \"idle\"\nPhysics(continuous: true) { Sprite(\"cow\", clip: clip).frame(width: 16, height: 16).body(.dynamic).id(\"cow\") }"))
        XCTAssertNil(try refusal(cow + "\nPhysics(continuous: true) { Sprite(\"cow\").frame(width: 16, height: 16) }"))
        let oneShot = try refusal(cow + "\nPhysics { Sprite(\"cow\").frame(width: 16, height: 16) }")
        XCTAssertTrue(oneShot?.contains("Physics(continuous: true)") == true, oneShot ?? "")
        let atlas = try refusal("spritesheet hero(image: \"hero.png\", frame: 16, columns: 4, clips: [\"idle\": [\"frames\": [0]]])\nPhysics(continuous: true) { Sprite(\"hero\").frame(width: 16, height: 16) }")
        XCTAssertTrue(atlas?.contains("pixels art") == true, atlas ?? "")
        let tiles = try refusal(cow + "\ntilemap level(tileset: \"cowArt\", tile: 4, legend: [\"#\": 0], data: \"\"\"\n##\n\"\"\")\nPhysics(continuous: true) { Tilemap(\"level\") }")
        XCTAssertTrue(tiles?.contains("Tilemap") == true, tiles ?? "")
        XCTAssertNotNil(try refusal(cow + "\nSprite(\"cow\")", .pluginBackground))
    }

    func testParticlesFireOnceWithinTheBudget() throws {
        let long = try refusal("Particles(birthRate: 6, lifetime: 12)")
        XCTAssertTrue(long?.contains("live at most 2 s") == true, long ?? "")
        XCTAssertNotNil(try refusal("Particles(birthRate: 10, lifetime: 1.5, lifetimeRange: 1)"), "lifetime + range")
        XCTAssertNotNil(try refusal("Particles(birthRate: 10, lifetime: 1, duration: 3)"), "emission at most 0.5 s")
        let crowd = try refusal("Particles(birthRate: 2000, lifetime: 1, duration: 0.5)")
        XCTAssertTrue(crowd?.contains("the limit is 300") == true, crowd ?? "")
        XCTAssertNotNil(try refusal("state rate = 10\nParticles(birthRate: rate, lifetime: 1)"), "literal options")
        XCTAssertNotNil(try refusal("Particles(birthRate: 10, lifetime: 1, image: \"AppIcon\")"), "listed symbols only")
        XCTAssertNotNil(try refusal("Particles(engine: \"spritekit\", birthRate: 10, lifetime: 1)"), "no SpriteKit")
        XCTAssertNotNil(try refusal("VStack { for i in [1, 2] key i { Particles(birthRate: 1, lifetime: 1) } }"), "no emitters in loops")
        let five = (0..<5).map { _ in "Particles(birthRate: 1, lifetime: 1)" }.joined(separator: "\n")
        XCTAssertNotNil(try refusal("VStack {\n\(five)\n}"), "at most 4 emitters")
        XCTAssertNil(try refusal("state on = false\nZStack { if on { Particles(birthRate: 600, lifetime: 1, duration: 0.5, cells: [[\"image\": \"sparkle\"]]) } }"))
    }

    func testBackgroundEntriesAndOverlaysKeepPhysicsBlocked() throws {
        let physics = "Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }"
        XCTAssertTrue(try refusal(physics, .pluginBackground)?.contains("background entries have no visible view") == true)
        XCTAssertTrue(try refusal(physics, .overlay)?.contains("screen overlays") == true)
        XCTAssertNotNil(try refusal("Particles(birthRate: 1, lifetime: 1)", .pluginBackground))
        XCTAssertFalse(LoomSandboxViews.notAllowed(.plugin).contains("Particles ("))
        XCTAssertTrue(LoomSandboxViews.effectsGuide.contains("one-shot"))
    }
}
