import Cocoa
import ColorPalette
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit
import TelegramTheme

enum HostedTextNoticeLoomLibrary {
    struct Label {
        let size: CGSize
        let spans: Value
        let accessibilityValue: String?

        var record: Value {
            var fields: [String: Value] = [:]
            fields["width"] = .double(Double(size.width))
            fields["height"] = .double(Double(size.height))
            fields["spans"] = spans
            fields["spoken"] = .string(accessibilityValue ?? "")
            return .record(fields)
        }
    }

    struct Content {
        let title: Label?
        let body: Label

        var size: CGSize {
            let titleSize = title?.size ?? .zero
            return CGSize(width: max(titleSize.width, body.size.width) + 20, height: titleSize.height + body.size.height + (title == nil ? 20 : 25))
        }

        func record(in pane: CGSize, colors: ColorPalette) -> Value {
            var value = NoticeChromeRecord.fields(colors: colors, forceDark: false)
            value["title"] = title?.record ?? .null
            value["body"] = body.record
            value["paneWidth"] = .double(Double(pane.width))
            value["paneHeight"] = .double(Double(pane.height))
            value["radius"] = .double(Double(min(pane.height / 2, 20)))
            if title == nil {
                value["bodyY"] = .double(Double(bodyY(in: pane.height)))
            }
            return .record(value)
        }

        func bodyY(in height: CGFloat) -> CGFloat {
            if let title {
                return 10 + title.size.height + 5
            }
            return round((height - body.size.height) / 2)
        }
    }

    struct Model {
        let title: String?
        let body: String
        let maxSize: CGSize
        let hostText = LoomHostText(limit: 2)

        func prepare(theme: PresentationTheme) -> Content? {
            let colors = theme.colors
            let bodyText = parseMarkdownIntoAttributedString(body, attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: .normal(.text), textColor: colors.text),
                bold: MarkdownAttributeSet(font: .bold(.text), textColor: colors.text),
                link: MarkdownAttributeSet(font: .normal(.title), textColor: colors.link),
                linkAttribute: { (NSAttributedString.Key.link.rawValue, $0) }
            )).mutableCopy() as! NSMutableAttributedString
            bodyText.detectBoldColorInString(with: .medium(.title))
            var hasLinks = false
            bodyText.enumerateAttribute(.link, in: NSRange(location: 0, length: bodyText.length)) { value, _, stop in
                if value != nil {
                    hasLinks = true
                    stop.pointee = true
                }
            }
            guard !hasLinks, let bodyLayout = shape(bodyText, width: min(400, maxSize.width - 80)) else { return nil }
            var titleLayout: PreparedLabel?
            if let title {
                let titleText = NSAttributedString.initialize(string: title, color: colors.text, font: .medium(.title))
                guard let layout = shape(titleText, width: min(380, maxSize.width - 120), lineLimit: 1) else { return nil }
                titleLayout = layout
            }
            guard titleLayout?.spoken != nil || bodyLayout.spoken != nil else { return nil }
            return Content(
                title: titleLayout.map { register($0, id: "title") },
                body: register(bodyLayout, id: "body")
            )
        }

        private struct PreparedLabel {
            let layout: LoomHostTextLayout?
            let spoken: String?
        }

        private func shape(_ text: NSAttributedString, width: CGFloat, lineLimit: Int? = nil) -> PreparedLabel? {
            guard text.length > 0 else { return PreparedLabel(layout: nil, spoken: nil) }
            guard let layout = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .natural, lineLimit: lineLimit) else {
                return nil
            }
            let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
            return PreparedLabel(layout: layout, spoken: spoken.isEmpty ? nil : spoken)
        }

        private func register(_ label: PreparedLabel, id: String) -> Label {
            guard let layout = label.layout else {
                hostText.unregister(id)
                return Label(size: .zero, spans: .list([]), accessibilityValue: label.spoken)
            }
            let generation = hostText.register(id, layout.withFixedColors())
            var span: [String: Value] = [:]
            span["text"] = .string(layout.string as String)
            span["host"] = .string(id)
            span["gen"] = .int(Int(generation))
            return Label(size: layout.size, spans: .list([.record(span)]), accessibilityValue: label.spoken)
        }
    }

    static func present(for window: Window, text: String, title: String?, documentID: String) -> (() -> Void)? {
        let target = modalWindowRedirect?(window) ?? window
        let maxSize = modalParentViewRedirect?(target)?.frame.size ?? target.frame.size
        let model = Model(title: title, body: text, maxSize: maxSize)
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
              let initial = model.prepare(theme: presentation) else { return nil }
        let state: [String: Value] = ["data": initial.record(in: initial.size, colors: presentation.colors)]
        guard let screen = LoomScreens.make(
            .bundled(id: documentID, bundle: .module),
            environment: environment,
            account: nil,
            state: state,
            hostTextRegistry: model.hostText
        ) as? LoomScreenController else { return nil }
        let modal = NoticeModalController(screen, size: initial.size, bordered: false)
        modal.themeUpdate = { screen, theme, pane in
            guard let data = model.prepare(theme: theme) else { return }
            screen.set("data", data.record(in: pane, colors: theme.colors))
        }
        showModal(with: modal, for: window, isOverlay: true, animationType: .scaleCenter)
        return { [weak modal] in modal?.close() }
    }
}
