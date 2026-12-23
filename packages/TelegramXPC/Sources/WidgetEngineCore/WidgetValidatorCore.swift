import Foundation
import WidgetEngineContract

package protocol WidgetValidatorRunner: AnyObject {
    var nodeCount: Int { get }
    var stopped: String? { get }
    func begin()
    func apply(_ request: WidgetValidatorRequest)
    func answer(_ request: WidgetValidatorRequest) -> WidgetValidatorReply?
    func close()
}

package final class WidgetValidatorCore<Runner: WidgetValidatorRunner> {
    private typealias Wire = WidgetValidatorXPCInterface

    private let lock = NSLock()
    private var runner: Runner?
    private var diagnostics: [[String]] = []
    private var cpuMs: Double = 0
    private var closed = false

    package init() {}

    private var current: Runner? {
        lock.lock()
        defer { lock.unlock() }
        return runner
    }

    package func open(_ make: () -> Runner) -> String? {
        lock.lock()
        guard runner == nil, !closed else {
            lock.unlock()
            return "the widget validator is already open"
        }
        let made = make()
        runner = made
        lock.unlock()
        made.begin()
        return nil
    }

    package func close() {
        lock.lock()
        closed = true
        let runner = self.runner
        self.runner = nil
        lock.unlock()
        runner?.close()
    }

    package func record(_ kind: String, _ detail: String) {
        lock.lock()
        if diagnostics.count < Wire.maxDiagnostics {
            diagnostics.append([String(kind.prefix(64)), Self.boundedDiagnostic(detail)])
        }
        lock.unlock()
    }

    private static func boundedDiagnostic(_ text: String) -> String {
        let bytes = text.utf8
        var end = bytes.index(bytes.startIndex, offsetBy: Wire.maxDiagnosticBytes, limitedBy: bytes.endIndex) ?? bytes.endIndex
        while end < bytes.endIndex, bytes[end] & 0xc0 == 0x80 {
            bytes.formIndex(before: &end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    package func charge(_ ms: Double) {
        lock.lock()
        cpuMs += ms
        lock.unlock()
    }

    private func drain() -> (diagnostics: [[String]], cpuMs: Double) {
        lock.lock()
        defer {
            diagnostics.removeAll()
            cpuMs = 0
            lock.unlock()
        }
        return (diagnostics, cpuMs)
    }

    package func send(_ data: Data) {
        guard let runner = current, let request = Wire.decode(WidgetValidatorRequest.self, from: data, max: Wire.maxRequestBytes) else { return }
        guard !request.call.needsAnswer else { return record("protocol-violation", "\(request.call.rawValue) needs an answer") }
        runner.apply(request)
    }

    package func call(_ data: Data) -> Data {
        guard let runner = current else {
            return Wire.encode(WidgetValidatorReply(stopped: "the widget validator is not open"))
        }
        guard let request = Wire.decode(WidgetValidatorRequest.self, from: data, max: Wire.maxRequestBytes) else {
            return Wire.encode(WidgetValidatorReply(stopped: "unreadable widget validator request"))
        }
        var reply = WidgetValidatorReply()
        if !request.call.needsAnswer {
            runner.apply(request)
        } else if let answer = runner.answer(request) {
            reply = answer
        } else {
            record("protocol-violation", "malformed \(request.call.rawValue) ops for the validator")
        }
        reply.nodes = runner.nodeCount
        reply.stopped = runner.stopped
        let drained = drain()
        reply.diagnostics = drained.diagnostics
        reply.cpuMs = drained.cpuMs
        return Wire.encode(reply)
    }
}
