@testable import LockdownMode
import SwiftSignalKit
import TelegramCore
@testable import TelegramMedia
import XCTest

private let testTempBoxOnce: Void = {
    EngineTempBox.initializeShared(basePath: NSTemporaryDirectory() + "TelegramMediaTests-" + UUID().uuidString, processType: "tests", launchSpecificId: Int64.random(in: 0 ... Int64.max))
}()
func ensureTestTempBox() { _ = testTempBoxOnce }

func waitUntil(timeout: Double = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return condition()
}

func read<T>(_ signal: Signal<T, NoError>) throws -> T {
    var value: T?
    let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0 })
    defer { request.dispose() }
    XCTAssertTrue(waitUntil { value != nil })
    return try XCTUnwrap(value)
}

extension XCTestCase {
    func values<T>(_ signal: Signal<T, NoError>, timeout: TimeInterval = 20) -> [T] {
        let done = expectation(description: "signal")
        var values: [T] = []
        let request = signal.start(next: { values.append($0) }, completed: { done.fulfill() })
        defer { request.dispose() }
        wait(for: [done], timeout: timeout)
        return values
    }
}

func makeTestFile(id: Int64 = 1, namespace: Int32 = 0, mimeType: String = "application/octet-stream", size: Int64? = 1024, preview: [TelegramMediaImageRepresentation] = [], attributes: [TelegramMediaFileAttribute] = [], alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
    TelegramMediaFile(fileId: EngineMedia.Id(namespace: namespace, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: preview, videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: alternatives)
}

let testMimeTypes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/data/mime-types.txt").standardizedFileURL

func withLockdownRule<T>(_ rule: LockdownMode.Rule?, body: () throws -> T) throws -> T {
    let suite = "TelegramMediaTests-\(UUID().uuidString)", previous = LockdownMode.defaults
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    LockdownMode.defaults = defaults
    defer {
        LockdownMode.defaults = previous
        defaults.removePersistentDomain(forName: suite)
    }
    LockdownMode.isEnabled = rule != nil
    if let rule { LockdownMode.setRule(rule, for: .riskyFiles) }
    return try body()
}

func createDirectoryLink(atPath link: String, to destination: String) throws {
    let manager = FileManager.default
    do {
        try manager.createSymbolicLink(atPath: link, withDestinationPath: destination)
    } catch {
        #if os(Windows)
        let targetExisted = manager.fileExists(atPath: destination)
        var createdRoot: URL?
        if !targetExisted {
            var current = URL(fileURLWithPath: destination)
            while !manager.fileExists(atPath: current.path) {
                let parent = current.deletingLastPathComponent()
                if parent.path == current.path { break }
                createdRoot = current
                current = parent
            }
            try manager.createDirectory(atPath: destination, withIntermediateDirectories: true)
        }
        defer {
            if let createdRoot { try? manager.removeItem(at: createdRoot) }
        }
        let systemRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: systemRoot + "\\System32\\cmd.exe")
        process.arguments = [
            "/c", "mklink", "/J",
            link.replacingOccurrences(of: "/", with: "\\"),
            destination.replacingOccurrences(of: "/", with: "\\")
        ]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw error }
        #else
        throw error
        #endif
    }
}

final class StubPlayerSource: ChunkMediaPlayerSourceImpl {
    let parts = ValuePipe<ChunkMediaPlayerPartsState>()
    private let state: ChunkMediaPlayerPartsState?
    var partsState: Signal<ChunkMediaPlayerPartsState, NoError> { state.map { .single($0) } ?? parts.signal() }
    var seeks: [(id: Int, position: Double)] = [], playingPositions: [Double] = []
    var updateCount = 0, isPlaying = false
    var lastSeekTimestamp: Double?, lastPosition: Double?
    init(usePipe: Bool) { state = usePipe ? nil : .init(duration: 30, content: .parts([])) }
    init(_ state: ChunkMediaPlayerPartsState = .init(duration: 30, content: .parts([]))) { self.state = state }
    func seek(id: Int, position: Double) { seeks.append((id, position)) }
    func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool) {
        updateCount += 1; self.isPlaying = isPlaying
        if isPlaying { playingPositions.append(position) }
        lastSeekTimestamp = seekTimestamp; lastPosition = position
    }
}
