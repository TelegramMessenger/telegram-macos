import Foundation
import XCTest
@testable import PreviewSenderRules

final class PreviewSenderAttachmentsTests: XCTestCase {
    private let files = ["a", "b", "c", "d"].map { URL(fileURLWithPath: "/tmp/\($0).jpg") }

    private func list(_ count: Int) -> PreviewSenderAttachments { PreviewSenderAttachments(Array(files.prefix(count)), state: .init(mode: .media)) }

    func testTheSameFileIsAttachedOnce() {
        var list = PreviewSenderAttachments([files[1], files[0], files[1]], state: .init(mode: .media))
        XCTAssertEqual(list.urls, [files[1], files[0]])
        XCTAssertFalse(list.add([files[0], files[1]]))
        XCTAssertFalse(list.add([]))
        XCTAssertTrue(list.add([files[0], files[2], files[2]]))
        XCTAssertEqual(list.urls, [files[1], files[0], files[2]])
        XCTAssertTrue(list.set([files[2], files[2]]))
        XCTAssertEqual(list.urls, [files[2]])
    }

    func testMovingKeepsTheOthersInOrder() {
        func moved(_ from: Int, _ to: Int) -> [URL]? { list(4).moved(from: from, to: to) }
        XCTAssertEqual(moved(0, 3), [files[1], files[2], files[3], files[0]])
        XCTAssertEqual(moved(3, 0), [files[3], files[0], files[1], files[2]])
        XCTAssertEqual(moved(1, 2), [files[0], files[2], files[1], files[3]])
        for (from, to) in [(1, 1), (4, 0), (0, 4), (-1, 0), (0, -1)] { XCTAssertNil(moved(from, to), "\(from) \(to)") }
    }

    func testAReplacedFileKeepsItsPlaceAndSpoiler() {
        var list = list(3)
        list.state.setSpoiler(true, for: files[1])
        XCTAssertTrue(list.replace(files[1], with: files[3], keepsPreview: true))
        XCTAssertEqual(list.urls, [files[0], files[3], files[2]])
        XCTAssertEqual(list.urls.map(list.state.isSpoiler), [false, true, false])
        XCTAssertFalse(list.replace(files[1], with: files[0], keepsPreview: true))
        XCTAssertEqual(list.urls, [files[0], files[3], files[2]])
    }

    func testAFileThatIsAlreadyInTheListKeepsItsOwnSpoilerAndCover() {
        for (old, new, left) in [(2, 0, [0, 1]), (0, 2, [2, 1])] {
            for (keeps, hidden) in [(true, true), (true, false), (false, true), (false, false)] {
                var list = list(3)
                list.state.setSpoiler(!hidden, for: files[old])
                list.state.setSpoiler(hidden, for: files[new])
                XCTAssertTrue(list.setPreview("old", for: files[old].path))
                XCTAssertTrue(list.setPreview("new", for: files[new].path))
                XCTAssertTrue(list.replace(files[old], with: files[new], keepsPreview: keeps))
                XCTAssertEqual(list.urls, left.map { files[$0] })
                XCTAssertEqual(list.urls.map(list.state.isSpoiler), left.map { $0 == new && hidden })
                XCTAssertEqual(list.previews, [files[new].path: "new"])
            }
        }
    }

    func testACoverFollowsAnEditedVideoButNotAnotherFile() {
        var list = list(2)
        XCTAssertTrue(list.setPreview("cover", for: files[0].path))
        XCTAssertFalse(list.setPreview("cover", for: files[0].path))
        for keeps in [true, false] { XCTAssertFalse(list.replace(files[0], with: files[0], keepsPreview: keeps)) }
        XCTAssertEqual(list.previews, [files[0].path: "cover"])
        XCTAssertTrue(list.replace(files[0], with: files[2], keepsPreview: true))
        XCTAssertEqual(list.previews, [files[2].path: "cover"])
        XCTAssertTrue(list.replace(files[2], with: files[3], keepsPreview: false))
        XCTAssertEqual(list.previews, [:])
        XCTAssertTrue(list.setPreview("cover", for: files[1].path))
        XCTAssertTrue(list.remove(files[1]))
        XCTAssertFalse(list.remove(files[1]))
        XCTAssertEqual(list.previews, [:])
        XCTAssertFalse(list.setPreview(nil, for: files[0].path))
    }

    func testAnotherLinkToTheSameFileKeepsTheCoverOnlyWhenAsked() throws {
        let link = try XCTUnwrap(URL(string: files[0].absoluteString + "?copy"))
        XCTAssertEqual(link.path, files[0].path)
        for keeps in [true, false] {
            var list = list(1)
            XCTAssertTrue(list.setPreview("cover", for: link.path))
            XCTAssertTrue(list.replace(files[0], with: link, keepsPreview: keeps))
            XCTAssertEqual(list.previews, keeps ? [link.path: "cover"] : [:])
        }
    }

    func testAFileThatLeavesTheListLosesItsSpoilerAndCover() {
        let leave: [(inout PreviewSenderAttachments) -> Bool] = [{ [files] in $0.remove(files[1]) }, { [files] in $0.set([files[0]]) }]
        for leave in leave {
            var list = list(2)
            for file in files.prefix(2) {
                list.state.setSpoiler(true, for: file)
                XCTAssertTrue(list.setPreview("cover", for: file.path))
            }
            XCTAssertTrue(leave(&list))
            XCTAssertEqual(list.previews, [files[0].path: "cover"])
            XCTAssertTrue(list.add([files[1]]))
            XCTAssertEqual(list.urls.map(list.state.isSpoiler), [true, false])
            XCTAssertEqual(list.previews, [files[0].path: "cover"])
        }
    }

