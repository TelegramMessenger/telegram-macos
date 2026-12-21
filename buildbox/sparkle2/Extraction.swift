import Foundation
import Security
import CommonCrypto

@objc private protocol UpdateVersionBridge {
    func telegramCompareVersion(_ left: String, to right: String) -> Int
}

@objc(TelegramUpdateExtraction)
final class TelegramUpdateExtraction: NSObject {
    @objc(extractArchive:into:host:signature:)
    static func extract(_ archive: String, into destination: String, host: String, signature: String) -> String? {
        guard let bundle = Bundle(path: host) else {
            return "Invalid installed application"
        }
        #if DEBUG
        UpdateArchive.configureLab()
        UpdateArchive.labReport?("extraction-root " + destination)
        #endif
        let failure = UpdateArchive.extract(archive: archive, into: destination, signature: signature, host: UpdateHost(bundle: bundle))
        #if DEBUG
        if let failure {
            UpdateArchive.labReport?("rejected \(archive.hasSuffix(".delta") ? "delta" : "archive"): \(failure)")
        }
        #endif
        return failure
    }

    @objc(verifyApp:host:)
    static func verify(_ app: String, host: String) -> String? {
        guard let bundle = Bundle(path: host) else {
            return "Invalid installed application"
        }
        return UpdateArchive.verifyExtracted(updateDirectory: (app as NSString).deletingLastPathComponent, host: UpdateHost(bundle: bundle))
    }
}

private final class HelperOutput {
    private let lock = NSLock()
    private var data = Data()

    func append(_ bytes: ArraySlice<UInt8>, limit: Int) {
        lock.lock()
        defer { lock.unlock() }
        data.append(contentsOf: bytes.prefix(max(0, limit - data.count)))
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}

enum UpdateArchive {
    #if DEBUG
    static var labRequirement: String?
    static var labReport: ((String) -> Void)?
    static var labDeltaHelper: String?
    static var labHelperTimeout: TimeInterval?
    static var labReplaceDownloadedDelta: String?
    static var labTamperClone = false
    #endif

    private static let deltaSizeLimit = 256 << 20
    private static let helperTimeout: TimeInterval = 600
    private static let helperGrace: TimeInterval = 2
    private static let helperOutputLimit = 64 << 10

    private enum SigningPolicy {
        case requirement(SecRequirement)
        case validIfSigned
        case unavailable(String)
    }

    #if DEBUG
    static func configureLab() {
        let environment = ProcessInfo.processInfo.environment
        labRequirement = environment["TG_UPDATE_ARCH_LAB_REQUIREMENT"]
        labDeltaHelper = environment["TG_UPDATE_ARCH_LAB_DELTA_HELPER"]
        labHelperTimeout = environment["TG_UPDATE_ARCH_LAB_HELPER_TIMEOUT"].flatMap(TimeInterval.init)
        labReplaceDownloadedDelta = environment["TG_UPDATE_ARCH_LAB_REPLACE_DELTA"]
        labTamperClone = environment["TG_UPDATE_ARCH_LAB_TAMPER_CLONE"] == "1"
        labReport = { line in
            if let output = environment["TG_UPDATE_ARCH_LAB"] {
                let previous = (try? String(contentsOfFile: output)) ?? ""
                try? (previous + line + "\n").write(toFile: output, atomically: true, encoding: .utf8)
            }
        }
    }
    #endif

    private static func isNewer(_ version: String, than installed: String) -> Bool {
        let bridge: AnyObject? = NSClassFromString("TelegramUpdateBridge")
        return bridge?.telegramCompareVersion?(installed, to: version) == ComparisonResult.orderedAscending.rawValue
    }

