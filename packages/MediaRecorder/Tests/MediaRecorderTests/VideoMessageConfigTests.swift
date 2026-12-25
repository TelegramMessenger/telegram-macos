import Foundation
import TelegramCore
import XCTest
@testable import MediaRecorder

final class VideoMessageConfigTests: XCTestCase {
    private func config(_ encoding: String?) throws -> VideoMessageConfig {
        var body = Data(#"{}"#.utf8)
        if let encoding {
            let settings = try XCTUnwrap(JSON(string: #"{"round_video_encoding":\#(encoding)}"#))
            body = Data(#"{"data":"#.utf8) + (try JSONEncoder().encode(settings)) + Data("}".utf8)
        }
        return .with(appConfiguration: try JSONDecoder().decode(AppConfiguration.self, from: body))
    }

    private func numbers(_ config: VideoMessageConfig) -> [Int] {
        [config.videoBitrate, config.audioBitrate, config.diameter, config.fileSizeLimit]
    }

    func testWithoutASettingTheDefaultsApply() throws {
        XCTAssertEqual(numbers(.defaultValue), [1000, 64, 384, 12 * 1024 * 1024])
        XCTAssertEqual(VideoMessageConfig.with(appConfiguration: .defaultValue), .defaultValue)
        XCTAssertEqual(try config(nil), .defaultValue)
    }

    func testTheServerSettingsReplaceEveryDefault() throws {
        let read = try config(#"{"video_bitrate":2000,"audio_bitrate":128,"max_size":5000000,"diameter":240}"#)
        XCTAssertEqual(numbers(read), [2000, 128, 240, 5_000_000])
    }

    func testASettingThatIsMissingKeepsItsDefault() throws {
        XCTAssertEqual(numbers(try config(#"{"max_size":1000}"#)), [1000, 64, 384, 1000])
        XCTAssertEqual(numbers(try config(#"{"diameter":200}"#)), [1000, 64, 200, 12 * 1024 * 1024])
    }

    func testASettingOfTheWrongTypeIsIgnored() throws {
        XCTAssertEqual(try config(#"{"video_bitrate":"fast","audio_bitrate":null,"max_size":[1],"diameter":{}}"#), .defaultValue)
        XCTAssertEqual(try config(#""none""#), .defaultValue)
    }
}
