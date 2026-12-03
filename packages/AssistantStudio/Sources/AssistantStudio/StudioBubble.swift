import AppKit
import Foundation
@_spi(LoomTools) import Loom3D
import LoomCompilerXPC
import LoomCore
import LoomPlugins
@_spi(LoomTools) import LoomUI
import LoomWidgets

public struct StudioBubble: Equatable {
    public let project: String
    public let name: String
    public let entry: String
    public let files: [String: String]
    public let digest: String

    public static let maximumBytes = 384 << 10

    public var widgetPackage: LoomWidgetPackage? {
        LoomWidgetPackage(entry: entry, files: files.filter { LoomWidgetPackage.validPath($0.key) })
    }

    static func shippedPath(_ path: String) -> Bool {
        path == "plugin.json" || LoomWidgetPackage.validPath(path) ||
            (path.hasPrefix("l10n/") && path.hasSuffix(".json")) || (path.hasPrefix("tests/") && (path.hasSuffix(".test.loom") || path.hasSuffix(".mock.json")))
    }
}

enum StudioBubbleRenderer {
    static func package(_ files: [String: Data], manifest: LoomPluginManifest) throws -> LoomWidgetPackage {
        guard let entry = manifest.messageDocument else {
            throw StudioError("plugin.json has no message entry; add {\"point\": \"message\", \"id\": \"bubble\", \"document\": \"main\", \"title\": \"…\"}")
        }
        let documents = files.filter { LoomWidgetPackage.validPath($0.key) }.mapValues { String(decoding: $0, as: UTF8.self) }
        guard let package = LoomWidgetPackage(entry: entry, files: documents) else {
            throw StudioError.budget("a message bubble has at most \(LoomWidgetProfile.maximumPackageDocuments) documents")
        }
        guard case .success = LoomWidgetPayload.parse(entry: entry, files: documents, version: LoomWidgetPayload.supportedVersion, stateJSON: nil) else {
            throw StudioError.budget("a message bubble has at most 64 KiB per document and 256 KiB of documents in total")
        }
        return package
    }

    static func document(_ package: LoomWidgetPackage, compile: LoomPluginPackage.Compile) throws -> Document {
        try compile(package.source, package.entry) { try package.module($0, importer: $1) }
    }

    static func render(_ document: Document, dark: Bool, width: CGFloat, actions: [[String: Any]] = []) -> (view: LoomView, notes: [String]) {
        let theme: LoomTheme = dark ? .dark : .light
        let probe = LoomWidgetSession(document: document, state: [:], theme: theme, locale: "en", canRequest: false, ask: { _ in }, request: { _, done in done(.failure(.notAllowed)) })
        let height = probe.height(for: width, fixed: 0)
        let view = LoomView.withSoftwareSnapshot {
            LoomWidgetSession.makeView(document: document, state: [:], theme: theme, locale: "en", frame: NSRect(x: 0, y: 0, width: width, height: height))
        }
        view.setPlaybackActive(true)
        view.updateNow()
        var notes: [String] = []
        for action in actions {
            if let target = action["tap"] as? String {
                guard let element = view.findTappable(target) else { notes.append("nothing tappable matches \"\(target)\""); continue }
                view.tap(element)
            } else if let values = action["set"] as? [String: Any] {
                for (key, value) in values { view.runtime.set(key, StudioJSON.value(value)) }
            }
            view.updateNow()
        }
        return (view, notes)
    }

    static func capture(_ view: LoomView, directory: URL, name: String) throws -> [String: Any] {
        if let scene = view.plugin(LoomScenePlugin.self), scene.stats.metal {
            let captured = scene.withSnapshot { Result { try StudioCapture.describe(view, directory: directory, name: name) } }
            if let captured { return try captured.get() }
        }
        return try StudioCapture.describe(view, directory: directory, name: name)
    }

