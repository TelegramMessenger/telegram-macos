import Foundation
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomTools
@testable import LoomUI

struct EquivalenceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ScreenExample {
    var name: String
    var state: [String: Value] = [:]
    var functions: [String: Value] = [:]
    var events: [String: [Value]] = [:]
    var identifiesUnnamedTapsByPath = false
    var nestedTapContainers: Set<String> = []
    var orderedTapTargets = false
    var nestedTapImages: Set<String> = []
    var namedTapRoles: Set<String> = []
    var labeledTapParents: Set<String> = []
    var accessibilityTapRoles: Set<String> = []
    var presentationFunctions: Set<String> = []
    var observedSlots: Set<String> = []
    var presentationQueries: Set<String> = []
    var makeInitialState: (() -> [String: Value])?
    var makeLibrary: (ScreenObservations) -> LoomLibraries = { _ in LoomLibraries() }
}

final class ScreenObservations {
    let environment: LoomEnvironment

    init(environment: LoomEnvironment) {
        self.environment = environment
    }

    var calls: [[String: Any]] = []
    var failure: String?
    var effects: [[String: Any]] = []
    var finish: (() -> Void)?
    var scheduled = false
    var dismissed = false
    var hostPresentation: ((Document) -> [String: Value])?

    func call(_ name: String, _ arguments: [Value]) {
        if name == "ui.done" { dismissed = true }
        calls.append(["name": name, "args": arguments.map(Self.argument)])
    }

    private static func argument(_ value: Value) -> Any {
        switch value {
        case let .double(number): return ["$double": String(number)]
        case let .spans(spans): return ["$spans": argument(spans.asValueList())]
        case let .record(record):
            let fields = record.dictionary.mapValues(argument)
            if fields.keys.contains(where: { $0.hasPrefix("$") }) { return ["$record": fields] }
            return fields
        case let .list(items): return items.map(argument)
        default: return value.json
        }
    }

    func effect(_ name: String, _ arguments: [Value]) {
        effects.append(["afterCalls": calls.count, "name": name, "args": arguments.map(Self.argument)])
    }
}

struct ScreenSnapshot {
    let document: Document
    let registry: LoomLibraries

    init(file: URL) throws {
        registry = LoomTelegramLibraries.registry()
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        guard let binary = try LoomScreenBuild.compile(file: file, prelude: prelude, libraries: registry).binary else {
            throw EquivalenceError("Expected a screen document at " + file.path)
        }
        document = try Document(data: binary, limits: .bundled)
    }

