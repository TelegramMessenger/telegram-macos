import InputDataUI
import LoomCore
import LoomUI
@_exported import PickerLifecycle
import SwiftSignalKit
import TelegramCore

private func pickerDocument(_ name: String) -> Document? {
    try? LoomScreenSource.bundled(id: "entertainment." + name, bundle: .module).bundledDocument()
}

extension StickerViewport {
    private static let document = pickerDocument("stickers.viewport")

    convenience init() { self.init(document: Self.document) }
}

extension EntertainmentSectionsLifecycle {
    private static let document = pickerDocument("pager.lifecycle")

    convenience init(controllers: [LoomScreenHost], selected: Int) {
        self.init(document: Self.document, count: controllers.count, selected: selected) { callback, index, animated in
            switch callback {
            case .willAppear: controllers[index].viewWillAppear(animated)
            case .didAppear: controllers[index].viewDidAppear(animated)
            case .willDisappear: controllers[index].viewWillDisappear(animated)
            case .didDisappear: controllers[index].viewDidDisappear(animated)
            }
        }
    }
}

extension PanelCatalogLoading {
    private static let document = pickerDocument("picker.loading")

    convenience init() { self.init(document: Self.document) }

    func mode(_ mode: EmojiesControllerMode) -> Mode { self.mode(mode.rawValue) }

    func load(mode: EmojiesControllerMode, defersFullSet: Bool, hasLists: Bool) -> Plan {
        load(mode: mode.rawValue, defersFullSet: defersFullSet, hasLists: hasLists)
    }
}

extension PanelCatalogLoading.Mode {
    var categories: EmojiSearchCategories.Kind? {
        switch categoryFeed {
        case "emoji": return .emoji
        case "status": return .status
        case "avatar": return .avatar
        default: return nil
        }
    }
}

extension EmojiesDataLifecycle {
    private static let document: Document = {
        guard let document = pickerDocument("picker.data-lifecycle") else {
            preconditionFailure("Missing bundled picker data lifecycle")
        }
        return document
    }()

    convenience init(timeout: Double? = nil) { self.init(document: Self.document, timeout: timeout) }

    static func whileOnStage<T>(_ onStage: Signal<Bool, NoError>, full: Signal<[T], NoError>, loading: PanelCatalogLoading.Plan, queue: Queue, needsFullAtOnce: @escaping () -> Bool) -> Signal<[T], NoError> {
        let warm = Atomic(value: false)
        return onStage |> mapToSignal { onStage -> Signal<[T], NoError> in
            let linked = needsFullAtOnce()
            let next = loading.featuredStage(active: onStage, warm: warm.with { $0 }, linked: linked)
            _ = warm.swap(next.warm)
            switch next.action {
            case .idle:
                return .never()
            case .placeholder:
                return .single([]) |> then(.complete() |> delay(loading.featuredDelay, queue: queue)) |> then(full)
            case .fetch:
                return full
            }
        }
    }

    static func installedBeforeFeatured<Installed, Featured>(_ installed: Signal<Installed, NoError>, featured: Signal<Featured, NoError>, emptyFeatured: Featured, onStage: Signal<Bool, NoError>) -> Signal<(Installed, Featured), NoError> {
        Signal { subscriber in
            let installedReady = ValuePromise(false, ignoreRepeated: true)
            let featuredAfterInstalled = onStage |> mapToSignal { active -> Signal<Featured, NoError> in
                guard active else { return .never() }
                return installedReady.get() |> filter { $0 } |> take(1) |> mapToSignal { _ in featured }
            }
            let ordered = combineLatest(
                installed |> afterNext { _ in installedReady.set(true) },
                .single(emptyFeatured) |> then(featuredAfterInstalled)
            )
            return ordered.start(next: subscriber.putNext, completed: subscriber.putCompletion)
        }
    }
}
