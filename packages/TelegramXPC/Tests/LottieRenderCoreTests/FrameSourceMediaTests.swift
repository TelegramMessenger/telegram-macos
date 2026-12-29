import Foundation
import LottieRenderCore
import LottieRenderHelper
import LottieRenderXPC
import PlatformServices
import XCTest

final class FrameSourceMediaTests: XCTestCase {
    private static let webmBytes = Data([0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x02, 0x03, 0x04])
    private static let webpBytes = Data([0x52, 0x49, 0x46, 0x46, 0x20, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50])
    private static let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00])

    private final class MockSession: FrameSourceMediaSession {
        let kind: FrameSourceKind, info: FrameSourceInfo, totalFrames: Int, fill: UInt8, lock = NSLock()
        var renderCalls = 0, failRenders: Int, closed = false
        init(kind: FrameSourceKind, totalFrames: Int = 6, fill: UInt8 = 0x5A, rate: Int32 = 30, failRenders: Int = 0) {
            self.kind = kind
            self.info = FrameSourceInfo(width: 512, height: 512, frames: kind == .stillImage ? 1 : nil, rate: kind == .stillImage ? 1 : rate, tintable: false)
            (self.totalFrames, self.fill, self.failRenders) = (totalFrames, fill, failRenders)
        }
        func render(first: Int, count: Int, step: Int, width: Int32, height: Int32, bytesPerRow: Int32,
                    completion: @escaping (Result<FrameSourceMediaBatch, FrameSourceBackendError>) -> Void) -> (() -> Void)? {
            if lock.withLock({
                renderCalls += 1
                return renderCalls <= failRenders
            }) {
                completion(.failure(FrameSourceBackendError(.helperLost, retryable: true)))
                return nil
            }
            let row = Int(bytesPerRow), frameBytes = Int(height) * row
            if kind == .stillImage {
                completion(.success(FrameSourceMediaBatch(rowBytes: row, bytes: Data(repeating: fill, count: frameBytes), count: 1, isLast: true, discoveredFrames: nil)))
                return nil
            }
            var out = Data(), delivered = 0, index = first
            while delivered < count && index < totalFrames {
                out.append(Data(repeating: UInt8((index + 1) & 0xFF), count: frameBytes))
                delivered += 1
                index += step
            }
            let eof = delivered == 0 || (first + (delivered - 1) * step + 1 >= totalFrames)
            let discovered: Int? = (first + count * step >= totalFrames) ? totalFrames : nil
            completion(.success(FrameSourceMediaBatch(rowBytes: row, bytes: out, count: delivered, isLast: eof, discoveredFrames: discovered)))
            return nil
        }
        var onClose: (() -> Void)?
        func close() {
            lock.withLock { closed = true }
            onClose?()
        }
    }

    private final class MockBackend: FrameSourceMediaBackend {
        let lock = NSLock()
        var beforeReopen: (() -> Void)?, afterFirst: (() -> Void)?, firstClose: (() -> Void)?
        var rate: Int32 = 30
        var openCalls: [FrameSourceKind: Int] = [:], failAttempts: [FrameSourceKind: Int] = [:]
        var failFirstRender: [FrameSourceKind: Int] = [:], sessions: [FrameSourceKind: [MockSession]] = [:], totalFrames = 6
        func open(kind: FrameSourceKind, data: Data, path: String?,
                  completion: @escaping (Result<FrameSourceMediaSession, FrameSourceBackendError>) -> Void) -> (() -> Void)? {
            let attempt = lock.withLock { () -> Int in
                let next = (openCalls[kind] ?? 0) + 1
                openCalls[kind] = next
                return next
            }
            if attempt == 2 { beforeReopen?() }
            defer { if attempt == 1 { afterFirst?() } }
            if attempt <= (failAttempts[kind] ?? 0) {
                completion(.failure(FrameSourceBackendError(.helperLost, retryable: true)))
                return nil
            }
            let fill: UInt8 = data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? 0x77 : 0x5A
            let session = MockSession(kind: kind, totalFrames: totalFrames, fill: fill, rate: rate, failRenders: attempt == 1 ? (failFirstRender[kind] ?? 0) : 0)
            if attempt == 1 { session.onClose = firstClose }
            lock.withLock { sessions[kind, default: []].append(session) }
            completion(.success(session))
            return nil
        }
    }

    private final class Sink: FrameSourceSink {
        let lock = NSLock()
        var opened: [(String, FrameSourceInfo)] = [], openFailed: [(String, FrameSourceFailure)] = []
        var frames: [(UInt64, FrameSourcePixels)] = [], framesFailed: [(UInt64, FrameSourceFailure)] = []
        var beforeOpened: (() -> Void)?
        func opened(_ key: String, info: FrameSourceInfo) {
            beforeOpened?()
            lock.withLock { opened.append((key, info)) }
        }
        func openFailed(_ key: String, reason: FrameSourceFailure) { lock.withLock { openFailed.append((key, reason)) } }
        func frames(_ request: UInt64, pixels: FrameSourcePixels) { lock.withLock { frames.append((request, pixels)) } }
        func framesFailed(_ request: UInt64, reason: FrameSourceFailure) { lock.withLock { framesFailed.append((request, reason)) } }
    }

    private func waitUntil(timeout: TimeInterval = 3.0, _ predicate: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return predicate()
    }

    private func makeFixture() -> (MockBackend, LottieFrameSource, Sink) {
        let helpers = HeadlessIsolatedHelpers(), core = LottieHelperCore(load: { _ in nil }, inflateGzip: { _, _ in nil })
        helpers.handle(IsolatedHelper.lottieRender.name) { request, answer in
            switch core.answer(request) {
            case let .success(data): answer(.reply(data))
            case let .failure(code): answer(.failure(code))
            }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.lottieRender)
        let backend = MockBackend(), source = LottieFrameSource(client: LottieIsolatedClient { service }, maxInFlight: 8), sink = Sink()
        FrameSourceMediaHooks.install(backend)
        source.attach(sink)
        return (backend, source, sink)
    }

    override func tearDown() {
        FrameSourceMediaHooks.install(nil)
        super.tearDown()
    }

    func testOldCloseAndOpenReplyCannotReachTheNextSession() throws {
        let (backend, source, sink) = makeFixture()
        let desc = FrameSourceDescriptor(kind: .videoWebm, contentId: "race")
        let closing = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), closed = DispatchSemaphore(value: 0)
        let releaseReply = DispatchSemaphore(value: 0), delivered = DispatchSemaphore(value: 0)
        sink.beforeOpened = { XCTAssertEqual(releaseReply.wait(timeout: .now() + 10), .success) }
        backend.afterFirst = { delivered.signal() }
        backend.firstClose = {
            closing.signal()
            XCTAssertEqual(resume.wait(timeout: .now() + 10), .success)
        }
        backend.beforeReopen = {
            releaseReply.signal()
            XCTAssertEqual(delivered.wait(timeout: .now() + 5), .success)
            sink.beforeOpened = nil
        }
        DispatchQueue.global().async {
            XCTAssertNil(LottieFrameSourceSession(source: source, descriptor: desc, data: Self.webmBytes, timeout: 0.5))
            closed.signal()
        }
        XCTAssertEqual(closing.wait(timeout: .now() + 5), .success)
        backend.rate = 24
        let next = try XCTUnwrap(LottieFrameSourceSession(source: source, descriptor: desc, data: Self.webmBytes, allowMainThread: true))
        resume.signal()
        XCTAssertEqual(closed.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(next.fps(), 24)
        withExtendedLifetime(next) { XCTAssertEqual(source.pendingLoadCounts.bytes, 1) }
    }

    func testInvalidVideoSizeDoesNotSetEnd() throws {
        let (_, source, _) = makeFixture()
        let desc = FrameSourceDescriptor(kind: .videoWebm, contentId: "size")
        let session = try XCTUnwrap(LottieFrameSourceSession(source: source, descriptor: desc, data: Self.webmBytes, allowMainThread: true))
        var bytes = [UInt8](repeating: 0, count: 65540)
        guard case .failed = session.renderWebm(frame: 1, pixels: &bytes, width: 16385, height: 1, bytesPerRow: 65540) else { return XCTFail() }
        XCTAssertEqual(session.endFrame(), 0)
    }

    func testVideoWebmDeduplicates100OpensDiscoversFramesAndServesCache() throws {
        let (backend, source, sink) = makeFixture()
        let gate = DispatchSemaphore(value: 0)
        let reg = try XCTUnwrap(source.register(FrameSourceDescriptor(kind: .videoWebm, contentId: "webm/test-100")) { deliver in
            gate.wait()
            deliver(FrameSourceLoaded(data: Self.webmBytes, tintable: false, kind: .videoWebm))
            return nil
        })
        for _ in 0 ..< 100 { source.open(reg.key) }
        gate.signal()
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.opened.count == 1 } })
        XCTAssertEqual(backend.lock.withLock { backend.openCalls[.videoWebm] }, 1)
        XCTAssertEqual(sink.lock.withLock { sink.opened.first?.1 }, FrameSourceInfo(width: 512, height: 512, frames: nil, rate: 30, tintable: false))
        source.frames(1, key: reg.key, first: 0, count: 4, step: 1, width: 16, height: 16, cache: true)
        source.frames(2, key: reg.key, first: 4, count: 4, step: 1, width: 16, height: 16, cache: true)
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.frames.count == 2 } })
        let b1 = try XCTUnwrap(sink.lock.withLock { sink.frames.first(where: { $0.0 == 1 })?.1 })
        let b2 = try XCTUnwrap(sink.lock.withLock { sink.frames.first(where: { $0.0 == 2 })?.1 })
        XCTAssertTrue(!b1.isLast && b1.bytes.count == 4 * 16 * 16 * 4 && b2.isLast && b2.bytes.count == 2 * 16 * 16 * 4)
        let session = try XCTUnwrap(backend.lock.withLock { backend.sessions[.videoWebm]?.first })
        let rendersBefore = session.lock.withLock { session.renderCalls }
        source.frames(3, key: reg.key, first: 0, count: 4, step: 1, width: 16, height: 16, cache: true)
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.frames.contains(where: { $0.0 == 3 }) } })
        XCTAssertEqual(session.lock.withLock { session.renderCalls }, rendersBefore)
        for _ in 0 ..< 99 { source.close(reg.key) }
        XCTAssertFalse(session.lock.withLock { session.closed })
        source.close(reg.key)
        XCTAssertTrue(waitUntil { session.lock.withLock { session.closed } })
        reg.cancel()
    }

    func testFailedOpenAnswersAllPendingFramesAtCapacity() throws {
        let (_, source, sink) = makeFixture()
        let started = expectation(description: "loader ready")
        var fail: ((FrameSourceLoaded?) -> Void)?
        let registration = try XCTUnwrap(source.register(FrameSourceDescriptor(contentId: "full")) { done in
            fail = done
            started.fulfill()
            return nil
        })
        source.open(registration.key)
        defer { source.close(registration.key) }
        wait(for: [started], timeout: 3)
        for id in UInt64(1) ... 4096 {
            source.frames(id, key: registration.key, first: 0, count: 1, step: 1, width: 1, height: 1)
        }
        try XCTUnwrap(fail)(nil)
        XCTAssertEqual(sink.openFailed.count, 1)
        XCTAssertEqual(sink.framesFailed.map { $0.0 }, Array(UInt64(1) ... 4096))
    }

    func testStillImageWebpAndPngReturnSingleFrameAndRejectOutOfRange() throws {
        let (_, source, sink) = makeFixture()
        let wReg = try XCTUnwrap(source.register(FrameSourceDescriptor(kind: .stillImage, contentId: "still/webp")) { $0(FrameSourceLoaded(data: Self.webpBytes, tintable: false, kind: .stillImage))
            return nil })
        let pReg = try XCTUnwrap(source.register(FrameSourceDescriptor(kind: .stillImage, contentId: "still/png")) { $0(FrameSourceLoaded(data: Self.pngBytes, tintable: true, kind: .stillImage))
            return nil })
        for k in [wReg.key, pReg.key] { source.open(k) }
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.opened.count == 2 } })
        XCTAssertEqual(sink.lock.withLock { sink.opened.first(where: { $0.0 == wReg.key })?.1 }, FrameSourceInfo(width: 512, height: 512, frames: 1, rate: 1, tintable: false))
        XCTAssertEqual(sink.lock.withLock { sink.opened.first(where: { $0.0 == pReg.key })?.1 }, FrameSourceInfo(width: 512, height: 512, frames: 1, rate: 1, tintable: true))
        source.frames(10, key: wReg.key, first: 0, count: 1, step: 1, width: 12, height: 12, cache: true)
        source.frames(11, key: pReg.key, first: 0, count: 1, step: 1, width: 12, height: 12, cache: true)
        source.frames(12, key: wReg.key, first: 1, count: 1, step: 1, width: 12, height: 12, cache: true)
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.frames.count == 2 && sink.framesFailed.count == 1 } })
        let wPx = try XCTUnwrap(sink.lock.withLock { sink.frames.first(where: { $0.0 == 10 })?.1 })
        let pPx = try XCTUnwrap(sink.lock.withLock { sink.frames.first(where: { $0.0 == 11 })?.1 })
        XCTAssertTrue(wPx.isLast && wPx.bytes.first == 0x5A && pPx.isLast && pPx.bytes.first == 0x77)
        XCTAssertEqual(sink.lock.withLock { sink.framesFailed.first?.1 }, .invalidRequest)
        for r in [wReg, pReg] { source.close(r.key)
            r.cancel() }
    }

    func testUnknownKindResolvesFromLoadedAndRetriesTransientFailure() throws {
        let (backend, source, sink) = makeFixture()
        backend.failAttempts[.stillImage] = 1
        let autoWebm = try XCTUnwrap(source.register(FrameSourceDescriptor(kind: .auto, contentId: "auto/webm")) { $0(FrameSourceLoaded(data: Self.webmBytes, tintable: false))
            return nil })
        let loadLock = NSLock()
        var loadAttempts = 0
        let autoStill = try XCTUnwrap(source.register(FrameSourceDescriptor(kind: .auto, contentId: "auto/still-retry")) { deliver in
            let n = loadLock.withLock { () -> Int in
                loadAttempts += 1
                return loadAttempts
            }
            deliver(n == 1 ? nil : FrameSourceLoaded(data: Self.webpBytes, tintable: true, kind: .stillImage))
            return nil
        })
        for k in [autoWebm.key, autoStill.key] { source.open(k) }
        XCTAssertTrue(waitUntil(timeout: 5.0) { sink.lock.withLock { sink.opened.count == 2 } })
        XCTAssertEqual(backend.lock.withLock { backend.openCalls[.videoWebm] }, 1)
        XCTAssertTrue(loadLock.withLock { loadAttempts } >= 2 && (backend.lock.withLock { backend.openCalls[.stillImage] } ?? 0) >= 2 && sink.lock.withLock { sink.openFailed.isEmpty })
        for r in [autoWebm, autoStill] { source.close(r.key)
            r.cancel() }
    }

    func testWebmAndStillReopenOnRenderLossAndIdleParkTransparently() throws { try assertIdleReopen(frames: 1) }
    func testIdleWebmReleasesDecoderAfterJustTheFirstFrame() throws { try assertIdleReopen(frames: 30) }

    private func assertIdleReopen(frames: Int) throws {
        let (backend, source, sink) = makeFixture()
        backend.totalFrames = frames
        backend.failFirstRender = [.videoWebm: 1, .stillImage: 1]
        source.idleParkDelay = 0.02
        let wReg = try XCTUnwrap(source.register(FrameSourceDescriptor(kind: .videoWebm, contentId: "reopen/webm")) { $0(FrameSourceLoaded(data: Self.webmBytes, tintable: false, kind: .videoWebm))
            return nil })
        let sReg = try XCTUnwrap(source.register(FrameSourceDescriptor(kind: .stillImage, contentId: "reopen/still")) { $0(FrameSourceLoaded(data: Self.webpBytes, tintable: false, kind: .stillImage))
            return nil })
        for k in [wReg.key, sReg.key] { source.open(k) }
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.opened.count == 2 } })
        source.frames(30, key: wReg.key, first: 0, count: 1, step: 1, width: 8, height: 8)
        source.frames(31, key: sReg.key, first: 0, count: 1, step: 1, width: 8, height: 8)
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.frames.count == 2 } })
        XCTAssertEqual(sink.lock.withLock { sink.frames.first { $0.0 == 30 }?.1.isLast }, frames == 1)
        XCTAssertEqual(backend.lock.withLock { backend.openCalls[.videoWebm] }, 2)
        XCTAssertEqual(backend.lock.withLock { backend.openCalls[.stillImage] }, 2)
        XCTAssertTrue(backend.lock.withLock { backend.sessions[.videoWebm]?[0].closed == true && backend.sessions[.stillImage]?[0].closed == true })
        XCTAssertTrue(waitUntil { backend.lock.withLock { backend.sessions[.videoWebm]?[1].closed == true && backend.sessions[.stillImage]?[1].closed == true } })
        source.frames(32, key: wReg.key, first: 0, count: 1, step: 1, width: 8, height: 8)
        XCTAssertTrue(waitUntil { sink.lock.withLock { sink.frames.contains(where: { $0.0 == 32 }) } })
        XCTAssertEqual(backend.lock.withLock { backend.openCalls[.videoWebm] }, 3)
        for r in [wReg, sReg] { source.close(r.key); r.cancel() }
    }
}
