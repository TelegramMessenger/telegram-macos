import Dispatch
import Foundation
import PlatformServices
#if os(Windows)
import WinSDK
#endif

struct WindowsUserIdentifier: Equatable {
    let text: String

    init?(_ bytes: ArraySlice<UInt8>) {
        let bytes = Array(bytes)
        guard bytes.count >= 8, bytes[0] == 1, (1 ... 15).contains(bytes[1]), bytes.count >= 8 + Int(bytes[1]) * 4 else { return nil }
        let authority = bytes[2 ..< 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let parts = (0 ..< Int(bytes[1])).map { part in bytes[8 + part * 4 ..< 12 + part * 4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) } }
        text = (["S-1", String(authority)] + parts.map { String($0) }).joined(separator: "-")
    }

    init?(ownerOf descriptor: [UInt8]) {
        guard descriptor.count >= 20, descriptor[0] == 1, descriptor[3] & 0x80 != 0 else { return nil }
        let start = descriptor[4 ..< 8].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard (20 ..< descriptor.count).contains(start) else { return nil }
        self.init(descriptor[start...])
    }
}

#if os(Windows)
public final class WindowsFolderLock {
    private let handle: HANDLE

    private init(_ handle: HANDLE) { self.handle = handle }

    deinit { CloseHandle(handle) }

    public static func hold(_ path: String) throws -> WindowsFolderLock? {
        let access = DWORD(GENERIC_WRITE) | GENERIC_READ, sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE)
        guard let name = WindowsInstance.wide(path), let handle = CreateFileW(name, access, sharing, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil),
              handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteUnknown) }
        var info = BY_HANDLE_FILE_INFORMATION(), range = OVERLAPPED()
        guard GetFileInformationByHandle(handle, &info), info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY) == 0 else {
            CloseHandle(handle)
            throw CocoaError(.fileWriteUnknown)
        }
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY), 0, 1, 0, &range) else {
            let error = GetLastError()
            CloseHandle(handle)
            guard error == DWORD(ERROR_LOCK_VIOLATION) || error == DWORD(ERROR_IO_PENDING) else { throw CocoaError(.fileWriteUnknown) }
            return nil
        }
        return WindowsFolderLock(handle)
    }
}

public final class WindowsLinkReceiver {
    private static let clients = 8

    private enum Arrival {
        case links([String])
        case files([String])
    }

    private let name: [WCHAR], user: WindowsUserIdentifier, receive: ([String]) -> Void, receiveFiles: (([String]) -> Void)?
    private let slots = DispatchSemaphore(value: WindowsLinkReceiver.clients), lock = NSLock()
    private var stopped = false

    public init?(folder: String, receive: @escaping (_ links: [String]) -> Void, receiveFiles: ((_ files: [String]) -> Void)? = nil) {
        guard let name = WindowsInstance.pipeName(folder), let user = WindowsInstance.user else { return nil }
        (self.name, self.user, self.receive, self.receiveFiles) = (name, user, receive, receiveFiles)
        let first = Self.pipe(name, user, isFirst: true)
        Thread.detachNewThread { [self] in accept(first) }
    }

