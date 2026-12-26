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

    private final class Library: PlatformFilePanels {
        let photos: [Photo]
        init(_ photos: [Photo]) { self.photos = photos }
        func choosePhotos(limit: Int, in window: AnyObject, completion: @escaping ([PlatformPhoto]) -> Void) -> PlatformPanel? { completion(photos); return nil }
        func open(_: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel { fatalError() }
        func save(_: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel { fatalError() }
    }

    private let picker = StoryPhotoLibraryPicker()
    private var results: [StoryPhotoLibraryPicker.Result] = []

    private func pick(_ photos: [Photo], limit: Int) {
        let usual = Platform.current
        Platform.install(Platform.headless(filePanels: Library(photos)))
        defer { Platform.install(usual) }
        picker.present(in: self, limit: limit) { self.results.append($0) }
    }

    private func turnMainQueue() {
        let turned = expectation(description: "main queue")
        DispatchQueue.main.async { turned.fulfill() }
        wait(for: [turned], timeout: 5)
    }

    func testPhotosLoadOneByOneInOrderUpToTheLimitAndFailuresAreCounted() {
        let photos = [Photo("first.jpg"), Photo(nil), Photo("third.mov"), Photo("over.jpg")]
        pick(photos, limit: 3)
        for (index, photo) in photos.enumerated() {
            XCTAssertTrue(photos[(index + 1)...].allSatisfy { $0.answer == nil })
            photo.answer?()
            turnMainQueue()
        }
        XCTAssertNil(photos[3].answer)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.chosen, 4)
        XCTAssertEqual(results.first?.failed, 1)
        XCTAssertEqual(results.first?.files.map { $0.url.lastPathComponent.suffix(9) }, ["first.jpg", "third.mov"])
    }

    func testCancellingStopsTheCopyAndDropsALateAnswer() {
        let photos = [Photo("late.jpg"), Photo("next.jpg")]
        pick(photos, limit: 2)
        picker.cancel()
        XCTAssertEqual(results.map(\.files.count), [0])
        XCTAssertTrue(photos[0].progress.isCancelled)
        photos[0].answer?()
        turnMainQueue()
        XCTAssertNil(photos[1].answer)
        XCTAssertEqual(results.count, 1)
    }
}
