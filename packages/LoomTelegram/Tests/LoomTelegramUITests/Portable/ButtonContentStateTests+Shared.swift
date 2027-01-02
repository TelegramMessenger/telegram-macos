import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class ButtonContentStateTests: WindowTestCase {
    func testNewPropertiesSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Button { Image(\"a\").hoverImage(\"b\").pressImage(\"c\").hoverTint(.accent).pressTint(.red) }.cursor(\"pointingHand\")")
        let decoded = try Document(data: doc.encoded())
        for key in [PropKey.hoverImage, .pressImage, .hoverTint, .pressTint, .cursor] {
            XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == key } }, "\(key)")
        }
    }
}