    func testOnlyTheLastRequestIsCurrent() throws {
        var list = list(2)
        let first = try XCTUnwrap(list.request())
        XCTAssertNil(list.request())
        XCTAssertTrue(list.isCurrent(first))
        XCTAssertTrue(list.set([files[1], files[0]]))
        XCTAssertFalse(list.isCurrent(first))
        let second = try XCTUnwrap(list.request())
        XCTAssertTrue(list.set([files[0], files[1]]))
        XCTAssertFalse(list.isCurrent(first))
        let third = try XCTUnwrap(list.request())
        XCTAssertEqual(third.urls, first.urls)
        XCTAssertNotEqual(third, first)
        XCTAssertEqual([first, second, third].map(list.isCurrent), [false, false, true])
        list.state.mode = .file
        XCTAssertTrue(list.isCurrent(third))
        XCTAssertNotNil(list.request())
        XCTAssertFalse(list.isCurrent(third))
        XCTAssertTrue(list.setPreview("cover", for: files[0].path))
        XCTAssertEqual(list.request()?.previews, [files[0].path: "cover"])
    }

    func testOnlyPlainPicturesGetAPlaceholder() {
        for (name, mime, expected) in [("JPG", "image/jpeg", true), ("heic", "image/heic", true), ("png", "image/png", true), ("tiff", "image/tiff", true), ("jpg", "image/webp", false), ("png", "image/gif", false), ("jpg", "video/mp4", false), ("webp", "image/webp", false), ("", "image/png", false)] {
            XCTAssertEqual(PreviewSenderPlaceholder.isPicture(extension: name, mime: mime), expected, "\(name) \(mime)")
        }
        var asked = false
        func mime() -> String { asked = true; return "image/png" }
        XCTAssertFalse(PreviewSenderPlaceholder.isPicture(extension: "mp4", mime: mime()))
        XCTAssertFalse(asked)
    }

    func testAPlaceholderHasTheSizeOfThePicture() {
        func size(_ width: Int, _ height: Int) -> CGSize? { PreviewSenderPlaceholder.size(CGSize(width: width, height: height), limit: 1280) }
        XCTAssertEqual(size(1280, 720), CGSize(width: 1280, height: 720))
        XCTAssertEqual(size(4032, 3024), CGSize(width: 1280, height: 960))
        XCTAssertEqual(size(3024, 4032), CGSize(width: 960, height: 1280))
        XCTAssertEqual(size(1281, 1000), CGSize(width: 1280, height: 999))
        XCTAssertEqual(size(3000, 1999), CGSize(width: 1280, height: 853))
        XCTAssertEqual(size(1999, 3000), CGSize(width: 853, height: 1280))
        XCTAssertEqual(size(42, 42), CGSize(width: 42, height: 42))
        XCTAssertEqual(size(399, 42), CGSize(width: 399, height: 42))
        XCTAssertEqual(size(1, 5000), CGSize(width: 1, height: 1280))
        for (width, height) in [(400, 42), (42, 41), (0, 100), (100, 0), (100, 41), (5000, 1)] { XCTAssertNil(size(width, height), "\(width) \(height)") }
    }

    func testAPlaceholderIsShownOnlyForANewFile() {
        var asked: [Int] = []
        let plan = PreviewSenderPlaceholder.plan([5, 3, 5, 8, 2, 8], shown: [3], id: { $0 }) { item -> String? in
            asked.append(item)
            return item == 8 ? nil : "\(item)"
        }
        XCTAssertEqual(plan.waiting.map(\.0), [5, 2])
        XCTAssertEqual(plan.waiting.map(\.1), ["5", "2"])
        XCTAssertEqual(plan.now, [3, 8])
        XCTAssertEqual(asked, [5, 8, 2])
    }

    func testTheWindowOpensWithThePictureAndKeepsItWhenTheFinishedPhotoArrives() {
        final class Picture {}
        var originals = PreviewSenderOriginals<Int, Picture>()
        let file = Picture(), photo = Picture(), document = Picture()
        originals.add(file, id: 1)
        XCTAssertTrue(originals.shown(file, id: 1) === file)
        XCTAssertTrue(originals.shown(photo, id: 1) === file)
        XCTAssertTrue(originals.shown(document, id: 2) === document)
        XCTAssertTrue(originals.shown(document, id: nil) === document)
        XCTAssertEqual([originals.isWaiting(file, id: 1), originals.isWaiting(photo, id: 1), originals.isWaiting(document, id: 2), originals.isWaiting(file, id: nil)], [true, false, false, false])
    }

    func testASendBeforeThePhotoIsReadyWaitsForEveryPhotoAndSendsNoOriginal() {
        final class Picture {}
        var originals = PreviewSenderOriginals<Int, Picture>(), wait = PreviewSenderRenderWait()
        let files = [Picture(), Picture()], photos = [Picture(), Picture()]
        for (id, file) in files.enumerated() { originals.add(file, id: id) }
        var medias = files, sent: [ObjectIdentifier] = []
        wait.hold { sent = medias.map(ObjectIdentifier.init) }
        func flush() { wait.takeSend { !medias.enumerated().contains { originals.isWaiting($1, id: $0) } }?() }
        flush()
        medias[1] = photos[1]
        flush()
        XCTAssertTrue(sent.isEmpty && wait.holdsSend)
        medias[0] = photos[0]
        flush()
        XCTAssertEqual(sent, photos.map(ObjectIdentifier.init))
        XCTAssertFalse(wait.holdsSend)
    }
}
