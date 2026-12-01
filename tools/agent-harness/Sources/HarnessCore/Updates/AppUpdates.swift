import CommonCrypto
import CryptoKit
import Foundation
import Security

public struct HarnessAppcastItem: Equatable {
    public let build: Int
    public let version: String
    public let signature: String
    public let length: Int64
    public let url: String
    public let internalUrl: String?
    public let minimumSystemVersion: String?
    public let notes: String
    public let critical: Bool
    public var edSignature: String? = nil

    public var json: [String: Any] {
        var json: [String: Any] = ["build": build, "version": version, "length": length, "url": url, "notes": notes, "critical": critical]
        if let internalUrl {
            json["internalUrl"] = internalUrl
        }
        if let minimumSystemVersion {
            json["minimumSystemVersion"] = minimumSystemVersion
        }
        return json
    }

    public var title: String {
        return "\(version) (\(build))"
    }

    public static func parse(_ data: Data) -> [HarnessAppcastItem] {
        let reader = HarnessAppcastReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else {
            return []
        }
        return reader.items
    }

    public static func newest(_ items: [HarnessAppcastItem], after build: Int, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> HarnessAppcastItem? {
        return items.filter { $0.build > build && supports(system, minimum: $0.minimumSystemVersion) }.max { $0.build < $1.build }
    }

    static func supports(_ system: OperatingSystemVersion, minimum: String?) -> Bool {
        guard let minimum, !minimum.isEmpty else {
            return true
        }
        let parts = minimum.split(separator: ".").map { Int($0) ?? 0 }
        let needed = OperatingSystemVersion(majorVersion: parts.first ?? 0, minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: parts.count > 2 ? parts[2] : 0)
        if system.majorVersion != needed.majorVersion {
            return system.majorVersion > needed.majorVersion
        }
        if system.minorVersion != needed.minorVersion {
            return system.minorVersion > needed.minorVersion
        }
        return system.patchVersion >= needed.patchVersion
    }
}

extension HarnessAppcastItem {
    init?(json: [String: Any]) {
        guard let build = (json["build"] as? NSNumber)?.intValue, let version = json["version"] as? String, let url = json["url"] as? String else {
            return nil
        }
        self.init(build: build, version: version, signature: "", length: (json["length"] as? NSNumber)?.int64Value ?? 0, url: url, internalUrl: json["internalUrl"] as? String, minimumSystemVersion: json["minimumSystemVersion"] as? String, notes: json["notes"] as? String ?? "", critical: json["critical"] as? Bool ?? false)
    }
}

private final class HarnessAppcastReader: NSObject, XMLParserDelegate {
    var items: [HarnessAppcastItem] = []
    private var inItem = false
    private var element = ""
    private var text = ""
    private var notes = ""
    private var minimum: String?
    private var enclosure: [String: String]?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        element = elementName
        text = ""
        switch elementName {
        case "item":
            inItem = true
            notes = ""
            minimum = nil
            enclosure = nil
        case "enclosure" where inItem:
            enclosure = attributeDict
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inItem else {
            return
        }
        switch elementName {
        case "description":
            notes = text
        case "sparkle:minimumSystemVersion", "minimumSystemVersion":
            minimum = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "item":
            inItem = false
            if let enclosure, enclosure["forbidden"] != "true", let build = enclosure["sparkle:version"].flatMap({ Int($0) }), let signature = enclosure["sparkle:dsaSignature"], !signature.isEmpty, let url = enclosure["url"] {
                let notes = self.notes.replacingOccurrences(of: "<br>", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                items.append(HarnessAppcastItem(build: build, version: enclosure["sparkle:shortVersionString"] ?? String(build), signature: signature, length: Int64(enclosure["length"] ?? "") ?? 0, url: url, internalUrl: enclosure["internalUrl"], minimumSystemVersion: minimum, notes: notes, critical: enclosure["critical"] == "true", edSignature: enclosure["sparkle:edSignature"].flatMap { $0.isEmpty ? nil : $0 }))
            }
        default:
            break
        }
        text = ""
    }
}

public enum HarnessUpdateVerifier {
    public static let teamIdentifier = "6N38VWS5BX"
    public static let openssl = "/usr/bin/openssl"

