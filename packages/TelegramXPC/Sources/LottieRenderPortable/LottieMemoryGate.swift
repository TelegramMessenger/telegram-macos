import Foundation
import LottieRenderCore
import LottieRenderHelper
import PlatformServices
import TLottieNative

package final class LottieMemoryGate {
    static let limit = 512 << 20
    static let files = 256 << 20
    static let opening = 64 << 20

    final class Drawing {
        fileprivate(set) var animation: OpaquePointer?
        fileprivate let fileBytes: Int
        fileprivate var heldBytes = 0
        fileprivate var users = 0
        fileprivate var lastUse = 0

        init(_ animation: OpaquePointer, fileBytes: Int) {
            self.animation = animation
            self.fileBytes = fileBytes
        }

        deinit { replace(with: nil) }

        func replace(with next: OpaquePointer?) {
            tlottie_native_close(animation)
            animation = next
        }

        fileprivate func bytes(frame: Int) -> Int { 1 << 20 + fileBytes * 8 + frame * 4 }
    }

    private final class Request {
        let isCancelled: () -> Bool
        var bytes = 0
        var fileBytes = 0
        var drawing: Drawing?
        var refusal: IsolatedFailureCode?

        init(_ isCancelled: @escaping () -> Bool) { self.isCancelled = isCancelled }
    }

    private static let current = "LottieMemoryGate"

    private lazy var core = LottieHelperCore.portable(gate: self)
    private let limit: Int
    private let files: Int
    private let turn = NSCondition()
    private var live: [ObjectIdentifier: Drawing] = [:]
    private var usedBytes = 0
    private var fileBytes = 0
    private var active = 0
    private var queue: [ObjectIdentifier] = []
    private var uses = 0

    package init(limit: Int = LottieMemoryGate.limit, files: Int = LottieMemoryGate.files) {
        self.limit = limit
        self.files = files
        _ = core
    }

    var usage: (live: Int, files: Int, used: Int) { turn.withLock { (live.count, fileBytes, usedBytes) } }

    package func answer(_ request: IsolatedHelperRequest, isCancelled: @escaping () -> Bool = { false }) -> Result<Data, IsolatedFailureCode> {
        let current = Request(isCancelled)
        Thread.current.threadDictionary[Self.current] = current
        defer {
            Thread.current.threadDictionary.removeObject(forKey: Self.current)
            turn.withLock { finish(current) }
        }
        guard LottieOperation(request.operation) != .open || opens(request.payload.count) else { return .failure(current.refusal ?? .internalError) }
        let result = core.answer(request, isCancelled: isCancelled)
        return current.refusal.map { .failure($0) } ?? result
    }

    private var currentRequest: Request? { Thread.current.threadDictionary[Self.current] as? Request }

    func opens(_ file: Int) -> Bool {
        guard let current = currentRequest else { return true }
        return turn.withLock {
            guard file > current.fileBytes else { return true }
            finish(current)
            return admit(current, bytes: max(Self.opening, file * 12), file: file)
        }
    }

    func add(_ drawing: Drawing) {
        turn.withLock {
            let reserved = currentRequest?.fileBytes ?? 0
            currentRequest?.fileBytes = 0
            fileBytes += drawing.fileBytes - reserved
            usedBytes += drawing.fileBytes - reserved
            hold(drawing, drawing.bytes(frame: 0))
        }
    }

    func remove(_ drawing: Drawing) {
        turn.withLock {
            fileBytes -= drawing.fileBytes
            usedBytes -= drawing.fileBytes
            release(drawing)
            turn.broadcast()
        }
    }

    func use(_ drawing: Drawing, frame: Int) -> Bool {
        guard let current = currentRequest, current.drawing == nil else { return true }
        return turn.withLock { admit(current, bytes: max(frame, LottieRenderLimits.batchByteBudget) * 3, drawing: drawing, held: drawing.bytes(frame: frame)) }
    }

    private func admit(_ request: Request, bytes: Int, file: Int = 0, drawing: Drawing? = nil, held: Int = 0) -> Bool {
        request.refusal = (drawing?.fileBytes ?? file) + held + bytes > limit ? .unsupportedInput : nil
        queue.append(ObjectIdentifier(request))
        defer {
            queue.removeAll { $0 == ObjectIdentifier(request) }
            turn.broadcast()
        }
        while request.refusal == nil {
            let isNext = queue.first == ObjectIdentifier(request), growth = drawing.map { max(0, held - $0.heldBytes) } ?? 0
            if file > 0, fileBytes + file > files {
                request.refusal = .resourceLimit
            } else if isNext, usedBytes + file + growth + bytes <= limit {
                break
            } else if isNext, let idle = live.values.filter({ $0.users == 0 && $0 !== drawing }).min(by: { $0.lastUse < $1.lastUse }) {
                release(idle)
            } else if isNext, active == 0 {
                request.refusal = .resourceLimit
            } else if request.isCancelled() {
                request.refusal = .cancelled
            } else {
                turn.wait(until: Date(timeIntervalSinceNow: 0.05))
            }
        }
        guard request.refusal == nil else { return false }
        if let drawing {
            hold(drawing, max(held, drawing.heldBytes))
            drawing.users += 1
        }
        (request.bytes, request.fileBytes, request.drawing) = (bytes, file, drawing)
        fileBytes += file
        usedBytes += bytes + file
        active += 1
        return true
    }

    private func finish(_ request: Request) {
        guard request.bytes > 0 else { return }
        request.drawing?.users -= 1
        fileBytes -= request.fileBytes
        usedBytes -= request.bytes + request.fileBytes
        active -= 1
        (request.bytes, request.fileBytes, request.drawing) = (0, 0, nil)
        turn.broadcast()
    }

    private func hold(_ drawing: Drawing, _ bytes: Int) {
        usedBytes += bytes - drawing.heldBytes
        drawing.heldBytes = bytes
        live[ObjectIdentifier(drawing)] = drawing
        uses += 1
        drawing.lastUse = uses
    }

    private func release(_ drawing: Drawing) {
        live[ObjectIdentifier(drawing)] = nil
        usedBytes -= drawing.heldBytes
        drawing.heldBytes = 0
        drawing.replace(with: nil)
    }
}
