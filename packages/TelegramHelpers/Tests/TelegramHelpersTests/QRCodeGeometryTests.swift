import Foundation
import XCTest
@testable import TelegramHelpers
#if canImport(AppKit) && canImport(CoreImage)
import AppKit
import CoreImage
import SwiftSignalKit
import LoomAppKit
#endif

final class QRCodeGeometryTests: XCTestCase {
    private func makeMatrix(
        size: Int,
        markerSize: Int = 7,
        fillBody: (Int, Int) -> Bool = { _, _ in false }
    ) -> QRCodeMatrix {
        var modules = [Bool](repeating: false, count: size * size)
        func set(_ x: Int, _ y: Int, _ value: Bool) {
            guard x >= 0, x < size, y >= 0, y < size else { return }
            modules[y * size + x] = value
        }
        func placeFinder(originX: Int, originY: Int) {
            for dy in 0 ..< markerSize {
                for dx in 0 ..< markerSize {
                    let onBorder = dx == 0 || dy == 0 || dx == markerSize - 1 || dy == markerSize - 1
                    let inCenter = dx >= 2 && dx < markerSize - 2 && dy >= 2 && dy < markerSize - 2
                    set(originX + dx, originY + dy, onBorder || inCenter)
                }
            }
        }
        placeFinder(originX: 1, originY: 1)
        placeFinder(originX: size - 1 - markerSize, originY: 1)
        placeFinder(originX: 1, originY: size - 1 - markerSize)

        let nearEnd = markerSize + 1
        let farStart = size - markerSize - 2
        for y in 1 ..< (size - 1) {
            for x in 1 ..< (size - 1) {
                if (y < nearEnd && (x < nearEnd || x > farStart)) || (y > farStart && x < nearEnd) {
                    continue
                }
                set(x, y, fillBody(x, y))
            }
        }
        return QRCodeMatrix(size: size, modules: modules)!
    }

    private func assertPixelAligned(_ value: Double, scale: Double, file: StaticString = #filePath, line: UInt = #line) {
        let scaled = value * scale
        XCTAssertEqual(scaled, scaled.rounded(), accuracy: 1e-9, file: file, line: line)
    }

    func testMatrixValidationAndBitmapExtraction() {
        XCTAssertNil(QRCodeMatrix(size: 0, modules: []))
        XCTAssertNil(QRCodeMatrix(size: -1, modules: []))
        XCTAssertNil(QRCodeMatrix(size: 3, modules: [true, false]))
        XCTAssertNil(QRCodeMatrix(size: 2, bytesPerRow: 4, pixels: [UInt8](repeating: 0, count: 16)))
        XCTAssertNil(QRCodeMatrix(size: 2, bytesPerRow: 16, pixels: [UInt8](repeating: 0, count: 16)))

        var pixels = [UInt8](repeating: 255, count: 16 * 2)
        pixels[0] = 0
        pixels[16 + 4] = 128
        let matrix = QRCodeMatrix(size: 2, bytesPerRow: 16, pixels: pixels)
        XCTAssertNotNil(matrix)
        XCTAssertEqual(matrix?[0, 0], true)
        XCTAssertEqual(matrix?[1, 0], false)
        XCTAssertEqual(matrix?[0, 1], false)
        XCTAssertEqual(matrix?[1, 1], true)
        XCTAssertEqual(matrix?[-1, 0], false)
        XCTAssertEqual(matrix?[2, 0], false)
    }

    func testCutoutSizeForOddEvenSpecialAndCappedMatrixSizes() {
        let cases: [(size: Int, expectedCutout: Int)] = [
            (21, 7),
            (25, 7),
            (29, 9),
            (30, 9),
            (39, 11),
            (40, 13),
            (41, 13),
            (81, 23),
            (100, 23),
        ]
        for entry in cases {
            XCTAssertEqual(QRCodeGeometry.cutoutModuleCount(for: entry.size), entry.expectedCutout, "size=\(entry.size)")
        }
    }

