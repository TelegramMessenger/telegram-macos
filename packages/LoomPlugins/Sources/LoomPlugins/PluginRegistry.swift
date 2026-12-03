import Darwin
import Foundation
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegram
import LoomUI

public struct LoomPluginScheduledNotification: Codable, Equatable {
    public let id: String
    public let fireAt: Int
    public let title: String
    public let body: String?

    public init(id: String, fireAt: Int, title: String, body: String? = nil) {
        self.id = id
        self.fireAt = fireAt
        self.title = title
        self.body = body
    }
}

public struct LoomPluginScheduledMutePolicy: Codable, Equatable {
    public let peerIds: [String]
    public let startMinute: Int
    public let endMinute: Int

    public init(peerIds: [String], startMinute: Int, endMinute: Int) {
        self.peerIds = peerIds
        self.startMinute = startMinute
        self.endMinute = endMinute
    }

    public func isWithinWindow(minuteOfDay: Int) -> Bool {
        if startMinute == endMinute { return true }
        if startMinute < endMinute {
            return minuteOfDay >= startMinute && minuteOfDay < endMinute
        }
        return minuteOfDay >= startMinute || minuteOfDay < endMinute
    }
}

public struct LoomPluginRecord: Codable, Equatable {
    public let manifest: LoomPluginManifest
    public let digest: String
    public let signer: String?
    public var grants: Set<String>
    public var enabled: Bool
    public var notice: String?
    public let developmentFolder: URL?
    public var badges: [String: String]?
    public var scheduledNotifications: [LoomPluginScheduledNotification]?
    public var scheduledMutePolicy: LoomPluginScheduledMutePolicy?
    public var crashStrikes: Int?
    public var appTrust: Bool? = nil

    public static var allowsAppTrust: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    public var trust: LoomTrust {
        Self.allowsAppTrust && appTrust == true && developmentFolder != nil ? .app : .user
    }
}

extension LoomPluginLibraries {
    private static let appLibrarySet = declarations().merged(with: LoomTelegramLibraries.registry()).refusingSensitive()

    public static func appDeclarations() -> LoomLibraries {
        appLibrarySet
    }
}

public struct LoomPluginAccess: Codable, Equatable {
    public let time: Date
    public let permission: String
    public let operation: String
    public let allowed: Bool
}

public struct LoomPluginInstall {
    public let package: LoomPluginPackage
    public let previous: LoomPluginRecord?
    public let added: Set<String>
    let developmentFolder: URL?
    let studioRegistry: LoomPluginRegistry?
    let retainsGrants: Bool
    let replaceGrants: Bool
}

public final class LoomPluginRegistry {
    public static let maxPlugins = 32
    static let crashStrikeLimit = 2
    static let crashWarning = "Telegram crashed while this plugin was running. It stays on; if Telegram crashes again while it runs, it will be turned off."
    static let crashStop = "Turned off: Telegram crashed twice in a row while this plugin was running."
    static let legacyStopNotice = "Disabled after Telegram stopped while this plugin was active."
    static let maxScheduledNotifications = 32
    static let maxJournal = 100

    fileprivate struct Index: Codable {
        var records: [String: LoomPluginRecord] = [:]
        var removeData: Set<String> = []
    }

    public struct Prepared {
        fileprivate let root: URL
        fileprivate let index: Index
        fileprivate let suspects: [String: String]?
    }

    public static func prepare(root: URL) throws -> Prepared {
        let index: Index
        if Self.hasInstallations(at: root) {
            let contents = try LoomPluginMetadata.read(root.appendingPathComponent("index.json"), upTo: 2 << 20)
            index = try LoomPluginMetadata.decode(Index.self, from: contents, installed: true)
            guard index.records.count <= Self.maxPlugins, index.removeData.count <= Self.maxPlugins,
                  index.records.allSatisfy({ id, record in
                      id == record.manifest.id && (try? record.manifest.validate()) != nil &&
                      record.grants.isSubset(of: record.manifest.requestedGrants) &&
                      record.digest.utf8.count == 64 &&
                      record.digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
                  }), index.removeData.allSatisfy({ id in
                      id.utf8.count <= 100 && id.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { LoomPluginManifest.identifier(String($0)) }
                  }) else { throw LoomPluginError.invalid("Plugin index is invalid") }
        } else {
            index = Index()
        }
        let marker = root.appendingPathComponent("running.json")
        let suspects: [String: String]?
        if let bytes = try? LoomPluginMetadata.read(marker, upTo: 8192) {
            do {
                suspects = try LoomPluginMetadata.decode([String: String].self, from: bytes)
            } catch let error as LoomCompilation.Failure where error.transient {
                throw error
            } catch {
                suspects = nil
            }
        } else {
            suspects = nil
        }
        return Prepared(root: root, index: index, suspects: suspects)
    }

