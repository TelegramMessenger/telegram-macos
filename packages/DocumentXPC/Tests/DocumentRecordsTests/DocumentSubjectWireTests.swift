@testable import DocumentRecords
import Foundation
import XCTest

final class DocumentSubjectWireTests: XCTestCase {
    private let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    func testColorSpacesKeepTheirBytes() throws {
        for (record, bytes) in [
            (.device, Data([0])),
            (.named("kCGColorSpaceDisplayP3"), Data([1]) + Data("kCGColorSpaceDisplayP3".utf8)),
            (.profile(Data([7, 0, 9])), Data([2, 7, 0, 9])),
        ] as [(DocumentColorSpaceRecord, Data)] {
            XCTAssertEqual(record.data, bytes)
            XCTAssertEqual(DocumentColorSpaceRecord(data: bytes), record)
        }
    }

    func testColorSpaceDecodesFromASliceOfAMessage() {
        let message = Data([9, 9, 2, 5, 6])
        XCTAssertEqual(DocumentColorSpaceRecord(data: message.dropFirst(2)), .profile(Data([5, 6])))
    }

    func testMalformedColorSpacesAreRejected() {
        for bad in [Data(), Data([0, 1]), Data([1, 0xff, 0xfe]), Data([2]), Data([3]), Data([255, 1])] {
            XCTAssertNil(DocumentColorSpaceRecord(data: bad))
        }
    }

    func testProfileLimitIsTheSameOnBothSides() throws {
        let limit = DocumentColorSpaceRecord.maximumBytes
        let largest = DocumentColorSpaceRecord.profile(Data(repeating: 1, count: limit - 1))
        XCTAssertEqual(DocumentColorSpaceRecord(data: try XCTUnwrap(largest.data)), largest)
        XCTAssertNil(DocumentColorSpaceRecord.profile(Data(repeating: 1, count: limit)).data)
        XCTAssertNil(DocumentColorSpaceRecord.profile(Data()).data)
        XCTAssertNil(DocumentColorSpaceRecord(data: Data([2]) + Data(repeating: 1, count: limit)))
    }

    func testInputSides() {
        let side = DocumentSubjectWire.maximumSide
        XCTAssertTrue(DocumentSubjectWire.validInput(width: 1, height: side))
        for (width, height) in [(0, 4), (4, 0), (-1, 4), (side + 1, 4), (4, side + 1), (Int.max, Int.max)] {
            XCTAssertFalse(DocumentSubjectWire.validInput(width: width, height: height))
        }
    }

    func testReplyMustMatchItsSurface() {
        let subject = DocumentSubject(width: 10, height: 20, rect: whole)
        let format = DocumentSubjectWire.pixelFormat
        func valid(_ subject: DocumentSubject, _ width: Int, _ height: Int, _ row: Int, _ format: UInt32) -> Bool {
            DocumentSubjectWire.validReply(subject, width: width, height: height, bytesPerRow: row, maximumBytesPerRow: 64, format: format)
        }
        XCTAssertTrue(valid(subject, 10, 20, 40, format))
        XCTAssertTrue(valid(subject, 10, 20, 64, format))
        XCTAssertFalse(valid(subject, 11, 20, 64, format))
        XCTAssertFalse(valid(subject, 10, 21, 64, format))
        XCTAssertFalse(valid(subject, 10, 20, 128, format))
        XCTAssertFalse(valid(subject, 10, 20, 64, 0x42475241))
        XCTAssertFalse(valid(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 2, height: 1)), 10, 20, 64, format))
    }

    func testOnlyPackedEightBitPixelsAreShared() {
        func shared(width: Int = 128, height: Int = 128, row: Int = 512, component: Int = 8, pixel: Int = 32, info: UInt32 = DocumentRecognitionPixels.rgba) -> Bool {
            DocumentRecognitionPixels.canShare(width: width, height: height, bytesPerRow: row, bitsPerComponent: component, bitsPerPixel: pixel, info: info)
        }
        for info in [DocumentRecognitionPixels.rgba, DocumentRecognitionPixels.bigEndianRGBA, DocumentRecognitionPixels.bgra] {
            XCTAssertTrue(shared(info: info))
        }
        for info in [0, 2, 3, 5, 0x2001, 0x4002, 0x101] as [UInt32] {
            XCTAssertFalse(shared(info: info))
        }
        XCTAssertFalse(shared(row: 576))
        XCTAssertFalse(shared(component: 16, pixel: 64))
        XCTAssertFalse(shared(width: 0, row: 0))
        XCTAssertFalse(shared(width: 8193, height: 1, row: 32772))
        XCTAssertFalse(shared(width: Int.max, height: 1, row: Int.max))
    }
}