    public static func sha1(_ url: URL) -> Data? {
        guard let stream = InputStream(url: url) else {
            return nil
        }
        stream.open()
        defer { stream.close() }
        var context = CC_SHA1_CTX()
        CC_SHA1_Init(&context)
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read < 0 {
                return nil
            }
            if read == 0 {
                break
            }
            CC_SHA1_Update(&context, buffer, CC_LONG(read))
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        CC_SHA1_Final(&digest, &context)
        return Data(digest)
    }

    public static func edKey(at url: URL?) -> Data? {
        guard let url else {
            return nil
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8), let key = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), key.count == 32 else {
            return Data()
        }
        return key
    }

    public static func verifyEd25519(archive: URL, signature: String, publicKey: Data) -> Bool {
        guard let signatureData = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)), signatureData.count == 64, let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey), let contents = try? Data(contentsOf: archive, options: .mappedIfSafe) else {
            return false
        }
        return key.isValidSignature(signatureData, for: contents)
    }

    public static func verifyDSA(archive: URL, signature: String, publicKey: URL) -> Bool {
        guard let signatureData = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines), options: .ignoreUnknownCharacters), !signatureData.isEmpty, let digest = sha1(archive) else {
            return false
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("teleharness-verify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try digest.write(to: folder.appendingPathComponent("digest"))
            try signatureData.write(to: folder.appendingPathComponent("signature"))
        } catch {
            return false
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: openssl)
        process.arguments = ["dgst", "-sha1", "-verify", publicKey.path, "-signature", folder.appendingPathComponent("signature").path, folder.appendingPathComponent("digest").path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return process.terminationStatus == 0 && text.contains("Verified OK")
    }

    public static func verifyCode(app: URL, bundleIdentifier: String, team: String = teamIdentifier) -> Result<Void, HarnessFailure> {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            return .failure(HarnessFailure("The update isn't a signed app."))
        }
        var requirement: SecRequirement?
        let text = "anchor apple generic and identifier \"\(bundleIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return .failure(HarnessFailure("The update's signature requirement couldn't be built."))
        }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), requirement)
        guard status == errSecSuccess else {
            return .failure(HarnessFailure("The update isn't signed by Telegram (\(status))."))
        }
        return .success(())
    }

    public static func currentTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let dictionary = info as? [String: Any] else {
            return nil
        }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

public final class AppUpdates {
    public static let checkEvent = "harness_update_check"
    public static let checkInterval: TimeInterval = 6 * 60 * 60

    public enum State: Equatable {
        case idle
        case available(HarnessAppcastItem)
        case verifying(HarnessAppcastItem)
        case ready(HarnessAppcastItem, URL)
        case installing(HarnessAppcastItem)
        case failed(HarnessAppcastItem?, String)

        public var name: String {
            switch self {
            case .idle:
                return "idle"
            case .available:
                return "available"
            case .verifying:
                return "verifying"
            case .ready:
                return "ready"
            case .installing:
                return "installing"
            case .failed:
                return "failed"
            }
        }

        public var item: HarnessAppcastItem? {
            switch self {
            case .idle:
                return nil
            case let .available(item), let .verifying(item), let .ready(item, _), let .installing(item):
                return item
            case let .failed(item, _):
                return item
            }
        }
    }

    public struct Settings: Codable, Equatable {
        public var autoInstall: Bool = true
    }

    public struct Download: Equatable {
        public let current: Int64
        public let total: Int64

        public var fraction: Double {
            return total > 0 ? min(1, max(0, Double(current) / Double(total))) : 0
        }
    }

    public static let recheckWhileWaiting: TimeInterval = 5 * 60
    public static let recheckAfterFailure: TimeInterval = 15 * 60
    public static let backgroundTaskWait: TimeInterval = 10 * 60

