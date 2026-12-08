import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

public final class LoomNavigationBarLayout {
    private static var installed: LoomNavigationBarLayout?

    public static func install(resolver: @escaping () -> LoomScreenResolver) {
        NavigationBarView.buttonLayout = { key in
            let layout = installed ?? LoomNavigationBarLayout(resolver: resolver())
            installed = layout
            return layout.metrics(for: key)
        }
    }

    static func reloadDownloadedScreens(_ ids: Set<String>) {
        if ids.contains(id) { installed?.reload() }
    }

    static let id = "navigation.bar.layout"
    private static let source = LoomScreenSource.bundled(id: id, bundle: .module)
    private let resolver: LoomScreenResolver
    private let metadata = ValuePromise<LoomRecord>([:], ignoreRepeated: true)
    private var overrides: LoomOverrideWatcher.Subscription?
    #if DEBUG
    private var checkout: LoomLiveRevisions.Subscription?
    #endif

    init(resolver: LoomScreenResolver) {
        self.resolver = resolver
        if let directory = resolver.directory {
            if let source = Self.source.bundledSource { resolver.exportDefault(id: Self.id, source: source) }
            overrides = LoomOverrideWatcher.shared(directory).subscribe(id: Self.id) { [weak self] in
                DispatchQueue.main.async { self?.reload() }
            }
        }
        #if DEBUG
        checkout = Self.source.observeCheckout { [weak self] in self?.reload() }
        #endif
        reload()
    }

    private func reload() {
        guard let bundled = try? Self.source.bundledDocument() else { return }
        let (document, _) = resolver.resolve(id: Self.id, bundled: bundled)
        metadata.set(document.meta)
    }

    func metrics(for key: String) -> Signal<NavigationBarButtonMetrics, NoError> {
        metadata.get() |> map { meta in
            var metrics = NavigationBarButtonMetrics()
            metrics.apply(meta["buttons"])
            if key != "buttons" { metrics.apply(meta[key]) }
            return metrics
        } |> distinctUntilChanged
    }
}

private extension NavigationBarButtonMetrics {
    mutating func apply(_ value: Value?) {
        guard case let .record(record) = value else { return }
        func points(_ key: String) -> CGFloat? {
            guard let field = record[key] else { return nil }
            switch field {
            case .int, .double:
                guard let number = field.asFiniteDouble, (0...LoomRuntimeLimits.coordinate).contains(number) else { return nil }
                return CGFloat(number)
            default:
                return nil
            }
        }
        if let size = points("height"), size > 0 { height = size }
        horizontalPadding = points("horizontalPadding") ?? horizontalPadding
        leadingInset = points("leadingInset") ?? leadingInset
        trailingInset = points("trailingInset") ?? trailingInset
        topInset = record["topInset"] == .null ? nil : points("topInset") ?? topInset
        cornerRadius = record["cornerRadius"] == .null ? nil : points("cornerRadius") ?? cornerRadius
    }
}
