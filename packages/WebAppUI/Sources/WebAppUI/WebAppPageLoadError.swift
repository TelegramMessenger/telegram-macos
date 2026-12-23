import PlatformServices
import TelegramCore

func webAppPageLoadError(_ error: PlatformWebLoadError) -> RequestWebViewError? {
    error == .cancelled || error == .interrupted ? nil : .generic
}
