import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentDoNotTranslateEnvironment: AnyObject {
    func doNotTranslate() -> Set<String>?
    func setDoNotTranslate(_ languages: Set<String>) -> Bool
}

public extension LocalAgentDoNotTranslateEnvironment {
    func doNotTranslate() -> Set<String>? {
        return nil
    }

    func setDoNotTranslate(_ languages: Set<String>) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    static func languageCodes(_ value: Any?) -> Result<[String], LocalAgentActionError> {
        guard let value else {
            return .success([])
        }
        let raw = (value as? [Any])?.compactMap { $0 as? String } ?? (value as? String).map { [$0] } ?? []
        var codes: [String] = []
        for item in raw {
            let code = item.trimmingCharacters(in: .whitespaces).lowercased()
            guard code.range(of: "^[a-z]{2,3}(-[a-z0-9]{2,8})?$", options: .regularExpression) != nil else {
                return .failure(.invalid("\(item) isn't a language code like en, de or zh-hans"))
            }
            codes.append(code)
        }
        return .success(codes)
    }

    func performDoNotTranslate(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "do_not_translate" else {
            return nil
        }
        return LocalAgentActionDispatcher.languageCodes(params["add"]).flatMap { add in
            LocalAgentActionDispatcher.languageCodes(params["remove"]).flatMap { remove -> Result<Any, LocalAgentActionError> in
                guard let current = self.environment.doNotTranslate() else {
                    return .failure(.failed(L10n.doNotTranslateActionsLoadFailed))
                }
                guard !add.isEmpty || !remove.isEmpty else {
                    return .success(["languages": current.sorted(), "note": L10n.doNotTranslateActionsExcludedLanguagesNote])
                }
                let updated = current.union(add).subtracting(remove)
                guard updated != current else {
                    return .success(["languages": current.sorted(), "changed": false])
                }
                let parts = [add.isEmpty ? nil : L10n.doNotTranslateActionsStopOfferingTranslation(add.joined(separator: ", ")), remove.isEmpty ? nil : L10n.doNotTranslateActionsOfferTranslationAgain(remove.joined(separator: ", "))].compactMap { $0 }.joined(separator: " and ")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.doNotTranslateActionsChangeTranslation, text: L10n.doNotTranslateActionsChangeConfirmation(parts), actionTitle: L10n.doNotTranslateActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.setDoNotTranslate(updated) else {
                        return .failure(.failed(L10n.doNotTranslateActionsChangeFailed))
                    }
                    return .success(["languages": updated.sorted(), "changed": true])
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func doNotTranslate() -> Set<String>? {
        guard let hook = LocalAgentHooks.shared?.doNotTranslate else {
            return nil
        }
        return wait(hook.read(context) |> take(1), timeout: 10)
    }

    func setDoNotTranslate(_ languages: Set<String>) -> Bool {
        guard let hook = LocalAgentHooks.shared?.doNotTranslate else {
            return false
        }
        return wait(hook.write(context, languages) |> then(.single(())) |> take(1), timeout: 10) != nil
    }
}
