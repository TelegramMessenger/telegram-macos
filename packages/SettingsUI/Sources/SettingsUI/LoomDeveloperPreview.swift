import Cocoa
import AssistantStudio
import LoomCore
import LoomTools

public enum LoomDeveloperPreviewTarget {
    case screen(id: String, source: String)
    case demo(LoomGalleryPage)
}

extension LoomDeveloperHooks {
    public static var previewConfiguration: ((LoomDeveloperPreviewTarget) -> LoomEditorConfiguration?)?
}

extension LoomDeveloperWorkspace {
    func previewTarget() -> LoomDeveloperPreviewTarget? {
        guard let key else { return nil }
        switch kind {
        case .addon: return nil
        case .screen: return .screen(id: LoomDeveloperKind.id(key), source: editor.text)
        case .demo: return demos.page(key).map { .demo($0) }
        }
    }

    func refreshPreview(restart: Bool = false) {
        guard let key, let target = previewTarget(), let make = LoomDeveloperHooks.previewConfiguration,
              let configuration = make(target) else {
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
        previewKey = key
        if let pane = previewPane {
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
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss.SSS"
        let state: [Value] = pane.stateSlots.prefix(64).map { slot -> Value in
            .record(["name": .string(slot.name), "value": .string(String(slot.value.prefix(400)))])
        }
        let recent = Array(pane.events.suffix(80).reversed())
        var events: [Value] = []
        for (index, event) in recent.enumerated() {
            var row: [String: Value] = [:]
            row["index"] = .int(index)
            row["time"] = .string(time.string(from: event.time))
            row["name"] = .string(event.name)
            row["args"] = .string(String(event.arguments.prefix(400)))
            events.append(.record(LoomRecord(row)))
        }
        var tree: [Value] = []
        for row in pane.treeRows.prefix(240) {
            let frame = String(format: "%.0f, %.0f  %.0f×%.0f", row.frame.minX, row.frame.minY, row.frame.width, row.frame.height)
            var fields: [String: Value] = [:]
            fields["index"] = .int(row.index)
            fields["depth"] = .int(row.depth)
            fields["kind"] = .string(row.kind)
            fields["id"] = .string(row.identifier)
            fields["frame"] = .string(frame)
            fields["layers"] = .int(row.layers)
            fields["flags"] = .string(row.flags)
            tree.append(.record(LoomRecord(fields)))
        }
        var fields: [String: Value] = [:]
        fields["available"] = .bool(true)
        fields["error"] = .string(pane.error ?? "")
        fields["blocked"] = .string(pane.blocked?.title ?? "")
        fields["state"] = .list(state)
        fields["events"] = .list(events)
        fields["tree"] = .list(tree)
        return .record(LoomRecord(fields))
    }

    func installPreviewActions(_ libraries: LoomLibraries) {
        libraries.implementAction("loomdev.setPreviewState") { [weak self] args, _ in
            guard let self, args.count == 2 else { return }
            do {
                try self.previewPane?.setState(args[0].text, literal: args[1].text)
            } catch {
                self.notice = self.describe(error)
                self.publish()
            }
        }
        libraries.implementAction("loomdev.clearEvents") { [weak self] _, _ in
            self?.previewPane?.clearEvents()
        }
        libraries.implementAction("loomdev.reviewPermissions") { [weak self] _, _ in
            self?.previewPane?.reviewConsent()
        }
        libraries.implementAction("loomdev.restartPreview") { [weak self] _, _ in
            self?.refreshPreview(restart: true)
        }
    }
}
