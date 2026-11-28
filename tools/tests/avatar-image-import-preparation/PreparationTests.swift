import XCTest
import AppKit
import SwiftSignalKit

enum VideoAvatarGeneratorState: Equatable {
    case start(String)
    case progress(Float)
    case complete(String, String, Double?)
    case error
}

private var pending: [(String, Subscriber<NSImage?, NoError>)] = []

func isolatedImageSignal(_ url: URL) -> Signal<NSImage?, NoError> {
    return Signal { subscriber in
        pending.append((url.path, subscriber))
        return EmptyDisposable
    }
}

__PREPARATION__

final class PreparationTests: XCTestCase {
    override func setUp() { pending = [] }

    private func finish(_ image: NSImage? = NSImage(size: NSSize(width: 2, height: 2))) {
        let subscriber = pending.removeFirst().1
        subscriber.putNext(image)
        subscriber.putCompletion()
    }

    func testProgressCannotCancelStartImageOrOvertakeItsPublication() {
        let source = ValuePipe<VideoAvatarGeneratorState>()
        var states: [VideoAvatarGeneratorState] = []
        var images: [NSImage?] = []
        let disposable = prepareAvatarVideoImages(source.signal(), includeCompleted: true).start(next: { state, image in
            states.append(state)
            images.append(image)
        })
        source.putNext(.start("/start"))
        source.putNext(.progress(0.5))
        source.putNext(.complete("/thumb", "/video", nil))
        XCTAssertTrue(states.isEmpty)
        XCTAssertEqual(pending.map { $0.0 }, ["/start"])
        finish()
        XCTAssertEqual(states, [.start("/start"), .progress(0.5)])
        XCTAssertNotNil(images[0])
        XCTAssertNil(images[1])
        XCTAssertEqual(pending.map { $0.0 }, ["/thumb"])
        finish()
        XCTAssertEqual(states.last, .complete("/thumb", "/video", nil))
        XCTAssertNotNil(images.last!)
        disposable.dispose()
    }

    func testDisposalSuppressesLatePreviewAndQueuedCompletion() {
        let source = ValuePipe<VideoAvatarGeneratorState>()
        var states: [VideoAvatarGeneratorState] = []
        let disposable = prepareAvatarVideoImages(source.signal(), includeCompleted: true).start(next: { states.append($0.0) })
        source.putNext(.start("/start"))
        source.putNext(.complete("/thumb", "/video", nil))
        disposable.dispose()
        finish()
        XCTAssertTrue(states.isEmpty)
        XCTAssertTrue(pending.isEmpty)
    }

    func testInvalidImageKeepsProgressAndCompletionAvailable() {
        let source = ValuePipe<VideoAvatarGeneratorState>()
        var states: [VideoAvatarGeneratorState] = []
        let disposable = prepareAvatarVideoImages(source.signal()).start(next: { state, image in
            XCTAssertNil(image)
            states.append(state)
        })
        source.putNext(.start("/bad"))
        source.putNext(.progress(0.5))
        finish(nil)
        XCTAssertEqual(states, [.start("/bad"), .progress(0.5)])
        disposable.dispose()
    }

    func testCompletedImageIsPreparedWithoutStartEvent() {
        var completed = false
        let disposable = prepareAvatarVideoImages(.single(.complete("/thumb", "/video", nil)), includeCompleted: true).start(next: { state, image in
            XCTAssertEqual(state, .complete("/thumb", "/video", nil))
            XCTAssertNotNil(image)
        }, completed: { completed = true })
        XCTAssertFalse(completed)
        finish()
        XCTAssertTrue(completed)
        disposable.dispose()
    }

    func testUnusedCompletedPreviewAndErrorDoNotDecode() {
        var states: [VideoAvatarGeneratorState] = []
        let source = ValuePipe<VideoAvatarGeneratorState>()
        let disposable = prepareAvatarVideoImages(source.signal()).start(next: { states.append($0.0) })
        source.putNext(.complete("/thumb", "/video", nil))
        source.putNext(.error)
        XCTAssertEqual(states, [.complete("/thumb", "/video", nil), .error])
        XCTAssertTrue(pending.isEmpty)
        disposable.dispose()
    }
}

