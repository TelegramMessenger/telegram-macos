import TelegramTheme
import TGUIKit

public func showStoryQualityNotice(for window: Window, text: String, title: String) {
    showModalText(for: window, text: text, title: title, presentLoom: {
        HostedTextNoticeLoomLibrary.present(for: window, text: text, title: title, documentID: "alerts.story_quality_notice")
    }, replacesTextNotices: true)
}

public func showCallTextNotice(for window: Window, text: String) {
    showModalText(for: window, text: text, presentLoom: {
        HostedTextNoticeLoomLibrary.present(for: window, text: text, title: nil, documentID: "alerts.call_text_notice")
            ?? ProgressModalExternal.presentText?(window, text, nil, nil, presentation, false, nil)
    })
}
