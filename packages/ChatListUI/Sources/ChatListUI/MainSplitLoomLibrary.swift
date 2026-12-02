import CoreGraphics
import Foundation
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

    init(document: Document?) {
        let meta = document?.meta ?? LoomRecord()
        sidebarSide = meta["layout"]?.asString.flatMap(LoomSplitSidebarSide.init(rawValue:)) ?? .leading
        foldersSide = meta["foldersSide"]?.asString.flatMap(LoomSplitSidebarSide.init(rawValue:)) ?? .leading
        foldersWidth = Self.width(meta["foldersWidth"]) ?? 90
        foldersCollapsedWidth = Self.width(meta["foldersCollapsedWidth"]) ?? foldersWidth
        if case let .bool(underWindowButtons) = meta["foldersUnderWindowButtons"] {
            foldersUnderWindowButtons = underWindowButtons
        } else {
            foldersUnderWindowButtons = true
        }
    }

    private static func width(_ value: Value?) -> CGFloat? {
        guard let width = value?.asDouble, width.isFinite, width >= 40 else { return nil }
        return CGFloat(width.rounded())
    }

    public static var current: Self {
        Self(document: document())
    }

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
