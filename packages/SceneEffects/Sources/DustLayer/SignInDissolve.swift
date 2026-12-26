import Foundation
import PlatformServices

public final class SignInDissolve {
    private var cover: ThemeDissolveCover?

    public init() {}

    public func begin(in window: PlatformWindow, showsAccount: Bool) {
        guard ThemeDissolve.isAvailable, let picture = ThemeDissolve.picture(of: window), let next = ThemeDissolve.cover(in: window, snapshot: picture) else { return }
        cover?.reveal()
        cover = next
        if showsAccount { accountShown() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak next] in
            next?.reveal()
            if self?.cover === next { self?.cover = nil }
        }
    }

    public func accountShown() {
        guard let cover else { return }
        self.cover = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { cover.reveal() }
    }
}