    static func extract(archive: String, into destination: String, signature: String, host: UpdateHost) -> String? {
        let suffixes = [".delta", ".tar.xz", ".zip"]
        guard let suffix = suffixes.first(where: { archive.hasSuffix($0) }) else {
            return "Unsupported update archive \((archive as NSString).lastPathComponent)"
        }
        let manager = FileManager.default
        let folder = ((destination as NSString).deletingLastPathComponent as NSString).appendingPathComponent("archive-" + UUID().uuidString)
        do {
            try manager.createDirectory(atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            return "Can't create a private folder for the update archive: \(error.localizedDescription)"
        }
        defer {
            try? manager.removeItem(atPath: folder)
        }
        let owned = (folder as NSString).appendingPathComponent("update" + suffix)
        var status = stat()
        guard lstat(archive, &status) == 0, status.st_mode & S_IFMT == S_IFREG, rename(archive, owned) == 0 else {
            return "The downloaded update is not a regular file"
        }
        let descriptor = open(owned, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else {
            return "Can't open the downloaded update"
        }
        defer {
            close(descriptor)
        }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG else {
            return "The downloaded update is not a regular file"
        }
        if suffix == ".delta" {
            return extractDelta(descriptor: descriptor, owned: owned, folder: folder, destination: destination, signature: signature, host: host)
        }
        guard verified(descriptor: descriptor, signature: signature, host: host) else {
            return "The update archive's signature is not valid"
        }
        var checked = stat()
        guard lstat(owned, &checked) == 0, checked.st_dev == opened.st_dev, checked.st_ino == opened.st_ino, lseek(descriptor, 0, SEEK_SET) == 0 else {
            return "The update archive changed while its signature was checked"
        }
        guard isEmptyPrivateFolder(destination) else {
            return "The update folder is not empty or can't be made private"
        }
        let tool = suffix == ".zip" ? "/usr/bin/ditto" : "/usr/bin/tar"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = suffix == ".zip" ? ["-x", "-k", "-", destination] : ["-x", "-f", "-", "-C", destination]
        process.environment = [:]
        process.standardInput = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        do {
            try process.run()
        } catch {
            return "Can't run \(tool): \(error.localizedDescription)"
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return "Extracting the update failed with status \(process.terminationStatus)"
        }
        return verifyExtracted(updateDirectory: destination, host: host)
    }

    static func verified(descriptor: Int32, signature: String, host: UpdateHost) -> Bool {
        guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: "/dev/fd/\(descriptor)"), options: .alwaysMapped) else {
            return false
        }
        return verified(bytes, signature: signature, host: host)
    }

    static func verified(_ bytes: Data, signature: String, host: UpdateHost) -> Bool {
        guard let key = host.publicKey else {
            return false
        }
        return SignedUpdateFeed.verify(bytes, signature: signature, publicKey: key)
    }

    private static func isEmptyPrivateFolder(_ path: String) -> Bool {
        return (try? FileManager.default.contentsOfDirectory(atPath: path))?.isEmpty == true && chmod(path, 0o700) == 0
    }

    private static func readDelta(_ descriptor: Int32) -> (bytes: Data, digest: String)? {
        guard lseek(descriptor, 0, SEEK_SET) == 0 else {
            return nil
        }
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR {
                continue
            }
            guard count >= 0, bytes.count + count <= deltaSizeLimit else {
                return nil
            }
            if count == 0 {
                break
            }
            bytes.append(contentsOf: buffer[0 ..< count])
            CC_SHA256_Update(&context, buffer, CC_LONG(count))
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return (bytes, digest.map { String(format: "%02x", $0) }.joined())
    }

    private static func cloneBundle(_ source: String, to destination: String) -> Bool {
        if clonefile(source, destination, UInt32(CLONE_NOFOLLOW)) == 0 {
            return true
        }
        try? FileManager.default.removeItem(atPath: destination)
        return copyfile(source, destination, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW)) == 0
    }

