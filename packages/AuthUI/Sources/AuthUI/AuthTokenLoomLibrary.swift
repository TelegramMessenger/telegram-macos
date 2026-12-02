import Cocoa
import ColorPalette
import QRCodeUtils
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import TGUIKit
import LoomCore
import LoomTelegram
import LoomUI

public final class Auth_TokenSession: LoomImageSource {
    private static let imagePrefix = "authQr:"

    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var url = ""
        var loading = true
        var loadingCycle = 0
        var loadingStartedAt: TimeInterval?
        var revealDelay: TimeInterval = 1
        var passkey = false
        var ready = false
        var cancel: (() -> Void)?
        var loginWithPasskey: (() -> Void)?

        func publish() {
            guard ready else { return }
            state.set(.record([
                "ready": .bool(true),
                "url": .string(url),
                "loading": .bool(loading),
                "loadingCycle": .int(loadingCycle),
                "revealDelay": .double(revealDelay),
                "passkeyAvailable": .bool(passkey),
            ]))
        }
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("authQr.state") { _, _, update in
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("authQr.cancel") { _, _ in
            inputs.cancel?()
        }
        libraries.implementAction("authQr.passkey") { _, _ in
            inputs.loginWithPasskey?()
        }
        self.libraries = libraries
    }

    public func update(_ token: AuthTransferExportedToken?, cancel: @escaping () -> Void, loginWithPasskey: @escaping () -> Void) {
        if let token {
            let tokenString = token.value.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
            inputs.url = "tg://login?token=\(tokenString)"
            if inputs.loading, let startedAt = inputs.loadingStartedAt {
                inputs.revealDelay = max(1, 3 - (ProcessInfo.processInfo.systemUptime - startedAt))
            }
        } else {
            inputs.url = ""
            if !inputs.ready || !inputs.loading {
                inputs.loadingCycle += 1
                inputs.loadingStartedAt = ProcessInfo.processInfo.systemUptime
            }
        }
        inputs.loading = token == nil
        inputs.cancel = cancel
        inputs.loginWithPasskey = loginWithPasskey
        inputs.ready = true
        inputs.publish()
    }

    public func updatePasskeyAvailable(_ available: Bool) {
        inputs.passkey = available
        inputs.publish()
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.imagePrefix)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name), size.width > 0, size.height > 0, scale > 0 else { return nil }
        let url = String(name.dropFirst(Self.imagePrefix.count))
        guard !url.isEmpty else { return nil }
        let versions = qrCode(string: url, color: dayClassicPalette.text, backgroundColor: dayClassicPalette.background, icon: .custom(theme.icons.login_qr_empty_cap))
        let disposable = versions.start(next: { _, generate in
            let arguments = TransformImageArguments(corners: ImageCorners(radius: 10), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
            update(generate(arguments)?.generateImage(), true)
        })
        return LoomImageRequest(cancel: { disposable.dispose() })
    }
}
