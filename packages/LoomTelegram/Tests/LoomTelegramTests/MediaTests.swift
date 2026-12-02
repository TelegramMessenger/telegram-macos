import CoreGraphics
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class MediaTests: XCTestCase {
    func testMediaCompilesRigidWithSource() throws {
        let source = """
        state text = "Hours"
        Screen {
            StickerHeader(source: "lottie:business_hours", text: text)
            HStack(spacing: 0) { Media("emoji:5368324170671202286").frame(width: 20, height: 20); Text("a").fillWidth() }.fillWidth()
        }
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        let rt = LoomRuntime(document: doc)
        _ = rt.flush()
        var media: [Element] = []
        rt.root.forEachDescendant { if $0.kind == .media { media.append($0) } }
        XCTAssertEqual(media.map { $0.style.image }, ["lottie:business_hours", "emoji:5368324170671202286"])
        LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 400, height: 600))
        XCTAssertEqual(media[0].frame.size, CGSize(width: 120, height: 120))
        XCTAssertEqual(media[0].frame.minX, 140)
        XCTAssertEqual(media[0].frame.minY, 10)
        XCTAssertEqual(media[1].frame.size, CGSize(width: 20, height: 20))
    }

    func testMediaKindIsAppended() {
        XCTAssertEqual(NodeKind.media.rawValue, NodeKind.stepSlider.rawValue + 1)
        XCTAssertEqual(NodeKind.named("Media"), .media)
    }
}
