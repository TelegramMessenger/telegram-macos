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

    private func render(_ source: String, state: [String: Value] = [:], titled: Bool = true, trust: LoomTrust = .app) throws -> any LoomPageView {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomPlatformView.openPage(document: doc, context: .init(theme: .light, localize: { $0 }), initialState: state, frame: NSRect(x: 0, y: 0, width: 400, height: 300), startsSources: false, rendersInitially: false)
        view.runtime.trust = trust
        view.runtime.activateSources()
        mountWindow(view, titled: titled)
        view.updateNow()
        return view
    }

    static let media = """
    state revealed = false
    state wide = false
    VStack(alignment: .leading, spacing: 0) {
        ZStack {
            Rect().fill("#3a6ea5").frame(width: 241, height: 160)
            ZStack {
                HStack(spacing: 0) { Rect().frame(width: wide ? 120 : 101, height: 30) }.cornerRadius(15).background("#000000").id("pill")
            }.pixelCenter("round").particles(style: "spoiler", revealed: revealed).fillWidth().fillHeight().id("dust")
        }.frame(width: 241, height: 160).clip()
    }.padding(20)
    """

    func testMediaDustTracksTheResizedPillOnThePage() throws {
        let view = try render(MediaDustTests.media)
        let page = try XCTUnwrap(view.rustPage)
        let pill = try XCTUnwrap(view.pageRect(id: "pill"))
        let dust = try XCTUnwrap(view.pageRect(id: "dust"))
        XCTAssertEqual(dust.size, CGSize(width: 241, height: 160))
        XCTAssertEqual(pill.offsetBy(dx: -dust.minX, dy: -dust.minY), CGRect(x: 70, y: 65, width: 101, height: 30))
        view.setAndUpdate("wide", .bool(true))
        let wider = try XCTUnwrap(view.pageRect(id: "pill"))
        XCTAssertEqual(wider.offsetBy(dx: -dust.minX, dy: -dust.minY), CGRect(x: 61, y: 65, width: 120, height: 30))
        view.setAndUpdate("revealed", .bool(true))
        XCTAssertEqual(view.pageRect(id: "pill"), wider)
        view.setAndUpdate("revealed", .bool(false))
        XCTAssertEqual(view.pageRect(id: "dust"), dust)
        XCTAssertTrue(view.rustPage === page)
    }

    func testInitiallyRevealedMediaKeepsItsPillWhenHiddenAgain() throws {
        let view = try render(MediaDustTests.media, state: ["revealed": .bool(true)], titled: false, trust: .untrusted)
        let pill = try XCTUnwrap(view.pageRect(id: "pill"))
        view.setAndUpdate("revealed", .bool(false))
        XCTAssertEqual(view.pageRect(id: "pill"), pill)
    }

    func testRoundCentredZStackRoundsAndPlainPixelCentreKeepsFlooring() throws {
        let view = try render("""
        VStack(alignment: .leading, spacing: 0) {
            ZStack { Rect().frame(width: 101, height: 31).id("r") }.pixelCenter("round").frame(width: 240, height: 160)
            ZStack { Rect().frame(width: 101, height: 31).id("f") }.pixelCenter().frame(width: 240, height: 160)
        }
        """)
        _ = view.layoutPage(in: view.bounds.size)
        let r = try XCTUnwrap(view.element(withId: "r"))
        let f = try XCTUnwrap(view.element(withId: "f"))
        XCTAssertEqual(r.frame.origin, CGPoint(x: 70, y: 65))
        XCTAssertEqual(f.frame.origin, CGPoint(x: 69, y: 64), "pixelCenter() alone leaves a ZStack flooring to whole points")
    }

    func testUltraDarkMaterialKeepsTheSystemGroup() throws {
        let view = try render("ZStack { Text(\"a\") }.frame(width: 120, height: 30).backdrop(material: \"ultraDark\").cornerRadius(15).id(\"m\")")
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
        let price = try LoomCompiler.compile("PricePill(amount: 50)", prelude: LoomPrelude.telegram, trust: .app)
        XCTAssertGreaterThan(price.nodeCount, 0)
    }
}
