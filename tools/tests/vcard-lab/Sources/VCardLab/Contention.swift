import Foundation
import AppKit
import IOSurface
import DocumentXPC
import Darwin

private final class ContentionReply {
    private let lock = NSLock()
    private var value: Data?
    private var completed = false
    private var error: String?
    private var intentionalInvalidation = false

    func receive(_ data: Data?) {
        lock.lock()
        value = data
        completed = true
        lock.unlock()
    }

    func fail(_ message: String) {
        lock.lock()
        if !intentionalInvalidation { error = message }
        lock.unlock()
    }

    func close() {
        lock.lock()
        intentionalInvalidation = true
        lock.unlock()
    }

    var snapshot: (data: Data?, completed: Bool, error: String?) {
        lock.lock()
        defer { lock.unlock() }
        return (value, completed, error)
    }
}

final class BusyDocumentOperation {
    enum Kind: String { case recognition, pdf }

    private let connection: NSXPCConnection
    private let board: IOSurface
    private let pixels: IOSurface
    private let pdf: Data
    private let marker: UnsafeMutablePointer<UInt32>
    private var request: Int64 = 0
    private var pending: ContentionReply?
    private let connectionState = ContentionReply()
    private let diagnosticDirectory: URL
    private var diagnosticProcesses: [Process] = []

    init(kind: Kind, diagnosticDirectory: URL) throws {
        self.diagnosticDirectory = diagnosticDirectory
        connection = NSXPCConnection(serviceName: kind == .recognition ? "org.telegram.vcard-lab.DocumentRecognitionService" : "org.telegram.vcard-lab.DocumentService")
        guard let board = DocumentLimits.makeBoard(), let marker = DocumentLimits.boardAddress(board), let pixels = DocumentLimits.makeSurface(width: 512, height: 128),
              let context = CGContext(data: pixels.baseAddress, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: pixels.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw LabFailure(message: "Contention surfaces unavailable") }
        self.board = board
        self.marker = marker
        self.pixels = pixels
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 512, height: 128))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("VCARD LAB 123" as NSString).draw(at: NSPoint(x: 24, y: 48), withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 512, height: 128)
        guard let consumer = CGDataConsumer(data: data), let pdfContext = CGContext(consumer: consumer, mediaBox: &bounds, nil), let image = context.makeImage() else { throw LabFailure(message: "Contention PDF unavailable") }
        pdfContext.beginPDFPage(nil)
        pdfContext.draw(image, in: bounds)
        pdfContext.endPDFPage()
        pdfContext.closePDF()
        self.pdf = data as Data
        connection.remoteObjectInterface = DocumentLimits.interface()
        let connectionState = self.connectionState
        connection.interruptionHandler = { connectionState.fail("connection interrupted") }
        connection.invalidationHandler = { connectionState.fail("connection invalidated before cleanup") }
        connection.resume()
        guard let remote = connection.remoteObjectProxyWithErrorHandler({ error in fputs("Contention handshake: \(error)\n", stderr) }) as? DocumentServiceXPC else { throw LabFailure(message: "Contention proxy unavailable") }
        let sandboxed: Bool? = try receive { completion in remote.ping { completion($0) } }
        guard sandboxed == true else { throw LabFailure(message: "Contention connection is not sandboxed") }
        remote.attachBoard(board)
    }

    deinit {
        pending?.close()
        connectionState.close()
        connection.invalidate()
    }

    func whileBusy<T>(_ kind: Kind, _ body: () throws -> T) throws -> T {
        guard #available(macOS 10.15, *) else { throw LabFailure(message: "Recognition contention requires macOS 10.15") }
        let reply = ContentionReply()
        pending = reply
        request += 1
        let start = DispatchTime.now().uptimeNanoseconds
        guard let remote = connection.remoteObjectProxyWithErrorHandler({ error in reply.fail(String(describing: error)) }) as? DocumentServiceXPC else { throw LabFailure(message: "Contention proxy unavailable") }
        switch kind {
        case .recognition:
            remote.recognize(pixels, request: request, mode: DocumentRecognitionMode.textAndQR.rawValue, reportProgress: false, reply: reply.receive)
        case .pdf:
            remote.renderPDFNatural(pdf, request: request, page: 0, includeText: false) { data, _ in reply.receive(data) }
        }
        let entryDeadline = Date(timeIntervalSinceNow: 5)
        while marker.pointee != DocumentLimits.boardSlotBusy && !reply.snapshot.completed && reply.snapshot.error == nil && connectionState.snapshot.error == nil && Date() < entryDeadline {
            CFRunLoopRunInMode(.defaultMode, 0.001, false)
        }
        guard marker.pointee == DocumentLimits.boardSlotBusy else { throw failure("native entry", kind: kind, reply: reply) }
        let result = try body()
        guard marker.pointee == DocumentLimits.boardSlotBusy, !reply.snapshot.completed, reply.snapshot.error == nil, connectionState.snapshot.error == nil else { throw failure("work did not remain busy throughout contact opening", kind: kind, reply: reply) }
        let sampleDeadline = Date(timeIntervalSinceNow: 5)
        let completionDeadline = Date(timeIntervalSinceNow: DocumentLimits.watchdog + 5)
        var sampled = false
        while !reply.snapshot.completed && reply.snapshot.error == nil && connectionState.snapshot.error == nil && Date() < completionDeadline {
            CFRunLoopRunInMode(.defaultMode, 0.001, false)
            if !sampled && Date() >= sampleDeadline {
                sampled = true
                captureSample(kind: kind)
            }
        }
        let snapshot = reply.snapshot
        guard snapshot.completed, snapshot.error == nil, connectionState.snapshot.error == nil, let data = snapshot.data else { throw failure("native completion", kind: kind, reply: reply) }
        switch kind {
        case .recognition:
            guard let values = DocumentWire.decode([DocumentRecognition].self, data: data), !values.isEmpty, values.allSatisfy(\.isValid), values.contains(where: { $0.text.contains("VCARD") }) else { throw failure("recognition validation", kind: kind, reply: reply) }
        case .pdf:
            guard DocumentNaturalWire.decode(data) != nil else { throw failure("PDF validation", kind: kind, reply: reply) }
        }
        print("Contention: kind=\(kind.rawValue) pid=\(connection.processIdentifier) elapsed_ns=\(DispatchTime.now().uptimeNanoseconds - start) native_result_valid=true contact_completed_while_busy=true")
        pending = nil
        return result
    }

    private func failure(_ stage: String, kind: Kind, reply: ContentionReply) -> LabFailure {
        let state = reply.snapshot
        return LabFailure(message: "Contention \(kind.rawValue) \(stage): pid=\(connection.processIdentifier) board=\(marker.pointee) completed=\(state.completed) error=\(state.error ?? connectionState.snapshot.error ?? "none before cleanup")")
    }

    private func captureSample(kind: Kind) {
        let path = diagnosticDirectory.appendingPathComponent("\(kind.rawValue)-\(request)-sample.txt")
        fputs("Contention stalled: kind=\(kind.rawValue) pid=\(connection.processIdentifier) board=\(marker.pointee) sample=\(path.path)\n", stderr)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(connection.processIdentifier), "1", "1", "-file", path.path]
        do {
            try process.run()
            diagnosticProcesses.append(process)
        } catch {
            fputs("Contention sample failed: \(error)\n", stderr)
        }
    }
}
