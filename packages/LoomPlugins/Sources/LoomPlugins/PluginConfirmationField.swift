import Foundation
import LoomApp
import LoomUI
import PlatformServices

final class LoomPluginConfirmationControl: LoomHostProvider {
    let field: PlatformTypedField
    let nativeHost: LoomHost

    init?(label: String, application: PlatformApplication = Platform.current.application, changed: @escaping (String) -> Void) {
        guard let field = application.makeTypedField(label: label, rule: PlatformTypedTextRule(limit: 512), changed: changed), let host = field.host as? LoomHost else { return nil }
        (self.field, nativeHost) = (field, host)
    }

    func update(_ slot: LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        field.setColors(text: PlatformColor(theme.color(nil, default: "text")), background: PlatformColor(theme.color(nil, default: "surface")))
    }
}
