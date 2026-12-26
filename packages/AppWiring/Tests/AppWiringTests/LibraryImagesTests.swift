import AppWiring
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import XCTest

final class LibraryImagesTests: WiringTestCase {
    private let source = PictureSource()
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    private func accountWithPictures() throws -> WiredAccount {
        let context = try account()
        context.loomImages = source
        return context
    }

    private func temporaryPictures() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("loom-image-") } ?? [])
    }

    func testAPictureIsAnsweredOnceWithTheFirstOneThatArrives() throws {
        let call = try call(from: accountWithPictures()), first = try picture()
        var answers: [LoomPixelImage?] = []
        _ = AppLibrary.renderImage([.string("test:qr"), .int(20), .int(10)], call) { answers.append($0) }
        source.deliver(nil, final: false)
        XCTAssertEqual(answers.count, 0)
        source.deliver(first, final: false)
        source.deliver(try picture(), final: true)
        XCTAssertEqual(answers, [first])
        XCTAssertEqual(source.asked.map(\.name), ["test:qr"])
        XCTAssertEqual(source.asked.map(\.size), [CGSize(width: 20, height: 10)])

        answers = []
        _ = AppLibrary.renderImage([.string("test:qr"), .int(20), .int(10)], call) { answers.append($0) }
        source.deliver(nil, final: true)
        XCTAssertEqual(answers, [nil])
    }

    func testAPictureInMemoryIsReadyThroughEveryLayerOfThePageImages() throws {
        let provider = LoomPeerAvatars.makeProvider, picture = try picture(), size = CGSize(width: 2, height: 2), options = LoomImageOptions()
        AppHooks.installAvatars()
        defer { LoomPeerAvatars.makeProvider = provider }
        let page = try account().pageImages { $0.register("ready:") { _, _, _, deliver in deliver(picture, true); return nil } }
        let images = LoomChainedImageSource(.prefix("own:"), fallback: page) { _, _, _, _, _ in nil }
        XCTAssertFalse(images.hasReadyImage("ready:a", size: size, scale: 1, options: options))
        var arrived = false
        let request = images.loadImage("ready:a", size: size, scale: 1, options: options) { image, _ in arrived = image != nil }
        waitUntil("The picture arrives") { arrived }
        XCTAssertTrue(images.hasReadyImage("ready:a", size: size, scale: 1, options: options))
        XCTAssertFalse(images.hasReadyImage("ready:b", size: size, scale: 1, options: options))
        request?.cancel()
    }

    func testAPictureOfAWrongSizeOrNameIsNeverAskedFor() throws {
        let call = try call(from: accountWithPictures())
        let refused: [[Value]] = [
            [], [.string("test:qr"), .int(1)], [.string("other:qr"), .int(1), .int(1)], [.int(1), .int(1), .int(1)],
            [.string("test:qr"), .int(0), .int(1)], [.string("test:qr"), .int(1), .int(-1)], [.string("test:qr"), .int(4097), .int(1)], [.string("test:qr"), .int(1), .int(4097)],
            [.string("test:qr"), .double(.nan), .int(1)], [.string("test:qr"), .null, .int(1)],
        ]
        for args in refused {
            var answers: [LoomPixelImage?] = []
            AppLibrary.renderImage(args, call) { answers.append($0) }()
            XCTAssertEqual(answers, [nil], "\(args)")
        }
        XCTAssertEqual(source.asked.count, 0)

        var unknown: [LoomPixelImage?] = []
        _ = AppLibrary.renderImage([.string("test:qr"), .int(1), .int(1)], try self.call(from: nil)) { unknown.append($0) }
        XCTAssertEqual(unknown, [nil])
        XCTAssertEqual(source.asked.count, 0)

        _ = AppLibrary.renderImage([.string("test:qr"), .int(1), .int(4096)], call) { _ in }
        XCTAssertEqual(source.asked.map(\.size), [CGSize(width: 1, height: 4096)])
    }

    func testAPictureIsCancelledOnceAndNotAgainAfterItArrived() throws {
        let call = try call(from: accountWithPictures()), args: [Value] = [.string("test:qr"), .int(20), .int(10)]
        let cancel = AppLibrary.renderImage(args, call) { _ in }
        cancel()
        cancel()
        XCTAssertEqual(source.cancelled, 1)

        let late = AppLibrary.renderImage(args, call) { _ in }
        source.deliver(try picture(), final: true)
        let released = source.cancelled
        late()
        XCTAssertEqual(source.cancelled, released)
    }

    func testAPictureIsWrittenAsAPNGOfItsSize() throws {
        let file = try XCTUnwrap(AppLibrary.writePNG(picture(width: 3, height: 2)))
        defer { try? FileManager.default.removeItem(at: file) }
        let data = [UInt8](try Data(contentsOf: file))
        XCTAssertEqual(file.pathExtension, "png")
        XCTAssertEqual(Data(data.prefix(8)), png)
        XCTAssertEqual(Array(data[16 ..< 24]), [0, 0, 0, 3, 0, 0, 0, 2])
    }

    func testSharingWaitsForAPictureAndGivesThePickerItsPNGAndLinkWithoutWritingAFile() throws {
        watch("share.modal")
        let context = try accountWithPictures(), before = temporaryPictures(), link = "https://t.me/+sample"
        func share(_ text: String) throws {
            libraries.callAction("app.shareImage", [.string("test:qr"), .int(768), .int(768), .string(text)], try call(from: context))
        }
        try share(String(repeating: "é", count: 2049))
        XCTAssertTrue(source.asked.isEmpty)
        try share(link)
        source.deliver(nil, final: true)
        try share(link)
        source.deliver(nil, final: false)
        XCTAssertTrue(OpenedScreen.opened.isEmpty)
        let picture = try picture()
        source.deliver(picture, final: true)
        waitUntil("The picker opens") { !OpenedScreen.opened.isEmpty }
        let picker = try XCTUnwrap(OpenedScreen.opened.first)
        XCTAssertTrue(picker.account === context)
        let share: ShareImage = try XCTUnwrap(picker.native("image"))
        XCTAssertEqual(share.data, Platform.current.pngData(picture))
        XCTAssertEqual(share.link, link)
        XCTAssertEqual(temporaryPictures().subtracting(before), [])
    }

    func testCopyingAPictureAnswersWhetherItReachedThePasteboard() throws {
        let context = try accountWithPictures(), args: [Value] = [.string("test:qr"), .int(20), .int(10)]
        var answers: [Value?] = []
        func copy() throws -> LoomCallToken {
            let token = LoomCallToken { answers.append(try? $0.get()) }
            XCTAssertNil(libraries.invokeAsync("app.copyImage", args, try call(from: context, token: token)))
            return token
        }
        _ = try copy()
        XCTAssertEqual(answers, [])
        source.deliver(try picture(), final: true)
        XCTAssertEqual(answers, [.bool(true)])
        XCTAssertEqual(pasteboard.pictures.map(\.width), [2])

        _ = try copy()
        source.deliver(nil, final: true)
        XCTAssertEqual(answers, [.bool(true), .bool(false)])
        XCTAssertEqual(pasteboard.pictures.count, 1)

        let released = source.cancelled, token = try copy()
        XCTAssertEqual(source.cancelled, released)
        token.cancel()
        XCTAssertEqual(source.cancelled, released + 1)
    }

    func testSavingAPictureSuggestsItsNameAndLeavesNoTemporaryFile() throws {
        let context = try accountWithPictures(), before = temporaryPictures(), target = try folder().appendingPathComponent("code.png")
        var during: Set<String> = []
        panels.willSave = { [unowned self] in during = temporaryPictures().subtracting(before) }
        func save(_ name: String) throws {
            libraries.callAction("app.saveImage", [.string("test:qr"), .int(20), .int(10), .string(name)], try call(from: context))
        }
        for name in ["", String(repeating: "x", count: 256)] { try save(name) }
        XCTAssertEqual(source.asked.count, 0)

        try save("qr-code.png")
        source.deliver(try picture(), final: true)
        waitUntil("The save panel opens") { panels.saved == ["qr-code.png"] }
        XCTAssertEqual(during.count, 1)
        XCTAssertEqual(temporaryPictures().subtracting(before), [])

        panels.answer = target
        try save("again.png")
        source.deliver(try picture(), final: true)
        waitUntil("The picture is saved") { FileManager.default.fileExists(atPath: target.path) && temporaryPictures().subtracting(before).isEmpty }
        XCTAssertEqual(try Data(contentsOf: target).prefix(8), png)
    }
}
