import Localization
import Foundation
import SwiftSignalKit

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
        return confirmIfNeeded(rule, request(L10n.screenshotActionsCaptureWindow)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard let data = self.environment.screenshot(includeAssistant: includeAssistant), !data.isEmpty else {
                return .failure(.failed(L10n.screenshotActionsCaptureFailed))
            }
            guard data.count <= LocalAgentActionDispatcher.maxFileBytes else {
                return .failure(.failed(L10n.screenshotActionsScreenshotTooLarge))
            }
            let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
            return .success(["name": isPNG ? "telegram-screenshot.png" : "telegram-screenshot.jpg", "kind": LocalAgentFile.Kind.photo.rawValue, "mime_type": isPNG ? "image/png" : "image/jpeg", "bytes": data.count, "data": LocalAgentPayload(data: data)])
        }
    }
}

extension TelegramAgentEnvironment {
    func screenshot(includeAssistant: Bool) -> Data? {
        guard let hook = LocalAgentHooks.shared?.screenshot else {
            return nil
        }
        return wait(hook(context, includeAssistant) |> take(1), timeout: 20).flatMap { $0 }
    }
}
