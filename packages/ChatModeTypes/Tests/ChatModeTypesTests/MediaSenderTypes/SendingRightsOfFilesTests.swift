import ChatModeTypes
import Foundation
import OnDeviceSpeech
import TelegramCore
import TelegramTheme
import XCTest

final class SendingRightsOfFilesTests: XCTestCase {
    override func setUp() {
        setMimeTypesFileURL((0 ..< 6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appendingPathComponent("Resources/data/mime-types.txt"))
        addTeardownBlock { setMimeTypesFileURL(nil) }
    }

    func testAFileCanGoAsWhatItIsOrAsAFile() {
        for (name, rights) in [
            ("a.jpg", [.banSendPhotos, .banSendFiles]), ("a.png", [.banSendPhotos, .banSendFiles]), ("a.gif", [.banSendGifs, .banSendFiles]), ("a.webp", [.banSendStickers, .banSendFiles]),
            ("a.mp4", [.banSendVideos, .banSendGifs, .banSendFiles]), ("a.mov", [.banSendVideos, .banSendGifs, .banSendFiles]), ("a.mp3", [.banSendMusic]), ("a.pdf", [.banSendFiles]), ("a", [.banSendFiles]),
        ] as [(String, [TelegramChatBannedRightsFlags])] {
            XCTAssertEqual(possibleSendingRights(forFile: "/tmp/" + name).map(\.rawValue), rights.map(\.rawValue), name)
            XCTAssertEqual(MediaSenderContainer(path: "/tmp/" + name).sendingRight.rawValue, rights.first?.rawValue, name)
            XCTAssertEqual(MediaSenderContainer(path: "/tmp/" + name, isFile: true).sendingRight.rawValue, rights.last?.rawValue, name)
        }
    }

    func testRecordingsNeedTheirOwnRights() {
        XCTAssertEqual(VoiceSenderContainer(data: RecordedAudioData(duration: 1, waveform: nil, id: nil, path: "/tmp/a.ogg"), id: nil, isOneTime: false).sendingRight.rawValue, TelegramChatBannedRightsFlags.banSendVoice.rawValue)
        XCTAssertEqual(VideoMessageSenderContainer(path: "/tmp/a.mp4", duration: 1, size: CGSize(width: 64, height: 64), id: nil, isOneTime: false).sendingRight.rawValue, TelegramChatBannedRightsFlags.banSendInstantVideos.rawValue)
    }
}
