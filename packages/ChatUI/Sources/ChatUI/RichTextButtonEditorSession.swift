import Foundation
import PlatformServices
import LoomAppKit
import InputDataUI
import InstantPageRendering
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import RichTextEditorCore
import TelegramCore
import TelegramTheme
import Colors

@available(macOS 12, *)
final class RichTextButtonPreview: LoomHostedControl {
    static let colors: [String: ButtonColor] = ["primary": .primary, "danger": .danger, "success": .success]
    struct Spec: Equatable {
        let actionKind: String
        let style: String
        let label: String
    }

    static func parse(_ name: String) -> Spec? {
        let parts = name.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "richTextButton.preview" else { return nil }
        return Spec(actionKind: String(parts[1]), style: String(parts[2]), label: String(parts[3]))
    }

    static func control(_ element: Element, button: ButtonRef) -> RichTextButtonPreview? {
        parse(element.style.image).flatMap { RichTextButtonPreview(spec: $0, button: button) }
    }

    private static let source = LoomScreenSource.bundled(id: "chat.rich_editor.inline_button.preview", bundle: .module)
    private let loom: LoomView
    private let libraries: LoomLibraries
    private var spec: RichTextButtonPreview.Spec
    private var appearance = appAppearance

    init?(spec: RichTextButtonPreview.Spec, button: ButtonRef) {
        guard let document = try? Self.source.bundledDocument() else { return nil }
        let measure = ButtonPreviewMeasurement(button: button)
        let libraries = LoomLibraries([LoomTelegramLibraries.ui])
        libraries.bindPure("ui.attachmentMetrics") { (label: String, style: String, action: String, width: Double, _: Int) -> Value in
            measure.previewMetrics(spec: .init(actionKind: action, style: style, label: label), width: CGFloat(width))
        }
        self.libraries = libraries
        self.spec = spec
        let context = Self.context(theme: .light, libraries: libraries)
        self.loom = LoomView(document: document, context: context, initialState: [
            "actionKind": .string(spec.actionKind), "style": .string(spec.style), "label": .string(spec.label)
        ], trust: .app, rendersInitially: false, hostTextRegistry: measure.previewText)
        super.init(loom)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let next = Self.parse(element.style.image), next != spec {
            spec = next
            loom.runtime.set("actionKind", .string(next.actionKind))
            loom.runtime.set("style", .string(next.style))
            loom.runtime.set("label", .string(next.label))
        }
        let current = appAppearance
        if !appearance.isValueEqual(to: current) {
            appearance = current
            let generation = loom.runtime.value(of: "appearance")?.asInt ?? 0
            loom.runtime.set("appearance", .int(generation + 1))
            loom.update(context: Self.context(theme: theme, libraries: libraries))
        } else if loom.theme.identity != theme.identity {
            loom.theme = Self.context(theme: theme, libraries: libraries).theme
        }
        loom.updateNow()
    }

    private static func context(theme: LoomTheme, libraries: LoomLibraries) -> LoomUIContext {
        var previewTheme = theme
        previewTheme.images = { name in
            guard name.hasPrefix(ButtonPreviewMeasurement.iconPrefix) else { return nil }
            return ButtonPreviewMeasurement.icon(name)
        }
        var context = LoomUIContext(theme: previewTheme, localize: { translate(key: $0, []) })
        context.libraries = libraries
        return context
    }
}

@available(macOS 12, *)
private final class ButtonPreviewMeasurement {
    let previewText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let initialButton: ButtonRef
    private var preview = RichTextPreviewLayoutCache<RichTextButtonPreview.Spec>()
    private var metrics: (key: RichTextButtonPreview.Spec, width: CGFloat, appearance: ObjectIdentifier, value: Value)?

    init(button: ButtonRef) {
        self.initialButton = button
    }

    func previewMetrics(spec: RichTextButtonPreview.Spec, width: CGFloat) -> Value {
        let width = max(40, width)
        let appearance = ObjectIdentifier(theme)
        if let metrics, metrics.key == spec, metrics.width == width, metrics.appearance == appearance {
            return metrics.value
        }
        let laidOut = layout(spec: spec, width: width)
        guard case let .buttonRow(row)? = laidOut.layout.items.first, let entry = row.buttons.first else { return .null }
        let value = previewValue(entry.attachment, size: entry.frame.size, palette: laidOut.theme)
        metrics = (spec, width, appearance, value)
        return value
    }

