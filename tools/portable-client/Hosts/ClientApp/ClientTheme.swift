import PlatformServices

final class ClientTheme {
    private(set) var name: String
    private var observation: PlatformObservation?

    init(explicit: String?, application: PlatformAppearanceSource, changed: @escaping (String) -> Void) {
        name = explicit ?? Self.name(application.effectiveAppearance)
        guard explicit == nil else { return }
        observation = application.observeAppearance { [weak self] in
            let next = Self.name(application.effectiveAppearance)
            guard let self, next != self.name else { return }
            self.name = next
            changed(next)
        }
        name = Self.name(application.effectiveAppearance)
    }

    deinit { observation?.cancel() }

    private static func name(_ appearance: PlatformAppearance) -> String { appearance == .dark ? "Night" : "Day" }
}
