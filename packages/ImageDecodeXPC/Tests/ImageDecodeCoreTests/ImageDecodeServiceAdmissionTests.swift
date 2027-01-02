import ImageDecodeCore
import XCTest

final class ImageDecodeServiceAdmissionTests: XCTestCase {
    func testCountsAndBytesAreRefusedJustPastTheirLimits() {
        let admission = ImageDecodeServiceAdmission(maximumCount: 4, maximumBytes: 100)
        XCTAssertNil(admission.reserve(owner: 1, bytes: 0))
        XCTAssertNil(admission.reserve(owner: 1, bytes: 101))
        var tickets = [admission.reserve(owner: 1, bytes: 60), admission.reserve(owner: 1, bytes: 40)]
        XCTAssertFalse(tickets.contains { $0 == nil })
        XCTAssertNil(admission.reserve(owner: 1, bytes: 1))
        tickets = []
        tickets = (0 ..< 4).map { _ in admission.reserve(owner: 1, bytes: 25) }
        XCTAssertFalse(tickets.contains { $0 == nil })
        XCTAssertNil(admission.reserve(owner: 1, bytes: 1))
    }

    func testAWaitingOwnerHalvesTheShareOfTheOther() {
        let admission = ImageDecodeServiceAdmission(maximumCount: 4, maximumBytes: 100, clock: { 0 })
        var first = (0 ..< 4).map { _ in admission.reserve(owner: 1, bytes: 1) }
        XCTAssertNil(admission.reserve(owner: 2, bytes: 1))
        first.removeLast(2)
        XCTAssertNil(admission.reserve(owner: 1, bytes: 1))
        first.removeLast()
        XCTAssertNotNil(admission.reserve(owner: 1, bytes: 1))
    }

    func testASmallerPictureIsReadOnlyWhenItStillCoversTheAskedSize() {
        func bytes(_ maximum: Int, type: String? = "public.jpeg", thumbnail: Bool = true) -> Int {
            ImageDecodeWorkingSet.raster(width: 801, height: 400, maximum: maximum, thumbnail: thumbnail, bitsPerComponent: 8, type: type).bytes
        }
        let whole = 801 * 400 * 8
        XCTAssertEqual(bytes(100), 101 * 50 * 8)
        XCTAssertEqual(bytes(101), 201 * 100 * 8)
        XCTAssertEqual(bytes(400), 401 * 200 * 8)
        XCTAssertEqual([bytes(401), bytes(801), bytes(100, type: "public.png"), bytes(100, thumbnail: false)], [whole, whole, whole, whole])
    }
}