    private let root: URL
    private let store: () -> LoomStore
    private let verifier: LoomPluginPackage.VerifySignature?
    private let requireTrustedInstall: Bool
    private let compile: LoomPluginPackage.Compile
    private let importModel: LoomPluginPackage.ImportModel?
    private let packageQueue = DispatchQueue(label: "LoomPlugins.installedPackages", qos: .userInitiated)
    private var index: Index
    private var packages: [String: LoomPluginPackage] = [:]
    private var loadingPackages = Set<String>()
    private var journals: [String: [LoomPluginAccess]] = [:]
    private var dirtyJournals = Set<String>()
    private var pendingJournals: [String: UUID] = [:]
    private var loadedJournals = Set<String>()
    private var journalSave: DispatchWorkItem?
    private var running: [String: Int] = [:]
    var didInvalidate: ((String) -> Void)?
    public var didChange: (() -> Void)?

    public static func hasInstallations(at root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("index.json").path)
    }

    public convenience init(root: URL, store: @escaping () -> LoomStore, verifier: LoomPluginPackage.VerifySignature? = nil,
                            requireTrustedInstall: Bool = false, importModel: LoomPluginPackage.ImportModel? = nil,
                            prepared: Prepared? = nil, previousRunCrashed: Bool = true) throws {
        try self.init(root: root, store: store, verifier: verifier, requireTrustedInstall: requireTrustedInstall,
                      compile: LoomPluginPackage.compileIsolated, importModel: importModel, prepared: prepared,
                      previousRunCrashed: previousRunCrashed)
    }

    init(root: URL, store: @escaping () -> LoomStore, verifier: LoomPluginPackage.VerifySignature? = nil,
         requireTrustedInstall: Bool = false, compile: @escaping LoomPluginPackage.Compile,
         importModel: LoomPluginPackage.ImportModel? = nil, prepared: Prepared? = nil, previousRunCrashed: Bool = true) throws {
        self.requireTrustedInstall = requireTrustedInstall
        self.root = root
        self.store = store
        self.verifier = verifier
        self.compile = compile
        self.importModel = importModel
        let loaded = try prepared ?? Self.prepare(root: root)
        guard loaded.root == root else { throw LoomPluginError.invalid("Plugin index belongs to another directory") }
        index = loaded.index
        let crashed = previousRunCrashed ? (loaded.suspects ?? [:]).filter { index.records[$0.key]?.digest == $0.value } : [:]
        let recovered = Self.recoverAfterLaunch(index.records, crashed: Set(crashed.keys))
        if recovered != index.records {
            var next = index
            next.records = recovered
            try save(next)
        }
        if loaded.suspects != nil {
            try? FileManager.default.removeItem(at: root.appendingPathComponent("running.json"))
        }
        for id in index.removeData { finishRemoval(id) }
        for record in records where record.enabled { loadPackage(record.manifest.id) }
    }

    static func recoverAfterLaunch(_ records: [String: LoomPluginRecord], crashed: Set<String>) -> [String: LoomPluginRecord] {
        var result = records
        for (id, var record) in records {
            if crashed.contains(id) {
                let strikes = (record.crashStrikes ?? 0) + 1
                record.crashStrikes = strikes
                if strikes >= crashStrikeLimit {
                    record.enabled = false
                    record.notice = crashStop
                } else {
                    record.notice = crashWarning
                }
            } else {
                record.crashStrikes = nil
                if record.notice == crashWarning {
                    record.notice = nil
                } else if record.notice == legacyStopNotice, !record.enabled {
                    record.enabled = true
                    record.notice = nil
                }
            }
            result[id] = record
        }
        return result
    }

    deinit {
        journalSave?.cancel()
        saveJournals()
    }

    public var records: [LoomPluginRecord] {
        index.records.values.sorted { $0.manifest.id < $1.manifest.id }
    }

    public func record(_ id: String) -> LoomPluginRecord? { index.records[id] }

    var activeRecords: [LoomPluginRecord] { records.filter { isReady($0) } }

    func isReady(_ record: LoomPluginRecord) -> Bool {
        record.enabled && packages[record.manifest.id]?.digest == record.digest
    }

    public func prepare(_ package: LoomPluginPackage, developmentFolder: URL? = nil, replaceGrants: Bool = false) throws -> LoomPluginInstall {
        try prepare(package, developmentFolder: developmentFolder, replaceGrants: replaceGrants, fromStudio: false)
    }

    @_spi(AssistantStudio) public func prepareStudioInstall(_ package: LoomPluginPackage) throws -> LoomPluginInstall {
        try prepare(package, developmentFolder: nil, replaceGrants: true, fromStudio: true)
    }

    private func prepare(_ package: LoomPluginPackage, developmentFolder: URL?, replaceGrants: Bool, fromStudio: Bool) throws -> LoomPluginInstall {
        guard LoomPlatform.supportsUntrustedContent else { throw LoomPluginError.unavailable(LoomPlatform.untrustedContentUnavailable) }
        if fromStudio {
            guard package.signer == nil, package.manifest.id.hasPrefix("assistant.") else {
                throw LoomPluginError.denied("Expected an assistant draft")
            }
        } else if requireTrustedInstall, developmentFolder == nil {
            guard let verifier, let signer = package.signer,
                  let signature = package.signature,
                  let digest = LoomPluginArchive.digestBytes(package.digest),
                  (try? verifier(signature, digest)) == signer else { throw LoomPluginInstallFailure.localSignature }
        }
        let manifest = package.manifest
        let previous = index.records[manifest.id]
        guard !index.removeData.contains(manifest.id) else {
            throw LoomPluginError.unavailable("Plugin data is still being removed")
        }
        if let previous {
            let developmentReload = developmentFolder != nil && developmentFolder == previous.developmentFolder
            guard previous.signer == package.signer, developmentReload || manifest.version > previous.manifest.version,
                  (developmentFolder == nil) == (previous.developmentFolder == nil) else {
                throw LoomPluginError.denied("Updates require the same publisher and a higher version")
            }
        } else if index.records.count >= Self.maxPlugins {
            throw LoomPluginError.budget("At most \(Self.maxPlugins) plugins may be installed")
        }
        if index.records.values.contains(where: { record in
            record.manifest.id != manifest.id && record.manifest.extensions.contains { other in
                other.point == .command && manifest.extensions.contains { $0.point == .command && $0.trigger == other.trigger }
            }
        }) { throw LoomPluginError.invalid("Another plugin has already registered this command") }
        let retainsGrants = !replaceGrants && (package.signer != nil || developmentFolder != nil)
        let granted = retainsGrants ? previous?.grants ?? [] : []
        let existing = retainsGrants ? previous?.manifest.requestedGrants ?? [] : []
        let added = manifest.requestedGrants.subtracting(existing).union(manifest.requiredGrants.subtracting(granted))
        return LoomPluginInstall(package: package, previous: previous, added: added,
                                 developmentFolder: developmentFolder, studioRegistry: fromStudio ? self : nil,
                                 retainsGrants: retainsGrants, replaceGrants: replaceGrants)
    }

    public func install(_ plan: LoomPluginInstall, consent: Set<String>) throws {
        try install(plan, consent: consent, appTrust: false)
    }

    private func install(_ plan: LoomPluginInstall, consent: Set<String>, appTrust: Bool) throws {
        let package = plan.package
        guard package.trust == (appTrust ? .app : .user) else {
            throw LoomPluginError.denied("App access is only for Loom Developer projects in Debug builds")
        }
        let id = package.manifest.id
        if let studioRegistry = plan.studioRegistry, studioRegistry !== self {
            throw LoomPluginError.denied("The studio draft belongs to another account")
        }
        let checked = try prepare(package, developmentFolder: plan.developmentFolder, replaceGrants: plan.replaceGrants,
                                  fromStudio: plan.studioRegistry != nil)
        guard checked.previous == plan.previous, consent.isSubset(of: checked.added) else {
            throw LoomPluginError.denied("The plugin changed while consent was open")
        }
        let retained = checked.retainsGrants ? checked.previous?.grants ?? [] : []
        let grants = retained.intersection(package.manifest.requestedGrants).union(consent)
        guard package.manifest.requiredGrants.isSubset(of: grants) else {
            throw LoomPluginError.denied("The plugin needs all required permissions to work")
        }
        let archive = try LoomPluginArchive.installedPayload(package.files)
        let retainedNotifications = grants.contains("notifications") ? checked.previous?.scheduledNotifications : nil
        let retainedMutePolicy = grants.contains("chats.mute.scheduled") ? checked.previous?.scheduledMutePolicy : nil
        let record = LoomPluginRecord(manifest: package.manifest, digest: package.digest, signer: package.signer,
                                      grants: grants,
                                      enabled: checked.previous?.enabled ?? true, notice: checked.previous?.notice,
                                      developmentFolder: plan.developmentFolder, badges: checked.previous?.badges,
                                      scheduledNotifications: retainedNotifications,
                                      scheduledMutePolicy: retainedMutePolicy, appTrust: appTrust ? true : nil)
        let url = packageURL(record)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try archive.write(to: url, options: .atomic)
        var next = index
        next.records[id] = record
        do {
            try save(next)
        } catch {
            if checked.previous?.digest != record.digest { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        packages[id] = package
        if let previous = checked.previous, previous.digest != package.digest {
            try? FileManager.default.removeItem(at: packageURL(previous))
        }
        didInvalidate?(id)
        didChange?()
    }

    public func installDevelopment(_ plan: LoomPluginInstall, trust: LoomTrust = .user) throws -> Set<String> {
        guard plan.developmentFolder != nil, plan.studioRegistry == nil else { throw LoomPluginError.denied("Expected a development project") }
        guard trust == plan.package.trust, trust == .user || LoomPluginRecord.allowsAppTrust else {
            throw LoomPluginError.denied("App access is only for Loom Developer projects in Debug builds")
        }
        let grants = plan.package.manifest.requestedGrants
        try install(plan, consent: plan.added.intersection(grants), appTrust: trust == .app)
        let id = plan.package.manifest.id
        try change(id, invalidate: true) { $0.grants = grants }
        return grants
    }

    public func setEnabled(_ enabled: Bool, plugin id: String) throws {
        if enabled, let record = index.records[id], !record.manifest.requiredGrants.isSubset(of: record.grants) {
            throw LoomPluginError.denied("The plugin needs all required permissions to work")
        }
        try change(id, invalidate: true) {
            $0.enabled = enabled
            if enabled { $0.notice = nil }
        }
        if enabled { loadPackage(id) }
    }

    public func revoke(_ permission: String, plugin id: String) throws {
        try change(id, invalidate: true) {
            $0.grants.remove(permission)
            if $0.manifest.requiredGrants.contains(permission) { $0.enabled = false }
            if permission == "notifications" { $0.scheduledNotifications = nil }
            if permission == "chats.mute.scheduled" { $0.scheduledMutePolicy = nil }
        }
    }

    func setScheduledMutePolicy(_ policy: LoomPluginScheduledMutePolicy?, plugin id: String, digest: String) throws {
        guard let existing = index.records[id], existing.enabled, existing.digest == digest else {
            throw LoomPluginError.denied("Plugin is unavailable")
        }
        try change(id, invalidate: false) { $0.scheduledMutePolicy = policy }
    }

    func scheduleNotification(_ notification: LoomPluginScheduledNotification, plugin id: String, digest: String) throws -> Bool {
        guard let existing = index.records[id], existing.enabled, existing.digest == digest else {
            throw LoomPluginError.denied("Plugin is unavailable")
        }
        var items = existing.scheduledNotifications ?? []
        if let idx = items.firstIndex(where: { $0.id == notification.id }) {
            items[idx] = notification
        } else {
            guard items.count < Self.maxScheduledNotifications else { return false }
            items.append(notification)
        }
        items.sort { $0.fireAt < $1.fireAt || ($0.fireAt == $1.fireAt && $0.id < $1.id) }
        try change(id, invalidate: false) { $0.scheduledNotifications = items }
        return true
    }

    func cancelNotification(_ notificationId: String, plugin id: String, digest: String) throws {
        guard let existing = index.records[id], existing.enabled, existing.digest == digest else {
            throw LoomPluginError.denied("Plugin is unavailable")
        }
        try change(id, invalidate: false) { record in
            record.scheduledNotifications?.removeAll { $0.id == notificationId }
        }
    }

    public func scheduledNotifications(plugin id: String) -> [LoomPluginScheduledNotification] {
        index.records[id]?.scheduledNotifications ?? []
    }

    func popDueNotification(now: Int, canDeliver: (String) -> Bool)
        -> (pluginID: String, pluginName: String, notification: LoomPluginScheduledNotification)? {
        let due = records.compactMap { record -> (LoomPluginRecord, LoomPluginScheduledNotification)? in
            guard record.enabled, record.grants.contains("notifications"), canDeliver(record.manifest.id),
                  let item = record.scheduledNotifications?.first, item.fireAt <= now else { return nil }
            return (record, item)
        }.min { ($0.1.fireAt, $0.0.manifest.id) < ($1.1.fireAt, $1.0.manifest.id) }
        guard let (record, item) = due else { return nil }
        do {
            try cancelNotification(item.id, plugin: record.manifest.id, digest: record.digest)
        } catch {
            return nil
        }
        return (record.manifest.id, record.manifest.name, item)
    }

    func allow(_ permission: String, plugin id: String, digest: String, whileDisabled: Bool = false) throws {
        guard let existing = index.records[id], existing.enabled || whileDisabled, existing.digest == digest,
              existing.manifest.requestedGrants.contains(permission) else { throw LoomPluginError.denied("Permission is unavailable") }
        try change(id, invalidate: false) { $0.grants.insert(permission) }
    }

    func permissionReasons(_ id: String, locale: Locale) -> [String: String] {
        packages[id]?.permissionReasons(locale: locale) ?? [:]
    }

    func allows(_ permission: String, plugin id: String, digest: String) -> Bool {
        guard let record = index.records[id], record.enabled, record.digest == digest else { return false }
        return record.grants.contains(permission)
    }

    func setBadge(_ label: String, peer: String, plugin id: String, digest: String) throws {
        guard let existing = index.records[id], existing.enabled, existing.digest == digest else {
            throw LoomPluginError.denied("Plugin is unavailable")
        }
        try change(id, invalidate: false) { record in
            var map = record.badges ?? [:]
            if label.isEmpty {
                map.removeValue(forKey: peer)
            } else {
                if map[peer] == nil, map.count >= 64, let oldest = map.keys.sorted().first {
                    map.removeValue(forKey: oldest)
                }
                map[peer] = label
            }
            record.badges = map
        }
    }

    public func remove(_ id: String) throws {
        guard index.records[id] != nil else { return }
        guard index.removeData.count < Self.maxPlugins else {
            throw LoomPluginError.unavailable("Wait for plugin data removal to finish")
        }
        var next = index
        next.records[id] = nil
        next.removeData.insert(id)
        try save(next)
        didInvalidate?(id)
        packages[id] = nil
        finishRemoval(id)
        didChange?()
    }

    func beginExecution(_ id: String) throws {
        let next = (running[id] ?? 0) + 1
        running[id] = next
        if next == 1 {
            do { try saveRunning() }
            catch { running[id] = nil; throw error }
        }
    }

    func endExecution(_ id: String) {
        guard let count = running[id] else { return }
        if count > 1 { running[id] = count - 1; return }
        running[id] = nil
        do { try saveRunning() }
        catch { NSLog("Loom plugin crash marker could not be cleared: %@", error.localizedDescription) }
    }

    private func saveRunning() throws {
        let path = root.appendingPathComponent("running.json")
        if running.isEmpty {
            if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
        } else {
            let active = Dictionary(uniqueKeysWithValues: running.keys.compactMap { id in index.records[id].map { (id, $0.digest) } })
            try JSONEncoder().encode(active).write(to: path, options: .atomic)
        }
    }

    func notify(_ id: String, notice: String) {
        guard var record = index.records[id], record.notice != notice else { return }
        record.notice = notice
        var next = index
        next.records[id] = record
        do { try save(next) } catch { index = next }
        didChange?()
    }

    func quarantine(_ id: String, notice: String) {
        guard var record = index.records[id], record.enabled else { return }
        record.enabled = false
        record.notice = notice
        var next = index
        next.records[id] = record
        do { try save(next) } catch { index = next }
        didInvalidate?(id)
        didChange?()
    }

    func icon(_ id: String, digest: String) -> Data? {
        guard let package = packages[id], package.digest == digest,
              let bytes = package.files["assets/icon.png"], bytes.count <= 512 * 1024 else { return nil }
        return bytes
    }

    func package(_ id: String) throws -> LoomPluginPackage {
        guard let record = index.records[id], record.enabled else { throw LoomPluginError.denied("Plugin is disabled") }
        if let package = packages[id], package.digest == record.digest {
            guard package.trust == record.trust else { throw LoomPluginError.denied("Plugin access level changed") }
            return package
        }
        throw LoomPluginError.unavailable("Plugin is still being prepared")
    }

    func loadPackage(_ id: String, includingDisabled: Bool = false) {
        guard let record = index.records[id], record.enabled || includingDisabled, packages[id]?.digest != record.digest,
              loadingPackages.insert(id).inserted else { return }
        let url = packageURL(record)
        packageQueue.async { [weak self, verifier, compile, importModel] in
            guard self != nil else { return }
            let result = Result { try Self.readPackage(at: url, record: record, verifier: verifier, compile: compile, importModel: importModel) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.loadingPackages.remove(id)
                guard let current = self.index.records[id], current.enabled || includingDisabled,
                      self.packages[id]?.digest != current.digest else { return }
                guard current.digest == record.digest else { self.loadPackage(id, includingDisabled: includingDisabled); return }
                switch result {
                case let .success(package):
                    self.packages[id] = package
                    self.didChange?()
                case .failure(let failure as LoomCompilation.Failure) where failure.transient:
                    DispatchQueue.main.asyncAfter(deadline: .now() + LoomCompilerClient.cooldown) { [weak self] in
                        self?.loadPackage(id)
                    }
                case .failure where current.enabled:
                    self.quarantine(id, notice: "Disabled because the installed package could not be verified.")
                case .failure: break
                }
            }
        }
    }

    private static func readPackage(at url: URL, record: LoomPluginRecord, verifier: LoomPluginPackage.VerifySignature?,
                                    compile: @escaping LoomPluginPackage.Compile, importModel: LoomPluginPackage.ImportModel?) throws -> LoomPluginPackage {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw LoomPluginError.invalid("Cannot open installed package") }
        defer { close(descriptor) }
        var statBuffer = stat()
        guard fstat(descriptor, &statBuffer) == 0, statBuffer.st_mode & S_IFMT == S_IFREG,
              statBuffer.st_size > 0, statBuffer.st_size <= 16 * 1024 * 1024 else {
            throw LoomPluginError.invalid("Invalid installed package file")
        }
        let data = try LoomPluginPackage.readFile(descriptor, size: Int(statBuffer.st_size))
        let files = try LoomPluginArchive.installedFiles(data)
        guard LoomPluginPackage.hash(files) == record.digest else {
            throw LoomPluginError.invalid("Installed package integrity check failed")
        }
        let trust = record.trust
        let package = try LoomPluginPackage(files: files, development: record.developmentFolder != nil,
                                            verifier: verifier, compile: trust == .app ? LoomPluginPackage.compileAppInProcess : compile,
                                            importModel: importModel, installed: true, trust: trust)
        guard package.manifest == record.manifest, package.signer == record.signer else {
            throw LoomPluginError.invalid("Installed package identity changed")
        }
        return package
    }

    func namespace(_ id: String) -> LoomStoreNamespace {
        .document(id: id, publisher: .content(hash: "loom-plugin-v1", scope: "private-plugin-store"))
    }

    func storeSession(_ id: String) -> LoomStoreSession { store().session(namespace(id)) }

    public func journal(_ id: String) -> [LoomPluginAccess] {
        guard index.records[id] != nil else { return [] }
        if !loadedJournals.contains(id), pendingJournals[id] == nil {
            let url = journalURL(id)
            if LoomPluginMetadata.usesService && FileManager.default.fileExists(atPath: url.path) {
                let ticket = UUID()
                pendingJournals[id] = ticket
                packageQueue.async { [weak self] in
                    let result = Result { try Self.readJournal(url) }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.pendingJournals[id] == ticket else { return }
                        self.pendingJournals[id] = nil
                        guard case let .success(entries) = result else { return }
                        self.admitJournal(entries, id: id)
                        self.saveJournals()
                        self.didChange?()
                    }
                }
            } else {
                admitJournal((try? Self.readJournal(url)) ?? [], id: id)
            }
        }
        return journals[id] ?? []
    }

    private static func readJournal(_ url: URL) throws -> [LoomPluginAccess] {
        guard let bytes = try? LoomPluginMetadata.read(url, upTo: 128 << 10) else { return [] }
        do {
            return try LoomPluginMetadata.decode([LoomPluginAccess].self, from: bytes)
        } catch let error as LoomCompilation.Failure where error.transient {
            throw error
        } catch {
            return []
        }
    }

    private func admitJournal(_ entries: [LoomPluginAccess], id: String) {
        journals[id] = Array((entries.suffix(Self.maxJournal) + (journals[id] ?? [])).suffix(Self.maxJournal))
        loadedJournals.insert(id)
    }

    func access(_ id: String, permission: String, operation: String, allowed: Bool) {
        guard index.records[id] != nil else { return }
        let existing = journal(id)
        let time = Date()
        if let last = existing.last, last.permission == permission, last.operation == operation, last.allowed == allowed,
           time.timeIntervalSince(last.time) < 1 { return }
        journals[id] = Array(existing.suffix(Self.maxJournal - 1)) + [LoomPluginAccess(time: time, permission: permission, operation: operation, allowed: allowed)]
        dirtyJournals.insert(id)
        guard journalSave == nil else { return }
        let save = DispatchWorkItem { [weak self] in self?.saveJournals() }
        journalSave = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: save)
    }

    private func change(_ id: String, invalidate: Bool, _ edit: (inout LoomPluginRecord) -> Void) throws {
        guard var record = index.records[id] else { throw LoomPluginError.unavailable("Plugin is not installed") }
        edit(&record)
        guard record != index.records[id] else { return }
        var next = index
        next.records[id] = record
        try save(next)
        if invalidate { didInvalidate?(id) }
        didChange?()
    }

    private func save(_ next: Index) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: root.appendingPathComponent("index.json"), options: .atomic)
        index = next
    }

    private func packageURL(_ record: LoomPluginRecord) -> URL {
        root.appendingPathComponent(record.manifest.id + "-" + record.digest + ".package")
    }

    private func journalURL(_ id: String) -> URL { root.appendingPathComponent(id + ".journal") }

    private func saveJournals() {
        journalSave = nil
        for id in dirtyJournals where loadedJournals.contains(id) {
            if let data = try? JSONEncoder().encode(journals[id] ?? []),
               (try? data.write(to: journalURL(id), options: .atomic)) != nil {
                dirtyJournals.remove(id)
            }
        }
    }

    private func finishRemoval(_ id: String) {
        let storage = store()
        storage.remove(namespace: namespace(id))
        storage.flushNow { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.index.removeData.contains(id) else { return }
                do {
                    for file in try FileManager.default.contentsOfDirectory(at: self.root, includingPropertiesForKeys: nil) {
                        if file.lastPathComponent.hasPrefix(id + "-"), file.pathExtension == "package",
                           file.deletingPathExtension().lastPathComponent.dropFirst(id.count + 1).count == 64 {
                            try FileManager.default.removeItem(at: file)
                        }
                    }
                    let journal = self.journalURL(id)
                    if FileManager.default.fileExists(atPath: journal.path) { try FileManager.default.removeItem(at: journal) }
                    self.journals[id] = nil
                    self.pendingJournals[id] = nil
                    self.loadedJournals.remove(id)
                    self.dirtyJournals.remove(id)
                    var next = self.index
                    next.removeData.remove(id)
                    try self.save(next)
                } catch { NSLog("Loom plugin data removal will be retried: %@", error.localizedDescription) }
            }
        }
    }
}
