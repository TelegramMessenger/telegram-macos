import Cocoa
import TGUIKit
import TelegramTheme
import Localization
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
enum WalletDetailsLoomLibrary {
    static func implementPure(_ libraries: LoomLibraries) {
        libraries.implement("walletDetails.table") { args in
            table(args)
        }
    }

    private static let padding: CGFloat = 12
    private static let iconSize: CGFloat = 16
    private static let badgeInset = NSMakeSize(5, 2)
    private static let actionInset: CGFloat = 6
    private static let actionHeight: CGFloat = 18
    private static let spacing: CGFloat = 6
    private static let placeholderHeight: CGFloat = 16

    static func measure(_ text: NSAttributedString, width: CGFloat, lineLimit: Int? = nil, alignment: TextSystem.AttributedTextAlignment = .natural) -> (size: CGSize, lineCount: Int) {
        guard let layout = shape(text, width: width, lineLimit: lineLimit, alignment: alignment) else {
            return (.zero, 0)
        }
        return (layout.size, layout.lines.count)
    }

    static func shape(_ text: NSAttributedString, width: CGFloat, lineLimit: Int? = nil, alignment: TextSystem.AttributedTextAlignment = .natural) -> LoomHostTextLayout? {
        let shapingWidth = max(CGFloat.leastNonzeroMagnitude, min(width, .greatestFiniteMagnitude))
        return TextSystem.shapeAttributedText(text, maxWidth: shapingWidth, alignment: alignment, lineLimit: lineLimit)
    }

    private static func size(_ text: String, font: NSFont, width: CGFloat, lineLimit: Int? = nil) -> CGSize {
        measure(.initialize(string: text, color: .black, font: font), width: width, lineLimit: lineLimit).size
    }

    private static func grid(_ address: String) -> (text: NSAttributedString, spans: [Value]) {
        let font = NSFont.code(.text)
        let text = NSMutableAttributedString()
        var spans: [Value] = []
        for (position, group) in walletAddressGroups(address).enumerated() {
            let column = position % 4
            if position > 0 {
                let separator = column == 0 ? "\n" : " "
                text.append(string: separator, color: .black, font: font)
                spans.append(.record(["text": .string(separator)]))
            }
            let primary = (position / 4 + column).isMultiple(of: 2)
            text.append(string: group, color: .black, font: font)
            spans.append(.record(primary ? ["text": .string(group)] : ["text": .string(group), "color": .string("secondary")]))
        }
        return (text, spans)
    }

    private static func pixelFloor(_ value: CGFloat) -> CGFloat {
        let scale = max(1, System.backingScale)
        return floor(value * scale) / scale
    }

