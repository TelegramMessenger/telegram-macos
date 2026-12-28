import Foundation
import SwiftSignalKit
import XCTest
@testable import TelegramMediaImages

final class PendingVideoBytesTests: XCTestCase {
    func testTheSizeOfAVideoIsUnknownUntilItIsWritten() {
        let path = NSTemporaryDirectory() + UUID().uuidString + ".mp4"
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data(count: 42)))
        let renders = PendingVideoRenders()
        renders.add(path: path, info: PendingVideoRenderInfo(duration: 1, dimensions: CGSize(width: 2, height: 2), hasAudio: false, frame: { nil }), rendering: .never())
        XCTAssertEqual(renders.bytes(of: path), -1)
        XCTAssertEqual(renders.bytes(of: path + ".other"), 0)
        renders.add(path: path + ".done", info: PendingVideoRenderInfo(duration: 1, dimensions: .zero, hasAudio: false, frame: { nil }), rendering: .single(.completed(true)))
        XCTAssertTrue(FileManager.default.createFile(atPath: path + ".done", contents: Data(count: 7)))
        XCTAssertEqual(renders.bytes(of: path + ".done"), 7)
        renders.cancel(path: path)
    }
}
