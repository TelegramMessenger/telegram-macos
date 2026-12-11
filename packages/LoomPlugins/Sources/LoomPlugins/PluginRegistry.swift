import Darwin
import Foundation
import LoomAssetWire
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
    public var origin: LoomPluginOrigin? = nil
    public var showsWhenNoChat: Bool? = nil
    public var autoUpdate: Bool? = nil
    public var availableUpdate: LoomPluginAvailableUpdate? = nil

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
    public let keepsEdits: Bool
    fileprivate var isCurrent: () -> Bool = { true }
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
        var updates: LoomPluginUpdatePreferences? = nil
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
                      Self.validDigest(record.digest) && (record.origin.map { Self.validOrigin($0, of: record) } ?? true) &&
                      (record.availableUpdate.map { $0.version > record.manifest.version } ?? true)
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
    private var reviewIcons: [String: Data] = [:]
    private let requireTrustedInstall: Bool
    private let compile: LoomPluginPackage.Compile
    private let importModel: LoomPluginPackage.ImportModel?
    let soundCache: LoomPluginSoundCache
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
    private var copying = Set<String>()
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
        soundCache = LoomPluginSoundCache(directory: root.appendingPathComponent("sound-cache", isDirectory: true))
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

    public func prepare(_ package: LoomPluginPackage, developmentFolder: URL? = nil, replaceGrants: Bool = false, isCurrent: @escaping () -> Bool = { true }) throws -> LoomPluginInstall {
        var plan = try prepare(package, developmentFolder: developmentFolder, replaceGrants: replaceGrants, fromStudio: false)
        plan.isCurrent = isCurrent
        return plan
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
        if let developmentFolder, let copy = editedCopy(inFolder: developmentFolder), copy.manifest.id != manifest.id {
            throw LoomPluginError.denied("This folder holds the edited copy of \(copy.manifest.id); its id can't change")
        }
        if let previous, let origin = previous.origin {
            guard !fromStudio else { throw LoomPluginError.denied("An edited copy of this plugin is installed") }
            if developmentFolder == nil {
                return try prepareKeptUpdate(package, copy: previous, origin: origin, replaceGrants: replaceGrants)
            }
            guard developmentFolder?.standardizedFileURL.path == previous.developmentFolder?.standardizedFileURL.path else {
                throw LoomPluginError.denied("An edited copy of this plugin is installed from another folder")
            }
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
        try checkCommands(manifest)
        let retainsGrants = !replaceGrants && (package.signer != nil || developmentFolder != nil)
        let granted = retainsGrants ? previous?.grants ?? [] : []
        let existing = retainsGrants ? previous?.manifest.requestedGrants ?? [] : []
        let added = manifest.requestedGrants.subtracting(existing).union(manifest.requiredGrants.subtracting(granted))
        return LoomPluginInstall(package: package, previous: previous, added: added,
                                 developmentFolder: developmentFolder, studioRegistry: fromStudio ? self : nil,
                                 retainsGrants: retainsGrants, replaceGrants: replaceGrants, keepsEdits: false)
    }

    private func checkCommands(_ manifest: LoomPluginManifest) throws {
        if index.records.values.contains(where: { record in
            record.manifest.id != manifest.id && record.manifest.extensions.contains { other in
                other.point == .command && manifest.extensions.contains { $0.point == .command && $0.trigger == other.trigger }
            }
        }) { throw LoomPluginError.invalid("Another plugin has already registered this command") }
    }

    private func prepareKeptUpdate(_ package: LoomPluginPackage, copy: LoomPluginRecord, origin: LoomPluginOrigin,
                                   replaceGrants: Bool) throws -> LoomPluginInstall {
        let manifest = package.manifest
        guard package.signer == origin.signer, manifest.version > max(origin.version, origin.update?.version ?? origin.version) else {
            throw LoomPluginError.denied("Updates require the same publisher and a higher version")
        }
        try checkCommands(manifest)
        let retainsGrants = !replaceGrants && package.signer != nil
        let granted = retainsGrants ? origin.grants : []
        let existing = retainsGrants ? origin.requested : []
        let added = manifest.requestedGrants.subtracting(existing).union(manifest.requiredGrants.subtracting(granted))
        return LoomPluginInstall(package: package, previous: copy, added: added, developmentFolder: nil, studioRegistry: nil,
                                 retainsGrants: retainsGrants, replaceGrants: replaceGrants, keepsEdits: true)
    }

    public func install(_ plan: LoomPluginInstall, consent: Set<String>) throws {
        try install(plan, consent: consent, appTrust: false)
    }

    private func install(_ plan: LoomPluginInstall, consent: Set<String>, appTrust: Bool) throws {
        guard plan.isCurrent() else { throw LoomPluginError.denied("The development run ended while the installation was pending") }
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
        guard checked.previous == plan.previous, checked.keepsEdits == plan.keepsEdits, consent.isSubset(of: checked.added) else {
            throw LoomPluginError.denied("The plugin changed while consent was open")
        }
        if checked.keepsEdits {
            try keepUpdate(package, plan: checked, consent: consent)
            return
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
                                      scheduledMutePolicy: retainedMutePolicy, appTrust: appTrust ? true : nil,
                                      origin: plan.developmentFolder == nil ? nil : checked.previous?.origin,
                                      showsWhenNoChat: emptyChatChoice(package.manifest, previous: checked.previous),
                                      autoUpdate: checked.previous?.autoUpdate)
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
        packages[id] = soundCache.adopt(package)
        if let previous = checked.previous, packageURL(previous) != packageURL(record) {
            try? FileManager.default.removeItem(at: packageURL(previous))
        }
        didInvalidate?(id)
        didChange?()
    }

    public func installDevelopment(_ plan: LoomPluginInstall, trust: LoomTrust = .user) throws -> Set<String> {
        guard plan.developmentFolder != nil, plan.studioRegistry == nil else { throw LoomPluginError.denied("Expected a development project") }
        guard index.records[plan.package.manifest.id]?.origin == nil else {
            throw LoomPluginError.denied("An edited copy keeps the original's permissions; new ones need review")
        }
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

    public var emptyChatOwner: LoomPluginRecord? {
        activeRecords.first { $0.showsWhenNoChat == true && $0.manifest.emptyChatEntry != nil }
    }

    public func setShowsWhenNoChat(_ shows: Bool, plugin id: String) throws {
        guard let record = index.records[id], record.manifest.emptyChatEntry != nil else {
            throw LoomPluginError.unavailable("The plugin has no emptyChat entry")
        }
        var next = index
        if shows {
            for (other, item) in next.records where other != id && item.showsWhenNoChat == true {
                next.records[other]?.showsWhenNoChat = false
            }
        }
        next.records[id]?.showsWhenNoChat = shows
        guard next.records != index.records else { return }
        try save(next)
        didChange?()
    }

    func emptyChatChoice(_ manifest: LoomPluginManifest, previous: LoomPluginRecord?) -> Bool? {
        guard manifest.emptyChatEntry != nil else { return nil }
        if let kept = previous?.showsWhenNoChat { return kept }
        return !index.records.values.contains { $0.manifest.id != manifest.id && $0.showsWhenNoChat == true }
    }

    public var automaticUpdates: Bool { index.updates?.off != true }

    var lastUpdateCheck: Date? { index.updates?.lastCheck }

    public func setAutomaticUpdates(_ on: Bool) throws {
        guard on != automaticUpdates else { return }
        var next = index
        next.updates = LoomPluginUpdatePreferences(off: on ? nil : true, lastCheck: index.updates?.lastCheck)
        try save(next)
        didChange?()
    }

    func noteUpdateCheck(_ date: Date) {
        var next = index
        next.updates = LoomPluginUpdatePreferences(off: index.updates?.off, lastCheck: date)
        do { try save(next) } catch { index = next }
    }

    public func setAutoUpdate(_ on: Bool, plugin id: String) throws {
        try change(id, invalidate: false) { $0.autoUpdate = on ? nil : false }
    }

    public func updateSource(_ id: String) -> LoomPluginUpdateSource? {
        index.records[id]?.manifest.updates ?? packages[id].flatMap { $0.digest == index.records[id]?.digest ? $0.manifest.updates : nil }
    }

    func setAvailableUpdate(_ update: LoomPluginAvailableUpdate?, plugin id: String, digest: String) throws {
        guard let record = index.records[id], record.digest == digest else { throw LoomPluginError.denied("Plugin is unavailable") }
        guard update.map({ $0.version > record.manifest.version }) ?? true else { throw LoomPluginError.invalid("Expected a higher version") }
        try change(id, invalidate: false) { $0.availableUpdate = update }
    }

    public func revoke(_ permission: String, plugin id: String) throws {
        try change(id, invalidate: true) {
            $0.grants.remove(permission)
            $0.origin?.grants.remove(permission)
            $0.origin?.update?.grants.remove(permission)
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
        NSLog("LoomPlugins: turned off %@: %@", id, notice)
        record.enabled = false
        record.notice = notice
        var next = index
        next.records[id] = record
        do { try save(next) } catch { index = next }
        didInvalidate?(id)
        didChange?()
    }

    func icon(_ id: String, digest: String) -> Data? {
        if let bytes = reviewIcons[id + ":" + digest] { return bytes }
        guard let package = packages[id], package.digest == digest,
              let bytes = package.files["assets/icon.png"], bytes.count <= 512 * 1024 else { return nil }
        return bytes
    }

    func showReviewIcon(_ package: LoomPluginPackage) -> String {
        guard let bytes = package.files["assets/icon.png"], bytes.count <= 512 * 1024 else { return "" }
        reviewIcons[package.manifest.id + ":" + package.digest] = bytes
        return "plugin-icon:" + package.manifest.id + ":" + package.digest
    }

    func hideReviewIcon(_ package: LoomPluginPackage) {
        reviewIcons.removeValue(forKey: package.manifest.id + ":" + package.digest)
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
        packageQueue.async { [weak self, verifier, compile, importModel, soundCache] in
            guard self != nil else { return }
            let result = Result { try Self.readPackage(at: url, record: record, verifier: verifier, compile: compile, importModel: importModel, soundCache: soundCache) }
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

    static func readPackage(at url: URL, record: LoomPluginRecord, verifier: LoomPluginPackage.VerifySignature?,
                            compile: @escaping LoomPluginPackage.Compile, importModel: LoomPluginPackage.ImportModel?,
                            soundCache: LoomPluginSoundCache? = nil) throws -> LoomPluginPackage {
        let files = try readArchiveFiles(at: url)
        guard LoomPluginPackage.hash(files) == record.digest else {
            throw LoomPluginError.invalid("Installed package integrity check failed")
        }
        let trust = record.trust
        let package = try LoomPluginPackage(files: files, development: record.developmentFolder != nil,
                                            verifier: verifier, compile: trust == .app ? LoomPluginPackage.compileAppInProcess : compile,
                                            importModel: importModel,
                                            decodeAudio: soundCache?.decoder(id: record.manifest.id, fallback: nil),
                                            installed: true, trust: trust)
        guard package.manifest.withoutUpdateSource == record.manifest.withoutUpdateSource, package.signer == record.signer else {
            throw LoomPluginError.invalid("Installed package identity changed")
        }
        return soundCache?.adopt(package) ?? package
    }

    static func readArchiveFiles(at url: URL) throws -> [String: Data] {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw LoomPluginError.invalid("Cannot open installed package") }
        defer { close(descriptor) }
        var statBuffer = stat()
        guard fstat(descriptor, &statBuffer) == 0, statBuffer.st_mode & S_IFMT == S_IFREG,
              statBuffer.st_size > 0, statBuffer.st_size <= LoomAssetServiceInterface.Operation.installedPackage.maxInputBytes else {
            throw LoomPluginError.invalid("Invalid installed package file")
        }
        let data = try LoomPluginPackage.readFile(descriptor, size: Int(statBuffer.st_size))
        return try LoomPluginArchive.installedFiles(data)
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
        packageURL(id: record.manifest.id, digest: record.digest, edited: record.origin != nil)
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
                        let stem = file.deletingPathExtension().lastPathComponent
                        if file.lastPathComponent.hasPrefix(id + "-"), file.pathExtension == "package",
                           (stem.hasSuffix(Self.editedSuffix) ? stem.dropLast(Self.editedSuffix.count) : Substring(stem)).dropFirst(id.count + 1).count == 64 {
                            try FileManager.default.removeItem(at: file)
                        }
                    }
                    self.soundCache.remove(id)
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

public struct LoomPluginOrigin: Codable, Equatable {
    public let version: LoomPluginVersion
    public let digest: String
    public let signer: String?
    public let author: String
    public var grants: Set<String>
    public let requested: Set<String>
    public var update: LoomPluginOriginUpdate?
}

public struct LoomPluginOriginUpdate: Codable, Equatable {
    public let version: LoomPluginVersion
    public let digest: String
    public var grants: Set<String>
    public let requested: Set<String>
    public var dismissed: Bool?
}

public struct LoomPluginEditableSource {
    public let record: LoomPluginRecord
    public let files: [String: Data]
}

extension LoomPluginRegistry {
    static let unsignedMembers: Set<String> = ["signature.json", "integrity.sha256"]
    private static let maxOriginGrants = 128

    static func validDigest(_ digest: String) -> Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func validOrigin(_ origin: LoomPluginOrigin, of record: LoomPluginRecord) -> Bool {
        guard record.developmentFolder != nil, record.signer == nil, record.appTrust != true, validDigest(origin.digest),
              origin.requested.count <= maxOriginGrants, origin.grants.isSubset(of: origin.requested),
              origin.signer.map({ LoomPluginManifest.display($0, limit: 200) }) ?? true,
              LoomPluginManifest.display(origin.author, limit: 200) else { return false }
        guard let update = origin.update else { return true }
        return validDigest(update.digest) && update.version > origin.version &&
            update.requested.count <= maxOriginGrants && update.grants.isSubset(of: update.requested)
    }

    public func isEditedCopy(_ id: String) -> Bool { record(id)?.origin != nil }

    public func editedCopy(inFolder folder: URL) -> LoomPluginRecord? {
        let path = folder.standardizedFileURL.path
        return index.records.values.first { $0.origin != nil && $0.developmentFolder?.standardizedFileURL.path == path }
    }

    public func editableSource(_ id: String, completion: @escaping (Result<LoomPluginEditableSource, Error>) -> Void) {
        guard LoomPlatform.supportsUntrustedContent else {
            completion(.failure(LoomPluginError.unavailable(LoomPlatform.untrustedContentUnavailable)))
            return
        }
        guard let record = record(id), !isRemoving(id) else {
            completion(.failure(LoomPluginError.unavailable("Plugin is not installed")))
            return
        }
        guard record.origin == nil, record.developmentFolder == nil, record.trust == .user else {
            completion(.failure(LoomPluginError.denied("This plugin is already a Loom Developer project")))
            return
        }
        readVerified(packageURL(record), record: record) { [weak self] result in
            guard let self else { return }
            completion(result.flatMap { package in
                guard let current = self.record(id), current.sameIdentity(as: record) else {
                    return .failure(LoomPluginError.denied("The plugin changed while it was being copied"))
                }
                return .success(LoomPluginEditableSource(record: current, files: package.files.filter { !Self.unsignedMembers.contains($0.key) }))
            })
        }
    }

    public func installEditedCopy(_ package: LoomPluginPackage, folder: URL, of original: LoomPluginRecord,
                                  completion: @escaping (Result<Void, Error>) -> Void) {
        let id = original.manifest.id
        let url: URL
        do {
            url = packageURL(try editedCopyRecord(package, folder: folder, of: original))
        } catch {
            completion(.failure(error))
            return
        }
        guard copying.insert(id).inserted else {
            completion(.failure(LoomPluginError.unavailable("The plugin is already being copied")))
            return
        }
        packageQueue.async { [weak self] in
            let written = Result { try LoomPluginArchive.installedPayload(package.files).write(to: url, options: .atomic) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.copying.remove(id)
                do {
                    try written.get()
                    try self.commitEditedCopy(package, record: self.editedCopyRecord(package, folder: folder, of: original), written: url)
                    completion(.success(()))
                } catch {
                    if case .success = written, self.record(id).map(self.packageURL) != url {
                        try? FileManager.default.removeItem(at: url)
                    }
                    completion(.failure(error))
                }
            }
        }
    }

    func installEditedCopy(_ package: LoomPluginPackage, folder: URL, of original: LoomPluginRecord) throws {
        let copy = try editedCopyRecord(package, folder: folder, of: original)
        guard !copying.contains(original.manifest.id) else { throw LoomPluginError.unavailable("The plugin is already being copied") }
        let url = packageURL(copy)
        try LoomPluginArchive.installedPayload(package.files).write(to: url, options: .atomic)
        try commitEditedCopy(package, record: copy, written: url)
    }

    private func editedCopyRecord(_ package: LoomPluginPackage, folder: URL, of original: LoomPluginRecord) throws -> LoomPluginRecord {
        guard LoomPlatform.supportsUntrustedContent else { throw LoomPluginError.unavailable(LoomPlatform.untrustedContentUnavailable) }
        let id = original.manifest.id
        guard let current = record(id), current.sameIdentity(as: original), current.origin == nil, current.developmentFolder == nil,
              current.trust == .user, !isRemoving(id) else {
            throw LoomPluginError.denied("The plugin changed while it was being copied")
        }
        guard editedCopy(inFolder: folder) == nil else { throw LoomPluginError.denied("This folder already holds an edited copy") }
        guard package.manifest.id == id, package.signer == nil, package.trust == .user,
              package.files["signature.json"] == nil else {
            throw LoomPluginError.denied("An edited copy must be an unsigned project of the same plugin")
        }
        let added = package.manifest.requestedGrants.subtracting(current.manifest.requestedGrants)
            .union(package.manifest.requiredGrants.subtracting(current.grants))
        guard added.isEmpty else { throw LoomPluginError.denied("The copy asks for permissions the original doesn't have") }
        try checkCommands(package.manifest)
        let grants = current.grants.intersection(package.manifest.requestedGrants)
        let origin = LoomPluginOrigin(version: current.manifest.version, digest: current.digest, signer: current.signer,
                                      author: current.manifest.author, grants: current.grants,
                                      requested: current.manifest.requestedGrants, update: nil)
        let copy = LoomPluginRecord(manifest: package.manifest, digest: package.digest, signer: nil, grants: grants,
                                    enabled: current.enabled, notice: nil, developmentFolder: folder.standardizedFileURL,
                                    badges: current.badges,
                                    scheduledNotifications: grants.contains("notifications") ? current.scheduledNotifications : nil,
                                    scheduledMutePolicy: grants.contains("chats.mute.scheduled") ? current.scheduledMutePolicy : nil,
                                    crashStrikes: nil, appTrust: nil, origin: origin,
                                    showsWhenNoChat: emptyChatChoice(package.manifest, previous: current))
        guard Self.validOrigin(origin, of: copy) else { throw LoomPluginError.invalid("The plugin's publisher identity can't be recorded") }
        return copy
    }

    private func commitEditedCopy(_ package: LoomPluginPackage, record copy: LoomPluginRecord, written url: URL) throws {
        let id = copy.manifest.id
        try replace(id, with: copy, written: url)
        packages[id] = soundCache.adopt(package)
        didInvalidate?(id)
        didChange?()
    }

    public func keptSources(_ id: String, completion: @escaping (Result<(original: [String: Data], update: [String: Data]), Error>) -> Void) {
        guard let copy = record(id), let origin = copy.origin, let update = origin.update else {
            completion(.failure(LoomPluginError.unavailable("No update is waiting for this plugin")))
            return
        }
        let strip: (LoomPluginPackage) -> [String: Data] = { $0.files.filter { !Self.unsignedMembers.contains($0.key) } }
        let original = LoomPluginExpectedPackage(id: id, digest: origin.digest, signer: origin.signer, version: origin.version)
        let next = LoomPluginExpectedPackage(id: id, digest: update.digest, signer: origin.signer, version: update.version)
        readVerified(packageURL(id: id, digest: origin.digest), expected: original) { [weak self] first in
            guard let self else { return }
            switch first {
            case let .failure(error):
                completion(.failure(error))
            case let .success(originalPackage):
                self.readVerified(self.packageURL(id: id, digest: update.digest), expected: next) { second in
                    completion(second.map { (strip(originalPackage), strip($0)) })
                }
            }
        }
    }

    public func dismissUpdate(_ id: String) throws {
        guard record(id)?.origin?.update != nil else { return }
        try change(id, invalidate: false) { $0.origin?.update?.dismissed = true }
    }

    public func restoreOriginal(_ id: String, useUpdate: Bool, completion: @escaping (Result<URL?, Error>) -> Void) {
        guard let copy = record(id), let origin = copy.origin, !isRemoving(id) else {
            completion(.failure(LoomPluginError.unavailable("No edited copy of this plugin is installed")))
            return
        }
        let target: (digest: String, version: LoomPluginVersion)
        if useUpdate {
            guard let update = origin.update else {
                completion(.failure(LoomPluginError.unavailable("No update is waiting for this plugin")))
                return
            }
            target = (update.digest, update.version)
        } else {
            target = (origin.digest, origin.version)
        }
        let expected = LoomPluginExpectedPackage(id: id, digest: target.digest, signer: origin.signer, version: target.version)
        readVerified(packageURL(id: id, digest: target.digest), expected: expected) { [weak self] result in
            guard let self else { return }
            do {
                let package = try result.get()
                guard let current = self.record(id), current.sameIdentity(as: copy), let kept = current.origin,
                      let granted = useUpdate ? kept.update?.grants : kept.grants else {
                    throw LoomPluginError.denied("The plugin changed while it was being restored")
                }
                let grants = granted.intersection(package.manifest.requestedGrants)
                let complete = package.manifest.requiredGrants.isSubset(of: grants)
                let restored = LoomPluginRecord(manifest: package.manifest, digest: package.digest, signer: package.signer, grants: grants,
                                                enabled: current.enabled && complete, notice: nil, developmentFolder: nil,
                                                badges: current.badges,
                                                scheduledNotifications: grants.contains("notifications") ? current.scheduledNotifications : nil,
                                                scheduledMutePolicy: grants.contains("chats.mute.scheduled") ? current.scheduledMutePolicy : nil,
                                                crashStrikes: nil, appTrust: nil, origin: nil,
                                                showsWhenNoChat: self.emptyChatChoice(package.manifest, previous: current))
                try self.replace(id, with: restored, written: nil)
                try? FileManager.default.removeItem(at: self.packageURL(copy))
                for digest in Set([origin.digest, origin.update?.digest].compactMap { $0 }) where digest != package.digest {
                    try? FileManager.default.removeItem(at: self.packageURL(id: id, digest: digest))
                }
                self.packages[id] = self.soundCache.adopt(package)
                self.didInvalidate?(id)
                self.didChange?()
                completion(.success(copy.developmentFolder))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func keepUpdate(_ package: LoomPluginPackage, plan: LoomPluginInstall, consent: Set<String>) throws {
        let id = package.manifest.id
        guard let planned = plan.previous, let copy = record(id), copy.sameIdentity(as: planned), var origin = copy.origin else {
            throw LoomPluginError.denied("The plugin changed while consent was open")
        }
        let retained = plan.retainsGrants ? origin.grants : []
        let grants = retained.intersection(package.manifest.requestedGrants).union(consent)
        guard package.manifest.requiredGrants.isSubset(of: grants) else {
            throw LoomPluginError.denied("The plugin needs all required permissions to work")
        }
        let replaced = origin.update?.digest
        origin.update = LoomPluginOriginUpdate(version: package.manifest.version, digest: package.digest, grants: grants,
                                               requested: package.manifest.requestedGrants, dismissed: nil)
        var next = copy
        next.origin = origin
        guard Self.validOrigin(origin, of: next) else { throw LoomPluginError.invalid("The update can't be recorded") }
        let url = packageURL(id: id, digest: package.digest)
        try LoomPluginArchive.installedPayload(package.files).write(to: url, options: .atomic)
        try replace(id, with: next, written: url)
        if let replaced, ![origin.digest, package.digest].contains(replaced) {
            try? FileManager.default.removeItem(at: packageURL(id: id, digest: replaced))
        }
        didChange?()
    }

    private func replace(_ id: String, with record: LoomPluginRecord, written: URL?) throws {
        var next = index
        next.records[id] = record
        do {
            try save(next)
        } catch {
            if let written { try? FileManager.default.removeItem(at: written) }
            throw error
        }
    }

    private func isRemoving(_ id: String) -> Bool { index.removeData.contains(id) }

    private static let editedSuffix = ".edited"

    private func packageURL(id: String, digest: String, edited: Bool = false) -> URL {
        root.appendingPathComponent(id + "-" + digest + (edited ? Self.editedSuffix : "") + ".package")
    }

    private func readVerified(_ url: URL, record: LoomPluginRecord, completion: @escaping (Result<LoomPluginPackage, Error>) -> Void) {
        packageQueue.async { [weak self, verifier, compile, importModel, soundCache] in
            guard self != nil else { return }
            let result = Result { try Self.readPackage(at: url, record: record, verifier: verifier, compile: compile, importModel: importModel, soundCache: soundCache) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func readVerified(_ url: URL, expected: LoomPluginExpectedPackage, completion: @escaping (Result<LoomPluginPackage, Error>) -> Void) {
        packageQueue.async { [weak self, verifier, compile, importModel, soundCache] in
            guard self != nil else { return }
            let result = Result { () throws -> LoomPluginPackage in
                let files = try Self.readArchiveFiles(at: url)
                guard LoomPluginPackage.hash(files) == expected.digest else {
                    throw LoomPluginError.invalid("The kept original failed its integrity check")
                }
                let package = try LoomPluginPackage(files: files, development: false, verifier: verifier, compile: compile,
                                                    importModel: importModel,
                                                    decodeAudio: soundCache.decoder(id: expected.id, fallback: nil),
                                                    installed: true, trust: .user)
                guard package.manifest.id == expected.id, package.signer == expected.signer,
                      package.manifest.version == expected.version else {
                    throw LoomPluginError.invalid("The kept original's identity changed")
                }
                return package
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

extension LoomPluginRecord {
    public func sameIdentity(as other: LoomPluginRecord) -> Bool {
        manifest.id == other.manifest.id && digest == other.digest && grants == other.grants &&
            manifest.version == other.manifest.version && signer == other.signer &&
            developmentFolder?.standardizedFileURL.path == other.developmentFolder?.standardizedFileURL.path &&
            origin?.digest == other.origin?.digest && origin?.grants == other.origin?.grants &&
            origin?.update?.digest == other.origin?.update?.digest
    }
}

private struct LoomPluginExpectedPackage {
    let id: String
    let digest: String
    let signer: String?
    let version: LoomPluginVersion
}
