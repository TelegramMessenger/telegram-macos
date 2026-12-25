import DocumentImportCore
import DocumentRecords
import Foundation
import XCTest

final class PortableSubjectReaderTests: XCTestCase {
    private typealias Color = (UInt8, UInt8, UInt8)
    private typealias Lifted = (subject: DocumentSubject, rgba: [UInt8])

    private struct Scene {
        let width: Int
        let height: Int
        let color: (Int, Int) -> Color

        func data(isBGRA: Bool = false, padding: Int = 0) -> Data {
            var bytes: [UInt8] = []
            bytes.reserveCapacity((width * 4 + padding) * height)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let (red, green, blue) = color(x, y)
                    bytes += isBGRA ? [blue, green, red, 255] : [red, green, blue, 255]
                }
                bytes += [UInt8](repeating: 77, count: padding)
            }
            return Data(bytes)
        }
    }

    private static func meadow(_ x: Int, _ y: Int) -> Color { (UInt8(60 + y / 8), UInt8(120 + x / 12), UInt8(60 + (x * 31 + y * 17) % 9)) }

    private static func isInside(_ x: Int, _ y: Int, _ circle: (x: Int, y: Int, radius: Int)) -> Bool {
        let dx = x - circle.x, dy = y - circle.y
        return dx * dx + dy * dy <= circle.radius * circle.radius
    }

    private let ball = Scene(width: 150, height: 100) { x, y in
        isInside(x, y, (75, 50, 23)) ? (210, 60, 40) : meadow(x, y)
    }

    private func reader(_ scene: Scene, at point: CGPoint? = nil, isBGRA: Bool = false, padding: Int = 0) throws -> PortableSubjectReader {
        let data = scene.data(isBGRA: isBGRA, padding: padding)
        return try XCTUnwrap(PortableSubjectReader(data, width: scene.width, height: scene.height, bytesPerRow: scene.width * 4 + padding, isBGRA: isBGRA, point: point))
    }

    private func lift(_ reader: PortableSubjectReader, at point: CGPoint? = nil) -> Lifted? {
        let result = DocumentSubjectLift.lift(reader, at: point, register: nil) { subject, rgba -> Lifted? in (subject, [UInt8](rgba)) }
        return result.flatMap { $0 }
    }

    func testABallOnAMeadowIsCutAlongItsEdge() throws {
        let lifted = try XCTUnwrap(lift(reader(ball)))
        XCTAssertEqual(lifted.subject.width, 47, accuracy: 3)
        XCTAssertEqual(lifted.subject.height, 47, accuracy: 3)
        XCTAssertEqual(lifted.subject.rect.midX, 0.5, accuracy: 0.01)
        XCTAssertEqual(lifted.subject.rect.midY, 0.5, accuracy: 0.01)
        let left = Int((lifted.subject.rect.minX * 150).rounded()), top = Int(((1 - lifted.subject.rect.maxY) * 100).rounded())
        var wrong = 0, total = 0
        for y in 0 ..< lifted.subject.height {
            for x in 0 ..< lifted.subject.width {
                let isOpaque = lifted.rgba[(y * lifted.subject.width + x) * 4 + 3] > 127
                if isOpaque != Self.isInside(x + left, y + top, (75, 50, 23)) { wrong += 1 }
                total += 1
            }
        }
        XCTAssertLessThan(Double(wrong) / Double(total), 0.03)
    }

    func testTheOrderOfTheColorsAndTheRowPaddingDoNotMatter() throws {
        let plain = try XCTUnwrap(lift(reader(ball)))
        for (isBGRA, padding) in [(true, 0), (false, 20)] {
            let other = try XCTUnwrap(lift(reader(ball, isBGRA: isBGRA, padding: padding)))
            XCTAssertEqual(other.subject.rect, plain.subject.rect)
            XCTAssertEqual(other.rgba, plain.rgba)
        }
    }

    func testThePointChoosesOneOfTwoObjects() throws {
        let scene = Scene(width: 160, height: 100) { x, y in
            if Self.isInside(x, y, (40, 35, 18)) { return (210, 60, 40) }
            return Self.isInside(x, y, (120, 65, 18)) ? (40, 60, 220) : Self.meadow(x, y)
        }
        for (point, middle) in [(CGPoint(x: 0.25, y: 0.65), CGPoint(x: 0.25, y: 0.65)), (CGPoint(x: 0.75, y: 0.35), CGPoint(x: 0.75, y: 0.35))] {
            let lifted = try XCTUnwrap(lift(reader(scene, at: point), at: point))
            XCTAssertEqual(lifted.subject.rect.midX, middle.x, accuracy: 0.02)
            XCTAssertEqual(lifted.subject.rect.midY, middle.y, accuracy: 0.02)
        }
        let both = try XCTUnwrap(lift(reader(scene)))
        XCTAssertGreaterThan(both.subject.rect.width, 0.6)
    }

    func testAPointOnTheBackgroundStillGivesTheObject() throws {
        let scene = Scene(width: 150, height: 100) { x, y in
            if Self.isInside(x, y, (75, 68, 14)) { return (210, 60, 40) }
            return y < 50 ? (UInt8(120 + y / 2), UInt8(170 + y / 3), 235) : Self.meadow(x, y)
        }
        let whole = try XCTUnwrap(lift(reader(scene)))
        XCTAssertEqual(whole.subject.width, 29, accuracy: 3)
        for point in [CGPoint(x: 0.2, y: 0.85), CGPoint(x: 1, y: 0)] {
            let lifted = try XCTUnwrap(lift(reader(scene, at: point), at: point))
            XCTAssertEqual(lifted.subject.rect, whole.subject.rect, "\(point)")
        }
    }

    func testALargePictureIsCutAtItsOwnSize() throws {
        let scene = Scene(width: 900, height: 200) { x, y in
            Self.isInside(x, y, (450, 100, 60)) ? (210, 60, 40) : Self.meadow(x, y)
        }
        let lifted = try XCTUnwrap(lift(reader(scene)))
        XCTAssertEqual(lifted.subject.width, 121, accuracy: 8)
        XCTAssertEqual(lifted.rgba[3], 0)
        XCTAssertEqual(lifted.rgba[(lifted.subject.height / 2 * lifted.subject.width + lifted.subject.width / 2) * 4 + 3], 255)
        for index in stride(from: 0, to: lifted.rgba.count, by: 4) where lifted.rgba[index + 3] < 255 {
            guard max(lifted.rgba[index], lifted.rgba[index + 1], lifted.rgba[index + 2]) > lifted.rgba[index + 3] else { continue }
            return XCTFail("color above opacity at \(index)")
        }
    }

    func testAPictureWithoutAnObjectGivesNothing() throws {
        let scenes = [
            Scene(width: 90, height: 60) { _, _ in (128, 128, 128) },
            Scene(width: 120, height: 80, color: Self.meadow),
            Scene(width: 120, height: 80) { x, _ in (UInt8(x * 2), UInt8(x * 2), UInt8(x * 2)) },
            Scene(width: 8, height: 400) { x, y in (UInt8(x * 30), UInt8(y / 2), 0) },
        ]
        for scene in scenes { XCTAssertNil(try reader(scene).read()) }
    }

    func testACancelledReaderStops() throws {
        let reader = try reader(ball)
        reader.cancel()
        XCTAssertThrowsError(try reader.read())
        XCTAssertNil(lift(reader))
    }

    func testRowsThatDoNotFitAreRefused() {
        XCTAssertNil(PortableSubjectReader(Data(count: 63), width: 4, height: 4, bytesPerRow: 16, isBGRA: false, point: nil))
        XCTAssertNil(PortableSubjectReader(Data(count: 64), width: 4, height: 4, bytesPerRow: 12, isBGRA: false, point: nil))
        XCTAssertNil(PortableSubjectReader(Data(), width: 0, height: 0, bytesPerRow: 0, isBGRA: false, point: nil))
    }
}