    static func table(_ args: [Value]) -> Value {
        guard args.count >= 2, let rows = args[0].asList, let width = args[1].asDouble else { return .null }
        let receipt = args.count > 2 && args[2].isTruthy
        let blockWidth = CGFloat(width)
        let fields: [LoomRecord] = rows.compactMap { if case let .record(r) = $0 { return r } else { return nil } }
        func string(_ r: LoomRecord, _ key: String) -> String? {
            guard let value = r[key], value != .null else { return nil }
            let text = value.text
            return text.isEmpty ? nil : text
        }

        let labels = fields.map { size($0["label"]?.text ?? "", font: .normal(.text), width: 160, lineLimit: 1) }
        let column = min(160, (labels.map(\.width).max() ?? 0) + padding * 2)
        let vertical: CGFloat = receipt ? 9 : 11

        var spoken: [String] = []
        var measured: [Value] = []
        for (r, label) in zip(fields, labels) {
            var out = r
            let isAddress = r["address"]?.isTruthy ?? false
            let value = r["value"]?.text ?? ""
            let hasIcon = string(r, "icon") != nil
            let badge = string(r, "badge")
            let action = string(r, "action")
            let secondary = string(r, "secondary")
            let loading = r["loading"]?.isTruthy ?? false
            out["icon"] = .string(string(r, "icon") ?? "")
            out["badge"] = .string(badge ?? "")
            out["badgeColor"] = .string(string(r, "badgeColor") ?? "accent")
            out["action"] = .string(action ?? "")
            out["secondary"] = .string(secondary ?? "")
            out["valueColor"] = .string(string(r, "valueColor") ?? "text")
            out["address"] = .bool(isAddress)
            out["loading"] = .bool(loading)
            out["tap"] = .bool(r["tap"]?.isTruthy ?? false)
            if let action {
                let title = r["label"]?.text ?? ""
                out["actionLabel"] = .string(action.rangeOfCharacter(from: .alphanumerics) == nil ? "\(title) \(L.voiceOver.commonInfo)" : action.capitalizingFirstLetter())
            }

            var available = blockWidth - column - padding * 2
            if hasIcon {
                available -= iconSize + 5
            }
            var badgeSize = NSZeroSize
            if let badge {
                let labelSize = size(badge, font: .normal(.small), width: available, lineLimit: 1)
                badgeSize = NSMakeSize(labelSize.width + badgeInset.width * 2, labelSize.height + badgeInset.height * 2)
                out["badgeMax"] = .double(Double(max(0, available)))
                available -= badgeSize.width + spacing
            }
            var actionSize = NSZeroSize
            if let action {
                let labelSize = size(action, font: .normal(.small), width: available, lineLimit: 1)
                actionSize = NSMakeSize(max(labelSize.width + actionInset * 2, actionHeight), actionHeight)
                out["actionMax"] = .double(Double(max(0, available)))
                out["actionWidth"] = .double(Double(actionSize.width))
                available -= actionSize.width + spacing
            }
            if let secondary {
                let labelSize = size(secondary, font: .normal(.text), width: available, lineLimit: 1)
                out["secondaryMax"] = .double(Double(max(0, available)))
                available -= labelSize.width + 5
            }
            var showAction = action != nil
            let valueSize: CGSize
            if isAddress {
                let g = grid(value)
                out["spans"] = .list(g.spans)
                let measured = measure(g.text, width: available)
                if showAction, !walletDetailsAddressDisplaysAction(availableWidth: available, addressLineCount: measured.lineCount) {
                    showAction = false
                    available += actionSize.width + spacing
                    valueSize = measure(g.text, width: available).size
                } else {
                    valueSize = measured.size
                }
            } else {
                valueSize = size(value, font: .normal(.text), width: available)
            }
            out["valueMax"] = .double(Double(max(0, available)))
            out["showAction"] = .bool(showAction)

            let line = min(valueSize.height, 22)
            if hasIcon {
                out["iconY"] = .double(Double(pixelFloor((line - iconSize) / 2)))
            }
            if badge != nil {
                out["badgeY"] = .double(Double(pixelFloor((line - badgeSize.height) / 2)))
            }
            if action != nil {
                out["actionY"] = .double(Double(pixelFloor((line - actionHeight) / 2)))
            }
            if let secondary {
                let labelSize = size(secondary, font: .normal(.text), width: 1000, lineLimit: 1)
                out["secondaryY"] = .double(Double(pixelFloor((line - labelSize.height) / 2)))
            }
            var content = valueSize.height
            if hasIcon { content = max(content, iconSize) }
            if badge != nil { content = max(content, badgeSize.height) }
            if action != nil, showAction { content = max(content, actionHeight) }
            if loading { content = max(content, placeholderHeight) }
            let height = max(label.height, content) + vertical * 2
            out["height"] = .double(Double(height))
            out["placeholderY"] = .double(Double(pixelFloor((height - placeholderHeight) / 2)))
            measured.append(.record(out))

            let title = r["label"]?.text ?? ""
            var parts: [String] = []
            if loading {
                parts.append(L.voiceOver.commonLoading)
            } else if !value.isEmpty {
                parts.append(value)
            }
            if let secondary { parts.append(secondary) }
            if let badge { parts.append(badge) }
            if parts.isEmpty {
                if !title.isEmpty { spoken.append(title) }
            } else {
                let joined = parts.joined(separator: " ")
                spoken.append(title.isEmpty ? joined : "\(title): \(joined)")
            }
        }
        return .record([
            "column": .double(Double(column)),
            "rows": .list(measured),
            "spoken": .string(spoken.joined(separator: ", ")),
        ])
    }
}

@available(macOS 10.15, *)
extension WalletDetailsLoomLibrary {
    static func images(_ extra: [String: CGImage] = [:]) -> LoomImageSource {
        let pipeline = LoomImagePipeline()
        pipeline.register("walletDetails:") { name, _, _, deliver in
            if name == "walletDetails:gram" {
                deliver(NSImage(named: "Wallet_TransactionGram")?.precomposed(), true)
            } else {
                deliver(extra[name], true)
            }
            return nil
        }
        return pipeline
    }
}
