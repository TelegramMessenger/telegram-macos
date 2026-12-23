import Foundation
import PlatformMac
import PlatformServices
import ServiceSandbox
import WidgetRenderXPC

public final class WidgetRenderService {
    public static func prepareApplication() {
        MacPlatform.install()
        Platform.current.application.setActivationPolicy(.prohibited)
    }

    public var requiresSandbox = true

    public init() {}

    public func renderer(on channel: IsolatedChannel) -> IsolatedChannel.Handlers {
        let session = WidgetRenderSession(client: WidgetRenderClientChannel(channel), permitted: !requiresSandbox || ServiceSandbox.isActive)
        return IsolatedChannel.Handlers(onMessage: { [weak channel] message in
            if !WidgetRenderChannel.receive(message, for: session) { channel?.close() }
        }, onEnd: { DispatchQueue.main.async { session.destroyOnMain() } })
    }
}
