import MacPixels
import PlatformServices
import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentRecognitionRuntimeTests: XCTestCase {
    @available(macOS 10.15, *)
    func testTheRuntimeKeepsItsReaderUntilARecognitionFails() throws {
        let runtime = DocumentRecognitionRuntime(), reader = runtime.withRequests(progress: nil) { $0 }
        XCTAssertEqual(DocumentParser.recognize(image: try makeTestImage(width: 64, height: 64), mode: .textAndQR, runtime: runtime)?.count, 0)
        XCTAssertTrue(runtime.withRequests(progress: nil) { $0 === reader })
        let hasFailed = DocumentParser.recognize(image: try makeTestImage(width: 1, height: 1), mode: .text, runtime: runtime) == nil
        XCTAssertEqual(runtime.withRequests(progress: nil) { $0 !== reader }, hasFailed)
    }

    @available(macOS 10.15, *)
    func testTheWorkerReportsProgressAndRegistersBothRequests() throws {
        let surface = try XCTUnwrap(DocumentClient.surface(PlatformImage(makeTestImage(width: 64, height: 64)), space: .deviceRGB))
        awaitCallback("recognized", timeout: 10) { done in
            DispatchQueue.global().async {
                let fractions = Locked<[Double]>([]), registered = Locked<[Int]>([])
                XCTAssertNotNil(try? DocumentParser.recognize(surface: surface, mode: .textAndQR, progress: { value in fractions.withLock { $0.append(value) } }, register: { actions in registered.withLock { $0.append(actions.count) } }))
                XCTAssertFalse(fractions.current.isEmpty)
                XCTAssertEqual(registered.current, [2, 0])
                done()
            }
        }
    }

    @available(macOS 10.15, *)
    func testAPictureThatVisionRefusesIsOpenedAgainAsAPixelBuffer() throws {
        let surface = try XCTUnwrap(DocumentClient.surface(PlatformImage(makeTestImage(width: 2, height: 2, bgra: true)), space: .deviceRGB))
        let runtime = DocumentRecognitionRuntime(), reader = runtime.withRequests(progress: nil) { $0 }
        var registered: [Int] = []
        let values = try? DocumentParser.recognize(surface: surface, mode: .text, progress: nil, register: { registered.append($0.count) }, runtime: runtime)
        guard values == nil else { throw XCTSkip("Vision reads a picture of four pixels") }
        XCTAssertEqual(registered, [2, 0, 2, 0])
        XCTAssertFalse(runtime.withRequests(progress: nil) { $0 === reader })
    }

    func testPDFWarmupRunsSynthetically() {
        awaitCallback("native synthetic PDF warmed", timeout: 3) { done in
            DispatchQueue.global().async { let warmup = DocumentServiceWarmup(); XCTAssertTrue(warmup.preparePDF()); XCTAssertTrue(warmup.preparePDF()); done() }
        }
    }
}
