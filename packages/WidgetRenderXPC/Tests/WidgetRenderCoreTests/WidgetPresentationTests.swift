import XCTest
@_spi(WidgetRenderXPC) import WidgetRenderContract

final class WidgetPresentationTests: XCTestCase {
    func testPlacementReusesMovesAndReleasesOnlyHostedTargets() {
        final class Target {
            var frame = CGRect()
        }
        let host = WidgetHostedSurfaces<Target>()
        var made: [String] = []
        var events: [String] = []
        weak var target: Target?
        func place(_ surfaces: [WidgetRemoteSurface], visible: Bool = true) -> [WidgetRemoteSurface] {
            host.place(surfaces, visible: { visible }, make: { token in
                made.append(token)
                guard token != "2" else { return nil }
                let layer = Target()
                target = layer
                return layer
            }, remove: { layer in
                XCTAssertTrue(layer === target)
                events.append("detach")
            }, position: { layer, rect in
                layer.frame = rect
            }, layout: { token, size, active in
                if size == .zero { XCTAssertTrue(host.isEmpty) }
                else { XCTAssertEqual(target?.frame.size, size) }
                events.append("\(token):\(active)")
            })
        }
        var first = WidgetRemoteSurface(token: "1", rect: CGRect(x: 1, y: 2, width: 20, height: 10), active: true)
        let missing = WidgetRemoteSurface(token: "2", rect: first.rect, active: true)
        XCTAssertEqual(place([missing, first]), [first])
        first.x = 12.5
        XCTAssertEqual(place([first], visible: false), [first])
        XCTAssertEqual(target?.frame, first.rect)
        first.active = false
        XCTAssertEqual(place([first]), [first])
        XCTAssertEqual(place([]), [])
        XCTAssertNil(target)
        XCTAssertEqual(place([]), [])
        XCTAssertEqual(made, ["2", "1"])
        XCTAssertEqual(events, ["1:true", "1:false", "1:false", "detach", "1:false"])
        XCTAssertEqual(place([first]), [first])
        XCTAssertEqual(made, ["2", "1", "1"])
    }

    func testMenuUsesClippedCoordinatesInBothOrientations() throws {
        var menu = WidgetRemoteMenu(items: [.init(kind: .option, title: "A", enabled: true, selected: false)],
                                    x: -5, top: 3.25, width: 99, height: 5.5)
        let size = CGSize(width: 25, height: 20)
        let top = try XCTUnwrap(menu.presentation(within: size, flipped: true))
        XCTAssertEqual(top.anchor, CGRect(x: 0, y: 3.25, width: 25, height: 5.5))
        let bottom = try XCTUnwrap(menu.presentation(within: size, flipped: false))
        XCTAssertEqual(bottom.menu, top.menu)
        XCTAssertEqual(bottom.anchor, CGRect(x: 0, y: 11.25, width: 25, height: 5.5))
        menu.top = 19
        XCTAssertEqual(menu.presentation(within: size, flipped: false)?.anchor, CGRect(x: 0, y: 0, width: 25, height: 1))
        XCTAssertNil(menu.presentation(within: CGSize(width: 25, height: CGFloat.infinity), flipped: false))
        menu.top = .nan
        XCTAssertNil(menu.presentation(within: size, flipped: true))
    }
}
