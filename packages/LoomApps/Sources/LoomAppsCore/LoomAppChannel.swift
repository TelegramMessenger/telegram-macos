import Foundation
#if os(Windows)
import WinSDK
#endif

public enum LoomAppChannelEnd: Equatable {
    case closed
    case malformed
    case overloaded
}

public final class LoomAppChannel {
    public static let maximumQueuedBytes = 24 << 20
    private static let readChunk = 64 * 1024

    private let readDescriptor: Descriptor
    private let writeDescriptor: Descriptor
    private let readQueue: DispatchQueue
    private let writeQueue: DispatchQueue
    private let deliveryQueue: DispatchQueue
    private let lock = NSLock()
    private var source: DispatchSourceRead?
    private var reader = LoomAppFrameReader()
    private var queuedBytes = 0
    private var ended = false
    private var started = false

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
        self.readDescriptor = read
        self.writeDescriptor = write
        self.deliveryQueue = deliveryQueue
        self.readQueue = DispatchQueue(label: label + ".read")
        self.writeQueue = DispatchQueue(label: label + ".write")
    }

    public func start() {
        lock.lock()
        guard !ended, !started else {
            lock.unlock()
            return
        }
        let source = makeReadSource(readDescriptor, queue: readQueue)
        let descriptor = readDescriptor
        source.setEventHandler { [weak self] in self?.readAvailable() }
        source.setCancelHandler { closeDescriptor(descriptor) }
        started = true
        self.source = source
        lock.unlock()
        source.resume()
    }

    public var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !ended
    }

    @discardableResult
    public func send(_ frame: LoomAppFrame) -> Bool {
        guard let data = LoomAppWire.encode(frame) else { return false }
        lock.lock()
        guard !ended else {
            lock.unlock()
            return false
        }
        guard queuedBytes + data.count <= Self.maximumQueuedBytes else {
            lock.unlock()
            finish(.overloaded)
            return false
        }
        queuedBytes += data.count
        lock.unlock()
        writeQueue.async { [weak self] in
            self?.flush(data)
        }
        return true
    }

    public func close() {
        finish(.closed)
    }

    private func readAvailable() {
        var buffer = [UInt8](repeating: 0, count: Self.readChunk)
        guard let count = readBytes(readDescriptor, into: &buffer) else { return }
        guard count > 0 else { return finish(.closed) }
        let frames: [LoomAppFrame]
        do {
            frames = try reader.append(Data(buffer.prefix(count)))
        } catch {
            return finish(.malformed)
        }
        guard !frames.isEmpty else { return }
        deliveryQueue.async { [weak self] in
            for frame in frames {
                guard let self, self.isOpen else { return }
                self.onFrame?(frame)
            }
        }
        onDelivery?()
    }

    private func flush(_ data: Data) {
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let chunk = offset == 0 ? bytes : Array(bytes[offset...])
            guard let written = writeBytes(writeDescriptor, chunk) else { continue }
            guard written > 0 else { return finish(.closed) }
            offset += written
        }
        lock.lock()
        queuedBytes -= data.count
        lock.unlock()
    }

    private func finish(_ reason: LoomAppChannelEnd) {
        lock.lock()
        guard !ended else {
            lock.unlock()
            return
        }
        ended = true
        let source = self.source
        let readOpen = !started
        self.source = nil
        lock.unlock()
        source?.cancel()
        if readOpen { closeDescriptor(readDescriptor) }
        let descriptor = writeDescriptor
        writeQueue.async { closeDescriptor(descriptor) }
        deliveryQueue.async { [weak self] in
            self?.onEnd?(reason)
            self?.onEnd = nil
            self?.onFrame = nil
        }
        onDelivery?()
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