    static func smoke(_ document: Document, entry: LoomPluginManifest.Entry) -> [String: Any] {
        var result: [String: Any] = ["entry": entry.id, "point": entry.point.rawValue, "grants": [String]()]
        for dark in [false, true] {
            let diagnostics = LoomDiagnostics()
            var errors: [String] = []
            diagnostics.onEntry = { if $0.kind == "error" { errors.append($0.name) } }
            let view = diagnostics.withRecording { render(document, dark: dark, width: 360).view }
            view.setPlaybackActive(false)
            if let exceeded = view.runtime.exceeded {
                result["ok"] = false
                result["kind"] = "budget"
                result["error"] = "the bubble exceeds the game profile: \(exceeded)"
                return result
            }
            if let error = errors.first {
                result["ok"] = false
                result["error"] = "the bubble failed while rendering\(dark ? " in the night theme" : ""): \(error)"
                return result
            }
            result["elements"] = view.runtime.liveElements
            result["height"] = Int(view.bounds.height)
        }
        result["ok"] = true
        return result
    }
}

extension AssistantStudio {
    func bubbleDocument(_ files: [String: Data], manifest: LoomPluginManifest) throws -> Document {
        let package = try StudioBubbleRenderer.package(files, manifest: manifest)
        do {
            return try StudioBubbleRenderer.document(package, compile: environment.compileBubble)
        } catch let error as LoomCompilation.Failure {
            throw StudioFailure(reply: ["ok": false, "kind": "compile",
                                        "error": "\(package.entry):\(error.line):\(error.column): \(error.message)",
                                        "errors": [["file": package.entry, "line": error.line, "column": error.column, "message": error.message]],
                                        "hint": "A message bubble runs in the sandboxed game profile: only format, text, time, motion, p2d and g3d, no telegram, store, network or plugin calls, procedural art only."])
        }
    }

    public func bubble(_ id: String) throws -> StudioBubble {
        guard DraftStore.validPluginID(id) else { throw StudioError("id must look like assistant.<lowercase-name>") }
        let files = try seededBubbleFiles(id)
        guard tested[id] == LoomPluginPackage.hash(files) else {
            throw StudioError("run addon_test on \(id) first: only a tested project can be sent", kind: "untested")
        }
        let (package, stamped) = try self.package(id, files: files)
        guard package.manifest.messageEntry != nil, let entry = package.manifest.messageDocument else {
            throw StudioError("\(id) has no message entry in plugin.json; add one with point \"message\" to show it in the chat")
        }
        let shipped = stamped.filter { StudioBubble.shippedPath($0.key) }.mapValues { String(decoding: $0, as: UTF8.self) }
        guard shipped.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count }) <= StudioBubble.maximumBytes else {
            throw StudioError.budget("the project is larger than \(StudioBubble.maximumBytes >> 10) KiB of text")
        }
        return StudioBubble(project: id, name: package.manifest.name, entry: entry, files: shipped, digest: LoomPluginPackage.hash(files))
    }

    private func seededBubbleFiles(_ id: String) throws -> [String: Data] {
        if drafts.exists(id) { return try drafts.files(id) }
        if let item = ledger.item(id), let version = item.current?.version, let snapshot = ledger.snapshot(id, version: version) {
            return snapshot
        }
        throw StudioError("no project \(id); create it with addon_new kind bubble", kind: "missing")
    }

    public func installBubble(_ texts: [String: String], summary: String, completion: @escaping (Reply) -> Void) {
        let files = texts.filter { StudioBubble.shippedPath($0.key) }.mapValues { Data($0.utf8) }
        guard let manifest = files["plugin.json"].flatMap(StudioJSON.object), let id = manifest["id"] as? String, DraftStore.validPluginID(id) else {
            completion(Self.failure(StudioError("the message doesn't carry an add-on project")))
            return
        }
        do {
            try ensureNotForeign(id)
            let before = drafts.exists(id) ? try drafts.files(id) : [:]
            let after = before.filter { $0.key.hasPrefix("assets/") }.merging(files) { _, new in new }
            if after != before {
                _ = try edits.record(id, actor: "user", summary: "Installed the version shown in the chat", before: before, after: after) {
                    try drafts.replace(id, files: after)
                }
                notify(.draftChanged(id: id, actor: "user"))
            }
        } catch {
            completion(Self.failure(error))
            return
        }
        call("addon_test", ["id": id]) { [weak self] reply in
            guard let self else { return }
            guard reply["ok"] as? Bool == true, reply["passed"] as? Bool == true else {
                var failed = reply
                failed["ok"] = false
                if failed["error"] == nil { failed["error"] = "the project in this message doesn't pass its tests" }
                completion(failed)
                return
            }
            self.call("addon_apply", ["id": id, "summary": summary], completion: completion)
        }
    }
}