    public let currentBuild: Int
    public let currentVersion: String
    public let bundleIdentifier: String
    private let directory: URL
    private let publicKey: URL?
    private let edPublicKey: Data?
    private let journal: Journal?
    private let verifyCode: (URL, String) -> Result<Void, HarnessFailure>
    private let unzip: (URL, URL) -> Bool
    private let lock = NSLock()
    private var stateValue: State = .idle
    private var stateSinceValue = Date()
    private var downloadValue: Download?
    private var activityValue = Date()
    private var lastRecheckValue: Date?
    private var installBlocked = false
    private var attemptsExhausted: Int?
    private var settingsValue: Settings
    private var lastCheckValue: Date?
    public var onChange: (() -> Void)?
    public var onReady: ((HarnessAppcastItem, URL) -> Void)?
    public var onCheckRequested: (() -> Void)?

    public init(currentBuild: Int, currentVersion: String, bundleIdentifier: String, directory: URL, publicKey: URL?, edPublicKey: Data? = nil, journal: Journal?, verifyCode: @escaping (URL, String) -> Result<Void, HarnessFailure> = { app, identifier in HarnessUpdateVerifier.verifyCode(app: app, bundleIdentifier: identifier) }, unzip: @escaping (URL, URL) -> Bool = AppUpdates.ditto) {
        self.currentBuild = currentBuild
        self.currentVersion = currentVersion
        self.bundleIdentifier = bundleIdentifier
        self.directory = directory
        self.publicKey = publicKey
        self.edPublicKey = edPublicKey
        self.journal = journal
        self.verifyCode = verifyCode
        self.unzip = unzip
        if let data = try? Data(contentsOf: directory.appendingPathComponent("settings.json")), let settings = try? JSONDecoder().decode(Settings.self, from: data) {
            settingsValue = settings
        } else {
            settingsValue = Settings()
        }
    }

