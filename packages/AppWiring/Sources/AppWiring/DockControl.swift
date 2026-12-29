import InAppSettings
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

public extension TelegramApplicationIcons.Icon {
    var isPremium: Bool { file.fileName?.contains("Premium") == true }

    static let defaultIconName = "Default.icns"
}

public final class DockControl {
    private let promise: ValuePromise<TelegramApplicationIcons> = .init()

    public var icons: Signal<TelegramApplicationIcons, NoError> {
        return promise.get()
    }

    private let disposable = MetaDisposable()
    private let fetch = MetaDisposable()
    private let engine: TelegramEngine
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let update = MetaDisposable()
    private let applyResource = MetaDisposable()

    init(_ engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.engine = engine
        self.accountManager = accountManager
        loadResources()
        observeSelection()
    }

    private func loadResources() {
        disposable.set((engine.resources.applicationIcons() |> deliverOnMainQueue).start(next: { [weak self] icons in
            self?.update(icons)
        }))
    }

    private func update(_ icons: TelegramApplicationIcons) {
        let requests = DisposableSet()
        for icon in icons.icons {
            let reference = AnyMediaReference.message(message: icon.reference, media: icon.file)
            requests.add(engine.resources.fetch(reference: .media(media: reference, resource: icon.file.resource), userLocation: .other, userContentType: .other).start())
        }
        fetch.set(requests)
        self.promise.set(icons)
    }

    private func observeSelection() {
        let signal = combineLatest(self.icons, dockSettings(accountManager: accountManager))
        |> distinctUntilChanged(isEqual: { previous, current in
            previous.0 == current.0 && previous.1 == current.1
        })
        |> deliverOnMainQueue
        update.set(signal.start(next: { [weak self] icons, settings in
            guard let self else {
                return
            }
            self.applyResource.set(nil)

            guard let selected = settings.iconSelected, selected != TelegramApplicationIcons.Icon.defaultIconName else {
                Dock.setCustomAppIcon(resource: nil)
                return
            }
            Dock.cancelPendingIcon(unlessNamed: selected)
            if let icon = icons.icons.first(where: { $0.file.fileName == selected }) {
                let resource = self.engine.resources.completeData(EngineMediaResource(icon.file.resource)) |> deliverOnMainQueue
                self.applyResource.set(resource.start(next: { resource in
                    Dock.setCustomAppIcon(resource: resource, name: selected)
                }))
            }
        }))
    }

    func clear() {
        update.dispose()
        fetch.dispose()
        disposable.dispose()
        applyResource.dispose()
    }

    deinit {
        clear()
    }
}
