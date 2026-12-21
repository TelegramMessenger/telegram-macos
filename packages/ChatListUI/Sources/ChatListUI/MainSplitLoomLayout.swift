import CoreGraphics
import Foundation
import InputDataUI
import LoomCore
import LoomUI

final class MainLayoutReply: LoomRuntimeDelegate {
    private let event: String
    private var value: Value = .null

    private init(event: String) { self.event = event }

    static func read(_ document: Document, _ handler: String, _ arguments: [Value], event: String) -> Value {
        let reply = MainLayoutReply(event: event)
        #if DEBUG
        let runtime = LoomDiagnostics().withRecording { LoomRuntime(document: document, trust: .app) }
        #else
        let runtime = LoomRuntime(document: document, trust: .app)
        #endif
        runtime.delegate = reply
        guard runtime.handle(handler, arguments) else { return .null }
        return reply.value
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        if name == event { value = args.first ?? .null }
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
}

public struct MainSplitLoomLayout: Equatable {
    private static let id = "main.split"
    private static let source = LoomScreenSource.bundled(id: id, bundle: .module)

    public static var overrides: (() -> LoomScreenResolver)?

    public let navigationTabHeight: CGFloat?
    public let sidebarWidth: CGFloat?
    public let sidebarSide: LoomSplitSidebarSide
    public let foldersSide: LoomSplitSidebarSide
    public let foldersWidth: CGFloat
    public let foldersCollapsedWidth: CGFloat
    public let foldersUnderWindowButtons: Bool

    init(document: Document?, layoutDocument: Document?) {
        var metadata = document?.meta ?? LoomRecord()
        if let split = LoomSkinHost.split {
            for (key, value) in split { metadata[key] = value }
        }
        let layout: LoomRecord
        if let layoutDocument, case let .record(result) = MainLayoutReply.read(layoutDocument, "resolveMainSplit", [.record(metadata)], event: "mainSplitLayout") {
            layout = result
        } else {
            layout = LoomRecord()
        }
        navigationTabHeight = layout["navigationTabHeight"]?.asFiniteDouble.map { CGFloat($0) }
        sidebarWidth = layout["sidebarWidth"]?.asFiniteDouble.map { CGFloat($0) }
        sidebarSide = layout["layout"]?.asString.flatMap(LoomSplitSidebarSide.init(rawValue:)) ?? .leading
        foldersSide = layout["foldersSide"]?.asString.flatMap(LoomSplitSidebarSide.init(rawValue:)) ?? .leading
        foldersWidth = CGFloat(layout["foldersWidth"]?.asFiniteDouble ?? 90)
        foldersCollapsedWidth = CGFloat(layout["foldersCollapsedWidth"]?.asFiniteDouble ?? 90)
        foldersUnderWindowButtons = layout["foldersUnderWindowButtons"]?.isTruthy ?? true
    }

    public static var current: Self {
        Self(document: document())
    }

    init(document: Document?) {
        self.init(document: document, layoutDocument: Self.bundledLayoutDocument)
    }

    private static let bundledLayoutDocument: Document? = {
        if let url = Bundle.module.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"),
           let data = try? Data(contentsOf: url),
           let document = try? Document(data: data, limits: .bundled) {
            return document
        }
        guard let text = source.bundledSource else { return nil }
        return try? LoomScreenSource.source(text).document()
    }()

    private static func document() -> Document? {
        #if DEBUG
        let baseline = try? source.developmentDocument()
        #else
        let baseline = try? source.bundledDocument()
        #endif
        guard let baseline, let resolver = overrides?(), resolver.overrideTrust != .app else {
            return baseline
        }
        let (document, origin) = resolver.resolve(id: id, bundled: baseline)
        if case .rejectedOverride = origin {
            return baseline
        }
        return document
    }

    public final class Observation {
        #if DEBUG
        fileprivate var development: LoomScreenSource.DevelopmentObservation?
        #endif
        fileprivate var override: LoomOverrideWatcher.Subscription?
        fileprivate var skin: NSObjectProtocol?
        deinit {
            if let skin { NotificationCenter.default.removeObserver(skin) }
        }
    }

    public static func observe(_ apply: @escaping (Self) -> Void) -> Observation {
        let observation = Observation()
        observation.skin = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { _ in apply(current) }
        #if DEBUG
        observation.development = source.observeDevelopment { _ in
            apply(current)
        }
        #endif
        if let resolver = overrides?(), resolver.overrideTrust != .app, let directory = resolver.directory {
            observation.override = LoomOverrideWatcher.shared(directory).observe(id: id, prepare: {}) { _ in apply(current) }
        }
        return observation
    }
}
