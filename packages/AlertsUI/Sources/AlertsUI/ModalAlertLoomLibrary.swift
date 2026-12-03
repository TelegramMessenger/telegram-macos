import Cocoa
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ModalAlertLoomLibrary {
    enum Slot: String {
        case header
        case footer
        case footer1
    }

    struct Screen {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let images: LoomImageSource
        let mediaMeasure: LoomNativeControlMeasure
        let meta: [String: Value]
        let account: AnyObject?
        let chromePresentation: TelegramPresentationTheme?
        let field: () -> ModalAlertData.Field?
        let onClose: () -> Void
    }

    static let fieldId = "footer1Field"
    static let plainFieldId = "footerField"

    static var supportsField: Bool {
        (try? LoomScreenSource.bundled(id: "alerts.modal", bundle: .module).bundledDocument())?.meta["richField"]?.isTruthy == true
    }

    final class Session {
        var data: ModalAlertData
        let fixedPresentation: TelegramPresentationTheme?
        let layout: ModalAlertData.Layout?
        var revision = 1
        var headerRevision = 0
        var footerRevision = 0
        var footer1Revision = 0
        var fieldRevision = 0
        let ownershipTransfer = OwnershipTransferLoomLibrary()
        lazy var supportsField: Bool = ModalAlertLoomLibrary.supportsField
        var links: [String: Any] = [:]
        var onUpdate: ((Value) -> Void)?
        weak var loomView: LoomView?
        private var rowCache: [Slot: (key: String, width: CGFloat, themeId: ObjectIdentifier, item: AnyObject)] = [:]
        private var regionControls: [Slot: WeakRegionControl] = [:]
        private var onDeinit: (() -> Void)?
        private var isClosed = false

        var currentPresentation: TelegramPresentationTheme {
            fixedPresentation ?? theme
        }

        var chromePresentation: TelegramPresentationTheme? {
            layout?.usesFullHeaderInset == true ? fixedPresentation : nil
        }

        var showsField: Bool {
            data.footer != nil && data.footer1Field != nil && supportsField
        }

        var shownField: ModalAlertData.Field? {
            if let field = data.footerField { return field }
            return showsField ? data.footer1Field : nil
        }

        init(data: ModalAlertData, presentation: TelegramPresentationTheme, layout: ModalAlertData.Layout?, onDeinit: (() -> Void)?) {
            self.data = data
            self.fixedPresentation = layout?.usesFullHeaderInset == true || presentation !== theme ? presentation : nil
            self.layout = layout
            self.onDeinit = onDeinit
        }

        deinit {
            finish()
        }

        func finish() {
            guard !isClosed else { return }
            isClosed = true
            rowCache.removeAll()
            regionControls.removeAll()
            links.removeAll()
            onUpdate = nil
            let handler = onDeinit
            onDeinit = nil
            handler?()
        }

        private final class WeakRegionControl {
            weak var control: ModalAlertLoomRegionControl?

            init(_ control: ModalAlertLoomRegionControl) {
                self.control = control
            }
        }

        func region(for slot: Slot) -> ModalAlertData.LoomRegion? {
            guard !rowKey(for: slot).isEmpty else { return nil }
            switch slot {
            case .header:
                guard case let .loom(region)? = data.header?.content else { return nil }
                return region
            case .footer:
                guard case let .loom(region)? = data.footer?.content else { return nil }
                return region
            case .footer1:
                guard case let .loom(region)? = data.footer1?.content else { return nil }
                return region
            }
        }

        func makeRegionControl(for slot: Slot) -> ModalAlertLoomRegionControl {
            let control = ModalAlertLoomRegionControl(session: self, slot: slot)
            regionControls[slot] = WeakRegionControl(control)
            return control
        }

        private func syncRegions(previous: [Slot: String]) -> Set<String> {
            var keys: Set<String> = []
            for slot in [Slot.header, .footer, .footer1] {
                let key = rowKey(for: slot)
                guard let region = region(for: slot), previous[slot] == key else { continue }
                regionControls[slot]?.control?.apply(region)
                keys.insert(key)
            }
            return keys
        }

        func apply(_ updated: ModalAlertData) {
            guard !isClosed else { return }
            var previousRegions: [Slot: String] = [:]
            for slot in [Slot.header, .footer, .footer1] where region(for: slot) != nil {
                previousRegions[slot] = rowKey(for: slot)
            }
            if updated.header != data.header {
                headerRevision += 1
                rowCache[.header] = nil
            }
            if updated.footer != data.footer {
                footerRevision += 1
                rowCache[.footer] = nil
            }
            if updated.footer1 != data.footer1 || (updated.footer == nil) != (data.footer == nil) {
                footer1Revision += 1
                rowCache[.footer1] = nil
            }
            if updated.footerField != data.footerField || updated.footer1Field != data.footer1Field {
                fieldRevision += 1
                rowCache[.footer1] = nil
            }
            data = updated
            revision += 1
            let regionKeys = syncRegions(previous: previousRegions)
            onUpdate?(makeRecord())
            if !regionKeys.isEmpty {
                loomView?.invalidateMedia { regionKeys.contains($0) }
            }
        }

        func refreshTheme() {
            guard !isClosed else { return }
            if data.header != nil { headerRevision += 1 }
            if data.footer != nil { footerRevision += 1 }
            if data.footer1 != nil { footer1Revision += 1 }
            rowCache.removeAll()
            onUpdate?(makeRecord())
        }

        func rowKey(for slot: Slot) -> String {
            switch slot {
            case .header:
                switch data.header?.content {
                case .row?, .loom?:
                    return "modalAlert:header:\(headerRevision)"
                default:
                    return ""
                }
            case .footer:
                return data.footer == nil ? "" : "modalAlert:footer:\(footerRevision)"
            case .footer1:
                return data.footer == nil || data.footer1 == nil || showsField ? "" : "modalAlert:footer1:\(footer1Revision)"
            }
        }

        func parseSlot(_ name: String) -> Slot? {
            guard name.hasPrefix("modalAlert:") else { return nil }
            let parts = name.split(separator: ":")
            guard parts.count == 3 else { return nil }
            guard let slot = Slot(rawValue: String(parts[1])), name == rowKey(for: slot) else { return nil }
            return slot
        }

        func invalidateRow(_ slot: Slot) {
            let key = rowKey(for: slot)
            guard !key.isEmpty else { return }
            if let cached = rowCache[slot], cached.key == key {
                AlertsUIHooks.shared.makeHostedRowSize(cached.item, cached.width, cached.width)
            }
            loomView?.invalidateMedia { $0 == key }
        }

        func rowItem(for slot: Slot, key: String, width: CGFloat) -> AnyObject? {
            guard !isClosed, width > 0 else { return nil }
            let presentation = currentPresentation
            let themeId = ObjectIdentifier(presentation)
            if let cached = rowCache[slot], cached.key == key, cached.themeId == themeId {
                if cached.width != width {
                    AlertsUIHooks.shared.makeHostedRowSize(cached.item, width, cached.width)
                    rowCache[slot] = (key, width, themeId, cached.item)
                }
                return cached.item
            }
            let size = NSMakeSize(width, 0)
            let item: AnyObject?
            switch slot {
            case .header:
                guard case let .row(make)? = data.header?.content else { return nil }
                item = make(size, slot, presentation)
            case .footer:
                guard case let .row(make)? = data.footer?.content else { return nil }
                item = make(size, slot, presentation, { [weak self] in
                    self?.invalidateRow(.footer)
                })
            case .footer1:
                guard case let .row(make)? = data.footer1?.content else { return nil }
                item = make(size, slot, presentation, { [weak self] in
                    self?.invalidateRow(.footer1)
                })
            }
            guard let item else { return nil }
            AlertsUIHooks.shared.makeHostedRowSize(item, width, 0)
            rowCache[slot] = (key, width, themeId, item)
            return item
        }

        func makeRecord() -> Value {
            links.removeAll()
            let presentation = currentPresentation
            let colors = presentation.colors
            let monochrome = colors.parent.isMonochrome && data.backgroundColor == nil
            let bgColor: String
            if monochrome {
                bgColor = colors.isDark ? "surface" : "card"
            } else if let custom = data.backgroundColor {
                bgColor = ModalAlertLoomLibrary.hex(custom)
            } else {
                bgColor = "background"
            }

            let alignment: String
            switch data.alignment {
            case .left:
                alignment = "leading"
            case .right:
                alignment = "trailing"
            default:
                alignment = "center"
            }

            let infoSpans: Value
            let closeOnInfoLink: Bool
            if let attributedInfo = data.attributedInfo {
                infoSpans = spans(from: attributedInfo, defaultColor: colors.darkGrayText)
                closeOnInfoLink = false
            } else if !data.info.isEmpty {
                let info = parseMarkdownIntoAttributedString(
                    data.info,
                    attributes: MarkdownAttributes(
                        body: MarkdownAttributeSet(font: .normal(.text), textColor: colors.darkGrayText),
                        bold: MarkdownAttributeSet(font: .bold(.text), textColor: colors.darkGrayText),
                        link: MarkdownAttributeSet(font: .medium(.text), textColor: colors.accent),
                        linkAttribute: { contents in
                            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.markdownLink(contents))
                        }
                    )
                ).mutableCopy() as! NSMutableAttributedString
                info.detectBoldColorInString(with: data.infoEmphasisFont)
                infoSpans = spans(from: info, defaultColor: colors.darkGrayText)
                closeOnInfoLink = true
            } else {
                infoSpans = .list([])
                closeOnInfoLink = false
            }

            let descSpans: Value
            if let desc = data.description {
                let text = parseMarkdownIntoAttributedString(
                    desc.string,
                    attributes: MarkdownAttributes(
                        body: MarkdownAttributeSet(font: .normal(.text), textColor: colors.text),
                        bold: MarkdownAttributeSet(font: .bold(.text), textColor: colors.text),
                        link: MarkdownAttributeSet(font: .medium(.text), textColor: colors.accent),
                        linkAttribute: { contents in
                            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.externalLink(contents, false))
                        }
                    )
                ).mutableCopy() as! NSMutableAttributedString
                text.detectBoldColorInString(with: .medium(.text))
                descSpans = spans(from: text, defaultColor: colors.text)
            } else {
                descSpans = .list([])
            }

            let optionRecords: [Value] = data.options.map { option in
                let text = parseMarkdownIntoAttributedString(
                    option.string,
                    attributes: MarkdownAttributes(
                        body: MarkdownAttributeSet(font: .normal(.text), textColor: colors.text),
                        bold: MarkdownAttributeSet(font: .bold(.text), textColor: colors.text),
                        link: MarkdownAttributeSet(font: .medium(.text), textColor: colors.accent),
                        linkAttribute: { contents in
                            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.externalLink(contents, false))
                        }
                    )
                ).mutableCopy() as! NSMutableAttributedString
                text.detectBoldColorInString(with: .medium(.text))
                return .record([
                    "spans": spans(from: text, defaultColor: colors.text),
                    "selected": .bool(option.isSelected),
                    "mandatory": .bool(option.mandatory),
                    "uncheckEverything": .bool(option.uncheckEverything),
                ])
            }

            let okTint: String
            let okColor: String
            if data.isDestructive && colors.parent.isMonochrome {
                let red = colors.redUI
                let blended = red.blended(withFraction: 0.25, of: .black) ?? red
                okTint = ModalAlertLoomLibrary.hex(blended)
                okColor = "#ffffff"
            } else {
                okTint = "accent"
                okColor = "accentText"
            }

            let hasSecond: Bool
            let secondTitle: String
            let isThird: Bool
            if case let .confirm(text, third) = data.mode {
                hasSecond = true
                secondTitle = text
                isThird = third
            } else {
                hasSecond = false
                secondTitle = ""
                isThird = false
            }

            var record: [String: Value] = [
                "ready": .bool(true),
                "revision": .int(revision),
                "bgColor": .string(bgColor),
                "glassAppearance": chromePresentation.map { .string($0.colors.isDark ? "dark" : "light") } ?? .null,
                "alignment": .string(alignment),
                "infoCentering": .string(layout?.usesFullHeaderInset == true ? "round" : "floor"),
                "infoSpans": infoSpans,
                "infoColor": .string(ModalAlertLoomLibrary.hex(colors.darkGrayText)),
                "closeOnInfoLink": .bool(closeOnInfoLink),
                "options": .list(optionRecords),
                "descSpans": descSpans,
                "descOnlyWhenEnabled": .bool(data.description?.onlyWhenEnabled ?? false),
                "disclaimer": .string(data.disclaimer ?? ""),
                "headerKey": .string(rowKey(for: .header)),
                "ownershipTransfer": ownershipTransfer.record(data.header?.content),
                "footerKey": .string(rowKey(for: .footer)),
                "footer1Key": .string(rowKey(for: .footer1)),
                "footerBottomInset": .double(Double(data.footerBottomInset)),
                "ok": .string(data.ok),
                "okColor": .string(okColor),
                "okTint": .string(okTint),
                "okFitWidth": .double(Double(ModalAlertLoomLibrary.buttonFitWidth(data.ok))),
                "hasSecond": .bool(hasSecond),
                "second": .string(secondTitle),
                "secondColor": .string(ModalAlertLoomLibrary.hex(colors.darkGrayText)),
                "secondFitWidth": .double(hasSecond ? Double(ModalAlertLoomLibrary.buttonFitWidth(secondTitle)) : 0),
                "isThird": .bool(isThird),
                "stacksButtons": .bool(data.stacksButtons),
                "exactWidePrimaryActionWidth": .bool(data.usesExactWidePrimaryActionWidth),
            ]
            if let note = data.footerNote {
                record["footerNote"] = .record([
                    "spans": spans(from: note.text, defaultColor: colors.text),
                    "top": .double(note.top),
                    "bottom": .double(note.bottom),
                    "alignment": .string(note.alignment == .left ? "leading" : note.alignment == .right ? "trailing" : "center"),
                ])
            }
            if let field = shownField {
                record["field"] = .record([
                    "revision": .int(fieldRevision),
                    "id": .string(data.footerField == nil ? ModalAlertLoomLibrary.fieldId : ModalAlertLoomLibrary.plainFieldId),
                    "plain": .bool(data.footerField != nil),
                    "placeholder": .string(field.placeholder),
                    "limit": .int(field.limit),
                    "emoji": .bool(field.emoji),
                    "transforms": .bool(field.transforms),
                    "text": .string(field.text),
                    "entities": field.entities,
                ])
            }
            return .record(record)
        }

        private func spans(from attributed: NSAttributedString, defaultColor: NSColor) -> Value {
            guard attributed.length > 0 else { return .list([]) }
            var out: [Value] = []
            attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attrs, range, _ in
                let string = attributed.attributedSubstring(from: range).string
                guard !string.isEmpty else { return }
                let font = attrs[.font] as? NSFont ?? .normal(.text)
                let color = attrs[.foregroundColor] as? NSColor ?? defaultColor
                var record: [String: Value] = [
                    "text": .string(string),
                    "size": .double(Double(font.pointSize)),
                    "weight": .string(ModalAlertLoomLibrary.weight(font)),
                    "color": .string(ModalAlertLoomLibrary.hex(color)),
                ]
                let symbolic = font.fontDescriptor.symbolicTraits
                if symbolic.contains(.italic) {
                    record["italic"] = .bool(true)
                }
                if symbolic.contains(.monoSpace) {
                    record["mono"] = .bool(true)
                }
                if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 {
                    record["strike"] = .bool(true)
                }
                if let underline = attrs[.underlineStyle] as? Int, underline != 0 {
                    record["underline"] = .bool(true)
                }
                if attrs[TextInputAttributes.spoiler] != nil {
                    record["spoiler"] = .bool(true)
                }
                if let linkValue = attrs[.link] {
                    let token = "link:\(links.count)"
                    links[token] = linkValue
                    record["link"] = .string(token)
                }
                out.append(.record(record))
            }
            return .list(out)
        }
    }

    static func make(
        data: ModalAlertData,
        presentation: TelegramPresentationTheme,
        layout: ModalAlertData.Layout?,
        takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)?,
        onDeinit: (() -> Void)?
    ) -> Screen {
        let session = Session(data: data, presentation: presentation, layout: layout, onDeinit: onDeinit)
        let libraries = LoomLibraries([LoomTelegramLibraries.modalAlert])

        libraries.implementSource("modalAlert.state") { [session] _, call, update in
            session.loomView = call.origin as? LoomView
            session.onUpdate = update
            update(session.makeRecord())
            let appearanceDisposable = MetaDisposable()
            if session.fixedPresentation == nil {
                var applied = appAppearance
                appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak session = session] appearance in
                    guard appearance != applied else { return }
                    applied = appearance
                    session?.refreshTheme()
                }))
            }
            return { [weak session = session] in
                appearanceDisposable.dispose()
                session?.onUpdate = nil
            }
        }

        libraries.implementAction("modalAlert.openLink") { args, _ in
            guard let target = args.first?.asString, let link = session.links[target] else { return }
            LinkHooks.shared.globalLinkExecutor().processURL(link)
        }
        libraries.linkValue = { [weak session] in session?.links[$0] }

        takeNewData? { [weak session] updated in
            if Thread.isMainThread {
                session?.apply(updated)
            } else {
                DispatchQueue.main.async { [weak session] in
                    session?.apply(updated)
                }
            }
        }

        let size = minimumSize(data)
        let hasHeader = !(data.title ?? "").isEmpty
        let monochrome = presentation.colors.parent.isMonochrome && data.backgroundColor == nil
        let modalBackground = monochrome ? (presentation.colors.isDark ? "surface" : "card") : "background"
        var meta: [String: Value] = [
            "width": .double(Double(max(size.width, 280))),
            "height": .double(Double(size.height)),
            "header": .bool(hasHeader),
            "closeButton": .bool(hasHeader && data.hasClose),
            "border": .bool(monochrome),
            "modalBackground": .string(modalBackground),
        ]
        if let layout {
            meta["horizontalInset"] = .double(Double(layout.horizontalInset))
        }

        let media: LoomNativeControlFactory = { element, _ in
            guard let slot = session.parseSlot(element.style.image) else { return nil }
            if session.region(for: slot) != nil {
                return session.makeRegionControl(for: slot)
            }
            return ModalAlertHostedRow(session: session, slot: slot)
        }

        let mediaMeasure: LoomNativeControlMeasure = { element, maxWidth in
            guard let slot = session.parseSlot(element.style.image) else { return nil }
            if let region = session.region(for: slot) {
                return CGSize(width: maxWidth, height: region.height(maxWidth))
            }
            guard let item = session.rowItem(for: slot, key: element.style.image, width: maxWidth) else { return nil }
            return CGSize(width: maxWidth, height: AlertsUIHooks.shared.hostedRowHeight(item))
        }

        return Screen(
            libraries: libraries,
            media: media,
            images: session.ownershipTransfer,
            mediaMeasure: mediaMeasure,
            meta: meta,
            account: session.shownField?.context,
            chromePresentation: session.chromePresentation,
            field: { [weak session] in session?.shownField },
            onClose: {
                session.finish()
            }
        )
    }

    static func deliverResult(_ value: Value, field: ModalAlertData.Field? = nil, completion: @escaping (ModalAlertResult) -> Void, cancel: @escaping () -> Void) {
        guard case let .record(fields) = value, let action = fields["action"]?.asString else { return }
        switch action {
        case "confirm":
            if let field, let text = fields["fieldText"]?.asString {
                field.update(text, fields["fieldEntities"] ?? .list([]))
            }
            var selected: [Int: Bool] = [:]
            if let list = fields["selected"]?.asList {
                for (index, item) in list.enumerated() {
                    selected[index] = item.isTruthy
                }
            }
            completion(ModalAlertResult(selected: selected))
        case "third":
            completion(ModalAlertResult(selected: [0: true]))
        case "cancel":
            cancel()
        default:
            break
        }
    }

    static func minimumSize(_ data: ModalAlertData) -> NSSize {
        let ok = NSAttributedString.initialize(string: data.ok, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width + 40

        var cancel: CGFloat = 0
        if case let .confirm(text, _) = data.mode {
            cancel = max(NSAttributedString.initialize(string: text, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width + 40, ok - 80)
        }

        var optionW: CGFloat = 0
        for option in data.options {
            let text = parseMarkdownIntoAttributedString(
                option.string,
                attributes: MarkdownAttributes(
                    body: MarkdownAttributeSet(font: .normal(.text), textColor: .white),
                    bold: MarkdownAttributeSet(font: .bold(.text), textColor: .white),
                    link: MarkdownAttributeSet(font: .medium(.text), textColor: .white),
                    linkAttribute: { contents in
                        return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.externalLink(contents, false))
                    }
                )
            )
            optionW = max(text.sizeFittingWidth(.greatestFiniteMagnitude).width, optionW)
        }

        var size = NSMakeSize(260, 300)
        let buttonWidth = data.stacksButtons ? max(cancel, ok) : cancel + ok + 10
        size.width = max(buttonWidth + 40, size.width)
        size.width = round(min(max(size.width, 350), max(optionW + 40 + 40, size.width)))

        if let width = data.width {
            size.width = width
        }

        return size
    }

    static func buttonFitWidth(_ title: String) -> CGFloat {
        let text = NSAttributedString.initialize(string: title, color: .white, font: .medium(.text))
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1) else { return 0 }
        return layout.size.width + 20
    }

    static func hex(_ color: NSColor) -> String {
        guard let color = color.usingColorSpace(.sRGB) else { return "text" }
        let argb = color.argb
        return ColorRef.rgba((argb << 8) | (argb >> 24)).string
    }

    static func weight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        if w >= NSFont.Weight.black.rawValue - 0.01 { return "black" }
        if w >= NSFont.Weight.heavy.rawValue - 0.01 { return "heavy" }
        if w >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if w >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if w >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        if w <= NSFont.Weight.ultraLight.rawValue + 0.01 { return "ultraLight" }
        if w <= NSFont.Weight.thin.rawValue + 0.01 { return "thin" }
        if w <= NSFont.Weight.light.rawValue + 0.01 { return "light" }
        return "regular"
    }
}

