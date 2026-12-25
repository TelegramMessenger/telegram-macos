import DocumentXPC
import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import OnDeviceSpeech

final class RecognitionResultTests: XCTestCase {
    private var client: DocumentClient!
    private var asksForCodesAlone = false
    private let photo = MediaId(namespace: Namespaces.Media.CloudImage, id: 1)

    override func setUp() {
        super.setUp()
        (client, asksForCodesAlone) = (TextRecognizing.documentClient, TextRecognizing.asksForCodesAlone)
    }

    override func tearDown() {
        (TextRecognizing.documentClient, TextRecognizing.asksForCodesAlone) = (client, asksForCodesAlone)
        super.tearDown()
    }

    private func observation(_ kind: DocumentRecognition.Kind, _ text: String) -> DocumentRecognition {
        DocumentRecognition(kind: kind, text: text, topLeft: CGPoint(x: 0.25, y: 0.75), topRight: CGPoint(x: 0.5, y: 0.75), bottomLeft: CGPoint(x: 0.25, y: 0.5),
                            bottomRight: CGPoint(x: 0.5, y: 0.5), boundingBox: CGRect(x: 0.25, y: 0.5, width: 0.25, height: 0.25))
    }

    private func answer(with answers: [DocumentRecognitionMode: [DocumentRecognition]], asksForCodesAlone: Bool = true, before: @escaping () -> Void = {}) -> () -> [DocumentRecognitionMode] {
        let asked = Atomic<[DocumentRecognitionMode]>(value: [])
        let service = HeadlessIsolatedHelpers.service(.documentRecognition, work: { request, _ in
            guard case let .recognize(mode, _)? = DocumentRequest(request.message, as: request.operation)?.kind else { return .success(Data()) }
            _ = asked.modify { $0 + [mode] }
            before()
            return answers[mode].flatMap { try? JSONEncoder().encode($0) }.map { .success($0) } ?? .failure(.unsupportedInput)
        })
        TextRecognizing.documentClient = DocumentClient { service }
        TextRecognizing.asksForCodesAlone = asksForCodesAlone
        return { asked.with { $0 } }
    }

    private func recognize(_ image: PlatformImage = .empty, postbox: Postbox? = nil, failsWhenUnavailable: Bool = false, asksForCodesAlone: Bool = true, answers: [DocumentRecognitionMode: [DocumentRecognition]]) -> (result: TextRecognizing.Result?, asked: [DocumentRecognitionMode]) {
        let asked = answer(with: answers, asksForCodesAlone: asksForCodesAlone)
        let done = expectation(description: "recognized")
        let finished = Atomic<TextRecognizing.Result?>(value: nil)
        let disposable = TextRecognizing.recognize(image, postbox: postbox, stableId: photo, failsWhenUnavailable: failsWhenUnavailable).start(next: { result in
            if case .finish = result { _ = finished.swap(result) }
        }, error: { _ in done.fulfill() }, completed: { done.fulfill() })
        wait(for: [done], timeout: 10)
        disposable.dispose()
        return (finished.with { $0 }, asked())
    }

    private func texts(_ result: TextRecognizing.Result?) -> [String]? {
        guard case let .finish(_, texts, _)? = result else { return nil }
        return texts.map(\.text)
    }

