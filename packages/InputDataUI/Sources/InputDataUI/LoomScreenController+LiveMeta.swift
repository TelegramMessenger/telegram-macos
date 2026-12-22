#if DEBUG
import Foundation
import LoomAppKit; import Colors; import TelegramTheme
import LoomCore
import LoomUI
import TelegramContext

final class LoomLiveReopen {
    let overrides: [String: Value]
    var make: ([String: Value]) -> LoomPresentable?
    init(overrides: [String: Value], make: @escaping ([String: Value]) -> LoomPresentable?) { (self.overrides, self.make) = (overrides, make) }

    func presentation(_ meta: LoomRecord) -> String {
        switch (overrides["presentation"] ?? meta["presentation"])?.asString {
        case "modal": return "modal"
        case "popover": return "popover"
        default: return "push"
        }
    }

    func needsReopen(from old: LoomRecord, to new: LoomRecord) -> Bool {
        let old = old.merging(overrides) { $1 }, new = new.merging(overrides) { $1 }, target = presentation(new)
        return target != presentation(old) || (target == "modal" && LoomScreenModal.liveMetaNeedsReopen(from: old, to: new))
    }
}

public enum LoomModalChromeLiveReload {
    private static var observation: LoomScreenSource.DevelopmentObservation?
    public static func install() {
        guard observation == nil, LoomScreenSource.liveDocuments != nil else { return }
        DispatchQueue.main.async {
            let source = LoomScreenSource.bundled(id: "modal.chrome", bundle: .module)
            if let document = try? source.developmentDocument() { LoomModals.applyLiveDocument(document) }
            observation = source.observeDevelopment { LoomModals.applyLiveDocument($0) }
        }
    }
}

extension LoomScreenController {
    func reopenForLiveMeta(_ next: Document) -> Bool {
        guard let reopen = liveReopen, isLoaded(), reopen.needsReopen(from: meta, to: next.meta) else { return false }
        guard reopen.presentation(next.meta) != "popover" else {
            NSLog("Loom screen %@ now asks for a popover: reopen it from its anchor", screenId ?? "")
            return false
        }
        return reopenLive()
    }

    func reopenLive() -> Bool {
        guard let reopen = liveReopen, let close = liveReopenClose(), let controller = reopen.make(currentState) else { return false }
        let show: () -> Void
        if let modal = controller as? ModalPresentable {
            guard let window = hostModal?.modal?.window ?? window ?? navigationController?.window else { return false }
            show = { LoomScreens.present(modal, for: window) }
        } else {
            guard let controller = controller as? LoomScreenHost, let navigation = navigationController ?? (account as? any AccountContextProtocol)?.bindings.rootNavigation() else { return false }
            show = { navigation.push(controller) }
        }
        (liveReopen, onClose) = (nil, nil)
        close()
        show()
        return true
    }

    private func liveReopenClose() -> (() -> Void)? {
        if let modal = hostModal { return modal.screen === self && modal.modal != nil ? { [weak modal] in modal?.closeDirectly() } : nil }
        if isPopoverScreen { return popover?.isShown == true ? { [weak self] in self?.leave() } : nil }
        guard pageHost == nil, let navigation = navigationController, navigation.controller === self, navigation.empty !== self else { return nil }
        return { [weak self] in self?.leave() }
    }

    func applyLiveMeta(from previous: LoomRecord) {
        if let modal = hostModal, modal.screen === self { modal.applyLiveMeta(from: previous) } else { pageHost?.applyLivePageMeta(self) }
        guard isLoaded() else { return }
        if meta["background"]?.asString == "clear" { backgroundColor = .clear }
        guard hostModal == nil, pageHost == nil, !isPopoverScreen, !isEmbeddedPage else { return }
        guard ["done", "rightButton", "barButtons"].contains(where: { previous[$0] != meta[$0] }) else { return }
        loadBarButtons()
        navigationBarContentDidChange()
    }
}
#endif
