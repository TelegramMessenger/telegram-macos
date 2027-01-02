import Foundation
import TelegramRust
#if os(Windows)
import WinSDK
#endif

public enum LoomAppChannelEnd: UInt8, Equatable { case closed, malformed, overloaded }

public final class LoomAppChannel {
    public static let maximumQueuedBytes = 24 << 20
    private static let readChunk = 64 * 1024

    private let handle: UInt64
    private let readDescriptor: Descriptor
    private let writeDescriptor: Descriptor
    private let readQueue: DispatchQueue
    private let writeQueue: DispatchQueue
    private let deliveryQueue: DispatchQueue
    private let lock = NSLock()
    private var source: DispatchSourceRead?

    public var onFrame: ((LoomAppFrame) -> Void)?
    public var onEnd: ((LoomAppChannelEnd) -> Void)?
    public var onDelivery: (() -> Void)?

    public convenience init?(duplicatingRead readFile: FileHandle, write writeFile: FileHandle, deliveryQueue: DispatchQueue = .main, label: String = "loomapps.channel") {
        self.init(duplicatingRead: fileDescriptor(of: readFile), write: fileDescriptor(of: writeFile), deliveryQueue: deliveryQueue, label: label)
    }

    public init?(duplicatingRead readDescriptor: Descriptor, write writeDescriptor: Descriptor, deliveryQueue: DispatchQueue = .main, label: String = "loomapps.channel") {
        guard let read = duplicateDescriptor(readDescriptor, writable: false) else { return nil }
        guard let write = duplicateDescriptor(writeDescriptor, writable: true) else {
            closeDescriptor(read)
            return nil
        }
        guard let handle = telegram_loom_app_manifest(5, [0], 1).object else { preconditionFailure() }
        self.handle = handle
        self.readDescriptor = read
        self.writeDescriptor = write
        self.deliveryQueue = deliveryQueue
        self.readQueue = DispatchQueue(label: label + ".read")
        self.writeQueue = DispatchQueue(label: label + ".write")
    }

    deinit { _ = loom_bridge_free(handle) }

    public var isOpen: Bool { control([1]) }

    public func start() {
        lock.lock()
        guard control([0]) else { return lock.unlock() }
        let source = makeReadSource(readDescriptor, queue: readQueue)
        let descriptor = readDescriptor
        source.setEventHandler { [weak self] in self?.readAvailable() }
        source.setCancelHandler { closeDescriptor(descriptor) }
        self.source = source
        lock.unlock()
        source.resume()
    }

    @discardableResult
    public func send(_ frame: LoomAppFrame) -> Bool { LoomAppWire.pack(frame, op: 1).map(sendPacked) == true }

    @discardableResult
    public func sendPacked(_ input: [UInt8]) -> Bool {
        guard let result = step(input), result.first == 0 else { return false }
        let bytes = Array(result.dropFirst())
        writeQueue.async { [weak self] in self?.flush(bytes) }
        return true
    }

    public func close() { _ = step([3, LoomAppChannelEnd.closed.rawValue]) }

    private func readAvailable() {
        var buffer = [UInt8](repeating: 0, count: Self.readChunk)
        guard let count = readBytes(readDescriptor, into: &buffer) else { return }
        let input: [UInt8] = count > 0 ? [2] + buffer.prefix(count) : [2]
        guard let result = step(input), result.first == 0,
              let frames = try? LoomAppWire.readFrames(result), !frames.isEmpty else { return }
        deliveryQueue.async { [weak self] in
            for frame in frames {
                guard let self, self.isOpen else { return }
                self.onFrame?(frame)
            }
        }
        onDelivery?()
    }

    private func flush(_ bytes: [UInt8]) {
        var offset = 0
        while offset < bytes.count {
            let chunk = offset == 0 ? bytes : Array(bytes[offset...])
            guard let written = writeBytes(writeDescriptor, chunk) else { continue }
            guard written > 0 else { return close() }
            offset += written
        }
        var input: [UInt8] = [2]
        input.append(littleEndian: UInt64(bytes.count))
        _ = control(input)
    }

