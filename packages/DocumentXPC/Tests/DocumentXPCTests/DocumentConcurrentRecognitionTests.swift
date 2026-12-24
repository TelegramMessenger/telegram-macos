import BoundedMemory
import DocumentImportCore
import XCTest
import Darwin
@testable import DocumentXPC
@testable import DocumentServer

private struct MarkedReader: DocumentReader {
    let marker = BMCrashCurrent()
    let kinds = Locked<[DocumentRecognition.Kind]>([])
    var cancellations: [() -> Void] { [] }
    var texts: [Reading]? { [] }
    var codes: [Reading]? { [] }

    func open(_ picture: Void) {}

    func read(_ kinds: [DocumentRecognition.Kind], in session: Void) throws {
        var stack = stack_t()
        XCTAssertEqual(sigaltstack(nil, &stack), 0)
        XCTAssertEqual(stack.ss_flags & SS_DISABLE, 0)
        XCTAssertNotEqual(marker, 0)
        XCTAssertEqual(BMCrashCurrent(), marker)
        self.kinds.withLock { $0 += kinds }
    }
}

final class DocumentConcurrentRecognitionTests: XCTestCase {
    func testQRWorkerCarriesTheCrashMarker() {
        awaitCallback("background recognition", timeout: 3) { done in
            DispatchQueue.global().async {
                BoardCrashMarker.install(culprit: 2)
                if let board = DocumentLimits.makeSurface(width: 16, height: 1) as? SurfaceBytes.Buffer, let word = BoardWord(board, offset: 0) {
                    word.withCrashMarker {
                        let reader = MarkedReader(), readers = DocumentRecognitionCache(make: { reader }) { _, _ in }
                        XCTAssertEqual(try? DocumentParser.recognizer.recognize((), mode: .textAndQR, readers: readers)?.count, 0)
                        XCTAssertEqual(Set(reader.kinds.current), [.text, .qr])
                    }
                } else { XCTFail("No surface for the crash marker") }
                done()
            }
        }
    }
}
