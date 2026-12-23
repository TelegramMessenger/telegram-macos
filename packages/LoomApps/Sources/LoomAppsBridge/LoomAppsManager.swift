import Foundation
import LoomAppsCore
import LoomCore

public final class LoomAppsManager {
    public static let helperName = "Telegram Apps"
    public static let maximumRunning = 8

    public let store: LoomAppStore
    public let hooks: LoomAppsHooks
    public let helper: URL
    public var extraArguments: [String] = []
    public var onChange: (() -> Void)?
    public var onLog: ((String, String) -> Void)?
    private var sessions: [String: LoomAppSession] = [:]
    private var pendingConsent: Set<String> = []

    public init(store: LoomAppStore, hooks: LoomAppsHooks, helper: URL = LoomAppsManager.bundledHelper()) {
        self.store = store
        self.hooks = hooks
        self.helper = helper
    }

    public static func bundledHelper(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL
            .appendingPathComponent("Contents/Helpers/\(helperName).app/Contents/MacOS/\(helperName)", isDirectory: false)
    }

    public var running: [String] { sessions.keys.sorted() }

    public func session(_ id: String) -> LoomAppSession? { sessions[id] }

    public func isRunning(_ id: String) -> Bool { sessions[id] != nil }

    public func run(_ id: String, completion: @escaping (Result<LoomAppSession, LoomAppStoreError>) -> Void) {
        if let session = sessions[id] {
            if (try? store.manifest(id)) == session.manifest {
                session.reload()
                return completion(.success(session))
            }
            let remove = session.onEnd
            session.onEnd = { [weak self] ended in
                remove?(ended)
                self?.run(id, completion: completion)
            }
            return session.stop()
        }
        guard LoomPlatform.supportsUntrustedContent else {
            return completion(.failure(LoomAppStoreError("unavailable", "Loom apps need macOS 10.15 or later.")))
        }
        guard sessions.count < Self.maximumRunning else {
            return completion(.failure(LoomAppStoreError("busy", "Stop an app first: at most \(Self.maximumRunning) run at once.")))
        }
        guard !pendingConsent.contains(id) else {
            return completion(.failure(LoomAppStoreError("busy", "Telegram is waiting for the user to review this app.")))
        }
        let manifest: LoomAppManifest
        do {
            manifest = try store.manifest(id)
        } catch let error as LoomAppStoreError {
            return completion(.failure(error))
        } catch {
            return completion(.failure(LoomAppStoreError("invalid_manifest", error.localizedDescription)))
        }
        let approved = store.approved(id)
        let missing = Set(manifest.permissions).subtracting(approved)
        guard !missing.isEmpty else {
            return completion(launch(manifest, approved: approved))
        }
        pendingConsent.insert(id)
        hooks.consent(manifest, missing) { [weak self] allowed in
            guard let self else { return }
            self.pendingConsent.remove(id)
            guard allowed else {
                return completion(.failure(LoomAppStoreError("denied", "The user didn't allow \(manifest.title) to use \(missing.sorted().joined(separator: ", ")).")))
            }
            let granted = approved.union(missing)
            do {
                try self.store.approve(id, granted)
            } catch {
                return completion(.failure(LoomAppStoreError("store_failed", error.localizedDescription)))
            }
            completion(self.launch(manifest, approved: granted))
        }
    }

    public func stop(_ id: String) {
        sessions[id]?.stop()
    }

    public func stopAll() {
        for session in sessions.values {
            session.stop()
        }
    }

    public func sourceChanged(_ id: String) {
        sessions[id]?.reload()
    }

    public func setDark(_ dark: Bool) {
        for session in sessions.values {
            session.setDark(dark)
        }
    }

    private func launch(_ manifest: LoomAppManifest, approved: Set<String>) -> Result<LoomAppSession, LoomAppStoreError> {
        let session = LoomAppSession(manifest: manifest, approved: approved, store: store, hooks: hooks, helper: helper, extraArguments: extraArguments)
        session.onEnd = { [weak self] ended in
            guard let self, self.sessions[ended.id] === ended else { return }
            self.sessions.removeValue(forKey: ended.id)
            self.onChange?()
        }
        session.onLog = { [weak self] session, text in
            self?.onLog?(session.id, text)
        }
        do {
            try session.start()
        } catch let error as LoomAppStoreError {
            return .failure(error)
        } catch {
            return .failure(LoomAppStoreError("launch_failed", error.localizedDescription))
        }
        sessions[manifest.id] = session
        onChange?()
        return .success(session)
    }
}
