import AppKit
import PlatformServices
import LoomCore
import LoomUI

@available(macOS 12, *)
final class CanvasMediaSelectionSurface {
    struct Region: Equatable {
        let key: String
        let block: String
        var tile: Int? = nil
        let frame: CGRect

        var value: Value {
            .record([
                "key": .string(key), "block": .string(block), "tile": tile.map(Value.int) ?? .null,
                "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height)
            ])
        }
    }

    private final class Native {
        weak var view: LoomHost?
        init(_ view: LoomHost) { self.view = view }
    }

    private enum Entry {
        case native(Native)
        case region(Region)
    }

    private enum Hit {
        case native(NSView)
        case region(Region)
    }

    private static let document = RichEditorLoom.requiredDocument("rich.editor.media-selection")

    let view: LoomView
    private var entries: [Entry] = []
    private var projected: [String: CALayer] = [:]
    private var regionsDirty = true
    private let projectionFloor = CALayer()
    private var needsProjectionOrder = false
    private var isProjecting = false
    private var layerOrder: NSKeyValueObservation?

    init(select: @escaping (String, Int?) -> Void) {
        view = LoomView(document: Self.document, trust: .app, startsSources: false, rendersInitially: false)
        view.usesAppKitAccessibility = true
        view.layer?.insertSublayer(projectionFloor, at: 0)
        view.hostHitTest = { [weak self] point, _ in
            guard let self else { return nil }
            switch self.hit(at: self.view.convert(point, from: self.view.superview)) {
            case let .native(target)?: return target
            case .region?: return self.view
            case nil: return nil
            }
        }
        view.onHostPrimaryPointer = { [weak self] event, point in
            guard let self else { return false }
            switch event.type {
            case .leftMouseDown:
                guard case let .region(region)? = self.hit(at: point) else { return false }
                return self.view.runtime.handle("pointerDown", [.string(region.key)], directInput: true)
            case .leftMouseDragged:
                self.view.nextResponder?.mouseDragged(with: event)
                return true
            case .leftMouseUp:
                self.view.nextResponder?.mouseUp(with: event)
                return true
            default:
                return false
            }
        }
        view.onEmit = { name, facts in
            guard name == "select", facts.count == 2, let block = facts[0].asString else { return }
            select(block, facts[1].asInt)
        }
        view.onUpdate = { [weak self] _ in self?.projectHighlights() }
    }

    private func hit(at point: CGPoint) -> Hit? {
        for entry in entries.reversed() {
            switch entry {
            case let .native(native):
                if let child = native.view?.appKitView, child.superview === view, let result = child.hitTest(point) { return .native(result) }
            case let .region(region):
                if region.frame.contains(point) { return .region(region) }
            }
        }
        return nil
    }

    func addNative(_ child: LoomHost) {
        entries.removeAll { entry in
            guard case let .native(native) = entry else { return false }
            return native.view == nil || native.view === child
        }
        entries.append(.native(Native(child)))
        needsProjectionOrder = true
        if let child = child.appKitView { view.addSubview(child, positioned: .above, relativeTo: nil) }
    }

    func removeNative(_ child: LoomHost) {
        entries.removeAll { entry in
            guard case let .native(native) = entry else { return false }
            return native.view == nil || native.view === child
        }
        needsProjectionOrder = true
        child.removeFromSuperview()
    }

    func setSingle(_ region: Region, above child: NSView) {
        if let index = entries.firstIndex(where: { entry in
            guard case let .region(current) = entry else { return false }
            return current.key == region.key
        }) {
            guard case let .region(previous) = entries[index], previous != region else { return }
            entries[index] = .region(region)
            regionsDirty = true
        } else if let index = entries.firstIndex(where: { entry in
            guard case let .native(native) = entry else { return false }
            return native.view === child
        }) {
            entries.insert(.region(region), at: index + 1)
            regionsDirty = true
            needsProjectionOrder = true
        }
    }

    func setCollage(_ regions: [Region]) {
        let keys = Set(regions.map(\.key))
        entries.removeAll { entry in
            guard case let .region(region) = entry, region.tile != nil else { return false }
            if !keys.contains(region.key) { projected.removeValue(forKey: region.key)?.removeFromSuperlayer() }
            return true
        }
        entries.append(contentsOf: regions.map(Entry.region))
        regionsDirty = true
        needsProjectionOrder = true
    }

    func removeSelection(_ key: String) {
        entries.removeAll { entry in
            guard case let .region(region) = entry else { return false }
            return region.key == key
        }
        projected.removeValue(forKey: key)?.removeFromSuperlayer()
        if projected.isEmpty { layerOrder = nil }
        regionsDirty = true
    }

    func update(positions: [String: Value], selection: [Value], focused: Bool, group: String?, tile: Int?,
                focusedColor: CGColor, unfocusedColor: CGColor) {
        view.performPresentationUpdate {
            if regionsDirty {
                let regions = entries.compactMap { entry -> Value? in
                    guard case let .region(region) = entry else { return nil }
                    return region.value
                }
                view.runtime.set("regions", .list(regions))
                regionsDirty = false
            }
            let colors = ["clear": NSColor.clear.cgColor, "mediaSelectionFocused": focusedColor,
                          "mediaSelectionUnfocused": unfocusedColor]
            if colors != view.theme.colors {
                view.theme = LoomTheme(colors: colors, isDark: false)
            }
            view.runtime.set("positions", .record(LoomRecord(positions)))
            view.runtime.set("selection", .list(selection))
            view.runtime.set("focused", .bool(focused))
            view.runtime.set("selectedGroup", group.map(Value.string) ?? .null)
            view.runtime.set("selectedTile", tile.map(Value.int) ?? .null)
            view.updateNow()
        }
        if needsProjectionOrder { projectHighlights() }
    }

    func selectionFrame(_ key: String) -> CGRect? {
        for case let .region(region) in entries where region.key == key { return region.frame }
        return nil
    }

    private func projectHighlights(reorder: Bool = false) {
        guard !isProjecting, let parent = view.layer else { return }
        isProjecting = true
        defer { isProjecting = false }
        var painted: [String: CALayer] = [:]
        view.runtime.root.forEachDescendant { element in
            if element.style.id.hasPrefix("ink:"), let layer = element.renderObject as? CALayer {
                painted[String(element.style.id.dropFirst(4))] = layer
            }
        }
        Platform.current.compositor.begin(animated: false)
        for (key, old) in projected where painted[key] !== old { old.removeFromSuperlayer() }
        var predecessor = projectionFloor
        for entry in entries {
            switch entry {
            case let .native(native):
                if let child = native.view?.appKitView?.layer, child.superlayer === parent { predecessor = child }
            case let .region(region):
                guard let layer = painted[region.key] else { continue }
                if layer.superlayer !== parent || needsProjectionOrder || reorder {
                    parent.insertSublayer(layer, above: predecessor)
                }
                let frame = view.backingAlignedRect(region.frame, options: .alignAllEdgesOutward)
                if layer.frame != frame { layer.frame = frame }
                layer.allowsEdgeAntialiasing = false
                predecessor = layer
            }
        }
        projected = painted
        needsProjectionOrder = false
        if painted.isEmpty {
            layerOrder = nil
        } else if layerOrder == nil {
            layerOrder = parent.observe(\.sublayers) { [weak self] _, _ in
                guard let self, !self.needsProjectionOrder, !self.projected.isEmpty else { return }
                self.projectHighlights(reorder: true)
            }
        }
        Platform.current.compositor.commit()
    }
}