    private func layout(spec: RichTextButtonPreview.Spec, width: CGFloat) -> RichTextPreviewLayout {
        preview.layout(key: spec, width: width) {
            let action: ButtonAction
            switch spec.actionKind {
            case "url": action = .url("")
            case "copyText": action = .copyText("")
            case "userProfile": action = .userProfile(peerId: 0)
            case "disabled": action = .disabled
            default: action = initialButton.action
            }
            let isLink = spec.style == "link"
            let color = isLink ? initialButton.color : RichTextButtonPreview.colors[spec.style]
            return InstantPage(
                blocks: [.buttonRow(alignment: .center, buttons: [InstantPageButton(
                    text: .plain(spec.label),
                    action: replyMarkupButtonAction(from: action),
                    color: replyMarkupColor(from: color),
                    isLink: isLink
                )])],
                media: [:], isComplete: true, rtl: false, url: "", views: nil
            )
        }
    }

    private func previewValue(_ attachment: InstantPageInlineButtonAttachment, size: CGSize, palette: InstantPageTheme) -> Value {
        let label = attachment.labelString.buttonLabel()
        let line = label.line
        let ink = line.inkBounds
        let labelWidth = attachment.size.width - 2 * attachment.horizontalPadding
        var spans: Value = .null
        if let layout = label.hostLayout(lines: [line], origins: [CGPoint(x: 0, y: attachment.ascent)],
                                          size: CGSize(width: labelWidth, height: attachment.size.height),
                                          lineHeight: attachment.size.height, paletteIdentity: 0) {
            let generation = previewText.register("button-label", layout.withFixedColors())
            spans = LoomHostText.spans(id: "button-label", generation: generation, text: label.string)
        }
        let iconName = Self.iconName(attachment.icon)
        let icon = instantPageButtonActionIcon(attachment.icon)
        let scale = System.backingScale
        return .record([
            "w": .double(size.width), "h": .double(size.height), "scale": .double(scale),
            "enabled": .bool(attachment.isEnabled), "label": .string(label.string), "spans": spans,
            "labelWidth": .double(labelWidth), "labelHeight": .double(attachment.size.height),
            "labelPad": .double(attachment.horizontalPadding), "ascent": .double(attachment.ascent),
            "inkY": ink.isEmpty || ink.isInfinite ? .null : .double(ink.midY),
            "icon": (icon == nil ? nil : iconName).map { .string(Self.iconPrefix + $0) } ?? .null,
            "iconWidth": .double(CGFloat(icon?.width ?? 0) / scale),
            "iconHeight": .double(CGFloat(icon?.height ?? 0) / scale),
            "ink": color(palette.panelPrimaryColor), "fill": color(palette.tableHeaderColor),
            "link": color(palette.linkColor), "primaryInk": color(palette.checkboxForeground), "primaryFill": color(palette.checkboxFill),
            "danger": color(palette.buttonDangerColor), "success": color(palette.buttonSuccessColor)
        ])
    }

    private func color(_ color: PlatformColor) -> Value {
        .string(String(format: "#%06x", color.rgb) + "@\(color.alphaComponent)")
    }

    static let iconPrefix = "richTextButton.icon:"

    private static func iconName(_ icon: InstantPageButtonUIIcon?) -> String? {
        switch icon {
        case .url: return "url"
        case .share: return "share"
        case .profile: return "profile"
        case .web: return "web"
        case .copy: return "copy"
        case .payment: return "payment"
        case nil: return nil
        }
    }

    static func icon(_ name: String) -> CGImage? {
        switch name.dropFirst(iconPrefix.count) {
        case "url": return instantPageButtonActionIcon(.url)
        case "share": return instantPageButtonActionIcon(.share)
        case "profile": return instantPageButtonActionIcon(.profile)
        case "web": return instantPageButtonActionIcon(.web)
        case "copy": return instantPageButtonActionIcon(.copy)
        case "payment": return instantPageButtonActionIcon(.payment)
        default: return nil
        }
    }
}
