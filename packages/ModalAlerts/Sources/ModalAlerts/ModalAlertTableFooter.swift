import AppKit
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

public extension ModalAlertData {
    enum TableColor {
        case text
        case secondary
        case accent
        case red
        case fixed(NSColor)

        var loomValue: String {
            switch self {
            case .text: return "text"
            case .secondary: return "secondary"
            case .accent: return "accent"
            case .red: return "red"
            case let .fixed(color): return ModalAlertTableFooter.hex(color)
            }
        }
    }

    struct TableRow {
        public struct Badge {
            public let text: String
            public let color: NSColor?

            public init(text: String, color: NSColor?) {
                self.text = text
                self.color = color
            }
        }

        public struct Icon {
            public let key: String
            public let image: CGImage
            public let accessibilityLabel: String

            public init(key: String, image: CGImage, accessibilityLabel: String) {
                self.key = key
                self.image = image
                self.accessibilityLabel = accessibilityLabel
            }
        }

        public let title: String
        public let value: String
        public let valueColor: TableColor?
        public let link: String?
        public let badge: Badge?
        public let titleLineLimit: Int?
        public let valueLineLimit: Int?
        public let icon: Icon?

        public init(title: String, value: String, valueColor: TableColor? = nil, link: String? = nil, badge: Badge? = nil, titleLineLimit: Int? = nil, valueLineLimit: Int? = nil, icon: Icon? = nil) {
            self.title = title
            self.value = value
            self.valueColor = valueColor
            self.link = link
            self.badge = badge
            self.titleLineLimit = titleLineLimit
            self.valueLineLimit = valueLineLimit
            self.icon = icon
        }
    }
}

public extension ModalAlertData.Footer {
    static func table(id: AnyHashable, rows: [ModalAlertData.TableRow], titleColor: ModalAlertData.TableColor? = nil, onEvent: ((String, [Value]) -> Void)? = nil) -> ModalAlertData.Footer {
        ModalAlertData.Footer(id: id, loom: ModalAlertTableFooter.region(rows: rows, titleColor: titleColor, onEvent: onEvent))
    }
}

private final class ModalAlertTableIcons: LoomImageSource {
    private let images: [String: CGImage]

    init(images: [String: CGImage]) {
        self.images = images
    }

    func handles(_ name: String) -> Bool {
        images[name] != nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

enum ModalAlertTableFooter {
    static let documentId = "alerts.table_footer"

    private static let horizontalInset: CGFloat = 20
    private static let rowSpacing: CGFloat = 8
    private static let columnPadding: CGFloat = 20
    private static let badgeSpacing: CGFloat = 16
    private static let iconReserve: CGFloat = 25
    private static let referenceWidth: CGFloat = 280

    static func region(rows: [ModalAlertData.TableRow], titleColor: ModalAlertData.TableColor?, onEvent: ((String, [Value]) -> Void)?) -> ModalAlertData.LoomRegion {
        let font = NSFont.normal(.text)
        let titleWidths = rows.map { size(of: $0.title, font: font, width: .greatestFiniteMagnitude, lineLimit: nil).width }
        let column = (titleWidths.max() ?? 0) + columnPadding
        let lineHeight = size(of: "A", font: font, width: .greatestFiniteMagnitude, lineLimit: nil).height
        let referenceCap = max(1, referenceWidth / 1.5 - 40)
        let titleHeights = rows.map { max(lineHeight, size(of: $0.title, font: font, width: referenceCap, lineLimit: $0.titleLineLimit).height) }
        let reserves = rows.map { row -> CGFloat in
            let badge = row.badge.map { size(of: $0.text, font: .normal(.small), width: .greatestFiniteMagnitude, lineLimit: nil).width + badgeSpacing } ?? 0
            return badge + (row.icon == nil ? 0 : iconReserve)
        }

        var icons: [String: CGImage] = [:]
        var records: [Value] = []
        records.reserveCapacity(rows.count)
        for (index, row) in rows.enumerated() {
            var span: [String: Value] = ["text": .string(row.value)]
            if let color = row.valueColor {
                span["color"] = .string(color.loomValue)
            }
            if let link = row.link {
                span["link"] = .string(link)
            }
            var iconName = ""
            if let icon = row.icon {
                iconName = "tableFooterIcon:\(icon.key)"
                icons[iconName] = icon.image
            }
            let badgeColor: NSColor? = row.badge?.color
            let badgeText: String = badgeColor.map { ModalAlertTableFooter.hex($0) } ?? "accent"
            let badgeBackground: String = badgeColor.map { ModalAlertTableFooter.hex($0.withAlphaComponent(0.2)) } ?? "accent@0.2"
            let spoken: String
            if row.value.isEmpty {
                spoken = row.title
            } else if row.title.isEmpty {
                spoken = row.value
            } else {
                spoken = "\(row.title): \(row.value)"
            }
            let fields: [String: Value] = [
                "id": .string(String(index)),
                "title": .string(row.title),
                "titleLines": .int(row.titleLineLimit ?? 0),
                "titleHeight": .double(Double(titleHeights[index])),
                "spans": .list([.record(span)]),
                "valueLines": .int(row.valueLineLimit ?? 0),
                "hasLink": .bool(row.link != nil),
                "spoken": .string(spoken),
                "reserve": .double(Double(reserves[index])),
                "badge": .string(row.badge?.text ?? ""),
                "badgeColor": .string(badgeText),
                "badgeBg": .string(badgeBackground),
                "icon": .string(iconName),
                "iconLabel": .string(row.icon?.accessibilityLabel ?? ""),
            ]
            records.append(.record(fields))
        }
        let state: Value = .record([
            "column": .double(Double(column)),
            "titleColor": .string(titleColor?.loomValue ?? "text"),
            "rows": .list(records),
        ])
        return ModalAlertData.LoomRegion(
            source: .bundled(id: documentId, bundle: ModalAlertPresenter.shared.loomBundle),
            state: ["table": state],
            height: { proposed in
                let width = CGFloat(Int(proposed))
                let titleCap = max(1, width / 1.5 - 40)
                let effectiveColumn = min(column, titleCap + columnPadding)
                let valueWidth = width - horizontalInset * 2 - effectiveColumn - columnPadding
                var total: CGFloat = 0
                for (index, row) in rows.enumerated() {
                    let value = size(of: row.value, font: font, width: max(1, valueWidth - reserves[index]), lineLimit: row.valueLineLimit)
                    total += titleHeights[index] + rowSpacing + value.height
                }
                return total
            },
            images: icons.isEmpty ? nil : ModalAlertTableIcons(images: icons),
            onEvent: onEvent
        )
    }

    static func hex(_ color: NSColor) -> String {
        guard let color = color.usingColorSpace(.sRGB) else { return "text" }
        let argb = color.argb
        return ColorRef.rgba((argb << 8) | (argb >> 24)).string
    }

    private static func size(of string: String, font: NSFont, width: CGFloat, lineLimit: Int?) -> CGSize {
        let text = NSAttributedString.initialize(string: string, color: theme.colors.text, font: font)
        return TextSystem.shapeAttributedText(text, maxWidth: max(1, width), alignment: .natural, lineLimit: lineLimit)?.size ?? .zero
    }
}