final class ModalAlertHostedRow: LoomNativeControl {
    private let container = ModalAlertRowHostView(frame: .zero)
    private let session: ModalAlertLoomLibrary.Session
    private let slot: ModalAlertLoomLibrary.Slot
    private var appliedKey: String?
    private var appliedWidth: CGFloat = -1
    private var appliedTheme: ObjectIdentifier?

    var view: NSView { container }

    init(session: ModalAlertLoomLibrary.Session, slot: ModalAlertLoomLibrary.Slot) {
        self.session = session
        self.slot = slot
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let key = element.style.image
        let width = element.frame.width
        guard width > 0 else { return }
        let themeId = ObjectIdentifier(session.currentPresentation)
        guard key != appliedKey || width != appliedWidth || themeId != appliedTheme else { return }
        appliedKey = key
        appliedWidth = width
        appliedTheme = themeId
        guard let item = session.rowItem(for: slot, key: key, width: width) else { return }
        container.update(item: item, width: width, animated: animated)
    }
}

private final class ModalAlertRowHostView: View {
    private(set) var rowView: NSView?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(item: AnyObject, width: CGFloat, animated: Bool) {
        let hooks = AlertsUIHooks.shared
        let size = NSMakeSize(width, hooks.hostedRowHeight(item))
        guard let targetClass: AnyClass = hooks.hostedRowViewClass(item) else { return }
        let view: NSView
        if let existing = rowView, type(of: existing) == targetClass {
            view = existing
        } else {
            rowView?.removeFromSuperview()
            guard let created = hooks.makeHostedRowView(item, NSRect(origin: .zero, size: size)) else { return }
            rowView = created
            addSubview(created)
            view = created
        }
        hooks.updateHostedRowView(view, item, size, animated)
        focusOnce()
    }

    private var focused = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusOnce()
    }

    private func focusOnce() {
        guard !focused, window != nil, let rowView, let responder = AlertsUIHooks.shared.hostedRowFirstResponder(rowView) else { return }
        focused = true
        DispatchQueue.main.async { [weak self, weak responder] in
            guard let window = self?.window, let responder else { return }
            _ = window.makeFirstResponder(responder)
        }
    }

    override func layout() {
        super.layout()
        guard let rowView else { return }
        AlertsUIHooks.shared.layoutHostedRowView(rowView, bounds)
    }
}
