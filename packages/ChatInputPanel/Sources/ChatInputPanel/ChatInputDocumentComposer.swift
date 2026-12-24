import ChatCore
import Foundation
import FoundationUtils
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

final class ChatInputDocumentComposer {
    let chatInteraction: ChatInteraction
    let accessory: ChatInputAccessoryProvider
    let actions: ChatInputActionsModel
    let sendControl: ChatInputSendProvider
    let textView: InputEditingSession
    let attach: ChatInputAttachModel
    private let botMenu: ChatInputBotMenuModel
    private(set) var sendAs: ChatInputSendAsModel?
    let rootGlass: ChatInputRootGlassLoomHost

    var pluginAccessory: ChatPluginHooks.InputAccessory? {
        didSet {
            oldValue?.slot.view.removeFromSuperview()
            if let pluginAccessory { document?.fieldView.addSubview(pluginAccessory.slot.view) }
        }
    }

    var bottomHeight: CGFloat = 0
    var aiRewriteHeightFloor: CGFloat = 0
    var springsFieldMerge = false
    var isTranscribing = false
    var openRichEditor: (() -> Void)?
    var sendRichDraft: (() -> Void)?
    var richDraftHeightChanged: (() -> Void)?
    var richDraftContentChanged: (() -> Void)?
    var stagedFilesChanged: (() -> Void)?
    var overlay: (() -> Value)?
    var placeRecording: ((LoomRecord, ContainedViewLayoutTransition) -> Void)?
    var keyboardHeight: CGFloat? { didSet { if keyboardHeight != oldValue { publish() } } }

    private(set) var richDraftPreview: (any ChatInputRichDraftPreview)?
    private var richDraftPreviewHeight: CGFloat = 0
    private var chips: [ChatCustomInputChip] = []
    private var chipsProvider: ChatInputPartScreen?
    private let chipsDisposable = MetaDisposable()
    private var stagedFilesProvider: ChatInputStagedFilesProvider?
    private let stagedFilesDisposable = MetaDisposable()
    private let expand = ChatInputPartScreen(kind: "iconbutton", state: ["s": ["role": "expand"]], images: nil)
    private var size: NSSize
    private weak var document: ChatInputDocumentHost?

    var hasChips: Bool { chipsProvider != nil }
    var hidesChipControls = false { didSet { if hidesChipControls != oldValue { updateChipControls() } } }
    private var chipControlsHidden: Bool { hidesChipControls && hasChips }
    var chatState: ChatState { chatInteraction.presentation.state }
    var hasStagedFiles: Bool { stagedFilesProvider != nil }

