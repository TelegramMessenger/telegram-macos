import ModelPreviewMessages
import PlatformServices
import XCTest
@testable import ModelPreviewCore

final class ModelPreviewLoaderTests: XCTestCase {
    private typealias Outcome = Result<Data, ModelPreviewRemoteError>
    private var file: URL!

    override func setUpWithError() throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("модель \(UUID().uuidString)")
        try Data((0 ..< ModelPreviewPages.size + 7).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: file)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    private func loader(on helpers: HeadlessIsolatedHelpers = HeadlessIsolatedHelpers(), _ answer: ((Data) -> Data?)?) -> ModelPreviewHelperLoader {
        helpers.handleChannels(ModelPreviewRequest.helper.name) {
            IsolatedChannelHost(limits: ModelPreviewRequest.messages, maximumChannels: 1) { channel, _, body in
                guard let request = ModelPreviewRequest.read(body) else { return nil }
                var input = ModelPreviewPages(inputCount: request.count), output = Data(), offset = 0
                return IsolatedChannel.Handlers(onMessage: { [weak channel] message in
                    guard let answer, let reply = message.reply else { return }
                    if message.kind == ModelPreviewRequest.upload {
                        guard input.append(message.body) else { channel?.close(); return }
                        guard let data = input.complete else { return reply(Data()) }
                        guard let model = answer(data) else { channel?.close(); return }
                        output = model
                    }
                    reply(ModelPreviewPages.page(output, at: offset))
                    offset += min(ModelPreviewPages.size, output.count - offset)
                }, onEnd: {})
            }
        }
        let platform = Platform.headless(isolatedHelpers: helpers)
        return ModelPreviewHelperLoader(client: ModelPreviewClient(timeout: 10) { platform.isolatedService(ModelPreviewRequest.helper) })
    }

    private func outcome(_ loader: ModelPreviewHelperLoader, _ path: String? = nil, as format: String = "GLB", deadline: DispatchTime? = nil,
                         cancels: Bool = false, keep: ((@escaping () -> Void) -> Void)? = nil) -> Outcome? {
        let done = expectation(description: "One result")
        var outcome: Outcome?
        let id = loader.importModel(path: path ?? file.path, fileExtension: format, deadline: deadline) { result, release in
            outcome = result
            if let keep { keep(release) } else { release() }
            done.fulfill()
        }
        if cancels { loader.cancel(id) }
        wait(for: [done], timeout: 10)
        return outcome
    }

    func testAModelOfSeveralPagesArrivesUnchanged() throws {
        let content = try Data(contentsOf: file)
        XCTAssertEqual(outcome(loader { Data($0.reversed()) }), .success(Data(content.reversed())))
        XCTAssertEqual(outcome(loader { _ in Data([1]) }), .success(Data([1])))
    }

    func testEveryFailureTellsTheScreenWhetherToTryAgain() throws {
        let working = loader { $0 }
        XCTAssertEqual(outcome(working, as: "txt"), .failure(.unreadable))
        var refusal: Outcome?
        _ = working.importModel(path: file.path, fileExtension: "stl", trust: .plugin, deadline: nil) { result, _ in refusal = result }
        XCTAssertEqual(refusal, .failure(.unreadable))
        XCTAssertEqual(outcome(working, file.path + ".missing"), .failure(.unreadable))
        XCTAssertEqual(outcome(loader { _ in nil }), .failure(.service(.malformedInput)))
        XCTAssertEqual(outcome(loader(nil), deadline: .now() + 0.2), .failure(.timeout))
        XCTAssertEqual(outcome(loader(nil), cancels: true), .failure(.cancelled))
        XCTAssertEqual(outcome(working), .success(try Data(contentsOf: file)))
    }

    func testAModelIsTriedOnceMoreAfterTheHelperWasLost() throws {
        let helpers = HeadlessIsolatedHelpers(), name = ModelPreviewRequest.helper.name, content = try Data(contentsOf: file)
        var crashes = 1
        let failing = loader(on: helpers) { data in
            guard crashes > 0 else { return data }
            crashes -= 1
            helpers.crash(name)
            Thread.sleep(forTimeInterval: 0.2)
            return data
        }
        XCTAssertEqual(outcome(failing), .failure(.connection))
        XCTAssertEqual(outcome(failing), .success(content))
        crashes = 1
        XCTAssertEqual(outcome(failing), .failure(.quarantined))
        XCTAssertEqual(outcome(failing), .success(content))
        XCTAssertEqual(helpers.launchCount(of: name), 3)
    }

    func testALoaderIsBusyUntilItsModelsAreReleased() {
        let working = loader { _ in Data([1]) }
        var held: [() -> Void] = []
        for _ in 0 ..< ModelPreviewAdmission.maximumRequests { XCTAssertEqual(outcome(working, keep: { held.append($0) }), .success(Data([1]))) }
        XCTAssertEqual(outcome(working), .failure(.busy))
        held.removeLast()()
        XCTAssertEqual(outcome(working), .success(Data([1])))
    }

    private final class Previews: PlatformModelPreview {
        func makeModel(_ data: PlatformModelSceneData) -> AnyObject { self }
        func makeInteractiveView() -> PlatformModelPreviewView { fatalError() }
        func renderSnapshot(model: AnyObject, orbit: PlatformModelCameraState, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? { nil }
    }

    func testModelsStayFilesWhereNothingReadsOrDrawsThem() {
        let previous = Platform.current, helpers = HeadlessIsolatedHelpers(), reader = loader(on: helpers) { $0 }
        defer { Platform.install(previous) }
        for (platform, isAvailable) in [(Platform.headless(), false), (Platform.headless(isolatedHelpers: helpers), false), (Platform.headless(modelPreview: Previews()), false),
                                        (Platform.headless(isolatedHelpers: helpers, modelPreview: Previews()), true)] {
            Platform.install(platform)
            XCTAssertEqual(reader.isAvailable, isAvailable)
        }
    }
}
