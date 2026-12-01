import AppKit
import TGUIKit

private final class SettingsPickerSearchItem: TableRowItem {
    static let top: CGFloat = 2
    static let height = top + SettingsSearchField.height + 12
    let field: SettingsSearchField

    init(_ size: NSSize, field: SettingsSearchField) {
        self.field = field
        super.init(size)
    }

    override var stableId: AnyHashable { ObjectIdentifier(SettingsPickerSearchItem.self) }
    override var height: CGFloat { Self.height }
    override func viewClass() -> AnyClass { SettingsPickerSearchRow.self }
}

private final class SettingsPickerSearchRow: SettingsPlainRowView {
    private var field: SettingsSearchField?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        layer?.zPosition = 1
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { .clear }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsPickerSearchItem else { return }
        if field !== item.field || item.field.superview !== self {
            field?.removeFromSuperview()
            field = item.field
            addSubview(item.field)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let inset = SettingsTheme.inset(bounds.width)
        field?.frame = NSMakeRect(inset, SettingsPickerSearchItem.top, max(0, bounds.width - inset * 2), SettingsSearchField.height)
    }
}

final class SettingsPickerEmptyState: View {
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(wrappingLabelWithString: "")

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        isHidden = true
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 26, weight: .light))
        icon.contentTintColor = presentation.colors.grayIcon
        icon.setAccessibilityElement(false)
        title.font = .medium(14)
        title.textColor = presentation.colors.text
        title.alignment = .center
        subtitle.font = .normal(12.5)
        subtitle.textColor = presentation.colors.grayText
        subtitle.alignment = .center
        let stack = NSStackView(views: [icon, title, subtitle])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 3
        stack.setCustomSpacing(10, after: icon)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24)
        ])
    }

    func setContent(title: String, subtitle: String) {
        self.title.stringValue = title
        self.subtitle.stringValue = subtitle
    }

    required init?(coder: NSCoder) { fatalError() }
}

final class SettingsPickerView: View {
    let search = SettingsSearchField(frame: NSMakeRect(0, 0, 200, SettingsSearchField.height))
    let emptyState = SettingsPickerEmptyState(frame: .zero)
    let results: TableView

    required init(frame frameRect: NSRect) {
        results = TableView(frame: NSRect(origin: .zero, size: frameRect.size))
        super.init(frame: frameRect)
        addSubview(results)
        addSubview(emptyState)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        results.frame = bounds
        let top = SettingsPickerController.headerHeight + SettingsPickerSearchItem.height
        emptyState.frame = NSMakeRect(0, top, bounds.width, max(0, bounds.height - top - SettingsTheme.inset(bounds.width)))
    }
}

final class SettingsPickerController: ModalViewController {
    static let rowHeight: CGFloat = 44
    static let headerHeight: CGFloat = 56
    static let width: CGFloat = 400

    private enum Spacer { case footer }

    struct Option: Hashable {
        let id: String
        let title: String
    }

    struct Copy {
        let searchPlaceholder: String
        let emptyTitle: String
        let emptySubtitle: String
    }

    private let pickerTitle: String
    private let selectedID: String?
    private let copy: Copy
    private let options: [Option]
    private let choose: (String) -> Void
    private var query = ""
    private(set) var results: [Option] = []

    static func height(options: Int) -> CGFloat {
        let rows = options > 8 ? 8.5 : CGFloat(max(3, options))
        return rows * rowHeight + SettingsPickerSearchItem.height + (options > 8 ? 0 : SettingsTheme.inset(width))
    }

    init(title: String, options: [Option], selectedID: String?, copy: Copy, choose: @escaping (String) -> Void) {
        pickerTitle = title
        self.selectedID = selectedID
        self.copy = copy
        self.choose = choose
        var known = Set<String>()
        self.options = options.filter { known.insert($0.id).inserted }
        super.init(frame: NSMakeRect(0, 0, Self.width, Self.height(options: self.options.count)))
        bar = .init(height: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewClass() -> AnyClass { SettingsPickerView.self }

    private var pickerView: SettingsPickerView { view as! SettingsPickerView }

    override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        let close = ModalHeaderData(handler: { [weak self] in self?.close() }, isCloseButton: true, accessibilityLabel: L10n.tr("settingsAbout.close")) //TODOLANG
        return (left: close, center: ModalHeaderData(title: pickerTitle), right: nil)
    }

    override var modalTheme: ModalViewController.Theme {
        return .init(presentation: presentation)
    }

    override var containerBackground: NSColor {
        return presentation.colors.listBackground
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let view = pickerView
        view.backgroundColor = presentation.colors.listBackground
        view.results.getBackgroundColor = { presentation.colors.listBackground }
        view.results.backgroundColor = presentation.colors.listBackground
        view.results.contentInsets = NSEdgeInsets(top: Self.headerHeight, left: 0, bottom: 0, right: 0)
        view.search.update(placeholder: copy.searchPlaceholder, text: "", fill: nil) { [weak self] text in
            self?.filter(text)
        }
        view.emptyState.setContent(title: copy.emptyTitle, subtitle: copy.emptySubtitle)
        filter("")
        readyOnce()
    }

    override var dynamicSize: Bool {
        return true
    }

    override func measure(size: NSSize) {
        let least = Self.rowHeight * 3 + SettingsPickerSearchItem.height
        let most = max(least, size.height - Self.headerHeight - 120)
        modal?.resize(with: NSMakeSize(Self.width, min(Self.height(options: options.count), most)), animated: false)
        modal?.makeHeaderState(state: .normal, animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let size = modal?.window.contentView?.frame.size {
            measure(size: size)
        }
        pickerView.search.focus()
    }

    func filter(_ text: String) {
        query = text
        let terms = text.split(whereSeparator: \.isWhitespace)
        results = options.filter { option in
            terms.allSatisfy { term in
                option.title.localizedStandardContains(String(term)) || option.id.localizedStandardContains(String(term))
            }
        }

        let view = pickerView
        let table = view.results
        let size = view.frame.size
        let items: [TableRowItem] = results.enumerated().map { index, option in
            let isSelected = option.id == selectedID
            return SettingsRowItem(size, id: option.id, title: option.title, titleLines: 1, accessory: isSelected ? .mark("checkmark", presentation.colors.accent) : .none, position: .of(index, in: results.count), action: { [weak self] in
                self?.select(option)
            })
        }
        view.emptyState.isHidden = !items.isEmpty
        if table.count == 0 {
            let search = SettingsPickerSearchItem(size, field: view.search)
            let footer = SettingsSpacerItem(size, id: Spacer.footer, height: SettingsTheme.inset(size.width))
            table.insert(items: [search] + items + [footer])
        } else {
            let oldResults = Array(1..<(table.count - 1))
            let newResults = items.enumerated().map { ($0.offset + 1, $0.element) }
            table.merge(with: TableUpdateTransition(deleted: oldResults, inserted: newResults, updated: [], state: .up(false)))
        }
    }

    override func returnKeyAction() -> KeyHandlerResult {
        guard results.count == 1, let option = results.first else { return .rejected }
        select(option)
        return .invoked
    }

    private func select(_ option: Option) {
        close()
        if option.id != selectedID {
            choose(option.id)
        }
    }
}
