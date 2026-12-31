import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class ClipInput: MediaDecodeInputSource {
    private let data: Data
    private let read: (Data) -> Data?

    init(_ data: Data, read: @escaping (Data) -> Data? = { $0 }) { (self.data, self.read) = (data, read) }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        let start = min(Int(offset), data.count)
        if let bytes = read(data.subdata(in: start ..< min(start + Int(count), data.count))) { reply(bytes) }
    }
}

class MediaDecodeHelperTestCase: XCTestCase {
    final class Screen: PlatformVideoSurface {
        private let shown: (PlatformVideoFrame) -> Void
        init(_ shown: @escaping (PlatformVideoFrame) -> Void) { self.shown = shown }
        func show(_ frame: PlatformVideoFrame) { shown(frame) }
        func clear() {}
    }

    #if os(Windows)
    static let programs = try! IsolatedHelperFolder.make(Dictionary(uniqueKeysWithValues: [IsolatedHelper.mediaDecode, .mediaDecodeStandby].map { ($0.name, $0.name) }))
    #else
    static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif

    static func film(_ name: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("media/" + name)) }

    func file(_ data: Data, _ type: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type)
        try data.write(to: url)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func output(_ type: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    static func service(_ helper: IsolatedHelper = .mediaDecode) -> IsolatedService {
        Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs)).isolatedService(helper)
    }

    static func helpers(answering answers: [MediaDecodeReply]) -> HeadlessIsolatedHelpers {
        let helpers = HeadlessIsolatedHelpers()
        var answers = answers
        helpers.handle(IsolatedHelper.mediaDecode.name) { request, answer in
            let isAsked = MediaDecodeCommand.Kind(request.operation).map([.open, .encode, .write, .finish].contains) ?? false
            answer(isAsked && !answers.isEmpty ? .message(IsolatedInlineBulk.message(head: answers.removeFirst().data, bulk: Data())) : .failure(.cancelled))
        }
        return helpers
    }

    func client() -> MediaDecodeClient {
        let service = Self.service(), standby = Self.service(.mediaDecodeStandby)
        return MediaDecodeClient(standby: { standby }) { service }
    }

    func value<Value>(_ start: (@escaping (Value) -> Void) -> Void) throws -> Value {
        let answered = DispatchSemaphore(value: 0)
        var result: Value?
        start { value in
            result = value
            answered.signal()
        }
        guard answered.wait(timeout: .now() + 20) == .success else { throw MediaDecodeError.unavailable }
        return try XCTUnwrap(result)
    }

    func open(_ data: Data, audio: Bool = false, ignoreEditList: Bool = false, in client: MediaDecodeClient, read: @escaping (Data) -> Data? = { $0 }) throws -> MediaDecodeStream {
        try value { client.open(input: ClipInput(data, read: read), size: Int64(data.count), identity: UUID().uuidString, audio: audio, ignoreEditList: ignoreEditList, completion: $0) }.get()
    }

    func picture(_ stream: MediaDecodeStream) throws -> MediaDecodeVideoFrame? {
        guard case let .video(frame)? = try value({ stream.read(completion: $0) }).get() else { return nil }
        return frame
    }

    func firstFrame(_ data: Data, _ width: Int, _ height: Int, in client: MediaDecodeClient, read: @escaping (Data) -> Data? = { $0 }) throws -> MediaDecodeFirstFrame {
        let size = CGSize(width: width, height: height)
        return try value { client.firstFrame(input: ClipInput(data, read: read), size: Int64(data.count), identity: UUID().uuidString, maximumSize: size, completion: $0) }.get()
    }
}
