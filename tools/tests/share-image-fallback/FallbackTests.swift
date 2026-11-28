import Foundation
import CoreFoundation
import ImageIO
import XCTest
import SwiftSignalKit

enum Attribute: Equatable {
    case FileName(fileName: String)
}

enum StandaloneMedia: Equatable {
    case image(Data)
    case file(data: Data, mimeType: String, attributes: [Attribute])
}

func MIMEType(_ path: String) -> String {
    switch URL(fileURLWithPath: path).pathExtension {
    case "png": return "image/png"
    case "gif": return "image/gif"
    default: return "application/octet-stream"
    }
}

final class Logger {
    static let shared = Logger()
    var messages: [String] = []
    func log(_ category: String, _ message: String) {
        messages.append(category + ": " + message)
    }
}

var metadataAvailable = true
var thumbnailAvailable = true
var encodingAvailable = true
var metadataCalls = 0

func remoteImageSourceCreateWithData(_ data: CFData, _ options: NSDictionary?) -> Int? {
    XCTAssertFalse(Thread.isMainThread)
    metadataCalls += 1
    return metadataAvailable ? 1 : nil
}

func remoteImageSourceCreateThumbnailAtIndex(_ source: Int, _ index: Int, _ options: NSDictionary) -> Int? {
    XCTAssertFalse(Thread.isMainThread)
    return thumbnailAvailable ? 1 : nil
}

struct NSBitmapImageRep {
    enum Format { case jpeg }
    enum Property: Hashable { case compressionFactor }
    init(cgImage: Int) {}
    func representation(using: Format, properties: [Property: Double]) -> Data? {
        return encodingAvailable ? Data([9, 8, 7]) : nil
    }
}

final class Controller {
    private let queue = Queue(name: "ShareImageFallbackTests")
__PREPARATION__
}

final class FallbackTests: XCTestCase {
    private let data = Data([1, 2, 3, 4])

    override func setUp() {
        metadataAvailable = true
        thumbnailAvailable = true
        encodingAvailable = true
        metadataCalls = 0
        Logger.shared.messages = []
    }

    private func prepare(_ path: String?) -> [StandaloneMedia] {
        let completed = expectation(description: "completed")
        var result: [StandaloneMedia] = []
        let disposable = Controller().prepareMedia(path.map { URL(fileURLWithPath: $0) }, data).start(next: { result.append($0) }, completed: { completed.fulfill() })
        wait(for: [completed], timeout: 2)
        disposable.dispose()
        return result
    }

    func testAvailableServiceSendsPhoto() {
        XCTAssertEqual(prepare("/tmp/photo.png"), [.image(Data([9, 8, 7]))])
        XCTAssertEqual(metadataCalls, 1)
        XCTAssertTrue(Logger.shared.messages.isEmpty)
    }

    func testUnavailableServicePreservesPhotoAsFileAndLogs() {
        metadataAvailable = false
        XCTAssertEqual(prepare("/tmp/photo.png"), [.file(data: data, mimeType: "image/png", attributes: [.FileName(fileName: "photo.png")])])
        XCTAssertEqual(Logger.shared.messages.count, 1)
    }

    func testServiceLossAfterMetadataPreservesPhotoAsFileAndLogs() {
        thumbnailAvailable = false
        XCTAssertEqual(prepare("/tmp/photo.png"), [.file(data: data, mimeType: "image/png", attributes: [.FileName(fileName: "photo.png")])])
        XCTAssertEqual(Logger.shared.messages.count, 1)
    }

    func testEncodingFailurePreservesPhotoAsFileAndLogs() {
        encodingAvailable = false
        XCTAssertEqual(prepare("/tmp/photo.png"), [.file(data: data, mimeType: "image/png", attributes: [.FileName(fileName: "photo.png")])])
        XCTAssertEqual(Logger.shared.messages.count, 1)
    }

    func testPastedPhotoFailurePreservesBytesAndLogs() {
        metadataAvailable = false
        XCTAssertEqual(prepare(nil), [.file(data: data, mimeType: "application/octet-stream", attributes: [.FileName(fileName: "Unnamed.file")])])
        XCTAssertEqual(Logger.shared.messages.count, 1)
    }

    func testGifAndFilesBypassImagePreparation() {
        XCTAssertEqual(prepare("/tmp/animation.gif"), [.file(data: data, mimeType: "image/gif", attributes: [.FileName(fileName: "animation.gif")])])
        XCTAssertEqual(prepare("/tmp/document.bin"), [.file(data: data, mimeType: "application/octet-stream", attributes: [.FileName(fileName: "document.bin")])])
        XCTAssertEqual(metadataCalls, 0)
        XCTAssertTrue(Logger.shared.messages.isEmpty)
    }
}
