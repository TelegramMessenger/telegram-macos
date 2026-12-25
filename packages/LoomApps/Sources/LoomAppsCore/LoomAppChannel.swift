import Foundation
#if os(Windows)
import WinSDK
#endif

public enum LoomAppChannelEnd: Equatable {
    case closed
    case malformed
    case overloaded
}

#if os(Windows)
private typealias Descriptor = HANDLE

private func closeDescriptor(_ descriptor: HANDLE) {
    CloseHandle(descriptor)
}

private func duplicate(_ handle: HANDLE) -> HANDLE? {
    var copy: HANDLE?
    let process = GetCurrentProcess()
    guard DuplicateHandle(process, handle, process, &copy, 0, false, DWORD(DUPLICATE_SAME_ACCESS)) else { return nil }
    return copy
}
#else
private typealias Descriptor = Int32

private func closeDescriptor(_ descriptor: Int32) {
    _ = close(descriptor)
}
#endif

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

    #if os(Windows)
    public convenience init?(duplicatingRead readFile: FileHandle, write writeFile: FileHandle, deliveryQueue: DispatchQueue = .main, label: String = "loomapps.channel") {
        self.init(duplicatingRead: readFile._handle, write: writeFile._handle, deliveryQueue: deliveryQueue, label: label)
    }

    public init?(duplicatingRead readHandle: HANDLE, write writeHandle: HANDLE, deliveryQueue: DispatchQueue = .main, label: String = "loomapps.channel") {
        guard let read = duplicate(readHandle) else { return nil }
        guard let write = duplicate(writeHandle) else {
            closeDescriptor(read)
            return nil
        }
        self.readDescriptor = read
        self.writeDescriptor = write
        self.deliveryQueue = deliveryQueue
        self.readQueue = DispatchQueue(label: label + ".read")
        self.writeQueue = DispatchQueue(label: label + ".write")
    }
    #else
    public convenience init?(duplicatingRead readFile: FileHandle, write writeFile: FileHandle, deliveryQueue: DispatchQueue = .main, label: String = "loomapps.channel") {
        self.init(duplicatingRead: readFile.fileDescriptor, write: writeFile.fileDescriptor, deliveryQueue: deliveryQueue, label: label)
    }

    public init?(duplicatingRead readDescriptor: Int32, write writeDescriptor: Int32, deliveryQueue: DispatchQueue = .main, label: String = "loomapps.channel") {
        let read = dup(readDescriptor)
        let write = dup(writeDescriptor)
        guard read >= 0, write >= 0 else {
            if read >= 0 { closeDescriptor(read) }
            if write >= 0 { closeDescriptor(write) }
            return nil
        }
        _ = fcntl(read, F_SETFD, FD_CLOEXEC)
        _ = fcntl(write, F_SETFD, FD_CLOEXEC)
        #if os(macOS)
        _ = fcntl(write, F_SETNOSIGPIPE, 1)
        #else
        _ = signal(SIGPIPE, SIG_IGN)
        #endif
        self.readDescriptor = read
        self.writeDescriptor = write
        self.deliveryQueue = deliveryQueue
        self.readQueue = DispatchQueue(label: label + ".read")
        self.writeQueue = DispatchQueue(label: label + ".write")
    }
    #endif

    public func start() {
        lock.lock()
        guard !ended, !started else {
            lock.unlock()
            return
        }
        #if os(Windows)
        let source = DispatchSource.makeReadSource(handle: readDescriptor, queue: readQueue)
        #else
        let source = DispatchSource.makeReadSource(fileDescriptor: readDescriptor, queue: readQueue)
        #endif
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
        #if os(Windows)
        var received: DWORD = 0
        let count = ReadFile(readDescriptor, &buffer, DWORD(buffer.count), &received, nil) ? Int(received) : -1
        if count == 0 || (count < 0 && GetLastError() == DWORD(ERROR_NO_DATA)) { return }
        #else
        let count = read(readDescriptor, &buffer, buffer.count)
        if count < 0 && (errno == EINTR || errno == EAGAIN) { return }
        #endif
        guard count > 0 else {
            finish(.closed)
            return
        }
        let frames: [LoomAppFrame]
        do {
            frames = try reader.append(Data(buffer.prefix(count)))
        } catch {
            finish(.malformed)
            return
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
            #if os(Windows)
            var sent: DWORD = 0
            guard WriteFile(writeDescriptor, Array(bytes[offset...]), DWORD(bytes.count - offset), &sent, nil) else {
                finish(.closed)
                return
            }
            let written = Int(sent)
            #else
            let written = write(writeDescriptor, Array(bytes[offset...]), bytes.count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                finish(.closed)
                return
            }
            #endif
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
