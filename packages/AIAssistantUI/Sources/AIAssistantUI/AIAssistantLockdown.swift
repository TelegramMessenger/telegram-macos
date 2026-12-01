import DocumentXPC
import Localization
import Foundation
import SwiftSignalKit
import LocalAgent
import LockdownMode

enum AIAssistantLockdown {
    static let widgetNote = strings().aiAssistantLockdownWidgetNote
    static let chipTitle = strings().aiAssistantLockdownChipTitle
    static let explanationTitle = strings().aiAssistantLockdownExplanationTitle
    static var explanation: String {
        if LockdownMode.effectiveRule(for: .assistant) == .never {
            return "Assistant access to Telegram is blocked by your Lockdown Mode settings. Change the Assistant rule in Settings → Privacy and Security → Lockdown Mode." //TODOLANG
        }
        return "The assistant only reads. Everything it wants to change asks you first, it can't press buttons in Telegram, Telegram events don't start agents, and its replies show as plain text: no widgets, no images from the web, and links show their site. Change the Assistant rule in Settings → Privacy and Security → Lockdown Mode." //TODOLANG
    }
    static let openSettingsTitle = strings().aiAssistantLockdownOpenSettingsTitle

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
        return locked && !isBuiltIn(widget)
    }

    static func fallbackText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "_\(widgetNote)_" : trimmed + "\n\n_\(widgetNote)_"
    }

    static var markdownPolicy: DocumentMarkdownLockdown? {
        isOn ? DocumentMarkdownLockdown(imageWithAlt: strings().aiAssistantLockdownImageWithAltFrom("{alt}", "{host}"), image: strings().aiAssistantLockdownImageFrom("{host}")) : nil
    }
}