    private func step(_ input: [UInt8]) -> [UInt8]? {
        lock.lock()
        let result = LoomAppManifest.answer((handle << 3) | 5, input)
        let ending = result?.first == 1
        let source = ending ? self.source : nil
        if ending { self.source = nil }
        lock.unlock()
        if ending, let result, result.count == 3, let reason = LoomAppChannelEnd(rawValue: result[1]) {
            source?.cancel()
            if result[2] != 0 { closeDescriptor(readDescriptor) }
            let descriptor = writeDescriptor
            writeQueue.async { closeDescriptor(descriptor) }
            deliveryQueue.async { [weak self] in
                self?.onEnd?(reason)
                self?.onEnd = nil
                self?.onFrame = nil
            }
            onDelivery?()
        }
        return result
    }

    private func control(_ input: [UInt8]) -> Bool {
        var empty: UInt8 = 0
        return telegram_loom_app_id((handle << 3) | 6, input, input.count, &empty, 0) == TELEGRAM_RUST_DONE
    }
}

#if os(Windows)
public extension LoomAppChannel { typealias Descriptor = HANDLE }

private func fileDescriptor(of file: FileHandle) -> HANDLE { file._handle }
private func closeDescriptor(_ descriptor: HANDLE) { CloseHandle(descriptor) }
private func makeReadSource(_ descriptor: HANDLE, queue: DispatchQueue) -> DispatchSourceRead { DispatchSource.makeReadSource(handle: descriptor, queue: queue) }

private func duplicateDescriptor(_ descriptor: HANDLE, writable _: Bool) -> HANDLE? {
    var copy: HANDLE?
    let process = GetCurrentProcess()
    return DuplicateHandle(process, descriptor, process, &copy, 0, false, DWORD(DUPLICATE_SAME_ACCESS)) ? copy : nil
}

private func readBytes(_ descriptor: HANDLE, into buffer: inout [UInt8]) -> Int? {
    var received: DWORD = 0
    let count = ReadFile(descriptor, &buffer, DWORD(buffer.count), &received, nil) ? Int(received) : -1
    return (count == 0 || (count < 0 && GetLastError() == DWORD(ERROR_NO_DATA))) ? nil : count
}

private func writeBytes(_ descriptor: HANDLE, _ bytes: [UInt8]) -> Int? {
    var sent: DWORD = 0
    return WriteFile(descriptor, bytes, DWORD(bytes.count), &sent, nil) ? Int(sent) : 0
}
#else
public extension LoomAppChannel { typealias Descriptor = Int32 }

private func fileDescriptor(of file: FileHandle) -> Int32 { file.fileDescriptor }
private func closeDescriptor(_ descriptor: Int32) { _ = close(descriptor) }
private func makeReadSource(_ descriptor: Int32, queue: DispatchQueue) -> DispatchSourceRead { DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue) }

private func duplicateDescriptor(_ descriptor: Int32, writable: Bool) -> Int32? {
    let copy = fcntl(descriptor, F_DUPFD_CLOEXEC, 0)
    guard copy >= 0 else { return nil }
    if writable {
        #if os(macOS)
        _ = fcntl(copy, F_SETNOSIGPIPE, 1)
        #else
        _ = signal(SIGPIPE, SIG_IGN)
        #endif
    }
    return copy
}

private func readBytes(_ descriptor: Int32, into buffer: inout [UInt8]) -> Int? {
    let count = read(descriptor, &buffer, buffer.count)
    return (count < 0 && (errno == EINTR || errno == EAGAIN)) ? nil : count
}

private func writeBytes(_ descriptor: Int32, _ bytes: [UInt8]) -> Int? {
    let written = write(descriptor, bytes, bytes.count)
    return (written < 0 && errno == EINTR) ? nil : written
}
#endif
