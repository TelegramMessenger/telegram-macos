import Cocoa
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomTools
import LoomUI
import LoomUpdates
import SettingsUI

enum LoomEditorPermissions {
    struct Capability: Hashable {
        let kind: String
        let id: String

        var triggers: Bool { kind != "store" }

        var order: Int {
            ["read", "write", "links", "navigate", "app", "store"].firstIndex(of: kind) ?? 6
        }

        var record: Value {
            .record(["kind": .string(kind), "id": .string(id)])
        }
    }

    private final class Approval {
        let source: String
        let capabilities: Set<Capability>

        init(source: String, capabilities: Set<Capability>) {
            self.source = source
            self.capabilities = capabilities
        }
    }

    private static let engineLibraries: Set<String> = ["audio", "events", "finder", "format", "g3d", "inbox", "journal", "mock", "motion", "p2d", "scroll", "text", "time", "ui"]
    private static let navigation: Set<String> = ["ui.push", "ui.open", "finder.open"]
    private static let webLibraries: Set<String> = ["inputURL", "webApp", "webGame", "webTransfer", "webpage", "website"]
    private static let webWords = ["url", "link", "fetch", "http", "web"]
    private static let persistedKey = "LoomEditorPermissions.v1"
    private static let approvals = NSMapTable<AnyObject, Approval>.weakToStrongObjects()
    private static var session = Set<String>()
    private static var sheets: [ObjectIdentifier: LoomEmbeddedScreen] = [:]

    static func install() {
        LoomEditorView.consent = LoomEditorConsent(check: check, review: review)
        DeveloperLoomTools.resetPermissions = { reset() }
    }

    static func capabilities(_ document: Document) -> [Capability] {
        var found = Set<Capability>()
        var features = Set<String>()
        for name in document.functions {
            guard let dot = name.firstIndex(of: ".") else { continue }
            let library = String(name[..<dot])
            if let source = TelegramReadSource(rawValue: name) {
                let permission = source.permission.rawValue
                found.insert(Capability(kind: "read", id: permission.hasSuffix(".read") ? String(permission.dropLast(".read".count)) : permission))
            } else if let operation = TelegramWriteOperation(rawValue: name) {
                found.insert(Capability(kind: "write", id: operation.permission.rawValue))
            } else if library == "store" {
                found.insert(Capability(kind: "store", id: "store"))
            } else if navigation.contains(name) {
                found.insert(Capability(kind: "navigate", id: "navigate"))
            } else if engineLibraries.contains(library) {
                continue
            } else if library == "navigate" {
                found.insert(name == "navigate.link" ? Capability(kind: "links", id: "links") : Capability(kind: "navigate", id: "navigate"))
            } else if webLibraries.contains(library) || webWords.contains(where: name.lowercased().contains) {
                found.insert(Capability(kind: "links", id: "links"))
            } else {
                features.insert(library)
            }
        }
        if !features.isEmpty {
            found.insert(Capability(kind: "app", id: features.sorted().joined(separator: ", ")))
        }
        return found.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    private static func check(_ editor: LoomConsentSubject, _ document: Document, _ source: String) -> LoomEditorConsentState {
        let found = Set(capabilities(document))
        let required = found.filter(\.triggers)
        let configuration = editor.configuration
        if required.isEmpty || configuration.trustedSource == source || isApproved(key(source, required), consentKey: configuration.consentKey) {
            approvals.setObject(Approval(source: source, capabilities: found), forKey: editor)
            return .allowed
        }
        if let previous = approvals.object(forKey: editor), required.isSubset(of: previous.capabilities), isEdit(of: previous.source, source) {
            approvals.setObject(Approval(source: source, capabilities: previous.capabilities.union(found)), forKey: editor)
            return .allowed
        }
        return .blocked(title: L.loomDeveloper.consentBlockedTitle, detail: L.loomDeveloper.consentBlockedDetail)
    }

    private static func review(_ editor: LoomConsentSubject, _ document: Document, _ source: String, _ approved: @escaping () -> Void) {
        guard let window = editor.window, window.attachedSheet == nil, let entry = LoomScreenRegistry.entry("developer.loomconsent") else { return }
        let found = capabilities(document)
        let required = Set(found.filter(\.triggers))
        let configuration = editor.configuration
        let state: [String: Value] = [
            "origin": .string(configuration.title + " · " + origin(configuration)),
            "grants": .list(found.map(\.record)),
        ]
        guard let screen = LoomEmbeddedScreen(entry.source, environment: telegramLoomUI, account: nil, frame: NSRect(x: 0, y: 0, width: 460, height: 540), state: state) else { return }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = screen.view
        let id = ObjectIdentifier(sheet)
        screen.onEvent = { [weak window, weak sheet] name, _ in
            guard name == "accept" || name == "cancel", let sheet else { return }
            window?.endSheet(sheet)
            sheets[id] = nil
            guard name == "accept" else { return }
            approve(key(source, required), consentKey: configuration.consentKey)
            approved()
        }
        sheets[id] = screen
        window.beginSheet(sheet)
    }

    private static func origin(_ configuration: LoomEditorConfiguration) -> String {
        if configuration.consentKey != nil {
            return L.loomDeveloper.consentOriginDemo(LoomDemoCatalog.repository)
        }
        if configuration.trustedSource != nil {
            return L.loomDeveloper.consentOriginScreen
        }
        return L.loomDeveloper.consentOriginTyped
    }

    private static func key(_ source: String, _ capabilities: Set<Capability>) -> String {
        LoomUpdateFormat.sha256(Data(source.utf8)) + "|" + capabilities.sorted { ($0.order, $0.id) < ($1.order, $1.id) }.map { $0.kind + ":" + $0.id }.joined(separator: ",")
    }

    private static func isApproved(_ key: String, consentKey: String?) -> Bool {
        if session.contains(key) { return true }
        guard let consentKey else { return false }
        return persisted[consentKey] == key
    }

    private static func approve(_ key: String, consentKey: String?) {
        if let consentKey {
            var values = persisted
            values[consentKey] = key
            UserDefaults.standard.set(values, forKey: persistedKey)
        } else {
            session.insert(key)
        }
    }

    private static var persisted: [String: String] {
        UserDefaults.standard.dictionary(forKey: persistedKey) as? [String: String] ?? [:]
    }

    private static func isEdit(of old: String, _ new: String) -> Bool {
        let before = Array(old.utf16)
        let after = Array(new.utf16)
        let limit = min(before.count, after.count)
        var prefix = 0
        while prefix < limit, before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, before[before.count - 1 - suffix] == after[after.count - 1 - suffix] { suffix += 1 }
        let changed = max(before.count, after.count) - prefix - suffix
        return changed <= max(400, before.count / 4)
    }

    static func reset() {
        session.removeAll()
        approvals.removeAllObjects()
        UserDefaults.standard.removeObject(forKey: persistedKey)
        LoomEditorView.recheckConsent()
    }
}
