import ChatCore
import Foundation
import FoundationUtils
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramContext
import TelegramTheme
import ChatModeTypes
import InputTextView
import InputDataUI
import LoomApp
import LoomUI

final class ChatInputDocumentComposer {
    let chatInteraction: ChatInteraction
    let accessory: ChatInputAccessoryProvider
    let actions: ChatInputActionsModel
    let sendControl: ChatInputSendProvider
    let textView: InputEditingSession
    let attach: ChatInputAttachModel
    private let botMenu = ChatInputPartScreen(kind: "botmenu", state: [:], images: nil)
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
    var placeRecording: ((LoomRecord, Value) -> Void)?
    var keyboardHeight: CGFloat? {
        didSet {
            guard keyboardHeight != oldValue, let document else { return }
            document.planningRuntime.handle("composerStage", [["keyboardHeight": keyboardHeight.map(loomD) ?? .null]])
            document.place()
        }
    }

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
    var chatState: ChatState { chatInteraction.presentation.state }

    init?(frame frameRect: NSRect, chatInteraction: ChatInteraction, textInteractions: TextView_Interactions) {
        guard chatInteraction.context is LoomUIContextProviding else { return nil }
        self.actions = ChatInputActionsModel(chatInteraction: chatInteraction)
        self.attach = ChatInputAttachModel(chatInteraction: chatInteraction)
        self.chatInteraction = chatInteraction
        self.size = frameRect.size
        self.accessory = ChatInputAccessoryProvider(chatInteraction: chatInteraction)
        self.sendControl = ChatInputSendProvider(chatInteraction: chatInteraction)
        let editorSize = NSMakeSize(100, frameRect.height)
        self.textView = InputEditingSession(size: editorSize, interactions: textInteractions, view: ChatComposerTextViewPool.take(size: editorSize))
        self.textView.animatesTextPlacement = true
        self.rootGlass = ChatInputRootGlassLoomHost(chatTheme: theme)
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
        attach.icon.attach(to: document, role: "attach")
        attach.ai.attach(to: document, role: "ai")
        actions.screen.attach(to: document, role: "fieldbuttons")
        botMenu.onEvent = { [weak self] name, _ in
            guard name == "partTap", let self, let menu = chatInteraction.presentation.botMenu else { return }
            let command = ChatInputRootPlanner.shared.resolve("botMenuCommand", [[
                "web": .bool(menu.menuButton != .commands), "revealed": .bool(menu.revealed)
            ]], document: self.document)
            if command["action"] == "web", case let .webView(title, url) = menu.menuButton {
                chatInteraction.openWebviewFromMenu(buttonText: title, url: url)
            } else if let revealed = command["revealed"]?.isTruthy {
                chatInteraction.update { $0.updatingHeader { $0.botMenu?.revealed = revealed } }
            }
        }
        botMenu.attach(to: document, role: "botmenu")
        actions.onPlaceholderUpdate = updatePlaceholder
        expand.onEvent = { [weak self] name, _ in if name == "partTap" { self?.openRichEditor?() } }
        expand.attach(to: document, role: "expand")
        accessory.screen.attach(to: document, role: "accessory")
        sendControl.screen.attach(to: document, role: "send")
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
        if hadChips != (chipsProvider != nil) { richDraftHeightChanged?() }
    }

    private func setStagedFiles(_ files: [ChatCustomStagedFile]) {
        let hadFiles = stagedFilesProvider != nil
        if files.isEmpty {
            stagedFilesProvider?.screen.detach(fade: 0.2)
            stagedFilesProvider = nil
        } else {
            if stagedFilesProvider == nil {
                let provider = ChatInputStagedFilesProvider(chatInteraction: chatInteraction)
                stagedFilesProvider = provider
                if let document { provider.screen.attach(to: document, role: "staged", animated: true) }
            }
            stagedFilesProvider?.update(files, animated: hadFiles)
        }
        if hadFiles != (stagedFilesProvider != nil) { richDraftHeightChanged?() }
        stagedFilesChanged?()
    }