    func testOddAndEvenSizesScalesPixelAlignmentAndMarkers() throws {
        let sizes = [23, 24, 39, 40]
        let scales = [1.0, 2.0, 3.0]
        let drawingSize = QRCodeSize(width: 240, height: 240)

        for size in sizes {
            let matrix = makeMatrix(size: size) { x, y in (x + y) % 2 == 0 }
            for scale in scales {
                let geometry = try XCTUnwrap(
                    QRCodeGeometry.build(matrix: matrix, drawingSize: drawingSize, scale: scale, icon: .cutout)
                )
                XCTAssertEqual(geometry.size, size)
                XCTAssertEqual(geometry.markerSize, 7)
                XCTAssertEqual(geometry.markers.count, 3)

                assertPixelAligned(geometry.moduleSize, scale: scale)
                assertPixelAligned(geometry.padding, scale: scale)

                let cutoutRect = try XCTUnwrap(geometry.cutoutRect)
                assertPixelAligned(cutoutRect.x, scale: scale)
                assertPixelAligned(cutoutRect.y, scale: scale)
                assertPixelAligned(cutoutRect.width, scale: scale)
                assertPixelAligned(cutoutRect.height, scale: scale)

                let expectedCutoutSide = geometry.moduleSize * Double(geometry.cutoutSize - 2)
                XCTAssertEqual(cutoutRect.width, expectedCutoutSide, accuracy: 1e-9)
                XCTAssertEqual(cutoutRect.height, expectedCutoutSide, accuracy: 1e-9)

                let expectedMarkerSide = QRCodeGeometry.floorToPixels(6.0 * geometry.moduleSize * 1.05, scale: scale)
                let expectedDotSide = expectedMarkerSide - geometry.moduleSize * 3.0
                let farOrigin = Double(size - 2) * geometry.moduleSize - expectedMarkerSide
                let expectedOrigins: [(Double, Double)] = [
                    (geometry.moduleSize, geometry.moduleSize),
                    (farOrigin, farOrigin),
                    (geometry.moduleSize, farOrigin),
                ]
                for (marker, origin) in zip(geometry.markers, expectedOrigins) {
                    XCTAssertEqual(marker.outerRect.x, geometry.padding + origin.0 + geometry.moduleSize / 2.0, accuracy: 1e-9)
                    XCTAssertEqual(marker.outerRect.y, geometry.padding + origin.1 + geometry.moduleSize / 2.0, accuracy: 1e-9)
                    XCTAssertEqual(marker.outerRect.width, expectedMarkerSide, accuracy: 1e-9)
                    XCTAssertEqual(marker.outerRect.height, expectedMarkerSide, accuracy: 1e-9)
                    XCTAssertEqual(marker.outerCornerRadius, expectedMarkerSide / 3.5, accuracy: 1e-9)
                    XCTAssertEqual(marker.lineWidth, geometry.moduleSize, accuracy: 1e-9)
                    XCTAssertEqual(marker.innerRect.x, geometry.padding + origin.0 + geometry.moduleSize * 2.0, accuracy: 1e-9)
                    XCTAssertEqual(marker.innerRect.y, geometry.padding + origin.1 + geometry.moduleSize * 2.0, accuracy: 1e-9)
                    XCTAssertEqual(marker.innerRect.width, expectedDotSide, accuracy: 1e-9)
                    XCTAssertEqual(marker.innerRect.height, expectedDotSide, accuracy: 1e-9)
                    XCTAssertEqual(marker.innerCornerRadius, expectedDotSide / 3.5, accuracy: 1e-9)
                }

                let nearEnd = geometry.markerSize + 1
                let farStart = size - geometry.markerSize - 2
                for cell in geometry.cells {
                    let inFinder = (cell.y < nearEnd && (cell.x < nearEnd || cell.x > farStart)) || (cell.y > farStart && cell.x < nearEnd)
                    XCTAssertFalse(inFinder, "cell (\(cell.x),\(cell.y)) overlaps finder region")
                }
            }
        }
    }

