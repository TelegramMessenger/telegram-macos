import Foundation
import AssistantStudio
import LoomCore
import LoomTools

public enum LoomDeveloperPreviewTarget {
    case screen(id: String, source: String)
    case demo(LoomGalleryPage)
    case file(name: String, source: String)

    func configuration() -> LoomEditorConfiguration? {
        guard let configuration = LoomDeveloperHooks.previewConfiguration?(self) else { return nil }
        guard case .file = self else { return configuration }
        return configuration.trust == .untrusted && configuration.trustedSource == nil && configuration.consentKey == nil ? configuration : nil
    }
}

extension LoomDeveloperHooks {
    public static var previewConfiguration: ((LoomDeveloperPreviewTarget) -> LoomEditorConfiguration?)?
}

extension LoomDeveloperWorkspace {
    func previewTarget() -> LoomDeveloperPreviewTarget? {
        guard let key else { return nil }
        switch kind {
        case .addon, .skin: return nil
        case .screen: return .screen(id: LoomDeveloperKind.id(key), source: editor.text)
        case .demo: return demos.page(key).map { .demo($0) }
        case .file: return file.map { .file(name: $0.name, source: $0.source) }
        }
    }

    func refreshPreview(restart: Bool = false) {
        guard window != nil, let key, let configuration = previewTarget()?.configuration() else {
            previewPane?.release()
            previewPane?.removeFromSuperview()
            previewPane = nil
            previewKey = nil
            return
        }
        if let pane = previewPane, previewKey == key, !restart {
            pane.update(source: editor.text, immediately: true)
            return
        }
        let opened = previewKey != key
        previewKey = key
        if let pane = previewPane {
            if opened { DeveloperLoomTools.forgetApproval(of: pane) }
            pane.configure(configuration)
        } else {
            let pane = LoomPreviewPane(configuration: configuration)
            pane.onChange = { [weak self] in self?.publish() }
            previewPane = pane
            pane.update(source: configuration.source, immediately: true)
        }
    }

    func previewEdited(_ text: String) {
        guard previewPane != nil, previewKey == key else { return }
        previewPane?.update(source: text)
    }

    func previewValue() -> Value {
        guard let pane = previewPane else { return .record(["available": .bool(false)]) }
        let state: [Value] = pane.stateSlots.prefix(64).map { slot -> Value in
            .record(["name": .string(slot.name), "value": .string(String(slot.value.prefix(400)))])
        }
        let events = pane.events.suffix(80).reversed().enumerated().map { index, event -> Value in
            .record(["index": .int(index), "time": .double(event.time.timeIntervalSince1970), "name": .string(event.name), "args": .string(String(event.arguments.prefix(400)))])
        }
        let tree = pane.treeRows.prefix(240).map { row -> Value in
            let frame = [row.frame.minX, row.frame.minY, row.frame.width, row.frame.height].map { Value.double(Double($0)) }
            return .record(["index": .int(row.index), "depth": .int(row.depth), "kind": .string(row.kind), "id": .string(row.identifier), "frame": .list(frame), "layers": .int(row.layers), "flags": .string(row.flags)])
        }
        return .record(["available": .bool(true), "error": .string(pane.error ?? ""), "blocked": .string(pane.blocked?.title ?? ""), "state": .list(state), "events": .list(events), "tree": .list(tree)])
    }
}
