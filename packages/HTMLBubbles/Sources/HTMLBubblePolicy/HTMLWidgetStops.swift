import Foundation

package enum HTMLWidgetStops {
    package static func needsScript(_ html: String) -> Bool {
        return html.range(of: #"<script\b|\son[a-z]+\s*="#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
