import DocumentImportCore
import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentSubjectLiftTests: XCTestCase {
    private struct Failure: Error {}

    private final class Reader: DocumentSubjectReader {
        var mask: () throws -> Mask? = { (IndexSet([1, 2]), 2, 1, { x, _ in x + 1 }) }
        var pixels: (IndexSet) throws -> Pixels? = { _ in (2, 1, 8, { Data([1, 2, 3, 4, 5, 6, 7, 9]) }) }
        private(set) var selected: [IndexSet] = []
        private(set) var cancelled = 0

        func cancel() { cancelled += 1 }
        func read() throws -> Mask? { try mask() }
        func pixels(of instances: IndexSet) throws -> Pixels? {
            selected.append(instances)
            return try pixels(instances)
        }
    }

    private enum Outcome: Equatable { case failed, empty, lifted(Data) }

    private func lift(_ reader: Reader, at point: CGPoint? = nil, output: (DocumentSubject, Data) -> Data? = { $1 }) -> Outcome {
        var registered: [Int] = []
        let result = DocumentSubjectLift.lift(reader, at: point, register: { actions in
            registered.append(actions.count)
            actions.forEach { $0() }
        }, output: { subject, rgba in
            XCTAssertEqual(registered, [1])
            return output(subject, rgba)
        })
        XCTAssertEqual(registered, [1, 0])
        XCTAssertEqual(reader.cancelled, 1)
        switch result {
        case .none: return .failed
        case .some(.none): return .empty
        case let .some(.some(value)): return .lifted(value)
        }
    }

    func testThePointSelectsAnInstanceAndItsPixelsAreCropped() {
        for (point, selected) in [(nil, IndexSet([1, 2])), (CGPoint(x: 0.1, y: 0.5), IndexSet(integer: 1)), (CGPoint(x: 0.9, y: 0.5), IndexSet(integer: 2))] as [(CGPoint?, IndexSet)] {
            let reader = Reader()
            XCTAssertEqual(lift(reader, at: point) { subject, rgba in
                XCTAssertEqual([subject.width, subject.height], [1, 1])
                XCTAssertEqual(subject.rect, CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
                return rgba
            }, .lifted(Data([7, 6, 5, 9])))
            XCTAssertEqual(reader.selected, [selected])
        }
    }

    func testAPictureWithoutASubjectIsEmpty() {
        for mask in [{ nil }, { (IndexSet(), 2, 1, { _, _ in 0 }) }, { throw Failure() }] as [() throws -> Reader.Mask?] {
            let reader = Reader()
            reader.mask = mask
            XCTAssertEqual(lift(reader), .empty)
            XCTAssertEqual(reader.selected, [])
        }
        for pixels in [{ _ in throw Failure() }, { _ in (2, 1, 8, { Data(count: 8) }) }] as [(IndexSet) throws -> Reader.Pixels?] {
            let reader = Reader()
            reader.pixels = pixels
            XCTAssertEqual(lift(reader), .empty)
        }
    }

    func testUnusablePixelsFailWithoutBeingCopied() {
        let unread: () -> Data? = { XCTFail("Copied pixels outside the limits"); return nil }
        for pixels in [{ _ in nil }, { _ in (2, 1, 8, { nil }) }, { _ in (2, 1, 7, unread) }, { _ in (0, 1, 8, unread) }, { _ in (8193, 1, 8193 * 4, unread) }, { _ in (1, 8192, DocumentLimits.maximumPixelBytes, unread) }] as [(IndexSet) throws -> Reader.Pixels?] {
            let reader = Reader()
            reader.pixels = pixels
            XCTAssertEqual(lift(reader), .failed)
        }
        XCTAssertEqual(lift(Reader()) { _, _ in nil }, .failed)
    }

    func testReplyEncodesMetadataAndHandlesEmptyAndFailure() throws {
        let reader = Reader()
        let lifted = try XCTUnwrap(DocumentSubjectLift.reply(reader, at: nil, register: nil) { $1 })
        let subject = try XCTUnwrap(DocumentRecordWire.decode(DocumentSubject.self, data: lifted.metadata))
        XCTAssertEqual([subject.width, subject.height], [1, 1])
        XCTAssertEqual(lifted.surface, Data([7, 6, 5, 9]))

        let emptyReader = Reader()
        emptyReader.mask = { nil }
        let empty = try XCTUnwrap(DocumentSubjectLift.reply(emptyReader, at: nil, register: nil) { $1 })
        XCTAssertTrue(empty.metadata.isEmpty)
        XCTAssertNil(empty.surface)

        XCTAssertNil(DocumentSubjectLift.reply(Reader(), at: nil, register: nil) { _, _ -> Data? in nil })
    }
}
