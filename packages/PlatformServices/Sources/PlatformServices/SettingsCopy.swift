import Foundation

struct SettingsCopy {
    private static let attempts = 3
    private static let retryDelay = 0.05
    let file: URL
    private let foundationFile: URL?
    var usesFoundation: Bool { foundationFile == file }
    var lockAttempts = 10
    private let folder: URL
    private let isLinked: Bool
    private let files = PlatformRegularFiles()

    var copy: URL { folder.appendingPathComponent("settings.plist") }

    init(of file: URL, foundationFile: URL? = nil) {
        isLinked = [file, foundationFile].contains { $0.map(PlatformFiles.kind) == .other }
        self.foundationFile = foundationFile?.resolvingSymlinksInPath()
        self.file = file.resolvingSymlinksInPath()
        folder = self.file.deletingPathExtension().appendingPathExtension("saved")
    }

    static var ofThisApp: SettingsCopy? {
        #if canImport(Darwin)
        return nil
        #else
        let name = Bundle.main.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } ?? ProcessInfo.processInfo.processName
        let location = directory
        return SettingsCopy(of: location.url.appendingPathComponent(name + ".plist"), foundationFile: location.foundation.appendingPathComponent(name + ".plist"))
        #endif
    }

    func values() throws -> [String: Any] {
        try files.withContents(of: file) { data in
            guard let data else { return [:] }
            guard let values = Self.values(data) else { throw CocoaError(.fileReadCorruptFile) }
            return values
        }
    }

    var hasLegacyFile: Bool {
        guard let foundationFile, !usesFoundation else { return false }
        return FileManager.default.fileExists(atPath: foundationFile.path)
    }

    func prefersLegacyFile(for domain: [String: Any]) -> Bool {
        guard let foundationFile, !usesFoundation,
              let source = try? FileManager.default.attributesOfItem(atPath: foundationFile.path)[.modificationDate] as? Date,
              let target = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date,
              source > target else { return false }
        return !domain.isEmpty || (try? Data(contentsOf: foundationFile)).flatMap(Self.values)?.isEmpty == true
    }

    func write(_ values: [String: Any]) -> Bool {
        do {
            if values.isEmpty && !hasLegacyFile {
                files.removeFile(file.path)
                return !FileManager.default.fileExists(atPath: file.path)
            }
            let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
            return store(data, in: file) == nil
        } catch {
            return false
        }
    }

    #if os(Windows)
    private static var directory: (url: URL, foundation: URL) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let local = home.appendingPathComponent("AppData/Local")
        let environment = ProcessInfo.processInfo.environment
        let path = environment.first { $0.key.uppercased() == "LOCALAPPDATA" }?.value
        let url = path.flatMap { ($0 as NSString).isAbsolutePath ? URL(fileURLWithPath: $0) : nil } ?? local
        let drive = environment.first { $0.key.uppercased() == "SYSTEMDRIVE" }?.value ?? "C:"
        let standard = URL(fileURLWithPath: drive + "/Users").appendingPathComponent(NSUserName()).appendingPathComponent("AppData/Local")
        return (url, url.path.caseInsensitiveCompare(standard.path) == .orderedSame ? url : standard)
    }
    #else
    private static var directory: (url: URL, foundation: URL) {
        let environment = ProcessInfo.processInfo.environment
        func absolute(_ key: String) -> String? { environment[key].flatMap { $0.count > 1 && $0.hasPrefix("/") ? $0 : nil } }
        let url = URL(fileURLWithPath: absolute("XDG_CONFIG_HOME") ?? (absolute("HOME") ?? NSHomeDirectory()) + "/.config")
        return (url, url)
    }
    #endif

    func restore(requiresLock: Bool = false) -> Bool {
        if requiresLock {
            guard FileManager.default.fileExists(atPath: copy.path) else { return false }
            return locked { $0 && (try? contents(isLocked: true))?.isRestored == true }
        }
        let wasReadable = (try? Data(contentsOf: file)) != nil
        func mustReadAgain(isLocked: Bool) -> Bool { (try? contents(isLocked: isLocked)).map { $0.isRestored || !wasReadable } ?? false }
        return FileManager.default.fileExists(atPath: copy.path) ? locked(mustReadAgain) : mustReadAgain(isLocked: false)
    }

    func remove() -> Bool {
        guard !isLinked else { return false }
        var owned = [file] + (foundationFile.map { [$0] } ?? [])
        if PlatformFiles.kind(folder) == .directory {
            owned += [copy, folder.appendingPathComponent("settings.new")]
            #if os(Windows)
            owned.append(folder.appendingPathComponent(".lock"))
            #endif
        }
        for item in owned where PlatformFiles.kind(item) == .file { PlatformFiles.remove(item) }
        PlatformFiles.removeDirectory(folder)
        return !owned.contains(where: PlatformFiles.exists)
    }

    func save(requiresLock: Bool = false, write: () -> Bool) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return !requiresLock && !Self.isDiskFull(error) && (try? files.withContents(of: file) { _ in write() }) == true
        }
        return locked { isLocked in
            guard isLocked || !requiresLock else { return false }
            let isSaved: Bool
            do {
                if let current = try contents(isLocked: isLocked), isLocked, let error = store(current.data, in: copy), Self.isDiskFull(error) { return false }
                if requiresLock {
                    isSaved = write()
                } else {
                    isSaved = try files.withContents(of: file) { data in
                        if data == nil { files.removeFile(copy.path) }
                        return write()
                    }
                }
            } catch {
                return false
            }
            if requiresLock, isSaved, !FileManager.default.fileExists(atPath: file.path) { files.removeFile(copy.path) }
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
            guard let data = try files.withContents(of: file, { $0 }) else { return nil }
            if Self.values(data) != nil { return (data, false) }
            if attempt < Self.attempts { Thread.sleep(forTimeInterval: Self.retryDelay) }
        }
        guard let data = try files.withContents(of: copy, { $0 }), Self.values(data) != nil else { return nil }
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
            if files.moveFile(new.path, replacing: destination.path) { return nil }
            throw CocoaError(.fileWriteUnknown)
        } catch {
            files.removeFile(new.path)
            return error
        }
    }

    private static func isDiskFull(_ error: Error) -> Bool {
        let cause = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        return (error as? CocoaError)?.code == .fileWriteOutOfSpace || cause?.domain == NSPOSIXErrorDomain && cause?.code == Int(EFBIG)
    }

    private static func values(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }
}
