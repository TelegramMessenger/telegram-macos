import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import Localization
import InputDataUI
import GeneralRows
import AlertsUI
import LocalAgent

private let _id_avatar = InputDataIdentifier("_id_avatar")
private let _id_name = InputDataIdentifier("_id_name")
private let _id_instructions = InputDataIdentifier("_id_instructions")
private let _id_save = InputDataIdentifier("_id_save")

final class AIAgentAvatarPickerItem: GeneralRowItem {
    static let preview: CGFloat = 72
    static let cell: CGFloat = 36
    static let swatch: CGFloat = 26

    let avatar: LocalAgentAvatar
    let emoji: [String]
    let select: (LocalAgentAvatar) -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, avatar: LocalAgentAvatar, emoji: [String], viewType: GeneralViewType, select: @escaping (LocalAgentAvatar) -> Void) {
        self.avatar = avatar
        self.emoji = emoji
        self.select = select
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }

    var perRow: Int {
        return max(1, Int((blockWidth - viewType.innerInset.left - viewType.innerInset.right + 6) / (AIAgentAvatarPickerItem.cell + 6)))
    }

    override var height: CGFloat {
        let rows = CGFloat((emoji.count + perRow - 1) / perRow)
        let palettes = CGFloat((LocalAgentAvatar.palettes + perRow - 1) / perRow)
        let shapes = CGFloat((LocalAgentAvatar.shapes + perRow - 1) / perRow)
        let inset = viewType.innerInset
        return inset.top + AIAgentAvatarPickerItem.preview + 16 + rows * (AIAgentAvatarPickerItem.cell + 6) + 10 + palettes * (AIAgentAvatarPickerItem.cell + 6) + 10 + shapes * (AIAgentAvatarPickerItem.cell + 6) + inset.bottom
    }

    override func viewClass() -> AnyClass {
        return AIAgentAvatarPickerView.self
    }

    override var accessibilityLabel: String? {
        return strings().voiceOverCommonPhoto
    }
}

