import PlatformServices
import XCTest
@testable import StoryCreation

final class StoryPhotoLibraryImportTests: XCTestCase {
    private final class Photo: PlatformPhoto {
        let name: String?
        let progress = Progress(totalUnitCount: 0)
        var answer: (() -> Void)?

        init(_ name: String?) { self.name = name }

        func copy(into directory: URL, completion: @escaping (URL?) -> Void) -> Progress? {
            let url = name.map { directory.appendingPathComponent("\(UUID().uuidString)-\($0)") }
            if let url { try? Data([1]).write(to: url) }
            answer = { completion(url) }
            return progress
        }
    }

    private func turnMainQueue() {
        let turned = expectation(description: "main queue")
        DispatchQueue.main.async { turned.fulfill() }
        wait(for: [turned], timeout: 5)
    }

    func testPhotosLoadOneByOneInOrderAndFailuresAreCounted() {
        let photos = [Photo("first.jpg"), Photo(nil), Photo("third.mov")]
        let importer = StoryPhotoLibraryImport()
        var results: [StoryPhotoLibraryImport.Result] = []
        importer.start(photos) { results.append($0) }
        for (index, photo) in photos.enumerated() {
            XCTAssertTrue(photos[(index + 1)...].allSatisfy { $0.answer == nil })
            photo.answer?()
            turnMainQueue()
        }
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.failed, 1)
        XCTAssertEqual(results.first?.files.map { $0.url.lastPathComponent.suffix(9) }, ["first.jpg", "third.mov"])
    }

    func testCancellingStopsTheCopyAndDropsALateAnswer() {
        let photos = [Photo("late.jpg"), Photo("next.jpg")]
        let importer = StoryPhotoLibraryImport()
        importer.start(photos) { _ in XCTFail("cancelled import answered") }
        importer.cancel()
        XCTAssertTrue(photos[0].progress.isCancelled)
        photos[0].answer?()
        turnMainQueue()
        XCTAssertNil(photos[1].answer)
    }
}