private final class SuggestItem {
    let thumb: URL
    init(_ path: String) { thumb = URL(fileURLWithPath: path) }
}
private final class SuggestImageView { var image: ObjectIdentifier? }
private var imageRequests: [(URL, (NSImage?) -> Void)] = []
private func isolatedImage(contentsOf url: URL, completion: @escaping (NSImage?) -> Void) {
    imageRequests.append((url, completion))
}
private final class SuggestView {
    var item: SuggestItem?
    let newPhoto = SuggestImageView()
    var photoURL: URL?
    func set(_ item: SuggestItem) {
        self.item = item
__SUGGEST_PHOTO__
    }
}
final class SuggestPhotoTests: XCTestCase {
    override func setUp() { imageRequests = [] }
    func testSameURLKeepsPendingDecodeAndVisiblePixels() {
        let view = SuggestView()
        let item = SuggestItem("/a")
        view.set(item)
        view.set(item)
        XCTAssertEqual(imageRequests.count, 1)
        let image = NSImage(size: NSSize(width: 2, height: 2))
        imageRequests[0].1(image)
        XCTAssertEqual(view.newPhoto.image, ObjectIdentifier(image))
        view.set(item)
        XCTAssertEqual(view.newPhoto.image, ObjectIdentifier(image))
        XCTAssertEqual(imageRequests.count, 1)
    }
    func testFailedPreviewCanRetryOnNextBinding() {
        let view = SuggestView()
        let item = SuggestItem("/a")
        view.set(item)
        imageRequests[0].1(nil)
        view.set(item)
        XCTAssertEqual(imageRequests.count, 2)
    }
    func testReusedRowDoesNotPublishAnOlderURL() {
        let view = SuggestView()
        view.set(SuggestItem("/a"))
        view.set(SuggestItem("/b"))
        let image = NSImage(size: NSSize(width: 2, height: 2))
        imageRequests[0].1(image)
        XCTAssertNil(view.newPhoto.image)
        imageRequests[1].1(image)
        XCTAssertEqual(view.newPhoto.image, ObjectIdentifier(image))
    }
    func testEquivalentNewItemCanUsePendingDecode() {
        let view = SuggestView()
        view.set(SuggestItem("/a"))
        view.set(SuggestItem("/a"))
        let image = NSImage(size: NSSize(width: 2, height: 2))
        imageRequests[0].1(image)
        XCTAssertEqual(view.newPhoto.image, ObjectIdentifier(image))
        XCTAssertEqual(imageRequests.count, 1)
    }
}

private final class DragItem {
    var images: [ObjectIdentifier] = []
    func updatePhoto(_ image: NSImage, _ control: Int) { images.append(ObjectIdentifier(image)) }
}
private struct DragSender { let draggingPasteboard = 0 }
private var dragRequests: [(NSImage?) -> Void] = []
private func isolatedImage(pasteboard: Int, completion: @escaping (NSImage?) -> Void) {
    dragRequests.append(completion)
}
private final class DragView {
    var activeDragging = true
    var item: AnyObject?
    let photoEditableView = 0
    var photoImportGeneration: UInt64 = 0
    var window: Int? = 1
__AVATAR_DROP__
}
final class AvatarDropTests: XCTestCase {
    override func setUp() { dragRequests = [] }
    func testNewerDropSupersedesPendingImageOnSameItem() {
        let view = DragView()
        let item = DragItem()
        view.item = item
        XCTAssertTrue(view.performDragOperation(DragSender()))
        view.activeDragging = true
        XCTAssertTrue(view.performDragOperation(DragSender()))
        let oldImage = NSImage(size: NSSize(width: 2, height: 2))
        let newImage = NSImage(size: NSSize(width: 3, height: 3))
        dragRequests[1](newImage)
        dragRequests[0](oldImage)
        XCTAssertEqual(item.images, [ObjectIdentifier(newImage)])
    }
    func testDetachedViewCannotPublishPendingDrop() {
        let view = DragView()
        let item = DragItem()
        view.item = item
        XCTAssertTrue(view.performDragOperation(DragSender()))
        view.window = nil
        dragRequests[0](NSImage(size: NSSize(width: 2, height: 2)))
        XCTAssertTrue(item.images.isEmpty)
    }
}