    private func facts(width: CGFloat) -> LoomRecord {
        let presentation = chatInteraction.presentation
        let menu: Value = presentation.botMenu.map { menu in
            var title = Value.null
            if case let .webView(text, _) = menu.menuButton { title = .string(text) }
            return ["webTitle": title, "revealed": .bool(menu.revealed), "hasInput": .bool(!textView.string().isEmpty)]
        } ?? .null
        return [
            "w": loomD(width), "h": loomD(size.height), "bottomHeight": loomD(bottomHeight),
            "keyboardShown": .bool(ChatInputReplyKeyboardAppearance(presentation, document: document).shown),
            "menu": menu, "link": .bool(chatInteraction.mode.customChatLink != nil), "chips": .bool(hasChips),
            "kind": .string(ChatInputView.stateKind(presentation.state)),
            "loading": .bool(presentation.interfaceState.editState.map { $0.loadingState != .none } ?? false),
            "transcribing": .bool((chatInteraction.voiceTranscriptionStorage as? ChatVoiceTranscription)?.isActive == true), "dictating": .bool(isTranscribing),
            "secret": .bool(chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat), "assistant": .bool(chatInteraction.assistantLayout),
            "editor": .bool(chatInteraction.interactionContext.appConfiguration.isRichTextEditorEnabled),
            "draft": loomD(richDraftPreviewHeight), "inset": richDraftPreview.map { loomD($0.richDraftVInset) } ?? .null, "preview": .bool(richDraftPreview != nil),
            "minimum": loomD(textView.min_height), "maximum": loomD(textView.max_height), "floor": loomD(aiRewriteHeightFloor),
            "accessoryH": loomD(accessory.size.height), "accessoryShown": .bool(accessory.hasModel),
            "staged": .bool(stagedFilesProvider != nil), "plugin": .bool(pluginAccessory != nil)
        ]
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
            let isNew = richDraftPreview == nil
            guard let current = richDraftPreview ?? ChatInputPanelHooks.makeRichDraftPreview() else { return false }
            if isNew {
                current.maxContentHeight = { [textView] in max(textView.max_height, textView.min_height) }
                current.onSend = { [weak self] in self?.sendRichDraft?() }
                current.onEditorContentChange = { [weak self] in self?.richDraftContentChanged?() }
                current.onEditorHeightChange = { [weak self] in
                    guard let self, let preview = self.richDraftPreview else { return }
                    if let blocks = preview.currentOutgoing(), !richTextOutgoingHasContent(blocks) {
                        return self.chatInteraction.setRichTextDraft(nil)
                    }
                    let h = preview.relayout(width: self.draftWidth)
                    if h != self.richDraftPreviewHeight {
                        self.richDraftPreviewHeight = h
                        self.richDraftHeightChanged?()
                    }
                    self.updateLayout(motion: .null)
                }
                richDraftPreview = current
                document?.fieldView.addSubview(current.screen.platformView)
            }
            let width = draftWidth
            richDraftPreviewHeight = current.update(instantPage: instantPage, width: width, chatInteraction: chatInteraction, theme: presentationTheme)
            if isNew {
                let draft = ChatInputRootPlanner.shared.resolve("initialDraft", [.record(facts(width: size.width)), loomD(width)], document: document, cache: false)
                current.screen.platformView.frame = ChatInputRootPlanner.rect(draft["frame"]) ?? .zero
            }
        } else if let view = richDraftPreview {
            view.screen.platformView.removeFromSuperview()
            richDraftPreview = nil
            richDraftPreviewHeight = 0
        }
        return previousHeight != richDraftPreviewHeight
    }

    func updateLayout(motion: Value) {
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
        let plan = ChatInputRootPlanner.shared.resolve("compose", [.record(input), motion], document: document, cache: false)
        guard case let .record(field)? = plan["field"] else { return }
        let curve = LoomCurve.parse(motion).1

        accessory.updateLayout(field.inputFrame("accessory").size)
        if let pluginAccessory { LoomViewSlot(pluginAccessory.slot.view).move(to: field.inputFrame("plugin"), curve: curve) }

        textView.view.rightToLeftInterface = LoomPlatformView.interfaceRightToLeft
        let preview = ChatInputRootPlanner.rect(field["preview"])
        textView.scrollView.isHidden = preview != nil
        if let preview, let view = richDraftPreview?.screen.platformView {
            LoomViewSlot(view).move(to: preview, curve: curve)
        } else {
            textView.textAnchorHeight = field["textAnchor"]?.asDouble.map { CGFloat($0) }
            document.updateTextEditor(frame: field.inputFrame("text"), textHeight: input.length("measured"), motion: motion)
        }

        if case let .record(bar)? = plan["recording"] { placeRecording?(bar, motion) }
        document.place(motion: motion)
    }
}