    init?(frame frameRect: NSRect, chatInteraction: ChatInteraction, textInteractions: TextView_Interactions) {
        guard let attach = ChatInputAttachModel(chatInteraction: chatInteraction),
              let accessoryProvider = ChatInputAccessoryProvider(chatInteraction: chatInteraction) else { return nil }
        self.actions = ChatInputActionsModel(chatInteraction: chatInteraction)
        self.attach = attach
        self.chatInteraction = chatInteraction
        self.size = frameRect.size
        self.accessory = accessoryProvider
        attach.isHidden = chatInteraction.mode.customChatLink != nil
        self.sendControl = ChatInputSendProvider(chatInteraction: chatInteraction)
        let editorSize = NSMakeSize(100, frameRect.height)
        self.textView = InputEditingSession(size: editorSize, interactions: textInteractions, view: ChatComposerTextViewPool.take(size: editorSize))
        self.textView.animatesTextPlacement = true
        self.rootGlass = ChatInputRootGlassLoomHost(chatTheme: theme)
        self.botMenu = ChatInputBotMenuModel(chatInteraction: chatInteraction, press: { [weak rootGlass] in rootGlass?.press(.botMenu, transform: $0, motion: $1) })
        sendControl.rootGlassPress = { [weak rootGlass] in rootGlass?.press(.voice, transform: $0, motion: $1) }
        attach.setGlassPress { [weak rootGlass] in rootGlass?.press(.attach, transform: $0, motion: $1) }
        attach.onMorphHoldChange = { [weak self] held in
            self?.rootGlass.apply("hold", .bool(held))
            self?.publish()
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
        document.onStage = { [weak self] morphed in self?.place(transition: morphed ? .immediate : nil) }
        rootGlass.attach(to: document)
        attach.attach(to: document)
        actions.attach(to: document)
        botMenu.screen.attach(to: document, role: "botmenu")
        sendAs?.attach(to: document)
        actions.onPlaceholderUpdate = updatePlaceholder
        expand.onEvent = { [weak self] name, _ in if name == "partTap" { self?.openRichEditor?() } }
        expand.attach(to: document, role: "expand")
        accessory.attach(to: document)
        sendControl.attach(to: document)
        chipsProvider?.attach(to: document, role: "chips")
        stagedFilesProvider?.screen.attach(to: document, role: "staged")
    }

    func prepareSendAs() -> ChatInputSendAsModel? {
        if sendAs == nil, let model = ChatInputSendAsModel(chatInteraction: chatInteraction) {
            if let document { model.attach(to: document) }
            sendAs = model
        }
        return sendAs
    }

    func setSize(_ size: NSSize) { self.size = size }

    private func updateChipControls() {
        actions.isHidden = chipControlsHidden || richDraftPreview != nil
        stage("chipControls", [.bool(hidesChipControls), .bool(true)])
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
        sendControl.updateLocalizationAndTheme(theme: theme)
    }

    private func facts(width: CGFloat) -> LoomRecord {
        let presentation = chatInteraction.presentation
        return [
            "w": loomD(width), "h": loomD(size.height), "bottomHeight": loomD(bottomHeight),
            "keyboardShown": .bool(ChatInputReplyKeyboardAppearance(presentation, document: document).shown),
            "menu": botMenu.facts(hasInput: !textView.string().isEmpty), "attach": loomD(attach.width), "chips": .bool(hasChips),
            "kind": .string(ChatInputView.stateKind(presentation.state, reporting: presentation.reportMode != nil)),
            "loading": .bool(presentation.interfaceState.editState.map { $0.loadingState != .none } ?? false),
            "transcribing": .bool((chatInteraction.voiceTranscriptionStorage as? ChatVoiceTranscription)?.isActive == true), "dictating": .bool(isTranscribing),
            "secret": .bool(chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat), "assistant": .bool(chatInteraction.assistantLayout),
            "editor": .bool(chatInteraction.interactionContext.appConfiguration.isRichTextEditorEnabled),
            "draft": loomD(richDraftPreviewHeight), "inset": richDraftPreview.map { loomD($0.richDraftVInset) } ?? .null, "preview": .bool(richDraftPreview != nil),
            "minimum": loomD(textView.min_height), "maximum": loomD(textView.max_height), "floor": loomD(aiRewriteHeightFloor),
            "accessoryH": loomD(accessory.size.height), "accessoryShown": .bool(accessory.isVisibility()),
            "staged": .bool(stagedFilesProvider != nil), "plugin": .bool(pluginAccessory != nil), "stage": .record(stageFacts)
        ]
    }

    private var stageFacts: LoomRecord {
        ["attachHidden": .bool(attach.isHidden), "sendHidden": .bool(sendControl.isHidden), "preview": .bool(richDraftPreview != nil),
         "keyboardHeight": keyboardHeight.map(loomD) ?? .null]
    }

    private func measure(_ facts: inout LoomRecord, lines: Bool = false) -> LoomRecord {
        let plan = ChatInputRootPlanner.shared.resolve("measureComposer", [.record(facts)], document: document, cache: false)
        if lines || plan["content"]?.asDouble == nil {
            let (height, count) = textView.view.loomLayoutMeasurement(forWidth: plan.length("text"), countLines: lines && plan["lines"]?.isTruthy == true)
            facts["measured"] = loomD(height)
            facts["lines"] = .int(count)
        }
        return plan
    }

    func height(for width: CGFloat, keyboard: Value) -> (height: CGFloat, bottom: CGFloat) {
        var facts = facts(width: width)
        _ = measure(&facts)
        let plan = ChatInputRootPlanner.shared.resolve("planHeight", [.record(facts), keyboard], document: document, cache: false)
        return (plan.length("height"), plan.length("bottom"))
    }

    private var draftWidth: CGFloat {
        max(40, ChatInputRootPlanner.shared.resolve("measureComposer", [.record(facts(width: size.width))], document: document, cache: false).length("text"))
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
                    let h = preview.relayout(width: self.draftWidth)
                    if h != self.richDraftPreviewHeight {
                        self.richDraftPreviewHeight = h
                        self.richDraftHeightChanged?()
                    }
                    self.updateLayout(transition: .immediate)
                }
                richDraftPreview = current
                document?.fieldView.addSubview(current.screen.view)
                isNew = true
            } else {
                return false
            }
            let width = draftWidth
            current.maxContentHeight = max(CGFloat(textView.max_height), CGFloat(textView.min_height))
            richDraftPreviewHeight = current.update(instantPage: instantPage, width: width, chatInteraction: chatInteraction, theme: presentationTheme)
            if isNew {
                let draft = ChatInputRootPlanner.shared.resolve("initialDraft", [.record(facts(width: size.width)), loomD(width)], document: document, cache: false)
                current.screen.view.frame = ChatInputRootPlanner.rect(draft["frame"]) ?? .zero
            }
        } else if let view = richDraftPreview {
            view.screen.view.removeFromSuperview()
            richDraftPreview = nil
            richDraftPreviewHeight = 0
        }
        return previousHeight != richDraftPreviewHeight
    }

    func updateLayout(transition: ContainedViewLayoutTransition) {
        guard let document else { return }
        var measured = facts(width: size.width)
        let text = measure(&measured, lines: true)
        accessory.measureSize(text.length("field") - 20)
        if let preview = richDraftPreview {
            let height = preview.relayout(width: text.length("text"))
            if height != richDraftPreviewHeight {
                richDraftPreviewHeight = height
                DispatchQueue.main.async { [weak self] in self?.richDraftHeightChanged?() }
            }
        }
        let input = facts(width: size.width).merging([
            "measured": measured["measured"] ?? .null, "lines": measured["lines"] ?? .null,
            "spring": .bool(springsFieldMerge), "merges": .bool(rootGlass.mergesGlass), "buttons": actions.settings
        ])
        let plan = ChatInputRootPlanner.shared.resolve("compose", [.record(input), ChatInputDocumentMotion(transition).record], document: document, cache: false)
        guard case let .record(field)? = plan["field"] else { return }

        accessory.updateLayout(field.inputFrame("accessory").size)
        if let pluginAccessory { transition.updateFrame(view: pluginAccessory.slot.view, frame: field.inputFrame("plugin")) }

        let rightToLeft = LoomView.interfaceRightToLeft
        textView.view.rightToLeftInterface = rightToLeft
        func inFieldDirection(_ rect: NSRect) -> NSRect {
            rightToLeft ? NSRect(x: plan.length("fieldW") - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
        }
        let preview = ChatInputRootPlanner.rect(field["preview"])
        textView.scrollView.isHidden = preview != nil
        if let preview, let view = richDraftPreview?.screen.view {
            transition.updateFrame(view: view, frame: inFieldDirection(preview))
        } else {
            textView.textAnchorHeight = field["textAnchor"]?.asDouble.map { CGFloat($0) }
            document.updateTextEditor(frame: inFieldDirection(field.inputFrame("text")), textHeight: input.length("measured"), transition: transition)
        }

        actions.isHidden = richDraftPreview != nil || chipControlsHidden
        if case let .record(bar)? = plan["recording"] { placeRecording?(bar, transition) }
        place(transition: transition)
    }

    func publish() { stage("composerStage", [.record(stageFacts)]) }

    private func stage(_ event: String, _ args: [Value]) {
        guard let document else { return }
        document.planningRuntime.handle(event, args)
        place()
    }

    private func place(transition: ContainedViewLayoutTransition? = nil) { document?.place(overlays: overlay?(), transition: transition) }
}
