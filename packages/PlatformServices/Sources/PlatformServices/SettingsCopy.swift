import Foundation

struct SettingsCopy {
    private static let attempts = 3
    private static let retryDelay = 0.05
    let file: URL
    var lockAttempts = 10
    private let folder: URL
    private let files = PlatformRegularFiles()

    var copy: URL { folder.appendingPathComponent("settings.plist") }

    init(of file: URL) {
        self.file = file.resolvingSymlinksInPath()
        folder = self.file.deletingPathExtension().appendingPathExtension("saved")
    }

    static var ofThisApp: SettingsCopy? {
        #if canImport(Darwin)
        return nil
        #else
        let name = Bundle.main.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } ?? ProcessInfo.processInfo.processName
        return SettingsCopy(of: directory.appendingPathComponent(name + ".plist"))
        #endif
    }

    #if os(Windows)
    private static var directory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("AppData/Local") }
    #else
    private static var directory: URL {
        let environment = ProcessInfo.processInfo.environment
        func absolute(_ key: String) -> String? { environment[key].flatMap { $0.count > 1 && $0.hasPrefix("/") ? $0 : nil } }
        return URL(fileURLWithPath: absolute("XDG_CONFIG_HOME") ?? (absolute("HOME") ?? NSHomeDirectory()) + "/.config")
    }
    #endif

    func restore() -> Bool {
        guard FileManager.default.fileExists(atPath: copy.path) else { return false }
        return locked { (try? contents(isLocked: $0))?.isRestored == true }
    }

    func save(write: () -> Bool) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return !Self.isDiskFull(error) && write()
        }
        return locked { isLocked in
            do {
                if let current = try contents(isLocked: isLocked) {
                    if isLocked, let error = store(current.data, in: copy), Self.isDiskFull(error) { return false }
                } else if !FileManager.default.fileExists(atPath: file.path) {
                    files.removeFile(copy.path)
                }
            } catch {
                return false
            }
            let isSaved = write()
            if let current = try? contents(isLocked: isLocked), isSaved, isLocked { _ = store(current.data, in: copy) }
            return isSaved
        }
    }

    private func locked(_ body: (Bool) -> Bool) -> Bool {
        for _ in 0 ..< lockAttempts {
            if let result = files.withLockedDirectory(folder.path, waits: false, { body(true) }) { return result }
            Thread.sleep(forTimeInterval: Self.retryDelay)
        }
        return body(false)
    }

    private func contents(isLocked: Bool) throws -> (data: Data, isRestored: Bool)? {
        for attempt in 1 ... Self.attempts {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            do {
                let data = try Data(contentsOf: file)
                if Self.isWhole(data) { return (data, false) }
            } catch where attempt < Self.attempts {}
            if attempt < Self.attempts { Thread.sleep(forTimeInterval: Self.retryDelay) }
        }
        guard let data = try? Data(contentsOf: copy), Self.isWhole(data) else { return nil }
        if !isLocked || store(data, in: file) != nil && !files.moveFile(copy.path, replacing: file.path) { try data.write(to: file) }
        return (data, true)
    }

    private func store(_ data: Data, in destination: URL) -> Error? {
        if (try? Data(contentsOf: destination)) == data { return nil }
        guard #available(macOS 10.15.4, *) else { return CocoaError(.featureUnsupported) }
        let new = folder.appendingPathComponent("settings.new")
        do {
            try Data().write(to: new)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: new.path)
            let handle = try FileHandle(forWritingTo: new)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            return files.moveFile(new.path, replacing: destination.path) ? nil : CocoaError(.fileWriteUnknown)
        } catch {
            files.removeFile(new.path)
            return error
        }
    }

    private static func isDiskFull(_ error: Error) -> Bool {
        let cause = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        return (error as? CocoaError)?.code == .fileWriteOutOfSpace || cause?.domain == NSPOSIXErrorDomain && cause?.code == Int(EFBIG)
    }

    private static func isWhole(_ data: Data) -> Bool {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) is [String: Any]
    }
}