    func testQuietZonesAndSymmetricPadding() throws {
        let matrix = makeMatrix(size: 29) { _, _ in true }
        let drawingSize = QRCodeSize(width: 220, height: 220)
        let geometry = try XCTUnwrap(
            QRCodeGeometry.build(matrix: matrix, drawingSize: drawingSize, scale: 2.0, icon: .none)
        )

        let totalGrid = geometry.moduleSize * Double(matrix.size)
        XCTAssertGreaterThanOrEqual(geometry.padding, 0)
        XCTAssertEqual(geometry.padding * 2.0 + totalGrid, drawingSize.width, accuracy: 0.5)

        let quietCells = geometry.cells.filter {
            $0.x == 0 || $0.y == 0 || $0.x == matrix.size - 1 || $0.y == matrix.size - 1
        }
        XCTAssertTrue(quietCells.allSatisfy { !$0.isFilled })

        let bottomLeft = geometry.markers[0]
        let topRight = geometry.markers[1]
        XCTAssertEqual(bottomLeft.outerRect.x - geometry.moduleSize / 2.0, geometry.padding + geometry.moduleSize, accuracy: 1e-9)
        let rightEdge = topRight.outerRect.x - geometry.moduleSize / 2.0 + topRight.outerRect.width
        XCTAssertEqual(rightEdge, geometry.padding + Double(matrix.size - 2) * geometry.moduleSize, accuracy: 1e-9)
    }

    func testFinderDetectionIgnoresAdjoiningDataAcrossPatternsAndScales() throws {
        let patterns: [(name: String, fill: (Int, Int) -> Bool)] = [
            ("separated", { _, _ in false }),
            ("dense", { _, _ in true }),
            ("checker", { x, y in (x + y) % 2 == 0 }),
        ]
        for size in [29, 39, 40] {
            for pattern in patterns {
                let matrix = makeMatrix(size: size, fillBody: pattern.fill)
                for scale in [1.0, 2.0, 3.0] {
                    let label = "size=\(size) pattern=\(pattern.name) scale=\(scale)"
                    let geometry = try XCTUnwrap(
                        QRCodeGeometry.build(matrix: matrix, drawingSize: QRCodeSize(width: 300, height: 300), scale: scale, icon: .cutout),
                        label
                    )
                    XCTAssertEqual(geometry.markerSize, 7, label)
                    XCTAssertEqual(geometry.markers.count, 3, label)

                    let nearEnd = geometry.markerSize + 1
                    let farStart = size - geometry.markerSize - 2
                    for cell in geometry.cells {
                        let inFinder = (cell.y < nearEnd && (cell.x < nearEnd || cell.x > farStart)) || (cell.y > farStart && cell.x < nearEnd)
                        XCTAssertFalse(inFinder, "cell (\(cell.x),\(cell.y)) overlaps finder region, \(label)")
                    }

                    let filledProbe = geometry.cells.contains { $0.x == 8 && $0.y == 8 && $0.isFilled }
                    XCTAssertEqual(filledProbe, pattern.fill(8, 8), "data cell next to finder lost, \(label)")
                }
            }
        }
    }

    func testCenterCutoutClearsCenterModulesWhenEnabledAndPreservesWhenNone() throws {
        let size = 39
        let matrix = makeMatrix(size: size) { _, _ in true }
        let drawingSize = QRCodeSize(width: 240, height: 240)

        let withCutout = try XCTUnwrap(
            QRCodeGeometry.build(matrix: matrix, drawingSize: drawingSize, scale: 2.0, icon: .cutout)
        )
        let withoutCutout = try XCTUnwrap(
            QRCodeGeometry.build(matrix: matrix, drawingSize: drawingSize, scale: 2.0, icon: .none)
        )

        XCTAssertEqual(withCutout.cutoutSize, 11)
        XCTAssertNotNil(withCutout.cutoutRect)
        XCTAssertEqual(withoutCutout.cutoutSize, 0)
        XCTAssertNil(withoutCutout.cutoutRect)

        let cutoutStart = (size - 11) / 2
        let cutoutEnd = cutoutStart + 11 - 1
        let centerCoord = size / 2

        XCTAssertFalse(withCutout.cells.contains { $0.x == centerCoord && $0.y == centerCoord && $0.isFilled })
        XCTAssertTrue(withoutCutout.cells.contains { $0.x == centerCoord && $0.y == centerCoord && $0.isFilled })

        for y in (cutoutStart + 1) ..< cutoutEnd {
            for x in (cutoutStart + 1) ..< cutoutEnd {
                XCTAssertFalse(withCutout.cells.contains { $0.x == x && $0.y == y && $0.isFilled })
            }
        }
    }

