import XCTest
@testable import GalleryRules

final class GalleryMediaTests: XCTestCase {
    private typealias Source = GallerySource<String>

    private func pick(_ items: [Source], downloaded: Set<String> = []) -> (media: String?, checked: [String]) {
        var checked: [String] = []
        let media = galleryMedia(in: items, source: { $0 }, isDownloaded: { file in
            checked.append(file)
            return downloaded.contains(file)
        })
        return (media, checked)
    }

    func testAPhotoIsShown() {
        XCTAssertEqual(pick([.photo("photo"), .photo("next")]).media, "photo")
    }

    func testAVideoAnAnimationAndAnImageFileAreShownWithoutLookingAtTheDisk() {
        for facts in [GalleryFileFacts(isVideo: true, isVideoFile: true), GalleryFileFacts(isAnimated: true, isVideoFile: true), GalleryFileFacts(isGraphicFile: true)] {
            let result = pick([.file("file", facts, isAllowed: true), .photo("next")])
            XCTAssertEqual(result.media, "file", "\(facts)")
            XCTAssertEqual(result.checked, [], "\(facts)")
        }
    }

    func testAnyOtherDocumentIsSkipped() {
        let result = pick([.file("document", GalleryFileFacts(), isAllowed: true), .photo("next")], downloaded: ["document"])
        XCTAssertEqual(result.media, "next")
        XCTAssertEqual(result.checked, [])
    }

    func testAVideoSentAsADocumentIsShownOnlyOnceDownloaded() {
        let items: [Source] = [.file("clip", GalleryFileFacts(isVideoFile: true), isAllowed: true), .photo("next")]
        let missing = pick(items)
        XCTAssertEqual(missing.media, "next")
        XCTAssertEqual(missing.checked, ["clip"])
        XCTAssertEqual(pick(items, downloaded: ["clip"]).media, "clip")
    }

    func testAFileThatLockdownForbidsIsSkippedWithoutLookingAtTheDisk() {
        for facts in [GalleryFileFacts(isGraphicFile: true), GalleryFileFacts(isVideoFile: true)] {
            let result = pick([.file("risky", facts, isAllowed: false), .photo("next")], downloaded: ["risky"])
            XCTAssertEqual(result.media, "next", "\(facts)")
            XCTAssertEqual(result.checked, [], "\(facts)")
        }
    }

    func testAServiceMessageShowsItsNewPhotoOrNothing() {
        XCTAssertEqual(pick([.service(photo: "avatar"), .photo("next")]).media, "avatar")
        XCTAssertNil(pick([.service(photo: nil), .photo("next")]).media)
    }

    func testPaidMediaIsShownOnlyWhenUnlocked() {
        XCTAssertEqual(pick([.paid("unlocked"), .photo("next")]).media, "unlocked")
        XCTAssertNil(pick([.paid(nil), .photo("next")]).media)
    }

    func testAWebpageShowsItsFileThenItsImage() {
        XCTAssertEqual(pick([.webpage(isPlayable: false, file: "file", isFileAllowed: true, image: "image"), .photo("next")]).media, "file")
        XCTAssertEqual(pick([.webpage(isPlayable: false, file: nil, isFileAllowed: true, image: "image"), .photo("next")]).media, "image")
        XCTAssertNil(pick([.webpage(isPlayable: false, file: nil, isFileAllowed: true, image: nil), .photo("next")]).media)
    }

    func testAWebpageWithAForbiddenFileShowsOnlyItsImage() {
        XCTAssertEqual(pick([.webpage(isPlayable: false, file: "risky", isFileAllowed: false, image: "image"), .photo("next")]).media, "image")
        XCTAssertNil(pick([.webpage(isPlayable: false, file: "risky", isFileAllowed: false, image: nil), .photo("next")]).media)
    }

    func testAPlayableWebpageAndAMessageWithoutMediaShowNothing() {
        XCTAssertNil(pick([.webpage(isPlayable: true, file: "file", isFileAllowed: true, image: "image"), .photo("next")]).media)
        XCTAssertNil(pick([]).media)
        XCTAssertNil(pick([.other, .other]).media)
        XCTAssertEqual(pick([.other, .photo("next")]).media, "next")
    }

    func testEveryKindOfPictureOrVideoFileOfAnArticleIsEligible() {
        for facts in [GalleryFileFacts(isVideo: true), GalleryFileFacts(isAnimated: true), GalleryFileFacts(isGraphicFile: true), GalleryFileFacts(isVideoFile: true)] {
            XCTAssertTrue(facts.isEligible, "\(facts)")
        }
        XCTAssertFalse(GalleryFileFacts().isEligible)
    }
}