    public func stop() {
        lock.lock()
        let wasStopped = stopped
        stopped = true
        lock.unlock()
        guard !wasStopped, let handle = WindowsInstance.connect(name) else { return }
        CloseHandle(handle)
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private static func pipe(_ name: [WCHAR], _ user: WindowsUserIdentifier, isFirst: Bool) -> HANDLE? {
        var security = SECURITY_ATTRIBUTES()
        security.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        guard ConvertStringSecurityDescriptorToSecurityDescriptorW(Array("O:\(user.text)D:P(A;;GA;;;\(user.text))".utf16) + [0], DWORD(SDDL_REVISION_1), &security.lpSecurityDescriptor, nil) else { return nil }
        defer { LocalFree(security.lpSecurityDescriptor) }
        let handle = CreateNamedPipeW(name, DWORD(PIPE_ACCESS_DUPLEX) | (isFirst ? DWORD(FILE_FLAG_FIRST_PIPE_INSTANCE) : 0),
                                      DWORD(PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS),
                                      DWORD(clients + 1), 16, DWORD(PlatformLinkMessage.byteLimit), 0, &security)
        return handle == INVALID_HANDLE_VALUE ? nil : handle
    }

    private func accept(_ first: HANDLE?) {
        var next = first, isFirst = true, pause: DWORD = 10
        while !isStopped {
            guard let handle = next ?? Self.pipe(name, user, isFirst: isFirst) else {
                Sleep(pause)
                pause = min(250, pause * 2)
                continue
            }
            (next, isFirst, pause) = (nil, false, 10)
            guard !isStopped else {
                next = handle
                break
            }
            guard ConnectNamedPipe(handle, nil) || GetLastError() == DWORD(ERROR_PIPE_CONNECTED), !isStopped else {
                next = Self.pipe(name, user, isFirst: false)
                CloseHandle(handle)
                continue
            }
            slots.wait()
            next = Self.pipe(name, user, isFirst: false)
            Thread.detachNewThread { [self] in
                let arrival = serve(handle)
                DisconnectNamedPipe(handle)
                CloseHandle(handle)
                slots.signal()
                switch arrival {
                case let .links(links): receive(links)
                case let .files(files): receiveFiles?(files)
                case nil: break
                }
            }
        }
        if let next { CloseHandle(next) }
    }

    private func serve(_ handle: HANDLE) -> Arrival? {
        let bytes = WindowsInstance.message(from: handle, limit: PlatformLinkMessage.byteLimit, until: WindowsInstance.now + WindowsInstance.patience) { [self] in isStopped }
        guard let bytes, !isStopped else { return nil }
        let arrival: Arrival?
        if bytes.starts(with: Array(PlatformShareMessage.head.utf8)) {
            arrival = receiveFiles == nil ? nil : PlatformShareMessage.decode(bytes).map { Arrival.files($0) }
        } else {
            arrival = PlatformLinkMessage.decode(bytes).map { Arrival.links($0) }
        }
        guard WindowsInstance.write([arrival == nil ? 0 : 1], to: handle) else { return nil }
        let end = WindowsInstance.now + 0.5
        while WindowsInstance.now < end, !isStopped, WindowsInstance.waiting(in: handle) != nil { Sleep(5) }
        return arrival
    }
}

public enum WindowsLinkSender {
    public static func send(_ links: [String], folder: String, within seconds: Double = 3) -> Bool {
        guard let message = PlatformLinkMessage.encode(links) else { return false }
        return deliver(message, folder: folder, within: seconds)
    }

    public static func sendFiles(_ paths: [String], folder: String, within seconds: Double = 3) -> PlatformShareDelivery {
        switch PlatformShareMessage.encode(paths) {
        case let .failure(refusal): return .refused(refusal)
        case let .success(message): return deliver(message, folder: folder, within: seconds) ? .delivered : .noAnswer
        }
    }

    private static func deliver(_ message: [UInt8], folder: String, within seconds: Double) -> Bool {
        guard let name = WindowsInstance.pipeName(folder), let user = WindowsInstance.user else { return false }
        let end = WindowsInstance.now + seconds
        repeat {
            if let handle = WindowsInstance.connect(name) {
                defer { CloseHandle(handle) }
                let owner = WindowsInstance.owner(of: handle)
                guard owner == nil || owner == user else { return false }
                if owner != nil, WindowsInstance.offer(message, to: handle) {
                    return WindowsInstance.message(from: handle, limit: 1, until: WindowsInstance.now + WindowsInstance.patience * 2.5) == [1]
                }
            } else {
                let error = GetLastError()
                guard error == DWORD(ERROR_FILE_NOT_FOUND) || error == DWORD(ERROR_PIPE_BUSY) else { return false }
            }
            Sleep(20)
        } while WindowsInstance.now < end
        return false
    }
}

enum WindowsInstance {
    static let patience = 2.0
    static var now: Double { Double(GetTickCount64()) / 1000 }