    func testPerCellCornerDecisionsForFilledAndConcaveEmptyCells() throws {
        let size = 25
        let isolated = (x: 12, y: 12)
        let crossCenter = (x: 15, y: 15)
        let concaveEmpty = (x: 10, y: 18)

        let matrix = makeMatrix(size: size) { x, y in
            if (x, y) == isolated { return true }
            if (x, y) == crossCenter || (x, y) == (crossCenter.x, crossCenter.y - 1) ||
                (x, y) == (crossCenter.x, crossCenter.y + 1) || (x, y) == (crossCenter.x - 1, crossCenter.y) ||
                (x, y) == (crossCenter.x + 1, crossCenter.y) {
                return true
            }
            if (x, y) == (concaveEmpty.x - 1, concaveEmpty.y - 1) ||
                (x, y) == (concaveEmpty.x - 1, concaveEmpty.y) ||
                (x, y) == (concaveEmpty.x, concaveEmpty.y - 1) ||
                (x, y) == (concaveEmpty.x + 1, concaveEmpty.y + 1) ||
                (x, y) == (concaveEmpty.x + 1, concaveEmpty.y) ||
                (x, y) == (concaveEmpty.x, concaveEmpty.y + 1) {
                return true
            }
            return false
        }

        let geometry = try XCTUnwrap(
            QRCodeGeometry.build(matrix: matrix, drawingSize: QRCodeSize(width: 200, height: 200), scale: 2.0, icon: .none)
        )
        let byCoord = Dictionary(uniqueKeysWithValues: geometry.cells.map { ("\($0.x),\($0.y)", $0) })

        let isolatedCell = try XCTUnwrap(byCoord["\(isolated.x),\(isolated.y)"])
        XCTAssertTrue(isolatedCell.isFilled)
        XCTAssertEqual(isolatedCell.corners, .all)

        let centerCell = try XCTUnwrap(byCoord["\(crossCenter.x),\(crossCenter.y)"])
        XCTAssertTrue(centerCell.isFilled)
        XCTAssertEqual(centerCell.corners, [])

        let topArm = try XCTUnwrap(byCoord["\(crossCenter.x),\(crossCenter.y - 1)"])
        XCTAssertTrue(topArm.isFilled)
        XCTAssertEqual(topArm.corners, [.topLeft, .topRight])

        let emptyCell = try XCTUnwrap(byCoord["\(concaveEmpty.x),\(concaveEmpty.y)"])
        XCTAssertFalse(emptyCell.isFilled)
        XCTAssertEqual(emptyCell.corners, [.topLeft, .bottomRight])

        XCTAssertNil(byCoord["12,18"])
    }

    #if canImport(AppKit) && canImport(CoreImage)
    func testMacOSRenderedCodesScanBackToOriginalPayload() throws {
        QRCodeHooks.install(.placeholder)
        let payloads = [
            "https://t.me/telegram",
            "tg://login?token=abc123XYZ",
        ]
        let detector = try XCTUnwrap(
            CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        )
        let args = TransformImageArguments(
            corners: ImageCorners(),
            imageSize: CGSize(width: 240, height: 240),
            boundingSize: CGSize(width: 240, height: 240)
        )
        for payload in payloads {
            var rendered: CGContext?
            let semaphore = DispatchSemaphore(value: 0)
            let disposable = qrCode(string: payload, color: .black, backgroundColor: .white, icon: .cutout, ecl: "Q").start(next: { _, render in
                rendered = render(args)
                semaphore.signal()
            })
            _ = semaphore.wait(timeout: .now() + 5)
            disposable.dispose()

            let cgImage = try XCTUnwrap(rendered?.makeImage())
            let features = detector.features(in: CIImage(cgImage: cgImage)).compactMap { $0 as? CIQRCodeFeature }
            XCTAssertEqual(features.first?.messageString, payload)
        }
    }
    #endif
}