    init(source: String) throws {
        registry = LoomTelegramLibraries.registry()
        document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: registry, trust: .app).encoded())
    }

    func render(_ example: ScreenExample, theme: LoomTheme, environment: LoomEnvironment, size: CGSize) throws -> [String: Any] {
        for name in example.functions.keys where registry.function(name) == nil {
            throw EquivalenceError("Unknown fixture function " + name)
        }
        let slots = Set(document.state.map(\.name))

        func fresh() throws -> (LoomView, ScreenObservations) {
            let log = ScreenObservations(environment: environment)
            let presenter = example.makeLibrary(log).resolve(document, trust: .app)
            let libraries = registry.merged(with: LoomLibraries())
            for (i, name) in document.functions.enumerated() {
                let value = example.functions[name]
                for function in registry.functions(named: name) {
                    switch function.kind {
                    case .source:
                        libraries.implementSource(name) { args, call, update in
                            log.call(name, args)
                            if let value { update(value) }
                            else if let source = presenter.sources[i] {
                                log.scheduled = true
                                return source(args, call, update)
                            }
                            else { log.failure = "Missing fixture for " + name }
                            return {}
                        }
                    case .pure:
                        libraries.implement(name) { args in
                            if !example.presentationFunctions.contains(name) && !example.presentationQueries.contains(name) { log.call(name, args) }
                            if let value { return value }
                            if let pure = presenter.pure[i] { return pure(args) }
                            log.failure = "Missing fixture for " + name
                            return .null
                        }
                    case .async:
                        libraries.implementAsync(name) { args, call in
                            log.scheduled = true
                            log.call(name, args)
                            if let value { call.reply(value) }
                            else if let action = presenter.asyncActions[i] { action(args, call) }
                            else {
                                log.failure = "Missing fixture for " + name
                                call.reply()
                            }
                        }
                    case .action:
                        libraries.implementAction(name) { args, call in
                            log.call(name, args)
                            if let action = presenter.actions[i] {
                                log.scheduled = true
                                action(args, call)
                            }
                        }
                    }
                }
            }
            var context = LoomUIContext(theme: theme, localize: environment.localized)
            context.libraries = libraries
            context.virtualizesLists = false
            var state = example.state.merging(example.makeInitialState?() ?? [:]) { _, model in model }
            for key in state.keys where !slots.contains(key) { throw EquivalenceError("Unknown state slot " + key) }
            if let slot = document.meta["widthState"]?.asString { state[slot] = .int(Int(size.width)) }
            if let slot = document.meta["heightState"]?.asString { state[slot] = .int(Int(size.height)) }
            let view = LoomView(document: document, theme: theme, environment: environment, initialState: state,
                                frame: CGRect(origin: .zero, size: size), native: context, trust: .app,
                                startsSources: false, rendersInitially: false)
            view.runtime.activateSources()
            try Self.settle(view.runtime, log: log)
            LayoutEngine(measurer: TextSystem(theme: theme)).layout(view.runtime.root, in: size)
            if let error = log.failure ?? view.runtime.exceeded { throw EquivalenceError(error) }
            log.calls.removeAll()
            log.effects.removeAll()
            return (view, log)
        }

        func observedState(_ runtime: LoomRuntime) throws -> [String: Any] {
            try Dictionary(uniqueKeysWithValues: example.observedSlots.map { name in
                guard let value = runtime.value(of: name) else { throw EquivalenceError("Unknown observed slot " + name) }
                return (name, value.json)
            })
        }

        let (original, observations) = try fresh()
        func targets(_ root: Element) throws -> [String: Element] {
            var elements: [String: Element] = [:]
            var nestedTapCounts: [String: Int] = [:]
            var invalid: String?
            func visit(_ element: Element, parentID: String, path: String) {
                let elementID = element.style.id
                let owner = elementID.isEmpty ? parentID : elementID
                for (index, child) in element.children.enumerated() {
                    visit(child, parentID: owner, path: "\(path)/\(index)")
                }
                guard element.style.onTap != nil else { return }
                let image = element.style.image
                let name: String
                if !elementID.isEmpty {
                    name = elementID
                } else if example.nestedTapContainers.contains(parentID) {
                    name = parentID + "/tap-" + String(nestedTapCounts[parentID, default: 0])
                    nestedTapCounts[parentID, default: 0] += 1
                } else if !parentID.isEmpty && example.nestedTapImages.contains(image) {
                    name = parentID + "/" + image
                } else if !parentID.isEmpty && example.labeledTapParents.contains(parentID), !element.style.accessibilityLabel.isEmpty {
                    name = parentID + "/" + element.style.accessibilityLabel
                } else if example.namedTapRoles.contains(element.style.accessibilityRole), !element.style.accessibilityLabel.isEmpty {
                    name = [parentID, element.style.accessibilityRole, element.style.accessibilityLabel].joined(separator: "/")
                } else if example.accessibilityTapRoles.contains(element.style.accessibilityRole), !element.style.accessibilityLabel.isEmpty {
                    name = element.style.accessibilityRole + "/" + element.style.accessibilityLabel
                } else if example.identifiesUnnamedTapsByPath {
                    name = path
                } else {
                    name = ""
                }
                let id = example.orderedTapTargets ? "\(elements.count) \(name)" : name
                if id.isEmpty || elements.updateValue(element, forKey: id) != nil {
                    invalid = id.isEmpty ? "Tap handler without an id (\(element.kind))" : "Duplicate tap id " + id
                }
            }
            visit(root, parentID: "", path: "root")
            if let invalid { throw EquivalenceError(invalid) }
            return elements
        }

        let tree = Self.node(original.runtime.root, theme: theme)
        let initialJSON = try JSONSerialization.data(withJSONObject: tree, options: [.sortedKeys])
        var interactions: [String: Any] = [:]
        func observe(_ key: String, perform: (LoomRuntime) throws -> Void) throws {
            var view: LoomView?
            let log: ScreenObservations
            (view, log) = try fresh()
            if let runtime = view?.runtime {
                try perform(runtime)
                try Self.settle(runtime, log: log)
            }
            if log.dismissed { view = nil }
            if let finish = log.finish {
                log.finish = nil
                finish()
                log.scheduled = true
                try Self.settle(view?.runtime, log: log)
            }
            if let error = log.failure ?? view?.runtime.exceeded { throw EquivalenceError(error) }
            var result: [String: Any] = ["calls": log.calls, "effects": log.effects]
            if let runtime = view?.runtime {
                if !example.observedSlots.isEmpty { result["state"] = try observedState(runtime) }
                LayoutEngine(measurer: TextSystem(theme: theme)).layout(runtime.root, in: size)
                let after = Self.node(runtime.root, theme: theme)
                if try JSONSerialization.data(withJSONObject: after, options: [.sortedKeys]) != initialJSON { result["tree"] = after }
            } else {
                result["dismissed"] = true
            }
            interactions[key] = result
        }
        for id in try targets(original.runtime.root).keys.sorted() {
            try observe("tap " + id) { runtime in
                guard let element = try targets(runtime.root)[id], let action = element.style.onTap else {
                    throw EquivalenceError("Tap target disappeared: " + id)
                }
                runtime.perform(action: action, on: element)
            }
        }
        for (name, arguments) in example.events.sorted(by: { $0.key < $1.key }) {
            try observe("event " + name) { runtime in
                guard runtime.handle(name, arguments) else { throw EquivalenceError("Unhandled event " + name) }
            }
        }
        var result: [String: Any] = ["title": environment.localized(document.title), "meta": document.meta.dictionary.mapValues(\.json),
                                     "tree": tree, "interactions": interactions]
        if !example.observedSlots.isEmpty { result["state"] = try observedState(original.runtime) }
        if let presentation = observations.hostPresentation { result["hostPresentation"] = presentation(document).mapValues(\.json) }
        return result
    }

    private static func settle(_ runtime: LoomRuntime?, log: ScreenObservations) throws {
        _ = runtime?.flush()
        let deadline = Date(timeIntervalSinceNow: 1)
        for _ in 0..<32 {
            if !log.scheduled && (runtime?.pendingAwaitCount ?? 0) == 0 { return }
            log.scheduled = false
            var drained = false
            DispatchQueue.main.async { drained = true }
            while !drained && Date() < deadline {
                _ = RunLoop.main.run(mode: .default, before: deadline)
            }
            guard drained else { throw EquivalenceError("Timed out draining the fixture's main-queue callbacks") }
            _ = runtime?.flush()
        }
        throw EquivalenceError("The fixture left queued callbacks or an unfinished await")
    }

    private static func children(of element: Element, theme: LoomTheme, visible: Bool, enabled: Bool) -> [[String: Any]] {
        element.children.flatMap { child -> [[String: Any]] in
            if child.kind.isTransparent, child.style.id.isEmpty, child.style.onTap == nil {
                return children(of: child, theme: theme, visible: visible && !child.style.hidden && child.style.opacity > 0,
                                enabled: enabled && !child.style.disabled)
            }
            return [node(child, theme: theme, visible: visible, enabled: enabled)]
        }
    }

    private static func node(_ element: Element, theme: LoomTheme, visible: Bool = true, enabled: Bool = true) -> [String: Any] {
        let style = element.style
        let visible = visible && !style.hidden && style.opacity > 0 && !element.isInactiveAlternative
        let enabled = enabled && !style.disabled
        let frame = element.frame
        var result: [String: Any] = [
            "kind": String(describing: element.kind), "id": style.id, "visible": visible, "enabled": enabled,
            "frame": [frame.minX, frame.minY, frame.width, frame.height].map { Int($0.rounded()) },
            "children": children(of: element, theme: theme, visible: visible, enabled: enabled),
        ]
        if element.kind == .text || style.fontSet {
            let font = element.effectiveFont
            var fields: [String: Any] = ["lineLimit": style.lineLimit, "alignment": String(describing: style.textAlign)]
            fields["style"] = font.style
            fields["size"] = font.size
            fields["weight"] = font.weight
            fields["monospaced"] = font.monospaced
            result["font"] = fields
            if !style.markdown.isEmpty { result["markdown"] = style.markdown }
        }
        if style.smoothFonts { result["smoothFonts"] = true }
        if element.kind == .media, !style.steps.isNull { result["steps"] = style.steps.json }
        if element.kind == .tokenField {
            result["tokens"] = style.steps.json
            result["failedTokens"] = style.markers.json
        }
        if style.onTap != nil { result["tap"] = true }
        if style.hidden { result["hidden"] = true }
        if style.disabled { result["disabled"] = true }
        if style.opacity != 1 { result["opacity"] = style.opacity }
        let strings = ["text": style.text, "placeholder": style.placeholder, "image": style.image, "hoverImage": style.hoverImage,
                       "pressImage": style.pressImage, "label": style.accessibilityLabel, "role": style.accessibilityRole,
                       "help": style.accessibilityHelp, "tooltip": style.tooltip, "checkmark": style.checkmark]
        for (key, text) in strings where !text.isEmpty { result[key] = text }
        if let selected = style.accessibilitySelected {
            result["selected"] = selected
        } else if style.accessibilityRole == "radioButton", case let .bool(checked) = style.accessibilityValue {
            result["selected"] = checked
        } else if element.kind == .toggle || !style.checkmark.isEmpty {
            result["selected"] = style.value != 0
        }
        if !style.accessibilityValue.isNull { result["accessibilityValue"] = style.accessibilityValue.json }
        if element.kind == .segments {
            result["segments"] = LoomSegmentOption.read(style.steps).map { ["id": $0.id, "title": $0.title, "icon": $0.icon] }
        }
        if style.value != 0 || [.toggle, .segments].contains(element.kind) { result["value"] = style.value }
        for (key, value) in [("spans", style.spans), ("rich", style.rich), ("gradient", style.gradient)] where !value.isNull {
            result[key] = value.json
        }
        let colors = ["foreground": style.foreground, "background": style.background, "tint": style.tint,
                      "border": style.borderColor, "disabledTint": style.disabledTint, "offTint": style.offTint,
                      "pressColor": style.pressColor, "hoverColor": style.hoverColor, "hoverTint": style.hoverTint,
                      "pressTint": style.pressTint, "markdownInk": style.markdownInk]
        for (key, reference) in colors {
            guard let reference else { continue }
            var color: [String: Any] = ["token": reference.string]
            color["rgba"] = theme.colorOrNil(reference)?.components?.map { Int(($0 * 255).rounded()) }
            result[key] = color
        }
        return result
    }
}
