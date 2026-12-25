import Foundation
@testable import PlatformServices
import XCTest

final class IsolatedInlineBulkTests: XCTestCase {
    func testCarriesTheHeadAndTheBytes() throws {
        for bulk in [Data(), Data([1, 2, 3]), Data(repeating: 7, count: 300_000)] {
            let parts = try XCTUnwrap(IsolatedInlineBulk(IsolatedInlineBulk.message(head: Data("head".utf8), bulk: bulk)))
            XCTAssertEqual(parts.head, Data("head".utf8))
            XCTAssertEqual(parts.count, bulk.count)
            XCTAssertEqual(parts.copyBytes(), bulk)
            XCTAssertEqual(parts.bytes, bulk)
            let written = IsolatedInlineBulk.message(head: Data("head".utf8), bulkCount: bulk.count + 4) { $0.put([UInt8](bulk)) }
            var carried = IsolatedWriter()
            carried.put(bulk)
            XCTAssertEqual(written, IsolatedInlineBulk.message(head: Data("head".utf8), bulk: carried.data))
        }
    }

    func testRefusesMalformedMessages() {
        let message = IsolatedInlineBulk.message(head: Data([1]), bulk: Data([2, 3]))
        XCTAssertNil(IsolatedInlineBulk(IsolatedMessage(message.data.dropLast())))
        XCTAssertNil(IsolatedInlineBulk(IsolatedMessage(message.data + Data([0]))))
        XCTAssertNil(IsolatedInlineBulk(IsolatedMessage(message.data, attachments: IsolatedAttachments(surfaces: [NSObject()]))))
        var carried = IsolatedWriter()
        carried.put(Data([1]))
        carried.put(false)
        carried.put(UInt32(9))
        XCTAssertNil(IsolatedInlineBulk(IsolatedMessage(carried.data)))
    }

    func testTheLargestMessageFitsInOneFrame() {
        XCTAssertLessThan(IsolatedInlineBulk.maximumBytes, IsolatedFrame.maximumPayloadBytes)
    }
}
