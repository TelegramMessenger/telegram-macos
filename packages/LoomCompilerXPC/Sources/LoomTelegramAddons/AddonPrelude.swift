import Foundation
import LoomTelegram

public enum LoomAddonPrelude {
    public static let components: [String] = [
        "Screen", "SettingsColumn", "SettingsScreen", "FillScreen", "SectionGap", "Header", "Footer", "Card",
        "Row", "RowIcon", "RowTitle", "RowTitleDesc", "RowValue", "RowNext", "RowCheck", "RowSwitch", "RowSeparator", "RowLoading", "RowSpinner", "RowTrailing",
        "Switch", "Checkbox", "Radio", "SwitchRow", "LinkRow", "SelectorRow", "ActionRow", "InputRow",
        "SegmentText", "SegmentRow", "StepSliderRow", "PeerRow",
        "ButtonSpinner", "ButtonLoading", "TextButton", "ImageButton", "GlassButton", "ModalWideButton", "ModalWideButtonBody",
        "LoadingRow", "LoadingState", "EmptyState", "TextSeparator", "InputError", "ErrorLabel"
    ]

    private static let dependencies = ["PressRow", "StepControl", "Icon", "ListSectionGap", "ListSectionHeader", "ListCard", "ListRowFrame", "ListRowTitle", "ListRowTitleDesc", "RowAccessory", "TextButtonFrame", "IconButtonFrame", "FieldFrame", "TextFieldFrame", "SavedMessagesAvatar", "AvatarLook", "PaidStarsBadge"]

    public static let addonOnly = ["Composer"]
    public static let addonComponents = """
    component Composer(style = "plain", font = "default", size = 13, color = "", placeholder = "", accent = "", height = 0, commandPrefix = "") {
        Image("composer:" + style + ";" + font + ";" + str(size) + ";" + color + ";" + placeholder + ";" + accent + ";" + commandPrefix, marker: "composer").fillWidth().frame(height: height > 0 ? height : (style == "glass" ? 44 : max(24, size + 10))).opacity(0).accessibility(role: "none")
    }
    func removeRowName(title) = title
    func nearsLimit(length, limit) = length >= floor(limit / 3) * 2
    """

    public static let strippedModifiers = ["markdown", "onLink"]

    public static let strippedStatements = ["Media(", "l10n(", "PeerNameMarks("]

    public static let icons: Set<String> = [
        "next", "check", "icon.emptySearch", "icon.chatToggleSelected", "icon.chatToggleUnselected", "icon.peerCheck",
        "icon.deleteItem", "icon.deleteItemDisabled", "icon.glassClose", "icon.modalClose", "icon.navigationBack", "icon.menuMore",
        "icon.settingsAppearance", "icon.settingsAskQuestion", "icon.settingsFaq", "icon.settingsLanguage", "icon.settingsNotifications",
        "icon.settingsPrivacy", "icon.settingsProfile", "icon.settingsProxy", "icon.settingsQrCode", "icon.settingsStickers", "icon.settingsStorage"
    ]

    public static let source: String = build(LoomPrelude.telegram)

    public static func build(_ prelude: String) -> String {
        let (constants, declared) = splitPrelude(prelude)
        var out = constants
        for name in components + dependencies {
            guard let text = declared[name] else { continue }
            out.append(strip(dropStatements(text, containing: strippedStatements), modifiers: strippedModifiers))
        }
        out.append(addonComponents)
        return out.joined(separator: "\n")
    }

    public static func signatures(_ prelude: String = source) -> [String] {
        var out: [String] = []
        for line in prelude.components(separatedBy: "\n") where line.hasPrefix("component ") {
            var signature = String(line.dropFirst("component ".count))
            guard !dependencies.contains(String(signature.prefix { $0 != "(" })) else { continue }
            if let brace = signature.lastIndex(of: "{") { signature = String(signature[..<brace]) }
            out.append(signature.trimmingCharacters(in: .whitespaces))
        }
        return out
    }

    public static func declarations(_ prelude: String) -> [String: String] {
        splitPrelude(prelude).1
    }

    private static func splitPrelude(_ prelude: String) -> ([String], [String: String]) {
        var constants: [String] = []
        var declared: [String: String] = [:]
        var lines: [String] = []
        func finish() {
            guard let first = lines.first else { return }
            let text = lines.joined(separator: "\n")
            if first.hasPrefix("let ") {
                constants.append(text)
            } else if first.hasPrefix("component ") {
                let name = first.dropFirst("component ".count).prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                declared[String(name)] = text
            }
        }
        for line in prelude.components(separatedBy: "\n") {
            if line.hasPrefix("component ") || line.hasPrefix("let ") {
                finish()
                lines.removeAll(keepingCapacity: true)
            }
            lines.append(line)
        }
        finish()
        return (constants, declared)
    }

    static func dropStatements(_ text: String, containing markers: [String]) -> String {
        var lines = text.components(separatedBy: "\n")
        lines.removeAll { line in
            let body = line.trimmingCharacters(in: .whitespaces)
            guard !body.hasPrefix("component "), markers.contains(where: { body.contains($0) }) else { return false }
            let characters = Array(body)
            guard let first = characters.indices.first(where: { "({[".contains(characters[$0]) }) else { return true }
            var index = first
            while index < characters.count {
                guard "({[".contains(characters[index]), let close = matching(characters, from: index) else { return false }
                index = close + 1
                while index < characters.count, !"({[".contains(characters[index]) {
                    if ")}]".contains(characters[index]) || characters[index] == "\"" { return false }
                    index += 1
                }
            }
            return true
        }
        return lines.joined(separator: "\n")
    }

    static func strip(_ text: String, modifiers: [String]) -> String {
        var result = Array(text)
        for modifier in modifiers {
            let needle = Array("." + modifier)
            var index = 0
            while index + needle.count <= result.count {
                guard Array(result[index..<(index + needle.count)]) == needle else {
                    index += 1
                    continue
                }
                var end = index + needle.count
                guard end < result.count, result[end] == "(" || result[end] == " " || result[end] == "{" else {
                    index += 1
                    continue
                }
                while end < result.count, result[end] == " " { end += 1 }
                while end < result.count, result[end] == "(" || result[end] == "{" {
                    guard let close = matching(result, from: end) else { return text }
                    end = close + 1
                    while end < result.count, result[end] == " " { end += 1 }
                }
                result.removeSubrange(index..<end)
            }
        }
        return String(result)
    }

    static func matching(_ characters: [Character], from start: Int) -> Int? {
        var depth = 0
        var inString = false
        var index = start
        while index < characters.count {
            let character = characters[index]
            if inString {
                if character == "\\" { index += 1 } else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "(" || character == "{" || character == "[" {
                depth += 1
            } else if character == ")" || character == "}" || character == "]" {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }
}
