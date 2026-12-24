#if os(Linux)
import DocumentXPC
import Foundation
import PlatformServices
import XCTest
@testable import DocumentRecognitionService

final class LinuxRecognitionTests: XCTestCase {
    func testOnlyInstalledLanguageModelsAreSelected() {
        let other = ["configs", "osd.traineddata", "equ.traineddata", ".traineddata", "a+b.traineddata", "../eng.traineddata"]
        XCTAssertEqual(LinuxRecognitionService.languages(in: other), "")
        XCTAssertEqual(LinuxRecognitionService.languages(in: other + ["rus.traineddata", "eng.traineddata"]), "eng+rus")
        XCTAssertEqual(LinuxRecognitionService.languages(in: ["chi_sim.traineddata"]), "chi_sim")
        XCTAssertEqual(LinuxRecognitionService.languages(in: ["deu.traineddata", "fra.traineddata", "eng.traineddata"]), "eng+deu")
    }

    func testPaddedRowsAndPremultipliedAlpha() throws {
        let bytes = Data([99, 255, 0, 0, 255, 0, 0, 0, 128, 45, 46, 47, 48,
                          0, 0, 255, 255, 0, 0, 0, 0, 45, 46, 47, 48]).dropFirst()
        func gray(_ format: UInt32) throws -> [UInt8] {
            let surface = try XCTUnwrap(DocumentSurface(width: 2, height: 2, bytesPerRow: 12, pixelFormat: format, pixels: bytes))
            return try RecognitionPixels(surface, isCancelled: { false }).gray
        }
        XCTAssertEqual(try gray(DocumentSurface.rgbaFormat), [77, 127, 29, 255])
        XCTAssertEqual(try gray(DocumentSurface.bgraFormat), [29, 127, 77, 255])
    }

    func testOddDimensionsAreBoundedAndConversionCanStopBetweenRows() throws {
        let row = 8191 * 4
        var pixels = Data(repeating: 255, count: row * 3)
        pixels[(row * 3 - 4) ..< (row * 3 - 1)] = Data(count: 3)
        let surface = try XCTUnwrap(DocumentSurface(width: 8191, height: 3, bytesPerRow: row, pixels: pixels))
        let picture = try RecognitionPixels(surface, isCancelled: { false })
        XCTAssertEqual(picture.width, 4096)
        XCTAssertEqual(picture.height, 2)
        XCTAssertEqual(picture.gray.last, 0)
        var rows = 0
        XCTAssertThrowsError(try RecognitionPixels(surface) { rows += 1; return rows == 2 }) {
            XCTAssertEqual($0 as? IsolatedFailureCode, .cancelled)
        }
    }
}
#endif
