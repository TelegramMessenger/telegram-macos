import AVFoundation
import ObjectiveC
import XCTest
@testable import PlatformMac

private final class VideoCamera: AVCaptureDevice {
    static let shared = class_createInstance(VideoCamera.self, 0) as! VideoCamera
    override func hasMediaType(_ mediaType: AVMediaType) -> Bool { mediaType == .video }
    override func value(forKey key: String) -> Any? { nil }
}

private final class MuxedCamera: AVCaptureDevice {
    static let shared = class_createInstance(MuxedCamera.self, 0) as! MuxedCamera
    override func hasMediaType(_ mediaType: AVMediaType) -> Bool { mediaType == .muxed }
}

final class MacCameraTests: XCTestCase {
    func testOnlyVideoCamerasAreMirrored() {
        XCTAssertTrue(MacCamera.mirrorsPreview(VideoCamera.shared))
        XCTAssertFalse(MacCamera.mirrorsPreview(MuxedCamera.shared))
    }

    func testAnUnknownCameraIsNotMirrored() {
        XCTAssertFalse(MacApplication().mirrorsCameraPreview(deviceID: "missing-camera"))
    }
}
