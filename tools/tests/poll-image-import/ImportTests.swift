import Cocoa
import SwiftSignalKit
import XCTest

private struct Media {}
private struct InputDataIdentifier {}
private struct Account {}
private struct Context { let account = Account() }
private struct MediaSenderContainer { let path: String; let isFile: Bool }
private enum NewPollMedia { case file(path: String, thumbnail: CGImage?, media: Media) }
private struct State {
    func withUpdatedOptionMedia(_ id: InputDataIdentifier, _ media: NewPollMedia) -> State { self }
    func withUpdatedSolutionMedia(_ media: NewPollMedia) -> State { self }
    func withUpdatedDescriptionMedia(_ media: NewPollMedia) -> State { self }
}
private final class PollResultsHooks {
    static let shared = PollResultsHooks()
    var generated: [String] = []
    func generateMedia(_ container: MediaSenderContainer, _ account: Account, _ secret: Bool) -> Signal<(Media, String), NoError> {
        generated.append(container.path)
        return .single((Media(), container.path))
    }
}
private let photoExts = ["png"]
private var completions: [String: (NSImage?) -> Void] = [:]
private var encodings: [String] = []
private var imageNames: [ObjectIdentifier: String] = [:]
private extension String { var nsstring: NSString { self as NSString } }
private func isolatedImage(contentsOf url: URL, completion: @escaping (NSImage?) -> Void) {
    completions[url.path] = completion
}
private func isolatedImageSignal(_ url: URL) -> Signal<NSImage?, NoError> {
    Signal { subscriber in
        isolatedImage(contentsOf: url) { image in
            subscriber.putNext(image)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}
private func putToTemp(image: NSImage, compress: Bool) -> Signal<String, NoError> {
    encodings.append(imageNames[ObjectIdentifier(image)]!)
    return .single("/encoded/" + imageNames[ObjectIdentifier(image)]!)
}
private final class Harness {
    let uploadDisposables = DisposableDict<String>()
    var uploaded = 0
    var select: ((String, String) -> Void)!
    init() {
        let context = Context()
        let uploadDisposables = self.uploadDisposables
        let updateState: ((State) -> State) -> Void = { _ in }
        let uploadPollMedia: (Media, String, CGImage?, InputDataIdentifier?) -> Void = { [weak self] _, _, _, _ in self?.uploaded += 1 }
__GENERATE__
        select = { path, slotKey in
            let optionId: InputDataIdentifier? = nil
__SELECTION__
        }
    }
    func finish(_ path: String, valid: Bool = true) {
        let image = NSImage(size: CGSize(width: 10, height: 10))
        imageNames[ObjectIdentifier(image)] = path
        completions.removeValue(forKey: path)?(valid ? image : nil)
    }
}

final class PollImageImportTests: XCTestCase {
    override func setUp() {
        completions = [:]
        encodings = []
        imageNames = [:]
        PollResultsHooks.shared.generated = []
    }
    func testDeletingSlotDuringDecodeSuppressesEncodingAndUpload() {
        let harness = Harness()
        harness.select("/first.png", "description")
        harness.uploadDisposables.set(nil, forKey: "description_gen")
        harness.finish("/first.png")
        XCTAssertTrue(encodings.isEmpty)
        XCTAssertTrue(PollResultsHooks.shared.generated.isEmpty)
        XCTAssertEqual(harness.uploaded, 0)
    }
    func testNewSelectionSupersedesPendingDecode() {
        let harness = Harness()
        harness.select("/first.png", "description")
        harness.select("/second.png", "description")
        harness.finish("/second.png")
        harness.finish("/first.png")
        XCTAssertEqual(encodings, ["/second.png"])
        XCTAssertEqual(PollResultsHooks.shared.generated, ["/encoded//second.png"])
        XCTAssertEqual(harness.uploaded, 1)
    }
    func testClosingPollSuppressesLateImportsAcrossSlots() {
        let harness = Harness()
        harness.select("/first.png", "description")
        harness.select("/second.png", "solution")
        harness.uploadDisposables.dispose()
        harness.finish("/first.png")
        harness.finish("/second.png")
        XCTAssertTrue(encodings.isEmpty)
        XCTAssertTrue(PollResultsHooks.shared.generated.isEmpty)
        XCTAssertEqual(harness.uploaded, 0)
    }
    func testInvalidImageKeepsExistingOriginalFileFallback() {
        let harness = Harness()
        harness.select("/first.png", "description")
        harness.finish("/first.png", valid: false)
        XCTAssertTrue(encodings.isEmpty)
        XCTAssertEqual(PollResultsHooks.shared.generated, ["/first.png"])
        XCTAssertEqual(harness.uploaded, 1)
    }
}