    public static func forMainBundle(directory: URL, journal: Journal?) -> AppUpdates? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let identifier = Bundle.main.bundleIdentifier, let build = (info["CFBundleVersion"] as? String).flatMap({ Int($0) }), build > 1, HarnessUpdateVerifier.currentTeam() == HarnessUpdateVerifier.teamIdentifier else {
            return nil
        }
        return AppUpdates(currentBuild: build, currentVersion: info["CFBundleShortVersionString"] as? String ?? "1.0", bundleIdentifier: identifier, directory: directory, publicKey: Bundle.main.url(forResource: "dsa_pub", withExtension: "pem"), edPublicKey: HarnessUpdateVerifier.edKey(at: Bundle.main.url(forResource: "ed25519_pub", withExtension: "txt")), journal: journal)
    }

    public var state: State {
        lock.lock()
        defer { lock.unlock() }
        return stateValue
    }

    public var autoInstall: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return settingsValue.autoInstall
        }
        set {
            lock.lock()
            settingsValue.autoInstall = newValue
            let settings = settingsValue
            lock.unlock()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(settings).write(to: directory.appendingPathComponent("settings.json"), options: .atomic)
            onChange?()
        }
    }

    public var lastCheck: Date? {
        lock.lock()
        defer { lock.unlock() }
        return lastCheckValue
    }

    public var stateSince: Date {
        lock.lock()
        defer { lock.unlock() }
        return stateSinceValue
    }

    public var download: Download? {
        lock.lock()
        defer { lock.unlock() }
        return downloadValue
    }

    static let maxInstallAttempts = 2

    private var attemptsURL: URL {
        return directory.appendingPathComponent("install-attempts.json")
    }

    private func installAttempts(build: Int) -> Int {
        guard let data = try? Data(contentsOf: attemptsURL), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], (object["build"] as? NSNumber)?.intValue == build else {
            return 0
        }
        return (object["count"] as? NSNumber)?.intValue ?? 0
    }

    private func noteInstallAttempt(build: Int) {
        let count = installAttempts(build: build) + 1
        if let data = try? JSONSerialization.data(withJSONObject: ["build": build, "count": count]) {
            try? data.write(to: attemptsURL, options: .atomic)
        }
    }

    private var readyURL: URL {
        return directory.appendingPathComponent("ready.json")
    }

    private func set(_ state: State, now: Date = Date()) {
        lock.lock()
        applyLocked(state, now: now)
        lock.unlock()
        onChange?()
    }

    private func set(_ state: State, ifVerifying item: HarnessAppcastItem) -> Bool {
        lock.lock()
        guard case let .verifying(current) = stateValue, current == item else {
            lock.unlock()
            return false
        }
        applyLocked(state, now: Date())
        lock.unlock()
        onChange?()
        return true
    }

    private func applyLocked(_ state: State, now: Date) {
        if stateValue != state {
            stateSinceValue = now
            activityValue = now
        }
        var keepsDownload = false
        if case let .available(new) = state, case let .available(old) = stateValue {
            keepsDownload = new == old
        }
        if !keepsDownload {
            downloadValue = nil
        }
        stateValue = state
    }

    public func downloadProgress(build: Int, current: Int64, total: Int64, now: Date = Date()) -> Bool {
        lock.lock()
        guard case let .available(item) = stateValue, item.build == build else {
            lock.unlock()
            return false
        }
        let first = downloadValue == nil
        downloadValue = Download(current: max(0, current), total: max(0, total))
        activityValue = now
        lock.unlock()
        if first {
            journal?.log("update", "Telegram is downloading Dictator \(item.title)")
        }
        onChange?()
        return true
    }

    public func downloadFailed(build: Int, message: String) -> Bool {
        guard case let .available(item) = state, item.build == build else {
            return false
        }
        journal?.log("update", "Telegram couldn't download Dictator \(item.title): \(message)")
        set(.failed(item, "Telegram couldn't download it: \(message). Trying again soon.")) //TODOLANG
        return true
    }

    public func recheckIfStalled(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wait: TimeInterval
        switch stateValue {
        case .available:
            wait = AppUpdates.recheckWhileWaiting
        case .failed(.some, _) where !installBlocked:
            wait = AppUpdates.recheckAfterFailure
        default:
            return false
        }
        let since = max(activityValue, lastRecheckValue ?? .distantPast)
        guard now.timeIntervalSince(since) >= wait else {
            return false
        }
        lastRecheckValue = now
        return true
    }

    public func requestCheck() {
        guard let onCheckRequested else {
            return
        }
        DispatchQueue.global(qos: .utility).async {
            onCheckRequested()
        }
    }

    public func appcast(_ data: Data) -> HarnessAppcastItem? {
        lock.lock()
        lastCheckValue = Date()
        let current = stateValue
        lock.unlock()
        let items = HarnessAppcastItem.parse(data).filter { edPublicKey == nil || $0.edSignature != nil }
        guard let item = HarnessAppcastItem.newest(items, after: currentBuild) else {
            if case .available = current {
                set(.idle)
            } else {
                onChange?()
            }
            return nil
        }
        lock.lock()
        let exhausted = attemptsExhausted
        lock.unlock()
        switch current {
        case let .ready(ready, _) where ready.build >= item.build:
            return nil
        case .failed where (exhausted ?? 0) >= item.build:
            onChange?()
            return nil
        case let .verifying(verifying) where verifying.build >= item.build:
            return nil
        case let .installing(installing) where installing.build >= item.build:
            return nil
        default:
            break
        }
        if installAttempts(build: item.build) >= AppUpdates.maxInstallAttempts {
            blockAfterAttempts(item)
            return nil
        }
        if case let .available(offered) = current, offered == item {
            onChange?()
            return item
        }
        if current.item?.build != item.build {
            lock.lock()
            installBlocked = false
            lock.unlock()
        }
        journal?.log("update", "Dictator \(item.title) is available (this is \(currentVersion) (\(currentBuild)))")
        set(.available(item))
        return item
    }

    public func archive(at path: URL, build: Int) -> Result<HarnessAppcastItem, HarnessFailure> {
        guard let item = state.item, item.build == build else {
            return .failure(HarnessFailure("No update \(build) was offered."))
        }
        guard let publicKey else {
            return fail(item, "This copy of Dictator has no update key, so it can't check updates.")
        }
        set(.verifying(item))
        let folder = directory.appendingPathComponent(String(build), isDirectory: true)
        let archive = folder.appendingPathComponent("Teleharness.app.zip")
        let unpacked = folder.appendingPathComponent("unpacked", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        do {
            try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: path, to: archive)
        } catch {
            return failVerifying(item, "The update couldn't be copied: \(error.localizedDescription)")
        }
        guard HarnessUpdateVerifier.verifyDSA(archive: archive, signature: item.signature, publicKey: publicKey) else {
            try? FileManager.default.removeItem(at: folder)
            return failVerifying(item, "The update's signature doesn't match. It was not installed.")
        }
        if let edPublicKey, !HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: item.edSignature ?? "", publicKey: edPublicKey) {
            try? FileManager.default.removeItem(at: folder)
            return failVerifying(item, "The update's signature doesn't match. It was not installed.")
        }
        guard unzip(archive, unpacked) else {
            try? FileManager.default.removeItem(at: folder)
            return failVerifying(item, "The update couldn't be unpacked.")
        }
        guard let app = (try? FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == "app" }) else {
            try? FileManager.default.removeItem(at: folder)
            return failVerifying(item, "The update has no app inside.")
        }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        guard info["CFBundleIdentifier"] as? String == bundleIdentifier, (info["CFBundleVersion"] as? String).flatMap({ Int($0) }) == item.build else {
            try? FileManager.default.removeItem(at: folder)
            return failVerifying(item, "The update is a different app or version than announced.")
        }
        if case let .failure(error) = verifyCode(app, bundleIdentifier) {
            try? FileManager.default.removeItem(at: folder)
            return failVerifying(item, error.message)
        }
        try? FileManager.default.removeItem(at: archive)
        guard set(.ready(item, app), ifVerifying: item) else {
            try? FileManager.default.removeItem(at: folder)
            journal?.log("update", "Dictator \(item.title) was checked, but a newer update was offered meanwhile; dropped it")
            return .failure(HarnessFailure("A newer update was offered while this one was checked.")) //TODOLANG
        }
        journal?.log("update", "Dictator \(item.title) is verified and ready to install")
        var saved = item.json
        saved["app"] = app.path
        if let data = try? JSONSerialization.data(withJSONObject: saved) {
            try? data.write(to: readyURL, options: .atomic)
        }
        onReady?(item, app)
        return .success(item)
    }

    public func markInstalling() -> (HarnessAppcastItem, URL)? {
        guard case let .ready(item, app) = state else {
            return nil
        }
        guard installAttempts(build: item.build) < AppUpdates.maxInstallAttempts else {
            blockAfterAttempts(item)
            return nil
        }
        noteInstallAttempt(build: item.build)
        set(.installing(item))
        return (item, app)
    }

    public func installLocation(of running: URL, original: (URL) -> URL? = AppTranslocation.original) -> URL? {
        guard AppTranslocation.isTranslocated(running) else {
            return running
        }
        guard let source = original(running) else {
            journal?.log("update", "Dictator runs from a translocated copy and its original place couldn't be found")
            return nil
        }
        let info = NSDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        guard info["CFBundleIdentifier"] as? String == bundleIdentifier, (info["CFBundleVersion"] as? String).flatMap({ Int($0) }) == currentBuild else {
            journal?.log("update", "Dictator runs from a translocated copy of \(source.path), which is no longer this build")
            return nil
        }
        journal?.log("update", "Dictator runs from a translocated copy of \(source.path); the update goes there")
        return source
    }

    public func installFailed(_ message: String) {
        let item = state.item
        journal?.log("update", "installing Dictator \(item?.title ?? "") failed: \(message)")
        lock.lock()
        installBlocked = true
        lock.unlock()
        set(.failed(item, message))
    }

    public func restoreReady() {
        let manager = FileManager.default
        for name in (try? manager.contentsOfDirectory(atPath: directory.path)) ?? [] {
            if let build = Int(name), build <= currentBuild {
                try? manager.removeItem(at: directory.appendingPathComponent(name, isDirectory: true))
            }
        }
        if let data = try? Data(contentsOf: attemptsURL), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let build = (object["build"] as? NSNumber)?.intValue, build <= currentBuild {
            try? manager.removeItem(at: attemptsURL)
        }
        guard let data = try? Data(contentsOf: readyURL) else {
            return
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let item = HarnessAppcastItem(json: object), item.build > currentBuild, let path = object["app"] as? String, manager.fileExists(atPath: path) else {
            try? manager.removeItem(at: readyURL)
            return
        }
        let app = URL(fileURLWithPath: path, isDirectory: true)
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        guard info["CFBundleIdentifier"] as? String == bundleIdentifier, (info["CFBundleVersion"] as? String).flatMap({ Int($0) }) == item.build, case .success = verifyCode(app, bundleIdentifier) else {
            try? manager.removeItem(at: readyURL)
            return
        }
        guard state == .idle else {
            return
        }
        let attempts = installAttempts(build: item.build)
        if attempts >= AppUpdates.maxInstallAttempts {
            journal?.log("update", "Dictator \(item.title) didn't install after \(attempts) tries; not trying again on its own")
            lock.lock()
            installBlocked = true
            attemptsExhausted = item.build
            lock.unlock()
            set(.failed(item, "Dictator couldn't replace itself with \(item.title) after \(attempts) tries. Download it again and move it to Applications.")) //TODOLANG
            return
        }
        journal?.log("update", "Dictator \(item.title) was downloaded before the restart and is ready to install")
        set(.ready(item, app))
        onReady?(item, app)
    }

    private func blockAfterAttempts(_ item: HarnessAppcastItem) {
        let attempts = installAttempts(build: item.build)
        lock.lock()
        let known = attemptsExhausted == item.build
        installBlocked = true
        attemptsExhausted = item.build
        lock.unlock()
        guard !known else {
            onChange?()
            return
        }
        journal?.log("update", "Dictator \(item.title) didn't install after \(attempts) tries; not trying again on its own")
        set(.failed(item, "Dictator couldn't replace itself with \(item.title) after \(attempts) tries. Download it again and move it to Applications.")) //TODOLANG
    }

    private func failVerifying(_ item: HarnessAppcastItem, _ message: String) -> Result<HarnessAppcastItem, HarnessFailure> {
        journal?.log("update", "Dictator \(item.title): \(message)")
        if !set(.failed(item, message), ifVerifying: item) {
            journal?.log("update", "Dictator \(item.title): a newer update was offered meanwhile, so this failure isn't shown")
        }
        return .failure(HarnessFailure(message))
    }

    private func fail(_ item: HarnessAppcastItem, _ message: String) -> Result<HarnessAppcastItem, HarnessFailure> {
        journal?.log("update", "Dictator \(item.title): \(message)")
        set(.failed(item, message))
        return .failure(HarnessFailure(message))
    }

    public var status: [String: Any] {
        let state = self.state
        var json: [String: Any] = ["build": currentBuild, "version": currentVersion, "state": state.name, "autoInstall": autoInstall]
        if let item = state.item {
            json["update"] = item.json
        }
        if let download {
            json["download"] = ["current": download.current, "total": download.total]
        }
        if case let .failed(_, message) = state {
            json["error"] = message
        }
        if let lastCheck {
            json["lastCheck"] = Int(lastCheck.timeIntervalSince1970)
        }
        return json
    }

    public static func ditto(_ archive: URL, _ destination: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, destination.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    public static func swapScript(pid: Int32, current: URL, staged: URL) -> String {
        func quoted(_ path: String) -> String {
            return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let currentPath = quoted(current.path)
        let backupPath = quoted(current.path + ".previous")
        let stagedPath = quoted(staged.path)
        return """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        xattr -dr com.apple.quarantine \(stagedPath) 2>/dev/null
        rm -rf \(backupPath)
        if mv \(currentPath) \(backupPath); then
          if mv \(stagedPath) \(currentPath); then
            rm -rf \(backupPath)
          else
            rm -rf \(currentPath)
            mv \(backupPath) \(currentPath)
          fi
        fi
        open \(currentPath)
        """
    }
}
