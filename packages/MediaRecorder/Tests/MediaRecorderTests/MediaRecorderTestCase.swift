import Foundation
import SwiftSignalKit
import XCTest
@testable import MediaRecorder

class MediaRecorderTestCase: XCTestCase {
    private var paths: [String] = []

    override func tearDown() {
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
        paths = []
        super.tearDown()
    }

    func temporaryPath(_ name: String = "voice-message") -> String {
        let path = NSTemporaryDirectory() + "\(name)-\(UUID().uuidString).ogg"
        paths.append(path)
        return path
    }

    func first<T>(_ signal: Signal<T, NoError>) -> T {
        var result: T?
        let done = expectation(description: "signal")
        let disposable = signal.start(next: { result = $0 }, completed: { done.fulfill() })
        wait(for: [done], timeout: 30)
        disposable.dispose()
        return result!
    }

    func started(_ path: String) -> ManagedAudioRecorder {
        let recorder = ManagedAudioRecorder(liveUploading: nil, path: path)
        recorder.perform { $0.start() }
        _ = first(recorder.previewData())
        return recorder
    }
}
