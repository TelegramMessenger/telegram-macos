import CLoomHost
import Foundation
import PlatformServices

private func androidSystemIsDark() -> Bool { loom_android_dark() }

private final class AndroidSystemAppearanceCallbacks {
    static let shared = AndroidSystemAppearanceCallbacks()
    weak var appearance: AndroidSystemAppearance?

    private init() {
        loom_android_observe_system {
            DispatchQueue.main.async {
                guard let appearance = AndroidSystemAppearanceCallbacks.shared.appearance else { return }
                appearance.apply(DesktopAppearanceState(effectiveAppearance: androidSystemIsDark() ? .dark : .light))
            }
        }
    }
}

final class AndroidSystemAppearance: DesktopAppearance<Int> {
    init() {
        super.init(initialState: DesktopAppearanceState(effectiveAppearance: androidSystemIsDark() ? .dark : .light))
        AndroidSystemAppearanceCallbacks.shared.appearance = self
        _ = AndroidSystemAppearanceCallbacks.shared
    }
}