    static func wide(_ path: String) -> [WCHAR]? {
        WindowsFilePath.normalizeReturnedPath(path.replacingOccurrences(of: "/", with: "\\", options: .literal)).map { path in
            Array(("\\\\?\\" + (path.hasPrefix("\\\\") ? "UNC" + path.dropFirst() : path)).utf16) + [0]
        }
    }

    static func pipeName(_ folder: String) -> [WCHAR]? {
        let sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        guard let path = wide(folder), let handle = CreateFileW(path, DWORD(FILE_READ_ATTRIBUTES), sharing, nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil),
              handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info), info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 else { return nil }
        let parts = [info.dwVolumeSerialNumber, info.nFileIndexHigh, info.nFileIndexLow].map { String($0, radix: 16) }
        return Array(("\\\\.\\pipe\\org.telegram.links." + parts.joined(separator: "-")).utf16) + [0]
    }

    static func connect(_ name: [WCHAR]) -> HANDLE? {
        let handle = CreateFileW(name, DWORD(GENERIC_WRITE) | GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(SECURITY_SQOS_PRESENT) | DWORD(SecurityIdentification.rawValue) << 16, nil)
        return handle == INVALID_HANDLE_VALUE ? nil : handle
    }

    static func owner(of handle: HANDLE) -> WindowsUserIdentifier? {
        var bytes = [UInt8](repeating: 0, count: 512), size: DWORD = 0
        guard GetKernelObjectSecurity(handle, DWORD(OWNER_SECURITY_INFORMATION), &bytes, DWORD(bytes.count), &size) else { return nil }
        return WindowsUserIdentifier(ownerOf: bytes)
    }

    static var user: WindowsUserIdentifier? {
        var token: HANDLE?, size: DWORD = 0
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return nil }
        defer { CloseHandle(token) }
        var bytes = [UInt8](repeating: 0, count: 256)
        guard GetTokenInformation(token, TokenUser, &bytes, DWORD(bytes.count), &size), Int(size) <= bytes.count else { return nil }
        return WindowsUserIdentifier(bytes[..<Int(size)].dropFirst(MemoryLayout<TOKEN_USER>.stride))
    }

    static func offer(_ message: [UInt8], to handle: HANDLE) -> Bool {
        var process: DWORD = 0, mode = DWORD(PIPE_READMODE_MESSAGE)
        guard SetNamedPipeHandleState(handle, &mode, nil, nil) else { return false }
        if GetNamedPipeServerProcessId(handle, &process) { AllowSetForegroundWindow(process) }
        return write(message, to: handle)
    }

    static func waiting(in handle: HANDLE) -> Int? {
        var available: DWORD = 0, left: DWORD = 0
        return PeekNamedPipe(handle, nil, 0, nil, &available, &left) ? Int(left) : nil
    }

    static func message(from handle: HANDLE, limit: Int, until end: Double, isStopped: () -> Bool = { false }) -> [UInt8]? {
        while let size = waiting(in: handle) {
            guard size == 0 else { return size <= limit ? read(size, from: handle) : nil }
            guard now < end, !isStopped() else { return nil }
            Sleep(5)
        }
        return nil
    }

    private static func read(_ size: Int, from handle: HANDLE) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: size), count: DWORD = 0
        return ReadFile(handle, &bytes, DWORD(size), &count, nil) && Int(count) == size ? bytes : nil
    }

    static func write(_ bytes: [UInt8], to handle: HANDLE) -> Bool {
        var count: DWORD = 0
        return WriteFile(handle, bytes, DWORD(bytes.count), &count, nil) && Int(count) == bytes.count
    }
}
#endif
