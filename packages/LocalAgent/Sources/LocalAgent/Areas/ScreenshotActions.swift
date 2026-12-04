import Localization
import Foundation
import SwiftSignalKit
import TelegramContext

public protocol LocalAgentScreenshotEnvironment: AnyObject {
    func screenshot(includeAssistant: Bool) -> Data?
}

public extension LocalAgentScreenshotEnvironment {
    func screenshot(includeAssistant: Bool) -> Data? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performScreenshot(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "screenshot" else {
            return nil
        }
        let includeAssistant = params["include_assistant"] as? Bool ?? false
        return confirmIfNeeded(rule, request(L.screenshotActions.captureWindow)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard let data = self.environment.screenshot(includeAssistant: includeAssistant), !data.isEmpty else {
                return .failure(.failed(L.screenshotActions.captureFailed))
            }
            guard data.count <= LocalAgentActionDispatcher.maxFileBytes else {
                return .failure(.failed(L.screenshotActions.screenshotTooLarge))
            }
            let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
            return .success(["name": isPNG ? "telegram-screenshot.png" : "telegram-screenshot.jpg", "kind": LocalAgentFile.Kind.photo.rawValue, "mime_type": isPNG ? "image/png" : "image/jpeg", "bytes": data.count, "data": LocalAgentPayload(data: data)])
        }
    }
}

extension TelegramAgentEnvironment {
    func screenshot(includeAssistant: Bool) -> Data? {
        guard let signal = AppActions.perform(.localAgentScreenshot, context, includeAssistant) else {
            return nil
        }
        return wait(signal |> take(1), timeout: 20).flatMap { $0 }
    }
}
