import AppKit
import InputDataUI
import LoomCore
import LoomUI

public struct MainSplitLoomLayout: Equatable {
    private static let id = "main.split"
    private static let source = LoomScreenSource.bundled(id: id, bundle: .module)

    public static var overrides: (() -> LoomScreenResolver)?

    public let sidebarSide: LoomSplitSidebarSide
    public let foldersSide: LoomSplitSidebarSide
    public let foldersWidth: CGFloat
    public let foldersCollapsedWidth: CGFloat
    public let foldersUnderWindowButtons: Bool

    let search: SidebarSearchLayout
    let header: SidebarHeaderLayout
    private let insets: SidebarContainerInsets

    public func sidebarInsets(single: Bool, folders: Bool, rtl: Bool) -> NSEdgeInsets {
        insets.resolve(single: single, folders: folders, rtl: rtl)
    }

    init(document: Document?, layoutDocument: Document?) {
        let meta = document?.meta ?? LoomRecord()
        search = SidebarSearchLayout(meta: meta)
        header = SidebarHeaderLayout(meta: meta)
        insets = SidebarContainerInsets(meta: meta)
        let layout = layoutDocument.map { LayoutResult.resolve($0, metadata: meta) } ?? LoomRecord()
        sidebarSide = layout["layout"]?.asString.flatMap(LoomSplitSidebarSide.init(rawValue:)) ?? .leading
        foldersSide = layout["foldersSide"]?.asString.flatMap(LoomSplitSidebarSide.init(rawValue:)) ?? .leading
        foldersWidth = CGFloat(layout["foldersWidth"]?.asFiniteDouble ?? 90)
        foldersCollapsedWidth = CGFloat(layout["foldersCollapsedWidth"]?.asFiniteDouble ?? 90)
        foldersUnderWindowButtons = layout["foldersUnderWindowButtons"]?.isTruthy ?? true
    }

    private final class LayoutResult: LoomRuntimeDelegate {
        private var layout = LoomRecord()

        static func resolve(_ document: Document, metadata: LoomRecord) -> LoomRecord {
            let result = LayoutResult()
            #if DEBUG
            let runtime = LoomDiagnostics().withRecording { LoomRuntime(document: document, trust: .app) }
            #else
            let runtime = LoomRuntime(document: document, trust: .app)
            #endif
            runtime.delegate = result
            runtime.handle("resolveMainSplit", [.record(metadata)])
            return result.layout
        }

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            if name == "mainSplitLayout", case let .record(layout) = args.first {
                self.layout = layout
            }
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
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
    }

    public static func observe(_ apply: @escaping (Self) -> Void) -> Observation {
        let observation = Observation()
        #if DEBUG
        observation.development = source.observeDevelopment { _ in
            apply(current)
        }
        #endif
        if let resolver = overrides?(), resolver.overrideTrust != .app, let directory = resolver.directory {
            observation.override = LoomOverrideWatcher.shared(directory).subscribe(id: id) {
                DispatchQueue.main.async {
                    apply(current)
                }
            }
        }
        return observation
    }
}
