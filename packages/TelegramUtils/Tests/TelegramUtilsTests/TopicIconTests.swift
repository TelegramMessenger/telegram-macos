import Colors
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
@testable import TelegramUtils
import XCTest

final class TopicIconTests: XCTestCase {
    func testALetterIconKeepsTheFirstLetterAndTheColorOfTheTopic() throws {
        let file = TopicIcon.file(title: "Releases", iconColor: 0xFFD67E)
        let resource = try XCTUnwrap(file.resource as? ForumTopicIconResource)
        XCTAssertEqual(file.mimeType, "bundle/topic")
        XCTAssertEqual(String(resource.title), "R")
        XCTAssertEqual(resource.iconColor, 0xFFD67E)
        XCTAssertEqual(file.fileId, TopicIcon.file(title: "Rest", iconColor: 0xFFD67E).fileId)
        XCTAssertNotEqual(file.fileId, TopicIcon.file(title: "Rest", iconColor: 0xCB86DB).fileId)
    }

    func testAnUnknownColorHasTheColorsOfTheFirstTopic() throws {
        let unknown = try XCTUnwrap(TopicIcon.letterFile(title: "A", iconColor: 0x123456).file.resource as? ForumTopicIconResource)
        let first = try XCTUnwrap(TopicIcon.letterFile(title: "A", iconColor: 0x6FB9F0).file.resource as? ForumTopicIconResource)
        XCTAssertEqual(unknown.bgColors, first.bgColors)
        XCTAssertEqual(unknown.strokeColors, first.strokeColors)
    }

    func testTheGeneralTopicHasItsOwnPicture() throws {
        let file = TopicIcon.generalFile(color: PlatformColor(0xFF0000))
        XCTAssertEqual(file.mimeType, "bundle/jpeg")
        XCTAssertEqual((file.resource as? LocalBundleResource)?.name, "Icon_Topic_General")
        XCTAssertEqual((file.resource as? LocalBundleResource)?.color, PlatformColor(0xFF0000))
    }

    func testTheDrawnPicturesAreReadyWithoutAFile() throws {
        let general = try XCTUnwrap(TopicIcon.generalFile(color: PlatformColor(0xFF0000)).resource as? LocalBundleResource)
        for signal in [makeTopicIcon("R", 0xFFD67E), makeGeneralTopicIcon(general, scale: 2)] {
            var isReady: Bool?
            let drawn = expectation(description: "drawn")
            let disposable = signal.start(next: { value in
                isReady = value.data.fullSizeComplete
                drawn.fulfill()
            })
            wait(for: [drawn], timeout: 30)
            disposable.dispose()
            XCTAssertEqual(isReady, true)
        }
    }
}
