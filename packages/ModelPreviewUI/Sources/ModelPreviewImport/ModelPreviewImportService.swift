import Foundation
import Security
import ModelPreviewCore

public final class ModelPreviewImportService: NSObject, NSXPCListenerDelegate, ModelPreviewServiceProtocol {

    private static let admission = ModelPreviewAdmission()
    private let connectionsLock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private let queue = DispatchQueue(label: "org.telegram.modelpreview.import")
    private let watchdogQueue = DispatchQueue(label: "org.telegram.modelpreview.watchdog")
    private let timeout: TimeInterval
    private let limits: ModelPreviewLimits
    private let workDirectory: URL

    public init(timeout: TimeInterval = ModelPreviewServiceInterface.serviceTimeout, limits: ModelPreviewLimits = .standard) {
        self.timeout = timeout
        self.limits = limits
        self.workDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("model-preview-import", isDirectory: true)
        super.init()
        try? FileManager.default.removeItem(at: workDirectory)
    }

    public static func run(timeout: TimeInterval = ModelPreviewServiceInterface.serviceTimeout) -> Never {
        let service = ModelPreviewImportService(timeout: timeout)
        let listener = NSXPCListener.service()
        listener.delegate = service
        listener.resume()
        exit(EXIT_FAILURE)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connectionsLock.lock()
        guard connections.count < 16 else { connectionsLock.unlock(); return false }
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connectionsLock.unlock()
        connection.invalidationHandler = { [weak self] in
            guard let self else { return }
            self.connectionsLock.lock()
            self.connections.removeValue(forKey: key)
            self.connectionsLock.unlock()
        }
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.exportedInterface = ModelPreviewServiceInterface.make()
        connection.exportedObject = self
        connection.resume()
        return true
    }

    public func ping(reply: @escaping () -> Void) { queue.async(execute: reply) }

    public func importModel(_ file: FileHandle, fileExtension: String, reply: @escaping (Data?, String?) -> Void) {
        guard let ticket = Self.admission.take() else {
            file.closeFile()
            reply(nil, "busy")
            return
        }
        let watchdog = DispatchWorkItem { exit(EXIT_FAILURE) }
        watchdogQueue.asyncAfter(deadline: .now() + timeout, execute: watchdog)
        guard fileExtension.utf8.count <= 16, ModelPreviewFileDescriptor.acceptable(file.fileDescriptor, maximumSize: limits.maxFileSize) else {
            watchdog.cancel()
            file.closeFile()
            ticket.finish()
            reply(nil, "invalid input descriptor")
            return
        }
        queue.async {
            defer { watchdog.cancel(); ticket.finish() }
            let result = self.perform(file, fileExtension: fileExtension)
            file.closeFile()
            switch result {
            case let .success(data):
                reply(data, nil)
            case let .failure(error):
                reply(nil, "\(error)")
            }
        }
    }

    private func perform(_ file: FileHandle, fileExtension: String) -> Result<Data, ModelPreviewImportError> {
        guard ModelPreviewSandbox.isSandboxed else {
            return .failure(.notSandboxed)
        }
        let ext = fileExtension.lowercased()
        guard ModelPreviewFormat.supportedExtensions.contains(ext) else {
            return .failure(.unsupportedFormat)
        }
        let directory = workDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let url = directory.appendingPathComponent("model").appendingPathExtension(ext)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
            try copy(file, to: url)
        } catch let error as ModelPreviewImportError {
            return .failure(error)
        } catch {
            return .failure(.failed)
        }

        do {
            let payload = try autoreleasepool {
                try ModelPreviewImporter.importPayload(url: url, limits: limits)
            }
            let data = payload.encoded()
            guard data.count <= ModelPreviewServiceInterface.maximumReplyBytesPerRequest else { return .failure(.tooComplex) }
            return .success(data)
        } catch let error as ModelPreviewImportError {
            return .failure(error)
        } catch {
            return .failure(.failed)
        }
    }

    private func copy(_ file: FileHandle, to url: URL) throws {
        guard ModelPreviewFileDescriptor.acceptable(file.fileDescriptor, maximumSize: limits.maxFileSize) else {
            throw ModelPreviewImportError.failed
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil), let output = FileHandle(forWritingAtPath: url.path) else {
            throw ModelPreviewImportError.failed
        }
        defer {
            output.closeFile()
        }
        file.seek(toFileOffset: 0)
        var total: Int64 = 0
        while true {
            let chunk = file.readData(ofLength: 1 << 20)
            if chunk.isEmpty {
                break
            }
            total += Int64(chunk.count)
            guard total <= limits.maxFileSize else {
                throw ModelPreviewImportError.tooLarge
            }
            output.write(chunk)
        }
    }
}

public enum ModelPreviewSandbox {
    public static let isSandboxed: Bool = {
        return hasSandboxEntitlement && hasContainer && !canListUserHome
    }()

    static var hasSandboxEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) else {
            return false
        }
        return (value as? Bool) == true
    }

    static var hasContainer: Bool {
        return ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    static var canListUserHome: Bool {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else {
            return true
        }
        guard let directory = opendir(home) else {
            return false
        }
        closedir(directory)
        return true
    }
}
