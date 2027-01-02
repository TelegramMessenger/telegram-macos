import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class MediaDustTests: WindowTestCase {
    override func setUp() {
        super.setUp()
        LoomFrameClock.assumeVisible = true
        addTeardownBlock { LoomFrameClock.assumeVisible = false }
    }

    func testUltraDarkMaterialKeepsTheSystemGroup() throws {
        let source = "ZStack { Text(\"a\") }.frame(width: 120, height: 30).backdrop(material: \"ultraDark\").cornerRadius(15).id(\"m\")"
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomPlatformView.openPage(document: doc, context: .init(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 300), startsSources: false, rendersInitially: false)
        view.runtime.trust = .app
        view.runtime.activateSources()
        mountWindow(view, titled: true)
        view.updateNow()
        let m = try XCTUnwrap(try layer(view, "m").surface?.material)
        XCTAssertEqual(m.key?.material, LoomMaterialTemplatePlan.ultraDarkRaw)
        XCTAssertNotNil(m.backdrop)
        XCTAssertEqual(m.root.cornerRadius, 15)
        XCTAssertEqual(m.tint.backgroundColor?.alpha ?? 0, 0, "no extra tint over the system material")
    }

    func testPreludeMediaSpoilerKeepsThePillAboveItsPicture() throws {
        let doc = try LoomCompiler.compile("""
        state revealed = false
        ZStack {
            Rect().frame(width: 240, height: 160)
            MediaSpoiler(revealed: revealed) { SensitivePill(title: "Sensitive content", icon: "").id("s") }
        }.frame(width: 240, height: 160).id("m")
        """, prelude: LoomPrelude.telegram, trust: .app)
        let view = LoomPlatformView.openPage(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
        mountWindow(view)
        view.updateNow()
        let pill = try XCTUnwrap(view.element(withId: "s"))
        XCTAssertEqual(pill.frame.height, 30)
        XCTAssertEqual(pill.frame.minY, 65)
        let pillLayer = try layer(view, "s")
        XCTAssertEqual(pillLayer.surface?.material?.key?.material, LoomMaterialTemplatePlan.ultraDarkRaw)
        XCTAssertFalse(pillLayer.masksToBounds, "the material clips itself; a second clip would thin the capsule edge")
        let frame = try XCTUnwrap(view.pageRect(id: "s"))
        XCTAssertTrue(try XCTUnwrap(view.pageRect(id: "m")).contains(frame))
        view.setAndUpdate("revealed", .bool(true))
        XCTAssertEqual(view.pageRect(id: "s", skipHidden: true), frame)
    }
}
