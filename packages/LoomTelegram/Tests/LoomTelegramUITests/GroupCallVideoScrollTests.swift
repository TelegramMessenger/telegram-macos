import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class GroupCallVideoScrollTests: XCTestCase {
    private final class CameraControl: LoomNativeControl {
        let view = NSView()

        init() {
            view.wantsLayer = true
            view.layer?.masksToBounds = true
            view.layer?.cornerRadius = 20
            view.layer?.zPosition = -1
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private func document() throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
    }

    private func makeView(
        width: Int = 380,
        height: Int = 600,
        videoHeight: Int = 320,
        memberCount: Int = 24,
        hasMultipleUnpinnedVideos: Bool = true,
        isConference: Bool = false
    ) throws -> LoomView {
        let members: [Value] = (1...memberCount).map { index in
            .record([
                "key": .string("\(index)"),
                "peerId": .string("\(index)"),
                "title": .string("Member \(index)"),
                "isActive": .bool(true),
            ])
        }
        let tiles: [Value] = ["left", "right"].enumerated().map { index, id in
            .record([
                "key": .string(id),
                "endpoint": .string(id),
                "x": .int(index * 170),
                "y": .int(0),
                "w": .int(165),
                "h": .int(videoHeight),
            ])
        }
        let view = LoomView(document: try document(), initialState: [
            "width": .int(width),
            "height": .int(height),
            "data": .record([
                "ready": .bool(true),
                "mode": .string("video"),
                "hasMainVideo": .bool(true),
                "hasMultipleUnpinnedVideos": .bool(hasMultipleUnpinnedVideos),
                "videoAreaHeight": .int(videoHeight),
                "videoTiles": .list(tiles),
                "members": .list(members),
                "isConference": .bool(isConference),
            ]),
        ], frame: CGRect(x: 0, y: 0, width: width, height: height), trust: .app, startsSources: false, rendersInitially: false)
        view.hostedViewsFollowScroll = true
        view.updateNow()
        return view
    }

    private func wheel(_ view: LoomView, delta: Int32, y: CGFloat) throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)), at: CGPoint(x: 100, y: y))
    }

    private func frame(_ id: String, in view: LoomView) throws -> CGRect {
        view.rect(of: try XCTUnwrap(view.element(id: id)))
    }

    func testWheelOverVideosAndMembersScrollsTheGridThenTheRows() throws {
        let view = try makeView()
        let scroll = try XCTUnwrap(view.element(id: "participants-scroll"))
        let video = try frame("video-area", in: view)
        let button = try frame("speak-btn", in: view)
        let firstRow = try frame("peer-1", in: view)
        XCTAssertEqual(video, CGRect(x: 20, y: 54, width: 340, height: 320))
        XCTAssertEqual(view.rect(of: scroll), CGRect(x: 20, y: 54, width: 340, height: 420))
        XCTAssertEqual(firstRow.minY, video.maxY + 5)

        try wheel(view, delta: -100, y: 100)
        XCTAssertEqual(scroll.scrollOffset.y, 100)
        XCTAssertEqual(try frame("video-area", in: view), video.offsetBy(dx: 0, dy: -100))
        XCTAssertEqual(try frame("peer-1", in: view), firstRow.offsetBy(dx: 0, dy: -100))
        XCTAssertEqual(try frame("speak-btn", in: view), button)

        try wheel(view, delta: -273, y: 400)
        XCTAssertEqual(scroll.scrollOffset.y, 373)
        XCTAssertEqual(try frame("peer-2", in: view).minY, 54)
        XCTAssertEqual(try frame("speak-btn", in: view), button)

        try wheel(view, delta: 373, y: 100)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertEqual(try frame("video-area", in: view), video)
        XCTAssertEqual(try frame("peer-1", in: view), firstRow)
    }

    func testOtherVideoLayoutsKeepTheGridOutsideTheParticipantsScroll() throws {
        let layouts = try [
            makeView(hasMultipleUnpinnedVideos: false),
            makeView(videoHeight: 280),
            makeView(isConference: true),
            makeView(width: 720),
            makeView(height: 680, memberCount: 1),
        ]
        for view in layouts {
            let video = try frame("video-area", in: view)
            let scroll = try XCTUnwrap(view.element(id: "participants-scroll"))
            try wheel(view, delta: -100, y: 100)
            XCTAssertEqual(scroll.scrollOffset.y, 0)
            XCTAssertEqual(try frame("video-area", in: view), video)
            if view.bounds.width < 500, scroll.contentSize.height > scroll.frame.height {
                try wheel(view, delta: -72, y: view.rect(of: scroll).midY)
                XCTAssertEqual(scroll.scrollOffset.y, 72)
                XCTAssertEqual(try frame("video-area", in: view), video)
            }
        }
    }

    func testGridCanScrollOutWhenAllParticipantsFitAfterIt() throws {
        let view = try makeView(memberCount: 3)
        let scroll = try XCTUnwrap(view.element(id: "participants-scroll"))
        let participants = try XCTUnwrap(view.element(id: "participants-list"))
        XCTAssertTrue(participants.layoutParent === scroll)
        try wheel(view, delta: -600, y: 100)
        XCTAssertEqual(scroll.scrollOffset.y, participants.frame.minY)
        XCTAssertEqual(try frame("peer-1", in: view).minY, 54)
        XCTAssertEqual(try frame("peer-3", in: view).maxY, 198)
    }

    private func makeFullscreenView(tileCount: Int, focusedIndex: Int? = nil) throws -> LoomView {
        let width = 720, height = 400
        let stageHeight = height - 59
        let tiles: [Value] = (0..<tileCount).map { index in
            .record([
                "key": .string(String(index)), "endpoint": .string(String(index)), "peerId": .string(String(index)),
                "x": .int((index % 2) * 252), "y": .int((index / 2) * 140), "w": .int(250), "h": .int(135),
                "isFocused": .bool(index == focusedIndex),
            ])
        }
        let view = LoomView(document: try document(), initialState: [
            "width": .int(width),
            "height": .int(height),
            "data": .record([
                "ready": .bool(true), "mode": .string("video"), "hasMainVideo": .bool(true),
                "hasActiveVideos": .bool(true), "isFullScreen": .bool(true),
                "videoAreaHeight": .int(stageHeight),
                "videoTiles": .list(tiles),
                "members": .list([.record(["key": .string("side"), "peerId": .string("10"), "title": .string("Sidebar"), "isActive": .bool(true)])]),
            ]),
        ], frame: CGRect(x: 0, y: 0, width: width, height: height), trust: .app, startsSources: false, rendersInitially: false)
        view.hostedViewsFollowScroll = true
        view.updateNow()
        return view
    }

    func testFullscreenGridScrollsToTilesBelowTheStage() throws {
        let view = try makeFullscreenView(tileCount: 6)
        let scroll = try XCTUnwrap(view.element(id: "video-scroll"))
        let viewport = view.rect(of: scroll)
        XCTAssertEqual(viewport.height, 341)
        XCTAssertEqual(scroll.contentSize.height, 415)
        let last = try frame("video-tile-5", in: view)
        XCTAssertGreaterThan(last.maxY, viewport.maxY)

        try wheel(view, delta: -200, y: viewport.midY)
        XCTAssertEqual(scroll.scrollOffset.y, 74)
        XCTAssertEqual(try frame("video-tile-5", in: view), last.offsetBy(dx: 0, dy: -74))
        XCTAssertEqual(try frame("video-tile-5", in: view).maxY, viewport.maxY)
    }

    func testFullscreenGridThatFitsOrHasAStageDoesNotScroll() throws {
        for view in [try makeFullscreenView(tileCount: 4), try makeFullscreenView(tileCount: 6, focusedIndex: 2)] {
            XCTAssertNil(view.element(id: "video-scroll"))
            XCTAssertNotNil(view.element(id: "video-area"))
        }
    }

    func testFocusedStageClipsNativeCameraNeighborsAndRestoresTheGrid() throws {
        var cameras: [String: CameraControl] = [:]
        let view = LoomView(document: try document(), frame: CGRect(x: 0, y: 0, width: 720, height: 600),
                            media: { element, _ in
            let key = element.style.image
            guard key.hasPrefix("gcVideo:main:") else { return nil }
            let camera = CameraControl()
            cameras[key] = camera
            return camera
        }, trust: .app, startsSources: false, rendersInitially: false)
        view.hostedViewsFollowScroll = true

        func update(width: Int, height: Int, focused: Bool, sidebar: Bool) {
            let stageWidth = width - (sidebar ? 215 : 10)
            let stageHeight = height - 59
            let tileWidth = focused ? stageWidth : (stageWidth / 2) - 2
            let tileHeight = focused ? stageHeight : (stageHeight / 2) - 2
            let tiles: [Value] = (0..<4).map { index in
                let x = (index % 2) * (focused ? stageWidth : tileWidth + 5)
                let y = (index / 2 - (focused ? 1 : 0)) * (focused ? stageHeight : tileHeight + 5)
                return .record([
                    "key": .string(String(index)), "endpoint": .string(String(index)),
                    "peerId": .string(String(index)), "x": .int(x), "y": .int(y),
                    "w": .int(tileWidth), "h": .int(tileHeight), "isFocused": .bool(focused && index == 2),
                ])
            }
            view.frame.size = CGSize(width: width, height: height)
            view.runtime.set("width", .int(width))
            view.runtime.set("height", .int(height))
            view.runtime.set("data", [
                "ready": true, "mode": "video", "hasMainVideo": true,
                "hasActiveVideos": true, "isFullScreen": true,
                "hideParticipants": .bool(!sidebar), "windowIsFullscreen": .bool(!sidebar),
                "videoAreaHeight": .int(stageHeight),
                "videoTiles": .list(tiles),
                "members": [["key": "side", "peerId": "10", "title": "Sidebar", "isActive": true]],
            ])
            view.updateNow()
        }

        func camera(_ index: Int) throws -> NSView {
            try XCTUnwrap(cameras["gcVideo:main:\(index)"]?.view)
        }

        func mask(_ native: NSView) throws -> CGPath {
            try XCTUnwrap((native.layer?.mask?.mask as? CAShapeLayer)?.path)
        }

        update(width: 720, height: 600, focused: false, sidebar: true)
        let neighbor = try camera(3)
        let initialFrame = neighbor.frame
        XCTAssertEqual(initialFrame, CGRect(x: 260, y: 327, width: 250, height: 268))

        for (width, height, sidebar) in [(720, 600, true), (900, 680, false)] {
            update(width: width, height: height, focused: true, sidebar: sidebar)
            let stage = try frame("video-area", in: view)
            let selected = try camera(2)
            XCTAssertEqual(selected.frame, stage)
            XCTAssertEqual(neighbor.frame.minX, stage.maxX)
            XCTAssertTrue(try mask(neighbor).boundingBox.intersection(neighbor.bounds).isEmpty)
            let aboveStage = try camera(0)
            XCTAssertEqual(aboveStage.frame.maxY, stage.minY)
            XCTAssertTrue(try mask(aboveStage).boundingBox.intersection(aboveStage.bounds).isEmpty)
            let stageMask = try mask(selected)
            XCTAssertEqual(stageMask.boundingBox, selected.bounds)
            XCTAssertFalse(stageMask.contains(CGPoint(x: 2, y: 2)))
            XCTAssertTrue(stageMask.contains(CGPoint(x: 5, y: 5)))
        }

        update(width: 720, height: 600, focused: false, sidebar: true)
        XCTAssertTrue(try camera(3) === neighbor)
        XCTAssertEqual(neighbor.frame, initialFrame)
        XCTAssertTrue(try mask(neighbor).contains(CGPoint(x: neighbor.bounds.midX, y: neighbor.bounds.midY)))
    }
}