    private static func extractDelta(descriptor: Int32, owned: String, folder: String, destination: String, signature: String, host: UpdateHost) -> String? {
        let manager = FileManager.default
        guard let (delta, digest) = readDelta(descriptor) else {
            return "Can't read the downloaded delta"
        }
        guard verified(delta, signature: signature, host: host) else {
            return "The update archive's signature is not valid"
        }
        #if DEBUG
        if let replacement = labReplaceDownloadedDelta {
            _ = try? manager.removeItem(atPath: owned)
            _ = try? manager.copyItem(atPath: replacement, toPath: owned)
            labReport?("replaced the downloaded delta after its check")
        }
        #endif
        let base = UpdateHost.codeDirectoryHash(host.bundle.bundleURL) ?? ""
        let name = (host.bundlePath as NSString).lastPathComponent
        let source = (folder as NSString).appendingPathComponent("source")
        let output = (folder as NSString).appendingPathComponent("output")
        for directory in [source, output] {
            guard (try? manager.createDirectory(atPath: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil else {
                return "Can't create a private folder for the delta"
            }
        }
        let clone = (source as NSString).appendingPathComponent(name)
        guard cloneBundle(host.bundlePath, to: clone) else {
            return "Can't copy the installed app"
        }
        #if DEBUG
        if labTamperClone {
            let resources = (clone as NSString).appendingPathComponent("Contents/Resources/notes.txt")
            _ = try? manager.removeItem(atPath: resources)
            _ = symlink("/etc/hosts", resources)
            labReport?("tampered the copy of the installed app")
        }
        #endif
        guard UpdateHost.codeDirectoryHash(URL(fileURLWithPath: clone)) == base else {
            return "The installed app doesn't match the delta's base"
        }
        if let problem = bundleProblem(app: clone, host: host) {
            return "The copy of the installed app: \(problem)"
        }
        guard isEmptyPrivateFolder(destination) else {
            return "The update folder is not empty or can't be made private"
        }
        if let problem = runDeltaHelper(delta: delta, digest: digest, name: name, folders: [source, output], host: host) {
            return "Applying the delta failed: \(problem)"
        }
        guard (try? manager.contentsOfDirectory(atPath: output)) == [name] else {
            return "The delta helper left something other than the patched app"
        }
        guard rename((output as NSString).appendingPathComponent(name), (destination as NSString).appendingPathComponent(name)) == 0 else {
            return "Can't move the patched app into the update folder"
        }
        return verifyExtracted(updateDirectory: destination, host: host)
    }

    private static func pipePair() -> (read: Int32, write: Int32)? {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            return nil
        }
        let raised = ends.map { fcntl($0, F_DUPFD_CLOEXEC, 10) }
        ends.forEach { close($0) }
        guard !raised.contains(where: { $0 < 0 }) else {
            raised.filter { $0 >= 0 }.forEach { close($0) }
            return nil
        }
        return (raised[0], raised[1])
    }

    private static func runDeltaHelper(delta: Data, digest: String, name: String, folders: [String], host: UpdateHost) -> String? {
        var executable = host.bundle.bundleURL.appendingPathComponent("Contents/Helpers/TelegramUpdateDelta").path
        var timeout = helperTimeout
        var environment: [String] = []
        #if DEBUG
        executable = labDeltaHelper ?? executable
        timeout = labHelperTimeout ?? timeout
        environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("TG_DELTA_LAB_") }.map { "\($0.key)=\($0.value)" }
        #endif
        guard access(executable, X_OK) == 0 else {
            return "The delta helper is missing"
        }
        let opened = folders.map { open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        defer {
            opened.filter { $0 >= 0 }.forEach { close($0) }
        }
        guard !opened.contains(where: { $0 < 0 }) else {
            return "Can't open the delta folders"
        }
        guard let channel = pipePair() else {
            return "Can't pass the delta to its helper"
        }
        _ = fcntl(channel.write, F_SETNOSIGPIPE, 1)
        var inputs = [channel.read] + opened.map { fcntl($0, F_DUPFD_CLOEXEC, 10) }
        var unfed: Int32? = channel.write
        defer {
            inputs.filter { $0 >= 0 }.forEach { close($0) }
            unfed.map { _ = close($0) }
        }
        guard !inputs.contains(where: { $0 < 0 }) else {
            return "Can't pass the delta to its helper"
        }
        guard let capture = pipePair() else {
            return "Can't capture the delta helper's output"
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer {
            posix_spawn_file_actions_destroy(&actions)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        for (target, descriptor) in zip(Int32(1)..., [capture.write, capture.write] + inputs) {
            posix_spawn_file_actions_adddup2(&actions, descriptor, target)
        }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawnattr_destroy(&attributes)
        }
        var defaults = sigset_t()
        var mask = sigset_t()
        sigfillset(&defaults)
        sigemptyset(&mask)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        let argumentStrings: [String] = [executable, "--apply", digest, name]
        let arguments = argumentStrings.map { strdup($0) } + [nil]
        let variables = environment.map { strdup($0) } + [nil]
        defer {
            (arguments + variables).forEach { free($0) }
        }
        var spawnedPid: pid_t = 0
        let spawned = posix_spawn(&spawnedPid, executable, &actions, &attributes, arguments, variables)
        close(capture.write)
        guard spawned == 0 else {
            close(capture.read)
            return "Can't start the delta helper: \(String(cString: strerror(spawned)))"
        }
        let pid = spawnedPid
        inputs.forEach { close($0) }
        inputs = []
        let fed = DispatchSemaphore(value: 0)
        let input = channel.write
        unfed = nil
        DispatchQueue.global(qos: .utility).async {
            var offset = 0
            while offset < delta.count {
                let chunk = [UInt8](delta[offset ..< min(offset + (64 << 10), delta.count)])
                let written = write(input, chunk, chunk.count)
                if written < 0 && errno == EINTR {
                    continue
                }
                if written <= 0 {
                    break
                }
                offset += written
            }
            close(input)
            fed.signal()
        }
        let output = HelperOutput()
        let drained = DispatchSemaphore(value: 0)
        let limit = helperOutputLimit
        DispatchQueue.global(qos: .utility).async {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(capture.read, &buffer, buffer.count)
                if count == 0 || (count < 0 && errno != EINTR) {
                    break
                }
                if count > 0 {
                    output.append(buffer[0 ..< count], limit: limit)
                }
            }
            close(capture.read)
            drained.signal()
        }
        let exited = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            var information = siginfo_t()
            while waitid(P_PID, id_t(pid), &information, WEXITED | WNOWAIT) < 0 && errno == EINTR {
            }
            exited.signal()
        }
        var killed: String?
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            kill(pid, SIGTERM)
            if exited.wait(timeout: .now() + helperGrace) == .timedOut {
                kill(pid, SIGKILL)
                exited.wait()
                killed = "The delta helper didn't stop and was killed"
            } else {
                killed = "The delta helper timed out"
            }
        }
        var status: Int32 = 0
        var waited: pid_t
        repeat {
            waited = waitpid(pid, &status, 0)
        } while waited < 0 && errno == EINTR
        _ = drained.wait(timeout: .now() + helperGrace)
        _ = fed.wait(timeout: .now() + helperGrace)
        let lines = output.lines
        #if DEBUG
        lines.filter { $0.hasPrefix("lab ") }.forEach { labReport?($0) }
        #endif
        if let killed {
            return killed
        }
        guard waited == pid else {
            return "Can't wait for the delta helper"
        }
        let exitedNormally = status & 0x7f == 0
        guard exitedNormally, (status >> 8) & 0xff == 0 else {
            return lines.last(where: { !$0.hasPrefix("lab ") }) ?? (exitedNormally ? "status \((status >> 8) & 0xff)" : "signal \(status & 0x7f)")
        }
        return nil
    }

    static func verifyExtracted(updateDirectory: String, host: UpdateHost) -> String? {
        guard let app = singleApp(in: updateDirectory, host: host) else {
            return "The update must contain exactly one app with this app's bundle identifier"
        }
        guard let version = Bundle(path: app)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String, !version.isEmpty,
              let installed = host.version, !installed.isEmpty,
              isNewer(version, than: installed) else {
            return "The update bundle must be newer than the installed app"
        }
        return bundleProblem(app: app, host: host)
    }

    static func bundleProblem(app: String, host: UpdateHost) -> String? {
        return structureProblem(app: app) ?? signingProblem(app: URL(fileURLWithPath: app), host: host)
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer {
            free(resolved)
        }
        return String(cString: resolved)
    }

    private static func structureProblem(app: String) -> String? {
        var status = stat()
        guard lstat((app as NSString).appendingPathComponent("Contents"), &status) == 0, status.st_mode & S_IFMT == S_IFDIR else {
            return "The update's Contents is not a folder"
        }
        guard let root = realPath(app), let enumerator = FileManager.default.enumerator(atPath: app) else {
            return "Can't read the update"
        }
        for case let relative as String in enumerator {
            let path = (app as NSString).appendingPathComponent(relative)
            guard lstat(path, &status) == 0 else {
                return "Can't read \(relative) in the update"
            }
            switch status.st_mode & S_IFMT {
            case S_IFDIR, S_IFREG:
                continue
            case S_IFLNK:
                guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path), !target.hasPrefix("/") else {
                    return "\(relative) in the update is an absolute symbolic link"
                }
                guard let resolved = realPath(path), resolved.hasPrefix(root + "/") else {
                    return "\(relative) in the update points outside it"
                }
            default:
                return "\(relative) in the update is not a file, folder or symbolic link"
            }
        }
        return nil
    }

    private static func singleApp(in directory: String, host: UpdateHost) -> String? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory), entries.count == 1, let name = entries.first, (name as NSString).pathExtension == "app" else {
            return nil
        }
        let path = (directory as NSString).appendingPathComponent(name)
        var status = stat()
        guard lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR, let identifier = host.bundle.bundleIdentifier, Bundle(path: path)?.bundleIdentifier == identifier else {
            return nil
        }
        return path
    }

    private static func signingPolicy(host: UpdateHost) -> SigningPolicy {
        #if DEBUG
        if let labRequirement {
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(labRequirement as CFString, [], &requirement) == errSecSuccess, let requirement else {
                return .unavailable("The lab code signing requirement is invalid")
            }
            return .requirement(requirement)
        }
        #endif
        var hostCode: SecStaticCode?
        var information: CFDictionary?
        guard SecStaticCodeCreateWithPath(host.bundle.bundleURL as CFURL, [], &hostCode) == errSecSuccess, let code = hostCode,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess, let signing = information as NSDictionary? else {
            return .unavailable("Can't read the installed app's code signature")
        }
        if let certificates = signing[kSecCodeInfoCertificates as String] as? [Any], !certificates.isEmpty {
            var requirement: SecRequirement?
            guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else {
                return .unavailable("Can't read the installed app's code signing requirement")
            }
            return .requirement(requirement)
        }
        let identifier = signing[kSecCodeInfoIdentifier as String]
        let flags = (signing[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if identifier != nil, flags & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            return .validIfSigned
        }
        if identifier == nil, SecStaticCodeCheckValidityWithErrors(code, [], nil, nil) == errSecCSUnsigned {
            return .validIfSigned
        }
        return .unavailable("The installed app's code signature can't be checked")
    }

    private static func signingProblem(app: URL, host: UpdateHost) -> String? {
        var appCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &appCode) == errSecSuccess, let code = appCode else {
            return "Can't read the update's code signature"
        }
        let flags = SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate))
        switch signingPolicy(host: host) {
        case let .requirement(requirement):
            let status = SecStaticCodeCheckValidityWithErrors(code, flags, requirement, nil)
            return status == errSecSuccess ? nil : "The update is not signed like the installed app (\(status))"
        case .validIfSigned:
            let status = SecStaticCodeCheckValidityWithErrors(code, flags, nil, nil)
            return status == errSecSuccess || status == errSecCSUnsigned ? nil : "The update's code signature is not valid (\(status))"
        case let .unavailable(reason):
            return reason
        }
    }
}
