import XCTest
import AppKit
@testable import LoomUI
import CoreVideo
import SwiftSignalKit
import TelegramVoip
@testable import CallVideoLayer

final class CallVideoSourceDemandTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private func footprintMB() -> Double {
        var words = [integer_t](repeating: 0, count: MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        var count = mach_msg_type_number_t(words.count)
        let result = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count)
        guard result == KERN_SUCCESS, let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \task_vm_info_data_t.phys_footprint) else {
            return 0
        }
        let index = offset / MemoryLayout<integer_t>.size
        guard index + 1 < Int(count) else {
            return 0
        }
        let footprint = UInt64(UInt32(bitPattern: words[index])) | UInt64(UInt32(bitPattern: words[index + 1])) << 32
        return Double(footprint) / 1048576.0
    }

    private func i420Frame(width: Int, height: Int, value: UInt8) -> OngoingGroupCallContext.VideoFrameData {
        let chromaWidth = (width + 1) / 2
        let chromaHeight = (height + 1) / 2
        let y = Data(repeating: value, count: width * height)
        let u = Data(repeating: 128, count: chromaWidth * chromaHeight)
        let v = Data(repeating: 128, count: chromaWidth * chromaHeight)
        return OngoingGroupCallContext.VideoFrameData(i420Width: width, height: height, y: y, strideY: width, u: u, strideU: chromaWidth, v: v, strideV: chromaWidth, rotation: 0)
    }

    private func nv12Frame(width: Int, height: Int) -> OngoingGroupCallContext.VideoFrameData {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as NSDictionary]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes as CFDictionary, &pixelBuffer)
        return OngoingGroupCallContext.VideoFrameData(pixelBuffer: pixelBuffer!, rotation: 0)
    }

    private func spin(_ seconds: Double) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private struct Result {
        var updates: Int
        var footprintDelta: Double
    }

    private func run(frames: [OngoingGroupCallContext.VideoFrameData], views viewCount: Int, inWindow: Bool, paused: Bool, count: Int, alwaysListening: Bool = false) -> Result {
        let pipe = ValuePipe<OngoingGroupCallContext.VideoFrameData>()
        let source = MetalVideoMakeSource(videoStreamSignal: pipe.signal())
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 1200, 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var views: [MetalCallVideo] = []
        for i in 0 ..< viewCount {
            let view = MetalVideoMakeVideo(videoSource: source)
            let host = MetalVideoMakeView(view)
            host.frame = i == 0 ? NSMakeRect(0, 0, 1200, 800) : NSMakeRect(0, 0, 240, 135)
            XCTAssertEqual(view.layer.bounds.size, host.frame.size)
            view.isPaused = paused
            if inWindow {
                window.contentView?.addSubview(host)
            }
            views.append(view)
        }
        let listener = alwaysListening ? source.addOnUpdated {} : nil
        spin(0.05)
        let before = footprintMB()
        for i in 0 ..< count {
            pipe.putNext(frames[i % frames.count])
            spin(0.04)
        }
        spin(0.3)
        let delta = footprintMB() - before
        listener?.dispose()
        let updates = source.currentOutput != nil ? 1 : 0
        window.contentView?.subviews.forEach { $0.removeFromSuperview() }
        window.close()
        return Result(updates: updates, footprintDelta: delta)
    }

    func testHiddenViewsStopConversion() {
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = false }
        let frames = [i420Frame(width: 3024, height: 1964, value: 60), i420Frame(width: 3024, height: 1964, value: 120)]
        let hidden = run(frames: frames, views: 2, inWindow: false, paused: false, count: 25)
        let covered = run(frames: frames, views: 1, inWindow: true, paused: true, count: 25)
        let visible = run(frames: frames, views: 2, inWindow: true, paused: false, count: 25)
        let native = run(frames: [nv12Frame(width: 1660, height: 1076), nv12Frame(width: 1660, height: 1076)], views: 2, inWindow: true, paused: false, count: 25)
        let hiddenOld = run(frames: frames, views: 2, inWindow: false, paused: false, count: 25, alwaysListening: true)
        let coveredOld = run(frames: frames, views: 1, inWindow: true, paused: true, count: 25, alwaysListening: true)
        print("CallVideoSourceDemand hidden=\(hidden) covered=\(covered) visible=\(visible) native=\(native) hiddenOld=\(hiddenOld) coveredOld=\(coveredOld)")
        XCTAssertEqual(hidden.updates, 0)
        XCTAssertEqual(covered.updates, 0)
        XCTAssertEqual(visible.updates, 1)
    }
}
