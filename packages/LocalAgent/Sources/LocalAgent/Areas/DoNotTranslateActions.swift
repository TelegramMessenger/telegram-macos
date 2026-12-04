import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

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
                    return .failure(.failed(L.doNotTranslateActions.loadFailed))
                }
                guard !add.isEmpty || !remove.isEmpty else {
                    return .success(["languages": current.sorted(), "note": L.doNotTranslateActions.excludedLanguagesNote])
                }
                let updated = current.union(add).subtracting(remove)
                guard updated != current else {
                    return .success(["languages": current.sorted(), "changed": false])
                }
                let parts = [add.isEmpty ? nil : L.doNotTranslate.actionsStopOfferingTranslation(add.joined(separator: ", ")), remove.isEmpty ? nil : L.doNotTranslate.actionsOfferTranslationAgain(remove.joined(separator: ", "))].compactMap { $0 }.joined(separator: " and ")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.doNotTranslate.actionsChangeTranslation, text: L.doNotTranslate.actionsChangeConfirmation(parts), actionTitle: L.doNotTranslate.actionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.setDoNotTranslate(updated) else {
                        return .failure(.failed(L.doNotTranslateActions.changeFailed))
                    }
                    return .success(["languages": updated.sorted(), "changed": true])
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func doNotTranslate() -> Set<String>? {
        guard let signal = AppActions.perform(.localAgentDoNotTranslateRead, context) else {
            return nil
        }
        return wait(signal |> take(1), timeout: 10)
    }

    func setDoNotTranslate(_ languages: Set<String>) -> Bool {
        guard let signal = AppActions.perform(.localAgentDoNotTranslateWrite, context, languages) else {
            return false
        }
        return wait(signal |> then(.single(())) |> take(1), timeout: 10) != nil
    }
}
