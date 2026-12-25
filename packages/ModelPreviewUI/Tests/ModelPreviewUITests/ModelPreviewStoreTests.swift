import XCTest
import Foundation
import PlatformServices
@testable import ModelPreviewCore
@testable import ModelPreviewUI

final class ModelPreviewStoreTests: XCTestCase {
    private final class SnapshotToken {}
    private final class Service {
        private let lock = NSLock()
        private var held: (() -> Void)?
        var paused = true
        var error: IsolatedFailureCode?
        private var tickets: [ModelPreviewAdmission.Ticket] = []
        private var imports = 0
        private let helpers = HeadlessIsolatedHelpers()
        private(set) lazy var remote: ModelPreviewRemote = {
            let transport = IsolatedTransport(helper: .modelPreview, backend: helpers)
            return ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: nil), service: { transport })
        }()

        var isBusy: Bool {
            get { !tickets.isEmpty }
            set { tickets = newValue ? (0 ..< ModelPreviewAdmission.maximumRequests).compactMap { _ in remote.admission.take() } : [] }
        }

        init() {
            let payload = ModelPreviewPayload(meshes: [ModelPreviewPayload.Mesh(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)], materials: [], textures: []).encoded()
            helpers.handle(IsolatedHelper.modelPreview.name) { [weak self] _, answer in
                self?.arrive { error in answer(error.map { .failure($0) } ?? .reply(payload)) }
            }
        }

        private func arrive(_ answer: @escaping (IsolatedFailureCode?) -> Void) {
            lock.lock()
            imports += 1
            let result = { [error] in answer(error) }
            if paused { held = result }
            let shouldReply = !paused
            lock.unlock()
            if shouldReply { result() }
        }

        func resume() {
            lock.lock()
            paused = false
            let reply = held
            held = nil
            lock.unlock()
            reply?()
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return imports
        }
    }

    private func pump(_ duration: TimeInterval, until condition: () -> Bool = { false }) {
        let deadline = Date().addingTimeInterval(duration)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
        }
    }

    func testNineConcurrentPreviewConsumersStayLoadingThenReceiveModels() throws {
        guard #available(macOS 15, *) else { return }
        let service = Service()
        let store = ModelPreviewStore(remote: service.remote)
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var states = Array(repeating: "loading", count: 9)
        var calls = Array(repeating: 0, count: 9)
        var tasks: [ModelPreviewTask] = []
        for index in 0 ..< 9 {
            let url = directory.appendingPathComponent("\(index).obj")
            try Data("v \(index) 0 0".utf8).write(to: url)
            let source = ModelPreviewSource(path: url.path, fileName: url.lastPathComponent, mimeType: nil)
            store.storeSnapshot(ModelPreviewSnapshot(image: SnapshotToken(), size: CGSize(width: 32, height: 32)), for: source, size: CGSize(width: 32, height: 32), isDark: false)
            tasks.append(store.renderPreview(source, size: CGSize(width: 32, height: 32), scale: 1, isDark: false) { model, image, _ in
                calls[index] += 1
                states[index] = model == nil ? "failed" : "ready"
                if model != nil { XCTAssertNotNil(image) }
            })
        }
        pump(0.3)
        XCTAssertEqual(service.count, 1)
        XCTAssertEqual(states, Array(repeating: "loading", count: 9))
        service.resume()
        pump(3) { calls.reduce(0, +) == 9 }
        XCTAssertEqual(states, Array(repeating: "ready", count: 9))
        XCTAssertEqual(calls, Array(repeating: 1, count: 9))
        XCTAssertEqual(service.count, 9)
        tasks.forEach { $0.cancel() }
    }

    private func withStore(timeout: TimeInterval = 30, modelCostLimit: Int = 256 << 20, _ run: (ModelPreviewStore, Service, URL) throws -> Void) throws {
        let service = Service()
        let store = ModelPreviewStore(remote: service.remote, retryTimeout: timeout, modelCostLimit: modelCostLimit)
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try run(store, service, directory)
    }

    private func source(_ directory: URL, _ index: Int) throws -> ModelPreviewSource {
        let url = directory.appendingPathComponent("\(index).obj")
        try Data("v \(index) 0 0".utf8).write(to: url)
        return ModelPreviewSource(path: url.path, fileName: url.lastPathComponent, mimeType: nil)
    }

    private func loadingCount(_ store: ModelPreviewStore) -> Int {
        let loading = Mirror(reflecting: store).children.first { $0.label == "loading" }!.value
        return Mirror(reflecting: loading).children.count
    }

    func testRetryQueueIsBoundedAndCancelledConsumersNeverRestart() throws {
        guard #available(macOS 15, *) else { return }
        try withStore { store, service, directory in
            var tasks: [ModelPreviewTask] = []
            var completed = 0
            var rejected = 0
            for index in 0 ..< 80 {
                tasks.append(store.loadModel(try source(directory, index)) { model in
                    if model == nil { rejected += 1 } else { completed += 1 }
                })
            }
            pump(0.25)
            XCTAssertEqual(loadingCount(store), 64)
            XCTAssertEqual(rejected, 16)
            for task in tasks.dropFirst(8) { task.cancel() }
            pump(0.25)
            XCTAssertEqual(loadingCount(store), 8)
            service.resume()
            pump(2) { completed == 8 }
            XCTAssertEqual(service.count, 8)
            XCTAssertEqual(loadingCount(store), 0)
            XCTAssertEqual(rejected, 16)
            store.loadModel(try source(directory, 8)) { model in
                XCTAssertNotNil(model)
                completed += 1
            }
            pump(2) { completed == 9 }
            XCTAssertEqual(completed, 9)
        }
    }

    func testBusyDeadlineCompletesOnceWithoutNegativeCaching() throws {
        guard #available(macOS 15, *) else { return }
        try withStore(timeout: 0.2) { store, service, directory in
            service.isBusy = true
            service.paused = false
            let source = try source(directory, 0)
            var calls = 0
            store.loadModel(source) { model in
                XCTAssertNil(model)
                calls += 1
            }
            pump(1) { calls == 1 }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(loadingCount(store), 0)
            XCTAssertEqual(service.count, 0)
            service.isBusy = false
            store.loadModel(source) { model in
                XCTAssertNotNil(model)
                calls += 1
            }
            pump(1) { calls == 2 }
            XCTAssertEqual(calls, 2)
        }
    }

    func testSharedSourceCoalescesWaitersAndKeepsTheirCancellationIndependent() throws {
        guard #available(macOS 15, *) else { return }
        try withStore { store, service, directory in
            let source = try source(directory, 0)
            var completed = 0
            var rejected = 0
            var tasks: [ModelPreviewTask] = []
            for _ in 0 ..< 80 {
                tasks.append(store.loadModel(source) { model in
                    if model == nil { rejected += 1 } else { completed += 1 }
                })
            }
            XCTAssertEqual(rejected, 16)
            XCTAssertEqual(loadingCount(store), 1)
            tasks.first?.cancel()
            pump(0.1)
            service.resume()
            pump(1) { completed == 63 }
            XCTAssertEqual(completed, 63)
            XCTAssertEqual(service.count, 1)
            XCTAssertEqual(loadingCount(store), 0)
        }
    }

    func testPermanentServiceFailureDoesNotRetryAndRemainsCached() throws {
        guard #available(macOS 15, *) else { return }
        try withStore { store, service, directory in
            service.error = .malformedInput
            service.paused = false
            let source = try source(directory, 0)
            var completed = 0
            store.loadModel(source) { model in XCTAssertNil(model); completed += 1 }
            pump(1) { completed == 1 }
            store.loadModel(source) { model in XCTAssertNil(model); completed += 1 }
            pump(0.2)
            XCTAssertEqual(completed, 2)
            XCTAssertEqual(service.count, 1)
        }
    }

    func testBusyRetryKeepsTheOriginalWholeOperationDeadline() throws {
        guard #available(macOS 15, *) else { return }
        try withStore(timeout: 0.3) { store, service, directory in
            service.isBusy = true
            service.paused = false
            let source = try source(directory, 0)
            var completed = 0
            store.loadModel(source) { model in XCTAssertNil(model); completed += 1 }
            pump(0.05)
            XCTAssertEqual(service.count, 0)
            service.paused = true
            service.isBusy = false
            pump(0.6) { completed == 1 }
            XCTAssertEqual(completed, 1)
            XCTAssertEqual(loadingCount(store), 0)
            service.resume()
            pump(0.1)
            XCTAssertEqual(completed, 1)
            store.loadModel(source) { model in XCTAssertNotNil(model); completed += 1 }
            pump(1) { completed == 2 }
            XCTAssertEqual(completed, 2)
        }
    }

    func testAbandonedOffscreenImportsAreWithdrawnBeforeTheVisibleOne() throws {
        guard #available(macOS 15, *) else { return }
        try withStore { store, service, directory in
            let first = store.loadModel(try source(directory, 0)) { _ in }
            pump(1) { service.count == 1 }
            var offscreen: [ModelPreviewTask] = []
            for index in 1 ... 5 {
                offscreen.append(store.loadModel(try source(directory, index)) { _ in XCTFail("withdrawn preview delivered") })
            }
            pump(0.1)
            offscreen.forEach { $0.cancel() }
            pump(1) { loadingCount(store) == 1 }
            XCTAssertEqual(loadingCount(store), 1)
            var visible: ModelPreviewModel?
            store.loadModel(try source(directory, 6)) { visible = $0 }
            service.resume()
            pump(2) { visible != nil }
            XCTAssertNotNil(visible)
            XCTAssertEqual(service.count, 2)
            XCTAssertEqual(loadingCount(store), 0)
            first.cancel()
        }
    }

    func testCancelThenImmediateReRequestJoinsTheRunningImport() throws {
        guard #available(macOS 15, *) else { return }
        try withStore { store, service, directory in
            let source = try source(directory, 0)
            let first = store.loadModel(source) { _ in XCTFail("cancelled consumer delivered") }
            pump(1) { service.count == 1 }
            first.cancel()
            var model: ModelPreviewModel?
            store.loadModel(source) { model = $0 }
            pump(0.1)
            service.resume()
            pump(2) { model != nil }
            XCTAssertNotNil(model)
            XCTAssertEqual(service.count, 1)
        }
    }

    func testTransientFailureIsRetryableAndPermanentFailureIsFinal() throws {
        guard #available(macOS 15, *) else { return }
        try withStore(timeout: 0.2) { store, service, directory in
            service.isBusy = true
            service.paused = false
            let source = try source(directory, 0)
            let size = CGSize(width: 32, height: 32)
            var result: (hasModel: Bool, isFinal: Bool)?
            store.renderPreview(source, size: size, scale: 1, isDark: false) { model, _, isFinal in result = (model != nil, isFinal) }
            pump(1) { result != nil }
            XCTAssertEqual(result?.hasModel, false)
            XCTAssertEqual(result?.isFinal, false)
            service.error = .malformedInput
            service.isBusy = false
            result = nil
            store.renderPreview(source, size: size, scale: 1, isDark: false) { model, _, isFinal in result = (model != nil, isFinal) }
            pump(1) { result != nil }
            XCTAssertEqual(result?.hasModel, false)
            XCTAssertEqual(result?.isFinal, true)
        }
    }

    func testModelCacheIsBoundedByBytes() throws {
        guard #available(macOS 15, *) else { return }
        try withStore(modelCostLimit: 200) { store, service, directory in
            service.paused = false
            var sources: [ModelPreviewSource] = []
            for index in 0 ..< 4 {
                let source = try source(directory, index)
                sources.append(source)
                var loaded: ModelPreviewModel?
                store.loadModel(source) { loaded = $0 }
                pump(2) { loaded != nil }
                XCTAssertEqual(loaded?.byteCost, 9 * 4 * 2 + 3 * 4)
            }
            let cached = sources.filter { store.cachedModel(for: $0) != nil }.count
            XCTAssertGreaterThanOrEqual(cached, 1)
            XCTAssertLessThanOrEqual(cached, 2)
            XCTAssertNotNil(store.cachedModel(for: sources[3]))
        }
    }

    func testModelCacheEvictsLeastRecentlyUsedModel() throws {
        guard #available(macOS 15, *) else { return }
        try withStore(modelCostLimit: 200) { store, service, directory in
            service.paused = false
            let first = try source(directory, 0)
            let second = try source(directory, 1)
            let third = try source(directory, 2)
            for item in [first, second] {
                var loaded: ModelPreviewModel?
                store.loadModel(item) { loaded = $0 }
                pump(2) { loaded != nil }
                XCTAssertNotNil(loaded)
            }
            XCTAssertNotNil(store.cachedModel(for: first))
            var loadedThird: ModelPreviewModel?
            store.loadModel(third) { loadedThird = $0 }
            pump(2) { loadedThird != nil }
            XCTAssertNotNil(loadedThird)
            XCTAssertNotNil(store.cachedModel(for: first))
            XCTAssertNil(store.cachedModel(for: second))
            XCTAssertNotNil(store.cachedModel(for: third))
        }
    }

}
