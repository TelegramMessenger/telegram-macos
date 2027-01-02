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

    func testAPictureWithoutAnObjectGivesNothing() throws {
        XCTAssertNil(try reader(Scene(width: 120, height: 80, color: Self.meadow)).read())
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
