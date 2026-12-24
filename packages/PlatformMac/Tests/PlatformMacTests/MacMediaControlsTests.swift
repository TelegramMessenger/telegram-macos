import AppKit
import MediaPlayer
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacMediaControlsTests: XCTestCase {
    private let controls = MacMediaControls()
    private var center: MPNowPlayingInfoCenter { .default() }
    private var info: [String: Any]? { center.nowPlayingInfo }

    override func tearDown() {
        controls.publish(nil)
        super.tearDown()
    }

    private func item(_ kind: PlatformNowPlaying.Kind, artist: String? = nil, state: PlatformNowPlaying.State = .playing, trackIdentity: UUID? = nil) -> PlatformNowPlaying {
        PlatformNowPlaying(title: "Title", artist: artist, kind: kind, state: state, duration: 60, elapsed: 12, rate: 1.5, trackIdentity: trackIdentity)
    }

    func testVideoIsMarkedAsVideoAndHasNoArtist() {
        controls.publish(item(.video))
        XCTAssertEqual(info?[MPMediaItemPropertyTitle] as? String, "Title")
        XCTAssertEqual(info?[MPMediaItemPropertyPlaybackDuration] as? Double, 60)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 12)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1.5)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyMediaType] as? UInt, MPNowPlayingInfoMediaType.video.rawValue)
        XCTAssertNil(info?[MPMediaItemPropertyArtist])
        XCTAssertEqual(center.playbackState, .playing)
    }

    func testAudioKeepsItsArtistAndArtwork() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 6, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var audio = item(.audio, artist: "Artist", state: .paused)
        audio.artwork = try PlatformImage(XCTUnwrap(context.makeImage()))
        controls.publish(audio)
        XCTAssertEqual(info?[MPMediaItemPropertyArtist] as? String, "Artist")
        XCTAssertNil(info?[MPNowPlayingInfoPropertyMediaType])
        if #available(macOS 10.13.2, *) { XCTAssertEqual((info?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)?.bounds.size, CGSize(width: 6, height: 4)) }
        XCTAssertEqual(center.playbackState, .paused)
    }

    func testNativeArtworkUsesPixelSizeAndOmitsUnavailableImages() throws {
        guard #available(macOS 10.13.2, *) else { return }
        let context = try XCTUnwrap(CGContext(data: nil, width: 12, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bitmap = try XCTUnwrap(context.makeImage())
        var audio = item(.audio)
        audio.artwork = PlatformImage(bitmap, scale: 2)
        controls.publish(audio)

        let artwork = try XCTUnwrap(info?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        let pixelSize = CGSize(width: 12, height: 8)
        XCTAssertEqual(artwork.bounds.size, pixelSize)
        let native = try XCTUnwrap(artwork.image(at: pixelSize))
        XCTAssertEqual(native.size, pixelSize)
        let rendered = try XCTUnwrap(native.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(rendered.width, 12)
        XCTAssertEqual(rendered.height, 8)

        final class UnavailableArtwork: PlatformImageStorage {
            func pixels() -> PlatformPixels? { nil }
        }
        audio.artwork = PlatformImage(width: 12, height: 8, storage: UnavailableArtwork())
        controls.publish(audio)
        XCTAssertNil(info?[MPMediaItemPropertyArtwork])
        audio.artwork = nil
        controls.publish(audio)
        XCTAssertNil(info?[MPMediaItemPropertyArtwork])
    }

    func testIdenticalMetadataCanRepresentDifferentTracks() {
        let first = UUID(), second = UUID()
        controls.publish(item(.audio, trackIdentity: first))
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String, first.uuidString)
        controls.publish(item(.audio, trackIdentity: second))
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String, second.uuidString)
        controls.publish(item(.audio))
        XCTAssertNil(info?[MPNowPlayingInfoPropertyExternalContentIdentifier])
    }

    func testStoppingAndClearing() {
        controls.publish(item(.audio, artist: "Artist", state: .stopped))
        XCTAssertEqual(center.playbackState, .stopped)
        controls.publish(item(.audio, artist: "Artist"))
        controls.publish(nil)
        XCTAssertNil(info)
        XCTAssertEqual(center.playbackState, .stopped)
    }

    func testAvailableCommands() {
        let commands = MPRemoteCommandCenter.shared()
        for available in [[], .nextTrack, .previousTrack, .seek, [.nextTrack, .previousTrack, .seek]] as [PlatformMediaCommands] {
            controls.setAvailable(available)
            XCTAssertTrue(commands.playCommand.isEnabled && commands.pauseCommand.isEnabled && commands.togglePlayPauseCommand.isEnabled)
            XCTAssertEqual(commands.nextTrackCommand.isEnabled, available.contains(.nextTrack))
            XCTAssertEqual(commands.previousTrackCommand.isEnabled, available.contains(.previousTrack))
            XCTAssertEqual(commands.changePlaybackPositionCommand.isEnabled, available.contains(.seek))
        }
    }

    func testTheMacPlatformProvidesTheControls() {
        XCTAssertTrue(MacPlatform().mediaControls is MacMediaControls)
    }
}
