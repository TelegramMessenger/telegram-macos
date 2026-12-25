import InputView
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import StoryRules
import XCTest
@testable import StoriesUI

final class StoryCreationActionsTests: XCTestCase {
    func testCreationActionsPublishCameraAndCollageState() throws {
        StoriesTestTheme.install()
        let bundle = StoryCreationSurface.make(context: nil)
        XCTAssertEqual(bundle.libraries.unimplemented, [])
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("stories.composer") { _, _, update in bundle.subscribe(update) }
        libraries.implementAction("ui.publish") { values, _ in
            if let command = values.first { bundle.publish(command, nil) }
        }
        let source = """
        import stories
        import ui
        state snapshot = nil from stories.composer("editor")
        state colors = nil
        on readColors() { colors = snapshot.draftContext.active.colors }
        on video(enabled) { ui.publish(["setVideoMode", enabled]) }
        on selectGrid(rows) { ui.publish(["selectCollage", rows]) }
        on cancelGrid() { ui.publish(["cancelCollage"]) }
        on mute() { ui.publish(["toggleMute"]) }
        on tint(band, rgb, intensity) { ui.publish(["setTint", band, rgb, intensity]) }
        on adjustment(tool, value) { ui.publish(["setAdjustment", tool, value]) }
        Text("")
        """
        let code = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: try Document(data: code.encoded()), environment: DefaultEnvironment(), libraries: libraries, trust: .app)
        runtime.activateSources()

        func field(_ key: String, in state: String = "snapshot") -> Value? {
            _ = runtime.flush()
            if state == "colors" { _ = runtime.handle("readColors") }
            guard case let .record(fields)? = runtime.value(of: state) else { return nil }
            return fields[key]
        }

        XCTAssertEqual(field("hasCollage"), .bool(false))
        XCTAssertEqual(field("videoMode"), .bool(false))
        XCTAssertTrue(runtime.handle("video", [.bool(true)]))
        XCTAssertEqual(field("videoMode"), .bool(true))
        XCTAssertTrue(runtime.handle("selectGrid", [.string("invalid")]))
        XCTAssertEqual(field("hasCollage"), .bool(false))
        XCTAssertTrue(runtime.handle("selectGrid", [.string("1-2")]))
        XCTAssertEqual(field("hasCollage"), .bool(true))
        XCTAssertEqual(field("collageRows"), .list([.int(1), .int(2)]))
        XCTAssertEqual(field("collageTotalCount"), .int(3))
        XCTAssertEqual(field("videoMode"), .bool(false))
        XCTAssertTrue(runtime.handle("cancelGrid"))
        XCTAssertEqual(field("hasCollage"), .bool(false))
        XCTAssertEqual(field("isMuted"), .bool(false))
        XCTAssertTrue(runtime.handle("mute"))
        XCTAssertEqual(field("isMuted"), .bool(true))
        XCTAssertTrue(runtime.handle("mute"))
        XCTAssertEqual(field("isMuted"), .bool(false))
        let untinted: Value = .null
        XCTAssertEqual(field("tints", in: "colors"), .list([untinted, untinted]))
        XCTAssertTrue(runtime.handle("tint", [.int(1), .int(0xff4d4d), .double(1.4)]))
        XCTAssertEqual(field("tints", in: "colors"), .list([untinted, .record(["color": .int(0xff4d4d), "intensity": .double(1)])]))
        XCTAssertTrue(runtime.handle("tint", [.int(2), .int(0x00ff00), .double(0.3)]))
        XCTAssertEqual(field("tints", in: "colors"), .list([untinted, .record(["color": .int(0xff4d4d), "intensity": .double(1)])]))
        XCTAssertEqual(field("curves", in: "colors"), .record([:]))
        let values = try XCTUnwrap(field("values", in: "colors"))
        XCTAssertTrue(runtime.handle("adjustment", [.string("invalid"), .double(0.5)]))
        XCTAssertEqual(field("values", in: "colors"), values)
    }

    func testACollageBeingFilledShowsItsFirstRowOnTop() throws {
        StoriesTestTheme.install()
        let size = CGSize(width: 270, height: 480), bounds = CGRect(origin: .zero, size: size)
        for rows in ["1-1", "1-2", "2-1", "2-2", "1-1-1"] {
            let bundle = StoryCreationSurface.make(context: nil)
            var hosted: [String: LoomHostedLayer] = [:]
            let source = "ZStack { Media(\"storyCreation:stage\").frame(width: 270, height: 480); Media(\"storyCreation:overlay\").frame(width: 270, height: 480) }"
            let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: bounds, layers: { element in
                hosted[element.style.image] = bundle.layers(element)
                return hosted[element.style.image]
            })
            view.updateNow()
            bundle.publish(.list([.string("selectCollage"), .string(rows)]), nil)

            let screen = try XCTUnwrap(view.layer), parts = try XCTUnwrap(hosted["storyCreation:overlay"]?.layer.sublayers)
            let cells = try XCTUnwrap(parts.first?.sublayers).map { $0.convert($0.bounds, to: screen) }
            XCTAssertEqual(cells, StoryPhotoCollage(rowsKey: rows).frames(in: bounds), rows)
            let note = try XCTUnwrap(parts.last)
            XCTAssertEqual(note.convert(note.bounds, to: screen), StoryNotePlacement().frame(in: size), rows)
            XCTAssertEqual(hosted["storyCreation:stage"]?.layer.convert(CGPoint.zero, to: screen), .zero, rows)
        }
    }

    func testDraftKeepsCaptionFormattingAndLinks() throws {
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.captionState = Updated_ChatTextInputState(string: "Read this",
            attributes: [.bold(0 ..< 4), .url(5 ..< 9, "https://telegram.org")])
        let data = try JSONEncoder().encode(adjustments)
        let restored = try JSONDecoder().decode(StoryCreationDrafts.Adjustments.self, from: data)
        XCTAssertEqual(restored.captionState.string, "Read this")
        XCTAssertEqual(restored.captionState.attributes, [.bold(0 ..< 4), .url(5 ..< 9, "https://telegram.org")])
        var plain = adjustments
        plain.captionAttributes = nil
        let old = try JSONDecoder().decode(StoryCreationDrafts.Adjustments.self, from: JSONEncoder().encode(plain))
        XCTAssertEqual(old.captionState, Updated_ChatTextInputState(string: "Read this"))
    }
}