private final class AIAgentAvatarCell: Control {
    let image = View()
    var onClick: (() -> Void)?
    private var isChosen = false

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .radioButton
    }

    override func accessibilityValue() -> Any? {
        return NSNumber(value: isChosen)
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        image.isEventLess = true
        addSubview(image)
        layer?.cornerRadius = frameRect.width / 2
        scaleOnClick = true
        set(handler: { [weak self] _ in
            self?.onClick?()
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(contents: CGImage?, side: CGFloat, selected: Bool) {
        image.frame = NSMakeRect((frame.width - side) / 2, (frame.height - side) / 2, side, side)
        image.layer?.contents = contents
        image.layer?.cornerRadius = side / 2
        isChosen = selected
        layer?.borderWidth = selected ? 2 : 0
        layer?.borderColor = theme.colors.accent.cgColor
    }
}

private final class AIAgentAvatarPickerView: GeneralContainableRowView {
    private let preview = View()
    private var emojiCells: [AIAgentAvatarCell] = []
    private var paletteCells: [AIAgentAvatarCell] = []
    private var shapeCells: [AIAgentAvatarCell] = []

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        containerView.addSubview(preview)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func cells(_ cells: inout [AIAgentAvatarCell], count: Int) {
        while cells.count > count {
            cells.removeLast().removeFromSuperview()
        }
        while cells.count < count {
            let cell = AIAgentAvatarCell(frame: NSMakeRect(0, 0, AIAgentAvatarPickerItem.cell, AIAgentAvatarPickerItem.cell))
            containerView.addSubview(cell)
            cells.append(cell)
        }
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIAgentAvatarPickerItem else {
            return
        }
        let scale = System.backingScale
        let avatar = item.avatar
        preview.layer?.contents = AIAgentAvatarArtwork.image(emoji: avatar.emoji, palette: avatar.palette, shape: avatar.shape, size: AIAgentAvatarPickerItem.preview * scale)
        preview.setFrameSize(NSMakeSize(AIAgentAvatarPickerItem.preview, AIAgentAvatarPickerItem.preview))

        cells(&emojiCells, count: item.emoji.count)
        for (cell, emoji) in zip(emojiCells, item.emoji) {
            let side = AIAgentAvatarPickerItem.cell - 6
            cell.update(contents: AIAgentAvatarArtwork.image(emoji: emoji, palette: avatar.palette, shape: avatar.shape, size: side * scale), side: side, selected: emoji == avatar.emoji)
            cell.onClick = {
                item.select(LocalAgentAvatar(emoji: emoji, palette: avatar.palette, shape: avatar.shape))
            }
            cell.setAccessibilityLabel(emoji)
        }
        cells(&paletteCells, count: LocalAgentAvatar.palettes)
        for (palette, cell) in paletteCells.enumerated() {
            let side = AIAgentAvatarPickerItem.swatch
            cell.update(contents: AIAgentAvatarArtwork.image(emoji: avatar.emoji, palette: palette, shape: avatar.shape, size: side * scale, drawsEmoji: false), side: side, selected: palette == avatar.palette)
            cell.onClick = {
                item.select(LocalAgentAvatar(emoji: avatar.emoji, palette: palette, shape: avatar.shape))
            }
            cell.setAccessibilityLabel(strings().aiAgentEditControllerColor(Int(palette + 1)))
        }
        cells(&shapeCells, count: LocalAgentAvatar.shapes)
        for (shape, cell) in shapeCells.enumerated() {
            let side = AIAgentAvatarPickerItem.cell - 6
            cell.update(contents: AIAgentAvatarArtwork.image(emoji: avatar.emoji, palette: avatar.palette, shape: shape, size: side * scale, drawsEmoji: false), side: side, selected: shape == avatar.shape)
            cell.onClick = {
                item.select(LocalAgentAvatar(emoji: avatar.emoji, palette: avatar.palette, shape: shape))
            }
            cell.setAccessibilityLabel(strings().aiAgentEditControllerShape(Int(shape + 1)))
        }
        needsLayout = true
    }

    private func place(_ cells: [AIAgentAvatarCell], top: CGFloat, left: CGFloat, perRow: Int) -> CGFloat {
        var bottom = top
        for (index, cell) in cells.enumerated() {
            let row = index / perRow
            let column = index % perRow
            let origin = NSMakePoint(left + CGFloat(column) * (AIAgentAvatarPickerItem.cell + 6), top + CGFloat(row) * (AIAgentAvatarPickerItem.cell + 6))
            cell.setFrameOrigin(origin)
            bottom = max(bottom, origin.y + AIAgentAvatarPickerItem.cell + 6)
        }
        return bottom
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIAgentAvatarPickerItem else {
            return
        }
        let inset = item.viewType.innerInset
        let width = containerView.frame.width
        preview.setFrameOrigin(NSMakePoint(floorToScreenPixels((width - preview.frame.width) / 2), inset.top))
        let perRow = item.perRow
        let rowWidth = CGFloat(perRow) * (AIAgentAvatarPickerItem.cell + 6) - 6
        let left = floorToScreenPixels((width - rowWidth) / 2)
        var top = preview.frame.maxY + 16
        top = place(emojiCells, top: top, left: left, perRow: perRow) + 10
        top = place(paletteCells, top: top, left: left, perRow: perRow) + 10
        _ = place(shapeCells, top: top, left: left, perRow: perRow)
    }
}

func AIAgentEditController(context: any AccountContextProtocol, agent: LocalAgentCustomAgent, save: @escaping (String, String, LocalAgentAvatar?, @escaping (String?) -> Void) -> Void, done: @escaping () -> Void) -> InputDataController {
    struct EditState: Equatable {
        var name: String
        var instructions: String
        var avatar: LocalAgentAvatar
        var saving = false
    }
    let initial = EditState(name: agent.name, instructions: agent.instructions, avatar: agent.avatar)
    let statePromise = ValuePromise(initial, ignoreRepeated: true)
    let stateValue = Atomic(value: initial)
    let updateState: ((EditState) -> EditState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    let select: (LocalAgentAvatar) -> Void = { avatar in
        updateState { current in
            var current = current
            current.avatar = avatar
            return current
        }
    }
    var emoji = LocalAgentAvatar.animals
    if !emoji.contains(agent.avatar.emoji) {
        emoji.insert(agent.avatar.emoji, at: 0)
    }
    let choices = emoji
    var submit: (() -> Void)? = nil
    let signal: Signal<InputDataSignalValue, NoError> = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        var entries: [InputDataEntry] = []
        var sectionId: Int32 = 0
        var index: Int32 = 0
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentEditControllerAvatar), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let avatar = state.avatar
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_avatar, equatable: InputDataEquatable(avatar), comparable: nil, item: { initialSize, stableId in
            return AIAgentAvatarPickerItem(initialSize, stableId: stableId, avatar: avatar, emoji: choices, viewType: .singleItem, select: select)
        }))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentEditControllerName), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.input(sectionId: sectionId, index: index, value: .string(state.name), error: nil, identifier: _id_name, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAgentEditControllerNamePlaceholder, filter: { $0 }, limit: 60))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentEditControllerInstructionsHeader), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.input(sectionId: sectionId, index: index, value: .string(state.instructions), error: nil, identifier: _id_instructions, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAgentEditControllerInstructionsPlaceholder, filter: { $0 }, limit: 8000))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_save, data: .init(name: state.saving ? strings().aiAgentEditControllerSaving : strings().aiAgentEditControllerSave, color: theme.colors.accent, type: state.saving ? .loading : .none, viewType: .singleItem, enabled: !state.saving, action: {
            submit?()
        })))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        return InputDataSignalValue(entries: entries)
    }
    let controller = InputDataController(dataSignal: signal, title: strings().aiAgentEditControllerTitle, hasDone: false)
    AIAssistantProtectedScreens.protect(controller)
    controller.updateDatas = { data in
        updateState { current in
            var current = current
            current.name = data[_id_name]?.stringValue ?? current.name
            current.instructions = data[_id_instructions]?.stringValue ?? current.instructions
            return current
        }
        return .none
    }
    controller.validateData = { [weak controller] data in
        let state = stateValue.with { $0 }
        let name = (data[_id_name]?.stringValue ?? state.name).trimmingCharacters(in: .whitespacesAndNewlines)
        let instructions = (data[_id_instructions]?.stringValue ?? state.instructions).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return .fail(.fields([_id_name: .shake]))
        }
        guard !instructions.isEmpty else {
            return .fail(.fields([_id_instructions: .shake]))
        }
        guard !state.saving else {
            return .none
        }
        updateState { current in
            var current = current
            current.saving = true
            return current
        }
        save(name, instructions, state.avatar != agent.avatar ? state.avatar : nil, { error in
            updateState { current in
                var current = current
                current.saving = false
                return current
            }
            if let error {
                if let window = controller?.window {
                    alert(for: window, info: error)
                }
            } else {
                done()
            }
        })
        return .none
    }
    submit = { [weak controller] in
        _ = controller?.returnKeyAction()
    }
    return controller
}