    func testASystemThatReadsTextGivesTextAndCodesAtOnce() throws {
        let all = [observation(.text, "hello"), observation(.qr, "t.me/durov"), observation(.text, "world")]
        for failsWhenUnavailable in [false, true] {
            let (result, asked) = recognize(failsWhenUnavailable: failsWhenUnavailable, answers: [.textAndQR: all, .qr: [all[1]]])
            XCTAssertEqual(asked, [.textAndQR])
            XCTAssertEqual(texts(result), ["hello", "world"])
            XCTAssertEqual(result?.barcodes.map(\.payload), ["t.me/durov"])
            let code = try XCTUnwrap(result?.barcodes.first)
            XCTAssertEqual([code.topLeft, code.topRight, code.bottomLeft, code.bottomRight], [CGPoint(x: 0.25, y: 0.75), CGPoint(x: 0.5, y: 0.75), CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.5, y: 0.5)])
        }
    }

    func testASystemThatCannotReadTextStillFindsCodes() {
        let (result, asked) = recognize(answers: [.qr: [observation(.qr, "tg://resolve?domain=durov")]])
        XCTAssertEqual(asked, [.textAndQR, .qr])
        XCTAssertEqual(texts(result), [])
        XCTAssertEqual(result?.barcodes.map(\.link), ["tg://resolve?domain=durov"])
    }

    func testTextThatCannotBeReadIsAFailureAndNotAnEmptyAnswer() {
        let (result, asked) = recognize(failsWhenUnavailable: true, answers: [.qr: [observation(.qr, "t.me/durov")]])
        XCTAssertNil(result)
        XCTAssertEqual(asked, [.textAndQR])
    }

    func testTheMacAsksOnceAsBefore() {
        #if os(macOS)
        XCTAssertFalse(asksForCodesAlone)
        #else
        XCTAssertTrue(asksForCodesAlone)
        #endif
        let (result, asked) = recognize(asksForCodesAlone: false, answers: [.qr: [observation(.qr, "t.me/durov")]])
        XCTAssertEqual(asked, [.textAndQR])
        XCTAssertEqual(texts(result), [])
        XCTAssertEqual(result?.barcodes.count, 0)
    }

    func testAPictureWithoutPixelsIsNotSent() {
        let empty = PlatformImage(width: 0, height: 0, storage: PlatformImage.empty.storage)
        let (result, asked) = recognize(empty, answers: [.textAndQR: [observation(.text, "hello")]])
        XCTAssertEqual(texts(result), [])
        XCTAssertEqual(asked, [])
        XCTAssertNil(recognize(empty, failsWhenUnavailable: true, answers: [:]).result)
    }

    func testNothingIsAskedAfterCancelling() {
        let started = expectation(description: "asked"), refused = DispatchSemaphore(value: 0)
        let asked = answer(with: [.qr: [observation(.qr, "t.me/durov")]], before: { started.fulfill(); refused.wait() })
        let events = Atomic(value: 0), count = { _ = events.modify { $0 + 1 } }
        let disposable = TextRecognizing.recognize(.empty, postbox: nil, stableId: nil).start(next: { _ in count() }, error: { _ in count() }, completed: count)
        wait(for: [started], timeout: 10)
        disposable.dispose()
        refused.signal()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(asked(), [.textAndQR])
        XCTAssertEqual(events.with { $0 }, 0)
    }

    private func read<T>(_ signal: Signal<T, NoError>) throws -> T {
        let ready = expectation(description: "value")
        var value: T?
        let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0; ready.fulfill() })
        defer { request.dispose() }
        wait(for: [ready], timeout: 20)
        return try XCTUnwrap(value)
    }

    func testCodesFoundWithoutTextAreNotStoredAndAnEarlierAnswerIsUsed() throws {
        initializeAccountManagement()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recognition-" + UUID().uuidString)
        defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) } }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let postbox = try read(openPostbox(basePath: folder.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                                           isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { opened -> Signal<Postbox, NoError> in if case let .postbox(postbox) = opened { return .single(postbox) } else { return .complete() } })
        defer { for storage in [postbox.mediaBox.storageBox, postbox.mediaBox.cacheStorageBox] { _ = try? read(storage.totalSize()) } }
        let code = observation(.qr, "t.me/durov")

        XCTAssertEqual(recognize(postbox: postbox, answers: [.qr: [code]]).asked, [.textAndQR, .qr])
        let whole = recognize(postbox: postbox, answers: [.textAndQR: [observation(.text, "hello"), code]])
        XCTAssertEqual(whole.asked, [.textAndQR])
        XCTAssertEqual(texts(whole.result), ["hello"])
        let stored = recognize(postbox: postbox, answers: [:])
        XCTAssertEqual(stored.asked, [])
        XCTAssertEqual(texts(stored.result), ["hello"])
        XCTAssertEqual(stored.result?.barcodes.map(\.payload), ["t.me/durov"])

        struct Earlier: Codable {
            struct Entry: Codable { let stableId: MediaId, texts: [TextRecognizing.Result.Detected], barcodes: [TextRecognizing.Result.Barcode]? }
            var list: [Entry]
        }
        func replaceStored(_ change: @escaping (Earlier.Entry) -> Earlier.Entry) throws {
            _ = try read(postbox.transaction { transaction in
                transaction.updatePreferencesEntry(key: applicationSpecificPreferencesKey(1003), { entry in
                    entry?.get(Earlier.self).flatMap { PreferencesEntry(Earlier(list: $0.list.map(change))) }
                })
            })
        }
        try replaceStored { Earlier.Entry(stableId: $0.stableId, texts: $0.texts + $0.texts, barcodes: $0.barcodes) }
        let earlier = recognize(postbox: postbox, answers: [:])
        XCTAssertEqual(earlier.asked, [])
        XCTAssertEqual(texts(earlier.result), ["hello", "hello"])
        try replaceStored { Earlier.Entry(stableId: $0.stableId, texts: $0.texts, barcodes: nil) }
        XCTAssertEqual(recognize(postbox: postbox, answers: [.textAndQR: [code]]).asked, [.textAndQR])
    }

    func testLinkClassification() {
        func link(_ payload: String) -> String? {
            return TextRecognizing.Result.Barcode(payload: payload, topLeft: .zero, topRight: .zero, bottomLeft: .zero, bottomRight: .zero).link
        }
        XCTAssertEqual(link("https://telegram.org/"), "https://telegram.org/"); XCTAssertEqual(link("  https://t.me/durov\n"), "https://t.me/durov")
        XCTAssertEqual(link("tg://login?token=abc"), "tg://login?token=abc"); XCTAssertEqual(link("ton://transfer/EQ123"), "ton://transfer/EQ123")
        XCTAssertTrue((["http://t.me/durov", "https://t.me/durov"] as [String?]).contains(link("t.me/durov")), "a bare domain becomes a web link with the scheme NSDataDetector picks")
        XCTAssertNil(link("WIFI:S:Home;T:WPA;P:secret;;")); XCTAssertNil(link("Hello, visit telegram.org today")); XCTAssertNil(link("4006381333931")); XCTAssertNil(link("javascript:alert(1)"))
    }

    func testStoredCoordinatesKeepFloatPrecisionAndRejectInvalidText() throws {
        let tenth = CGFloat(Float("0.1")!)
        let point = try JSONDecoder().decode(TextRecognizing.Point.self, from: Data(#"{"_x":"0.1","_y":"nope"}"#.utf8)); let size = try JSONDecoder().decode(TextRecognizing.Size.self, from: Data(#"{"_width":"0.1","_height":"nope"}"#.utf8))
        XCTAssertEqual(point.x, tenth); XCTAssertNotEqual(point.x, 0.1); XCTAssertEqual(point.y, 0); XCTAssertEqual(size.width, tenth); XCTAssertEqual(size.height, 0)
        let detectedJSON = #"{"text":"hi","language":"en","_topLeft":{"_x":"0.1","_y":"0.2"},"_topRight":{"_x":"0.8","_y":"0.2"},"_bottomLeft":{"_x":"0.1","_y":"nope"},"_bottomRight":{"_x":"0.8","_y":"0.9"},"_boundingBox":{"origin":{"_x":"0.1","_y":"0.2"},"size":{"_width":"0.7","_height":"0.1"}}}"#
        let again = try JSONDecoder().decode(TextRecognizing.Result.Detected.self, from: JSONEncoder().encode(JSONDecoder().decode(TextRecognizing.Result.Detected.self, from: Data(detectedJSON.utf8))))
        let topLeft = CGPoint(x: tenth, y: CGFloat(Float("0.2")!)), topRight = CGPoint(x: CGFloat(Float("0.8")!), y: CGFloat(Float("0.2")!)), bottomLeft = CGPoint(x: tenth, y: 0), bottomRight = CGPoint(x: CGFloat(Float("0.8")!), y: CGFloat(Float("0.9")!))
        XCTAssertEqual(again.text, "hi"); XCTAssertEqual(again.language, "en"); XCTAssertEqual(again.topLeft, topLeft); XCTAssertEqual(again.topRight, topRight); XCTAssertEqual(again.bottomLeft, bottomLeft); XCTAssertEqual(again.bottomRight, bottomRight); XCTAssertEqual(again.boundingBox, CGRect(origin: topLeft, size: CGSize(width: CGFloat(Float("0.7")!), height: tenth)))
        let decoded = try JSONDecoder().decode(TextRecognizing.Result.Barcode.self, from: JSONEncoder().encode(TextRecognizing.Result.Barcode(payload: "https://t.me/telegram", topLeft: topLeft, topRight: topRight, bottomLeft: bottomLeft, bottomRight: bottomRight)))
        XCTAssertEqual(decoded.payload, "https://t.me/telegram"); XCTAssertEqual(decoded.topLeft, topLeft); XCTAssertEqual(decoded.topRight, topRight); XCTAssertEqual(decoded.bottomLeft, bottomLeft); XCTAssertEqual(decoded.bottomRight, bottomRight)
    }
}
