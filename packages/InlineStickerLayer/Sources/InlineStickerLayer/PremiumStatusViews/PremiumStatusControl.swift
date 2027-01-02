import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore
import TelegramTheme

func loomAppTheme() -> LoomTheme {
    InputDataUIHooks.loomEnvironment(theme)?.context.theme ?? .light
}

func bundledStatusDocument(_ name: String) -> Document? {
    guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom"),
          let data = try? Data(contentsOf: url) else { return nil }
    return try? Document(data: data, limits: .bundled)
}

public final class PremiumStatusControl {
    public static func badge(_ peer: EngineRawPeer) -> PremiumStatusBadge? {
        PremiumStatusPresentation.forPeer(peer, left: false).badge
    }
}
