import Foundation
import TelegramRust

enum ExportViewerPage {
    static let configurationPlaceholder = "__TGX_CONFIGURATION__"

    static func html(configuration: String) -> String {
        let input = Array(configuration.utf8)
        let output = telegram_export_viewer_html(0, input, input.count).bytes ?? []
        return String(decoding: output, as: UTF8.self)
    }
}
