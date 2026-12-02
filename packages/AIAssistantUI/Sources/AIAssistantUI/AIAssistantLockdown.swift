import DocumentXPC
import Localization
import Foundation
import SwiftSignalKit
import LocalAgent
import LockdownMode
import LoomCore

enum AIAssistantLockdown {
    static let widgetNote = L.aiAssistant.lockdownWidgetNote
    static let chipTitle = L.aiAssistant.lockdownChipTitle
    static let explanationTitle = L.aiAssistant.lockdownExplanationTitle
    static var explanation: String {
        if LockdownMode.effectiveRule(for: .assistant) == .never {
            return L.lockdown.blockedAssistant
        }
        return L.lockdown.assistantReadOnlyInfo
    }
    static let openSettingsTitle = L.aiAssistant.lockdownOpenSettingsTitle

    private static let value: ValuePromise<Bool> = {
        let promise = ValuePromise<Bool>(isOn, ignoreRepeated: true)
        observer = LockdownMode.observe { _ in
            promise.set(isOn)
        }
        return promise
    }()

    private static var observer: NSObjectProtocol?

    static var isOn: Bool {
        return LockdownMode.effectiveRule(for: .assistant) != .allow
    }

    static var enabled: Signal<Bool, NoError> {
        return value.get()
    }

    static func isBuiltIn(_ widget: AIAssistantRecord.Widget) -> Bool {
        let html = widget.html
        if widget.isWeb {
            return false
        }
        return AIAssistantActivityWidget.isActivity(html) || AIAssistantCompactWidget.isCompact(html) || AIAssistantLiveWidget.isLive(html) || AIAssistantPlanWidget.isPlan(html) || AIAssistantLoopWidget.isLoop(html) || AIAssistantStatusWidget.isStatus(html) || html == AIAssistantConfirmWidget.html || widget.data?.hasPrefix(AIAssistantConfirmWidget.prefix) == true
    }

    static func hides(_ widget: AIAssistantRecord.Widget, locked: Bool = AIAssistantLockdown.isOn) -> Bool {
        if !LoomPlatform.supportsUntrustedContent {
            return true
        }
        return locked && !isBuiltIn(widget)
    }

    static func fallbackText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "_\(widgetNote)_" : trimmed + "\n\n_\(widgetNote)_"
    }

    static var markdownPolicy: DocumentMarkdownLockdown? {
        isOn ? DocumentMarkdownLockdown(imageWithAlt: L.aiAssistant.lockdownImageWithAltFrom("{alt}", "{host}"), image: L.aiAssistant.lockdownImageFrom("{host}")) : nil
    }
}
