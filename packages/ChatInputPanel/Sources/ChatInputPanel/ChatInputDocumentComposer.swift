import ChatCore
import Cocoa
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramMedia
import TelegramContext
import TelegramTheme
import ChatModeTypes
import InputTextView
import InputDataUI
import LoomCore
import LoomUI

extension ChatInputDocumentLayout {
    static let order = ["keyboard", "botmenu", "attach", "ai", "field", "accessory", "sendas", "text", "fieldbuttons", "chips", "staged", "expand", "send"]

    static func root(width: CGFloat, keyboardShown: Bool = false, bottomHeight: CGFloat = 0, contentHeight: CGFloat,
                     botMenu: (size: NSSize, pill: NSRect)? = nil, attachSize: NSSize, hasChips: Bool = false,
                     inField: Bool, sendSize: NSSize, document: ChatInputDocumentHost? = nil) -> LoomRecord {
        let pill = botMenu?.pill ?? .zero
        return ChatInputRootPlanner.shared.root([
            "w": loomD(width), "keyboardShown": .bool(keyboardShown), "bottomHeight": loomD(bottomHeight), "contentHeight": loomD(contentHeight),
            "hasBotMenu": .bool(botMenu != nil), "botW": loomD(botMenu?.size.width ?? 0), "botH": loomD(botMenu?.size.height ?? 0),
            "botPillX": loomD(pill.minX), "botPillY": loomD(pill.minY), "botPillW": loomD(pill.width), "botPillH": loomD(pill.height),
            "attachW": loomD(attachSize.width), "attachH": loomD(attachSize.height), "hasChips": .bool(hasChips), "inField": .bool(inField),
            "sendW": loomD(sendSize.width), "sendH": loomD(sendSize.height), "chipsH": loomD(ChatInputChipsView.height),
            "fieldInset": loomD(ChatInputSendModel.fieldInset), "fieldH": loomD(ChatInputSendModel.fieldSize.height),
            "inputBottomInset": loomD(ChatInputView.inputBottomInset), "glassBottomMargin": loomD(ChatInputView.keyboardGlassBottomMargin),
            "stripMetrics": LoomSkinHost.chatMetrics(for: "chat.input")
        ], document: document)
    }

    static func field(width: CGFloat, contentWidth: CGFloat, contentHeight: CGFloat, textSize: NSSize,
                      accessorySize: NSSize, accessoryShown: Bool, replyAccessoryHeight: CGFloat, accessoryHeight: CGFloat,
                      staged: Bool, sendAs: Bool, richDraftHeight: CGFloat?, richDraftSlot: CGFloat, expand: NSSize?,
                      entertainment: NSSize, hasChips: Bool, inField: Bool, sendSize: NSSize, pluginHeight: CGFloat = 0,
                      naturalTextHeight: CGFloat? = nil, document: ChatInputDocumentHost? = nil) -> LoomRecord {
        let input: Value = [
            "w": loomD(width), "contentW": loomD(contentWidth), "contentH": loomD(contentHeight),
            "textW": loomD(textSize.width), "textH": loomD(textSize.height), "naturalTextH": naturalTextHeight.map(loomD) ?? .null,
            "accessoryH": loomD(accessorySize.height),
            "shown": .bool(accessoryShown), "reply": loomD(replyAccessoryHeight), "accessory": loomD(accessoryHeight),
            "staged": .bool(staged), "stagedH": loomD(ChatInputStagedFilesView.height), "pluginH": loomD(pluginHeight),
            "sendAs": .bool(sendAs), "draft": richDraftHeight.map(loomD) ?? .null, "slot": loomD(richDraftSlot),
            "expand": .bool(expand != nil), "expandW": loomD(expand?.width ?? 0), "expandH": loomD(expand?.height ?? 0),
            "entertainmentW": loomD(entertainment.width), "entertainmentH": loomD(entertainment.height),
            "chips": .bool(hasChips), "chipsH": loomD(ChatInputChipsView.height), "inField": .bool(inField),
            "sendW": loomD(sendSize.width), "sendH": loomD(sendSize.height), "inset": loomD(ChatInputSendModel.fieldInset)
        ]
        return ChatInputRootPlanner.shared.resolve("planField", [input], document: document)
    }

    static func placements(size: NSSize, root: LoomRecord, field: LoomRecord,
                           visibility: LoomRecord, extras: LoomRecord, document: ChatInputDocumentHost? = nil) -> [String: ChatInputDocumentPlacement] {
        let frames = ChatInputRootPlanner.shared.resolve("planPlacements", [
            loomD(size.height), loomD(ChatInputMetrics.attachButtonSize), .record(root), .record(field), .record(visibility), .record(extras)
        ], document: document)
        return frames.dictionary.compactMapValues(ChatInputDocumentPlacement.init)
    }
}

final class ChatInputDocumentComposer {
    let chatInteraction: ChatInteraction
    let accessory: ChatInputAccessoryProvider
    let actions: ChatInputActionsModel
    let sendControl: ChatInputSendProvider
    let textView: InputEditingSession
    let attach: ChatInputAttachModel
    private var botMenu: ChatInputBotMenuModel?
    private(set) var sendAs: ChatInputSendAsModel?
    private var botMenuTheme: TelegramPresentationTheme?
    let rootGlass: ChatInputRootGlassLoomHost

    var textFieldContainer: NSView { document?.fieldView ?? textView.scrollView }
    var pluginAccessoryView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let pluginAccessoryView { textFieldContainer.addSubview(pluginAccessoryView) }
        }
    }
    private let pluginAccessoryHeight: CGFloat = 44

    var bottomHeight: CGFloat = 0
    var glassSlotsOverride: (() -> ChatInputGlassSlots?)?
    var aiRewriteHeightFloor: CGFloat = 0
    var springsFieldMerge = false
    var isTranscribing = false
    var dictationHeight = ChatDictationHeightHold()
    var openRichEditor: (() -> Void)?
    var sendRichDraft: (() -> Void)?
    var richDraftHeightChanged: (() -> Void)?
    var richDraftContentChanged: (() -> Void)?
    var stagedFilesChanged: (() -> Void)?
    var overlay: (() -> (placements: [String: ChatInputDocumentPlacement], order: [String]))?
    var updateRecordingLayout: ((NSRect, ContainedViewLayoutTransition) -> Void)?
    var keyboardHeight: CGFloat? { didSet { if keyboardHeight != oldValue { publish(transition: nil) } } }

    private(set) var richDraftPreview: (any ChatInputRichDraftPreview)?
    private var richDraftPreviewHeight: CGFloat = 0
    private var chips: [ChatCustomInputChip] = []
    private var chipsProvider: ChatInputPartScreen?
    private let chipsDisposable = MetaDisposable()
    private var stagedFilesProvider: ChatInputStagedFilesProvider?
    private let stagedFilesDisposable = MetaDisposable()
    static let expandButtonSize = NSMakeSize(24, 24)
    private var expand: ChatInputPartScreen?
    private var size: NSSize
    private weak var document: ChatInputDocumentHost?
    private var visibility = LoomRecord()
    private var last: (height: CGFloat, root: LoomRecord, field: LoomRecord)?
    private struct PlacementInputs: Equatable {
        let size: NSSize
        let root, field: LoomRecord
        let visibility: LoomRecord
        let extras: LoomRecord
        let overlays: [String: ChatInputDocumentPlacement]
        let overlayOrder: [String]
    }
    private var lastPlacementInputs: PlacementInputs?
    private var morphToken = 0, appearToken = 0

    var isHidden = false { didSet { if isHidden != oldValue { publish(transition: nil) } } }
    var contentHidden = false { didSet { if contentHidden != oldValue { publish(transition: nil) } } }
    var fieldHidden = false { didSet { if fieldHidden != oldValue { publish(transition: nil) } } }
    var fieldFrame: NSRect { last?.root.inputFrame("field") ?? .zero }
    var hasChips: Bool { chipsProvider != nil }
    var chipsHeight: CGFloat { chipsProvider != nil ? ChatInputChipsView.height : 0 }
    var hidesChipControls = false { didSet { if hidesChipControls != oldValue { updateChipControlsVisibility(animated: true) } } }
    private var chipControlsHidden: Bool { hidesChipControls && hasChips }
    var isSendButtonInField: Bool { sendControl.isInField }
    var chatState: ChatState { chatInteraction.presentation.state }
    var hasStagedFiles: Bool { stagedFilesProvider != nil }
    var accessoryHeight: CGFloat { replyAccessoryHeight + stagedFilesHeight + (pluginAccessoryView == nil ? 0 : pluginAccessoryHeight) }
    private var replyAccessoryHeight: CGFloat { accessory.isVisibility() ? 10 + accessory.size.height : 0 }
    private var stagedFilesHeight: CGFloat { stagedFilesProvider != nil ? ChatInputStagedFilesProvider.height : 0 }

    init?(frame frameRect: NSRect, chatInteraction: ChatInteraction, textInteractions: TextView_Interactions) {
        guard let actions = ChatInputActionsModel(chatInteraction: chatInteraction),
              let attach = ChatInputAttachModel(chatInteraction: chatInteraction),
              let accessoryProvider = ChatInputAccessoryProvider(chatInteraction: chatInteraction),
              let sendProvider = ChatInputSendProvider(chatInteraction: chatInteraction) else { return nil }
        self.actions = actions
        self.attach = attach
        self.chatInteraction = chatInteraction
        self.size = frameRect.size
        self.accessory = accessoryProvider
        attach.isHidden = chatInteraction.mode.customChatLink != nil
        self.sendControl = sendProvider
        let editorSize = NSMakeSize(100, frameRect.height)
        self.textView = InputEditingSession(size: editorSize, interactions: textInteractions, view: ChatComposerTextViewPool.take(size: editorSize))
        self.textView.animatesTextPlacement = true
        self.rootGlass = ChatInputRootGlassLoomHost(chatTheme: theme)
        sendControl.setRootGlassPress { [weak rootGlass] in rootGlass?.press(.voice, transform: $0, motion: $1) }
        attach.setGlassPress { [weak rootGlass] in rootGlass?.press(.attach, transform: $0, motion: $1) }
        attach.onMorphHoldChange = { [weak self] held in
            self?.rootGlass.apply("hold", .bool(held))
            self?.publish(transition: nil)
        }
        if let contents = chatInteraction.mode.customChatContents {
            chipsDisposable.set((contents.inputChips |> deliverOnMainQueue).start(next: { [weak self] in self?.setChips($0) }))
            if contents.acceptsStagedFiles {
                stagedFilesDisposable.set((contents.stagedFiles |> deliverOnMainQueue).start(next: { [weak self] in self?.setStagedFiles($0) }))
            }
        }
    }

    deinit {
        chipsDisposable.dispose()
        stagedFilesDisposable.dispose()
    }

    func bind(document: ChatInputDocumentHost, updatePlaceholder: @escaping () -> Void) {
        self.document = document
        rootGlass.attach(to: document)
        attach.attach(to: document)
        actions.attach(to: document)
        botMenu?.attach(to: document)
        sendAs?.attach(to: document)
        actions.onPlaceholderUpdate = updatePlaceholder
        accessory.attach(to: document)
        sendControl.screen.attach(to: document, role: "send")
        chipsProvider?.attach(to: document, role: "chips")
        stagedFilesProvider?.screen.attach(to: document, role: "staged")
    }

    func setBotMenuVisible(_ visible: Bool, animated: Bool) -> Bool {
        guard (botMenu?.isVisible ?? false) != visible else { return false }
        if botMenu == nil, let model = ChatInputBotMenuModel(chatInteraction: chatInteraction) {
            if let botMenuTheme { model.updateLocalizationAndTheme(theme: botMenuTheme) }
            model.setGlassPress { [weak rootGlass] in rootGlass?.press(.botMenu, transform: $0, motion: $1) }
            if let document { model.attach(to: document) }
            botMenu = model
        }
        guard let botMenu else { return false }
        botMenu.setVisible(visible, animated: animated)
        return true
    }

    func prepareSendAs() -> ChatInputSendAsModel? {
        if sendAs == nil, let model = ChatInputSendAsModel(chatInteraction: chatInteraction) {
            if let document { model.attach(to: document) }
            sendAs = model
        }
        return sendAs
    }

    func setSize(_ size: NSSize) { self.size = size }

    private func updateChipControlsVisibility(animated: Bool) {
        guard hasChips else { return }
        let hidden = chipControlsHidden
        actions.isHidden = hidden || richDraftPreview != nil
        if !hidden, animated {
            visibility["chipsEntering"] = true
            appearToken += 1
            let token = appearToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.appearToken == token else { return }
                self.visibility["chipsEntering"] = false
                self.publish(transition: nil)
            }
        }
        publish(transition: nil)
    }

    private func setChips(_ chips: [ChatCustomInputChip]) {
        let hadChips = hasChips
        let changed = self.chips != chips
        self.chips = chips
        if chips.isEmpty {
            chipsProvider?.detach()
            chipsProvider = nil
        } else if let chipsProvider {
            if changed { chipsProvider.handle("update", [ChatInputPartScreen.chipRecords(chips)]) }
        } else if let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI {
            chipsProvider = .chips(environment: environment, size: NSMakeSize(200, ChatInputChipsView.height),
                                   items: { [weak self] in self?.chips ?? [] }, attachMenu: attach.contextMenu)
            if let document { chipsProvider?.attach(to: document, role: "chips") }
        }
        attach.isHidden = chipsProvider != nil || chatInteraction.mode.customChatLink != nil
        if hadChips != (chipsProvider != nil) { richDraftHeightChanged?() }
    }

    private func setStagedFiles(_ files: [ChatCustomStagedFile]) {
        let hadFiles = stagedFilesProvider != nil
        if files.isEmpty {
            stagedFilesProvider?.screen.detach(fade: 0.2)
            stagedFilesProvider = nil
        } else {
            if stagedFilesProvider == nil, let provider = ChatInputStagedFilesProvider(context: chatInteraction.context) {
                provider.onRemove = { [weak self] in self?.chatInteraction.mode.customChatContents?.removeStagedFile($0) }
                provider.onEdit = { [weak self] in self?.chatInteraction.mode.customChatContents?.editStagedFile($0) }
                stagedFilesProvider = provider
                if let document { provider.screen.attach(to: document, role: "staged", animated: true) }
            }
            stagedFilesProvider?.update(files, animated: hadFiles)
        }
        if hadFiles != (stagedFilesProvider != nil) { richDraftHeightChanged?() }
        stagedFilesChanged?()
    }

    func updateLocalizationAndTheme(theme: TelegramPresentationTheme) {
        accessory.updateLocalizationAndTheme()
        actions.updateLocalizationAndTheme()
        botMenuTheme = theme
        botMenu?.updateLocalizationAndTheme(theme: theme)
        sendControl.updateLocalizationAndTheme(theme: theme)
    }

    private var draftInset: Value { richDraftPreview.map { loomD($0.richDraftVInset) } ?? .null }

    private var richDraftSlotHeight: CGFloat {
        let plan = ChatInputRootPlanner.shared.resolve("draftHeight", [loomD(richDraftPreviewHeight), draftInset, loomD(textView.min_height)], document: document)
        return CGFloat(plan["slot"]?.asDouble ?? 0)
    }

    private func contentPlan(measured: CGFloat?, lines: Int) -> LoomRecord {
        let facts: Value = [
            "kind": .string(ChatInputView.stateKind(chatState, reporting: chatInteraction.presentation.reportMode != nil)), "minimum": loomD(textView.min_height),
            "loading": .bool(chatInteraction.presentation.interfaceState.editState.map { $0.loadingState != .none } ?? false),
            "transcribing": .bool((chatInteraction.voiceTranscriptionStorage as? ChatVoiceTranscription)?.isActive == true),
            "draft": loomD(richDraftPreviewHeight), "inset": draftInset, "preview": .bool(richDraftPreview != nil),
            "measured": measured.map(loomD) ?? .null, "accessory": loomD(accessoryHeight), "chips": loomD(chipsHeight),
            "lines": .int(lines), "secret": .bool(chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat),
            "editor": .bool(chatInteraction.interactionContext.appConfiguration.isRichTextEditorEnabled), "assistant": .bool(chatInteraction.assistantLayout)
        ]
        return ChatInputRootPlanner.shared.resolve("planContent", [facts], document: document)
    }

    func contentHeight(for width: CGFloat) -> CGFloat {
        if let height = contentPlan(measured: nil, lines: 0)["height"]?.asDouble { return CGFloat(height) }
        return CGFloat(contentPlan(measured: textViewSize(width).size.height, lines: 0)["height"]?.asDouble ?? 0)
    }

    @discardableResult
    func setRichDraft(_ instantPage: InstantPage?, theme presentationTheme: TelegramPresentationTheme) -> Bool {
        let previousHeight = richDraftPreviewHeight
        if let instantPage {
            let current: any ChatInputRichDraftPreview
            var isNew = false
            if let view = richDraftPreview {
                current = view
            } else if let created = ChatInputPanelHooks.shared.makeRichDraftPreview() {
                current = created
                current.onSend = { [weak self] in self?.sendRichDraft?() }
                current.onEditorContentChange = { [weak self] in self?.richDraftContentChanged?() }
                current.onEditorHeightChange = { [weak self] in
                    guard let self, let preview = self.richDraftPreview else { return }
                    if let blocks = preview.currentOutgoing(), !richTextOutgoingHasContent(blocks) {
                        self.chatInteraction.setRichTextDraft(nil)
                        return
                    }
                    preview.maxContentHeight = max(CGFloat(self.textView.max_height), CGFloat(self.textView.min_height))
                    let h = preview.relayout(width: max(40, self.textViewSize(self.size.width).size.width))
                    if h != self.richDraftPreviewHeight {
                        self.richDraftPreviewHeight = h
                        self.richDraftHeightChanged?()
                    }
                    self.updateLayout(transition: .immediate)
                }
                richDraftPreview = current
                textFieldContainer.addSubview(current.screen.view)
                isNew = true
            } else {
                return false
            }
            let width = max(40, textViewSize(size.width).size.width)
            current.maxContentHeight = max(CGFloat(textView.max_height), CGFloat(textView.min_height))
            richDraftPreviewHeight = current.update(instantPage: instantPage, width: width, chatInteraction: chatInteraction, theme: presentationTheme)
            if isNew {
                let draft = ChatInputRootPlanner.shared.resolve("initialDraft", [.bool(sendAs?.isVisible == true), loomD(accessoryHeight), loomD(width), loomD(richDraftSlotHeight), loomD(richDraftPreviewHeight)], document: document)
                current.screen.view.frame = ChatInputRootPlanner.rect(draft["frame"]) ?? .zero
            }
        } else if let view = richDraftPreview {
            view.screen.view.removeFromSuperview()
            richDraftPreview = nil
            richDraftPreviewHeight = 0
        }
        return previousHeight != richDraftPreviewHeight
    }

    private func textViewSize(_ width: CGFloat, presentation: ChatPresentationInterfaceState? = nil) -> (size: NSSize, height: CGFloat, naturalHeight: CGFloat, lineCount: Int, inside: CGFloat) {
        let input: Value = [
            "w": loomD(width), "attach": loomD(attach.width),
            "menu": botMenu.flatMap { $0.isVisible ? loomD($0.glassFrame.width) : nil } ?? .null,
            "chips": .bool(hasChips), "inField": .bool(sendControl.isInField), "send": loomD(sendControl.desiredSize.width),
            "inset": loomD(ChatInputSendModel.fieldInset), "textGap": loomD(ChatInputSendModel.fieldTextGap),
            "sendAs": .bool(sendAs?.isVisible == true), "actions": loomD(actions.visibleWidth),
            "kind": presentation.map { .string(ChatInputView.stateKind($0.state, reporting: $0.reportMode != nil)) } ?? .null,
            "loading": .bool(presentation?.interfaceState.editState.map { $0.loadingState != .none } ?? false)
        ]
        let measure = ChatInputRootPlanner.shared.resolve("measureComposer", [input], document: document)
        let countLines = measure["lines"]?.isTruthy == true
        let textWidth = CGFloat(measure["text"]?.asDouble ?? 0)
        let (height, lineCount) = textView.view.loomLayoutMeasurement(forWidth: textWidth, countLines: countLines)
        let fitted = dictationHeight.measure(height, minimum: textView.min_height, maximum: textView.max_height,
                                            rewriteFloor: aiRewriteHeightFloor, transcribing: isTranscribing, document: document)
        return (NSMakeSize(textWidth, fitted.height), height, fitted.natural, lineCount, CGFloat(measure["inside"]?.asDouble ?? 0))
    }

    func updateLayout(transition: ContainedViewLayoutTransition) {
        let presentation = chatInteraction.presentation
        let glassBottomMargin = ChatInputView.keyboardGlassBottomMargin
        let keyboardGlassHeight = max(0, bottomHeight - glassBottomMargin)

        var botMenuLayout: (size: NSSize, pill: NSRect)?
        if let botMenu, botMenu.isVisible, let menu = presentation.botMenu {
            botMenu.update(menu, hasInput: !textView.string().isEmpty, transcribing: isTranscribing, animated: transition.isAnimated)
            let desired = botMenu.updateLayout(transition: transition)
            botMenuLayout = (desired, botMenu.glassFrame)
        }

        let (textSize, textHeight, naturalTextHeight, lineCount, inside) = textViewSize(size.width, presentation: presentation)
        let plan = contentPlan(measured: textSize.height, lines: lineCount)
        let contentHeight = CGFloat(plan["height"]?.asDouble ?? 0)
        let showAi = plan["ai"]?.isTruthy == true
        let sendSize = sendControl.desiredSize
        let root = ChatInputDocumentLayout.root(
            width: size.width, keyboardShown: ChatInputReplyKeyboardAppearance(presentation, document: document).shown, bottomHeight: bottomHeight, contentHeight: contentHeight,
            botMenu: botMenuLayout,
            attachSize: NSMakeSize(attach.width, showAi ? ChatInputAttachMenu.expandedHeight : ChatInputAttachMenu.collapsedHeight),
            hasChips: hasChips, inField: sendControl.isInField, sendSize: sendSize,
            document: document
        )
        let containerWidth = root.inputFrame("field").width
        accessory.measureSize(containerWidth - 20)

        var previewHeight: CGFloat?
        if let preview = richDraftPreview {
            let measured = preview.relayout(width: textSize.width)
            if measured != richDraftPreviewHeight {
                richDraftPreviewHeight = measured
                DispatchQueue.main.async { [weak self] in self?.richDraftHeightChanged?() }
            }
            previewHeight = richDraftPreviewHeight
        }

        let showExpand = plan["expand"]?.isTruthy == true
        let field = ChatInputDocumentLayout.field(
            width: containerWidth, contentWidth: containerWidth - inside, contentHeight: contentHeight,
            textSize: textSize, accessorySize: accessory.size, accessoryShown: accessory.isVisibility(),
            replyAccessoryHeight: replyAccessoryHeight, accessoryHeight: accessoryHeight, staged: stagedFilesProvider != nil,
            sendAs: sendAs?.isVisible == true, richDraftHeight: previewHeight, richDraftSlot: richDraftSlotHeight,
            expand: showExpand ? Self.expandButtonSize : nil, entertainment: ChatInputActionsShared.entertainmentSize,
            hasChips: hasChips, inField: sendControl.isInField, sendSize: sendSize, pluginHeight: pluginAccessoryHeight,
            naturalTextHeight: naturalTextHeight, document: document
        )

        attach.setAI(visible: showAi, transition: transition)

        accessory.updateLayout(field.inputFrame("accessory").size)
        if let pluginAccessoryView { transition.updateFrame(view: pluginAccessoryView, frame: field.inputFrame("plugin")) }

        let rightToLeft = LoomView.interfaceRightToLeft
        textView.view.rightToLeftInterface = rightToLeft
        func inFieldDirection(_ rect: NSRect) -> NSRect {
            rightToLeft ? NSRect(x: root.inputFrame("field").width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
        }
        if let preview = richDraftPreview, let frame = ChatInputRootPlanner.rect(field["preview"]) {
            textView.scrollView.isHidden = true
            transition.updateFrame(view: preview.screen.view, frame: inFieldDirection(frame))
        } else {
            textView.scrollView.isHidden = false
            textView.textAnchorHeight = field["textAnchor"]?.asDouble.map { CGFloat($0) }
            let frame = inFieldDirection(field.inputFrame("text"))
            if let document {
                document.updateTextEditor(frame: frame, textHeight: textHeight, transition: transition)
            } else {
                textView.updateLayout(frame: frame, textHeight: textHeight, transition: transition)
            }
        }

        updateExpand(shown: ChatInputRootPlanner.rect(field["expand"]) != nil)
        actions.updateLayout(size: field.inputFrame("actions").size, transition: transition)
        actions.isHidden = richDraftPreview != nil || chipControlsHidden
        sendControl.updateLayout(size: sendSize)
        let morph: Value = glassSlotsOverride?().map { slots in
            ["attach": slots.attach.map(ChatInputRootPlanner.rectValue) ?? .null, "text": ChatInputRootPlanner.rectValue(slots.text),
             "voice": slots.voice.map(ChatInputRootPlanner.rectValue) ?? .null]
        } ?? .null
        rootGlass.apply("layout", [
            "root": .record(root), "morph": morph, "chips": .bool(hasChips), "inField": .bool(sendControl.isInField),
            "hideAttach": .bool(attach.isMorphHeld), "keyboard": .bool(keyboardGlassHeight > 0),
            "spring": .bool(springsFieldMerge && transition.isAnimated && rootGlass.mergesGlass),
            "motion": ChatInputDocumentMotion(transition).record
        ])

        let previous = last
        last = (size.height, root, field)
        updateRecordingLayout?(root.inputFrame("content"), transition)
        publish(transition: transition, entrance: transition.isAnimated ? [
            "height": previous.map { loomD($0.height) } ?? .null, "bottom": previous.map { ChatInputRootPlanner.rectValue($0.root.inputFrame("bottom")) } ?? .null,
            "accessoryY": previous.map { loomD($0.field.inputFrame("accessory").minY) } ?? .null, "spring": .bool(springsFieldMerge)
        ] : .null)
    }

    private func updateExpand(shown: Bool) {
        if shown {
            guard expand == nil, let document else { return }
            if let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI,
               let button = ChatInputPartScreen.iconButton(environment: environment, role: "expand", frame: NSRect(origin: .zero, size: Self.expandButtonSize)) {
                button.onEvent = { [weak self] name, _ in
                    if name == "partTap" { self?.openRichEditor?() }
                }
                button.attach(to: document, role: "expand")
                expand = button
            }
        } else if let button = expand {
            button.detach()
            expand = nil
        }
    }

    func publish(transition: ContainedViewLayoutTransition?, entrance: Value = .null) {
        guard let document, let last else { return }
        let bot = botMenu?.documentFrame(edge: ChatInputView.inputSideInset, contentY: last.root.inputFrame("content").minY, height: size.height)
        let extras: LoomRecord = [
            "accessoryShown": .bool(accessory.isVisibility()), "keyboardHeight": keyboardHeight.map(loomD) ?? .null,
            "botMenu": bot.map(ChatInputRootPlanner.rectValue) ?? .null, "entrance": entrance
        ]
        let visible = visibility.merging([
            "hidden": .bool(isHidden), "contentHidden": .bool(contentHidden), "fieldHidden": .bool(fieldHidden),
            "attachHidden": .bool(attach.isHidden), "sendHidden": .bool(sendControl.isHidden),
            "preview": .bool(richDraftPreview != nil), "chipsHidden": .bool(chipControlsHidden)
        ])
        let overlays = overlay?()
        let inputs = PlacementInputs(size: size, root: last.root, field: last.field, visibility: visible, extras: extras,
                                     overlays: overlays?.placements ?? [:], overlayOrder: overlays?.order ?? [])
        guard inputs != lastPlacementInputs else {
            if let transition { document.sync(transition: transition) }
            return
        }
        lastPlacementInputs = inputs
        var placements = ChatInputDocumentLayout.placements(size: size, root: last.root, field: last.field,
                                                             visibility: inputs.visibility, extras: extras, document: document)
        for (role, placement) in inputs.overlays { placements[role] = placement }
        let order = ChatInputDocumentLayout.order + inputs.overlayOrder
        if let transition { document.place(placements, order: order, transition: transition) } else { document.setPlacements(placements, order: order) }
    }

    func applyContent(_ plan: LoomRecord, morphingOut: Bool) {
        guard let opacity = plan["opacity"], opacity != .null else { return }
        visibility["contentOpacity"] = opacity
        visibility["contentFade"] = plan["fade"]
        if !morphingOut, case let .bool(hidden)? = plan["contentHidden"] { contentHidden = hidden }
        publish(transition: nil)
    }

    private func publishOpacityFade(_ plan: LoomRecord) {
        if let opacity = plan["opacity"], opacity != .null { visibility["opacity"] = opacity }
        visibility["from"] = plan["from"]
        visibility["fade"] = plan["fade"]
        publish(transition: nil)
    }

    private func runOpacityFade(_ event: String, duration: Double = 0, from: CGFloat? = nil,
                                timing: CAMediaTimingFunctionName? = nil, fadeOut: Double? = nil, completion: (() -> Void)? = nil) {
        let input: Value = [
            "event": .string(event), "ticket": .int(morphToken), "duration": .double(duration),
            "from": from.map(loomD) ?? .null, "timing": timing.map { .string($0.rawValue) } ?? .null,
            "fadeOut": fadeOut.map(Value.double) ?? .null
        ]
        let plan = ChatInputRootPlanner.shared.resolve("composerOpacityStart", [input], document: document, cache: false)
        guard let ticket = plan["ticket"]?.asInt else { return }
        morphToken = ticket
        publishOpacityFade(plan)
        guard let delay = plan["delay"]?.asDouble, let action = plan["completion"]?.asString else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let end = ChatInputRootPlanner.shared.resolve(
                "composerOpacityFinish", [.int(self.morphToken), .int(ticket), .string(action)],
                document: self.document, cache: false
            )
            switch end["action"]?.asString {
            case "complete": completion?()
            case "settle": self.publishOpacityFade(end)
            default: break
            }
        }
    }

    func animateAppear(from: CGFloat, duration: Double, timingFunction: CAMediaTimingFunctionName) {
        runOpacityFade("appear", duration: duration, from: from, timing: timingFunction)
    }

    func morphFadeIn(duration: Double) { runOpacityFade("morphIn", duration: duration) }

    func morphFadeOut(duration: Double, fadeOut: Double, completion: @escaping () -> Void) {
        runOpacityFade("morphOut", duration: duration, fadeOut: fadeOut, completion: completion)
    }

    func clearMorphFade() { runOpacityFade("clear") }

    func visibleGlassSlots() -> ChatInputGlassSlots? {
        guard let document, let text = rootGlass.visibleFrame(.text, in: document.view) else { return nil }
        return ChatInputGlassSlots(
            attach: rootGlass.visibleFrame(.attach, in: document.view).map(document.composerRect(forCanvas:)),
            text: document.composerRect(forCanvas: text),
            voice: rootGlass.visibleFrame(.voice, in: document.view).map(document.composerRect(forCanvas:))
        )
    }

    func startGlass(at slots: ChatInputGlassSlots) {
        var frames: [ChatInputRootGlassLoomHost.Slot: NSRect] = [.text: slots.text]
        frames[.attach] = slots.attach
        frames[.voice] = slots.voice
        if botMenu?.isVisible == true { frames[.botMenu] = slots.attach ?? slots.text }
        rootGlass.start(frames)
    }
}
